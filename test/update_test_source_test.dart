// The folder that replaces GitHub for the marketplace and plugin updates in
// test mode (lib/update/test_source.dart, docs/agents/testing.md): when it takes
// effect, and that list, release query and archive come from it.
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
import 'package:moocp/update/update.dart';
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

  void write(String repository, String name, List<int> content) =>
      (File(p.join(ordner.path, 'github', repository, name))..createSync(recursive: true)).writeAsBytesSync(content);

  // Returns the archive it wrote: building it again can give other bytes, since
  // a zip carries the time of its making.
  List<int> release(String version) {
    final b = beispielBeschreibung(version: version);
    final archiv = pluginArchivBytes(b);
    final name = 'beispiel_$version.moocp';
    write(repo, 'plugin.json', utf8.encode(jsonEncode(b)));
    write(repo, name, archiv);
    write(repo, '$name.sha256', utf8.encode('${sha256.convert(archiv)}  $name\n'));
    return archiv;
  }

  void useFolder({bool instance = true}) => umgebungFuerOrte = {
        ...?orte,
        'MOOCP_TEST_GITHUB': p.join(ordner.path, 'github'),
        if (instance) instanzVariable: 'test',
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
    write(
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

  test('list, release query and archive come from the folder, nothing from the network', () async {
    useFolder();
    final m = markt();
    await m.laden();
    expect(m.angebote.single.version, '1.0.0');

    final released = release('1.1.0');
    final update = pluginUpdate(
      PluginBeschreibung.ausJson(beispielBeschreibung()),
      protokoll,
      system: 'linux',
      arch: 'x64',
    );
    final neu = await update.pruefen('1.0.0');
    expect(neu?.version, '1.1.0');
    final archiv = await update.herunterladen(neu!, (_, _) {});
    expect(await archiv.readAsBytes(), released);
    archiv.parent.deleteSync(recursive: true);
    expect(github.gefragt, isEmpty);
    expect(protokoll.eintraege.map((e) => e.text), contains(contains('Testordner statt GitHub')));
  });

  // The settings start loading while they are being built: an entry in the
  // protocol at that moment would rebuild the window during its own build.
  test('like GitHub, the folder does not answer before the caller has returned', () async {
    useFolder();
    final loading = markt().laden();
    expect(protokoll.eintraege, isEmpty);
    await loading;
    expect(protokoll.eintraege, isNotEmpty);
  });

  test("moocp's own update ignores the folder", () async {
    useFolder();
    await expectLater(Update(protokoll).pruefen('1.0.0'), throwsA(isA<UpdateAdressenWeg>()));
    expect(github.gefragt, isNotEmpty);
  });

  for (final (situation, testMode, instance) in [
    ('without test mode', false, true),
    ('in the normal instance', true, false),
  ]) {
    test('$situation the variable has no effect', () async {
      useFolder(instance: instance);
      testbetriebFuerTestsSetzen(testMode);
      await markt().laden();
      expect(github.gefragt, isNotEmpty);
    });
  }
}
