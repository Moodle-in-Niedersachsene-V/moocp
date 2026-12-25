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
//
// Berichtsformat eines Auftrags mit mehreren Aktionen, verbindlich für den
// Schreibvorgang (#243): Die Antwort hat je Aktion genau eine Zeile
//
//   Aktion <n>: <status> – <beschreibung>
//
// ohne Einrückung. <n> ist die Stelle der Aktion im Auftrag, ab 1; <status> ist
// genau „ausgeführt", „gescheitert", „unklar" (gesendet, aber ohne Antwort)
// oder „nicht versucht"; nach einer unklaren Aktion folgt nur „nicht versucht".
// Die Beschreibung ist frei und darf mehrere Namen nennen. Geprüft mit
// [erwarteStatusJeAktion].
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/avatar/avatar_store.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/moodle/script_template.dart';
import 'package:moocp/protokoll.dart';

import '../mcp_client.dart';
import 'moodle_doppel.dart';

/// Prüft den Bericht nach einem Teilausfall: [antwort] hat zu jeder Aktion des
/// Auftrags genau eine Zeile im Format aus dem Dateikopf, und ihr Statusfeld ist
/// genau das aus [soll] (in der Reihenfolge des Auftrags). Aktionen werden nur an
/// ihrer Nummer erkannt, nie an Namen in der Beschreibung.
void erwarteStatusJeAktion(String antwort, List<AktionsStatus> soll) {
  final ist = <int, List<String>>{};
  for (final zeile in const LineSplitter().convert(antwort)) {
    final nummer = _aktionszeile.firstMatch(zeile);
    if (nummer == null) continue;
    // Ohne „ – <beschreibung>" steht die ganze Zeile da und passt zu keinem Status.
    final status = _statusfeld.firstMatch(nummer[2]!)?[1] ?? zeile;
    (ist[int.parse(nummer[1]!)] ??= []).add(status);
  }
  expect(ist, {for (final (i, s) in soll.indexed) i + 1: [s.wortlaut]}, reason: 'Status je Aktion in:\n$antwort');
}

final _aktionszeile = RegExp(r'^Aktion (\d+):(.*)$');
final _statusfeld = RegExp(r'^ (.+?) – \S');

/// Der Status einer Aktion, wie er wörtlich im Bericht steht.
enum AktionsStatus {
  ausgefuehrt('ausgeführt'),
  gescheitert('gescheitert'),
  unklar('unklar'),
  nichtVersucht('nicht versucht');

  const AktionsStatus(this.wortlaut);
  final String wortlaut;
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

  /// The working folder of the app.
  String get arbeitsordner => '${_ordner.path}/arbeit';

  /// Startet das Doppel [doppel] und die App davor.
  static Future<SchreibPruefstand> starten(MoodleDoppel doppel,
      {Bestaetigungen stufe = Bestaetigungen.mittel, Duration? angebotsFrist, String mcpName = 'test',
      List<ScriptOffer> Function(String profil)? scriptOffers, AvatarStore? avatars}) async {
    await doppel.starten();
    final ordner = Directory.systemTemp.createTempSync('schreib-pruefstand-');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final profil = Profil(kennung: 'stabil', name: 'Test', adresse: doppel.basis.toString(), port: port, mcpName: mcpName);
    final protokoll = Protokoll();
    final freigaben = Freigaben(protokoll, stufe: stufe);
    final zugang = await MoodleZugang.fuerTest(protokoll, doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort, schreibvorgaengeOrdner: '${ordner.path}/vorgaenge');
    final dienst = McpDienst(
      Einstellungen(profile: [profil]),
      zugang,
      protokoll,
      freigaben,
      '${ordner.path}/arbeit',
      profil: profil,
      fragenSicherungsOrdner: '${ordner.path}/sicherungen',
      sicherungsordner: '${ordner.path}/mbz',
      angebotsFrist: angebotsFrist ?? const Duration(seconds: 30),
      scriptOffers: scriptOffers,
      avatars: avatars,
    );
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

  /// The work folder of the app.
  String get workFolder => '${_ordner.path}/arbeit';

  /// Ordner für XML-Sicherungen vor dem Löschen von Fragen.
  String get sicherungsOrdner => '${_ordner.path}/sicherungen';

  /// Ordner für die Sicherungen (.mbz) der App.
  String get sicherungsOrdnerMbz => '${_ordner.path}/mbz';

  /// Die Zeilen des Protokolls der Art [art].
  List<String> zeilen(Art art) => [for (final e in protokoll.eintraege) if (e.art == art) e.text];
}
