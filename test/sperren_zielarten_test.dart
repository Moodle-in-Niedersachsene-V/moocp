// Sperren (E37) auf Objekten ohne eigenes Formular: Inhalt einer Aktivität,
// Gruppierungen eines Kurses, Varianten einer STACK-Frage.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/protokoll.dart';

void main() {
  late Directory ordner;
  late Directory arbeitsordner;
  late Protokoll protokoll;
  late MoodleZugang moodle;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('zielarten-');
    arbeitsordner = Directory.systemTemp.createTempSync('zielarten-ao-');
    protokoll = Protokoll();
    // Ohne Basisadresse: Jede Anfrage an Moodle würde scheitern.
    moodle = MoodleZugang(protokoll, schreibvorgaengeOrdner: ordner.path);
  });
  tearDown(() {
    ordner.deleteSync(recursive: true);
    arbeitsordner.deleteSync(recursive: true);
  });

  Schreibdatensatz begonnen(Formularziel ziel) {
    final h = '0' * 64;
    return Schreibdatensatz(moodle, ziel)..beginnen({'a': h}, {'a': h});
  }

  test('Der Inhalt einer Aktivität sperrt nicht ihr Formular und umgekehrt', () {
    begonnen(Formularziel.inhalt(101));
    expect(Schreibdatensatz(moodle, Formularziel.aktivitaet(101)).offen, isFalse);
    begonnen(Formularziel.aktivitaet(101));
    expect(offeneSperren(moodle), hasLength(2));
  });
}
