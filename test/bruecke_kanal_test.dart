// Brücke und MCP-Dienst über einen echten Kanal (Unix-Socket in einem privaten
// Ordner, unter Windows die echte Named Pipe mit je Test eigenem Namen): Das Profil wählt die Brücke mit ihrem Argument, jedes Profil hat
// seinen eigenen Endpunkt, die Brücke findet die App nach einem Neustart
// wieder, es gibt keinen Port auf 127.0.0.1 und keinen Schlüssel mehr, eine
// Gegenseite mit fremder Kennung wird abgewiesen, bevor sie etwas anfragen
// kann, und das Ende einer Verbindung bricht einen laufenden Aufruf ab (der
// Dialog einer Freigabe schließt sich, E4).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/bruecke.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/mcp/kanal_windows.dart' show WindowsKanal;
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/notbremse.dart';

class _WartendeQuelle implements WerkzeugQuelle {
  final angefangen = Completer<void>();
  final abgebrochen = Completer<void>();

  @override
  List<WerkzeugBeschreibung> werkzeuge(Profil profil) => [
    const WerkzeugBeschreibung(
      name: 'probe_warten',
      beschreibung: 'Wartet, bis der Aufruf abgebrochen wird.',
      eingabeSchema: {'type': 'object', 'properties': <String, Object?>{}},
    ),
  ];

  @override
  Future<String> aufrufen(WerkzeugAufruf aufruf) async {
    angefangen.complete();
    await aufruf.abbruch;
    abgebrochen.complete();
    return 'abgebrochen';
  }
}

Profil _profil(String kennung, String name, String mcpName, int port) =>
    Profil(kennung: kennung, name: name, adresse: 'https://moodle.schule.example', port: port, mcpName: mcpName);

String zeile(Object n) => '${jsonEncode(n)}\n';

/// A bridge as an AI tool starts it: its input, every answer in [aus], the
/// same answers as a stream in [antworten], and its end.
typedef _Bruecke = ({
  Bruecke bruecke,
  StreamController<List<int>> ein,
  List<Map> aus,
  Stream<Map> antworten,
  Future<void> fertig,
});

int _zaehler = 0;

