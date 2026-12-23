// Die Ansicht „Plugins“ in zwei Spalten und das einklappbare Menü der
// Einstellungen (E46) gegen ein nachgestelltes GitHub. Alle Angaben erfunden.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/marketplace/marketplace.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/updateliste.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart' show EinstellungenOhneDatei;
import 'hilfen/echte_ein_ausgabe.dart';
import 'hilfen/github_doppel.dart';

const _repo = 'beispiel-org/moocp-beispiel';
const _zweites = 'beispiel-org/moocp-zweites';

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');
  late Directory wurzel;
  late Directory pluginsDir;
  late HttpOverrides? vorher;
  late GitHubDoppel github;
  late Protokoll protokoll;
  late EinstellungenOhneDatei einstellungen;
  late Marketplace markt;
  late List<Uri> geoeffnet;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('moocp_marketplace_ansicht_');
    pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
    vorher = HttpOverrides.current;
    github = GitHubDoppel();
    HttpOverrides.global = github;
    protokoll = Protokoll();
    einstellungen = EinstellungenOhneDatei();
    markt = Marketplace(
      protokoll,
      zwischenspeicher: File(p.join(wurzel.path, 'marketplace-liste.json')),
      system: 'linux',
      arch: 'x64',
    );
    geoeffnet = [];
  });
  tearDown(() async {
    HttpOverrides.global = vorher;
    await ordnerLoeschen(wurzel);
  });

  /// Zwei Plugins im Marketplace: eines für die BBS mit Bild, eines für alle.
  void angebot() {
    github.liste([
      {
        'kurzname': 'beispiel',
        'repository': _repo,
        'zielgruppen': ['BBS'],
      },
      {'kurzname': 'zweites', 'repository': _zweites},
    ]);
    final eins = beispielBeschreibung(beschreibung: 'Ordnet erfundene Zettel.', bild: 'bild.png');
    github.plugin(_repo, eins, bild: einPixelPng, archiv: pluginArchivBytes(eins));
    final zwei = beispielBeschreibung(kurzname: 'zweites', name: 'Muster-Zweites', beschreibung: 'Zählt Büroklammern.');
    github.plugin(_zweites, zwei, archiv: pluginArchivBytes(zwei));
  }

  /// Ein installiertes Plugin `beispiel` in Version 1.0.0, zugestimmt.
  Future<Plugins> installiert() async {
    final ordner = Directory(p.join(pluginsDir.path, 'beispiel'))..createSync();
    final b = beispielBeschreibung();
    File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(b));
    File(p.join(ordner.path, 'skills', 'beispiel-hilfe', 'SKILL.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: beispiel-hilfe\ndescription: Erfunden.\n---\n');
    final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
    await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
    return plugins;
  }

  Future<void> zeigen(WidgetTester tester, Plugins plugins, {double breite = 1000, bool updatefaehig = false}) async {
    tester.view.physicalSize = Size(breite, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginsBereich(
            plugins: plugins,
            profile: [profil],
            protokoll: protokoll,
            pluginsOrdner: pluginsDir,
            marketplace: markt,
            einstellungen: einstellungen,
            updatefaehig: updatefaehig,
            archivSystem: 'linux',
            archivArch: 'x64',
            imBrowserOeffnen: (u) async => geoeffnet.add(u),
          ),
        ),
      ),
    );
    await bisErfuellt(tester, () => markt.stand != MarketplaceStand.laedt, was: 'Stand des Marketplace');
    await tester.pump();
  }

  Finder zeile(String id) => find.byKey(Key('plugin-zeile-$id'));
  Finder inDetails(Finder was) => find.descendant(of: find.byKey(const Key('plugin-details')), matching: was);

  testWidgets('zwei Spalten: Gruppen links, rechts Einzelheiten mit Merkmalen, Rechten und README', (tester) async {
    angebot();
    final plugins = (await tester.runAsync(installiert))!;
    await zeigen(tester, plugins);

    expect(find.text('Installiert'), findsOneWidget);
    expect(find.text('Im Marketplace'), findsOneWidget);
    expect(find.text('Braucht Aufmerksamkeit'), findsNothing);
    expect(zeile('i:beispiel'), findsOneWidget);
    expect(zeile('m:beispiel'), findsNothing, reason: 'Installiertes steht nicht noch einmal im Angebot');
    expect(tester.getTopLeft(find.byKey(const Key('plugin-details'))).dx, greaterThan(tester.getTopRight(zeile('i:beispiel')).dx - 1));

    // Das erste ist gewählt.
    expect(inDetails(find.text('Zugestimmt')), findsOneWidget);
    expect(inDetails(find.text('Ordnet erfundene Zettel.')), findsOneWidget);
    await bisGefunden(tester, inDetails(find.byKey(const Key('plugin-bild'))));
    expect(find.byKey(const Key('merkmal-Programm-nein')), findsOneWidget);
    expect(find.byKey(const Key('merkmal-Skills-ja')), findsOneWidget);
    expect(find.byKey(const Key('merkmal-eigenes Fenster-nein')), findsOneWidget);
    expect(inDetails(find.text('Werkzeuge für die KI: keine.')), findsOneWidget);
    expect(find.textContaining('geprüft'), findsNothing);
    expect(find.textContaining('sicher'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('plugin-readme')));
    await tester.tap(find.byKey(const Key('plugin-readme')));
    expect(geoeffnet, [readmeAdresse(_repo)]);

    await tester.tap(zeile('m:zweites'));
    await tester.pump();
    expect(inDetails(find.text('Zählt Büroklammern.')), findsOneWidget);
    expect(find.byKey(const Key('plugin-bild')), findsNothing);
    expect(find.byKey(const Key('plugin-installieren')), findsOneWidget);
    expect(inDetails(find.text('Herkunft: Marketplace')), findsOneWidget);
  });

  testWidgets('ohne Verbindung bleiben die installierten sichtbar, mit Erklärung und neuem Versuch', (tester) async {
    github.offline = true;
    final plugins = (await tester.runAsync(installiert))!;
    await zeigen(tester, plugins);
    expect(zeile('i:beispiel'), findsOneWidget);
    expect(find.textContaining('Keine Verbindung zum Marketplace'), findsOneWidget);

    github.offline = false;
    angebot();
    await tester.tap(find.byKey(const Key('plugins-erneut')));
    await bisGefunden(tester, zeile('m:zweites'));
    expect(find.textContaining('Keine Verbindung'), findsNothing);
  });

  testWidgets('ein leerer Marketplace sagt es', (tester) async {
    github.liste([]);
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins);
    expect(find.text('Es sind noch keine Plugins installiert.'), findsOneWidget);
    expect(find.text('Im Marketplace gibt es noch keine Plugins.'), findsOneWidget);
  });

  testWidgets('Suche und Zielgruppe filtern; ohne Zielgruppe bleibt sichtbar; die Wahl wird gemerkt', (tester) async {
    angebot();
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins);

    await tester.enterText(find.byKey(const Key('plugin-suche')), 'büroklammer');
    await tester.pump();
    expect(zeile('m:zweites'), findsOneWidget);
    expect(zeile('m:beispiel'), findsNothing);
    await tester.enterText(find.byKey(const Key('plugin-suche')), 'gibtesnicht');
    await tester.pump();
    expect(find.text('Nichts gefunden.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugins-filter-zuruecksetzen')));
    await tester.pump();
    expect(zeile('m:beispiel'), findsOneWidget);

    await tester.tap(find.byKey(const Key('plugin-zielgruppe')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grundschule').last);
    await tester.pumpAndSettle();
    expect(zeile('m:beispiel'), findsNothing);
    expect(zeile('m:zweites'), findsOneWidget);
    expect(einstellungen.marketplaceZielgruppe, 'Grundschule');
  });

  testWidgets('im schmalen Fenster erst die Liste, dann die Einzelheiten und zurück', (tester) async {
    angebot();
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins, breite: 500);
    expect(find.byKey(const Key('plugin-details')), findsNothing);
    await tester.tap(zeile('m:zweites'));
    await tester.pump();
    expect(find.byKey(const Key('plugin-installieren')), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugins-zur-liste')));
    await tester.pump();
    expect(zeile('m:zweites'), findsOneWidget);
  });

  testWidgets('Installieren lädt das Archiv und fragt die Zustimmung mit Herkunft „Marketplace“', (tester) async {
    angebot();
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins);
    await tester.tap(zeile('m:beispiel'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('plugin-installieren')));
    await tester.tap(find.byKey(const Key('plugin-installieren')));
    await bisGefunden(tester, find.text('Plugin zulassen'));
    expect(einstellungen.pluginHerkuenfte['beispiel'], PluginInstallationsherkunft.katalog);
    expect(find.textContaining('Marketplace'), findsWidgets);
    expect(plugins.staende.single.zustand.name, 'offen', reason: 'ohne Zustimmung nichts eingeschaltet');
  });

  testWidgets('„Nach Updates suchen“ zeigt den Pfeil; er aktualisiert direkt', (tester) async {
    angebot();
    final neu = beispielBeschreibung(version: '1.1.0');
    final archiv = pluginArchivBytes(neu);
    const datei = 'beispiel_1.1.0.moocp';
    String adresse(String name) => 'https://github.com/$_repo/releases/download/v1.1.0/$name';
    github.antworten['${releaseAbfrage(_repo)}'] = jsonEncode({
      'tag_name': 'v1.1.0',
      'assets': [
        {'name': datei, 'browser_download_url': adresse(datei), 'size': archiv.length},
        {'name': '$datei.sha256', 'browser_download_url': adresse('$datei.sha256')},
      ],
    });
    github.antworten[adresse(datei)] = archiv;
    github.antworten[adresse('$datei.sha256')] = '${sha256.convert(archiv)}  $datei\n';

    final plugins = (await tester.runAsync(installiert))!;
    await zeigen(tester, plugins, updatefaehig: true);
    expect(find.byKey(const Key('plugin-update-pfeil-i:beispiel')), findsNothing);
    await tester.tap(find.byKey(const Key('plugins-updates-suchen')));
    await bisGefunden(tester, find.byKey(const Key('plugin-update-pfeil-i:beispiel')));
    expect(find.text('Braucht Aufmerksamkeit'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugin-update-pfeil-i:beispiel')));
    await bisErfuellt(
      tester,
      () => plugins.eintraege.single.beschreibung?.version == '1.1.0' &&
          find.byKey(const Key('plugin-update-pfeil-i:beispiel')).evaluate().isEmpty,
      was: 'Update eingesetzt',
      diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
    );
    expect(find.text('Plugin zulassen'), findsNothing, reason: 'gleiche Rechte, keine neue Zustimmung (E42)');
  });

  testWidgets('das Menü ⋮ enthält „Plugin aus Datei installieren“', (tester) async {
    github.liste([]);
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins);
    expect(find.byKey(const Key('plugin-aus-datei-installieren')), findsNothing);
    await tester.tap(find.byKey(const Key('plugins-menue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plugin-aus-datei-installieren')), findsOneWidget);
  });

  group('Menü der Einstellungen', () {
    Future<void> oeffnen(WidgetTester tester, {SettingsCategory? kategorie}) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
      await tester.pumpWidget(
        MaterialApp(
          home: EinstellungenDialog(
            key: UniqueKey(),
            einstellungen: einstellungen,
            protokoll: protokoll,
            eigene: '0.16.0',
            updateMoeglich: true,
            sitzungLaeuft: false,
            plugins: plugins,
            pluginsOrdner: pluginsDir,
            initialCategory: kategorie,
          ),
        ),
      );
      await tester.pump();
    }

    final umschalten = find.byKey(const Key('einstellungen-menue-umschalten'));

    testWidgets('klappt überall ein und aus; eingeklappt nur Symbole mit Tooltip und Label', (tester) async {
      final semantik = tester.ensureSemantics();
      await oeffnen(tester, kategorie: SettingsCategory.about);
      expect(find.text('Version, Lizenzen'), findsOneWidget);
      await tester.tap(umschalten);
      await tester.pumpAndSettle();
      expect(find.text('Version, Lizenzen'), findsNothing);
      expect(find.byTooltip('Updates'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Updates')), findsWidgets);
      expect(einstellungen.einstellungenMenueEingeklappt, isTrue);
      await tester.tap(find.byKey(const Key('kategorie-updates')));
      await tester.pumpAndSettle();
      expect(find.text('Update-Kanal'), findsOneWidget);
      await tester.tap(umschalten);
      await tester.pumpAndSettle();
      expect(find.text('Version, Lizenzen'), findsOneWidget);
      expect(einstellungen.einstellungenMenueEingeklappt, isFalse);
      semantik.dispose();
    });

    testWidgets('„Plugins“ klappt beim ersten Mal ein; danach gilt die Wahl', (tester) async {
      await oeffnen(tester, kategorie: SettingsCategory.about);
      expect(einstellungen.einstellungenMenueEingeklappt, isNull);
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();
      expect(einstellungen.einstellungenMenueEingeklappt, isTrue);
      expect(find.byTooltip('Menü ausklappen'), findsOneWidget);

      await tester.tap(umschalten);
      await tester.pumpAndSettle();
      await oeffnen(tester, kategorie: SettingsCategory.plugins);
      expect(einstellungen.einstellungenMenueEingeklappt, isFalse);
      expect(find.byTooltip('Menü einklappen'), findsOneWidget);
    });
  });

  test('Menü und Zielgruppe überstehen Speichern und Laden; fremde Werte zählen nicht', () {
    final e = Einstellungen()
      ..einstellungenMenueEingeklappt = false
      ..marketplaceZielgruppe = 'Sek I';
    final geladen = Einstellungen.aus(jsonDecode(jsonEncode(e.zuJson())) as Map<String, dynamic>, Einstellungen());
    expect((geladen.einstellungenMenueEingeklappt, geladen.marketplaceZielgruppe), (false, 'Sek I'));
    final fremd = Einstellungen.aus({'marketplaceZielgruppe': 'Uni', 'einstellungenMenueEingeklappt': 'ja'}, Einstellungen());
    expect((fremd.einstellungenMenueEingeklappt, fremd.marketplaceZielgruppe), (null, null));
  });
}
