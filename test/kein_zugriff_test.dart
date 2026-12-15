// Verweigert Moodle dem in moocp angemeldeten Konto den Zugriff (meist, weil
// die Lehrkraft im Browser mit einem anderen Konto arbeitet), nennt die
// Meldung das als Grund -- nicht „kein Test", „keine Fragensammlung" oder eine
// gestörte Sitzung (#268). Den Namen des Kontos nennt sie nie (A1).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/fragen.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/test.dart';
import 'package:moocp/protokoll.dart';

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

  test('aktivitaet_anlegen: 404 bei board/kanban nennt fehlendes Moodle-Plugin statt des Kontos', () async {
    final doppel = _AnlegenStatusDoppel(404);
    final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
    for (final typ in const ['board', 'kanban']) {
      await expectLater(
        aktivitaetAnlegen(doppel, freigaben, kurs: 12, abschnittId: 1, typ: typ, name: 'ZZ Probe', arbeitsordner: ordner.path),
        _meldung(allOf(
          contains('HTTP 404'),
          contains('mod_$typ'),
          contains('nicht installiert'),
          isNot(contains('anderen Konto')),
        )),
      );
    }
  });

  test('aktivitaet_anlegen: 403 nennt weiter das Konto', () async {
    final doppel = _AnlegenStatusDoppel(403);
    final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
    await expectLater(
      aktivitaetAnlegen(doppel, freigaben, kurs: 12, abschnittId: 1, typ: 'board', name: 'ZZ Probe', arbeitsordner: ordner.path),
      _meldung(allOf(contains('HTTP 403'), _konto)),
    );
  });
}

class _AnlegenStatusDoppel extends MoodleZugang {
  _AnlegenStatusDoppel(this.status) : super(Protokoll());
  final int status;

  @override
  Instanzadresse? get instanz => Instanzadresse.ausEingabe('https://moodle.schule.example');

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    switch (name) {
      case 'core_course_get_enrolled_courses_by_timeline_classification':
        return {'courses': <Object?>[]};
      case 'core_courseformat_get_state':
        return {
          'cm': const <Object?>[],
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': true, 'cmlist': const <int>[]},
          ],
        };
    }
    throw StateError('Unerwarteter Dienst $name');
  }

  @override
  Future<Antwort> lesen(String pfad, {Future<void>? abbruch}) async =>
      Antwort(status, Uri.parse('https://moodle.schule.example$pfad'), Uint8List(0), 'text/html');
}