void main() {
  late Directory wurzel;
  late KanalOrt kanal;
  final dienste = <McpDienst>[];
  late Protokoll protokoll;
  late String sfx;

  /// Der Profilname dieses Tests: unter Windows mit Zusatz, weil der Name einer
  /// Pipe dem ganzen Rechner gehört (eine laufende App darf nicht stören).
  String n(String basis) => Platform.isWindows ? '$basis-zz$pid-$sfx' : basis;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('moocp_bruecke_kanal_');
    sfx = '${_zaehler++}';
    kanal = Platform.isWindows ? WindowsKanal() : UnixKanal(ketten: () => [[p.join(wurzel.path, 'k')]]);
    protokoll = Protokoll();
  });
  tearDown(() async {
    for (final d in dienste) {
      await d.stoppen();
    }
    dienste.clear();
    wurzel.deleteSync(recursive: true);
  });

  Future<McpDienst> starten(Profil profil, {KanalOrt? ort, List<WerkzeugQuelle> quellen = const []}) async {
    final d = McpDienst(
      Einstellungen(profile: [profil]),
      MoodleZugang(protokoll),
      protokoll,
      Freigaben(protokoll),
      wurzel.path,
      profil: profil,
      kanal: ort ?? kanal,
      werkzeugquellen: quellen,
    );
    dienste.add(d);
    await d.starten();
    return d;
  }

  /// Eine Brücke zum Profil [name], wie ein KI-Werkzeug sie startet.
  _Bruecke bruecke(
    String name, {
    KanalOrt? ort,
  }) {
    final aus = <Map>[];
    // Closed by the callers of this helper (every test ends with `await b.ein.close()`).
    // ignore: close_sinks
    final ein = StreamController<List<int>>();
    // Lives as long as the test; nobody waits for its end.
    // ignore: close_sinks
    final antworten = StreamController<Map>.broadcast();
    final b = Bruecke(
      verbinden: () => (ort ?? kanal).verbinden(name),
      listeHolen: () async => null,
      appStarten: () async => false,
      ausgabe: (z) {
        final n = jsonDecode(z) as Map;
        aus.add(n);
        antworten.add(n);
      },
    );
    return (bruecke: b, ein: ein, aus: aus, antworten: antworten.stream, fertig: b.laufen(ein.stream));
  }

  Future<Map> aufruf(
    _Bruecke b,
    int id,
    String methode, [
    Map<String, Object?>? params,
  ]) {
    // Listening before sending: the answer is the event the test waits for
    // (#496); only the emergency brake ends the wait.
    final antwort = b.antworten.firstWhere((n) => n['id'] == id);
    b.ein.add(utf8.encode(zeile({'jsonrpc': '2.0', 'id': id, 'method': methode, 'params': ?params})));
    return bisEreignis(
      antwort,
      was: 'The answer to $methode ($id)',
      diagnose: () => 'answers: ${b.aus}\nLog:\n${protokoll.eintraege.map((e) => e.text).join('\n')}',
    );
  }

  /// Waits until [quelle] starts the call [id] of [b]; fails at once with the
  /// answer if the bridge answers the call first (#486).
  Future<void> bisAngefangen(_Bruecke b, _WartendeQuelle quelle, int id) => bisEreignis(
    quelle.angefangen.future,
    was: 'The tool call $id reaching the tool source',
    frueherAusgang: b.antworten.firstWhere((n) => n['id'] == id),
    diagnose: () => 'answers: ${b.aus}\nLog:\n${protokoll.eintraege.map((e) => e.text).join('\n')}',
  );

  /// Waits until the call of [quelle] is aborted.
  Future<void> bisAbgebrochen(_Bruecke b, _WartendeQuelle quelle) => bisEreignis(
    quelle.abgebrochen.future,
    was: 'The abort reaching the tool source',
    diagnose: () => 'answers: ${b.aus}\nLog:\n${protokoll.eintraege.map((e) => e.text).join('\n')}',
  );

  Map<String, Object?> anmelden() => {
    'protocolVersion': '2025-06-18',
    'capabilities': <String, Object?>{},
    'clientInfo': {'name': 'test-client', 'version': '1'},
  };

  String text(Map antwort) => ((antwort['result'] as Map)['content'] as List).map((e) => (e as Map)['text']).join('\n');

  test('das Profil wählt die Brücke: --profil moodle-test erreicht nur den Server dieses Profils', () async {
    await starten(_profil('standard', 'Moodle', n('moodle'), 47811));
    await starten(_profil('k2', 'Moodle Test', n('moodle-test'), 47812));

    final a = bruecke(n('moodle'));
    await aufruf(a, 1, 'initialize', anmelden());
    expect(text(await aufruf(a, 2, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}})),
        contains('Profil: Moodle (${n('moodle')})'));
    final b = bruecke(n('moodle-test'));
    await aufruf(b, 1, 'initialize', anmelden());
    final status = text(await aufruf(b, 2, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}}));
    expect(status, contains('Profil: Moodle Test (${n('moodle-test')})'));
    expect(status, contains('Verbunden über: test-client 1'), reason: 'der Name des KI-Werkzeugs steht weiter im Status');
    await a.ein.close();
    await b.ein.close();
    await Future.wait([a.fertig, b.fertig]);
  });

  test('der Name des KI-Werkzeugs steht im Protokoll', () async {
    await starten(_profil('standard', 'Moodle', n('moodle'), 47811));
    final b = bruecke(n('moodle'));
    await aufruf(b, 1, 'initialize', anmelden());
    await aufruf(b, 2, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}});
    expect(protokoll.eintraege.map((e) => e.text), contains('KI-Werkzeug verbunden: test-client 1'));
    await b.ein.close();
    await b.fertig;
  });

  test('nach einem Neustart der App findet die Brücke sie wieder; der Client merkt nur den Aufruf dazwischen', () async {
    final profil = _profil('standard', 'Moodle', n('moodle'), 47811);
    final erste = await starten(profil);
    final b = bruecke(n('moodle'));
    await aufruf(b, 1, 'initialize', anmelden());
    expect(text(await aufruf(b, 2, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}})), contains('Profil'));

    await erste.stoppen();
    dienste.remove(erste);
    // Die letzte Instanz der Pipe schließt asynchron; der neue Start (eine neue
    // App) scheitert, solange noch eine offen ist, und versucht es dann wieder,
    // until it works, up to the emergency brake (#502).
    final seit = Stopwatch()..start();
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        await starten(profil);
        break;
      } on KanalFehler {
        if (seit.elapsed >= notbremse) rethrow;
      }
    }

    final nach = await aufruf(b, 3, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}});
    expect(text(nach), contains('Profil: Moodle (${n('moodle')})'));
    await b.ein.close();
    await b.fertig;
  });

  test('läuft die App nicht, sagt die Brücke es, und ohne Starten bleibt es dabei', () async {
    final b = bruecke(n('moodle'));
    await aufruf(b, 1, 'initialize', anmelden());
    final r = await aufruf(b, 2, 'tools/call', {'name': 'status', 'arguments': <String, Object?>{}});
    expect((r['result'] as Map)['isError'], isTrue);
    await b.ein.close();
    await b.fertig;
  });

  test('es gibt keinen Port auf 127.0.0.1: weder der des Profils noch ein Schlüssel öffnet etwas', () async {
    final frei = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = frei.port;
    await frei.close();
    await starten(_profil('standard', 'Moodle', n('moodle'), port));
    // Der Port des Profils ist frei: Er wäre sonst vom MCP-Server belegt.
    final nochmal = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await nochmal.close();
    // Und niemand antwortet dort, auch nicht mit einem Schlüssel von früher.
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    await expectLater(
      () async {
        final r = await http.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
        r.headers.set('Authorization', 'Bearer alter-schluessel');
        await r.close();
      }(),
      throwsA(isA<SocketException>()),
    );
  });

  test('eine Gegenseite mit fremder Kennung wird abgewiesen, bevor sie etwas fragen kann', skip: Platform.isWindows ? 'POSIX: Unix-Socket und Kennung; ein zweites Konto gibt es nicht' : null, () async {
    final streng = UnixKanal(
      ketten: () => [[p.join(wurzel.path, 'k')]],
      gegenstelle: (s, uid) => gegenstelleDesKontos(s, uid + 1),
    );
    await starten(_profil('standard', 'Moodle', n('moodle'), 47811), ort: streng);
    final s = await Socket.connect(
      InternetAddress(p.join(wurzel.path, 'k', 'moodle.sock'), type: InternetAddressType.unix),
      0,
    );
    unawaited(s.done.then<void>((_) {}, onError: (_) {}));
    try {
      s.write(zeile({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': anmelden()}));
      s.write(zeile({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/call', 'params': {'name': 'status', 'arguments': {}}}));
      await s.flush();
    } on SocketException {
      // schon geschlossen
    }
    // The app closes the rejected connection; a reset counts as closed too.
    // Without the end the test fails instead of passing on a timeout: a late
    // answer would otherwise go unseen (#486).
    final bekommen = await bisEreignis(
      s.toList().then((d) => d, onError: (Object e) => e is SocketException ? <Uint8List>[] : throw e),
      was: 'The app closing the rejected connection',
      diagnose: () => protokoll.eintraege.map((e) => e.text).join('\n'),
    );
    s.destroy();
    expect(bekommen, isEmpty, reason: 'weder eine Antwort noch ein Wort über Werkzeuge');
    expect(protokoll.eintraege.where((e) => e.text.contains('MCP-Verbindung abgewiesen')), isNotEmpty);
    expect(protokoll.eintraege.map((e) => e.text), isNot(contains(startsWith('KI-Werkzeug verbunden'))));
  });

  test('endet die Verbindung, bricht der laufende Aufruf ab (ein offener Freigabedialog schließt sich)', () async {
    final quelle = _WartendeQuelle();
    await starten(_profil('standard', 'Moodle', n('moodle'), 47811), quellen: [quelle]);
    final b = bruecke(n('moodle'));
    await aufruf(b, 1, 'initialize', anmelden());
    b.ein.add(utf8.encode(zeile({
      'jsonrpc': '2.0', 'id': 2, 'method': 'tools/call', 'params': {'name': 'probe_warten', 'arguments': <String, Object?>{}},
    })));
    await bisAngefangen(b, quelle, 2);
    // Der Client beendet die Brücke (sein Zeitlimit, ein Abbruch durch die Lehrkraft).
    await b.ein.close();
    await b.fertig;
    await bisAbgebrochen(b, quelle);
  });

  test('ein Abbruch des Clients wird an die App weitergegeben', () async {
    final quelle = _WartendeQuelle();
    await starten(_profil('standard', 'Moodle', n('moodle'), 47811), quellen: [quelle]);
    final b = bruecke(n('moodle'));
    await aufruf(b, 1, 'initialize', anmelden());
    b.ein.add(utf8.encode(zeile({
      'jsonrpc': '2.0', 'id': 2, 'method': 'tools/call', 'params': {'name': 'probe_warten', 'arguments': <String, Object?>{}},
    })));
    await bisAngefangen(b, quelle, 2);
    b.ein.add(utf8.encode(zeile({
      'jsonrpc': '2.0', 'method': 'notifications/cancelled', 'params': {'requestId': 2, 'reason': 'Zeitlimit'},
    })));
    await bisAbgebrochen(b, quelle);
    await b.ein.close();
    await b.fertig;
  });
}
