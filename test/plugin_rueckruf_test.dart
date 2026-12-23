// Update-Stufen, Rückruf, „eingestellt“ und der tägliche Abruf der Liste
// (E46), gegen ein nachgestelltes GitHub. Alle Angaben erfunden.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/marketplace/liste.dart';
import 'package:moocp/marketplace/marketplace.dart';
import 'package:moocp/marketplace/vermerke.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plattform/kindprozess.dart';
import 'package:moocp/plugin/plugin_update.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/skills.dart';
import 'package:moocp/plugin/werkzeugliste.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/updateliste.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart' show EinstellungenOhneDatei;
import 'hilfen/github_doppel.dart';

MarketplaceListe _liste(List<Map<String, Object?>> eintraege) =>
    MarketplaceListe.ausText(jsonEncode({'format': 1, 'plugins': eintraege}));

Map<String, Object?> _eintrag({List<Object?>? rueckrufe, String? eingestellt}) => {
  'shortName': 'beispiel',
  'repository': 'beispiel-org/moocp-beispiel',
  'recalls': ?rueckrufe,
  if (eingestellt != null) 'discontinued': {'reason': eingestellt},
};

/// Merkt, was gefragt wurde; installiert und deinstalliert nichts.
class _Dialoge implements PluginPruefDialoge {
  final List<String> ablauf = [];

  @override
  Future<bool> schnittstelle(PluginEintrag e, {bool moocpUpdate = false, PluginUpdatePruefung? pruefung}) async => false;
  @override
  Future<bool> moocpAktualisieren() async => false;
  @override
  Future<PluginGepruefteInstallation?> angebot(PluginUpdatePruefung p) async {
    ablauf.add('angebot ${p.neu!.version}');
    return null;
  }

  @override
  Future<void> adressenWeg(PluginUpdatePruefung p) async {}
  @override
  Future<bool> rueckruf(PluginEintrag e, String grund) async {
    ablauf.add('rueckruf $grund');
    return false;
  }

  @override
  Future<bool> eingestellt(PluginEintrag e, String grund) async {
    ablauf.add('eingestellt $grund');
    return false;
  }
}

/// Ein Programm, das mit dem Ende seiner Standardeingabe endet.
class _Prozess implements Process {
  _Prozess() {
    _eingabe.stream.listen((_) {}, onDone: () => kill());
  }

  // Closed by the code under test through `stdin.close()`.
  // ignore: close_sinks
  final _eingabe = StreamController<List<int>>();
  // ignore: close_sinks
  late final IOSink _stdin = IOSink(_eingabe.sink);
  final _ende = Completer<int>();

  @override
  Future<int> get exitCode => _ende.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_ende.isCompleted) _ende.complete(0);
    return true;
  }

  @override
  int get pid => 999999;
  @override
  IOSink get stdin => _stdin;
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
}

