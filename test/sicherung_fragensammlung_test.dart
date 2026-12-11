// Offline prüfbar: Was sichern_aktivitaet und sichern_auswahl als sicherbar
// kennen. Die Kursstruktur (core_courseformat_get_state) führt Fragensammlungen
// nicht; sie kommen aus der Übersicht der Fragensammlungen dazu.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/sicherung.dart';

void main() {
  final k = kursAuswerten(12, {
    'cm': [
      {'id': 1201, 'module': 'page', 'name': 'Infoblatt 1', 'visible': true, 'sectionid': 200},
      {'id': 1202, 'module': 'quiz', 'name': 'Test 1', 'visible': true, 'sectionid': 200},
    ],
    'section': [
      {'id': 200, 'number': 1, 'title': 'Thema 1', 'visible': true, 'cmlist': [1201, 1202]},
    ],
  });

  test('ohne Sammlungen genau die Kursstruktur', () {
    final t = sicherbareAktivitaeten(k, const []);
    expect(t.keys, unorderedEquals([1201, 1202]));
    expect(t[1201], (modul: 'page', name: 'Infoblatt 1'));
  });

  test('geteilte Fragensammlungen kommen als qbank dazu', () {
    final t = sicherbareAktivitaeten(k, [Fragensammlung(1300, 'Fragen Lernfeld 1', true)]);
    expect(t.keys, unorderedEquals([1201, 1202, 1300]));
    expect(t[1300], (modul: 'qbank', name: 'Fragen Lernfeld 1'));
  });

  test('die eigene Sammlung eines Tests bleibt der Test', () {
    final t = sicherbareAktivitaeten(k, [Fragensammlung(1202, 'Test 1', false)]);
    expect(t.keys, unorderedEquals([1201, 1202]));
    expect(t[1202]!.modul, 'quiz');
  });
}
