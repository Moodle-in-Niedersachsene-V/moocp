// Lebenszyklus und Zeitgrenzen (Schnittstelle v2, E42, #436):
// - MCP-Benachrichtigungen `notifications/moocp/ende` (Ende der App / Beenden
//   eines Plugins) und `notifications/moocp/profil` (`angemeldet`, `abgemeldet`,
//   `ausgeschaltet`, `entfernt`) an laufende Plugins.
// - Hartes Beenden nach kurzer Frist (Vorgabe 3 s), wenn das Plugin nach
//   `ende` und Ende der Standardeingabe weiterläuft.
// - Zeitgrenze je Werkzeug (`_meta['moocp/zeitgrenze']`) und Aktion
//   (`zeitgrenze`): Vorgabe 300 s (5 min), Werte über 3600 gelten als 3600.
// - Wartezeit auf die Lehrkraft (Dialog, Freigabe, Zusatzadressen-Freigabe,
//   Datenschutzwarnung) zählt nicht mit (Uhr angehalten).
// - Nach Ablauf: `notifications/cancelled` an das Plugin, Token ungültig (403),
//   erteilte ungenutzte Freigabekennung verfallen (403), fester Fehlertext an
//   die KI. Alle Zeitgrenzen-Tests mit injizierbarer Uhr (`FakeZeit`).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/datenschutzwarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/plugin/zeitgrenze.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/fake_zeit.dart';
import 'hilfen/moodle_doppel.dart';

class _TestKontext implements AufrufKontext {
  _TestKontext(
    this.protokoll,
    this.arbeitsordner, {
    MoodleZugang? moodle,
    this.freigabeHandler,
    this.warnungHandler,
  }) : moodle = moodle ?? MoodleZugang(protokoll);

  @override
  final Protokoll protokoll;

  @override
  final String arbeitsordner;

  @override
  final MoodleZugang moodle;

  final Future<PluginFreigabeAusgang> Function(Future<void> abbruch)? freigabeHandler;
  final Future<DatenschutzAusgang> Function(Future<void> abbruch)? warnungHandler;

  @override
  String? get testDialogantworten => null;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async => (text: 'ok', fehlgeschlagen: false);

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    List<ApprovalOperation> operations = const [],
    String? protokolltitel,
    int? laufKurs,
  }) async => freigabeHandler != null ? freigabeHandler!(abbruch) : PluginFreigabeAusgang.freigegeben;

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => CodewarnungAusgang.abgelehnt;

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => warnungHandler != null ? warnungHandler!(abbruch) : DatenschutzAusgang.senden;
}

class _FakeProzess implements Process {
  _FakeProzess({this.beendenBeiStdin = true}) {
    _stdinController.stream.listen(
      (_) {},
      onDone: () {
        stdinGeschlossen = true;
        if (beendenBeiStdin && !_exit.isCompleted) _exit.complete(0);
      },
    );
  }

  final bool beendenBeiStdin;
  bool stdinGeschlossen = false;
  bool getoetet = false;
  // Closed by the code under test through `stdin.close()`, which triggers onDone above.
  // ignore: close_sinks
  final _stdinController = StreamController<List<int>>();
  // ignore: close_sinks
  late final IOSink _stdinSink = IOSink(_stdinController.sink);
  final _exit = Completer<int>();

  void beendenMit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    getoetet = true;
    beendenMit(-1);
    return true;
  }

  @override
  int get pid => 999999;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  IOSink get stdin => _stdinSink;

  @override
  Stream<List<int>> get stdout => const Stream.empty();
}

Future<Map<String, dynamic>> _post(
  Uri adresse,
  String pfad,
  Map<String, Object?> daten, {
  required String schluessel,
  String? aufruf,
}) async {
  final http = HttpClient();
  try {
    final req = await http.postUrl(adresse.resolve(pfad));
    req.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $schluessel')
      ..contentType = ContentType.json;
    if (aufruf != null) req.headers.set(aufrufKopf, aufruf);
    req.add(utf8.encode(jsonEncode(daten)));
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return {'status': res.statusCode, 'body': jsonDecode(text)};
  } finally {
    http.close(force: true);
  }
}