void main() {
  late Directory wurzel;
  late File datei;
  late Protokoll protokoll;
  late EinstellungenOhneDatei einstellungen;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('moocp_rueckruf_');
    datei = File(p.join(wurzel.path, 'marketplace-vermerke.json'));
    protokoll = Protokoll();
    einstellungen = EinstellungenOhneDatei();
  });
  tearDown(() => wurzel.deleteSync(recursive: true));

  Directory pluginOrdner(Map<String, Object?> beschreibung) {
    final ordner = Directory(p.join(wurzel.path, 'plugins', 'beispiel'))..createSync(recursive: true);
    File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(beschreibung));
    return ordner.parent;
  }

  Future<Plugins> zugestimmt([Map<String, Object?>? beschreibung]) async {
    final plugins = await Plugins.laden(einstellungen, protokoll, pluginOrdner(beschreibung ?? beispielBeschreibung()));
    plugins.vermerke = PluginVermerke.laden(datei);
    await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {'standard'});
    return plugins;
  }

  group('Vermerke', () {
    test('ein Rückruf gilt für die genannten Versionen und überdauert den Neustart', () async {
      final v = PluginVermerke.laden(datei);
      await v.uebernehmen(_liste([_eintrag(rueckrufe: [{'versions': ['1.0.0'], 'reason': 'Lücke.'}])]));
      final neu = PluginVermerke.laden(datei);
      expect(neu.rueckruf('beispiel', '1.0.0'), 'Lücke.');
      expect(neu.rueckruf('beispiel', '1.0.1'), isNull);
    });

    test('ein fehlender Eintrag, eine leere oder kaputte Liste heben nichts auf', () async {
      final v = PluginVermerke.laden(datei);
      await v.uebernehmen(_liste([_eintrag(rueckrufe: [{'reason': 'Schadcode.'}], eingestellt: 'Ende.')]));
      await v.uebernehmen(_liste([]));
      expect(v.rueckruf('beispiel', '9.9.9'), 'Schadcode.');
      expect(v.eingestellt('beispiel'), 'Ende.');
      expect(PluginVermerke.laden(datei).rueckruf('beispiel', '1.0.0'), 'Schadcode.');
    });

    test('steht der Eintrag ohne Vermerk in der Liste, ist er aufgehoben', () async {
      final v = PluginVermerke.laden(datei);
      await v.uebernehmen(_liste([_eintrag(rueckrufe: [{'reason': 'Irrtum.'}])]));
      await v.uebernehmen(_liste([_eintrag()]));
      expect(v.rueckruf('beispiel', '1.0.0'), isNull);
      expect(PluginVermerke.laden(datei).rueckruf('beispiel', '1.0.0'), isNull);
    });

    test('eine kaputte Datei gilt als keine und steht im Protokoll', () {
      datei.writeAsStringSync('{');
      expect(PluginVermerke.laden(datei, protokoll).rueckruf('beispiel', '1.0.0'), isNull);
      expect(protokoll.eintraege.map((z) => z.text).join(), contains('Rückrufe nicht lesbar'));
    });

    test('beim Melden steht der neue Stand schon in der Datei', () async {
      final v = PluginVermerke.laden(datei);
      final gelesen = <String?>[];
      v.addListener(() => gelesen.add(PluginVermerke.laden(datei).rueckruf('beispiel', '1.0.0')));
      await v.uebernehmen(_liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]));
      expect(gelesen, ['Lücke.']);
    });
  });

  group('Stand eines Plugins', () {
    test('zurückgerufen: nicht aktiv, keine Zustimmung offen, nicht einschaltbar', () async {
      final plugins = await zugestimmt();
      final e = plugins.eintraege.single;
      expect(plugins.aktivIn('standard'), isNotEmpty);
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]));
      expect(plugins.stand(e).zustand, PluginZustand.zurueckgerufen);
      expect(plugins.aktivIn('standard'), isEmpty);
      expect(plugins.offene, isEmpty);
      expect(plugins.rueckrufGrund(e), 'Lücke.');
    });

    test('„eingestellt“ läuft weiter', () async {
      final plugins = await zugestimmt();
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(eingestellt: 'Ende.')]));
      expect(plugins.aktivIn('standard'), isNotEmpty);
      expect(plugins.eingestelltGrund(plugins.eintraege.single), 'Ende.');
    });

    test('ein Plugin aus einer Datei ohne Zustimmung ist ebenso zurückgerufen', () async {
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginOrdner(beispielBeschreibung()));
      plugins.vermerke = PluginVermerke.laden(datei);
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]));
      expect(plugins.stand(plugins.eintraege.single).zustand, PluginZustand.zurueckgerufen);
      expect(plugins.offene, isEmpty);
    });
  });

  group('Durchsetzung', () {
    final rueckruf = _liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]);

    test('Laufendes endet, nichts startet neu, Werkzeuge und Skills fallen weg', () async {
      final ordner = pluginOrdner({
        ...beispielBeschreibung(),
        'tools': true,
        'program': 'start.sh',
        'skills': ['beispiel'],
      });
      File(p.join(ordner.path, 'beispiel', 'start.sh')).writeAsStringSync('');
      File(p.join(ordner.path, 'beispiel', 'skills', 'beispiel', 'SKILL.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('---\nname: beispiel\ndescription: Erfundener Skill.\n---\n\nText.\n');
      final plugins = await Plugins.laden(einstellungen, protokoll, ordner);
      plugins.vermerke = PluginVermerke.laden(datei);
      final e = plugins.eintraege.single;
      await plugins.entscheiden(e, zugestimmt: true, profile: {'standard'});

      final server = <StreamableMcpServer>[];
      var starts = 0;
      Future<Process> starter(String programm, List<String> argumente,
          {required Map<String, String> umgebung, required String arbeitsordner}) async {
        starts++;
        final schluessel = umgebung[schluesselVariable]!;
        final s = StreamableMcpServer(
          serverFactory: (_) => McpServer(const Implementation(name: 'beispiel', version: '1.0.0'))
            ..registerTool(
              'beispiel_echo',
              description: 'Erfunden',
              inputSchema: JsonSchema.object(properties: {}),
              callback: (args, extra) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
            ),
          host: '127.0.0.1',
          port: int.parse(argumente[argumente.indexOf('--port') + 1]),
          path: '/mcp',
          enableJsonResponse: true,
          allowedHosts: const {'127.0.0.1', 'localhost'},
          authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
        );
        await s.start();
        server.add(s);
        return _Prozess();
      }

      addTearDown(() async {
        for (final s in server) {
          await s.stop();
        }
      });
      final laufende = LaufendePlugins(protokoll, starter: starter, beendenFrist: const Duration(milliseconds: 200));
      addTearDown(laufende.beenden);
      await laufende.starten(plugins, eingebaut: {});
      expect(laufende.laeuft(e), isTrue);

      final einstellungsDatei = File(p.join(wurzel.path, 'einstellungen.json'))
        ..writeAsStringSync(jsonEncode(einstellungen.zuJson()));
      Future<String> liste() async => jsonEncode(
        await werkzeuglisteFuerBruecke(einstellungen: () => einstellungsDatei, plugins: () => ordner),
      );
      expect(await liste(), contains('beispiel_echo'));
      expect((await pluginSkillsLesen(plugins, appNamen: {})).pakete, hasLength(1));

      await plugins.vermerke!.uebernehmen(rueckruf);
      for (var i = 0; i < 100 && laufende.laeuft(e); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(laufende.laeuft(e), isFalse);
      expect(await laufende.neustarten(e), isFalse);
      expect(await liste(), isNot(contains('beispiel_echo')));
      expect((await pluginSkillsLesen(plugins, appNamen: {})).pakete, isEmpty);

      final neu = LaufendePlugins(protokoll, starter: starter);
      addTearDown(neu.beenden);
      await neu.starten(plugins, eingebaut: {});
      expect(starts, 1);
    });
  });

  group('Abruf der Liste beim Start', () {
    late HttpOverrides? vorher;
    late GitHubDoppel github;
    setUp(() {
      vorher = HttpOverrides.current;
      github = GitHubDoppel();
      HttpOverrides.global = github;
    });
    tearDown(() => HttpOverrides.global = vorher);

    Marketplace markt() => Marketplace(protokoll, zwischenspeicher: File(p.join(wurzel.path, 'liste.json')));
    final tag = DateTime(2026, 12, 23, 8);

    test('einmal am Tag, ohne Ja zur Update-Suche, nur die Liste', () async {
      expect(einstellungen.updatePruefen, isNull);
      github.liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]);
      final m = markt();
      await marketplaceBeimStart(m, einstellungen, jetzt: tag);
      await marketplaceBeimStart(m, einstellungen, jetzt: tag.add(const Duration(hours: 5)));
      expect(github.gefragt, ['${neuesteReleaseDatei(marketplaceHerkunft, marketplaceListenDatei)}']);
      expect(m.vermerke.rueckruf('beispiel', '1.0.0'), 'Lücke.');
      await marketplaceBeimStart(m, einstellungen, jetzt: tag.add(const Duration(days: 1)));
      expect(github.gefragt, hasLength(2));
    });

    test('ohne Verbindung oder mit kaputter Liste gilt der gemerkte Rückruf weiter', () async {
      github.liste([_eintrag(rueckrufe: [{'reason': 'Lücke.'}])]);
      await marketplaceBeimStart(markt(), einstellungen, jetzt: tag);
      github.offline = true;
      final ohne = markt();
      await marketplaceBeimStart(ohne, einstellungen, jetzt: tag.add(const Duration(days: 1)));
      expect(ohne.vermerke.rueckruf('beispiel', '1.0.0'), 'Lücke.');
      github.offline = false;
      github.antworten['${neuesteReleaseDatei(marketplaceHerkunft, marketplaceListenDatei)}'] = '{';
      final kaputt = markt();
      await marketplaceBeimStart(kaputt, einstellungen, jetzt: tag.add(const Duration(days: 2)));
      expect(kaputt.vermerke.rueckruf('beispiel', '1.0.0'), 'Lücke.');
    });
  });

  group('Beim Start', () {
    late HttpOverrides? vorher;
    late GitHubDoppel github;
    late _Dialoge dialoge;
    setUp(() {
      vorher = HttpOverrides.current;
      github = GitHubDoppel();
      HttpOverrides.global = github;
      dialoge = _Dialoge();
      einstellungen.updatePruefen = true;
    });
    tearDown(() => HttpOverrides.global = vorher);

    /// GitHub hat Version 1.1.0, mit [werkzeuge] und damit mehr Rechten.
    void release({bool werkzeuge = false}) {
      const repo = 'beispiel-org/moocp-beispiel';
      final neu = {...beispielBeschreibung(version: '1.1.0'), if (werkzeuge) 'tools': true, if (werkzeuge) 'program': 'start.sh'};
      final archiv = pluginArchivBytes(neu, programm: werkzeuge);
      const datei = 'beispiel_1.1.0.moocp';
      String adresse(String name) => 'https://github.com/$repo/releases/download/v1.1.0/$name';
      github.antworten['${releaseAbfrage(repo)}'] = jsonEncode({
        'tag_name': 'v1.1.0',
        'assets': [
          {'name': datei, 'browser_download_url': adresse(datei), 'size': archiv.length},
          {'name': '$datei.sha256', 'browser_download_url': adresse('$datei.sha256')},
        ],
      });
      github.antworten[adresse(datei)] = archiv;
      github.antworten[adresse('$datei.sha256')] = '${sha256.convert(archiv)}  $datei\n';
    }

    Future<PluginPruefErgebnis> pruefen(Plugins plugins) => pluginsPruefen(
      plugins: plugins,
      einstellungen: einstellungen,
      protokoll: protokoll,
      updatefaehig: true,
      moocpUpdateMoeglich: false,
      appVersion: '0.16.0',
      dialoge: dialoge,
    );

    String version() => jsonDecode(File(p.join(wurzel.path, 'plugins', 'beispiel', 'plugin.json')).readAsStringSync())['version'] as String;

    test('„benachrichtigen“ fragt', () async {
      release();
      await pruefen(await zugestimmt());
      expect(dialoge.ablauf, ['angebot 1.1.0']);
      expect(version(), '1.0.0');
    });

    test('„automatisch“ installiert ohne Klick und sagt es', () async {
      release();
      final plugins = await zugestimmt();
      await plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch);
      final ergebnis = await pruefen(plugins);
      expect(dialoge.ablauf, isEmpty);
      expect(version(), '1.1.0');
      await plugins.neuLaden(Directory(p.join(wurzel.path, 'plugins')));
      final hinweise = await pluginUpdatesUebernehmen(plugins, ergebnis.aktualisiert);
      expect(hinweise.single.text, contains('wurde automatisch auf Version 1.1.0 aktualisiert'));
      expect(plugins.aktivIn('standard'), isNotEmpty);
    });

    test('„automatisch“ installiert bei geänderten Rechten nichts ungefragt', () async {
      release(werkzeuge: true);
      final plugins = await zugestimmt();
      await plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch);
      await pruefen(plugins);
      expect(dialoge.ablauf, ['angebot 1.1.0']);
      expect(version(), '1.0.0');
    });

    test('ein fehlgeschlagenes Update lässt die laufende Version', () async {
      release();
      github.antworten['https://github.com/beispiel-org/moocp-beispiel/releases/download/v1.1.0/beispiel_1.1.0.moocp.sha256'] =
          '${'0' * 64}  beispiel_1.1.0.moocp\n';
      final plugins = await zugestimmt();
      await plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch);
      expect((await pruefen(plugins)).aktualisiert, isEmpty);
      expect(version(), '1.0.0');
    });

    test('nach einem Rückruf wird auch bei „automatisch“ gefragt, mit Grund, nur einmal', () async {
      release();
      final plugins = await zugestimmt();
      await plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch);
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(rueckrufe: [{'versions': ['1.0.0'], 'reason': 'Lücke.'}])]));
      await pruefen(plugins);
      expect(dialoge.ablauf, ['rueckruf Lücke.', 'angebot 1.1.0']);
      expect(version(), '1.0.0');
      einstellungen.pluginUpdates = {
        'beispiel': const PluginUpdateStand(stufe: PluginUpdateStufe.automatisch),
      };
      await pruefen(plugins);
      expect(dialoge.ablauf, ['rueckruf Lücke.', 'angebot 1.1.0', 'angebot 1.1.0']);
    });

    test('ohne eigene updateSources kommt das Update aus dem Repository der Liste', () async {
      release();
      final plugins = await zugestimmt({...beispielBeschreibung()}..remove('updateSources'));
      final e = plugins.eintraege.single;
      expect(e.beschreibung!.updateQuellen, isEmpty);
      await pruefen(plugins);
      expect(dialoge.ablauf, isEmpty);
      expect(plugins.updateQuellen(e), isEmpty);

      plugins.vermerke!.liste = () => _liste([_eintrag()]);
      einstellungen.pluginUpdates = {};
      expect(plugins.updateQuellen(e), ['beispiel-org/moocp-beispiel']);
      await pruefen(plugins);
      expect(dialoge.ablauf, ['angebot 1.1.0']);
    });

    test('eine zurückgerufene neue Version wird nicht angeboten', () async {
      release();
      final plugins = await zugestimmt();
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(rueckrufe: [{'versions': ['1.1.0'], 'reason': 'Lücke.'}])]));
      await pruefen(plugins);
      expect(dialoge.ablauf, isEmpty);
    });

    test('„eingestellt“ nennt den Grund einmal und bietet das Deinstallieren an', () async {
      einstellungen.updatePruefen = false;
      final plugins = await zugestimmt();
      await plugins.vermerke!.uebernehmen(_liste([_eintrag(eingestellt: 'Ende.')]));
      await pruefen(plugins);
      await pruefen(plugins);
      expect(dialoge.ablauf, ['eingestellt Ende.']);
      expect(plugins.aktivIn('standard'), isNotEmpty);
    });
  });

  group('Update-Stufen', () {
    Einstellungen geladen(Map<String, Object?> j) => Einstellungen.aus(j, Einstellungen());
    PluginUpdateStufe stufe(Einstellungen e) => (e.pluginUpdates['beispiel'] ?? const PluginUpdateStand()).stufe;

    test('Vorgabe benachrichtigen; eine abgeschaltete Suche bleibt „nicht suchen“', () {
      expect(stufe(geladen({})), PluginUpdateStufe.benachrichtigen);
      expect(stufe(geladen({'pluginUpdates': {'beispiel': {'aus': true}}})), PluginUpdateStufe.nichtSuchen);
    });

    test('gespeichert so, dass eine ältere Version „nicht suchen“ als abgeschaltet liest', () {
      for (final s in PluginUpdateStufe.values) {
        final e = Einstellungen(pluginUpdates: {'beispiel': const PluginUpdateStand().mit(stufe: s)});
        final j = jsonDecode(jsonEncode(e.zuJson())) as Map<String, dynamic>;
        expect(stufe(geladen(j)), s);
        final roh = (j['pluginUpdates'] as Map?)?['beispiel'] as Map?;
        expect(roh?['aus'] == true, s == PluginUpdateStufe.nichtSuchen);
      }
    });

    test('wer von „automatisch“ weg wählt, bekommt es nicht aus der Datei zurück', () {
      final e = geladen({'pluginUpdates': {'beispiel': {'automatisch': true}}});
      expect(stufe(e), PluginUpdateStufe.automatisch);
      e.pluginUpdates = {'beispiel': e.pluginUpdates['beispiel']!.mit(stufe: PluginUpdateStufe.benachrichtigen)};
      expect(stufe(geladen(jsonDecode(jsonEncode(e.zuJson())) as Map<String, dynamic>)), PluginUpdateStufe.benachrichtigen);
    });
  });
}
