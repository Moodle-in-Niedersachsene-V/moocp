// Ein Entwicklungs-Plugin anhängen (E35, „Entwickeln“): `--plugin-entwicklung
// <Ordner>` auf der Kommandozeile, die Beschreibungsdatei aus diesem Ordner,
// der Schlüssel aus der Umgebung, und die Verbindung zu einem Plugin, das
// schon läuft. Auf der anderen Seite steht das Beispiel-Plugin
// (example/example-plugin/) als Prozess, den der Test selbst startet, wie ein
// Entwickler es täte; wo eine andere Werkzeugliste gebraucht wird, ein kleiner
// MCP-Server im Test. Den Dialog davor prüft test/profile_ausblenden_test.dart.
// Alles in Temp-Ordnern, nie im Einstellungsordner der App.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/bruecke.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/at_most_once_transport.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/plugin/werkzeugliste.dart';
import 'package:moocp/plugin/zeitgrenze.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/echte_ein_ausgabe.dart' show bisWahr;
import 'hilfen/fake_zeit.dart';
import 'hilfen/notbremse.dart';
import 'mcp_client.dart';

const _schluessel = 'entwicklungs-schluessel-0123456789abcdefghijklmnop';

void main() {
  group('Die Kommandozeile', () {
    test('ohne den Schalter: nichts', () {
      expect(entwicklungsOrdnerAus(const []), isNull);
      expect(entwicklungsOrdnerAus(const ['--kein-update']), isNull);
    });

    test('mit Ordner: der Ordner, auch zwischen anderen Schaltern', () {
      expect(entwicklungsOrdnerAus(const ['--plugin-entwicklung', r'C:\plugins\beispiel']), r'C:\plugins\beispiel');
      expect(
        entwicklungsOrdnerAus(const ['--kein-update', '--plugin-entwicklung', '/home/e.mustermann/beispiel', '--x']),
        '/home/e.mustermann/beispiel',
      );
    });
  });

  group('Vorbereiten: Beschreibungsdatei und Schlüssel', () {
    late Directory wurzel;
    setUp(() => wurzel = Directory.systemTemp.createTempSync('moocp_entwicklung_'));
    tearDown(() => wurzel.deleteSync(recursive: true));

    Map<String, Object?> manifest({Object? port = 47900, Object? zusatzadressen, String kurzname = 'beispiel'}) => {
      'name': 'Beispiel',
      'shortName': kurzname,
      'version': '1.0.0',
      'apiVersion': 3,
      'program': 'beispiel.exe',
      'publisher': 'Beispiel-Projekt',
      'developmentPort': ?port,
      'additionalAddresses': ?zusatzadressen,
    };

    String ordner(Map<String, Object?> m) {
      final d = Directory(p.join(wurzel.path, 'beispiel'))..createSync();
      File(p.join(d.path, 'plugin.json')).writeAsStringSync(jsonEncode(m));
      return d.path;
    }

    Matcher grund(String teil) => throwsA(isA<PluginFehler>().having((f) => f.grund, 'grund', contains(teil)));

    test('gelingt mit Beschreibungsdatei, Entwicklungsport und Schlüssel; das Programm muss nicht im Ordner liegen', () {
      final plugin = entwicklungVorbereiten(
        ordner(manifest(zusatzadressen: [
          {'pattern': '/mod/beispiel/view.php', 'access': 'lesen', 'reason': 'Liest die Seite.'},
        ])),
        const {schluesselVariable: _schluessel},
      );
      expect(plugin.name, 'Beispiel');
      expect(plugin.kurzname, 'beispiel');
      expect(plugin.port, 47900);
      expect(p.isAbsolute(plugin.ordner), isTrue);
      expect(plugin.beschreibung.zusatzadressen.single.muster.text, '/mod/beispiel/view.php');
      expect('$plugin', isNot(contains(_schluessel)));
    });

    test('ohne Schlüssel oder mit leerem keine Verbindung: Das Vorbereiten scheitert und nennt die Variable', () {
      final o = ordner(manifest());
      expect(() => entwicklungVorbereiten(o, const {}), grund(schluesselVariable));
      expect(() => entwicklungVorbereiten(o, const {schluesselVariable: ''}), grund('fehlt oder ist leer'));
      expect(() => entwicklungVorbereiten(o, const {schluesselVariable: '  '}), grund('fehlt oder ist leer'));
    });

    test('ein fehlender Ordner, eine fehlende oder ungültige Beschreibungsdatei, kein Entwicklungsport', () {
      const umgebung = {schluesselVariable: _schluessel};
      expect(() => entwicklungVorbereiten(p.join(wurzel.path, 'fehlt'), umgebung), grund('gibt es nicht'));
      final leer = Directory(p.join(wurzel.path, 'leer'))..createSync();
      expect(() => entwicklungVorbereiten(leer.path, umgebung), grund('plugin.json fehlt'));
      File(p.join(leer.path, 'plugin.json')).writeAsStringSync('{kaputt');
      expect(() => entwicklungVorbereiten(leer.path, umgebung), grund('keine gültige JSON-Datei'));
      expect(() => entwicklungVorbereiten(ordner(manifest(port: null)), umgebung), grund('developmentPort'));
    });

    test('dieselben Regeln wie für ein installiertes Plugin: gesperrte Bereiche, Länge des Kurznamens', () {
      const umgebung = {schluesselVariable: _schluessel};
      expect(
        () => entwicklungVorbereiten(
          ordner(manifest(zusatzadressen: [
            {'pattern': '/admin/*', 'access': 'lesen', 'reason': 'x'},
          ])),
          umgebung,
        ),
        grund('gesperrten Bereich'),
      );
      Directory(p.join(wurzel.path, 'beispiel')).deleteSync(recursive: true);
      expect(() => entwicklungVorbereiten(ordner(manifest(kurzname: 'vielzulangername')), umgebung), grund('zu lang'));
    });
  });

  group('Das angehängte Beispiel-Plugin', () {
    late Directory vorlage;
    late String exe;
    late Set<String> eingebaut;

    setUpAll(() async {
      vorlage = Directory.systemTemp.createTempSync('moocp_beispiel_');
      exe = p.join(vorlage.path, beispielProgramm);
      await beispielUebersetzen(exe);
      eingebaut = await eingebauteWerkzeuge();
    });
    tearDownAll(() => vorlage.deleteSync(recursive: true));

    late Directory wurzel;
    late Protokoll protokoll;
    late EinstellungenOhneDatei einstellungen;
    late int port;
    late String ordner;
    final prozesse = <Process>[];
    final laufende = <LaufendePlugins>[];
    final dienste = <McpDienst>[];
    final clients = <McpTestClient>[];
    final stopps = <Future<void> Function()>[];

    setUp(() async {
      wurzel = Directory.systemTemp.createTempSync('moocp_entwicklung_');
      protokoll = Protokoll();
      port = await freierPort();
      // Der Ordner des Entwicklers: Beschreibungsdatei mit freiem
      // Entwicklungsport, kein Programm darin -- es läuft schon.
      ordner = (Directory(p.join(wurzel.path, 'entwicklung'))..createSync()).path;
      final m = jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map;
      m['developmentPort'] = port;
      File(p.join(ordner, 'plugin.json')).writeAsStringSync(jsonEncode(m));
      einstellungen = EinstellungenOhneDatei(profile: [
        beispielProfil('standard', 'moodle', await freierPort()),
        beispielProfil('k2', 'moodle-test', await freierPort()),
      ]);
    });

    tearDown(() async {
      for (final c in clients) {
        await c.schliessen();
      }
      clients.clear();
      for (final d in dienste) {
        await d.stoppen();
      }
      dienste.clear();
      for (final l in laufende) {
        await l.beenden();
      }
      laufende.clear();
      for (final s in stopps) {
        await s();
      }
      stopps.clear();
      for (final pr in prozesse) {
        pr.kill();
        await pr.exitCode;
      }
      prozesse.clear();
      wurzel.deleteSync(recursive: true);
    });

    /// Startet das Beispiel-Plugin, wie ein Entwickler es tut: auf dem
    /// Entwicklungsport, mit dem Schlüssel in der Umgebung, mit
    /// `--entwicklung`.
    Future<Process> pluginStarten({String schluessel = _schluessel}) async {
      final pr = await Process.start(
        exe,
        ['--port', '$port', '--entwicklung'],
        environment: {schluesselVariable: schluessel},
      );
      pr.stdout.listen((_) {});
      pr.stderr.listen((_) {});
      prozesse.add(pr);
      return pr;
    }

    Future<void> pluginBeenden(Process pr) async {
      pr.kill();
      await pr.exitCode;
      prozesse.remove(pr);
    }

    /// [frist] is the limit of one connection attempt. Its default, the
    /// emergency brake, is not under test: a connection that can come is
    /// there long before it. An attempt that can never succeed (nobody
    /// listens, wrong key) retries until the limit runs out, so tests that
    /// expect that pass a short one; its expiry is then the expected outcome
    /// and races nothing.
    LaufendePlugins neueLaufende({
      void Function()? gestartet,
      Duration frist = notbremse,
      Duration interval = const Duration(milliseconds: 200),
      Zeitgeber? timer,
    }) {
      final l = LaufendePlugins(
        protokoll,
        entwicklungsIntervall: interval,
        // With the default of 2 s the first connection to the real example
        // plugin missed it under load (#486).
        entwicklungsFrist: frist,
        timer: timer,
        starter: (programm, argumente, {required umgebung, required arbeitsordner}) {
          gestartet?.call();
          throw const ProcessException('nie', []);
        },
      );
      laufende.add(l);
      return l;
    }

    EntwicklungsPlugin vorbereitet() => entwicklungVorbereiten(ordner, const {schluesselVariable: _schluessel});

    /// Eine Freigabe, die jede Datenschutzwarnung wie die Lehrkraft beantwortet:
    /// [senden] oder Sperren.
    Freigaben antwortet({required bool senden}) {
      final f = Freigaben(protokoll);
      f.addListener(() {
        final a = f.aktuell;
        if (a == null || !a.offen) return;
        scheduleMicrotask(() => f.entscheiden(a.datenschutz != null && senden));
      });
      return f;
    }

    Future<McpTestClient> verbinden(Profil profil, LaufendePlugins quelle, {Freigaben? freigaben}) async {
      final d = McpDienst(
        einstellungen,
        MoodleZugang(protokoll),
        protokoll,
        freigaben ?? antwortet(senden: false),
        '',
        profil: profil,
        werkzeugquellen: [quelle],
      );
      dienste.add(d);
      await d.starten();
      final c = McpTestClient(profil.port);
      clients.add(c);
      await c.initialize();
      return c;
    }

    Future<List<String>> werkzeugnamen(McpTestClient c) async => [
      for (final t in (await c.call('tools/list'))['tools'] as List) (t as Map)['name'] as String,
    ];

    Future<Map> aufruf(McpTestClient c, String name, [Map<String, Object?> args = const {}]) =>
        c.call('tools/call', {'name': name, 'arguments': args});

    String text(Map r) => ((r['content'] as List).single as Map)['text'] as String;

    List<String> zeilen() => [for (final e in protokoll.eintraege) e.text];

    /// Wartet, bis [bedingung] gilt ([was]), höchstens bis zur Notbremse (#486).
    Future<void> bis(bool Function() bedingung, String was) =>
        bisWahr(bedingung, was: was, frist: notbremse, diagnose: () => 'Log:\n${zeilen().join('\n')}');

    test('ohne Anhängen keine Verbindung: Das laufende Plugin bekommt keine Anfrage, und es gibt keine Werkzeuge', () async {
      var anfragen = 0;
      final fremd = await _fremderServer(port, const ['beispiel_echo'], gezaehlt: () => anfragen++);
      stopps.add(fremd);
      final l = neueLaufende();
      final client = await verbinden(einstellungen.profile.first, l);

      expect(await werkzeugnamen(client), isNot(contains('beispiel_echo')));
      expect(l.entwicklung, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(anfragen, 0);
    });

    test('nach dem Anhängen: verbunden, in jedem Profil eingeschaltet, nichts in den Einstellungen, kein Schlüssel im Protokoll',
        () async {
      await pluginStarten();
      final l = neueLaufende();

      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);

      expect(l.entwicklung, (name: 'Beispiel', verbunden: true));
      final a = await verbinden(einstellungen.profile[0], l);
      final b = await verbinden(einstellungen.profile[1], l);
      expect(await werkzeugnamen(a), containsAll(['beispiel_echo', 'beispiel_absturz']));
      expect(await a.tool('beispiel_echo', {'text': 'a'}), 'Echo: a\nProfil: moodle\nAufruf-Token: erhalten\nSchnittstelle: 3');
      expect(await b.tool('beispiel_echo', {'text': 'b'}), contains('Profil: moodle-test\n'));
      expect(zeilen(), contains('Entwicklungs-Plugin „Beispiel“ verbunden (${beispielWerkzeuge.length} Werkzeuge)'));
      expect(zeilen().join('\n'), isNot(contains(_schluessel)));
      expect(einstellungen.gespeichert, 0);
      expect(einstellungen.plugins, isEmpty);
    });

    test('über die Brücke stehen seine Werkzeuge in tools/list und lassen sich aufrufen', () async {
      await pluginStarten();
      final l = neueLaufende();
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      await verbinden(einstellungen.profile.first, l);

      // Was die Brücke ohne die App hätte (`--werkzeugliste`): nichts vom
      // Entwicklungs-Plugin, denn darüber steht nichts in den Einstellungen.
      final ohneApp = Werkzeugliste.ausJson(await werkzeuglisteFuerBruecke(
        einstellungen: () => File(p.join(wurzel.path, 'einstellungen.json')),
        plugins: () => Directory(p.join(wurzel.path, 'plugins')),
      ))!;
      final aus = <Map>[];
      final ein = StreamController<List<int>>();
      final bruecke = Bruecke(
        verbinden: () => standardKanalOrt.verbinden('moodle'),
        listeHolen: () async => ohneApp,
        appStarten: () async => fail('tools/list startet die App nie'),
        ausgabe: (z) => aus.add(jsonDecode(z) as Map),
      );
      final fertig = bruecke.laufen(ein.stream);
      Future<Map> anfrage(int id, String methode, [Map<String, Object?>? params]) async {
        ein.add(utf8.encode('${jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': methode, 'params': ?params})}\n'));
        await bis(() => aus.any((n) => n['id'] == id), 'The bridge answering $methode');
        return aus.firstWhere((n) => n['id'] == id)['result'] as Map;
      }

      await anfrage(1, 'initialize', {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'contract-test', 'version': '1'},
      });
      final liste = await anfrage(2, 'tools/list');
      expect([for (final t in liste['tools'] as List) (t as Map)['name']], containsAll(['status', 'beispiel_echo']));
      final echo = await anfrage(3, 'tools/call', {'name': 'beispiel_echo', 'arguments': {'text': 'a'}});
      expect(text(echo), startsWith('Echo: a'));
      await ein.close();
      await fertig;
    });

    test('mit einem anderen Schlüssel beim Plugin keine Verbindung', () async {
      await pluginStarten(schluessel: 'ein-anderer-schluessel');
      // The wrong key never connects; the attempt ends with its limit.
      final l = neueLaufende(frist: const Duration(seconds: 2));

      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);

      expect(l.entwicklung, (name: 'Beispiel', verbunden: false));
      expect(l.werkzeuge(einstellungen.profile.first), isEmpty);
    });

    test('neu gestartet: Die App verbindet sich wieder, mit demselben Schlüssel; dazwischen nennen die Werkzeuge den Grund',
        () async {
      final erster = await pluginStarten();
      final l = neueLaufende();
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      final client = await verbinden(einstellungen.profile.first, l);
      expect(await client.tool('beispiel_echo', {'text': 'vorher'}), startsWith('Echo: vorher'));

      await pluginBeenden(erster);
      await bis(() => l.entwicklung?.verbunden == false, 'The app noticing the plugin is gone');

      final r = await aufruf(client, 'beispiel_echo', {'text': 'weg'});
      expect(r['isError'], true);
      expect(text(r), contains('Entwicklungs-Plugin „Beispiel“ ist gerade nicht verbunden'));
      final neu = McpTestClient(einstellungen.profile.first.port);
      clients.add(neu);
      await neu.initialize();
      expect(await werkzeugnamen(neu), contains('beispiel_echo'), reason: 'die zuletzt bekannten bleiben gelistet');
      expect(l.entwicklung, (name: 'Beispiel', verbunden: false));

      await pluginStarten();
      await bis(() => l.entwicklung?.verbunden == true, 'The app connecting to the plugin');

      expect(await client.tool('beispiel_echo', {'text': 'nachher'}), startsWith('Echo: nachher'));
      expect(zeilen(), contains(startsWith('Verbindung zum Entwicklungs-Plugin „Beispiel“ verloren')));
      expect(zeilen(), contains('Entwicklungs-Plugin „Beispiel“ wieder verbunden (${beispielWerkzeuge.length} Werkzeuge)'));
      expect(zeilen().join('\n'), isNot(contains(_schluessel)));
      expect(einstellungen.gespeichert, 0);
    });

    test('Datenschutzprüfung: Antwort und Fehlertext eines angehängten Plugins gehen mit Treffer nur nach „trotzdem senden“ an die KI', () async {
      final server = await _sperrServer(port);
      stopps.add(server);
      final l = LaufendePlugins(
        protokoll,
        entwicklungsIntervall: const Duration(milliseconds: 200),
        entwicklungsFrist: notbremse, // the server already runs; see neueLaufende
      );
      laufende.add(l);
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      l.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
      final client = await verbinden(einstellungen.profile.first, l);

      final mitName = await aufruf(client, 'beispiel_probe', {'fall': 'text', 'text': 'Abgabe von Erika'});
      final fehler = await aufruf(client, 'beispiel_probe', {'fall': 'fehler', 'text': 'Keine Abgabe von Mustermann'});
      final struktur = await aufruf(client, 'beispiel_probe', {'fall': 'struktur'});
      final andere = await aufruf(client, 'beispiel_probe', {'fall': 'andere'});
      final frei = await aufruf(client, 'beispiel_probe', {'fall': 'text', 'text': 'Abgabe vollständig'});

      for (final r in [mitName, fehler]) {
        expect(r['isError'], true);
        expect(text(r), gesperrtText('Beispiel', 'beispiel_probe'));
      }
      expect(struktur['isError'], isNot(true));
      expect(text(struktur), 'Ohne Namen.');
      expect(andere['isError'], isNot(true));
      expect(text(andere), startsWith('Ohne Namen.\n'));
      expect(text(andere), contains('2 Inhalte'));
      expect(text(frei), 'Abgabe vollständig');
      for (final r in [mitName, fehler, struktur, andere]) {
        expect(jsonEncode(r).toLowerCase(), isNot(contains('erika')));
        expect(jsonEncode(r).toLowerCase(), isNot(contains('mustermann')));
      }
      final ohneArgumente = zeilen().where((z) => !z.startsWith('beispiel_probe({'));
      expect(ohneArgumente.join('\n').toLowerCase(), isNot(contains('erika')));
      expect(ohneArgumente.join('\n').toLowerCase(), isNot(contains('mustermann')));
      expect(
        zeilen().where((z) => z == 'Plugin „Beispiel“, Werkzeug beispiel_probe: Datenschutzwarnung, 1 Treffer, gesperrt'),
        hasLength(2),
      );
    });

    test('Datenschutzprüfung beim Wiederverbinden: die Namen bleiben, eine Werkzeugliste mit einem Namen lässt sich laden', () async {
      final erster = await _sperrServer(port);
      final l = LaufendePlugins(
        protokoll,
        entwicklungsIntervall: const Duration(milliseconds: 200),
        entwicklungsFrist: notbremse, // the server already runs; see neueLaufende
      );
      laufende.add(l);
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      l.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
      await erster();
      await bis(() => l.entwicklung?.verbunden == false, 'The app noticing the plugin is gone');

      // Neu gebaut, jetzt mit dem Namen in der Beschreibung eines Werkzeugs.
      final mitName = await _sperrServer(port, beschreibung: 'Probe für Erika');
      stopps.add(mitName);
      await bis(() => l.entwicklung?.verbunden == true, 'The app connecting to the plugin');
      expect(zeilen().where((z) => z.contains('Werkzeugliste gesperrt')), isEmpty);

      final client = await verbinden(einstellungen.profile.first, l);
      final r = await aufruf(client, 'beispiel_probe', {'fall': 'text', 'text': 'Erika'});

      expect(r['isError'], true, reason: 'die Namen blieben, die Antwort fragt');
      expect(text(r), gesperrtText('Beispiel', 'beispiel_probe'));
      expect(zeilen().where((z) => !z.startsWith('beispiel_probe({')).join('\n'), isNot(contains('Erika')));
    });

    test('ein Absturz ist hier kein Ausfall: kein Neustart durch die App, keine Ausfallanzeige', () async {
      await pluginStarten();
      var starts = 0;
      final l = neueLaufende(gestartet: () => starts++);
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      final client = await verbinden(einstellungen.profile.first, l);

      final r = await aufruf(client, 'beispiel_absturz');

      expect(r['isError'], true);
      expect(text(r), contains('gerade nicht verbunden'));
      expect(starts, 0);
      expect(l.ausgefalleneNamen, isEmpty);
      expect(l.entwicklung, (name: 'Beispiel', verbunden: false));
    });

    group('During a call (#877)', () {
      late FakeZeit clock;
      late _SlowPlugin plugin;

      setUp(() async {
        clock = FakeZeit();
        plugin = _SlowPlugin(port);
        await plugin.start();
        stopps.add(plugin.stop);
      });

      Iterable<String> lost() => zeilen().where((z) => z.startsWith('Verbindung zum Entwicklungs-Plugin'));

      /// With [monitored] false the app does not notice a restart by itself.
      Future<(LaufendePlugins, McpTestClient)> attach({bool monitored = true}) async {
        final l = monitored
            ? neueLaufende(timer: clock.fabrik)
            : neueLaufende(timer: clock.fabrik, interval: const Duration(hours: 1));
        await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
        return (l, await verbinden(einstellungen.profile.first, l));
      }

      /// Lets the limit of the ping run out that the busy plugin holds back.
      Future<void> expirePing() async {
        await bis(() => plugin.heldRequests > 0, 'A ping arriving at the busy plugin');
        await bis(() => clock.timer.any((t) => t.faellig - clock.jetzt == notbremse), 'The app waiting for the ping');
        await clock.vor(notbremse);
      }

      const waitAction = [
        {'id': 'wait_action', 'text': 'Wait', 'forAi': true},
      ];

      /// Changes the description file of the plugin.
      void describe(Map<String, Object?> changes) {
        final file = File(p.join(ordner, 'plugin.json'));
        file.writeAsStringSync(jsonEncode({...jsonDecode(file.readAsStringSync()) as Map, ...changes}));
      }

      /// A connection of its own, without the monitoring of the app.
      Future<PluginVerbindung> connect(int port) async {
        final connection = await PluginVerbindung.verbinden(
          port: port,
          schluessel: _schluessel,
          kurzname: 'beispiel',
          vergeben: const {},
          frist: notbremse,
        );
        stopps.insert(0, connection.schliessen);
        return connection;
      }

      WerkzeugAufruf callOf(String tool) => WerkzeugAufruf(
        name: tool,
        args: const {},
        profil: einstellungen.profile.first,
        token: 'token',
        abbruch: Completer<void>().future,
      );

      test('a plugin computing longer than the ping limit stays connected; monitoring goes on afterwards', () async {
        final (l, client) = await attach();

        final answer = aufruf(client, 'beispiel_compute');
        for (var i = 0; i < 3; i++) {
          await expirePing();
        }
        expect(plugin.heldRequests, 1, reason: 'one open ping, however long the plugin computes');
        plugin.answerHeld();
        plugin.finishCalls();

        expect(text(await answer), 'done');
        expect(lost(), isEmpty);
        expect(l.entwicklung, (name: 'Beispiel', verbunden: true));

        plugin.holdRequests();
        await expirePing();
        await bis(() => lost().isNotEmpty, 'The app noticing that the idle plugin no longer answers');
        plugin.answerHeld();
      });

      test('after the time limit of a call the ping limit applies again, even if the plugin still computes', () async {
        final (_, client) = await attach();

        final answer = aufruf(client, 'beispiel_compute');
        await expirePing();
        expect(lost(), isEmpty);
        await clock.vor(zeitgrenzeVorgabe);

        expect(text(await answer), startsWith('Zeitgrenze überschritten'));
        if (lost().isEmpty) await expirePing();
        await bis(() => lost().isNotEmpty, 'The app noticing that the plugin does not answer');
        plugin.answerHeld();
      });

      test('a ping that fails after its limit ends the connection, even if the call itself does not fail', () async {
        final (_, client) = await attach();
        final answer = aufruf(client, 'beispiel_compute');
        await expirePing();
        expect(lost(), isEmpty);

        plugin.answerHeld(accept: false);

        final r = await answer;
        expect(r['isError'], true);
        expect(text(r), contains('gerade nicht verbunden'));
        expect(lost(), hasLength(1));
      });

      test('when the plugin ends, all calls fail with the message, even if the ping gets no answer', () async {
        final (_, client) = await attach();
        final answers = [aufruf(client, 'beispiel_wait'), aufruf(client, 'beispiel_wait')];
        await bis(() => plugin.receivedCalls == 2, 'Both calls arriving at the plugin');

        await plugin.stop();
        // Windows reports the refused connection only after about two seconds,
        // as late as the limit of the ping; the limit may come first.
        await clock.vor(notbremse);

        for (final r in await Future.wait(answers)) {
          expect(r['isError'], true);
          expect(text(r), contains('gerade nicht verbunden'));
        }
        expect(lost(), hasLength(1));
      });

      test('when the plugin restarts at once, the call fails with the message and the app connects again', () async {
        final (_, client) = await attach();
        final answer = aufruf(client, 'beispiel_wait');
        await bis(() => plugin.receivedCalls == 1, 'The call arriving at the plugin');

        await plugin.stop();
        await plugin.start();

        final r = await answer;
        expect(r['isError'], true);
        expect(text(r), contains('gerade nicht verbunden'));
        await bis(() => zeilen().any((z) => z.contains('wieder verbunden')), 'The app connecting again');
        expect(lost(), hasLength(1));
      });

      for (final (kind, tool) in const [('calls', 'beispiel_wait'), ('actions', 'beispiel_wait_action')]) {
        test('two $kind after an unnoticed restart: one runs once, the other fails with a clear message', () async {
          describe({'actions': waitAction});
          final (_, client) = await attach(monitored: false);
          await plugin.stop();
          plugin.holdRequests();
          await plugin.start();
          final failed = Completer<Map>();
          final answers = [
            for (var i = 0; i < 2; i++)
              aufruf(client, tool).then((r) {
                if (r['isError'] == true) failed.complete(r);
                return r;
              }),
          ];
          await bis(() => plugin.heldRequests == 2, 'Both requests arriving before either is rejected');

          plugin.answerHeld();

          expect(text(await failed.future), sessionChangedText('Beispiel'));
          await bis(() => plugin.receivedCalls == 1, 'The other request arriving');
          plugin.finishCalls();
          expect([for (final r in await Future.wait(answers)) text(r)], contains('done'));
          expect(plugin.receivedCalls, 1);
        });
      }

      test('a call cut off by a call that began a new session fails with a clear message', () async {
        final restarted = _SlowPlugin(await freierPort());
        await restarted.start();
        stopps.add(restarted.stop);
        final proxy = await _Proxy.start(port);
        stopps.add(proxy.stop);
        describe({'developmentPort': proxy.port});
        final (_, client) = await attach(monitored: false);
        final first = aufruf(client, 'beispiel_wait');
        await bis(() => plugin.receivedCalls == 1, 'The first call arriving at the plugin');

        await proxy.switchTo(restarted.port);
        final second = aufruf(client, 'beispiel_wait');

        final r = await first;
        expect(r['isError'], true);
        expect(text(r), sessionChangedText('Beispiel'));
        await bis(() => restarted.receivedCalls == 1, 'The second call arriving at the restarted plugin');
        restarted.finishCalls();
        expect(text(await second), 'done');
        expect((plugin.receivedCalls, restarted.receivedCalls), (1, 1));
      });

      group('the plugin answers as a resumable stream (#879)', () {
        setUp(() async {
          await plugin.stop();
          plugin = _SlowPlugin(port, resumable: true);
          await plugin.start();
          stopps.add(plugin.stop);
        });

        for (final (kind, tool) in const [('a call', 'beispiel_wait'), ('an action', 'beispiel_wait_action')]) {
          test('a restart during $kind: received once, fails with the message, the app connects again', () async {
            describe({'actions': waitAction});
            final (l, client) = await attach();
            final answer = aufruf(client, tool);
            await bis(() => plugin.receivedCalls == 1, 'The request arriving at the plugin');

            await plugin.stop();
            await plugin.start();

            final r = await answer;
            expect(r['isError'], true);
            expect(text(r), contains('gerade nicht verbunden'));
            await bis(() => zeilen().any((z) => z.contains('wieder verbunden')), 'The app connecting again');
            expect(plugin.receivedCalls, 1);

            final second = aufruf(client, tool);
            await bis(() => plugin.receivedCalls == 2, 'A new request arriving at the restarted plugin');
            plugin.finishCalls();
            expect(text(await second), 'done');
            expect(l.entwicklung, (name: 'Beispiel', verbunden: true));
          });
        }

        test('a restart during two calls: each received once, both fail with the message', () async {
          final (_, client) = await attach();
          final answers = [aufruf(client, 'beispiel_wait'), aufruf(client, 'beispiel_wait')];
          await bis(() => plugin.receivedCalls == 2, 'Both calls arriving at the plugin');

          await plugin.stop();
          await plugin.start();

          for (final r in await Future.wait(answers)) {
            expect(r['isError'], true);
            expect(text(r), contains('gerade nicht verbunden'));
          }
          expect(plugin.receivedCalls, 2);
        });

        test('an answer that only breaks off is resumed in the same session, without a second call', () async {
          final proxy = await _Proxy.start(port);
          stopps.insert(0, proxy.stop);
          final connection = await connect(proxy.port);
          final answer = connection.aufrufen(callOf('beispiel_wait'));
          await bis(() => plugin.receivedCalls == 1, 'The call arriving at the plugin');
          await bis(() => proxy.callAnswerBegan, 'The answer beginning with an event ID');

          await proxy.breakConnections();
          await bis(() => plugin.resumptions > 0, 'mcp_dart resuming the answer');
          plugin.finishCalls();

          expect(await answer, 'done');
          expect(plugin.receivedCalls, 1);
        });
      });

      group('the connection itself', () {
        late PluginVerbindung connection;

        setUp(() async => connection = await connect(port));

        Future<String> call(String tool) => connection.aufrufen(callOf(tool));

        test('a call answered since the limit began shows that the plugin is there', () async {
          final answer = call('beispiel_compute');
          await bis(() => plugin.receivedCalls == 1, 'The call arriving at the plugin');
          final alive = connection.lebt(frist: notbremse, timer: clock.fabrik);
          await bis(() => plugin.heldRequests == 1, 'The ping arriving at the plugin');
          plugin.finishCalls();
          expect(await answer, 'done');

          await clock.vor(notbremse);
          expect(await alive, isTrue);

          final aliveLater = connection.lebt(frist: notbremse, timer: clock.fabrik);
          await clock.vor(notbremse);
          expect(await aliveLater, isFalse, reason: 'nothing answered within this limit');
          plugin.answerHeld();
        });

        test('a ping that begins a new session while a call is on its way does not repeat the call', () async {
          final restarted = _SlowPlugin(await freierPort());
          await restarted.start();
          stopps.add(restarted.stop);
          final proxy = await _Proxy.start(port);
          stopps.add(proxy.stop);
          final connection = await connect(proxy.port);
          final answer = expectLater(connection.aufrufen(callOf('beispiel_wait')), throwsA(isA<InterruptedRequest>()));
          await bis(() => plugin.receivedCalls == 1, 'The call arriving at the plugin');

          await proxy.switchTo(restarted.port);
          await connection.lebt(frist: notbremse);

          await answer;
          expect(await connection.lebt(frist: notbremse), isFalse, reason: 'the session is a new one');
          expect(plugin.receivedCalls, 1);
          expect(restarted.receivedCalls, 0);
        });

        test('a call already running in the session of a restarted plugin is not cut off', () async {
          await plugin.stop();
          await plugin.start();
          final answer = call('beispiel_wait');
          await bis(() => plugin.receivedCalls == 1, 'The call arriving at the restarted plugin');

          expect(await connection.lebt(frist: notbremse), isTrue);
          plugin.finishCalls();
          expect(await answer, 'done');
          expect(await connection.lebt(frist: notbremse), isFalse, reason: 'the plugin was restarted');
        });
      });
    });

    test('a restart between two pings is noticed: the app connects again and reads the tools again', () async {
      final first = await _fremderServer(port, const ['beispiel_old']);
      final l = neueLaufende();
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);

      await first();
      stopps.add(await _fremderServer(port, const ['beispiel_new']));

      await bis(
        () => l.werkzeuge(einstellungen.profile.first).any((w) => w.name == 'beispiel_new'),
        'The app reading the tools of the restarted plugin',
      );
    });

    test('ein installiertes Plugin mit demselben Kurznamen startet nicht; seine Zustimmung bleibt unberührt', () async {
      await pluginStarten();
      final installiert = Directory(p.join(wurzel.path, 'plugins', 'beispiel'))..createSync(recursive: true);
      File(exe).copySync(p.join(installiert.path, beispielProgramm));
      File(p.join(beispielOrdner, 'plugin.json')).copySync(p.join(installiert.path, 'plugin.json'));
      final plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(wurzel.path, 'plugins')));
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {'standard'});
      final vorher = jsonEncode(einstellungen.zuJson());
      final gespeichert = einstellungen.gespeichert;
      var starts = 0;
      final l = neueLaufende(gestartet: () => starts++);

      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);
      await l.starten(plugins, eingebaut: eingebaut);

      final e = plugins.eintraege.single;
      expect(starts, 0);
      expect(l.laeuft(e), isFalse);
      expect(l.startfehler(e), contains('Entwicklungs-Plugin mit demselben Kurznamen'));
      expect(l.werkzeuge(einstellungen.profile.first).map((w) => w.name), beispielWerkzeuge);
      expect(jsonEncode(einstellungen.zuJson()), vorher);
      expect(einstellungen.gespeichert, gespeichert);
      expect(einstellungen.plugins['beispiel']!.zugestimmt, isTrue);
    });

    test('beim Beenden der App trennt sie nur die Verbindung; das Plugin gehört seinem Entwickler und läuft weiter', () async {
      final pr = await pluginStarten();
      final l = neueLaufende();
      await l.anhaengen(vorbereitet(), eingebaut: eingebaut);

      await l.beenden();

      expect(await prozessLaeuft(pr.pid), isTrue);
      expect(zeilen(), contains('Verbindung zum Entwicklungs-Plugin „Beispiel“ getrennt'));
      expect(l.entwicklung, (name: 'Beispiel', verbunden: false));
    });
  });
}

