// Structural boundaries of MoodleZugang (#710):
// - moodle_antwort.dart is a pure leaf module without MoodleZugang or Flutter.
// - Leaf modules (netzsperre, sso_anmeldung, lernsituation_pruefung) do not
//   import moodle_zugang.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

List<String> _directives(String path) =>
    [for (final m in _importRe.allMatches(File(path).readAsStringSync())) m.group(1)!];

void main() {
  test('moodle_antwort.dart is a pure leaf without MoodleZugang or Flutter', () {
    final file = File('lib/moodle/moodle_antwort.dart');
    expect(file.existsSync(), isTrue);
    final directives = _directives(file.path);
    expect(directives, isNot(anyElement(contains('moodle_zugang.dart'))));
    expect(directives, isNot(anyElement(startsWith('package:flutter/'))));
  });

  test('leaf modules import moodle_antwort.dart instead of moodle_zugang.dart', () {
    for (final path in [
      'lib/moodle/netzsperre.dart',
      'lib/moodle/sso_anmeldung.dart',
      'lib/moodle/lernsituation_pruefung.dart',
    ]) {
      final directives = _directives(path);
      expect(directives, isNot(anyElement(contains('moodle_zugang.dart'))), reason: path);
    }
  });

  test('moodle_zugang.dart has no Flutter UI or print_preparation dependency', () {
    final directives = _directives('lib/moodle/moodle_zugang.dart');
    expect(directives, isNot(anyElement(startsWith('package:flutter/'))));
    expect(directives, isNot(anyElement(contains('print_preparation'))));
  });

  test('course badges and group overrides live in their own client modules', () {
    final badges = File('lib/moodle/course_badge_client.dart');
    final overrides = File('lib/moodle/gruppenueberschreibung_client.dart');
    expect(badges.existsSync(), isTrue);
    expect(overrides.existsSync(), isTrue);
    expect(badges.readAsStringSync(), contains('CourseBadge._('));
    expect(overrides.readAsStringSync(), contains('Gruppenueberschreibung._('));

    final zugang = File('lib/moodle/moodle_zugang.dart').readAsStringSync();
    expect(zugang, isNot(contains('class CourseBadge')));
    expect(zugang, isNot(contains('class Gruppenueberschreibung')));

    final directives = _directives('lib/moodle/moodle_zugang.dart');
    expect(directives, isNot(anyElement(contains('course_badge_pages.dart'))));
    expect(directives, isNot(anyElement(contains('gruppenueberschreibung_liste.dart'))));
    expect(directives, isNot(anyElement(contains('formular_lesen.dart'))));
  });
}
