// Structural boundaries and E37 lock-key compatibility for FormularTransport (#712):
// - senden.dart is removed; formular_transport.dart encapsulates low-level form transport.
// - Formularziel and Zielart live in schreibdatensatz.dart with byte-identical JSON & folder names.
// - Pure HTML page/form parsing lives in formular.dart; no cycle between moodle_zugang,
//   formular_lesen, formular_schreiben, and kurs_aendern.
// - Domain modules depend on formular_transport.dart instead of the write monolith.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:path/path.dart' as p;

final _importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

List<String> _directives(String path) =>
    [for (final m in _importRe.allMatches(File(path).readAsStringSync())) m.group(1)!];

void main() {
  test('senden.dart is removed and folded into formular_transport.dart', () {
    expect(File('lib/moodle/senden.dart').existsSync(), isFalse);
    final transport = File('lib/moodle/formular_transport.dart');
    expect(transport.existsSync(), isTrue);
    final src = transport.readAsStringSync();
    expect(src, contains('void verbotenAblehnen('));
    expect(src, contains('Future<Antwort> formularSenden('));
    expect(src, contains('Future<Object?> dienstSchreiben('));
  });

  test('formular_transport.dart has no dependency on formular_lesen, write workflows, kurs, or kurs_aendern', () {
    final directives = _directives('lib/moodle/formular_transport.dart');
    expect(directives, isNot(anyElement(contains('formular_lesen.dart'))));
    expect(directives, isNot(anyElement(contains('formular_schreiben.dart'))));
    expect(directives, isNot(anyElement(contains('aktivitaet_anlegen.dart'))));
    expect(directives, isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(directives, isNot(anyElement(contains('schutzdienst_uebergabe.dart'))));
    expect(directives, isNot(anyElement(contains('kurs.dart'))));
    expect(directives, isNot(anyElement(contains('kurs_aendern.dart'))));
  });

  test('import cycle between moodle_zugang, formular_kontrolle, formular_lesen, write workflows, and kurs_aendern is broken', () {
    expect(_directives('lib/moodle/formular_kontrolle.dart'), isNot(anyElement(contains('moodle_zugang.dart'))));
    expect(_directives('lib/moodle/formular_kontrolle.dart'), isNot(anyElement(contains('formular_lesen.dart'))));
    expect(_directives('lib/moodle/formular_kontrolle.dart'), isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(_directives('lib/moodle/formular_lesen.dart'), isNot(anyElement(contains('ordner_aendern.dart'))));
    expect(_directives('lib/moodle/aktivitaet_anlegen.dart'), isNot(anyElement(contains('kurs_aendern.dart'))));
    expect(_directives('lib/moodle/ordner_aendern.dart'), isNot(anyElement(contains('kurs_aendern.dart'))));
    expect(_directives('lib/moodle/schutzdienst_uebergabe.dart'), isNot(anyElement(contains('kurs_aendern.dart'))));
    expect(_directives('lib/moodle/schreibdatensatz.dart'), isNot(anyElement(contains('formular_lesen.dart'))));
    expect(_directives('lib/moodle/kurs_aendern.dart'), isNot(anyElement(contains('ordner_aendern.dart'))));
  });

  test('domain modules do not import formular_schreiben.dart', () {
    for (final path in [
      'lib/moodle/befragung.dart',
      'lib/moodle/bewertung.dart',
      'lib/moodle/board.dart',
      'lib/moodle/course_blocks.dart',
      'lib/moodle/database_fields.dart',
      'lib/moodle/feedback_questions.dart',
      'lib/moodle/fortschrittsliste.dart',
      'lib/moodle/forum.dart',
      'lib/moodle/fragen.dart',
      'lib/moodle/fragen_kategorie.dart',
      'lib/moodle/glossar_import.dart',
      'lib/moodle/gruppenueberschreibung.dart',
      'lib/moodle/gruppierung.dart',
      'lib/moodle/kursfilter.dart',
      'lib/moodle/lesson_pages.dart',
      'lib/moodle/letter_steps.dart',
      'lib/moodle/stack.dart',
      'lib/moodle/test.dart',
      'lib/moodle/voraussetzungen.dart',
      'lib/moodle/wiki.dart',
    ]) {
      expect(_directives(path), isNot(anyElement(contains('formular_schreiben.dart'))), reason: path);
    }
  });

  test('Formularziel JSON and ordnerName serialization stay byte-compatible for all Zielart values (E37)', () {
    final cases = <(Formularziel, String, String)>[
      (Formularziel.aktivitaet(42), '{"art":"aktivitaet","id":42}', 'cm-42'),
      (Formularziel.abschnitt(7), '{"art":"abschnitt","id":7}', 'abschnitt-7'),
      (Formularziel.buchkapitel(10, 3), '{"art":"buchkapitel","id":3,"cmid":10}', p.join('buch-10', 'kapitel-3')),
      (Formularziel.frage(5, 99), '{"art":"frage","id":99,"cmid":5}', 'frage-99'),
      (Formularziel.kategorie(5, 11), '{"art":"kategorie","id":11,"cmid":5}', 'kategorie-11'),
      (Formularziel.inhalt(42), '{"art":"inhalt","id":42}', 'inhalt-42'),
      (Formularziel.gruppierungen(12), '{"art":"gruppierungen","id":12}', 'gruppierungen-12'),
      (Formularziel.stackVarianten(5, 99), '{"art":"stackVarianten","id":99,"cmid":5}', 'stack-varianten-99'),
      (Formularziel.kurs(12), '{"art":"kurs","id":12}', 'kurs-12'),
      (Formularziel.forumAntwort(77), '{"art":"forumAntwort","id":77}', 'forum-antwort-77'),
      (Formularziel.filter(12), '{"art":"filter","id":12}', 'filter-12'),
      (Formularziel.filter(12, 42), '{"art":"filter","id":12,"cmid":42}', 'filter-12-42'),
      (Formularziel.notenstufen(12), '{"art":"notenstufen","id":12}', 'notenstufen-12'),
      (Formularziel.kursbadges(12), '{"art":"kursbadges","id":12}', 'kursbadges-12'),
      (Formularziel.kursblock(12), '{"art":"kursblock","id":12}', 'kursblock-12'),
    ];
    expect({for (final c in cases) c.$1.art}, equals(Zielart.values.toSet()));
    for (final (ziel, expectedJson, expectedFolder) in cases) {
      final encoded = jsonEncode(ziel.toJson());
      expect(encoded, expectedJson);
      expect(ziel.ordnerName, expectedFolder);
      final roundtrip = Formularziel.ausJson(jsonDecode(encoded) as Map);
      expect(roundtrip.art, ziel.art);
      expect(roundtrip.id, ziel.id);
      expect(roundtrip.cmid, ziel.cmid);
      expect(roundtrip.adresse, ziel.adresse);
    }
  });
}
