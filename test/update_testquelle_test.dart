// Der Ordner, der im Testbetrieb GitHub für Marketplace und Plugin-Updates
// ersetzt (lib/update/testquelle.dart, docs/agents/testing.md): wann er wirkt
// und dass Liste, Release-Abfrage und Archiv aus ihm kommen.
@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/marketplace/marketplace.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/plugin_update.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';
import 'package:moocp/update/updateliste.dart';
import 'package:path/path.dart' as p;

import 'hilfen/github_doppel.dart';

void main() {
  const repo = 'beispiel-org/moocp-beispiel';
  late Directory ordner;
  late HttpOverrides? vorher;
  late Map<String, String>? orte;
  late GitHubDoppel github;
  late Protokoll protokoll;

  void datei(String herkunft, String name, List<int> inhalt) =>
      (File(p.join(ordner.path, 'github', herkunft, name))..createSync(recursive: true)).writeAsBytesSync(inhalt);

  void release(String version) {
    final b = beispielBeschreibung(version: version);
    final archiv = pluginArchivBytes(b);
    final name = 'beispiel_$version.moocp';
    datei(repo, 'plugin.json', utf8.encode(jsonEncode(b)));
    datei(repo, name, archiv);
    datei(repo, '$name.sha256', utf8.encode('${sha256.convert(archiv)}  $name\n'));
  }

  void umgebung({bool instanz = true}) => umgebungFuerOrte = {
        ...?orte,
        'MOOCP_TEST_GITHUB': p.join(ordner.path, 'github'),
        if (instanz) instanzVariable: 'test',
      };

  Marketplace markt() => Marketplace(
        protokoll,
        zwischenspeicher: File(p.join(ordner.path, 'marketplace-liste.json')),
        system: 'linux',
        arch: 'x64',
      );

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('moocp_testquelle_');
    orte = umgebungFuerOrte;
    vorher = HttpOverrides.current;
    github = GitHubDoppel();
    HttpOverrides.global = github;
    protokoll = Protokoll();
    datei(
      marketplaceHerkunft,
      marketplaceListenDatei,
      utf8.encode(jsonEncode({
        'format': 1,
        'plugins': [
          {'shortName': 'beispiel', 'repository': repo},
        ],
      })),
    );
    release('1.0.0');
  });
  tearDown(() {
    HttpOverrides.global = vorher;
    umgebungFuerOrte = orte;
    testbetriebFuerTestsSetzen(true);
    ordner.deleteSync(recursive: true);
  });

  test('Liste, Release-Abfrage und Archiv kommen aus dem Ordner, nichts aus dem Netz', () async {
    umgebung();
    final m = markt();
    await m.laden();
    expect(m.angebote.single.version, '1.0.0');

    release('1.1.0');
    final update = pluginUpdate(
      PluginBeschreibung.ausJson(beispielBeschreibung()),
      protokoll,
      system: 'linux',
      arch: 'x64',
    );
    final neu = await update.pruefen('1.0.0');
    expect(neu?.version, '1.1.0');
    final archiv = await update.herunterladen(neu!, (_, _) {});
    expect(await archiv.readAsBytes(), pluginArchivBytes(beispielBeschreibung(version: '1.1.0')));
    archiv.parent.deleteSync(recursive: true);
    expect(github.gefragt, isEmpty);
    expect(protokoll.eintraege.map((e) => e.text), contains(contains('Testordner statt GitHub')));
  });

  for (final (wann, betrieb, instanz) in [
    ('ohne Testbetrieb', false, true),
    ('in der normalen Instanz', true, false),
  ]) {
    test('$wann wirkt die Variable nicht', () async {
      umgebung(instanz: instanz);
      testbetriebFuerTestsSetzen(betrieb);
      await markt().laden();
      expect(github.gefragt, isNotEmpty);
    });
  }
}
