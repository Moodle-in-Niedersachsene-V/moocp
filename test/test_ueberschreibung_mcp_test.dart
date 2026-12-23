// test_ueberschreibungen_lesen, test_ueberschreibung_setzen und
// test_ueberschreibung_loeschen über MCP gegen das Moodle-Doppel: nur Gruppen,
// nie Einzelpersonen (#567, A1), Kennwörter nie im Protokoll (A4).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/quiz_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';
import 'hilfen/ueberschreibung_doppel.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

const kennwort = 'ZZ-Klausurwort-77';

void _faelle(String basispfad) {
  late UeberschreibungDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = UeberschreibungDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> setzen(Object gruppe, [Map<String, Object?> werte = const {}]) =>
      {'cmid': testCmid, 'name': testName, 'gruppe': gruppe, ...werte};

  void vorhanden({int gruppe = 3, Map<String, Object> werte = const {'timelimit': 5400}}) =>
      doppel.ueberschreibungen[11] = (gruppe: gruppe, werte: Map.of(werte));

  void protokollOhne(String was) {
    for (final art in Art.values) {
      for (final z in stand.zeilen(art)) {
        expect(z, isNot(contains(was)), reason: z);
      }
    }
  }

  test('Lesen: Gruppen mit Werten und Gruppen zur Wahl; kein Blick auf Personen', () async {
    vorhanden(werte: {'timelimit': 5400, 'password': kennwort});
    final antwort = await stand.ohneFreigabe('test_ueberschreibungen_lesen', {'cmid': testCmid});
    expect(antwort, contains('ZZ Gruppe A'));
    expect(antwort, contains('timelimit: 90 min'));
    expect(antwort, contains(kennwort));
    expect(antwort, contains('ZZ Gruppe B'));
    expect(antwort, contains('einzelne Personen'));
    expect(doppel.schreibversuche, isEmpty);
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains(contains('mode=user'))));
    protokollOhne(kennwort);
  });

  test('Lesen ohne Überschreibungen', () async {
    final antwort = await stand.ohneFreigabe('test_ueberschreibungen_lesen', {'cmid': testCmid});
    expect(antwort, contains('keine Gruppenüberschreibung'));
  });

  test('Neu: nur die genannten Werte weichen ab, zurückgelesen und verified', () async {
    final a = await stand.mitFreigabe(
        'test_ueberschreibung_setzen',
        setzen('ZZ Gruppe B', {'timelimit': 90, 'timeclose': '2027-03-04 18:05', 'password': kennwort}),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.ueberschreibungen.values.single.gruppe, 4);
    expect(doppel.ueberschreibungen.values.single.werte,
        {'timelimit': 5400, 'timeclose': '2027-03-04 18:05', 'password': kennwort});
    expect(doppel.gesendet.single.keys, isNot(contains('userid')));
    expect(stand.sperren, isEmpty);
    protokollOhne(kennwort);
  });

  test('Ändern: bestehende Überschreibung behält ihre übrigen Werte', () async {
    vorhanden();
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.ueberschreibungen[11]!.werte, {'timelimit': 5400, 'attempts': 3});
    expect(doppel.ueberschreibungen, hasLength(1));
  });

  test('Gilt schon: nichts gefragt oder geschrieben', () async {
    vorhanden();
    final antwort = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('3', {'timelimit': 90}));
    expect(antwort, contains('Unverändert'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts geschrieben', () async {
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}), ja: false);
    expect(a.antwort, abgelehnt);
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: verified false mit Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Abweichend'));
  });

  test('Ohne Antwort: Sperre nach unklarem Ausgang (E37)', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isNotEmpty);
  });

  test('Stand während der Freigabe geändert: nichts geschrieben', () async {
    vorhanden();
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}),
        ja: true, waehrenddessen: () => vorhanden(werte: {'timelimit': 60}));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Falscher Testname: nichts gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe(
        'test_ueberschreibung_setzen', {...setzen('3', {'attempts': 3}), 'name': 'ZZ Anderes'});
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Unbekannte Gruppe: nennt die Gruppen und dass Einzelpersonen gesperrt sind', () async {
    final antwort = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('Erika Mustermann', {'attempts': 3}));
    expect(antwort, contains('ZZ Gruppe A'));
    expect(antwort, contains('einzelne Personen'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Werte gleich den Testeinstellungen: Abbruch vor der Freigabe', () async {
    final antwort = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 1}));
    expect(antwort, contains('Testeinstellungen'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('„aus" oder leeres Kennwort gegen eine Testeinstellung mit Wert: Abbruch vor der Freigabe', () async {
    doppel.test = (
      timeopen: '2027-01-10 08:00',
      timeclose: '2027-01-20 18:00',
      timelimit: 3600,
      attempts: 1,
      password: kennwort,
    );
    for (final werte in <Map<String, Object?>>[
      {'timeopen': 'aus'},
      {'timeclose': 'aus'},
      {'timelimit': 0},
      {'password': ''},
    ]) {
      final antwort = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('3', {...werte, 'attempts': 3}));
      expect(antwort, contains('erbt'), reason: '$werte');
    }
    expect(doppel.schreibversuche, isEmpty);
    protokollOhne(kennwort);
  });

  test('„aus" bei einer Testeinstellung ohne Wert und unbegrenzte Versuche gehen', () async {
    final a = await stand.mitFreigabe(
        'test_ueberschreibung_setzen', setzen('3', {'timeopen': 'aus', 'timelimit': 90, 'attempts': 0}), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.ueberschreibungen.values.single.werte, {'timelimit': 5400, 'attempts': 0});
  });

  test('Ohne Werte oder mit unbrauchbaren Werten: Abbruch vor der Freigabe', () async {
    for (final werte in <Map<String, Object?>>[
      {},
      {'timeopen': 'morgen'},
      {'timelimit': -5},
      {'attempts': 99},
      {'timeopen': '2027-02-30 10:00'},
    ]) {
      final antwort = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('3', werte));
      expect(antwort, isNot(contains('verified')), reason: '$werte');
    }
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Löschen: Freigabe auf mittel, danach nicht mehr in der Liste', () async {
    vorhanden();
    final a = await stand.mitFreigabe(
        'test_ueberschreibung_loeschen', {'cmid': testCmid, 'name': testName, 'gruppe': 'ZZ Gruppe A'}, ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.ueberschreibungen, isEmpty);
    expect(doppel.schreibversuche, [UeberschreibungDoppel.loeschen]);
  });

  test('Löschen ohne Überschreibung der Gruppe: nichts geschrieben', () async {
    final antwort = await stand.ohneFreigabe(
        'test_ueberschreibung_loeschen', {'cmid': testCmid, 'name': testName, 'gruppe': '3'});
    expect(antwort, contains('keine Überschreibung'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Gruppe mit Namensteil von Teilnehmenden: die KI sieht nur die Nummer, die Freigabe den Namen (#569)', () async {
    doppel
      ..teilnehmende = ['Erika Muster']
      ..gruppen[3] = 'ZZ Erika';
    vorhanden();
    const platzhalter = 'Gruppe Nr. 3 (Name zurückgehalten)';
    final gelesen = await stand.ohneFreigabe('test_ueberschreibungen_lesen', {'cmid': testCmid});
    expect(gelesen, contains(platzhalter));
    expect(gelesen, contains('ZZ Gruppe B'));
    expect(gelesen, isNot(contains('Erika')));
    final unbekannt = await stand.ohneFreigabe('test_ueberschreibung_setzen', setzen('ZZ Fehlt', {'attempts': 3}));
    expect(unbekannt, contains(platzhalter));
    expect(unbekannt, isNot(contains('Erika')));
    final a = await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'attempts': 3}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('ZZ Erika'));
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains(platzhalter));
    expect(a.antwort, isNot(contains('Erika')));
    protokollOhne('Erika');
  });

  test('Zeigt Moodle Personen statt Gruppen, bricht alles ab, ohne Namen weiterzugeben', () async {
    doppel.seiten[UeberschreibungDoppel.uebersicht] = (_) =>
        '<div id="quizoverrides"><table><tbody><tr><td><a href="${doppel.basis}/user/view.php?id=45">'
        'Erika Mustermann</a></td></tr></tbody></table></div>';
    final antwort = await stand.ohneFreigabe('test_ueberschreibungen_lesen', {'cmid': testCmid});
    expect(antwort, isNot(contains('Erika')));
    expect(antwort, contains('Personen'));
    protokollOhne('Erika');
  });

  test('Kennwort eines Fehlers steht nicht im Protokoll', () async {
    doppel.ablehnenAb = 1;
    await stand.mitFreigabe('test_ueberschreibung_setzen', setzen('3', {'password': kennwort}), ja: true);
    protokollOhne(kennwort);
  });

  test('Kennwörter in einstellungen (aendern) stehen nicht im Protokoll', () async {
    await stand.client.tool('aendern', {
      'ordner': 'zz-fehlt',
      'cmid': testCmid,
      'name': testName,
      'einstellungen': {'quizpassword': kennwort, 'seb_quitpassword': kennwort},
    });
    protokollOhne(kennwort);
    expect(stand.zeilen(Art.werkzeug).single, contains('[Kennwort]'));
  });
}
