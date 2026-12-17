// Widget- und Persistenz-Tests für „Plugin aus Datei installieren“ und
// Installationsherkunft in der Zustimmung (E42, #438).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/zustand.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei() : super();
  int gespeichert = 0;

  @override
  Future<void> speichern() async => gespeichert++;
}

File _archivBauen(
  Directory ordner,
  String dateiname,
  List<ArchiveFile> eintraege, {
  String? sha256Inhalt,
}) {
  final archiv = Archive();
  for (final e in eintraege) {
    archiv.addFile(e);
  }
  final bytes = ZipEncoder().encode(archiv);
  final zipDatei = File(p.join(ordner.path, dateiname))..writeAsBytesSync(bytes);
  final digest = sha256.convert(bytes).toString();
  File('${zipDatei.path}.sha256').writeAsStringSync(sha256Inhalt ?? '$digest  $dateiname\n');
  return zipDatei;
}

Future<void> _wartenAuf(WidgetTester tester, Finder ziel) async {
  for (var i = 0; i < 120; i++) {
    await tester.pump();
    if (ziel.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  await tester.pumpAndSettle();
}

class _LaufendeFake extends Fake implements LaufendePlugins {
  final List<String> beendet = [];
  final _aenderungen = ChangeNotifier();

  @override
  Listenable get aenderungen => _aenderungen;

  @override
  bool laeuft(PluginEintrag e) => true;

  @override
  bool ausgefallen(PluginEintrag e) => false;

  @override
  PluginZustandsmeldung? zustand(PluginEintrag e) => null;

  @override
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) => const [];

  @override
  Future<void> pluginBeenden(PluginEintrag e) async {
    beendet.add(e.ordner);
  }
}

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');

  group('Installationsherkunft in Einstellungen', () {
    test('pluginHerkuenfte übersteht JSON-Roundtrip; unbekannte Werte gelten als eigener Installer', () {
      final e = Einstellungen(
        pluginHerkuenfte: const {
          'eins': PluginInstallationsherkunft.datei,
          'zwei': PluginInstallationsherkunft.katalog,
          'drei': PluginInstallationsherkunft.eigenerInstaller,
        },
      );
      final json = jsonDecode(jsonEncode(e.zuJson())) as Map<String, dynamic>;
      final geladen = Einstellungen.aus(json, Einstellungen());
      expect(geladen.pluginHerkuenfte['eins'], PluginInstallationsherkunft.datei);
      expect(geladen.pluginHerkuenfte['zwei'], PluginInstallationsherkunft.katalog);
      expect(geladen.pluginHerkuenfte['drei'], PluginInstallationsherkunft.eigenerInstaller);
      expect(pluginHerkuenfteAus({'x': 'unbekannt', 'y': 123}), isEmpty);
    });
  });

  group('PluginsBereich: Plugin aus Datei installieren', () {
    late Directory wurzel;
    late Directory pluginsDir;
    late Directory downloadsDir;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_plugin_install_ui_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      downloadsDir = Directory(p.join(wurzel.path, 'downloads'))..createSync();
    });

    tearDown(() => wurzel.deleteSync(recursive: true));

    testWidgets('installiert gültiges Archiv, speichert Herkunft „Datei“ und öffnet Zustimmung ohne „geprüft“', (
      tester,
    ) async {
      final manifest = {
        'name': 'Datei-Plugin',
        'kurzname': 'dateiplg',
        'version': '2.0.0',
        'schnittstelle': 2,
        'programm': 'start.sh',
        'herkunft': 'Test-Autor',
      };
      final zip = _archivBauen(downloadsDir, 'dateiplg_linux_x64_2.0.0.zip', [
        ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))),
        ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n'))..mode = 0x1ed,
      ]);

      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = Plugins(einstellungen, protokoll, []);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              protokoll: protokoll,
              pluginsOrdner: pluginsDir,
              dateiWaehlen: () async => zip,
              archivSystem: 'linux',
              archivArch: 'x64',
            ),
          ),
        ),
      );

      expect(find.text('Es sind noch keine Plugins installiert.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _wartenAuf(tester, find.text('Plugin zulassen'));
      expect(
        find.text('Plugin nicht installiert'),
        findsNothing,
        reason: 'Protokoll: ${protokoll.eintraege.map((e) => e.text).toList()}',
      );

      // Zustimmungsdialog erscheint mit Herkunft „Datei“ und niemals „geprüft“
      expect(
        find.text('Plugin zulassen'),
        findsOneWidget,
        reason: 'Protokoll=${protokoll.eintraege.map((e) => e.text).toList()}, '
            'herkuenfte=${einstellungen.pluginHerkuenfte}, '
            'eintraege=${plugins.eintraege.map((e) => '${e.ordner}:${e.fehler}').toList()}, '
            'dir=${pluginsDir.listSync().map((e) => e.path).toList()}',
      );
      expect(find.text('Datei-Plugin'), findsWidgets);
      expect(find.text('Installiert über: Datei'), findsWidgets);
      expect(find.textContaining('geprüft'), findsNothing);

      // Herkunft ist dauerhaft in den Einstellungen gespeichert
      expect(einstellungen.pluginHerkuenfte['dateiplg'], PluginInstallationsherkunft.datei);

      // Zustimmen
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      for (var i = 0; i < 20; i++) {
        await tester.pump();
        if (find.text('Plugin zulassen').evaluate().isEmpty &&
            plugins.stand(plugins.eintraege.single).zustand == PluginZustand.zugestimmt) {
          break;
        }
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pumpAndSettle();

      expect(find.text('Plugin zulassen'), findsNothing);
      expect(plugins.eintraege, hasLength(1));
      expect(plugins.stand(plugins.eintraege.single).zustand, PluginZustand.zugestimmt);
      expect(find.text('Installiert über: Datei'), findsOneWidget);
    });

    testWidgets('falsche Prüfsumme zeigt Fehlerdialog und lässt nichts in plugins/ liegen', (tester) async {
      final manifest = {
        'name': 'Kaputt',
        'kurzname': 'kaputt',
        'version': '2.0.0',
        'schnittstelle': 2,
        'programm': 'start.sh',
        'herkunft': 'Test-Autor',
      };
      final zip = _archivBauen(
        downloadsDir,
        'kaputt_linux_x64_2.0.0.zip',
        [
          ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))),
          ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n')),
        ],
        sha256Inhalt: '${'0' * 64}  kaputt_linux_x64_2.0.0.zip\n',
      );

      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = Plugins(einstellungen, protokoll, []);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              protokoll: protokoll,
              pluginsOrdner: pluginsDir,
              dateiWaehlen: () async => zip,
              archivSystem: 'linux',
              archivArch: 'x64',
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _wartenAuf(tester, find.text('Plugin nicht installiert'));

      expect(find.text('Plugin nicht installiert'), findsOneWidget);
      expect(find.textContaining('Prüfsumme'), findsOneWidget);
      expect(pluginsDir.listSync(), isEmpty);
      expect(einstellungen.pluginHerkuenfte, isEmpty);
    });

    testWidgets('Plugin ohne gespeicherte Herkunft zeigt „Eigener Installer“ in der Zustimmung', (tester) async {
      final ordner = Directory(p.join(pluginsDir.path, 'manuell'))..createSync();
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(
        jsonEncode({
          'name': 'Manuelles Plugin',
          'kurzname': 'manuell',
          'version': '2.0.0',
          'schnittstelle': 2,
          'programm': 'start.sh',
          'herkunft': 'Eigener Hersteller',
        }),
      );
      File(p.join(ordner.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n');

      final einstellungen = _EinstellungenOhneDatei();
      final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, Protokoll(), pluginsDir)))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginZustimmungDialog(
              eintrag: plugins.eintraege.single,
              profile: [profil],
              herkunft: plugins.herkunft(plugins.eintraege.single),
            ),
          ),
        ),
      );

      expect(find.text('Installiert über: Eigener Installer'), findsOneWidget);
      expect(find.textContaining('geprüft'), findsNothing);
    });

    testWidgets('falsche Prüfsumme beendet ein laufendes Plugin nicht; gültiges Archiv beendet es erst vor dem Einsetzen', (
      tester,
    ) async {
      final manifestV1 = {
        'name': 'Laufend',
        'kurzname': 'laufend',
        'version': '2.0.0',
        'schnittstelle': 2,
        'programm': 'start.sh',
        'herkunft': 'Test-Autor',
      };
      final ordner = Directory(p.join(pluginsDir.path, 'laufend'))..createSync();
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifestV1));
      File(p.join(ordner.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n');

      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
      final laufende = _LaufendeFake();

      // 1. Falsche Prüfsumme -> laufendes Plugin wird NICHT beendet
      final kaputt = _archivBauen(
        downloadsDir,
        'laufend_linux_x64_2.1.0.zip',
        [
          ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode({...manifestV1, 'version': '2.1.0'}))),
          ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n')),
        ],
        sha256Inhalt: '${'0' * 64}  laufend_linux_x64_2.1.0.zip\n',
      );
      File? ausgewaehlt = kaputt;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              laufende: laufende,
              protokoll: protokoll,
              pluginsOrdner: pluginsDir,
              dateiWaehlen: () async => ausgewaehlt,
              archivSystem: 'linux',
              archivArch: 'x64',
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _wartenAuf(tester, find.text('Plugin nicht installiert'));
      expect(laufende.beendet, isEmpty, reason: 'bei falscher Prüfsumme muss das Plugin weiterlaufen');
      await tester.tap(find.text('Schließen').last);
      await tester.pumpAndSettle();

      // 2. Gültiges Archiv -> laufendes Plugin wird direkt vor dem Einsetzen beendet
      ausgewaehlt = _archivBauen(downloadsDir, 'laufend_linux_x64_2.1.0.zip', [
        ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode({...manifestV1, 'version': '2.1.0'}))),
        ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n'))..mode = 0x1ed,
      ]);
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _wartenAuf(tester, find.text('Plugin zulassen'));
      expect(laufende.beendet, ['laufend']);
    });
  });
}
