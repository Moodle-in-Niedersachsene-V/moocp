// Ein Plugin ohne `programm` (E46) besteht nur aus Skills: moocp richtet sie
// ein und startet nichts. Alles in Temp-Ordnern, mit erfundenen Angaben.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/plugin/archiv.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/skills.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart' show EinstellungenOhneDatei, ordnerLoeschen;
import 'hilfen/echte_ein_ausgabe.dart' show bisErfuellt;

const _skill = '---\nname: merkblatt\ndescription: Ein erfundener Skill.\n---\n\nText.\n';

Map<String, Object?> _nurSkill({String version = '1.0.0'}) => {
  'name': 'Merkblatt',
  'kurzname': 'merkblatt',
  'version': version,
  'schnittstelle': 2,
  'herkunft': 'Beispiel-Projekt',
  'skills': ['merkblatt'],
};

Directory _pluginOrdner(Directory plugins, Map<String, Object?> manifest) {
  final ordner = Directory(p.join(plugins.path, 'merkblatt'))..createSync(recursive: true);
  File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest));
  File(p.join(ordner.path, 'skills', 'merkblatt', 'SKILL.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync(_skill);
  return ordner;
}

/// Ein Starter, der festhält, was er starten sollte, und nichts startet.
class _Starter {
  final aufrufe = <(String, List<String>)>[];

  Future<Process> call(
    String programm,
    List<String> argumente, {
    required Map<String, String> umgebung,
    required String arbeitsordner,
  }) async {
    aufrufe.add((programm, argumente));
    throw ProcessException(programm, argumente);
  }
}

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');
  late Directory wurzel;
  late Directory pluginsDir;
  late Protokoll protokoll;
  late EinstellungenOhneDatei einstellungen;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('moocp_ohne_programm_');
    pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
    protokoll = Protokoll();
    einstellungen = EinstellungenOhneDatei();
  });
  tearDown(() => ordnerLoeschen(wurzel));

  Future<(Plugins, PluginEintrag)> zugestimmt() async {
    final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
    final e = plugins.eintraege.single;
    await plugins.entscheiden(e, zugestimmt: true, profile: {profil.kennung});
    return (plugins, e);
  }

  group('Plugin ohne Programm', () {
    test('lädt, lässt sich annehmen, startet keinen Prozess und hat keinen Fehlerzustand', () async {
      _pluginOrdner(pluginsDir, _nurSkill());
      final (plugins, e) = await zugestimmt();
      expect(e.fehler, isNull);
      expect(e.ohneProgramm, isTrue);
      expect(e.programmPfad, isNull);
      expect(e.pruefsumme, isNotNull);

      final starter = _Starter();
      final laufende = LaufendePlugins(protokoll, starter: starter.call);
      addTearDown(laufende.beenden);
      await laufende.starten(plugins, eingebaut: {});

      expect(starter.aufrufe, isEmpty);
      expect(laufende.appAdresse, isNull, reason: 'ohne Prozess keine Adresse der App für Plugins');
      expect(laufende.startfehler(e), isNull);
      expect(laufende.werkzeuge(profil), isEmpty);
      expect(pluginLaufHinweis(laufende, e), isNull);
      expect(pluginWartetAufStart(laufende, e), isFalse);
    });

    test('seine Skills kommen in die Einrichtung und sind nach dem Deinstallieren verwaist', () async {
      _pluginOrdner(pluginsDir, _nurSkill());
      final (plugins, e) = await zugestimmt();

      final skills = await pluginSkillsLesen(plugins, appNamen: {});
      expect(skills.fehler, isEmpty);
      expect([for (final s in skills.pakete) s.name], ['merkblatt']);

      await plugins.deinstallieren(e);
      expect((await pluginSkillsLesen(plugins, appNamen: {})).pakete, isEmpty);
      expect(Directory(e.pfad).existsSync(), isFalse);
    });

    test('bekommt es mit einem Update ein Programm, ist das ein neues Recht', () async {
      _pluginOrdner(pluginsDir, _nurSkill());
      final (plugins, e) = await zugestimmt();
      final alt = PluginRechte.ausBeschreibung(e.beschreibung!);
      expect(alt.programm, isFalse);
      expect(PluginRechte.ausJson(alt.toJson())!.programm, isFalse);

      _pluginOrdner(pluginsDir, {..._nurSkill(version: '2.0.0'), 'programm': 'start.sh'});
      File(p.join(e.pfad, 'start.sh')).writeAsStringSync('#!/bin/sh\n');
      final neu = (await plugins.neuLaden(pluginsDir, ordner: e.ordner))!;
      final rechte = PluginRechte.ausBeschreibung(neu.beschreibung!);
      expect(alt.vergleichenMit(rechte), PluginRechteVergleich.erweitert);
      expect(rechte.vergleichenMit(alt), PluginRechteVergleich.verringert);
    });

    test('ein gespeicherter Stand ohne die Angabe hatte ein Programm', () {
      final rechte = PluginRechte.ausJson({
        'werkzeuge': false,
        'zusatzadressen': <Object>[],
        'fuerKiAktionen': <Object>[],
        'updateQuellen': <Object>[],
      });
      expect(rechte!.programm, isTrue);
    });

    testWidgets('aus der Datei: Zustimmung nennt es, keine Neustart-Frage, die Einrichtung wird angeboten', (
      tester,
    ) async {
      final archiv = Archive()
        ..addFile(ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(_nurSkill()))))
        ..addFile(ArchiveFile.bytes('skills/merkblatt/SKILL.md', utf8.encode(_skill)));
      final bytes = ZipEncoder().encode(archiv);
      const name = 'merkblatt_1.0.0.moocp';
      final datei = File(p.join(wurzel.path, name))..writeAsBytesSync(bytes);
      File('${datei.path}.sha256').writeAsStringSync('${sha256.convert(bytes)}  $name\n');

      final plugins = Plugins(einstellungen, protokoll, []);
      final starter = _Starter();
      final laufende = LaufendePlugins(protokoll, starter: starter.call);
      addTearDown(laufende.beenden);
      var einrichten = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              laufende: laufende,
              protokoll: protokoll,
              pluginsOrdner: pluginsDir,
              dateiWaehlen: () async => datei,
              appNeustarten: () async => fail('kein Neustart'),
              skillsEinrichten: () => einrichten++,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await bisErfuellt(
        tester,
        () => find.text('Plugin zulassen').evaluate().isNotEmpty,
        was: 'Zustimmung nach der Installation',
        diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
      );
      expect(find.text('Programm: keines. moocp startet nichts; das Plugin bringt nur Skills mit.'), findsOneWidget);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(
        tester,
        () => einrichten == 1,
        was: 'Einrichtung der Skills',
        vorstellen: const Duration(milliseconds: 20),
        diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
      );
      await tester.pumpAndSettle();
      expect(find.text('moocp neu starten?'), findsNothing);
      expect(find.text('Ohne Programm: nur Skills.'), findsOneWidget);
      expect(find.textContaining('nächsten Start'), findsNothing);
      expect(starter.aufrufe, isEmpty);

      // Unverändert bestätigt: Die Einrichtung öffnet nicht noch einmal.
      await tester.tap(find.text('Zustimmung ändern …'));
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await tester.pumpAndSettle();
      expect(einrichten, 1);
    });
  });

  // Das Beispiel im Repository, mit seinem eigenen Skript gebaut.
  test(
    'example-skill-plugin: paket.sh baut ein Archiv, das moocp installiert und dessen Skill es liest',
    () async {
      final ziel = p.join(wurzel.path, 'release');
      final r = await Process.run('bash', [p.join('example', 'example-skill-plugin', 'paket.sh'), ziel]);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      expect(File(p.join(ziel, 'plugin.json')).existsSync(), isTrue);

      await pluginAusArchivInstallieren(
        File(p.join(ziel, 'merkblatt_1.0.0.moocp')),
        pluginsOrdner: pluginsDir,
      );
      final (plugins, e) = await zugestimmt();
      expect(e.ohneProgramm, isTrue);
      final skills = await pluginSkillsLesen(plugins, appNamen: {});
      expect(skills.fehler, isEmpty);
      expect([for (final s in skills.pakete) s.name], ['merkblatt']);
    },
    skip: Platform.isWindows ? 'paket.sh ist für Linux und macOS; paket.ps1 ist nicht geprüft' : false,
  );
}
