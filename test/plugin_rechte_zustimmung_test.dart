// Tests für Ticket #439 (E42): Neue Zustimmung nur bei geänderten Rechten,
// Übernahme geprüfter Updates mit Hinweis, manuelle Änderungen und
// Ablage-Hinweis beim Wechsel von „ohne Weg zur KI“ auf „mit Weg zur KI“.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/plugin_update.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/archiv.dart';
import 'package:moocp/plugin/pruefsumme.dart';
import 'package:moocp/update/update.dart';
import 'package:moocp/update/update_dialoge.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/echte_ein_ausgabe.dart';

class _GeheimnisseMitLoeschfehler extends SpeicherGeheimnisse {
  bool scheitert = false;

  @override
  Future<void> loeschen(String schluessel) async {
    if (scheitert) throw StateError('Schlüsselbund weg');
    await super.loeschen(schluessel);
  }
}

/// „Lädt“ eine vorbereitete Datei; [vorher] läuft zwischen Klick und
/// Installation.
class _UpdateAusDatei extends Update {
  _UpdateAusDatei(super.protokoll, this.datei, this.vorher) : super(quellen: const ['beispiel-org/beispiel-plugin']);

  final File datei;
  final void Function() vorher;

  @override
  Future<File> herunterladen(NeueVersion neu, void Function(int, int?) fortschritt) async {
    vorher();
    return datei;
  }
}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei({super.plugins}) : super();
  int gespeichert = 0;

  @override
  Future<void> speichern() async => gespeichert++;
}

Map<String, Object?> _manifest({
  String name = 'Beispiel',
  String kurzname = 'beispiel',
  String version = '1.0.0',
  bool werkzeuge = false,
  List<Map<String, Object?>>? zusatzadressen,
  List<Map<String, Object?>>? aktionen,
}) => {
  'name': name,
  'shortName': kurzname,
  'version': version,
  'apiVersion': 3,
  'program': 'start.sh',
  'publisher': 'Test-Autor',
  'tools': werkzeuge,
  'additionalAddresses': ?zusatzadressen,
  'actions': ?aktionen,
};

Directory _pluginAnlegen(
  Directory pluginsDir,
  String ordner,
  Map<String, Object?> manifest, {
  String programmInhalt = '#!/bin/sh\necho v1\n',
}) {
  final d = Directory(p.join(pluginsDir.path, ordner))..createSync(recursive: true);
  File(p.join(d.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest));
  File(p.join(d.path, 'start.sh')).writeAsStringSync(programmInhalt);
  return d;
}

File _archivBauen(
  Directory zielDir,
  String dateiname,
  Map<String, Object?> manifest, {
  String programmInhalt = '#!/bin/sh\necho v2\n',
}) {
  final archiv = Archive()
    ..addFile(ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))))
    ..addFile(ArchiveFile.bytes('start.sh', utf8.encode(programmInhalt))..mode = 0x1ed);
  final bytes = ZipEncoder().encode(archiv);
  final zipDatei = File(p.join(zielDir.path, dateiname))..writeAsBytesSync(bytes);
  final digest = sha256.convert(bytes).toString();
  File('${zipDatei.path}.sha256').writeAsStringSync('$digest  $dateiname\n');
  return zipDatei;
}

/// Wie nach einem geprüften Update: je Plugin-Ordner die installierte
/// Prüfsumme und der Stand davor (die gespeicherte Entscheidung).
Map<String, PluginGepruefteInstallation> _installiert(Plugins plugins) => {
  for (final e in plugins.eintraege)
    e.ordner: PluginGepruefteInstallation(vorher: plugins.zugestimmtePruefsumme(e.ordner), nachher: e.pruefsumme!),
};

/// Protokoll, Stand der Plugins und Reste der Ablage, für die Diagnose, wenn
/// ein Warten nicht zum Ziel kommt.
String Function() _zustand(Protokoll protokoll, Plugins plugins, [PluginAblage? ablage]) => () =>
    'Protokoll=${protokoll.eintraege.map((e) => e.text).toList()}, '
    'eintraege=${plugins.eintraege.map((e) => '${e.ordner}:${plugins.stand(e).zustand}:${e.fehler}').toList()}'
    '${ablage == null ? '' : ', reste=${ablage.restePruefen('beispiel').beschreibung}'}';