/// Ein kleiner MCP-Server an Stelle des Plugins auf [port] mit dem Werkzeug
/// `beispiel_probe`: Je nach `fall` gibt es `text` zurück, als Antwort oder
/// als Fehler, oder Text ohne Namen neben strukturierten oder anderen
/// Inhalten, die einen Namen tragen. [beschreibung] ist die Beschreibung des
/// Werkzeugs in der Liste.
Future<Future<void> Function()> _sperrServer(int port, {String beschreibung = 'Probe'}) async {
  final server = StreamableMcpServer(
    serverFactory: (_) {
      final s = McpServer(const Implementation(name: 'sperre', version: '1'));
      s.registerTool(
        'beispiel_probe',
        description: beschreibung,
        inputSchema: JsonSchema.object(properties: {'fall': JsonSchema.string(), 'text': JsonSchema.string()}),
        callback: (args, extra) async => switch (args['fall']) {
          'fehler' => CallToolResult(content: [TextContent(text: '${args['text']}')], isError: true),
          'struktur' => const CallToolResult(
            content: [TextContent(text: 'Ohne Namen.')],
            structuredContent: {'wer': 'Erika Mustermann'},
          ),
          'andere' => CallToolResult.fromContent([
            const TextContent(text: 'Ohne Namen.'),
            const ImageContent(data: 'iVBORw0KGgo=', mimeType: 'image/png'),
            const EmbeddedResource(
              resource: TextResourceContents(uri: 'file:///abgabe.txt', text: 'Abgabe von Erika Mustermann'),
            ),
          ]),
          _ => CallToolResult.fromContent([TextContent(text: '${args['text']}')]),
        },
      );
      return s;
    },
    host: '127.0.0.1',
    port: port,
    path: '/mcp',
    enableJsonResponse: true,
    authenticator: (r) => r.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $_schluessel',
  );
  await server.start();
  return server.stop;
}

