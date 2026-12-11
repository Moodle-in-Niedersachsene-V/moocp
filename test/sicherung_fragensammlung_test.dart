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

  group('ganzer Kurs: Auswahlseite gegen Kursübersicht', () {
    test('gleiche Aktivitäten: keine Abweichung', () {
      expect(ganzerKursAbweichung(seite: {1201, 1202, 1300}, kurs: {1300, 1202, 1201}), isNull);
    });

    test('die Meldung nennt die abweichenden Nummern je Seite, sortiert', () {
      final m = ganzerKursAbweichung(seite: {1201, 1202, 1302, 1301}, kurs: {1201, 1202, 1205})!;
      expect(m, contains('Nichts gestartet.'));
      expect(m, contains('Nur auf der Auswahlseite: cmid 1301, 1302.'));
      expect(m, contains('Nur in der Kursübersicht: cmid 1205.'));
      expect(m, contains('fragensammlungen'));
    });

    test('fehlt nur auf einer Seite etwas, nennt die Meldung nur diese', () {
      final m = ganzerKursAbweichung(seite: {1201, 1202, 1300}, kurs: {1201, 1202})!;
      expect(m, contains('Nur auf der Auswahlseite: cmid 1300.'));
      expect(m, isNot(contains('Nur in der Kursübersicht')));
    });
  });
}
