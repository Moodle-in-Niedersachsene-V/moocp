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
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/installationsablage.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/zustand.dart';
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
        'shortName': 'beispiel',
        'repository': _repo,
        'audiences': ['BBS'],
      },
      {'shortName': 'zweites', 'repository': _zweites},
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
    Future<File?> Function()? dateiWaehlen,
    VoidCallback? onRestartApp,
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
            dateiWaehlen: dateiWaehlen,
            onRestartApp: onRestartApp,
          ),
        ),
      ),
    );
    await bisErfuellt(tester, () => markt.stand != MarketplaceStand.laedt, was: 'Stand des Marketplace');
    await tester.pump();
  }

  Finder zeile(String id) => find.byKey(Key('plugin-zeile-$id'));
  Finder inDetails(Finder was) => find.descendant(of: find.byKey(const Key('plugin-details')), matching: was);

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

  /// Ein installiertes, zugestimmtes Plugin mit Programm in 1.0.0; GitHub hat
  /// dazu 1.1.0, mit [kaputt] mit falscher Prüfsumme.
  void mitUpdate(String kurzname, {bool kaputt = false, bool programm = true}) {
    Map<String, Object?> stand(String version) => {
      ...beispielBeschreibung(kurzname: kurzname, name: 'Muster-$kurzname', version: version),
      if (programm) 'program': 'start.sh',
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

  testWidgets('a found update survives the narrow window (#824)', (tester) async {
    mitUpdate('beispiel', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    Future<void> resize(double width) async {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
    }

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(940, 900);
    await tester.pumpWidget(
      MaterialApp(
        home: EinstellungenDialog(
          einstellungen: einstellungen,
          protokoll: protokoll,
          eigene: '0.16.0',
          updateMoeglich: false,
          sitzungLaeuft: false,
          plugins: plugins,
          profile: [profil],
          pluginsOrdner: pluginsDir,
          pluginUpdatefaehig: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final arrow = find.byKey(const Key('plugin-update-pfeil-i:beispiel'));
    await tester.tap(find.byKey(const Key('plugins-updates-suchen')));
    await bisGefunden(tester, arrow);
    await tester.pumpAndSettle();

    await resize(600);
    expect(find.byType(PluginsBereich), findsNothing, reason: 'the narrow window shows the category list');
    await resize(940);
    expect(arrow, findsOneWidget);
  });

  testWidgets('zurückgerufen: braucht Aufmerksamkeit mit Grund; Update nur mit Klick, auch bei „automatisch“', (tester) async {
    github.liste([
      {
        'shortName': 'anna',
        'repository': 'beispiel-org/moocp-anna',
        'recalls': [
          {'versions': ['1.0.0'], 'reason': 'Erfundene Lücke.'},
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

  /// Running plugins with version 1.1.0 of „anna“ pending; [damaged] makes its
  /// installation fail. The consent of the old version does not carry over.
  Future<LaufendePlugins> withPending(WidgetTester tester, Plugins plugins, {required bool damaged}) async {
    // Created in real time: its queue of installations is awaited there.
    late final LaufendePlugins laufende;
    await tester.runAsync(() async {
      laufende = LaufendePlugins(protokoll);
      const name = 'anna_1.1.0.moocp';
      final bytes = pluginArchivBytes({...beispielBeschreibung(kurzname: 'anna', name: 'Muster-anna', version: '1.1.0')});
      final source = File(p.join(wurzel.path, name))..writeAsBytesSync(bytes);
      File('${source.path}.sha256').writeAsStringSync('${sha256.convert(bytes)}  $name\n');
      final order = await PluginInstallationsablage(Directory('${pluginsDir.path}.wartend'))
          .vormerken(source, ziel: 'anna', geprueft: true);
      final archive = order.archiv.readAsBytesSync();
      // Damaged while loading, which would install it at once.
      order.archiv.writeAsBytesSync([0]);
      await laufende.installationenLaden(plugins, pluginsDir);
      if (!damaged) order.archiv.writeAsBytesSync(archive);
    });
    return laufende;
  }

  testWidgets('installing a pending update asks for consent when the new version needs it', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    final laufende = await withPending(tester, plugins, damaged: false);
    await zeigen(tester, plugins, updatefaehig: true, laufende: laufende);
    await tester.tap(find.text('Update jetzt einsetzen'));
    await bisGefunden(tester, find.byType(PluginZustimmungDialog));
    expect(plugins.eintraege.single.beschreibung?.version, '1.1.0');
  });

  testWidgets('a pending update is marked, not offered again, and a failure opens a window with the restart', (tester) async {
    github.liste([]);
    mitUpdate('anna', programm: false);
    final plugins = (await tester.runAsync(alleZugestimmt))!;
    final laufende = await withPending(tester, plugins, damaged: true);
    var restarts = 0;
    await zeigen(tester, plugins, updatefaehig: true, laufende: laufende, onRestartApp: () => restarts++);

    await suchen(tester, find.textContaining('steht noch aus'));
    expect(find.byKey(const Key('plugin-update-pfeil-i:anna')), findsNothing);
    expect(find.byKey(const Key('plugin-update-jetzt-anna')), findsNothing);
    expect(find.text('Update 1.1.0 ausstehend'), findsNWidgets(2), reason: 'list and details');

    Future<void> install() async {
      await tester.tap(find.text('Update jetzt einsetzen'));
      await bisGefunden(tester, find.text('moocp jetzt neu starten'));
      await tester.pumpAndSettle();
      expect(find.text('„Muster-anna“ ist noch nicht aktualisiert'), findsOneWidget);
    }

    await install();
    await tester.tap(find.text('Später'));
    await tester.pumpAndSettle();
    expect(restarts, 0);
    expect(find.text('Update 1.1.0 ausstehend'), findsNWidgets(2));
    await install();
    await tester.tap(find.text('moocp jetzt neu starten'));
    await tester.pumpAndSettle();
    expect(restarts, 1);

    // Discarded, the update is offered again.
    await tester.tap(find.text('Update verwerfen'));
    await bisGefunden(tester, find.byKey(const Key('plugin-update-pfeil-i:anna')));
    expect(find.text('Update 1.1.0 ausstehend'), findsNothing);
    expect(laufende.ausgefallen(plugins.eintraege.single), isFalse, reason: 'only skills, nothing to start');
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

  testWidgets('approved plugins place status, actions, notices and profiles above rights and script templates', (
    tester,
  ) async {
    final secondProfile = Profil(
      kennung: 'zweite',
      name: 'Zweite Schule',
      mcpName: 'zweite',
      adresse: 'https://zweite.moodle.schule.example',
      port: 20001,
    );

    Map<String, dynamic> manifestWithControls(String shortName, String name) => {
      ...beispielBeschreibung(kurzname: shortName, name: name),
      'program': 'start.sh',
      'skills': const <String>[],
      'actions': [
        {'id': 'anmelden', 'text': 'Anmelden'},
      ],
      'scriptTemplates': [
        {
          'id': 'chat',
          'name': 'ZZ Chat',
          'description': 'Blendet einen Chat ein.',
          'servers': ['chat.example.org'],
          'placeholders': [
            {'name': 'link', 'type': 'url'},
          ],
          'template': '<script data-link="{{link}}"></script>',
        },
      ],
    };

    final marketManifest = manifestWithControls('markt', 'Muster-Markt');
    github.liste([
      {
        'shortName': 'aktiv',
        'repository': _repo,
        'discontinued': {'reason': 'Nachfolger verfügbar.'},
      },
      {'shortName': 'markt', 'repository': _zweites},
    ]);
    github.plugin(_zweites, marketManifest, archiv: pluginArchivBytes(marketManifest));

    for (final (shortName, name) in [
      ('aktiv', 'Muster-Aktiv'),
      ('offen', 'Muster-Offen'),
    ]) {
      final dir = Directory(p.join(pluginsDir.path, shortName))..createSync();
      File(p.join(dir.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifestWithControls(shortName, name)));
      File(p.join(dir.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n');
    }

    final plugins = (await tester.runAsync(() async {
      final loaded = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await loaded.entscheiden(
        loaded.eintraege.firstWhere((e) => e.ordner == 'aktiv'),
        zugestimmt: true,
        profile: {profil.kennung},
      );
      return loaded;
    }))!;
    plugins.vermerke = markt.vermerke;

    final laufende = LaufendePlugins(protokoll);
    laufende.zustaende.melden(
      'aktiv',
      const PluginZustandsmeldung(art: PluginZustandsart.inOrdnung, text: 'Angemeldet.'),
    );

    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginsBereich(
            plugins: plugins,
            profile: [profil, secondProfile],
            protokoll: protokoll,
            pluginsOrdner: pluginsDir,
            marketplace: markt,
            einstellungen: einstellungen,
            archivSystem: 'linux',
            archivArch: 'x64',
            laufende: laufende,
          ),
        ),
      ),
    );
    await bisErfuellt(tester, () => markt.stand != MarketplaceStand.laedt, was: 'Stand des Marketplace');
    await tester.pump();

    double topY(Finder finder) => tester.getTopLeft(finder).dy;

    // Approved plugin: notices, status, actions, run hint and profiles sit above rights and script templates.
    await tester.tap(zeile('i:aktiv'));
    await tester.pumpAndSettle();
    final rightsY = topY(inDetails(find.text('Rechte')));
    final templatesY = topY(inDetails(find.byKey(const Key('plugin-skript-vorlagen'))));
    expect(topY(inDetails(find.byKey(const Key('plugin-eingestellt')))), lessThan(rightsY));
    expect(topY(inDetails(find.byKey(const Key('plugin-zustand-aktiv')))), lessThan(rightsY));
    expect(topY(inDetails(find.byKey(const Key('plugin-aktion-aktiv-anmelden')))), lessThan(rightsY));
    expect(topY(inDetails(find.byKey(const Key('plugin-starten-aktiv')))), lessThan(rightsY));
    expect(topY(inDetails(find.text('Eingeschaltet in:'))), lessThan(rightsY));
    expect(rightsY, lessThan(templatesY));

    // Open plugin: rights and script templates stay above actions and status note.
    await tester.tap(zeile('i:offen'));
    await tester.pumpAndSettle();
    final openRightsY = topY(inDetails(find.text('Rechte')));
    final openTemplatesY = topY(inDetails(find.byKey(const Key('plugin-skript-vorlagen'))));
    expect(openRightsY, lessThan(openTemplatesY));
    expect(openTemplatesY, lessThan(topY(inDetails(find.byKey(const Key('plugin-aktion-offen-anmelden'))))));
    expect(openTemplatesY, lessThan(topY(inDetails(find.text('Über diesen Stand haben Sie noch nicht entschieden.')))));

    // Marketplace plugin: static details stay below header and install button.
    await tester.tap(zeile('m:markt'));
    await tester.pumpAndSettle();
    expect(
      topY(inDetails(find.byKey(const Key('plugin-installieren')))),
      lessThan(topY(inDetails(find.text('Rechte')))),
    );
    expect(
      topY(inDetails(find.text('Rechte'))),
      lessThan(topY(inDetails(find.byKey(const Key('plugin-skript-vorlagen'))))),
    );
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
