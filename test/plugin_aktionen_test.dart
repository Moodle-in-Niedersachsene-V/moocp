// Aktionen und die Aktion `fenster` (Schnittstelle v2, E42, #430):
// - Klick auf eine Aktion erreicht das Plugin im Kontext „Aktion“ (Moocp-Aufruf),
//   Token gilt bis Ende der Aktion, nichts geht an die KI.
// - Aktion mit `fuerKi` erscheint als Werkzeug `<kurzname>_<kennung>` ohne Parameter;
//   Kollision mit `tools/list` oder vergebenen Namen verhindert das Laden;
//   Antwort geht durch die Datenschutzprüfung.
// - `fenster` mit `fuerKi`: KI bekommt nur den festen Satz der App, nie Text des Plugins.
// - Aktion nicht auslösbar, wenn Plugin nicht läuft oder im Profil aus ist.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/datenschutzwarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/moodle_schreiben.dart' show testantwortenKennzeichnung;
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/notbremse.dart';

class _TestKontext implements AufrufKontext {
  _TestKontext(
    this.protokoll,
    this.arbeitsordner, {
    MoodleZugang? moodle,
    this.warnungAusgang = DatenschutzAusgang.sperren,
    this.testDialogantworten,
  }) : moodle = moodle ?? MoodleZugang(protokoll);

  @override
  final Protokoll protokoll;

  @override
  final String arbeitsordner;

  @override
  final MoodleZugang moodle;

  final DatenschutzAusgang warnungAusgang;
  final List<Datenschutzwarnung> warnungen = [];

  @override
  final String? testDialogantworten;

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
  }) async => PluginFreigabeAusgang.freigegeben;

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
  }) async {
    warnungen.add(warnung);
    return warnungAusgang;
  }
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

