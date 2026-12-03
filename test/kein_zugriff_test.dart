// Verweigert Moodle dem in moocp angemeldeten Konto den Zugriff (meist, weil
// die Lehrkraft im Browser mit einem anderen Konto arbeitet), nennt die
// Meldung das als Grund -- nicht „kein Test", „keine Fragensammlung" oder eine
// gestörte Sitzung (#268). Den Namen des Kontos nennt sie nie (A1).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/fragen.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/test.dart';

import 'hilfen/fragenbank_doppel.dart';

Matcher _meldung(Matcher m) => throwsA(isA<MoodleFehler>().having((f) => f.meldung, 'meldung', m));

final _konto = allOf(
  contains('anderen Konto angemeldet als in moocp'),
  contains('Ein Neustart der App hilft dabei nicht'),
  isNot(contains(FragenbankDoppel.benutzer)),
);

void main() {
  late FragenbankDoppel moodle;
  late MoodleZugang zugang;
  late Directory ordner;
  setUp(() async {
    moodle = FragenbankDoppel();
    await moodle.starten();
    zugang = await moodle.zugang();
    ordner = await Directory.systemTemp.createTemp('moocp_kein_zugriff_');
  });
  tearDown(() async {
    await moodle.stoppen();
    await ordner.delete(recursive: true);
  });

  test('fragen_lesen: 404 der Sammlung nennt das Konto', () async {
    moodle.ohneZugriff.add(77);
    await expectLater(
        kategorienLesen(zugang, 77), _meldung(allOf(contains('die Fragensammlung cmid 77'), contains('HTTP 404'), _konto)));
  });

  test('test_lesen: 404 heißt nicht „kein Test", sondern kein Zugriff', () async {
    await expectLater(testLesen(zugang, 78),
        _meldung(allOf(contains('den Test cmid 78'), contains('HTTP 404'), isNot(contains('kein Test')), _konto)));
  });

  test('aktivitaet_lesen: 404 des Bearbeitungsformulars nennt das Konto', () async {
    await expectLater(formularLesen(zugang, Formularziel.aktivitaet(79), ordner.path),
        _meldung(allOf(contains('cmid 79'), contains('HTTP 404'), _konto)));
  });

  test('frage_lesen: Fehlerseite ohne Formular nennt das Konto', () async {
    final e = moodle.legeAn('multichoice', 'ZZ Frage', 'zz-1');
    moodle.formularFehler = true;
    await expectLater(formularLesen(zugang, Formularziel.frage(FragenbankDoppel.sammlung, e.neueste.id), ordner.path),
        _meldung(allOf(contains('kein Bearbeitungsformular'), _konto)));
  });

  test('kurs_uebersicht: kein Zugang auch nach der Neuanmeldung nennt das Konto', () async {
    moodle.kursOhneZugriff = true;
    await expectLater(kursLesen(zugang, 12), _meldung(allOf(contains('Kurs- oder Aktivitätszugriff nicht möglich'), _konto)));
  });
}
