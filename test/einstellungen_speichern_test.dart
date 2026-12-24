// Saving the settings file: written whole through a temporary file and
// renamed over the target, so a crash cannot leave broken JSON behind.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('moocp_speichern_');
    file = File(p.join(dir.path, 'einstellungen.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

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

    test('an old file without the field loads an empty set and writes none', () async {
      file.writeAsStringSync('{"moodleAdresse": "https://moodle.schule.example"}');
      final loaded = await Einstellungen.laden(datei: file);
      expect(loaded.printPreparationNoticesSeen, isEmpty);
      await loaded.speichernNach(file);
      expect((jsonDecode(file.readAsStringSync()) as Map).containsKey('printPreparationNoticesSeen'), isFalse);
    });
  });
}