/// Legt einen gültigen Plugin-Ordner an, der mit einem Fake-Starter läuft.
Future<({Directory ordner, PluginEintrag eintrag, Plugins plugins})> _pluginVorbereiten({
  required Directory wurzel,
  required String kurzname,
  required Profil profil,
  bool werkzeuge = true,
  List<Map<String, Object?>> aktionen = const [],
  List<Map<String, Object?>> zusatzadressen = const [],
}) async {
  final ordner = Directory(p.join(wurzel.path, kurzname))..createSync(recursive: true);
  File(p.join(ordner.path, 'prog.bin')).writeAsStringSync('stub');
  File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(
    jsonEncode({
      'name': 'Test $kurzname',
      'kurzname': kurzname,
      'version': '2.0.0',
      'schnittstelle': 2,
      'werkzeuge': werkzeuge,
      'programm': 'prog.bin',
      'herkunft': 'Test',
      if (aktionen.isNotEmpty) 'aktionen': aktionen,
      if (zusatzadressen.isNotEmpty) 'zusatzadressen': zusatzadressen,
    }),
  );
  final einstellungen = EinstellungenOhneDatei(profile: [profil]);
  final plugins = await Plugins.laden(einstellungen, Protokoll(), wurzel);
  final e = plugins.eintraege.singleWhere((x) => x.beschreibung?.kurzname == kurzname);
  await plugins.entscheiden(e, zugestimmt: true, profile: {profil.kennung});
  return (ordner: ordner, eintrag: e, plugins: plugins);
}