/// Wartet, bis die Installation aus der Datei ein Ergebnis zeigt: die
/// Zustimmung oder den Fehlerdialog. Welches, prüft der Test danach; so endet
/// das Warten auch bei einem unerwarteten Ausgang sofort.
Future<void> _bisErgebnis(WidgetTester tester, String Function() diagnose) => bisErfuellt(
  tester,
  () =>
      find.text('Plugin zulassen').evaluate().isNotEmpty ||
      find.text('Plugin nicht installiert').evaluate().isNotEmpty,
  was: 'Zustimmung oder Fehlerdialog nach der Installation',
  diagnose: diagnose,
);

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');

  group('PluginRechte und Vergleich', () {
    PluginRechte aus(Map<String, Object?> m) => PluginRechte.ausBeschreibung(PluginBeschreibung.ausJson(m));

    test('identische Rechte und nur geänderter grund/Titel/Version/nicht-fuerKi-Aktion gelten als unverändert', () {
      final alt = aus(
        _manifest(
          name: 'Alt',
          version: '1.0.0',
          werkzeuge: true,
          zusatzadressen: [
            {'pattern': '/mod/beispiel/bericht.php', 'access': 'lesen', 'reason': 'Alter Grund.'},
          ],
          aktionen: [
            {'id': 'fenster', 'text': 'Alt', 'forAi': true},
            {'id': 'einstellungen', 'text': 'Einstellungen', 'forAi': false},
          ],
        ),
      );
      final neu = aus(
        _manifest(
          name: 'Neu',
          version: '2.0.0',
          werkzeuge: true,
          zusatzadressen: [
            {'pattern': '/mod/beispiel/bericht.php', 'access': 'lesen', 'reason': 'Völlig neuer Grund.'},
          ],
          aktionen: [
            {'id': 'fenster', 'text': 'Neuer Titel', 'forAi': true, 'timeout': 600},
            {'id': 'einstellungen', 'text': 'Optionen', 'forAi': false},
            {'id': 'lokal', 'text': 'Nur Klick', 'forAi': false},
          ],
        ),
      );
      expect(alt.vergleichenMit(neu), PluginRechteVergleich.unveraendert);
    });

    test('neue, geänderte Zusatzadresse (Muster oder Art), werkzeuge oder fuerKi-Aktion gelten als erweitert', () {
      final basis = aus(
        _manifest(
          werkzeuge: false,
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
          ],
          aktionen: [
            {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
            {'id': 'sync', 'text': 'Abgleich', 'forAi': false},
          ],
        ),
      );

      // Neue Zusatzadresse
      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
                {'pattern': '/mod/beispiel/b.php', 'access': 'lesen', 'reason': 'Liest B.'},
              ],
              aktionen: [
                {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.erweitert,
      );

      // Geändertes Muster
      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              zusatzadressen: [
                {'pattern': '/mod/beispiel/neu.php', 'access': 'lesen', 'reason': 'Liest A.'},
              ],
              aktionen: [
                {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.erweitert,
      );

      // Geänderte Art (lesen -> schreiben)
      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'schreiben', 'reason': 'Schreibt A.'},
              ],
              aktionen: [
                {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.erweitert,
      );

      // werkzeuge: false -> true
      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              werkzeuge: true,
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
              ],
              aktionen: [
                {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.erweitert,
      );

      // Aktion bekommt fuerKi: true
      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
              ],
              aktionen: [
                {'id': 'fenster', 'text': 'Öffnen', 'forAi': true},
                {'id': 'sync', 'text': 'Abgleich', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.erweitert,
      );
    });

    test('weniger Rechte (entfernte Zusatzadresse, werkzeuge aus, fuerKi entfernt) gelten als verringert', () {
      final basis = aus(
        _manifest(
          werkzeuge: true,
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
            {'pattern': '/mod/beispiel/b.php', 'access': 'schreiben', 'reason': 'Schreibt B.'},
          ],
          aktionen: [
            {'id': 'abgleich', 'text': 'Abgleich', 'forAi': true},
          ],
        ),
      );

      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              werkzeuge: true,
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
              ],
              aktionen: [
                {'id': 'abgleich', 'text': 'Abgleich', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.verringert,
      );

      expect(
        basis.vergleichenMit(
          aus(
            _manifest(
              werkzeuge: false,
              zusatzadressen: [
                {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
                {'pattern': '/mod/beispiel/b.php', 'access': 'schreiben', 'reason': 'Schreibt B.'},
              ],
              aktionen: [
                {'id': 'abgleich', 'text': 'Abgleich', 'forAi': true},
              ],
            ),
          ),
        ),
        PluginRechteVergleich.verringert,
      );
    });

    test('jeder Wechsel zwischen „mit“ und „ohne Weg zur KI“ gilt als Rechteänderung', () {
      final adressen = [
        {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Liest A.'},
      ];
      final fenster = {'id': 'fenster', 'text': 'Öffnen', 'forAi': true};
      final abgleich = {'id': 'abgleich', 'text': 'Abgleich', 'forAi': true};
      final ohne = aus(_manifest(werkzeuge: false, zusatzadressen: adressen, aktionen: [fenster]));
      final mitWerkzeugen = aus(_manifest(werkzeuge: true, zusatzadressen: adressen, aktionen: [fenster]));
      final mitAktion = aus(_manifest(werkzeuge: false, zusatzadressen: adressen, aktionen: [fenster, abgleich]));

      expect(mitWerkzeugen.vergleichenMit(ohne), PluginRechteVergleich.erweitert);
      expect(mitAktion.vergleichenMit(ohne), PluginRechteVergleich.erweitert);
      expect(ohne.vergleichenMit(mitWerkzeugen), PluginRechteVergleich.erweitert);
      expect(ohne.vergleichenMit(mitAktion), PluginRechteVergleich.erweitert);
    });

    test('PluginEntscheidung speichert Rechte über JSON-Roundtrip in Einstellungen', () {
      final rechte = aus(
        _manifest(
          werkzeuge: true,
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'A'},
          ],
          aktionen: [
            {'id': 'abgleich', 'text': 'Abgleich', 'forAi': true},
          ],
        ),
      );
      final e = Einstellungen(
        plugins: {
          'beispiel': PluginEntscheidung(
            version: '1.0.0',
            pruefsumme: 'abc',
            zugestimmt: true,
            profile: const {'standard'},
            rechte: rechte,
          ),
        },
      );
      final json = jsonDecode(jsonEncode(e.zuJson())) as Map<String, dynamic>;
      final geladen = Einstellungen.aus(json, Einstellungen());
      final geladenRechte = geladen.plugins['beispiel']?.rechte;
      expect(geladenRechte, isNotNull);
      expect(geladenRechte!.vergleichenMit(rechte), PluginRechteVergleich.unveraendert);
    });
  });

  group('Geprüftes Update vs. manuelle Änderung', () {
    late Directory wurzel;
    late Directory pluginsDir;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_rechte_update_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
    });

    tearDown(() => ordnerLoeschen(wurzel));

    test('Update ohne geänderte Rechte (auch mit geändertem grund) übernimmt ohne neue Zustimmung', () async {
      _pluginAnlegen(
        pluginsDir,
        'beispiel',
        _manifest(
          version: '1.0.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Alter Grund.'},
          ],
        ),
      );
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      // Simuliert ein geprüftes Update auf Version 1.1.0 mit neuem Programm und geändertem grund.
      _pluginAnlegen(
        pluginsDir,
        'beispiel',
        _manifest(
          version: '1.1.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Geänderter Grund.'},
          ],
        ),
        programmInhalt: '#!/bin/sh\necho v1.1\n',
      );
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final hinweise = await pluginUpdatesUebernehmen(neu, _installiert(neu));

      expect(hinweise, hasLength(1));
      expect(hinweise.single.uebernahme, PluginUpdateUebernahme.unveraendert);
      expect(hinweise.single.text, contains('1.1.0'));
      expect(hinweise.single.text, contains('gleich geblieben'));
      expect(neu.offene, isEmpty);
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.zugestimmt);
      expect(neu.stand(neu.eintraege.single).profile, const {'p1'});
    });

    test('Update mit weniger Rechten braucht keine neue Zustimmung, merkt sich aber die geringeren Rechte', () async {
      _pluginAnlegen(
        pluginsDir,
        'beispiel',
        _manifest(
          version: '1.0.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'A'},
            {'pattern': '/mod/beispiel/b.php', 'access': 'schreiben', 'reason': 'B'},
          ],
        ),
      );
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      // Version 1.1.0 entfernt b.php
      _pluginAnlegen(
        pluginsDir,
        'beispiel',
        _manifest(
          version: '1.1.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'A'},
          ],
        ),
      );
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final hinweise = await pluginUpdatesUebernehmen(neu, _installiert(neu));
      expect(hinweise, hasLength(1));
      expect(hinweise.single.uebernahme, PluginUpdateUebernahme.verringert);
      expect(hinweise.single.text, contains('weniger Rechte'));
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.zugestimmt);

      // Version 1.2.0 fügt b.php wieder hinzu -> jetzt neue Zustimmung nötig!
      _pluginAnlegen(
        pluginsDir,
        'beispiel',
        _manifest(
          version: '1.2.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'A'},
            {'pattern': '/mod/beispiel/b.php', 'access': 'schreiben', 'reason': 'B'},
          ],
        ),
      );
      final v12 = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final hinweise2 = await pluginUpdatesUebernehmen(v12, _installiert(v12));
      expect(hinweise2, isEmpty);
      expect(v12.stand(v12.eintraege.single).zustand, PluginZustand.offen);
    });

    test('alte Zustimmung ohne gespeicherte Rechte erfordert bei Update eine neue Zustimmung', () async {
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.0.0'));
      final einstellungen = _EinstellungenOhneDatei(
        plugins: const {
          'beispiel': PluginEntscheidung(
            version: '1.0.0',
            pruefsumme: 'alt',
            zugestimmt: true,
            profile: {'p1'},
          ),
        },
      );
      final protokoll = Protokoll();
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.1.0'));
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final hinweise = await pluginUpdatesUebernehmen(neu, _installiert(neu));
      expect(hinweise, isEmpty);
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.offen);
    });

    test('andere Dateien als die des geprüften Archivs: keine Übernahme', () async {
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.1.0'));
      final installiert = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final geprueft = _installiert(installiert);

      // Nach dem Einsetzen, vor dem Neuladen ausgetauscht.
      File(p.join(pluginsDir.path, 'beispiel', 'start.sh')).writeAsStringSync('#!/bin/sh\necho fremd\n');
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      expect(await pluginUpdatesUebernehmen(neu, geprueft), isEmpty);
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.offen);
    });

    test('war der Stand vor dem Update nicht zugestimmt, wird neu gefragt', () async {
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      File(p.join(pluginsDir.path, 'beispiel', 'start.sh')).writeAsStringSync('#!/bin/sh\necho von Hand\n');
      final vorher = (await Plugins.laden(einstellungen, protokoll, pluginsDir)).eintraege.single.pruefsumme;

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.1.0'));
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final e = neu.eintraege.single;
      expect(
        await neu.geprueftesUpdateUebernehmen(e, PluginGepruefteInstallation(vorher: vorher, nachher: e.pruefsumme!)),
        PluginUpdateUebernahme.neueZustimmungNoetig,
      );
      expect(neu.stand(e).zustand, PluginZustand.offen);
    });

    test('geänderte Update-Quellen verlangen eine neue Zustimmung', () async {
      Map<String, Object?> mit(String version, List<String> quellen) =>
          {..._manifest(version: version), 'updateSources': quellen};
      _pluginAnlegen(pluginsDir, 'beispiel', mit('1.0.0', ['beispiel-org/a']));
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      _pluginAnlegen(pluginsDir, 'beispiel', mit('1.1.0', ['beispiel-org/a']));
      final gleich = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      expect(await pluginUpdatesUebernehmen(gleich, _installiert(gleich)), hasLength(1));

      _pluginAnlegen(pluginsDir, 'beispiel', mit('1.2.0', ['fremd-org/a']));
      final umgebogen = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      expect(await pluginUpdatesUebernehmen(umgebogen, _installiert(umgebogen)), isEmpty);
      expect(umgebogen.stand(umgebogen.eintraege.single).zustand, PluginZustand.offen);
    });

    test('von Hand ausgetauschte Dateien ohne geprüftes Update bleiben offen (neue Zustimmung)', () async {
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.0.0'));
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: const {'p1'});

      // Datei von Hand austauschen (Rechte unverändert)
      File(p.join(pluginsDir.path, 'beispiel', 'start.sh')).writeAsStringSync('#!/bin/sh\necho manipuliert\n');
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.offen);
      expect(neu.offene, hasLength(1));
    });
  });

  group('PluginsBereich: „Plugin aus Datei installieren“', () {
    late Directory wurzel;
    late Directory pluginsDir;
    late Directory downloadsDir;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_rechte_datei_ui_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      downloadsDir = Directory(p.join(wurzel.path, 'downloads'))..createSync();
    });

    tearDown(() => ordnerLoeschen(wurzel));

    testWidgets('Archiv aus Datei fragt auch ohne Rechteänderung neu um Zustimmung', (tester) async {
      _pluginAnlegen(
        pluginsDir,
        'dateiplg',
        _manifest(
          name: 'Datei-Plugin',
          kurzname: 'dateiplg',
          version: '1.0.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Alt'},
          ],
        ),
      );
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = (await tester.runAsync(() async {
        final p = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await p.entscheiden(p.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        return p;
      }))!;

      final zip = _archivBauen(
        downloadsDir,
        'dateiplg_linux_x64_1.1.0.moocp',
        _manifest(
          name: 'Datei-Plugin',
          kurzname: 'dateiplg',
          version: '1.1.0',
          zusatzadressen: [
            {'pattern': '/mod/beispiel/a.php', 'access': 'lesen', 'reason': 'Neu begründet'},
          ],
        ),
      );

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
      final zustand = _zustand(protokoll, plugins);
      await _bisErgebnis(tester, zustand);

      expect(find.text('Plugin zulassen'), findsOneWidget, reason: zustand());
      expect(find.byKey(const Key('plugin-update-hinweis')), findsNothing);
      expect(plugins.stand(plugins.eintraege.single).zustand, PluginZustand.offen);
    });

    testWidgets('Update aus Archiv mit neuen Rechten öffnet Zustimmungsdialog', (tester) async {
      _pluginAnlegen(
        pluginsDir,
        'dateiplg',
        _manifest(name: 'Datei-Plugin', kurzname: 'dateiplg', version: '1.0.0', werkzeuge: false),
      );
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final plugins = (await tester.runAsync(() async {
        final p = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await p.entscheiden(p.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        return p;
      }))!;

      final zip = _archivBauen(
        downloadsDir,
        'dateiplg_linux_x64_2.0.0.moocp',
        _manifest(name: 'Datei-Plugin', kurzname: 'dateiplg', version: '2.0.0', werkzeuge: true),
      );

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
      final zustand = _zustand(protokoll, plugins);
      await _bisErgebnis(tester, zustand);
      expect(find.text('Plugin zulassen'), findsOneWidget, reason: zustand());
      expect(find.byKey(const Key('plugin-update-hinweis')), findsNothing);
    });
  });

  group('PluginPruefDialogeUi.angebot', () {
    late Directory wurzel;
    late Directory pluginsDir;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_rechte_angebot_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
    });

    tearDown(() => ordnerLoeschen(wurzel));

    Future<Future<PluginGepruefteInstallation?> Function()> anbieten(
      WidgetTester tester,
      PluginEintrag eintrag,
      Update update,
      String version,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const Scaffold();
            },
          ),
        ),
      );
      final dialoge = PluginPruefDialogeUi(
        context,
        einstellungen: _EinstellungenOhneDatei(),
        protokoll: Protokoll(),
        eigene: '1.0.0',
        pluginsOrdner: pluginsDir,
      );
      final neu = NeueVersion(
        version: version,
        datei: Uri.parse('https://github.com/beispiel-org/beispiel-plugin/releases/download/v$version/a.zip'),
        dateiname: 'a.zip',
      );
      return () => dialoge.angebot(PluginUpdatePruefung(eintrag, update, neu: neu));
    }

    testWidgets('liefert die Prüfsumme unmittelbar vor der Installation und die des Archivs', (tester) async {
      final ziel = aktuellesPluginSystem()!;
      final eintrag = (await tester.runAsync(() => pluginsFinden(pluginsDir)))!.single;
      final zip = _archivBauen(
        wurzel,
        pluginArchivName('beispiel', ziel.system, ziel.arch, '1.1.0'),
        _manifest(version: '1.1.0'),
      );
      String? unmittelbarVorher;
      final update = _UpdateAusDatei(Protokoll(), zip, () {
        // Ändert den Ordner nach dem Laden des Eintrags: Die Prüfsumme des
        // Eintrags ist damit nicht die vor der Installation.
        File(p.join(eintrag.pfad, 'start.sh')).writeAsStringSync('#!/bin/sh\necho dazwischen\n');
      });
      final starten = await anbieten(tester, eintrag, update, '1.1.0');
      unmittelbarVorher = await tester.runAsync(() async {
        final kopie = _pluginAnlegen(wurzel, 'kopie', _manifest(), programmInhalt: '#!/bin/sh\necho dazwischen\n');
        return (await pluginPruefsummeUndVerknuepfungen(kopie)).summe;
      });

      PluginGepruefteInstallation? ergebnis;
      var fertig = false;
      unawaited(starten().then((e) {
        ergebnis = e;
        fertig = true;
      }));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Herunterladen und installieren'));
      await bisErfuellt(tester, () => fertig, was: 'Angebot fertig nach der Installation');

      expect(fertig, isTrue);
      final installiert = await tester.runAsync(() => pluginPruefsummeUndVerknuepfungen(Directory(eintrag.pfad)));
      expect(ergebnis, isNotNull);
      expect(ergebnis!.vorher, unmittelbarVorher);
      expect(ergebnis!.vorher, isNot(eintrag.pruefsumme));
      expect(ergebnis!.nachher, installiert!.summe);
      expect(ergebnis!.nachher, isNot(ergebnis!.vorher));
    }, skip: aktuellesPluginSystem() == null);

    testWidgets('„Jetzt nicht“ liefert null und installiert nichts', (tester) async {
      final eintrag = (await tester.runAsync(() => pluginsFinden(pluginsDir)))!.single;
      final update = _UpdateAusDatei(Protokoll(), File(p.join(wurzel.path, 'nie.zip')), () => fail('nicht laden'));
      final starten = await anbieten(tester, eintrag, update, '1.1.0');

      PluginGepruefteInstallation? ergebnis;
      var fertig = false;
      unawaited(starten().then((e) {
        ergebnis = e;
        fertig = true;
      }));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();

      expect(fertig, isTrue);
      expect(ergebnis, isNull);
    });

    testWidgets('Abbruch beim Laden liefert null', (tester) async {
      final eintrag = (await tester.runAsync(() => pluginsFinden(pluginsDir)))!.single;
      final update = _UpdateAusDatei(Protokoll(), File(p.join(wurzel.path, 'nie.zip')), () => throw UpdateAbgebrochen());
      final starten = await anbieten(tester, eintrag, update, '1.1.0');

      PluginGepruefteInstallation? ergebnis;
      var fertig = false;
      unawaited(starten().then((e) {
        ergebnis = e;
        fertig = true;
      }));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Herunterladen und installieren'));
      await tester.pumpAndSettle();

      expect(fertig, isTrue);
      expect(ergebnis, isNull);
    });
  });

  group('Wechsel ohne Weg zur KI -> werkzeuge: true mit vorhandener Ablage', () {
    late Directory wurzel;
    late Directory pluginsDir;
    late PluginAblage ablage;
    late _GeheimnisseMitLoeschfehler geheimnisse;

    setUp(() {
      geheimnisse = _GeheimnisseMitLoeschfehler();
      wurzel = Directory.systemTemp.createTempSync('moocp_rechte_ablage_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      ablage = PluginAblage(
        datenWurzel: p.join(wurzel.path, 'plugin-daten'),
        einstellungenWurzel: p.join(wurzel.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
    });

    tearDown(() => ordnerLoeschen(wurzel));

    Future<void> ablageFuellen(String kurzname) async {
      final datenOrdner = await ablage.datenordner(kurzname);
      File(p.join(datenOrdner, 'notiz.txt')).writeAsStringSync('daten');
      await ablage.einstellungenSetzen(kurzname, {'a': 1});
      await ablage.geheimnisSetzen(kurzname, 'token', 'geheim-wert-12345');
    }

    testWidgets('Zustimmung weist auf Ablage hin (Vorgabe aus) und löscht sie auf Wunsch', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.0.0', werkzeuge: false));
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final neu = (await tester.runAsync(() async {
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        await ablageFuellen('beispiel');
        _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '2.0.0', werkzeuge: true));
        return Plugins.laden(einstellungen, protokoll, pluginsDir);
      }))!;
      expect(ablage.restePruefen('beispiel').hatWelche, isTrue);
      expect(neu.wechseltAufWegZurKi(neu.eintraege.single), isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => pluginSchritt(
                  context,
                  plugins: neu,
                  profile: [profil],
                  ablage: ablage,
                  protokoll: protokoll,
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      // Hinweis auf vorhandene Ablage sichtbar, Kontrollkästchen standardmäßig aus
      final checkboxFinder = find.byKey(const Key('plugin-zustimmung-ablage-loeschen'));
      expect(checkboxFinder, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(checkboxFinder).value, isFalse);
      expect(find.textContaining('Datenordner, Einstellungen und Geheimnisse'), findsWidgets);

      // Haken setzen und zustimmen
      await tester.tap(checkboxFinder);
      await tester.pump();
      expect(tester.widget<CheckboxListTile>(checkboxFinder).value, isTrue);

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(
        tester,
        () =>
            neu.stand(neu.eintraege.single).zustand == PluginZustand.zugestimmt &&
            !ablage.restePruefen('beispiel').hatWelche,
        was: 'Zustimmung festgehalten und Ablage gelöscht',
        diagnose: _zustand(protokoll, neu, ablage),
      );

      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.zugestimmt);
      expect(ablage.restePruefen('beispiel').hatWelche, isFalse);
    });

    test('ablehnen, später zustimmen: der Ablage-Hinweis erscheint weiterhin', () async {
      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final alt = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await alt.entscheiden(alt.eintraege.single, zugestimmt: true, profile: {profil.kennung});

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '2.0.0', werkzeuge: true));
      final neu = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final e = neu.eintraege.single;
      expect(neu.wechseltAufWegZurKi(e), isTrue);
      await neu.entscheiden(e, zugestimmt: false);
      expect(neu.wechseltAufWegZurKi(e), isTrue);
      await neu.entscheiden(e, zugestimmt: false);
      expect(neu.wechseltAufWegZurKi(e), isTrue);
      await neu.entscheiden(e, zugestimmt: true, profile: {profil.kennung});
      expect(neu.wechseltAufWegZurKi(e), isFalse);
    });

    testWidgets('scheitert die Zustimmung, bleibt die Ablage trotz Haken erhalten', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final neu = (await tester.runAsync(() async {
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        await ablageFuellen('beispiel');
        _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '2.0.0', werkzeuge: true));
        return Plugins.laden(einstellungen, protokoll, pluginsDir);
      }))!;
      var fertig = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  await pluginSchritt(context, plugins: neu, profile: [profil], ablage: ablage, protokoll: protokoll);
                  fertig = true;
                },
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-zustimmung-ablage-loeschen')));
      // Nach dem Laden ausgetauscht: entscheiden() lehnt die Zustimmung ab.
      File(p.join(pluginsDir.path, 'beispiel', 'start.sh')).writeAsStringSync('#!/bin/sh\necho fremd\n');
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(tester, () => fertig, was: 'Plugin-Schritt beendet', diagnose: _zustand(protokoll, neu, ablage));

      expect(fertig, isTrue);
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.offen);
      expect(ablage.restePruefen('beispiel').hatWelche, isTrue);
    });

    testWidgets('scheitert das Löschen, bleibt das Plugin aus und der Hinweis kommt wieder', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest());
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final neu = (await tester.runAsync(() async {
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        await ablageFuellen('beispiel');
        _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '2.0.0', werkzeuge: true));
        return Plugins.laden(einstellungen, protokoll, pluginsDir);
      }))!;
      final davor = einstellungen.plugins['beispiel'];
      var gemeldet = 0;
      neu.beiAenderung(() => gemeldet++);
      geheimnisse.scheitert = true;

      var fertig = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  fertig = false;
                  await pluginSchritt(context, plugins: neu, profile: [profil], ablage: ablage, protokoll: protokoll);
                  fertig = true;
                },
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      final haken = find.byKey(const Key('plugin-zustimmung-ablage-loeschen'));
      final meldung = find.text('Die Ablage ließ sich nicht löschen; das Plugin bleibt aus. Bitte erneut versuchen.');
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      await tester.tap(haken);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      // Gelingt das Löschen unerwartet doch, endet der Schritt ohne Meldung;
      // dann endet auch das Warten sofort, und das expect danach scheitert.
      final zustand = _zustand(protokoll, neu, ablage);
      await bisErfuellt(
        tester,
        () => meldung.evaluate().isNotEmpty || fertig,
        was: 'Meldung zum gescheiterten Löschen oder Ende des Plugin-Schritts',
        diagnose: zustand,
      );

      expect(meldung, findsOneWidget, reason: zustand());
      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.offen);
      expect(neu.aktivIn(profil.kennung), isEmpty);
      expect(identical(einstellungen.plugins['beispiel'], davor), isTrue);
      expect(gemeldet, 0, reason: 'die Zustimmung galt zu keinem Zeitpunkt');
      final reste = ablage.restePruefen('beispiel');
      expect(reste.datenordner && reste.einstellungen && reste.geheimnisse, isTrue);

      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await bisErfuellt(tester, () => fertig, was: 'Plugin-Schritt beendet', diagnose: zustand);

      // Nächster Versuch: derselbe Hinweis, und diesmal gelingt das Löschen.
      geheimnisse.scheitert = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(haken, findsOneWidget);
      await tester.tap(haken);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(tester, () => fertig, was: 'Plugin-Schritt beendet', diagnose: zustand);

      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.zugestimmt);
      expect(ablage.restePruefen('beispiel').hatWelche, isFalse);
    });

    testWidgets('ohne Haken bleibt die Ablage beim Zustimmen erhalten', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '1.0.0', werkzeuge: false));
      final einstellungen = _EinstellungenOhneDatei();
      final protokoll = Protokoll();
      final neu = (await tester.runAsync(() async {
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
        await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
        await ablageFuellen('beispiel');
        _pluginAnlegen(pluginsDir, 'beispiel', _manifest(version: '2.0.0', werkzeuge: true));
        return Plugins.laden(einstellungen, protokoll, pluginsDir);
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => pluginSchritt(
                  context,
                  plugins: neu,
                  profile: [profil],
                  ablage: ablage,
                  protokoll: protokoll,
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(
        tester,
        () => neu.stand(neu.eintraege.single).zustand == PluginZustand.zugestimmt,
        was: 'Zustimmung festgehalten',
        diagnose: _zustand(protokoll, neu, ablage),
      );

      expect(neu.stand(neu.eintraege.single).zustand, PluginZustand.zugestimmt);
      expect(ablage.restePruefen('beispiel').hatWelche, isTrue);
    });
  });
}