/// An MCP server in place of the plugin whose calls run until [finishCalls].
/// Like a computing plugin, `beispiel_compute` also holds back every further
/// request until [answerHeld]; `beispiel_wait` lets other requests through.
///
/// With [resumable] it answers as an SSE stream with event IDs, which mcp_dart
/// resumes by itself when it breaks; otherwise with JSON. After a restart it
/// then answers the resumption of a call before anything else from the old
/// session: which request is rejected first decides what mcp_dart does with the
/// call. For the same reason it offers no stream outside of calls.
class _SlowPlugin {
  _SlowPlugin(this.port, {this.resumable = false});

  final int port;
  final bool resumable;
  StreamableMcpServer? _server;
  Completer<bool>? _gate;
  var _finished = Completer<void>();
  var _sessionBegun = Completer<void>();

  /// The requests held back right now.
  int heldRequests = 0;

  /// The calls and actions that have arrived, also before a restart.
  int receivedCalls = 0;

  /// The GET requests that resume a broken SSE answer.
  int resumptions = 0;

  void holdRequests() => _gate = Completer<bool>();

  /// Lets the held requests through, or rejects them.
  void answerHeld({bool accept = true}) {
    _gate?.complete(accept);
    _gate = null;
  }

  void finishCalls() {
    _finished.complete();
    _finished = Completer<void>();
  }

