// Zwei Zugänge (Instanzprofile) mit derselben Kursnummer verwechseln ihre
// Kursnamen nicht.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';

void main() {
  late MoodleDoppel a, b;
  late MoodleZugang zugangA, zugangB;
  late Directory ordner;
  const kurs = MoodleDoppel.kurs;

  Future<(MoodleDoppel, MoodleZugang)> zugang(String kurstitel) async {
    final doppel = MoodleDoppel()..kurstitel = kurstitel;
    await doppel.starten();
    final z = await MoodleZugang.fuerTest(
      Protokoll(),
      doppel.basis,
      benutzer: MoodleDoppel.benutzer,
      passwort: MoodleDoppel.passwort,
    );
    return (doppel, z);
  }

  setUp(() async {
    (a, zugangA) = await zugang('ZZ Kurs A');
    (b, zugangB) = await zugang('ZZ Kurs B');
    ordner = Directory.systemTemp.createTempSync('kursname-');
  });

  tearDown(() async {
    await a.stoppen();
    await b.stoppen();
    ordner.deleteSync(recursive: true);
  });

  Future<String> sichern(String name) async {
    try {
      return await auswahlSichern(
        zugangA,
        Freigaben(Protokoll(), stufe: Bestaetigungen.keine),
        Vorgaenge(ordner.path),
        kurs: kurs,
        name: name,
        aktivitaeten: const [],
        abschnitte: const [],
        ganzerKurs: true,
      );
    } on MoodleFehler catch (e) {
      return e.meldung;
    }
  }

  test('jeder Zugang nennt seinen eigenen Kursnamen', () async {
    await meineKurse(zugangA);
    await meineKurse(zugangB);
    expect(await kursname(zugangA, kurs), 'ZZ Kurs A');
    expect(await kursname(zugangB, kurs), 'ZZ Kurs B');
  });

  test('die Namensprüfung beim Sichern nimmt den Namen des anderen Zugangs nicht an', () async {
    await meineKurse(zugangB);
    expect(await sichern('ZZ Kurs B'), contains('heißt in Moodle „ZZ Kurs A"'));
  });

  test('nach dem Abmelden bleibt kein Kursname stehen', () async {
    await meineKurse(zugangA);
    zugangA.abmelden();
    expect(await kursname(zugangA, kurs), isNull);
  });
}
