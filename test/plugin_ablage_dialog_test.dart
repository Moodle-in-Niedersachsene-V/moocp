// Widget-Tests für Plugin-Ablage (#434): verdeckte Eingabe (`art: "geheim"`),
// Deinstallieren im Dialog „Plugins“ und Rückfrage nach verwaisten Ablagen
// beim nächsten Start.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/main.dart' show PluginDialogFenster;
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/echte_ein_ausgabe.dart';

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei() : super();

  @override
  Future<void> speichern() async {}
}

/// Protokoll, verbliebene Plugins und Reste der Ablage von alpha, für die
/// Diagnose, wenn ein Warten nicht zum Ziel kommt.
String Function() _zustand(Protokoll protokoll, PluginAblage ablage, [Plugins? plugins]) => () =>
    'Protokoll=${protokoll.eintraege.map((e) => e.text).toList()}, '
    '${plugins == null ? '' : 'eintraege=${plugins.eintraege.map((e) => e.ordner).toList()}, '}'
    'reste=${ablage.restePruefen('alpha').beschreibung}';

/// Ob einer der Fehlerdialoge des Deinstallierens offen ist.
bool _fehlerdialog() =>
    find.text('Ablage nicht vollständig gelöscht').evaluate().isNotEmpty ||
    find.text('Plugin nicht deinstalliert').evaluate().isNotEmpty;

