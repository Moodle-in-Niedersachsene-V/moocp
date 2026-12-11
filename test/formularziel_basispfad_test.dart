// Formularziele unter einem Basispfad (E40, #229): die neuen Signaturen
// `aktionsPfad` und `formularZiel(form, antwort)`.
//
// Die übrigen Fundstellen, die mit den bestehenden Signaturen prüfbar sind,
// stehen in formularziel_basispfad_wege_test.dart.
//
// Formen eines Ziels: A ganze Adresse, W ab der Wurzel des Rechners mit
// Basispfad, R relativ, L leer, F ab der Wurzel ohne Basispfad (fremd).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moocp/moodle/formular_lesen.dart' show Formularziel;
import 'package:moocp/moodle/formular_schreiben.dart' show aktionsPfad, uebergabeAdresse;
import 'package:moocp/moodle/gruppierung.dart' show formularZiel;
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

import 'hilfen/basispfad.dart';

const _rechner = 'https://moodle.example';
final _schule = Instanzadresse.ausEingabe('$_rechner/schule')!;
final _wurzel = Instanzadresse.ausEingabe(_rechner)!;

Antwort _antwort(Instanzadresse? instanz, String pfad) => Antwort(
    200, Uri.parse((instanz ?? _schule).absolut(pfad)), Uint8List(0), 'text/html', pfad: pfad, instanz: instanz);

final _gesperrt = throwsA(isA<AnfrageGesperrt>());

void main() {
  group('aktionsPfad', () {
    const von = '/course/edit.php?update=7';
    const ziel = '/course/save.php?update=7';

    group('Moodle unter /schule', () {
      final r = _antwort(_schule, von);

      test('A, W und R geben den Moodle-Pfad ohne Basispfad', () {
        for (final action in ['$_rechner/schule$ziel', '/schule$ziel', 'save.php?update=7']) {
          expect(aktionsPfad(r, action), ziel, reason: action);
        }
      });

      test('L gibt den Pfad der Antwort samt Query', () {
        expect(aktionsPfad(r, ''), von);
      });

      test('nur eine Query ersetzt die Query der Antwort', () {
        expect(aktionsPfad(r, '?update=8'), '/course/edit.php?update=8');
      });

      test('F und alles andere Fremde wird gesperrt', () {
        for (final action in [
          '/course/save.php',
          '/schule2/course/save.php',
          '$_rechner/course/save.php',
          '$_rechner/schule2/course/save.php',
          'https://other.example/schule/course/save.php',
          'http://moodle.example/schule/course/save.php',
          'https://moodle.example:8443/schule/course/save.php',
          'https://lehrkraft@moodle.example/schule/course/save.php',
          '//other.example/schule/course/save.php',
          '../course/save.php',
          './save.php',
          '/schule/../course/save.php',
        ]) {
          expect(() => aktionsPfad(r, action), _gesperrt, reason: action);
        }
      });

      test('die Meldung nennt weder Pfad noch Werte (E11)', () {
        expect(
            () => aktionsPfad(r, '/course/save.php?sesskey=geheim'),
            throwsA(isA<AnfrageGesperrt>()
                .having((e) => e.meldung, 'meldung', contains('außerhalb dieser Moodle-Instanz'))
                .having((e) => e.meldung, 'meldung', isNot(contains('save.php')))
                .having((e) => e.meldung, 'meldung', isNot(contains('geheim')))));
      });
    });

    test('Antwort ohne Instanz: gesperrt', () {
      expect(() => aktionsPfad(_antwort(null, von), 'save.php'), _gesperrt);
    });

    group('Fall 0, Moodle auf der Wurzel', () {
      final r = _antwort(_wurzel, von);

      test('A, W und R geben denselben Pfad wie bisher', () {
        for (final action in ['$_rechner$ziel', ziel, 'save.php?update=7']) {
          expect(aktionsPfad(r, action), ziel, reason: action);
        }
      });

      test('L gibt den Pfad der Antwort samt Query', () => expect(aktionsPfad(r, ''), von));

      test('/schule2/x.php ist dort ein gewöhnlicher Moodle-Pfad', () {
        expect(aktionsPfad(r, '/schule2/x.php'), '/schule2/x.php');
      });

      test('ein fremder Rechner wird auch hier gesperrt', () {
        expect(() => aktionsPfad(r, 'https://other.example/course/save.php'), _gesperrt);
      });
    });
  });

  // Zeilen 10a und 10b der Matrix: gruppierung.dart.
  for (final (instanz, basispfad) in [(_schule, '/schule'), (_wurzel, '')]) {
    for (final (zeile, von, relativ) in [
      ('10a grouping.php', '/group/grouping.php?courseid=12', 'grouping.php?courseid=12'),
      ('10b assign.php', '/group/assign.php?id=10', 'assign.php?id=10'),
    ]) {
      group('formularZiel, $zeile, Basispfad „$basispfad"', () {
        final r = _antwort(instanz, von);
        String ziel(String? action) => formularZiel(
            html_parser
                .parse('<form method="post"${action == null ? '' : ' action="$action"'}></form>')
                .querySelector('form')!,
            r);

        test('A, W, R, L und ohne action', () {
          for (final action in ['$_rechner$basispfad$von', '$basispfad$von', relativ, '', null]) {
            expect(ziel(action), von, reason: '$action');
          }
        });

        if (basispfad.isNotEmpty) {
          test('F wird gesperrt', () => expect(() => ziel(von), _gesperrt));
        }

        test('fremder Rechner wird gesperrt', () {
          expect(() => ziel('https://other.example$basispfad$von'), _gesperrt);
        });
      });
    }
  }

  for (final b in basispfade) {
    group(unterBasispfad(b), () {
      final i = instanzUnter(b);

      test('uebergabeAdresse: Formulare unter der Instanz, Kennungen ohne Formular ergeben keine Adresse', () {
        for (final (ziel, adresse) in [
          (Formularziel.aktivitaet(5), '$rechner$b/course/modedit.php?update=5'),
          (Formularziel.buchkapitel(104, 100), '$rechner$b/mod/book/edit.php?cmid=104&id=100'),
          (Formularziel.inhalt(5), null),
          (Formularziel.gruppierungen(12), null),
          (Formularziel.stackVarianten(3, 4), null),
          (Formularziel.kurs(12), null),
        ]) {
          expect(uebergabeAdresse(i, ziel), adresse == null ? isNull : Uri.parse(adresse), reason: ziel.adresse);
        }
      });
    });
  }
}