void main() {
  group('AppAdresse: Kontext Aktion', () {
    test('aktionAnmelden macht Token in Moocp-Aufruf bis ende() gültig, danach 403', () async {
      final protokoll = Protokoll();
      final adresse = await AppAdresse.starten(protokoll);
      final tmp = Directory.systemTemp.createTempSync('moocp_aktion_kontext_');
      try {
        const schluessel = 'test-schluessel-aktion';
        adresse.pluginAnmelden('beispiel', 'Beispiel', schluessel);
        final profil = beispielProfil('p1', 'moodle', 47890);
        final kontext = _TestKontext(protokoll, tmp.path);
        final token = aufrufToken();

        final angemeldet = adresse.aktionAnmelden(
          'beispiel',
          token: token,
          profil: profil,
          kontext: kontext,
        );

        final ok = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(ok['status'], HttpStatus.ok);

        angemeldet.ende();

        final danach = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(danach['status'], HttpStatus.forbidden);
      } finally {
        await adresse.beenden();
        await ordnerLoeschen(tmp);
      }
    });

    test('im Profil ausschalten während laufender Aktion beendet Token (403) und liefert endeFuture', () async {
      final protokoll = Protokoll();
      final tmp = Directory.systemTemp.createTempSync('moocp_aktion_aus_');
      final profil = beispielProfil('p1', 'moodle', 47892);
      final kontext = _TestKontext(protokoll, tmp.path);
      var aktiv = true;
      final adresse = await AppAdresse.starten(
        protokoll,
        profile: () => [
          PluginProfil(profil: profil, kontext: kontext, aktiv: (_) => aktiv),
        ],
      );
      try {
        const schluessel = 'test-schluessel-aus';
        adresse.pluginAnmelden('beispiel', 'Beispiel', schluessel);
        final token = aufrufToken();
        final angemeldet = adresse.aktionAnmelden(
          'beispiel',
          token: token,
          profil: profil,
          kontext: kontext,
        );
        var abgebrochen = false;
        unawaited(angemeldet.endeFuture.then((_) => abgebrochen = true));

        final vorher = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(vorher['status'], HttpStatus.ok);

        aktiv = false;
        adresse.sitzungenAbgleichen();
        await Future<void>.delayed(Duration.zero);
        expect(abgebrochen, isTrue);

        final danach = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(danach['status'], HttpStatus.forbidden);
      } finally {
        await adresse.beenden();
        await ordnerLoeschen(tmp);
      }
    });

    test('Abmelden während laufender Aktion beendet Token (403) und liefert endeFuture', () async {
      final protokoll = Protokoll();
      final tmp = Directory.systemTemp.createTempSync('moocp_aktion_abmelden_');
      final profil = beispielProfil('p1', 'moodle', 47893);
      final moodle = MoodleZugang(protokoll);
      final kontext = _TestKontext(protokoll, tmp.path, moodle: moodle);
      final adresse = await AppAdresse.starten(
        protokoll,
        profile: () => [
          PluginProfil(profil: profil, kontext: kontext, aktiv: (_) => true),
        ],
      );
      try {
        const schluessel = 'test-schluessel-abmelden';
        adresse.pluginAnmelden('beispiel', 'Beispiel', schluessel);
        final token = aufrufToken();
        final angemeldet = adresse.aktionAnmelden(
          'beispiel',
          token: token,
          profil: profil,
          kontext: kontext,
        );
        var abgebrochen = false;
        unawaited(angemeldet.endeFuture.then((_) => abgebrochen = true));

        final vorher = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(vorher['status'], HttpStatus.ok);

        moodle.abmelden();
        await Future<void>.delayed(Duration.zero);
        expect(abgebrochen, isTrue);

        final danach = await _post(
          adresse.adresse,
          pfadArbeitsordner,
          const {},
          schluessel: schluessel,
          aufruf: token,
        );
        expect(danach['status'], HttpStatus.forbidden);
      } finally {
        await adresse.beenden();
        await ordnerLoeschen(tmp);
      }
    });
  });

  group('PluginVerbindung: Kollisionsprüfung für Aktionen', () {
    test('Kollision zwischen Aktion und Werkzeug aus tools/list verhindert Laden', () async {
      final port = await freierPort();
      const schluessel = 'kollision-schluessel';
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'koll', version: '1.0.0'));
          s.registerTool(
            'koll_abgleich',
            description: 'Kollidierendes Werkzeug',
            inputSchema: JsonSchema.object(properties: {}),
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
        await expectLater(
          PluginVerbindung.verbinden(
            port: port,
            schluessel: schluessel,
            kurzname: 'koll',
            vergeben: const {},
            // The start limit is not under test here, only an emergency
            // brake: the test expects the name collision (#486).
            frist: notbremse,
            aktionen: const [
              PluginAktion(kennung: 'abgleich', text: 'Abgleichen', fuerKi: true),
            ],
            pluginName: 'Kollision',
          ),
          throwsA(
            isA<PluginFehler>().having(
              (f) => f.grund,
              'grund',
              contains('Aktion'),
            ),
          ),
        );
      } finally {
        await server.stop();
      }
    });

    test('Kollision zwischen fuerKi-Aktion und bereits vergebenem Namen verhindert Laden', () async {
      final port = await freierPort();
      const schluessel = 'kollision-vergeben';
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'koll', version: '1.0.0'));
          s.registerTool(
            'koll_sonst',
            description: 'Anderes Werkzeug',
            inputSchema: JsonSchema.object(properties: {}),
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
        await expectLater(
          PluginVerbindung.verbinden(
            port: port,
            schluessel: schluessel,
            kurzname: 'koll',
            vergeben: const {'koll_abgleich'},
            // The start limit is not under test here, only an emergency
            // brake: the test expects the name collision (#486).
            frist: notbremse,
            aktionen: const [
              PluginAktion(kennung: 'abgleich', text: 'Abgleichen', fuerKi: true),
            ],
            pluginName: 'Kollision',
          ),
          throwsA(
            isA<PluginFehler>().having(
              (f) => f.grund,
              'grund',
              contains('Aktion'),
            ),
          ),
        );
      } finally {
        await server.stop();
      }
    });

    test('fenster mit isError liefert der KI nur den festen Fehlersatz, nie den Plugin-Text', () async {
      final port = await freierPort();
      const schluessel = 'fenster-fehler-schluessel';
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'fen', version: '1.0.0'));
          s.registerTool(
            'fen_sonst',
            description: 'Anderes Werkzeug',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.server.setRequestHandler<JsonRpcRequest>(
            methodeAktion,
            (request, extra) async => const AktionAntwort(
              text: 'Interner Fehler: Erika Mustermann',
              isError: true,
            ),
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
      await server.start();
      try {
        final protokoll = Protokoll();
        final laufende = LaufendePlugins(protokoll);
        final devPlugin = EntwicklungsPlugin(
          schluessel,
          ordner: '/tmp/fen',
          port: port,
          beschreibung: const PluginBeschreibung(
            name: 'Fenster-Test',
            kurzname: 'fen',
            version: '2.0.0',
            schnittstelle: 2,
            programm: 'fen',
            herkunft: 'Test',
            werkzeuge: true,
            aktionen: [PluginAktion(kennung: 'fenster', text: 'Fenster öffnen', fuerKi: true)],
            entwicklungsPort: 47891,
          ),
        );
        await laufende.anhaengen(devPlugin, eingebaut: const {});
        try {
          await expectLater(
            laufende.aufrufen(
              WerkzeugAufruf(
                name: 'fen_fenster',
                args: const {},
                profil: beispielProfil('p1', 'moodle', 47891),
                token: aufrufToken(),
                abbruch: Completer<void>().future,
              ),
            ),
            throwsA(
              isA<MoodleFehler>()
                  .having((f) => f.meldung, 'meldung', fensterNichtGeoeffnetText('Fenster-Test'))
                  .having((f) => f.meldung, 'kein Plugin-Text', isNot(contains('Erika'))),
            ),
          );
        } finally {
          await laufende.beenden();
        }
      } finally {
        await server.stop();
      }
    });
  });

  group('Aktionen mit dem echten Beispiel-Plugin', () {
    late Directory bau;
    late String exe;
    late Set<String> eingebaut;

    setUpAll(() async {
      bau = Directory.systemTemp.createTempSync('moocp_beispiel_aktionen_');
      exe = p.join(bau.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel');
      await beispielUebersetzen(exe);
      eingebaut = await eingebauteWerkzeuge();
    });

    tearDownAll(() => ordnerLoeschen(bau));

    Future<
      ({
        Directory wurzel,
        Plugins plugins,
        LaufendePlugins laufende,
        PluginEintrag eintrag,
        Protokoll protokoll,
        Profil profil1,
        Profil profil2,
        _TestKontext kontext1,
        _TestKontext kontext2,
      })
    >
    aufbauen({DatenschutzAusgang warnungAusgang = DatenschutzAusgang.sperren}) async {
      final wurzel = Directory.systemTemp.createTempSync('moocp_aktion_lauf_');
      final ordner = Directory(p.join(wurzel.path, 'plugins', 'beispiel'))..createSync(recursive: true);
      final programmName = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
      File(exe).copySync(p.join(ordner.path, programmName));
      final manifest =
          jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map<String, dynamic>;
      manifest['programm'] = programmName;
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest));

      final protokoll = Protokoll();
      final profil1 = beispielProfil('p1', 'moodle', await freierPort());
      final profil2 = beispielProfil('p2', 'schule', await freierPort());
      final einstellungen = EinstellungenOhneDatei(profile: [profil1, profil2]);
      final plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(wurzel.path, 'plugins')));
      final eintrag = plugins.eintraege.single;
      await plugins.entscheiden(eintrag, zugestimmt: true, profile: {profil1.kennung});

      final arbeits1 = Directory(p.join(wurzel.path, 'arbeit1'))..createSync();
      final arbeits2 = Directory(p.join(wurzel.path, 'arbeit2'))..createSync();
      final kontext1 = _TestKontext(protokoll, arbeits1.path, warnungAusgang: warnungAusgang);
      final kontext2 = _TestKontext(protokoll, arbeits2.path, warnungAusgang: warnungAusgang);

      final laufende = LaufendePlugins(
        protokoll,
        profile: () => [
          (profil: profil1, kontext: kontext1),
          (profil: profil2, kontext: kontext2),
        ],
      );
      await laufende.starten(plugins, eingebaut: eingebaut);
      expect(laufende.laeuft(eintrag), isTrue, reason: laufende.startfehler(eintrag));
      return (
        wurzel: wurzel,
        plugins: plugins,
        laufende: laufende,
        eintrag: eintrag,
        protokoll: protokoll,
        profil1: profil1,
        profil2: profil2,
        kontext1: kontext1,
        kontext2: kontext2,
      );
    }

    test('Klick auf Aktion ohne fuerKi erreicht Plugin im Kontext Aktion; nicht als Werkzeug sichtbar', () async {
      final env = await aufbauen();
      try {
        final werkzeuge = env.laufende.werkzeuge(env.profil1);
        final namen = werkzeuge.map((w) => w.name).toList();
        expect(namen, isNot(contains('beispiel_einstellungen')));
        expect(namen, contains('beispiel_fenster'));
        expect(namen, contains('beispiel_abgleich'));

        // Parameterloses Schema für fuerKi-Aktionen.
        final fensterWerkzeug = werkzeuge.firstWhere((w) => w.name == 'beispiel_fenster');
        expect(fensterWerkzeug.eingabeSchema['properties'], isEmpty);

        // Klick auf `einstellungen` im aktiven Profil 1.
        final ergebnis = await env.laufende.aktionAusfuehren(env.eintrag, 'einstellungen', profil: env.profil1);
        expect(ergebnis.ok, isTrue);
        // Das Beispiel-Plugin schreibt im Kontext Aktion mit dem Token nach /v1/protokoll.
        final zeilen = env.protokoll.eintraege.map((e) => e.text).toList();
        expect(zeilen.any((z) => z.contains('Aktion einstellungen') && z.contains('moodle')), isTrue);
        // Nichts ging an die KI / keine Datenschutzwarnung.
        expect(env.kontext1.warnungen, isEmpty);
      } finally {
        await env.laufende.beenden();
        await ordnerLoeschen(env.wurzel);
      }
    });

    test('Aktion nicht auslösbar, wenn im Profil aus oder Plugin nicht läuft', () async {
      final env = await aufbauen();
      try {
        // Profil 2 ist ausgeschaltet.
        final aus = await env.laufende.aktionAusfuehren(env.eintrag, 'einstellungen', profil: env.profil2);
        expect(aus.ok, isFalse);
        expect(aus.text, contains('ausgeschaltet'));

        // Plugin beenden -> nicht mehr laufend.
        await env.laufende.beenden();
        final gestoppt = await env.laufende.aktionAusfuehren(env.eintrag, 'einstellungen', profil: env.profil1);
        expect(gestoppt.ok, isFalse);
        expect(gestoppt.text, contains('läuft nicht'));
      } finally {
        await env.laufende.beenden();
        await ordnerLoeschen(env.wurzel);
      }
    });

    test('KI ruft fenster auf: bekommt nur den festen Satz der App, nie den Text des Plugins', () async {
      final env = await aufbauen();
      try {
        // Selbst wenn ein Name gesperrt ist und das Plugin ihn in seiner fenster-Antwort schickt,
        // erreicht der Plugin-Text die KI nie und löst auch keine Datenschutzwarnung aus.
        env.laufende.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
        final antwort = await env.laufende.aufrufen(
          WerkzeugAufruf(
            name: 'beispiel_fenster',
            args: const {},
            profil: env.profil1,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: env.kontext1,
          ),
        );
        expect(antwort, fensterGeoeffnetText('Beispiel'));
        expect(antwort, isNot(contains('Erika')));
        expect(antwort, isNot(contains('Mustermann')));
        expect(env.kontext1.warnungen, isEmpty);
      } finally {
        await env.laufende.beenden();
        await ordnerLoeschen(env.wurzel);
      }
    });

    test('KI ruft fuerKi-Aktion (nicht fenster) auf: Antwort geht durch die Datenschutzprüfung', () async {
      final env = await aufbauen(warnungAusgang: DatenschutzAusgang.sperren);
      try {
        // Ohne gesperrten Namen kommt die Antwort durch.
        final ok = await env.laufende.aufrufen(
          WerkzeugAufruf(
            name: 'beispiel_abgleich',
            args: const {},
            profil: env.profil1,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: env.kontext1,
          ),
        );
        expect(ok, contains('Abgleich'));
        expect(env.kontext1.warnungen, isEmpty);

        // Mit gesperrtem Namen, der in der Antwort vorkommt, greift die Datenschutzprüfung.
        env.laufende.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
        await expectLater(
          env.laufende.aufrufen(
            WerkzeugAufruf(
              name: 'beispiel_abgleich',
              args: const {},
              profil: env.profil1,
              token: aufrufToken(),
              abbruch: Completer<void>().future,
              kontext: env.kontext1,
            ),
          ),
          throwsA(
            isA<MoodleFehler>().having(
              (f) => f.meldung,
              'meldung',
              contains('Gesperrt'),
            ),
          ),
        );
        expect(env.kontext1.warnungen, hasLength(1));
        expect(env.kontext1.warnungen.single.werkzeug, 'beispiel_abgleich');
      } finally {
        await env.laufende.beenden();
        await ordnerLoeschen(env.wurzel);
      }
    });
  });

  group('Review-Ergaenzungen: fenster, Geheimnisse, Fehler und Abbruch', () {
    test('KI-ausgelöstes fenster: /v1/arbeitsordner 403 und Kennzeichnungen bei Erfolg und Fehler', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_fenster_kennzeichnung_');
      final antwortenDatei = File(p.join(tmp.path, 'antworten.json'))
        ..writeAsStringSync(
          jsonEncode({
            'antworten': [
              {'plugin': 'fenk', 'art': 'hinweis', 'titel': 'T', 'antwort': <String, Object?>{}},
            ],
          }),
        );
      final port = await freierPort();
      const schluessel = 'fenster-kenn-schluessel';
      var sollFehler = false;
      int? arbeitsordnerStatus;
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'fenk', version: '1.0.0'));
          s.registerTool(
            'fenk_sonst',
            description: 'Dummy',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.server.setRequestHandler<JsonRpcRequest>(
            methodeAktion,
            (request, extra) async {
              final moocp = s.server.getClientCapabilities()?.experimental?['moocp'];
              final adresseUri = Uri.parse((moocp as Map)['adresse'] as String);
              final tok = extra.meta?['moocp/aufruf'] as String;
              final arb = await _post(
                adresseUri,
                pfadArbeitsordner,
                const {},
                schluessel: schluessel,
                aufruf: tok,
              );
              arbeitsordnerStatus = arb['status'] as int;
              await _post(
                adresseUri,
                pfadHinweis,
                {'titel': 'T', 'text': 'X'},
                schluessel: schluessel,
                aufruf: tok,
              );
              return AktionAntwort(text: 'Geheimer Plugin-Text', isError: sollFehler);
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
      await server.start();
      final protokoll = Protokoll();
      final laufende = LaufendePlugins(protokoll, dialoge: PluginDialoge());
      try {
        final dev = EntwicklungsPlugin(
          schluessel,
          ordner: tmp.path,
          port: port,
          beschreibung: const PluginBeschreibung(
            name: 'Fenster-Kenn',
            kurzname: 'fenk',
            version: '2.0.0',
            schnittstelle: 2,
            programm: 'fenk',
            herkunft: 'Test',
            werkzeuge: true,
            aktionen: [PluginAktion(kennung: 'fenster', text: 'Fenster', fuerKi: true)],
            entwicklungsPort: 47894,
          ),
        );
        await laufende.anhaengen(dev, eingebaut: const {});
        final kontext = _TestKontext(protokoll, tmp.path, testDialogantworten: antwortenDatei.path);
        final profil = beispielProfil('p1', 'moodle', 47894);

        final ok = await laufende.aufrufen(
          WerkzeugAufruf(
            name: 'fenk_fenster',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );
        expect(arbeitsordnerStatus, HttpStatus.forbidden);
        expect(ok, contains(testantwortenKennzeichnung('Fenster-Kenn', 1)));
        expect(ok, contains(fensterGeoeffnetText('Fenster-Kenn')));
        expect(ok, isNot(contains('Geheimer Plugin-Text')));

        sollFehler = true;
        await expectLater(
          laufende.aufrufen(
            WerkzeugAufruf(
              name: 'fenk_fenster',
              args: const {},
              profil: profil,
              token: aufrufToken(),
              abbruch: Completer<void>().future,
              kontext: kontext,
            ),
          ),
          throwsA(
            isA<MoodleFehler>()
                .having((f) => f.meldung, 'kennzeichnung', contains(testantwortenKennzeichnung('Fenster-Kenn', 1)))
                .having((f) => f.meldung, 'fester Fehler', contains(fensterNichtGeoeffnetText('Fenster-Kenn')))
                .having((f) => f.meldung, 'kein Plugin-Text', isNot(contains('Geheimer Plugin-Text'))),
          ),
        );
      } finally {
        await laufende.beenden();
        await server.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('fuerKi-Aktion: Geheimnis wird ersetzt (#434) und isError mit gesperrtem Namen wird geprüft', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_aktion_geheimnis_');
      final port = await freierPort();
      const schluessel = 'geheim-aktion-schluessel';
      const geheimnis = 'SEHR-GEHEIMES-TOKEN-42';
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'geh', version: '1.0.0'));
          s.registerTool(
            'geh_sonst',
            description: 'Dummy',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.server.setRequestHandler<JsonRpcRequest>(
            methodeAktion,
            (request, extra) async {
              return switch (request.params?['kennung']) {
                'leaks' => const AktionAntwort(text: 'Wert ist $geheimnis fertig'),
                'errname' => const AktionAntwort(text: 'Fehler bei Erika Mustermann', isError: true),
                _ => const AktionAntwort(),
              };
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
      await server.start();
      final protokoll = Protokoll();
      final ablage = PluginAblage(
        datenWurzel: p.join(tmp.path, 'daten'),
        einstellungenWurzel: p.join(tmp.path, 'einstellungen'),
        geheimnisse: SpeicherGeheimnisse(),
      );
      await ablage.geheimnisSetzen('geh', 'api', geheimnis);
      final laufende = LaufendePlugins(protokoll, ablage: ablage);
      try {
        final dev = EntwicklungsPlugin(
          schluessel,
          ordner: tmp.path,
          port: port,
          beschreibung: const PluginBeschreibung(
            name: 'Geheim-Test',
            kurzname: 'geh',
            version: '2.0.0',
            schnittstelle: 2,
            programm: 'geh',
            herkunft: 'Test',
            werkzeuge: true,
            aktionen: [
              PluginAktion(kennung: 'leaks', text: 'Leaks', fuerKi: true),
              PluginAktion(kennung: 'errname', text: 'Fehler', fuerKi: true),
            ],
            entwicklungsPort: 47895,
          ),
        );
        await laufende.anhaengen(dev, eingebaut: const {});
        final kontext = _TestKontext(protokoll, tmp.path, warnungAusgang: DatenschutzAusgang.sperren);
        final profil = beispielProfil('p1', 'moodle', 47895);

        // Geheimnis in der Antwort einer fuerKi-Aktion wird ersetzt.
        final antwort = await laufende.aufrufen(
          WerkzeugAufruf(
            name: 'geh_leaks',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: kontext,
          ),
        );
        expect(antwort, isNot(contains(geheimnis)));
        expect(antwort, contains('[Geheimnis entfernt]'));

        // isError mit gesperrtem Namen löst Datenschutzwarnung aus und sperrt.
        laufende.pruefung.namenHinzufuegen('geh', ['Erika Mustermann']);
        await expectLater(
          laufende.aufrufen(
            WerkzeugAufruf(
              name: 'geh_errname',
              args: const {},
              profil: profil,
              token: aufrufToken(),
              abbruch: Completer<void>().future,
              kontext: kontext,
            ),
          ),
          throwsA(isA<MoodleFehler>().having((f) => f.meldung, 'gesperrt', contains('Gesperrt'))),
        );
        expect(kontext.warnungen, hasLength(1));
        expect(kontext.warnungen.single.werkzeug, 'geh_errname');
      } finally {
        await laufende.beenden();
        await server.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('fenster: JSON-RPC-Fehler mit Plugin-Text liefert festen Satz; Abbruch meldet Abbruch', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_fenster_edge_');
      final port = await freierPort();
      const schluessel = 'edge-fenster-schluessel';
      var modus = 'rpc';
      final gestartet = Completer<void>();
      final server = StreamableMcpServer(
        serverFactory: (_) {
          final s = McpServer(const Implementation(name: 'edg', version: '1.0.0'));
          s.registerTool(
            'edg_sonst',
            description: 'Dummy',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
          );
          s.server.setRequestHandler<JsonRpcRequest>(
            methodeAktion,
            (request, extra) async {
              if (modus == 'rpc') {
                throw McpError(-32000, 'Geheimer RPC-Fehler: Erika Mustermann');
              }
              if (!gestartet.isCompleted) gestartet.complete();
              await Future<void>.delayed(const Duration(seconds: 10));
              return const AktionAntwort();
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
      await server.start();
      final protokoll = Protokoll();
      final laufende = LaufendePlugins(protokoll, dialoge: PluginDialoge());
      try {
        final dev = EntwicklungsPlugin(
          schluessel,
          ordner: tmp.path,
          port: port,
          beschreibung: const PluginBeschreibung(
            name: 'Edge-Fenster',
            kurzname: 'edg',
            version: '2.0.0',
            schnittstelle: 2,
            programm: 'edg',
            herkunft: 'Test',
            werkzeuge: true,
            aktionen: [PluginAktion(kennung: 'fenster', text: 'Fenster', fuerKi: true)],
            entwicklungsPort: 47896,
          ),
        );
        await laufende.anhaengen(dev, eingebaut: const {});
        final profil = beispielProfil('p1', 'moodle', 47896);

        // JSON-RPC-Fehler mit Plugin-Text: nur fester Satz, kein Plugin-Text.
        await expectLater(
          laufende.aufrufen(
            WerkzeugAufruf(
              name: 'edg_fenster',
              args: const {},
              profil: profil,
              token: aufrufToken(),
              abbruch: Completer<void>().future,
            ),
          ),
          throwsA(
            isA<MoodleFehler>()
                .having((f) => f.meldung, 'fester Satz', fensterNichtGeoeffnetText('Edge-Fenster'))
                .having((f) => f.meldung, 'kein Plugin-Text', isNot(contains('Erika'))),
          ),
        );

        // Abbruch während fenster.
        modus = 'hang';
        final abbruch = Completer<void>();
        final aufrufFuture = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'edg_fenster',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: abbruch.future,
          ),
        );
        await bisEreignis(
          gestartet.future,
          was: 'The plugin receiving the action',
          frueherAusgang: aufrufFuture.then((t) => 'the call answered: $t'),
          diagnose: () => protokoll.eintraege.map((e) => e.text).join('\n'),
        );
        abbruch.complete();
        await expectLater(
          aufrufFuture,
          throwsA(isA<MoodleFehler>().having((f) => f.meldung, 'abbruch', contains('Abgebrochen'))),
        );
      } finally {
        await laufende.beenden();
        await server.stop();
        await ordnerLoeschen(tmp);
      }
    });

    test('fenster bei Prozess-Absturz liefert Absturzmeldung der App', () async {
      final tmp = Directory.systemTemp.createTempSync('moocp_fenster_absturz_');
      final ordner = Directory(p.join(tmp.path, 'plugins', 'beispiel'))..createSync(recursive: true);
      final exe = p.join(tmp.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel');
      await beispielUebersetzen(exe);
      final programmName = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
      File(exe).copySync(p.join(ordner.path, programmName));
      final manifest =
          jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map<String, dynamic>;
      manifest['programm'] = programmName;
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest));

      final protokoll = Protokoll();
      final profil = beispielProfil('p1', 'moodle', await freierPort());
      final einstellungen = EinstellungenOhneDatei(profile: [profil]);
      final plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(tmp.path, 'plugins')));
      final eintrag = plugins.eintraege.single;
      await plugins.entscheiden(eintrag, zugestimmt: true, profile: {profil.kennung});

      Process? gestarteterProzess;
      final laufende = LaufendePlugins(
        protokoll,
        starter: (programm, argumente, {required umgebung, required arbeitsordner}) async {
          final proc = await Process.start(
            programm,
            argumente,
            environment: {...Platform.environment, ...umgebung},
            workingDirectory: arbeitsordner,
          );
          gestarteterProzess = proc;
          return proc;
        },
      );
      try {
        await laufende.starten(plugins, eingebaut: await eingebauteWerkzeuge());
        expect(laufende.laeuft(eintrag), isTrue);
        // Gleichzeitig fenster aufrufen und den Prozess hart beenden -> Absturzpfad.
        final zukunft = laufende.aufrufen(
          WerkzeugAufruf(
            name: 'beispiel_fenster',
            args: const {},
            profil: profil,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
          ),
        );
        gestarteterProzess!.kill(ProcessSignal.sigkill);
        try {
          await zukunft;
          // Falls fenster noch vor dem Kill fertig war, ist der feste Satz ok.
        } on MoodleFehler catch (f) {
          expect(
            f.meldung,
            anyOf(
              contains('unerwartet beendet'),
              equals(fensterNichtGeoeffnetText('Beispiel')),
            ),
          );
          expect(f.meldung, isNot(contains('Erika')));
        }
      } finally {
        await laufende.beenden();
        await ordnerLoeschen(tmp);
      }
    });
  });
}
