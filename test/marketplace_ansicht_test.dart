// Die Ansicht „Plugins“ in zwei Spalten und das einklappbare Menü der
// Einstellungen (E46) gegen ein nachgestelltes GitHub. Alle Angaben erfunden.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/marketplace/marketplace.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/zustand.dart';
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

/// Plugins, die erst nach einem Neustart laufen.
class _Gestoppt extends Fake implements LaufendePlugins {
  @override
  Listenable get aenderungen => ChangeNotifier();
  @override
  bool laeuft(PluginEintrag e) => false;
  @override
  bool startetNeu(PluginEintrag e) => false;
  @override
  String? startfehler(PluginEintrag e) => null;
  @override
  bool ausgefallen(PluginEintrag e) => false;
  @override
  PluginZustandsmeldung? zustand(PluginEintrag e) => null;
  @override
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) => const [];
  @override
  Future<void> pluginBeenden(PluginEintrag e) async {}
}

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

  Future<void> zeigen(
    WidgetTester tester,
    Plugins plugins, {
    double breite = 1000,
    bool updatefaehig = false,
    LaufendePlugins? laufende,
    Future<void> Function()? appNeustarten,
    Future<File?> Function()? dateiWaehlen,
  }) async {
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
            laufende: laufende,
            appNeustarten: appNeustarten,
            dateiWaehlen: dateiWaehlen,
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

  /// Ein installiertes, zugestimmtes Plugin mit Programm in 1.0.0; GitHub hat
  /// dazu 1.1.0, mit [kaputt] mit falscher Prüfsumme.
  void mitUpdate(String kurzname, {bool kaputt = false, bool programm = true}) {
    Map<String, Object?> stand(String version) => {
      ...beispielBeschreibung(kurzname: kurzname, name: 'Muster-$kurzname', version: version),
      if (programm) 'programm': 'start.sh',
    };
    final ordner = Directory(p.join(pluginsDir.path, kurzname))..createSync();
    File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(stand('1.0.0')));
    File(p.join(ordner.path, 'skills', '$kurzname-hilfe', 'SKILL.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: $kurzname-hilfe\ndescription: Erfunden.\n---\n');
    if (programm) {
      final start = File(p.join(ordner.path, 'start.sh'))..writeAsStringSync('#!/bin/sh\n');
      if (!Platform.isWindows) Process.runSync('chmod', ['+x', start.path]);
    }
    final archiv = pluginArchivBytes(stand('1.1.0'), programm: programm);
    final repo = 'beispiel-org/moocp-$kurzname';
    final datei = '${kurzname}_1.1.0.moocp';
    String adresse(String name) => 'https://github.com/$repo/releases/download/v1.1.0/$name';
    github.antworten['${releaseAbfrage(repo)}'] = jsonEncode({
      'tag_name': 'v1.1.0',
      'assets': [
        {'name': datei, 'browser_download_url': adresse(datei), 'size': archiv.length},
        {'name': '$datei.sha256', 'browser_download_url': adresse('$datei.sha256')},
      ],
    });
    github.antworten[adresse(datei)] = archiv;
    github.antworten[adresse('$datei.sha256')] = '${kaputt ? '0' * 64 : sha256.convert(archiv)}  $datei\n';
  }

  Future<Plugins> alleZugestimmt() async {
    final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
    for (final e in plugins.eintraege) {
      await plugins.entscheiden(e, zugestimmt: true, profile: {profil.kennung});
    }
    return plugins;
  }

  Finder pfeil(String kurzname) => find.byKey(Key('plugin-update-pfeil-i:$kurzname'));

  Future<void> suchen(WidgetTester tester, Finder ergebnis) async {
    await tester.tap(find.byKey(const Key('plugins-updates-suchen')));
    // Die Suche lädt auch die Liste neu; deren Fortschrittsbalken liefe sonst
    // in `pumpAndSettle` weiter.
    await bisErfuellt(
      tester,
      () => ergebnis.evaluate().isNotEmpty && markt.stand != MarketplaceStand.laedt,
      was: 'Suche fertig',
    );
    await tester.pump();
  }

  testWidgets('„Alle aktualisieren“ sammelt Fehler und fragt am Ende einmal nach dem Neustart', (tester) async {
    github.liste([]);
    mitUpdate('anna', kaputt: true);
    mitUpdate('berta');
    mitUpdate('carla');
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    var neustarts = 0;
    await zeigen(
      tester,
      plugins,
      updatefaehig: true,
      laufende: _Gestoppt(),
      appNeustarten: () async => neustarts++,
    );
    await suchen(tester, pfeil('carla'));
    await tester.tap(find.byKey(const Key('plugins-alle-aktualisieren')));
    await bisGefunden(tester, find.text('moocp neu starten?'), diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}');
    expect(
      plugins.eintraege.map((e) => e.beschreibung!.version),
      ['1.0.0', '1.1.0', '1.1.0'],
      reason: 'erst alle, dann die Frage',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('plugins-meldung'))).data,
      contains('Update von „Muster-anna“ nicht möglich'),
    );
    await tester.tap(find.text('Später'));
    await tester.pumpAndSettle();
    expect(find.text('moocp neu starten?'), findsNothing);
    expect(neustarts, 0);
  });

  testWidgets('nach dem Deinstallieren holt „Alle aktualisieren“ das Plugin nicht zurück', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    await zeigen(tester, plugins, updatefaehig: true);
    await suchen(tester, pfeil('anna'));
    await tester.ensureVisible(find.text('Deinstallieren …'));
    await tester.pump();
    await tester.tap(find.text('Deinstallieren …'));
    await tester.pumpAndSettle();
    await tester.pump(Sperrzeit.dauerVorgabe);
    await tester.tap(find.widgetWithText(FilledButton, 'Deinstallieren'));
    await bisErfuellt(tester, () => plugins.eintraege.isEmpty, was: 'deinstalliert');
    await tester.pump();
    final alle = tester.widget<ButtonStyleButton>(find.byKey(const Key('plugins-alle-aktualisieren')));
    expect(alle.onPressed, isNull);
  });

  testWidgets('eine neuere Installation aus Datei verwirft den alten Fund', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final neuer = beispielBeschreibung(kurzname: 'anna', name: 'Muster-anna', version: '2.0.0');
    final bytes = pluginArchivBytes(neuer);
    final datei = File(p.join(wurzel.path, 'anna_2.0.0.moocp'))..writeAsBytesSync(bytes);
    File('${datei.path}.sha256').writeAsStringSync('${sha256.convert(bytes)}  anna_2.0.0.moocp\n');
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    await zeigen(tester, plugins, updatefaehig: true, dateiWaehlen: () async => datei);
    await suchen(tester, pfeil('anna'));
    await tester.tap(find.byKey(const Key('plugins-menue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
    await bisGefunden(tester, find.text('Plugin zulassen'));
    expect(pfeil('anna'), findsNothing);
  });

  testWidgets('zurückgerufen: braucht Aufmerksamkeit mit Grund; Update nur mit Klick, auch bei „automatisch“', (tester) async {
    github.liste([
      {
        'kurzname': 'anna',
        'repository': 'beispiel-org/moocp-anna',
        'rueckrufe': [
          {'versionen': ['1.0.0'], 'grund': 'Erfundene Lücke.'},
        ],
      },
    ]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    plugins.vermerke = markt.vermerke;
    await tester.runAsync(() => plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch));
    await zeigen(tester, plugins, updatefaehig: true);

    expect(find.text('Braucht Aufmerksamkeit'), findsOneWidget);
    expect(inDetails(find.text('Zurückgerufen')), findsOneWidget);
    expect(inDetails(find.textContaining('Erfundene Lücke.')), findsOneWidget);
    expect(find.text('Zustimmung ändern …'), findsNothing);
    await suchen(tester, find.byKey(const Key('plugin-rueckruf-aktualisieren')));
    expect(plugins.eintraege.single.beschreibung!.version, '1.0.0', reason: 'ohne Klick nichts');

    await tester.ensureVisible(find.byKey(const Key('plugin-rueckruf-aktualisieren')));
    await tester.tap(find.byKey(const Key('plugin-rueckruf-aktualisieren')));
    await bisErfuellt(
      tester,
      () => plugins.eintraege.single.beschreibung?.version == '1.1.0' &&
          find.byKey(const Key('plugin-rueckruf')).evaluate().isEmpty,
      was: 'Update eingesetzt',
      diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
    );
    expect(plugins.aktivIn(profil.kennung), isNotEmpty);
  });

  testWidgets('„Nach Updates suchen“ installiert bei „automatisch“ ohne Klick und sagt es', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    await tester.runAsync(() => plugins.updateStufeSetzen(plugins.eintraege.single, PluginUpdateStufe.automatisch));
    await zeigen(tester, plugins, updatefaehig: true);
    await tester.tap(find.byKey(const Key('plugins-updates-suchen')));
    await bisErfuellt(
      tester,
      () => find.textContaining('wurde automatisch auf Version 1.1.0').evaluate().isNotEmpty,
      was: 'automatisch installiert',
      diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
    );
    expect(plugins.eintraege.single.beschreibung!.version, '1.1.0');
  });

  testWidgets('eingestellt: Hinweis mit Grund und Frage zum Deinstallieren; im Angebot nur Installiertes', (tester) async {
    angebot();
    github.liste([
      {'kurzname': 'beispiel', 'repository': _repo, 'eingestellt': {'grund': 'Erfundenes Ende.'}},
      {
        'kurzname': 'zweites',
        'repository': _zweites,
        'rueckrufe': [
          {'versionen': ['1.0.0'], 'grund': 'Erfundene Lücke.'},
        ],
      },
    ]);
    final plugins = (await tester.runAsync(installiert))!;
    plugins.vermerke = markt.vermerke;
    await zeigen(tester, plugins);
    expect(find.text('Braucht Aufmerksamkeit'), findsOneWidget);
    expect(inDetails(find.textContaining('Erfundenes Ende.')), findsOneWidget);
    expect(inDetails(find.textContaining('deinstallieren?')), findsOneWidget);
    expect(zeile('m:zweites'), findsNothing, reason: 'zurückgerufen sieht nur, wer es installiert hat');
  });

  testWidgets('die Zustimmung nennt den täglichen Abruf bei GitHub', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
    await zeigen(tester, plugins);
    await tester.ensureVisible(find.text('Entscheiden …'));
    await tester.tap(find.text('Entscheiden …'));
    await tester.pumpAndSettle();
    final text = find.textContaining('höchstens einmal täglich');
    expect(text, findsOneWidget);
    expect(tester.widget<Text>(text).data, allOf(contains('GitHub'), contains('IP-Adresse'), contains('Zeitpunkt')));
  });

  group('Menü der Einstellungen', () {
    testWidgets('während installiert wird, bleibt die Kategorie stehen', (tester) async {
      angebot();
      final halt = Completer<void>();
      github.halten['${neuesteReleaseDatei(_repo, 'beispiel_linux_x64_1.0.0.moocp')}'] = halt;
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plugins = (await tester.runAsync(() => Plugins.laden(einstellungen, protokoll, pluginsDir)))!;
      await tester.pumpWidget(
        MaterialApp(
          home: EinstellungenDialog(
            einstellungen: einstellungen,
            protokoll: protokoll,
            eigene: '0.16.0',
            updateMoeglich: true,
            sitzungLaeuft: false,
            plugins: plugins,
            pluginsOrdner: pluginsDir,
            marketplace: markt,
            initialCategory: SettingsCategory.plugins,
          ),
        ),
      );
      await bisGefunden(tester, zeile('m:beispiel'));
      await tester.tap(zeile('m:beispiel'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('plugin-installieren')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('plugin-installieren')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('kategorie-about')), warnIfMissed: false);
      await tester.pump();
      expect(find.byKey(const Key('plugin-details')), findsOneWidget);
      // Auch ein schmaleres Fenster baut den Bereich nicht neu auf.
      tester.view.physicalSize = const Size(700, 900);
      await tester.pump();
      expect(find.text('Wird geladen …'), findsOneWidget);
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pump();

      halt.complete();
      await bisGefunden(tester, find.text('Plugin zulassen'));
    });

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
