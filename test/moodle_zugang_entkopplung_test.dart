// Structural boundaries of MoodleZugang (#710):
// - moodle_antwort.dart is a pure leaf module without MoodleZugang or Flutter.
// - Leaf modules (netzsperre, sso_anmeldung, lernsituation_pruefung) do not
//   import moodle_zugang.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

List<String> _directives(String path) =>
    [for (final m in _importRe.allMatches(File(path).readAsStringSync())) m.group(1)!];

/// Die Verweise einer Datei und, wo sie ein Ordner gleichen Namens ergänzt
/// (`ordner_aendern.dart` und `ordner_aendern/`), die der Dateien darin.
List<String> _familie(String path) {
  final ordner = Directory(path.replaceAll(RegExp(r'\.dart$'), ''));
  return [
    ..._directives(path),
    if (ordner.existsSync())
      for (final d in ordner.listSync(recursive: true).whereType<File>())
        if (d.path.endsWith('.dart')) ..._directives(d.path),
  ];
}

void main() {
  test('moodle_antwort.dart is a pure leaf without MoodleZugang or Flutter', () {
    final file = File('lib/moodle/moodle_antwort.dart');
    expect(file.existsSync(), isTrue);
    final directives = _familie(file.path);
    expect(directives, isNot(anyElement(contains('moodle_zugang.dart'))));
    expect(directives, isNot(anyElement(startsWith('package:flutter/'))));
  });

  test('leaf modules import moodle_antwort.dart instead of moodle_zugang.dart', () {
    for (final path in [
      'lib/moodle/netzsperre.dart',
      'lib/moodle/sso_anmeldung.dart',
      'lib/moodle/lernsituation_pruefung.dart',
    ]) {
      final directives = _familie(path);
      expect(directives, isNot(anyElement(contains('moodle_zugang.dart'))), reason: path);
    }
  });

  test('moodle_zugang.dart has no Flutter UI, print_preparation, or client page dependencies', () {
    final directives = _familie('lib/moodle/moodle_zugang.dart');
    expect(directives, isNot(anyElement(startsWith('package:flutter/'))));
    expect(directives, isNot(anyElement(contains('print_preparation'))));
    expect(directives, isNot(anyElement(contains('course_badge_pages.dart'))));
    expect(directives, isNot(anyElement(contains('gruppenueberschreibung_liste.dart'))));
    expect(directives, isNot(anyElement(contains('formular_lesen.dart'))));
  });
}