  Future<void> start() async {
    final sessionBegun = _sessionBegun = Completer<void>();
    final server = _server = StreamableMcpServer(
      serverFactory: (_) {
        final s = McpServer(const Implementation(name: 'slow', version: '1'));
        s.server.setRequestHandler<JsonRpcRequest>(
          methodeAktion,
          (request, extra) async {
            receivedCalls++;
            await _finished.future;
            return const AktionAntwort(text: 'done');
          },
          (id, params, meta) => JsonRpcRequest(id: id, method: methodeAktion, params: params, meta: meta),
        );
        for (final tool in const ['beispiel_compute', 'beispiel_wait']) {
          s.registerTool(
            tool,
            description: 'Probe',
            inputSchema: JsonSchema.object(properties: {}),
            callback: (args, extra) async {
              receivedCalls++;
              if (tool == 'beispiel_compute') holdRequests();
              await _finished.future;
              return CallToolResult.fromContent([const TextContent(text: 'done')]);
            },
          );
        }
        return s;
      },
      host: '127.0.0.1',
      port: port,
      path: '/mcp',
      enableJsonResponse: !resumable,
      eventStore: resumable ? InMemoryEventStore() : null,
      authenticator: (r) async {
        if (r.method == 'GET' && r.headers.value('last-event-id') != null) {
          resumptions++;
        } else if (resumable && r.method == 'GET') {
          return false;
        } else if (r.headers.value('mcp-session-id') == null) {
          if (!sessionBegun.isCompleted) sessionBegun.complete();
        } else if (resumable) {
          await sessionBegun.future;
        }
        final gate = _gate;
        if (gate != null) {
          heldRequests++;
          final accepted = await gate.future;
          heldRequests--;
          if (!accepted) return false;
        }
        return r.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $_schluessel';
      },
    );
    await server.start();
  }

