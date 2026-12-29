// fragen_verschieben (E9, E20, E37) gegen das Moodle-Doppel mit zwei
// Fragensammlungen: Vorab-Prüfungen ohne Schreiben, Freigabe ab „mittel", ein
// Dienstaufruf je Frage mit genau einer questionid, Zurücklesen je Frage.
// Nur Moodle ist ersetzt; Prüfung, Freigabe, Vorgangsdatei und Rücklesen laufen echt.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/fragen_verschieben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/freigabe_warten.dart';
import 'hilfen/fragenbank_doppel.dart';

void main() {
  late FragenbankDoppel moodle;
  late MoodleZugang zugang;
  late Directory vorgaenge;
  late Freigaben freigaben;

  setUp(() async {
    moodle = FragenbankDoppel();
    await moodle.starten();
    moodle.legeKategorieAn(2, 'ZZ Ziel'); // gleiche Sammlung
    moodle.kursBanken[13] = 'ZZ Zweite Bank';
    moodle.legeKategorieAn(3, 'ZZ Ziel zwei', bank: 13);
    vorgaenge = Directory.systemTemp.createTempSync('verschieben-vorgaenge-');
    freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
    zugang = await MoodleZugang.fuerTest(Protokoll(), moodle.basis,
        benutzer: FragenbankDoppel.benutzer, passwort: FragenbankDoppel.passwort, schreibvorgaengeOrdner: vorgaenge.path);
  });

  tearDown(() async {
    await moodle.stoppen();
    if (vorgaenge.existsSync()) vorgaenge.deleteSync(recursive: true);
  });

  Future<String> los(List<DoppelEintrag> fragen,
          {int ziel = FragenbankDoppel.sammlung,
          String kategorie = 'ZZ Ziel',
          int kurs = 5,
          Map<int, String> namen = const {}}) =>
      fragenVerschieben(zugang, freigaben,
          kurs: kurs,
          sammlung: FragenbankDoppel.sammlung,
          fragen: [for (final e in fragen) (e.neueste.id, namen[e.neueste.id] ?? e.neueste.name)],
          zielSammlung: ziel,
          zielKategorie: kategorie);

  Future<FreigabeAnfrage> aufFreigabe() => bisFreigabe(freigaben);

  Future<String> freigegeben(Future<String> f) async {
    await aufFreigabe();
    freigaben.entscheiden(true);
    return f;
  }

  int dienstAnfragen() => moodle.anfragen.where((a) => a.startsWith('POST /lib/ajax/service.php')).length;

  test('Gleiche Sammlung: Freigabe ab „mittel", ein Aufruf mit einer questionid, verified mit „nicht geprüft"', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    moodle.neueVersion(a);
    final f = los([a]);
    final anfrage = await aufFreigabe();
    expect(anfrage.ab, Bestaetigungen.mittel);
    expect(anfrage.punkte.join(' '), allOf(contains('ZZ Probe'), contains('ZZ Ziel'), contains('ZZ Eins')));
    expect(dienstAnfragen(), 0, reason: 'bis zur Freigabe wird nichts verschoben');
    freigaben.entscheiden(true);
    final bericht = await f;

    expect(moodle.verschiebeAufrufe, hasLength(1));
    final aufruf = moodle.verschiebeAufrufe.single;
    expect(aufruf['questionids'], '${a.neueste.id}');
    expect(aufruf['newcategoryid'], 2);
    expect(aufruf['newcontextid'], 55);
    expect(aufruf['returnurl'], '/question/edit.php?cmid=12');
    expect(a.kategorie, 2);
    expect(a.versionen, hasLength(2), reason: 'alle Versionen ziehen mit');
    expect(bericht, contains('verified: true'));
    expect(bericht, contains('Nicht geprüft'));
    expect(bericht, contains('ZZ Eins'));
  });

  test('Andere Sammlung desselben Kurses: Kontext der Zielsammlung', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final bericht = await freigegeben(los([a], ziel: 13, kategorie: 'ZZ Ziel zwei'));
    expect(moodle.verschiebeAufrufe.single['newcontextid'], 73);
    expect(moodle.verschiebeAufrufe.single['returnurl'], '/question/edit.php?cmid=13');
    expect(a.kategorie, 3);
    expect(bericht, contains('verified: true'));
  });

  test('Kategorie der zweiten Frage inzwischen gewechselt: nennt den geänderten Quellort und hält an', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final b = moodle.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    moodle.legeKategorieAn(4, 'ZZ Andere Quelle');
    moodle.beiVerschieben = () => b.kategorie = 4;

    final bericht = await freigegeben(los([a, b]));

    expect(bericht, contains('verified: false'));
    expect(bericht, contains('zuvor gelesenen Kategorie'));
    expect(bericht, isNot(contains('keiner Kategorie')));
    expect(moodle.verschiebeAufrufe, hasLength(1));
    expect([a.kategorie, b.kategorie], [2, 4]);
  });

  test('Zielsammlung nicht im Kurs: Abbruch ohne Dialog und ohne Dienstaufruf', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    await expectLater(los([a], ziel: 99), throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'm', contains('Kurs'))));
    expect(freigaben.aktuell, isNull);
    expect(dienstAnfragen(), 0);
  });

  test('Ein Name, der nicht passt, bricht ab, bevor etwas geschieht', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    await expectLater(los([a], namen: {a.neueste.id: 'ZZ Falsch'}), throwsA(isA<MoodleFehler>()));
    expect(freigaben.aktuell, isNull);
    expect(dienstAnfragen(), 0);
  });

  test('Sachnummer im Ziel schon vergeben: Abbruch vor der Freigabe, nennt die andere Frage', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final andere = moodle.legeAn('shortanswer', 'ZZ Schon da', 'zz-1', kategorie: 2);
    await expectLater(
      los([a]),
      throwsA(isA<MoodleFehler>().having(
          (x) => x.meldung, 'm', allOf(contains('zz-1'), contains('ZZ Schon da'), contains('${andere.neueste.id}')))),
    );
    expect(freigaben.aktuell, isNull);
    expect(dienstAnfragen(), 0);
    expect(a.kategorie, 1);
  });

  test('Abgelehnt: nichts verschoben', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final f = los([a]);
    await aufFreigabe();
    freigaben.entscheiden(false);
    expect(await f, 'Nicht ausgeführt: in der App abgelehnt oder nicht rechtzeitig freigegeben.');
    expect(dienstAnfragen(), 0);
    expect(a.kategorie, 1);
  });

  test('Ändert sich das Ziel, während die Freigabe offen ist, wird nichts verschoben', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final f = los([a]);
    final erwartet = expectLater(f, throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'm', contains('Seit der Freigabe'))));
    await aufFreigabe();
    moodle.legeAn('shortanswer', 'ZZ Neu im Ziel', 'zz-1', kategorie: 2);
    freigaben.entscheiden(true);
    await erwartet;
    expect(dienstAnfragen(), 0);
  });

  test('Hängt Moodle der Sachnummer einen Suffix an, ist es nicht verified', () async {
    moodle.kollisionMitSuffix = true;
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    // Taucht erst nach der Prüfung auf, etwa als verborgene Frage, die kein Export zeigt.
    moodle.beiVerschieben = () => moodle.legeAn('shortanswer', 'ZZ Unsichtbar', 'zz-1', kategorie: 2);
    final bericht = await freigegeben(los([a]));
    expect(bericht, contains('verified: false'));
    expect(bericht, contains('zz-1_1'));
  });

  test('Meldet Moodle Erfolg, die Frage liegt aber noch in der Quelle: nicht verified', () async {
    moodle.verschiebenWirktNicht = true;
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final bericht = await freigegeben(los([a]));
    expect(bericht, contains('verified: false'));
    expect(bericht, contains('noch in der Quelle'));
  });

  test('Lehnt Moodle ab, bleibt der Vorgang offen: keine zweite Schreibung an dieser Frage (E37)', () async {
    moodle.verschiebenAbgelehnt = true;
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final bericht = await freigegeben(los([a]));
    expect(bericht, contains('verified: false'));
    expect(bericht, contains('Vorgang'));
    moodle.verschiebenAbgelehnt = false;
    final zweiter = await los([a]);
    expect(zweiter, contains('Nichts gesendet'));
    expect(freigaben.aktuell, isNull, reason: 'die Sperre gilt schon vor der Freigabe');
    expect(moodle.verschiebeAufrufe, hasLength(1));
  });

  test('Schutzdienst bei Frage 2 von 3: Frage 1 ist als verschoben gemeldet, Frage 3 unberührt, die Schleife hält an', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final b = moodle.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final c = moodle.legeAn('shortanswer', 'ZZ Drei', 'zz-3');
    moodle.verschiebeVerhalten = (n) => n == 2 ? 'schutz' : null;
    final bericht = await freigegeben(los([a, b, c]));
    expect(bericht, contains('verified: false'));
    expect(bericht, contains('Aktion 1: ausgeführt – „ZZ Eins"'));
    expect(bericht, contains('Aktion 2: gescheitert – „ZZ Zwei"'));
    expect(bericht, contains('Aktion 3: nicht versucht – „ZZ Drei"'));
    expect(bericht, contains('Angehalten: 1 weitere'));
    expect(moodle.verschiebeAufrufe, hasLength(2), reason: 'Frage 3 wird nicht angefasst');
    expect(a.kategorie, 2);
    expect(c.kategorie, 1);
  });

  test('Moodle meldet Fehler nach dem Verschieben: Ausgang unklar, Vorgang gesperrt (E37)', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    moodle.verschiebeVerhalten = (n) => 'wirkung-dann-fehler';
    final bericht = await freigegeben(los([a]));
    expect(bericht, contains('verified: false'));
    expect(bericht, contains('Ausgang unklar'));
    moodle.verschiebeVerhalten = null;
    // Der Vorgang ist offen: Ein weiterer Aufruf wird vor der Freigabe blockiert.
    final zweiter = await los([a]);
    expect(zweiter, contains('Nichts gesendet'));
    expect(freigaben.aktuell, isNull);
    expect(moodle.verschiebeAufrufe, hasLength(1));
  });

  test('open record appearing during approval reports nothing sent instead of unclear outcome', () async {
    final a = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final b = moodle.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final f = los([a, b]);
    await aufFreigabe();
    final other = Schreibdatensatz(zugang, Formularziel.frage(FragenbankDoppel.sammlung, a.neueste.id))
      ..beginnen(const {}, const {});
    freigaben.entscheiden(true);
    final bericht = await f;
    expect(bericht, contains('Nichts gesendet'));
    expect(bericht, contains(other.id));
    expect(bericht, isNot(contains('Ausgang unklar')));
    expect(bericht, contains('Aktion 1: gescheitert'));
    expect(bericht, contains('Aktion 2: nicht versucht'));
    expect(moodle.verschiebeAufrufe, isEmpty);
  });

  test('Positivliste: der Dienst nur mit einer questionid und der lokalen returnurl', () {
    bool dienst(Map<String, Object?> args) => zugang.erlaubt(
        'POST',
        Uri.parse('${moodle.basis}/lib/ajax/service.php?sesskey=x&info=core_question_move_questions'),
        null,
        jsonEncode([
          {'index': 0, 'methodname': 'core_question_move_questions', 'args': args}
        ]));
    final ok = {
      'newcontextid': 55,
      'newcategoryid': 2,
      'questionids': '101',
      'returnurl': '/question/edit.php?cmid=12',
    };
    expect(dienst(ok), isTrue);
    expect(dienst({...ok, 'questionids': '101,102'}), isFalse, reason: 'eine Frage je Aufruf');
    expect(dienst({...ok, 'returnurl': 'https://fremd.example/'}), isFalse);
    expect(dienst({...ok, 'returnurl': '/question/edit.php?cmid=12&x=1'}), isFalse);
    expect(dienst({...ok, 'extra': 1}), isFalse);
    expect(dienst({...ok}..remove('returnurl')), isFalse, reason: 'ohne returnurl bricht Moodle mit einem Fehler ab');
  });
}
