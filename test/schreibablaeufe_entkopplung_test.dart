// Structural boundaries for the three write workflows above FormularTransport (#713):
// - formular_schreiben.dart is removed completely.
// - aktivitaet_anlegen.dart, ordner_aendern.dart, and schutzdienst_uebergabe.dart sit cleanly
//   above formular_transport.dart.
// - buch.dart, aktivitaet_anlegen.dart, and ordner_aendern.dart share schutzdienst_uebergabe.dart
//   without duplication.
// - Zero import cycles across the write workflows, formular_transport, formular_lesen,
//   formular_kontrolle, kurs, kurs_aendern, buch, and moodle_zugang.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

List<String> _directives(String path) =>
    [for (final m in _importRe.allMatches(File(path).readAsStringSync())) m.group(1)!];

List<String> _localLibImports(String filePath) {
  final dir = p.dirname(filePath);
  final out = <String>[];
  for (final d in _directives(filePath)) {
    if (d.startsWith('dart:')) continue;
    if (d.startsWith('package:moocp/')) {
      out.add(p.normalize(p.join('lib', d.substring('package:moocp/'.length))));
      continue;
    }
    if (d.startsWith('package:')) continue;
    out.add(p.normalize(p.join(dir, d)));
  }
  return out;
}

/// Finds a cycle returning to [start] in the local `lib/` import graph, or null if [start]
/// does not participate in any import cycle.
List<String>? _findCycleContaining(String start) {
  final target = p.normalize(start);
  final visited = <String>{};
  final stack = <String>[];

  List<String>? dfs(String node) {
    for (final next in _localLibImports(node)) {
      if (next == target) return [...stack, node, next];
      if (!visited.add(next)) continue;
      if (!File(next).existsSync()) continue;
      stack.add(node);
      final cycle = dfs(next);
      stack.removeLast();
      if (cycle != null) return cycle;
    }
    return null;
  }

  return File(target).existsSync() ? dfs(target) : null;
}

void main() {
  test('formular_schreiben.dart is removed and replaced by three cohesive workflow modules', () {
    expect(File('lib/moodle/formular_schreiben.dart').existsSync(), isFalse);
    expect(File('lib/moodle/aktivitaet_anlegen.dart').existsSync(), isTrue);
    expect(File('lib/moodle/ordner_aendern.dart').existsSync(), isTrue);
    expect(File('lib/moodle/schutzdienst_uebergabe.dart').existsSync(), isTrue);
  });

  test('no file in lib/ imports formular_schreiben.dart', () {
    final importers = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!entity.path.endsWith('.dart')) continue;
      if (_directives(entity.path).any((d) => d.contains('formular_schreiben.dart'))) {
        importers.add(entity.path);
      }
    }
    expect(importers, isEmpty);
  });

  test('E34 handover is shared by aktivitaet_anlegen, ordner_aendern, and buch without reverse deps', () {
    expect(_directives('lib/moodle/aktivitaet_anlegen.dart'), anyElement(contains('schutzdienst_uebergabe.dart')));
    expect(_directives('lib/moodle/ordner_aendern.dart'), anyElement(contains('schutzdienst_uebergabe.dart')));
    expect(_directives('lib/moodle/buch.dart'), anyElement(contains('schutzdienst_uebergabe.dart')));

    final handoverImports = _directives('lib/moodle/schutzdienst_uebergabe.dart');
    expect(handoverImports, isNot(anyElement(contains('aktivitaet_anlegen.dart'))));
    expect(handoverImports, isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(handoverImports, isNot(anyElement(contains('buch.dart'))));

    expect(_directives('lib/moodle/aktivitaet_anlegen.dart'), isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(_directives('lib/moodle/ordner_aendern.dart'), isNot(anyElement(contains('aktivitaet_anlegen.dart'))));
  });

  test('zero import cycles across write workflows, formular_transport, and moodle_zugang', () {
    for (final entry in [
      'lib/moodle/aktivitaet_anlegen.dart',
      'lib/moodle/ordner_aendern.dart',
      'lib/moodle/schutzdienst_uebergabe.dart',
      'lib/moodle/formular_transport.dart',
      'lib/moodle/buch.dart',
      'lib/moodle/kurs.dart',
      'lib/moodle/kurs_aendern.dart',
    ]) {
      final cycle = _findCycleContaining(entry);
      expect(cycle, isNull, reason: 'Import cycle containing $entry: ${cycle?.join(' -> ')}');
    }
    // moodle_zugang.dart must not depend on formular_transport or any write workflow.
    final zugangImports = _directives('lib/moodle/moodle_zugang.dart');
    expect(zugangImports, isNot(anyElement(contains('formular_transport.dart'))));
    expect(zugangImports, isNot(anyElement(contains('aktivitaet_anlegen.dart'))));
    expect(zugangImports, isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(zugangImports, isNot(anyElement(contains('schutzdienst_uebergabe.dart'))));
  });
}
