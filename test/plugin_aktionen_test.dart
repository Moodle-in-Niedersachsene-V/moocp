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
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/datenschutzwarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';

class _TestKontext implements AufrufKontext {
  _TestKontext(
    this.protokoll,
    this.arbeitsordner, {
    MoodleZugang? moodle,
    this.warnungAusgang = DatenschutzAusgang.sperren,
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
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
  }) async => (text: 'ok', fehlgeschlagen: false);

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    String? protokolltitel,
    int? laufKurs,
  }) async => PluginFreigabeAusgang.freigegeben;

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async {
    warnungen.add(warnung);
    return warnungAusgang;
  }

  @override
  String? get testDialogantworten => null;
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
            frist: const Duration(seconds: 5),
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
            frist: const Duration(seconds: 5),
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
}