Directory _pluginAnlegen(Directory pluginsOrdner, String ordner, String kurzname, String name) {
  final dir = Directory(p.join(pluginsOrdner.path, ordner))..createSync(recursive: true);
  File(p.join(dir.path, 'plugin.json')).writeAsStringSync('''
{
  "name": "$name",
  "kurzname": "$kurzname",
  "version": "2.0.0",
  "schnittstelle": 2,
  "programm": "start.sh",
  "herkunft": "Test"
}
''');
  File(p.join(dir.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n');
  return dir;
}

void main() {
  testWidgets('PluginDialogFenster zeigt verdecktes Eingabefeld bei art: geheim', (tester) async {
    final d = PluginDialog.ausJson(PluginDialogArt.eingabe, 'Plugin „Alpha“', {
      'titel': 'Token eingeben',
      'art': 'geheim',
    }) as EingabeDialog;

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PluginDialogFenster(d))));
    final feld = tester.widget<TextField>(find.byType(TextField));
    expect(feld.obscureText, isTrue);
    expect(feld.autocorrect, isFalse);
    expect(feld.enableSuggestions, isFalse);
  });

  testWidgets('PluginsBereich: Deinstallieren fragt und löscht auf Wunsch Datenordner, Einstellungen und Geheimnisse', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('moocp_ablage_ui_');
    addTearDown(() => ordnerLoeschen(temp));
    final protokoll = Protokoll();
    final geheimnisse = SpeicherGeheimnisse();
    final ablage = PluginAblage(
      datenWurzel: p.join(temp.path, 'plugin-daten'),
      einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
      geheimnisse: geheimnisse,
    );
    final pluginsDir = Directory(p.join(temp.path, 'plugins'))..createSync(recursive: true);
    final alphaOrdner = _pluginAnlegen(pluginsDir, 'alpha-plugin', 'alpha', 'Alpha');
    final einstellungen = _EinstellungenOhneDatei();
    final profil = Profil(
      kennung: 'standard',
      name: 'Moodle',
      adresse: 'https://moodle.schule.example',
      port: 47811,
      mcpName: 'moodle',
    );
    late Plugins plugins;
    late String datenPfad;
    await tester.runAsync(() async {
      plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.first, zugestimmt: true, profile: {'standard'});
      datenPfad = await ablage.datenordner('alpha');
      await ablage.einstellungenSetzen('alpha', {'a': 1});
      await ablage.geheimnisSetzen('alpha', 'api', 'geheim');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginsBereich(plugins: plugins, profile: [profil], ablage: ablage),
        ),
      ),
    );

    await tester.tap(find.text('Deinstallieren …'));
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Deinstallieren'));
    final zustand = _zustand(protokoll, ablage, plugins);
    await bisErfuellt(
      tester,
      () => (plugins.eintraege.isEmpty && !ablage.restePruefen('alpha').hatWelche) || _fehlerdialog(),
      was: 'Plugin und Ablage gelöscht oder Fehlerdialog',
      diagnose: zustand,
    );
    await tester.pumpAndSettle();

    expect(_fehlerdialog(), isFalse, reason: zustand());
    expect(alphaOrdner.existsSync(), isFalse);
    expect(plugins.eintraege, isEmpty);
    expect(einstellungen.plugins.containsKey('alpha-plugin'), isFalse);
    expect(Directory(datenPfad).existsSync(), isFalse);
    await tester.runAsync(() async {
      expect(await ablage.einstellungenLesen('alpha'), isEmpty);
      expect(await ablage.geheimnisLesen('alpha', 'api'), isNull);
    });
  });

  testWidgets('PluginsBereich: Deinstallieren ohne Haken behält Datenordner, Einstellungen und Geheimnisse', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('moocp_ablage_ui_beh_');
    addTearDown(() => ordnerLoeschen(temp));
    final protokoll = Protokoll();
    final ablage = PluginAblage(
      datenWurzel: p.join(temp.path, 'plugin-daten'),
      einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
      geheimnisse: SpeicherGeheimnisse(),
    );
    final pluginsDir = Directory(p.join(temp.path, 'plugins'))..createSync(recursive: true);
    final alphaOrdner = _pluginAnlegen(pluginsDir, 'alpha-plugin', 'alpha', 'Alpha');
    final einstellungen = _EinstellungenOhneDatei();
    final profil = Profil(
      kennung: 'standard',
      name: 'Moodle',
      adresse: 'https://moodle.schule.example',
      port: 47811,
      mcpName: 'moodle',
    );
    late Plugins plugins;
    late String datenPfad;
    await tester.runAsync(() async {
      plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      datenPfad = await ablage.datenordner('alpha');
      await ablage.einstellungenSetzen('alpha', {'a': 1});
      await ablage.geheimnisSetzen('alpha', 'api', 'geheim');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginsBereich(plugins: plugins, profile: [profil], ablage: ablage),
        ),
      ),
    );

    await tester.tap(find.text('Deinstallieren …'));
    await tester.pumpAndSettle();

    // Haken bleibt aus -> Daten bleiben erhalten
    await tester.tap(find.widgetWithText(FilledButton, 'Deinstallieren'));
    // „Behalten“ merken ist der letzte Schritt; bis dahin steht alpha in der
    // Liste der verwaisten Ablagen.
    final zustand = _zustand(protokoll, ablage, plugins);
    await bisErfuellt(
      tester,
      () => (plugins.eintraege.isEmpty && ablage.verwaisteKurznamen(const {}).isEmpty) || _fehlerdialog(),
      was: 'Plugin gelöscht und „Behalten“ gemerkt oder Fehlerdialog',
      diagnose: zustand,
    );
    await tester.pumpAndSettle();

    expect(_fehlerdialog(), isFalse, reason: zustand());

    expect(alphaOrdner.existsSync(), isFalse);
    expect(Directory(datenPfad).existsSync(), isTrue);
    await tester.runAsync(() async {
      expect(await ablage.einstellungenLesen('alpha'), {'a': 1});
      expect(await ablage.geheimnisLesen('alpha', 'api'), 'geheim');
    });
    // „Behalten“ wurde gemerkt: beim nächsten Start wird nicht erneut gefragt.
    expect(ablage.verwaisteKurznamen(const {}), isEmpty);
  });

  testWidgets('PluginsBereich: Fehler beim Löschen der Ablage wird protokolliert und der Lehrkraft gemeldet', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('moocp_ablage_ui_err_');
    addTearDown(() => ordnerLoeschen(temp));
    final protokoll = Protokoll();
    var zustand = Schluesselbund.bereit;
    final ablage = PluginAblage(
      datenWurzel: p.join(temp.path, 'plugin-daten'),
      einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
      geheimnisse: SystemGeheimnisSpeicher.fuerTest(
        linux: true,
        pruefer: () async => zustand,
        entsperrer: () async => zustand,
        innen: SpeicherGeheimnisse(),
      ),
    );
    final pluginsDir = Directory(p.join(temp.path, 'plugins'))..createSync(recursive: true);
    _pluginAnlegen(pluginsDir, 'alpha-plugin', 'alpha', 'Alpha');
    final einstellungen = _EinstellungenOhneDatei();
    final profil = Profil(
      kennung: 'standard',
      name: 'Moodle',
      adresse: 'https://moodle.schule.example',
      port: 47811,
      mcpName: 'moodle',
    );
    late Plugins plugins;
    await tester.runAsync(() async {
      plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await ablage.geheimnisSetzen('alpha', 'api', 'streng-geheim-wert');
    });
    zustand = Schluesselbund.fehlt;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginsBereich(plugins: plugins, profile: [profil], ablage: ablage, protokoll: protokoll),
        ),
      ),
    );

    await tester.tap(find.text('Deinstallieren …'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Deinstallieren'));
    await bisGefunden(
      tester,
      find.text('Ablage nicht vollständig gelöscht'),
      diagnose: _zustand(protokoll, ablage, plugins),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ablage nicht vollständig gelöscht'), findsOneWidget);
    expect(protokoll.eintraege.any((e) => e.text.contains('SchluesselbundFehler')), isTrue);
    expect(protokoll.eintraege.any((e) => e.text.contains('streng-geheim-wert')), isFalse);
    // Index bleibt erhalten, weil das Geheimnis nicht gelöscht werden konnte.
    expect(ablage.restePruefen('alpha').geheimnisse, isTrue);
  });

  testWidgets('Verwaiste Ablage nach Deinstallation über eigenen Installer: fragt beim nächsten Start', (tester) async {
    final temp = Directory.systemTemp.createTempSync('moocp_ablage_verw_');
    addTearDown(() => ordnerLoeschen(temp));
    final protokoll = Protokoll();
    final ablage = PluginAblage(
      datenWurzel: p.join(temp.path, 'plugin-daten'),
      einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
      geheimnisse: SpeicherGeheimnisse(),
    );
    late String datenPfad;
    await tester.runAsync(() async {
      datenPfad = await ablage.datenordner('alpha');
      await ablage.einstellungenSetzen('alpha', {'a': 1});
      await ablage.geheimnisSetzen('alpha', 'api', 'geheim');
      await ablage.datenordner('beta');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => verwaisteAblagenSchritt(
                context,
                ablage: ablage,
                vorhandene: const {},
                protokoll: protokoll,
              ),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    // Erster Dialog: alpha -> Löschen
    expect(find.textContaining('alpha'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    final zustand = _zustand(protokoll, ablage);
    await bisErfuellt(
      tester,
      () =>
          find.text('Daten des entfernten Plugins „beta“ löschen?').evaluate().isNotEmpty ||
          find.text('Ablage nicht vollständig gelöscht').evaluate().isNotEmpty,
      was: 'Dialog zu beta oder Fehlerdialog nach dem Löschen von alpha',
      diagnose: zustand,
    );
    await tester.pumpAndSettle();
    expect(find.text('Ablage nicht vollständig gelöscht'), findsNothing, reason: zustand());

    // Zweiter Dialog: beta -> Behalten
    expect(find.textContaining('beta'), findsWidgets);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Behalten'));
    await tester.pumpAndSettle();

    expect(Directory(datenPfad).existsSync(), isFalse);
    await tester.runAsync(() async {
      expect(await ablage.einstellungenLesen('alpha'), isEmpty);
      expect(await ablage.geheimnisLesen('alpha', 'api'), isNull);
    });

    // Beim nächsten Start wird wegen beta nicht noch einmal gefragt
    expect(ablage.verwaisteKurznamen(const {}), isEmpty);

    // Wird beta wieder installiert und erneut entfernt, fragt die App wieder
    ablage.vorhandeneAktualisieren({'beta'});
    expect(ablage.verwaisteKurznamen(const {}), ['beta']);
  });
}
