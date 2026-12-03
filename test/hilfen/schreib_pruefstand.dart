// Prüfstand für Schreibwerkzeuge über MCP: ein [MoodleDoppel], die App mit
// laufendem [McpDienst] und ein MCP-Client davor. Ein Test ruft ein Werkzeug
// auf, beantwortet die Freigabe und sieht nur, was von außen zu sehen ist:
// die Antwort an die KI, was Moodle erreicht hat, offene Sperren (E37) und das
// Protokoll.
//
//   final stand = await SchreibPruefstand.starten(doppel);
//   final a = await stand.mitFreigabe('x_aendern', {…}, ja: true,
//       waehrenddessen: () => doppel.umbenennen(101, 'ZZ anders'));
//   expect(a.antwort, …);  expect(doppel.schreibversuche, isEmpty);
//   expect(stand.sperren, isEmpty);
//   …
//   await stand.stoppen();
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibvorgang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

import '../mcp_client.dart';
import 'moodle_doppel.dart';

/// Prüft den Bericht nach einem Teilausfall: Zu jeder Aktion gibt es in
/// [antwort] eine Zeile, die sie beim Namen nennt (das Objekt in „…") und
/// genau ihren Status trägt.
void erwarteStatusJeAktion(String antwort, Map<String, AktionsStatus> aktionen) {
  for (final MapEntry(key: name, value: soll) in aktionen.entries) {
    final status = [
      for (final zeile in antwort.split('\n'))
        if (zeile.contains('„$name"'))
          for (final s in AktionsStatus.values)
            if (s.muster.hasMatch(zeile)) s
    ];
    expect(status, [soll], reason: 'Status der Aktion an „$name" in:\n$antwort');
  }
}

/// Der Status einer Aktion im Bericht, am Wortlaut erkannt.
enum AktionsStatus {
  ausgefuehrt(r'(?<!nicht )ausgeführt'),
  gescheitert(r'gescheitert|fehlgeschlagen'),
  nichtVersucht(r'nicht versucht');

  const AktionsStatus(this._muster);
  final String _muster;
  RegExp get muster => RegExp(_muster, caseSensitive: false);
}

/// Die eine Ablehnung jedes Schreibwerkzeugs im Schreibvorgang (#231).
const abgelehnt = 'Nicht ausgeführt: in der App abgelehnt oder nicht rechtzeitig freigegeben.';

class SchreibPruefstand {
  SchreibPruefstand._(this.doppel, this.protokoll, this.freigaben, this.zugang, this._dienst, this.client, this._ordner);

  final MoodleDoppel doppel;
  final Protokoll protokoll;
  final Freigaben freigaben;
  final MoodleZugang zugang;
  final McpDienst _dienst;
  final McpTestClient client;
  final Directory _ordner;

  /// Startet das Doppel [doppel] und die App davor.
  static Future<SchreibPruefstand> starten(MoodleDoppel doppel, {Bestaetigungen stufe = Bestaetigungen.mittel}) async {
    await doppel.starten();
    final ordner = Directory.systemTemp.createTempSync('schreib-pruefstand-');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final profil = Profil(kennung: 'stabil', name: 'Test', adresse: doppel.basis.toString(), port: port, mcpName: 'test');
    final protokoll = Protokoll();
    final freigaben = Freigaben(protokoll, stufe: stufe);
    final zugang = await MoodleZugang.fuerTest(protokoll, doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort, schreibvorgaengeOrdner: '${ordner.path}/vorgaenge');
    final dienst = McpDienst(Einstellungen(profile: [profil]), zugang, protokoll, freigaben, '${ordner.path}/arbeit',
        profil: profil);
    await dienst.starten();
    final client = McpTestClient(port);
    await client.initialize();
    return SchreibPruefstand._(doppel, protokoll, freigaben, zugang, dienst, client, ordner);
  }

  Future<void> stoppen() async {
    await _dienst.stoppen();
    await client.schliessen();
    await doppel.stoppen();
    if (_ordner.existsSync()) _ordner.deleteSync(recursive: true);
  }

  /// Ruft [werkzeug] auf, ohne eine Freigabe zu beantworten. Fragt die App
  /// doch, wird abgelehnt und der Test scheitert, statt zu hängen.
  Future<String> ohneFreigabe(String werkzeug, Map<String, Object?> args) async {
    var gefragt = false;
    void ablehnen() {
      if (freigaben.aktuell == null) return;
      gefragt = true;
      scheduleMicrotask(() => freigaben.entscheiden(false));
    }

    freigaben.addListener(ablehnen);
    try {
      final antwort = await client.tool(werkzeug, args);
      expect(gefragt, isFalse, reason: 'Unerwartete Freigabe; Antwort: $antwort');
      return antwort;
    } finally {
      freigaben.removeListener(ablehnen);
    }
  }

  /// Ruft [werkzeug] auf, wartet auf die Freigabe, führt [waehrenddessen] aus,
  /// während sie offen ist, und entscheidet mit [ja].
  Future<({FreigabeAnfrage anfrage, String antwort})> mitFreigabe(
    String werkzeug,
    Map<String, Object?> args, {
    required bool ja,
    void Function()? waehrenddessen,
  }) async {
    final gefragt = Completer<FreigabeAnfrage>();
    void horchen() {
      final a = freigaben.aktuell;
      if (a != null && !gefragt.isCompleted) gefragt.complete(a);
    }

    freigaben.addListener(horchen);
    try {
      final antwort = client.tool(werkzeug, args);
      unawaited(antwort.then<void>((text) {
        if (!gefragt.isCompleted) gefragt.completeError(StateError('Ohne Freigabe geendet: $text'));
      }, onError: (Object fehler, StackTrace spur) {
        if (!gefragt.isCompleted) gefragt.completeError(fehler, spur);
      }));
      final anfrage = await gefragt.future;
      waehrenddessen?.call();
      freigaben.entscheiden(ja);
      return (anfrage: anfrage, antwort: await antwort);
    } finally {
      freigaben.removeListener(horchen);
    }
  }

  /// Offene Sperren nach unklarem Schreibausgang (E37).
  List<OffeneSperre> get sperren => offeneSperren(zugang);

  /// Die Zeilen des Protokolls der Art [art].
  List<String> zeilen(Art art) => [for (final e in protokoll.eintraege) if (e.art == art) e.text];
}
