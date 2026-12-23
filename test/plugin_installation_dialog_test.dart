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

import 'hilfen/echte_ein_ausgabe.dart';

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

/// Wartet, bis die Installation aus der Datei ein Ergebnis zeigt: die
/// Zustimmung oder den Fehlerdialog. Welches, prüft der Test danach; so endet
/// das Warten auch bei einem unerwarteten Ausgang sofort.
Future<void> _bisErgebnis(WidgetTester tester, {required String Function() diagnose}) => bisErfuellt(
      tester,
      () => find.text('Plugin zulassen').evaluate().isNotEmpty || find.text('Plugin nicht installiert').evaluate().isNotEmpty,
      was: 'Zustimmung oder Fehlerdialog nach der Installation',
      diagnose: diagnose,
    );

/// Protokoll, Herkunft, Einträge und Inhalt von `plugins/`, für die Diagnose,
/// wenn ein Warten nicht zum Ziel kommt.
String Function() _zustand(Protokoll protokoll, Plugins plugins, Einstellungen einstellungen, Directory pluginsDir) =>
    () => 'Protokoll=${protokoll.eintraege.map((e) => e.text).toList()}, '
        'herkuenfte=${einstellungen.pluginHerkuenfte}, '
        'eintraege=${plugins.eintraege.map((e) => '${e.ordner}:${e.fehler}').toList()}, '
        'dir=${pluginsDir.existsSync() ? pluginsDir.listSync().map((e) => e.path).toList() : 'fehlt'}';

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

    tearDown(() => ordnerLoeschen(wurzel));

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
      final zip = _archivBauen(downloadsDir, 'dateiplg_linux_x64_2.0.0.moocp', [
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
      final zustand = _zustand(protokoll, plugins, einstellungen, pluginsDir);
      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _bisErgebnis(tester, diagnose: zustand);
      expect(find.text('Plugin nicht installiert'), findsNothing, reason: zustand());

      // Zustimmungsdialog erscheint mit Herkunft „Datei“ und niemals „geprüft“
      expect(find.text('Plugin zulassen'), findsOneWidget, reason: zustand());
      expect(find.text('Datei-Plugin'), findsWidgets);
      expect(find.text('Installiert über: Datei'), findsWidgets);
      expect(find.textContaining('geprüft'), findsNothing);

      // Herkunft ist dauerhaft in den Einstellungen gespeichert
      expect(einstellungen.pluginHerkuenfte['dateiplg'], PluginInstallationsherkunft.datei);

      // Zustimmen
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      // Der Dialog schließt mit einer Animation; danach bildet die Zustimmung
      // die Prüfsumme noch einmal aus den Dateien, und erst mit „zugestimmt“
      // ist dieses Lesen fertig.
      await bisErfuellt(
        tester,
        () =>
            find.text('Plugin zulassen').evaluate().isEmpty &&
            plugins.stand(plugins.eintraege.single).zustand == PluginZustand.zugestimmt,
        was: 'Zustimmung festgehalten',
        vorstellen: const Duration(milliseconds: 20),
        diagnose: zustand,
      );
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
        'kaputt_linux_x64_2.0.0.moocp',
        [
          ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))),
          ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n')),
        ],
        sha256Inhalt: '${'0' * 64}  kaputt_linux_x64_2.0.0.moocp\n',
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

      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _bisErgebnis(tester, diagnose: _zustand(protokoll, plugins, einstellungen, pluginsDir));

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
        'laufend_linux_x64_2.1.0.moocp',
        [
          ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode({...manifestV1, 'version': '2.1.0'}))),
          ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n')),
        ],
        sha256Inhalt: '${'0' * 64}  laufend_linux_x64_2.1.0.moocp\n',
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

      final zustand = _zustand(protokoll, plugins, einstellungen, pluginsDir);
      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _bisErgebnis(tester, diagnose: zustand);
      expect(find.text('Plugin nicht installiert'), findsOneWidget, reason: zustand());
      expect(laufende.beendet, isEmpty, reason: 'bei falscher Prüfsumme muss das Plugin weiterlaufen');
      await tester.tap(find.text('Schließen').last);
      await tester.pumpAndSettle();

      // 2. Gültiges Archiv -> laufendes Plugin wird direkt vor dem Einsetzen beendet
      ausgewaehlt = _archivBauen(downloadsDir, 'laufend_linux_x64_2.1.0.moocp', [
        ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode({...manifestV1, 'version': '2.1.0'}))),
        ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n'))..mode = 0x1ed,
      ]);
      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await _bisErgebnis(tester, diagnose: zustand);
      expect(find.text('Plugin zulassen'), findsOneWidget, reason: zustand());
      expect(laufende.beendet, ['laufend']);
    });
  });
}