  Future<void> stop() async {
    answerHeld();
    if (!_sessionBegun.isCompleted) _sessionBegun.complete();
    await _server?.stop();
    _server = null;
  }
}

/// Ein kleiner MCP-Server an Stelle des Plugins auf [port], mit dem Schlüssel
/// der Tests, der die Werkzeuge [namen] anbietet und `ok` antwortet.
/// [gezaehlt] erfährt jede Anfrage, auch eine ohne Schlüssel.
Future<Future<void> Function()> _fremderServer(int port, List<String> namen, {void Function()? gezaehlt}) async {
  final server = StreamableMcpServer(
    serverFactory: (_) {
      final s = McpServer(const Implementation(name: 'fremd', version: '1'));
      for (final n in namen) {
        s.registerTool(
          n,
          description: 'Probe',
          inputSchema: JsonSchema.object(properties: {}),
          callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
        );
      }
      return s;
    },
    host: '127.0.0.1',
    port: port,
    path: '/mcp',
    enableJsonResponse: true,
    authenticator: (r) {
      gezaehlt?.call();
      return r.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $_schluessel';
    },
  );
  await server.start();
  return server.stop;
}

/// Passes connections on to the plugin at a port and can break them off or
/// lead new ones to another plugin while the plugin keeps running.
class _Proxy {
  _Proxy._(this._listener, this._target) {
    _listener.listen((client) => unawaited(_connect(client)));
  }

