// Saving the settings file: written whole through a temporary file and
// renamed over the target, so a crash cannot leave broken JSON behind.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/profil.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('moocp_speichern_');
    file = File(p.join(dir.path, 'einstellungen.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('saving leaves the new content and no temporary file', () async {
    final settings = Einstellungen(moodleAdresse: 'https://moodle.schule.example');
    await settings.speichernNach(file);
    expect(
      (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['moodleAdresse'],
      'https://moodle.schule.example',
    );
    expect(dir.listSync().map((e) => p.basename(e.path)), ['einstellungen.json']);
  });

  test('an existing file is replaced', () async {
    file.writeAsStringSync('{"moodleAdresse": "https://alt.schule.example", "unfug": "x" ' * 50);
    final settings = Einstellungen(moodleAdresse: 'https://neu.schule.example');
    await settings.speichernNach(file);
    expect(
      (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['moodleAdresse'],
      'https://neu.schule.example',
    );
    expect(dir.listSync(), hasLength(1));
  });

  test('a temporary file left over from a crash does not disturb loading or the next save', () async {
    final settings = Einstellungen(moodleAdresse: 'https://moodle.schule.example');
    await settings.speichernNach(file);
    File('${file.path}.tmp').writeAsStringSync('{"moodleAdresse": "kaputt');
    final loaded = await Einstellungen.laden(datei: file);
    expect(loaded.moodleAdresse, 'https://moodle.schule.example');
    await loaded.speichernNach(file);
    expect(dir.listSync().map((e) => p.basename(e.path)), ['einstellungen.json']);
  });

  test('a failed save removes the temporary file, keeps the old file and reports the error', () async {
    final settings = Einstellungen(moodleAdresse: 'https://moodle.schule.example');
    await settings.speichernNach(file);
    final before = file.readAsStringSync();
    // A directory as the target: the rename cannot replace it.
    final target = File(p.join(dir.path, 'ordner'))..createSync();
    target.deleteSync();
    Directory(target.path).createSync();
    File(p.join(target.path, 'x')).writeAsStringSync('x');
    await expectLater(settings.speichernNach(target), throwsA(isA<FileSystemException>()));
    expect(File('${target.path}.tmp').existsSync(), isFalse);
    expect(file.readAsStringSync(), before);
  });

  group('print preparation notices seen (E44)', () {
    Profil second() => Profil(
        kennung: 'zweites', name: 'Zweite Instanz', adresse: 'https://zwei.schule.example', port: 4801, mcpName: 'moocp-zwei');

    test('survive a save and load, sorted', () async {
      final settings = Einstellungen(
        moodleAdresse: 'https://moodle.schule.example',
        druckaufbereitungGesehen: {'standard|outdated|s0|c0|e1', 'standard|newer|s2|c2|e1'},
      );
      await settings.speichernNach(file);
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(json['druckaufbereitungGesehen'], ['standard|newer|s2|c2|e1', 'standard|outdated|s0|c0|e1']);
      final loaded = await Einstellungen.laden(datei: file);
      expect(loaded.druckaufbereitungGesehen, {'standard|outdated|s0|c0|e1', 'standard|newer|s2|c2|e1'});
    });

    test('an old file without the field loads an empty set and writes none', () async {
      file.writeAsStringSync('{"moodleAdresse": "https://moodle.schule.example"}');
      final loaded = await Einstellungen.laden(datei: file);
      expect(loaded.druckaufbereitungGesehen, isEmpty);
      await loaded.speichernNach(file);
      expect((jsonDecode(file.readAsStringSync()) as Map).containsKey('druckaufbereitungGesehen'), isFalse);
    });

    test('entries of profiles that no longer exist are dropped on saving', () async {
      final settings = Einstellungen(
        profile: [Profil.migriert('https://moodle.schule.example'), second()],
        druckaufbereitungGesehen: {'standard|current|s1|c1|e1', 'zweites|outdated|s0|c0|e1', 'weg|outdated|s0|c0|e1'},
      );
      await settings.speichernNach(file);
      final loaded = await Einstellungen.laden(datei: file);
      expect(loaded.druckaufbereitungGesehen, {'standard|current|s1|c1|e1', 'zweites|outdated|s0|c0|e1'});
    });

    test('the field is not kept as an unknown field', () async {
      final settings = Einstellungen(
        moodleAdresse: 'https://moodle.schule.example',
        druckaufbereitungGesehen: {'standard|outdated|s0|c0|e1'},
      );
      await settings.speichernNach(file);
      final loaded = await Einstellungen.laden(datei: file);
      loaded.druckaufbereitungGesehen = {};
      await loaded.speichernNach(file);
      expect((jsonDecode(file.readAsStringSync()) as Map).containsKey('druckaufbereitungGesehen'), isFalse);
    });
  });
}