void main() {
  group('AufrufUhr', () {
    test('löst genau nach der Frist aus und stoppt sauber', () async {
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      var abgelaufen = false;
      final uhr = AufrufUhr(
        frist: const Duration(seconds: 10),
        beiAblauf: () => abgelaufen = true,
        jetzt: jetzt,
        timer: zeit.fabrik,
      );

      await zeit.vor(const Duration(seconds: 9));
      expect(abgelaufen, isFalse);
      expect(uhr.abgelaufen, isFalse);

      await zeit.vor(const Duration(seconds: 1));
      expect(abgelaufen, isTrue);
      expect(uhr.abgelaufen, isTrue);
    });

    test('hält während Wartezeit auf die Lehrkraft an und läuft danach mit Restzeit weiter', () async {
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      var abgelaufen = false;
      final uhr = AufrufUhr(
        frist: const Duration(seconds: 10),
        beiAblauf: () => abgelaufen = true,
        jetzt: jetzt,
        timer: zeit.fabrik,
      );

      await zeit.vor(const Duration(seconds: 4));
      expect(abgelaufen, isFalse);

      uhr.anhalten();
      // 20 Minuten warten (weit länger als 10 s Frist): darf nicht ablaufen.
      await zeit.vor(const Duration(minutes: 20));
      expect(abgelaufen, isFalse);

      uhr.fortsetzen();
      // Noch 5 s von 6 s Restzeit: läuft weiter.
      await zeit.vor(const Duration(seconds: 5));
      expect(abgelaufen, isFalse);

      // Letzte Sekunde: läuft ab.
      await zeit.vor(const Duration(seconds: 1));
      expect(abgelaufen, isTrue);
    });

    test('stoppen verhindert späteren Ablauf', () async {
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      var abgelaufen = false;
      final uhr = AufrufUhr(
        frist: const Duration(seconds: 5),
        beiAblauf: () => abgelaufen = true,
        jetzt: jetzt,
        timer: zeit.fabrik,
      );

      await zeit.vor(const Duration(seconds: 2));
      uhr.stoppen();
      await zeit.vor(const Duration(seconds: 10));
      expect(abgelaufen, isFalse);
      expect(uhr.abgelaufen, isFalse);
    });
  });

  group('Zeitgrenze je Werkzeug (_meta["moocp/zeitgrenze"]) und Aktion', () {
    test('Vorgabe 300 s, Werte über 3600 gelten als 3600, ungültige werfen PluginFehler', () {
      expect(werkzeugZeitgrenzeAusMeta(null), const Duration(seconds: 300));
      expect(werkzeugZeitgrenzeAusMeta(const {}), const Duration(seconds: 300));
      expect(werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: 45}), const Duration(seconds: 45));
      expect(werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: 3600}), const Duration(seconds: 3600));
      expect(werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: 7200}), const Duration(seconds: 3600));

      expect(() => werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: 0}), throwsA(isA<PluginFehler>()));
      expect(() => werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: -5}), throwsA(isA<PluginFehler>()));
      expect(() => werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: '60'}), throwsA(isA<PluginFehler>()));
      expect(() => werkzeugZeitgrenzeAusMeta(const {metaZeitgrenze: 1.5}), throwsA(isA<PluginFehler>()));
    });

    test('PluginVerbindung liest moocp/zeitgrenze aus tools/list und Aktionen', () async {
      final port = await freierPort();
      const schluessel = 'zeit-meta-schluessel';
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'zeit', version: '1.0.0'));
          s.registerTool(
            'zeit_standard',
            description: 'Ohne Zeitgrenze',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.registerTool(
            'zeit_kurz',
            description: '42 Sekunden',
            inputSchema: JsonSchema.object(properties: {}),
            meta: const {metaZeitgrenze: 42},
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.registerTool(
            'zeit_lang',
            description: 'Gekappt auf 3600',
            inputSchema: JsonSchema.object(properties: {}),
            meta: const {metaZeitgrenze: 9999},
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          return s;
        },
        host: '127.0.0.1',
        port: port,
        path: '/mcp',
        enableJsonResponse: true,
        allowedHosts: const {'127.0.0.1', 'localhost'},
        authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
      );
      await server.start();
      try {
        final v = await PluginVerbindung.verbinden(
          port: port,
          schluessel: schluessel,
          kurzname: 'zeit',
          vergeben: const {},
          frist: const Duration(seconds: 5),
          aktionen: const [
            PluginAktion(kennung: 'lauf', text: 'Lauf', fuerKi: true, zeitgrenze: 120),
          ],
          pluginName: 'Zeit',
        );
        try {
          expect(v.zeitgrenzeFuer('zeit_standard'), const Duration(seconds: 300));
          expect(v.zeitgrenzeFuer('zeit_kurz'), const Duration(seconds: 42));
          expect(v.zeitgrenzeFuer('zeit_lang'), const Duration(seconds: 3600));
          expect(v.zeitgrenzeFuer('zeit_lauf'), const Duration(seconds: 120));
        } finally {
          await v.schliessen();
        }
      } finally {
        await server.stop();
      }
    });
  });

  group('Lebenszyklus-Benachrichtigungen (ende, profil) und hartes Beenden', () {
    test('notifications/moocp/profil (alle vier Zustände) und notifications/moocp/ende erreichen laufende Plugins', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_lebenszyklus_');
      final profil = beispielProfil('p1', 'moodle', 47891);
      final protokoll = Protokoll();
      final erhalten = <({String method, Map<String, dynamic>? params})>[];
      StreamableMcpServer? mcpServer;
      _FakeProzess? fakeProzess;
      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'leben', profil: profil, werkzeuge: false);
        final laufende = LaufendePlugins(
          protokoll,
          beendenFrist: const Duration(milliseconds: 200),
          profile: () => [(profil: profil, kontext: _TestKontext(protokoll, tmp.path))],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            final schluessel = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'leben', version: '1.0.0'));
                s.server.setNotificationHandler<JsonRpcNotification>(
                  nachrichtEnde,
                  (n) async => erhalten.add((method: nachrichtEnde, params: n.params)),
                  (params, meta) => JsonRpcNotification(method: nachrichtEnde, params: params, meta: meta),
                );
                s.server.setNotificationHandler<JsonRpcNotification>(
                  nachrichtProfil,
                  (n) async => erhalten.add((method: nachrichtProfil, params: n.params)),
                  (params, meta) => JsonRpcNotification(method: nachrichtProfil, params: params, meta: meta),
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
            );
            await mcpServer!.start();
            return fakeProzess = _FakeProzess(beendenBeiStdin: false);
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});
        expect(laufende.laeuft(vor.eintrag), isTrue);

        await laufende.profilAngemeldet(profil);
        await laufende.profilAbgemeldet(profil);
        await vor.plugins.profilSchalten(vor.eintrag, profil.kennung, false);
        await FakeZeit.bis(() => erhalten.length >= 3);
        // Für `entfernt` wieder einschalten: nur im Profil eingeschaltete Plugins
        // bekommen `entfernt` (Stand unmittelbar vor dem Entfernen).
        await vor.plugins.profilSchalten(vor.eintrag, profil.kennung, true);
        await laufende.profilEntfernt(profil.kennung, mcpName: profil.mcpName);
        await laufende.beenden();

        expect(
          erhalten.map((e) => (e.method, e.params?['profil'], e.params?['zustand'])).toList(),
          [
            (nachrichtProfil, 'moodle', 'angemeldet'),
            (nachrichtProfil, 'moodle', 'abgemeldet'),
            (nachrichtProfil, 'moodle', 'ausgeschaltet'),
            (nachrichtProfil, 'moodle', 'entfernt'),
            (nachrichtEnde, null, null),
          ],
        );
        // Plugin hat stdin-Ende ignoriert -> hart beendet nach Frist.
        expect(fakeProzess!.stdinGeschlossen, isTrue);
        expect(fakeProzess!.getoetet, isTrue);
      } finally {
        await mcpServer?.stop();
        await ordnerLoeschen(tmp);
      }
    });
  });

  group('Zeitgrenzen zur Laufzeit (FakeZeit)', () {
    test('Ablauf: notifications/cancelled, Token 403, erteilte Freigabekennung 403, fester Fehlertext an die KI', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_ablauf_');
      final profil = beispielProfil('p1', 'moodle', 47892);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      StreamableMcpServer? mcpServer;
      var cancelled = false;
      String? tokenImAufruf;
      String? kennungImAufruf;
      Uri? appUri;
      String? schluesselImAufruf;
      final werkzeugGestartet = Completer<void>();
      final werkzeugEnde = Completer<void>();
      final doppel = MoodleDoppel();
      await doppel.starten();

      try {
        final vor = await _pluginVorbereiten(
          wurzel: tmp,
          kurzname: 'langsam',
          profil: profil,
          zusatzadressen: [
            {'muster': '/mod/test/speichern.php', 'art': 'schreiben', 'grund': 'Speichert Testdaten.'},
          ],
        );
        final moodle = await MoodleZugang.fuerTest(
          protokoll,
          doppel.basis,
          benutzer: MoodleDoppel.benutzer,
          passwort: MoodleDoppel.passwort,
        );
        final kontext = _TestKontext(protokoll, tmp.path, moodle: moodle);

        final laufende = LaufendePlugins(
          protokoll,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: kontext)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            schluesselImAufruf = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'langsam', version: '1.0.0'));
                s.registerTool(
                  'langsam_haengt',
                  description: 'Hängt 10 s',
                  inputSchema: JsonSchema.object(properties: {}),
                  meta: const {metaZeitgrenze: 10},
                  callback: (args, extra) async {
                    tokenImAufruf = extra.meta?[metaAufruf] as String?;
                    final moocp = s.server.getClientCapabilities()?.experimental?['moocp'];
                    if (moocp is Map && moocp['adresse'] is String) {
                      appUri = Uri.parse(moocp['adresse'] as String);
                    }
                    // Erteilte, noch nicht genutzte Schreib-Freigabekennung holen:
                    final fr = await _post(
                      appUri!,
                      pfadZusatzFreigabe,
                      {
                        'methode': 'POST',
                        'pfad': '/mod/test/speichern.php',
                        'felder': [
                          {'name': 'a', 'wert': '1'},
                        ],
                        'titel': 'Speichern',
                        'zusammenfassung': 'Test',
                      },
                      schluessel: schluesselImAufruf!,
                      aufruf: tokenImAufruf,
                    );
                    kennungImAufruf = (fr['body'] as Map)['kennung'] as String?;
                    extra.signal.onAbort.listen((_) {
                      cancelled = true;
                      if (!werkzeugEnde.isCompleted) werkzeugEnde.complete();
                    });
                    if (!werkzeugGestartet.isCompleted) werkzeugGestartet.complete();
                    await werkzeugEnde.future;
                    return CallToolResult.fromContent([const TextContent(text: 'GEHEIMER_PLUGIN_TEXT')]);
                  },
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluesselImAufruf',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});

        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'langsam_haengt',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );

        await werkzeugGestartet.future;
        expect(tokenImAufruf, isNotNull);
        expect(kennungImAufruf, isNotNull);

        // 10 Sekunden vorstellen -> Zeitgrenze abgelaufen!
        final fehlerGeprueft = expectLater(
          aufrufFuture,
          throwsA(
            isA<MoodleFehler>()
                .having((e) => e.meldung, 'meldung', contains('Zeitgrenze'))
                .having((e) => e.meldung, 'meldung', isNot(contains('GEHEIMER_PLUGIN_TEXT'))),
          ),
        );
        await zeit.vor(const Duration(seconds: 10));
        await fehlerGeprueft;

        await FakeZeit.bis(() => cancelled);
        expect(cancelled, isTrue);

        // Token ist ungültig (403).
        final nachToken = await _post(
          appUri!,
          pfadArbeitsordner,
          const {},
          schluessel: schluesselImAufruf!,
          aufruf: tokenImAufruf,
        );
        expect(nachToken['status'], HttpStatus.forbidden);

        // Erteilte, noch ungenutzte Freigabekennung ist verfallen (403).
        final nachFreigabe = await _post(
          appUri!,
          pfadZusatzSchreiben,
          {
            'kennung': kennungImAufruf,
            'methode': 'POST',
            'pfad': '/mod/test/speichern.php',
            'felder': [
              {'name': 'a', 'wert': '1'},
            ],
          },
          schluessel: schluesselImAufruf!,
          aufruf: tokenImAufruf,
        );
        expect(nachFreigabe['status'], HttpStatus.forbidden);

        await laufende.beenden();
      } finally {
        if (!werkzeugEnde.isCompleted) werkzeugEnde.complete();
        await mcpServer?.stop();
        await doppel.stoppen();
        await ordnerLoeschen(tmp);
      }
    });

    test('Wartezeit auf einen Dialog des Plugins zählt nicht zur Zeitgrenze', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_dialog_');
      final profil = beispielProfil('p1', 'moodle', 47893);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      final dialoge = PluginDialoge();
      StreamableMcpServer? mcpServer;
      String? schluesselImAufruf;
      final werkzeugBegonnen = Completer<void>();
      final nachDialogWeiter = Completer<void>();

      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'dialogp', profil: profil);
        final kontext = _TestKontext(protokoll, tmp.path);

        final laufende = LaufendePlugins(
          protokoll,
          dialoge: dialoge,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: kontext)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            schluesselImAufruf = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'dialogp', version: '1.0.0'));
                s.registerTool(
                  'dialogp_fragt',
                  description: 'Öffnet Dialog',
                  inputSchema: JsonSchema.object(properties: {}),
                  meta: const {metaZeitgrenze: 10},
                  callback: (args, extra) async {
                    final token = extra.meta?[metaAufruf] as String?;
                    final moocp = s.server.getClientCapabilities()?.experimental?['moocp'];
                    final appUri = Uri.parse((moocp as Map)['adresse'] as String);
                    if (!werkzeugBegonnen.isCompleted) werkzeugBegonnen.complete();
                    await nachDialogWeiter.future;
                    await _post(
                      appUri,
                      pfadHinweis,
                      {'titel': 'Hinweis', 'text': 'Bitte warten'},
                      schluessel: schluesselImAufruf!,
                      aufruf: token,
                    );
                    return CallToolResult.fromContent([const TextContent(text: 'fertig nach Dialog')]);
                  },
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluesselImAufruf',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});

        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'dialogp_fragt',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );

        await werkzeugBegonnen.future;
        // 4 Sekunden Arbeitszeit vergehen:
        await zeit.vor(const Duration(seconds: 4));
        nachDialogWeiter.complete();

        // Warten, bis der Dialog offen ist:
        await FakeZeit.bis(() => dialoge.aktuell != null);

        // 20 Minuten Wartezeit auf die Lehrkraft (weit mehr als 10 s Zeitgrenze):
        await zeit.vor(const Duration(minutes: 20));
        expect(dialoge.aktuell, isNotNull);

        // Lehrkraft bestätigt den Dialog:
        dialoge.beantworten(dialoge.aktuell!, const {'bestaetigt': true});

        // Plugin antwortet sofort (innerhalb der verbleibenden 6 s):
        expect(await aufrufFuture, 'fertig nach Dialog');

        await laufende.beenden();
      } finally {
        if (!nachDialogWeiter.isCompleted) nachDialogWeiter.complete();
        await mcpServer?.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('Wartezeit auf eine Freigabe zählt nicht zur Zeitgrenze', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_freigabe_');
      final profil = beispielProfil('p1', 'moodle', 47894);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      StreamableMcpServer? mcpServer;
      String? schluesselImAufruf;
      final freigabeOffen = Completer<void>();
      final freigabeAntwort = Completer<PluginFreigabeAusgang>();

      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'freigp', profil: profil);
        final kontext = _TestKontext(
          protokoll,
          tmp.path,
          freigabeHandler: (abbruch) {
            if (!freigabeOffen.isCompleted) freigabeOffen.complete();
            return freigabeAntwort.future;
          },
        );

        final laufende = LaufendePlugins(
          protokoll,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: kontext)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            schluesselImAufruf = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'freigp', version: '1.0.0'));
                s.registerTool(
                  'freigp_fragt',
                  description: 'Bittet um Freigabe',
                  inputSchema: JsonSchema.object(properties: {}),
                  meta: const {metaZeitgrenze: 10},
                  callback: (args, extra) async {
                    final token = extra.meta?[metaAufruf] as String?;
                    final moocp = s.server.getClientCapabilities()?.experimental?['moocp'];
                    final appUri = Uri.parse((moocp as Map)['adresse'] as String);
                    await _post(
                      appUri,
                      pfadFreigabe,
                      {'titel': 'Aktion', 'zusammenfassung': 'Bitte freigeben'},
                      schluessel: schluesselImAufruf!,
                      aufruf: token,
                    );
                    return CallToolResult.fromContent([const TextContent(text: 'freigegeben')]);
                  },
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluesselImAufruf',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});

        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'freigp_fragt',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );

        await freigabeOffen.future;
        await zeit.vor(const Duration(minutes: 25));
        freigabeAntwort.complete(PluginFreigabeAusgang.freigegeben);

        expect(await aufrufFuture, 'freigegeben');

        await laufende.beenden();
      } finally {
        if (!freigabeAntwort.isCompleted) freigabeAntwort.complete(PluginFreigabeAusgang.abgebrochen);
        await mcpServer?.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('Wartezeit auf eine Datenschutzwarnung zählt nicht zur Zeitgrenze', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_ds_');
      final profil = beispielProfil('p1', 'moodle', 47896);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      StreamableMcpServer? mcpServer;
      String? schluesselImAufruf;
      final warnungOffen = Completer<void>();
      final warnungAntwort = Completer<DatenschutzAusgang>();

      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'dsp', profil: profil);
        final kontext = _TestKontext(
          protokoll,
          tmp.path,
          warnungHandler: (abbruch) {
            if (!warnungOffen.isCompleted) warnungOffen.complete();
            return warnungAntwort.future;
          },
        );

        final laufende = LaufendePlugins(
          protokoll,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: kontext)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            schluesselImAufruf = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'dsp', version: '1.0.0'));
                s.registerTool(
                  'dsp_name',
                  description: 'Antwort mit Name',
                  inputSchema: JsonSchema.object(properties: {}),
                  meta: const {metaZeitgrenze: 10},
                  callback: (args, extra) async =>
                      CallToolResult.fromContent([const TextContent(text: 'Hallo Erika Mustermann')]),
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluesselImAufruf',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});
        laufende.pruefung.namenHinzufuegen('dsp', ['Erika Mustermann']);

        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'dsp_name',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );

        await warnungOffen.future;
        // 25 Minuten auf Entscheidung warten: Zeitgrenze (10 s) darf nicht ablaufen.
        await zeit.vor(const Duration(minutes: 25));
        warnungAntwort.complete(DatenschutzAusgang.senden);

        expect(await aufrufFuture, 'Hallo Erika Mustermann');

        await laufende.beenden();
      } finally {
        if (!warnungAntwort.isCompleted) warnungAntwort.complete(DatenschutzAusgang.sperren);
        await mcpServer?.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('Aktion der Lehrkraft (aktionAusfuehren) respektiert zeitgrenze und bricht ab', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_aktion_');
      final profil = beispielProfil('p1', 'moodle', 47895);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      StreamableMcpServer? mcpServer;
      var cancelled = false;
      final aktionGestartet = Completer<void>();
      final aktionEnde = Completer<void>();

      try {
        final vor = await _pluginVorbereiten(
          wurzel: tmp,
          kurzname: 'aktzeit',
          profil: profil,
          werkzeuge: false,
          aktionen: [
            {'kennung': 'abgleich', 'text': 'Abgleichen', 'zeitgrenze': 15},
          ],
        );
        final kontext = _TestKontext(protokoll, tmp.path);

        final laufende = LaufendePlugins(
          protokoll,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: kontext)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            final schluessel = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'aktzeit', version: '1.0.0'));
                s.server.setRequestHandler<JsonRpcRequest>(
                  methodeAktion,
                  (req, extra) async {
                    extra.signal.onAbort.listen((_) {
                      cancelled = true;
                      if (!aktionEnde.isCompleted) aktionEnde.complete();
                    });
                    if (!aktionGestartet.isCompleted) aktionGestartet.complete();
                    await aktionEnde.future;
                    return const AktionAntwort(text: 'zu spät');
                  },
                  (id, params, meta) => JsonRpcRequest(id: id, method: methodeAktion, params: params, meta: meta),
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});

        final ergebnisFuture = laufende.aktionAusfuehren(
          vor.eintrag,
          'abgleich',
          profil: profil,
          kontext: kontext,
        );

        await aktionGestartet.future;
        await zeit.vor(const Duration(seconds: 15));

        final ergebnis = await ergebnisFuture;
        expect(ergebnis.ok, isFalse);
        expect(ergebnis.text, contains('Zeitgrenze'));
        await FakeZeit.bis(() => cancelled);
        expect(cancelled, isTrue);

        await laufende.beenden();
      } finally {
        if (!aktionEnde.isCompleted) aktionEnde.complete();
        await mcpServer?.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('Wartezeit auf eine Freigabe eines eingebauten Werkzeugs über /v1/werkzeug zählt nicht', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_zeitgrenze_werkzeug_');
      final profil = beispielProfil('p1', 'moodle', 47897);
      final protokoll = Protokoll();
      final zeit = FakeZeit();
      DateTime jetzt() => DateTime.utc(2026).add(zeit.jetzt);
      final doppel = MoodleDoppel();
      await doppel.starten();
      StreamableMcpServer? mcpServer;
      String? schluesselImAufruf;

      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'eingebautp', profil: profil);
        final moodle = await MoodleZugang.fuerTest(
          protokoll,
          doppel.basis,
          benutzer: MoodleDoppel.benutzer,
          passwort: MoodleDoppel.passwort,
        );
        final freigaben = Freigaben(protokoll, stufe: Bestaetigungen.alle);
        final dienst = McpDienst(
          EinstellungenOhneDatei(profile: [profil]),
          moodle,
          protokoll,
          freigaben,
          tmp.path,
          profil: profil,
        );

        final laufende = LaufendePlugins(
          protokoll,
          jetzt: jetzt,
          timer: zeit.fabrik,
          profile: () => [(profil: profil, kontext: dienst)],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            schluesselImAufruf = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'eingebautp', version: '1.0.0'));
                s.registerTool(
                  'eingebautp_loescht',
                  description: 'Ruft eingebautes Werkzeug mit Freigabe auf',
                  inputSchema: JsonSchema.object(properties: {}),
                  meta: const {metaZeitgrenze: 10},
                  callback: (args, extra) async {
                    final token = extra.meta?[metaAufruf] as String?;
                    final moocp = s.server.getClientCapabilities()?.experimental?['moocp'];
                    final appUri = Uri.parse((moocp as Map)['adresse'] as String);
                    final antwort = await _post(
                      appUri,
                      pfadWerkzeug,
                      {
                        'name': 'abschnitt_anlegen',
                        'argumente': {'kurs': 1, 'name': 'Neu'},
                      },
                      schluessel: schluesselImAufruf!,
                      aufruf: token,
                    );
                    return CallToolResult.fromContent([TextContent(text: 'status=${antwort['status']}')]);
                  },
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluesselImAufruf',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});

        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'eingebautp_loescht',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: dienst,
          ),
        );

        // Warten, bis die Freigabe des eingebauten Werkzeugs offen ist.
        await FakeZeit.bis(() => freigaben.aktuell != null);

        // 20 Minuten auf die Lehrkraft warten (weit länger als 10 s Zeitgrenze):
        await zeit.vor(const Duration(minutes: 20));
        expect(freigaben.aktuell, isNotNull);

        // Lehrkraft lehnt ab -> Werkzeug kehrt sofort zurück, kein Timeout!
        freigaben.entscheiden(false);
        expect(await aufrufFuture, 'status=200');

        await laufende.beenden();
      } finally {
        await mcpServer?.stop();
        await doppel.stoppen();
        await ordnerLoeschen(tmp);
      }
    });
  });

  group('Lebenszyklus: gezielte Profilmeldungen und Anmelde-Folger', () {
    test('notifications/moocp/profil geht nur an Plugins, die im Profil eingeschaltet sind', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_profil_filter_');
      final profilA = beispielProfil('p1', 'moodle', 47898);
      final profilB = beispielProfil('p2', 'schule', 47899);
      final protokoll = Protokoll();
      final erhaltenA = <({String? profil, String? zustand})>[];
      final erhaltenB = <({String? profil, String? zustand})>[];
      final serverListe = <StreamableMcpServer>[];

      try {
        for (final kurz in ['pluga', 'plugb']) {
          final ordner = Directory(p.join(tmp.path, kurz))..createSync(recursive: true);
          File(p.join(ordner.path, 'prog.bin')).writeAsStringSync('stub');
          File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(
            jsonEncode({
              'name': 'Test $kurz',
              'kurzname': kurz,
              'version': '2.0.0',
              'schnittstelle': 2,
              'werkzeuge': false,
              'programm': 'prog.bin',
              'herkunft': 'Test',
            }),
          );
        }
        final einstellungen = EinstellungenOhneDatei(profile: [profilA, profilB]);
        final plugins = await Plugins.laden(einstellungen, protokoll, tmp);
        final eA = plugins.eintraege.singleWhere((x) => x.beschreibung?.kurzname == 'pluga');
        final eB = plugins.eintraege.singleWhere((x) => x.beschreibung?.kurzname == 'plugb');
        // pluga nur in profilA, plugb nur in profilB:
        await plugins.entscheiden(eA, zugestimmt: true, profile: {profilA.kennung});
        await plugins.entscheiden(eB, zugestimmt: true, profile: {profilB.kennung});

        final laufende = LaufendePlugins(
          protokoll,
          profile: () => [
            (profil: profilA, kontext: _TestKontext(protokoll, tmp.path)),
            (profil: profilB, kontext: _TestKontext(protokoll, tmp.path)),
          ],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            final schluessel = umgebung[schluesselVariable]!;
            final kurz = p.basename(arbeitsordner);
            final ziel = kurz == 'pluga' ? erhaltenA : erhaltenB;
            final srv = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(Implementation(name: kurz, version: '1.0.0'));
                s.server.setNotificationHandler<JsonRpcNotification>(
                  nachrichtProfil,
                  (n) async => ziel.add((
                    profil: n.params?['profil'] as String?,
                    zustand: n.params?['zustand'] as String?,
                  )),
                  (params, meta) => JsonRpcNotification(method: nachrichtProfil, params: params, meta: meta),
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
            );
            await srv.start();
            serverListe.add(srv);
            return _FakeProzess();
          },
        );

        await laufende.starten(plugins, eingebaut: const {});

        await laufende.profilAngemeldet(profilA);
        await laufende.profilAbgemeldet(profilA);
        await laufende.profilEntfernt(profilA.kennung, mcpName: profilA.mcpName);
        await laufende.beenden();

        expect(erhaltenA, [
          (profil: 'moodle', zustand: 'angemeldet'),
          (profil: 'moodle', zustand: 'abgemeldet'),
          (profil: 'moodle', zustand: 'entfernt'),
        ]);
        expect(erhaltenB, isEmpty);
      } finally {
        for (final s in serverListe) {
          await s.stop();
        }
        await ordnerLoeschen(tmp);
      }
    });

    test('profilAnmeldungBinden sendet abgemeldet nur nach vorherigem angemeldet', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_anmelde_folger_');
      final profil = beispielProfil('p1', 'moodle', 47900);
      final protokoll = Protokoll();
      final doppel = MoodleDoppel();
      await doppel.starten();
      final erhalten = <String>[];
      StreamableMcpServer? mcpServer;

      try {
        final vor = await _pluginVorbereiten(wurzel: tmp, kurzname: 'folger', profil: profil, werkzeuge: false);
        final moodle = MoodleZugang(protokoll);
        final laufende = LaufendePlugins(
          protokoll,
          profile: () => [(profil: profil, kontext: _TestKontext(protokoll, tmp.path, moodle: moodle))],
          starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
            final port = int.parse(argumente[argumente.indexOf('--port') + 1]);
            final schluessel = umgebung[schluesselVariable]!;
            mcpServer = StreamableMcpServer(
              serverFactory: (_) {
                final s = McpServer(const Implementation(name: 'folger', version: '1.0.0'));
                s.server.setNotificationHandler<JsonRpcNotification>(
                  nachrichtProfil,
                  (n) async => erhalten.add('${n.params?['zustand']}'),
                  (params, meta) => JsonRpcNotification(method: nachrichtProfil, params: params, meta: meta),
                );
                return s;
              },
              host: '127.0.0.1',
              port: port,
              path: '/mcp',
              enableJsonResponse: true,
              allowedHosts: const {'127.0.0.1', 'localhost'},
              authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
            );
            await mcpServer!.start();
            return _FakeProzess();
          },
        );

        await laufende.starten(vor.plugins, eingebaut: const {});
        final loesenNeu = laufende.profilAnmeldungBinden(() => profil, moodle);

        // Stillschweigendes Abmelden vor erster Anmeldung (z. B. frischer SSO-Start / Tippfehler):
        moodle.abmelden(stillschweigend: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(erhalten, isEmpty);
        loesenNeu();

        // Angemeldete Instanz binden -> genau ein abgemeldet, danach keine doppelte Meldung:
        final angemeldet = await MoodleZugang.fuerTest(
          protokoll,
          doppel.basis,
          benutzer: MoodleDoppel.benutzer,
          passwort: MoodleDoppel.passwort,
        );
        final loesenAktiv = laufende.profilAnmeldungBinden(() => profil, angemeldet);

        angemeldet.abmelden();
        await FakeZeit.bis(() => erhalten.length == 1);
        expect(erhalten, ['abgemeldet']);

        // Zweites stillschweigendes Abmelden -> keine doppelte Meldung:
        angemeldet.abmelden(stillschweigend: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(erhalten, ['abgemeldet']);

        loesenAktiv();
        await laufende.beenden();
      } finally {
        await mcpServer?.stop();
        await doppel.stoppen();
        await ordnerLoeschen(tmp);
      }
    });
  });
}