  static Future<_Proxy> start(int target) async => _Proxy._(await ServerSocket.bind('127.0.0.1', 0), target);

  final ServerSocket _listener;
  int _target;
  final _connections = <_ProxyConnection>[];

  int get port => _listener.port;

  /// Whether the client got the first event ID of the answer to a call.
  bool callAnswerBegan = false;

  Future<void> _connect(Socket client) async {
    final plugin = await Socket.connect('127.0.0.1', _target);
    final connection = _ProxyConnection(client, plugin);
    _connections.add(connection);
    void pass(Socket from, Socket to, void Function(String) seen) => from.listen(
      (data) {
        to.add(data);
        seen(latin1.decode(data));
      },
      onError: (_) => to.destroy(),
      onDone: to.destroy,
    );
    pass(client, plugin, (text) => connection.carriesCall |= text.contains('"tools/call"'));
    pass(plugin, client, (text) => callAnswerBegan |= connection.carriesCall && text.contains('id: '));
    // A broken connection also fails here; the listeners above handle it.
    client.done.ignore();
    plugin.done.ignore();
  }

  Future<void> breakConnections() => _close((_) => true);

  /// Leads every connection from now on to [target]; one with a call stays.
  Future<void> switchTo(int target) {
    _target = target;
    return _close((c) => !c.carriesCall);
  }

  Future<void> _close(bool Function(_ProxyConnection) which) async {
    final closing = _connections.where(which).toList();
    _connections.removeWhere(closing.contains);
    for (final c in closing) {
      await c.client.close();
      await c.plugin.close();
    }
  }

  Future<void> stop() async {
    await _listener.close();
    for (final c in _connections) {
      c.client.destroy();
      c.plugin.destroy();
    }
  }
}

class _ProxyConnection {
  _ProxyConnection(this.client, this.plugin);

  final Socket client;
  final Socket plugin;
  bool carriesCall = false;
}
