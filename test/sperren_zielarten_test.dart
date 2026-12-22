// Sperren (E37) auf Objekten ohne eigenes Formular: Inhalt einer Aktivität,
// Gruppierungen eines Kurses, Varianten einer STACK-Frage.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/protokoll.dart';

void main() {
  late Directory ordner;
  late Directory arbeitsordner;
  late Protokoll protokoll;
  late MoodleZugang moodle;
  late Freigaben freigaben;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('zielarten-');
    arbeitsordner = Directory.systemTemp.createTempSync('zielarten-ao-');
    protokoll = Protokoll();
    // Ohne Basisadresse: Jede Anfrage an Moodle würde scheitern.
    moodle = MoodleZugang(protokoll, schreibvorgaengeOrdner: ordner.path);
    freigaben = Freigaben(protokoll);
  });
  tearDown(() {
    ordner.deleteSync(recursive: true);
    arbeitsordner.deleteSync(recursive: true);
  });

  Schreibdatensatz begonnen(Formularziel ziel) {
    final h = '0' * 64;
    return Schreibdatensatz(moodle, ziel)..beginnen({'a': h}, {'a': h});
  }

  Future<void> aufFreigabe() async {
    for (var i = 0; freigaben.aktuell == null; i++) {
      if (i > 500) fail('Keine Freigabe angefragt.');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  final faelle = <String, (Formularziel, String)>{
    'Inhalt einer Aktivität': (Formularziel.inhalt(101), 'inhalt:cmid=101'),
    'Gruppierungen eines Kurses': (Formularziel.gruppierungen(12), 'gruppierungen:course=12'),
    'STACK-Varianten': (Formularziel.stackVarianten(7, 5001), 'stack-varianten:cmid=7&questionid=5001'),
    'Kurs': (Formularziel.kurs(12), 'kurs:course=12'),
    'Textfilter eines Kurses': (Formularziel.filter(12), 'filter:course=12'),
    'Textfilter einer Aktivität': (Formularziel.filter(12, 101), 'filter:course=12&cmid=101'),
  };

  for (final MapEntry(key: name, value: (ziel, kennung)) in faelle.entries) {
    group(name, () {
      test('Die Sperre erscheint und die Lehrkraft kann sie im Dialog der App aufheben', () {
        begonnen(ziel);
        final liste = offeneSperren(moodle);
        expect(liste.map((s) => s.ziel), [kennung]);
        sperreAufheben(moodle, liste.single.vorgang);
        expect(offeneSperren(moodle), isEmpty);
      });

      test('aendern_status liest nichts, meldet ungeklärt und bietet das Aufheben an', () async {
        final nummer = begonnen(ziel).id;
        final status = await aendernStatus(moodle,
            vorgang: nummer, arbeitsordner: arbeitsordner.path, freigaben: freigaben);
        expect(status, allOf(contains('Ausgang unklar'), contains('in Moodle nachsehen'), contains('sperre_aufheben')));
        expect(status, isNot(contains('Status nicht lesbar')));
        expect(freigaben.aktuell, isNull);
        expect(offeneSperren(moodle), hasLength(1));
        expect(arbeitsordner.listSync(), isEmpty);
      });

      test('aendern_status mit sperre_aufheben fragt die Lehrkraft und hebt die Sperre auf', () async {
        final nummer = begonnen(ziel).id;
        final status = aendernStatus(moodle,
            vorgang: nummer, arbeitsordner: arbeitsordner.path, freigaben: freigaben, aufheben: true);
        await aufFreigabe();
        freigaben.entscheiden(true);
        expect(await status, contains('Sperre auf Entscheidung der Lehrkraft aufgehoben'));
        expect(offeneSperren(moodle), isEmpty);
        final spaeter = await aendernStatus(moodle, vorgang: nummer, arbeitsordner: arbeitsordner.path);
        expect(spaeter, contains('Die Lehrkraft hat die Sperre in der App aufgehoben'));
        expect(spaeter, isNot(contains('nicht gespeichert')));
      });
    });
  }

  test('Der Inhalt einer Aktivität sperrt nicht ihr Formular und umgekehrt', () {
    begonnen(Formularziel.inhalt(101));
    expect(Schreibdatensatz(moodle, Formularziel.aktivitaet(101)).offen, isFalse);
    begonnen(Formularziel.aktivitaet(101));
    expect(offeneSperren(moodle), hasLength(2));
  });
}
