// fortschrittsliste_aendern über MCP gegen das Moodle-Doppel: die Falltabelle
// der Schreibwerkzeuge (#230, #231).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/fortschrittsliste_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seite = '/mod/checklist/edit.php';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late FortschrittslisteDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = FortschrittslisteDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen, {String name = listeName}) =>
      {'cmid': listeCmid, 'name': name, 'aktionen': aktionen};

  String link(int eintrag, String aktion) => '$_seite?id=$listeCmid&sesskey=sk23&itemid=$eintrag&action=$aktion';

  const loeschen = {'art': 'loeschen', 'eintrag': 2};
  const umbenennen = {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu geplant'};
  const neu = {'art': 'neu', 'text': 'ZZ Neu'};
  const drei = [umbenennen, loeschen, neu];

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([loeschen], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: false);
    expect(a.anfrage.titel, 'Fortschrittsliste ändern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte, contains('loeschen: „ZZ Bauen"'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: alle Aktionen geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          umbenennen,
          loeschen,
          {'art': 'neu', 'text': 'ZZ Auswerten', 'zustand': 'ueberschrift', 'link': 'https://moodle.schule.example/zz'},
          {'art': 'einruecken', 'eintrag': 3},
          {'art': 'hoch', 'eintrag': 3},
        ]),
        ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [
      _seite,
      link(2, 'deleteitem'),
      _seite,
      link(100, 'makeheading'),
      link(3, 'indentitem'),
      link(3, 'moveitemup'),
    ]);
    expect(doppel.eintraege, [
      (id: 3, text: 'ZZ Prüfen', zustand: 'optional', tiefe: 1, link: '', faellig: null),
      (id: 1, text: 'ZZ Neu geplant', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
      (
        id: 100,
        text: 'ZZ Auswerten',
        zustand: 'ueberschrift',
        tiefe: 0,
        link: 'https://moodle.schule.example/zz',
        faellig: null,
      ),
    ]);
    expect(stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('loeschen 2: NOCH DA'));
    expect(stand.sperren, isEmpty);
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(List<Map<String, Object?>> aktionen, void Function() vonHand) async {
      final a =
          await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(aktionen), ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('Aktivität umbenannt', () => abbruch([loeschen], () => doppel.umbenennen(listeCmid, 'ZZ Von Hand')));

    test('zu ändernder Eintrag umbenannt', () => abbruch([umbenennen], () => doppel.aendern(1, text: 'ZZ Von Hand')));

    test('zu löschender Eintrag umbenannt', () => abbruch([loeschen], () => doppel.aendern(2, text: 'ZZ Von Hand')));

    test('zu löschender Eintrag schon weg',
        () => abbruch([loeschen], () => doppel.eintraege.removeWhere((e) => e.id == 2)));

    test('Eintrag der zweiten Aktion schon weg',
        () => abbruch([umbenennen, loeschen], () => doppel.eintraege.removeWhere((e) => e.id == 2)));
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    doppel.lesenScheitert.add('/course/modedit.php');
    final antwort = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([loeschen]));
    expect(antwort, contains('HTTP 500'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Liste vor dem Senden nicht lesbar: keine Freigabe, nichts geschrieben', () async {
    doppel.lesenScheitert.add(_seite);
    final antwort = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([neu]));
    expect(antwort, contains('HTTP 500'));
    expect(doppel.schreibversuche, isEmpty);
    expect(antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  group('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () {
    Future<void> senden(Map<String, Object?> aktion) async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([aktion]), ja: true);
      expect(doppel.schreibversuche, hasLength(1));
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, isEmpty);
    }

    test('Formular: neuer Eintrag', () => senden(neu));

    test('Formular: geänderter Eintrag', () => senden(umbenennen));

    test('Aktionslink', () => senden(loeschen));
  });

  group('Keine Antwort beim Senden', () {
    for (final (art, aktion) in [('Formular', umbenennen), ('Aktionslink', loeschen)]) {
      test('$art: ein Versuch, keine Wiederholung', () async {
        doppel.ohneAntwortAb = 1;
        final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([aktion]), ja: true);
        expect(doppel.schreibversuche, hasLength(1));
        expect(a.antwort, isNot(contains('verified: true')));
      });

      test('$art: Ausgang unklar, die Liste ist gesperrt', () async {
        doppel.ohneAntwortAb = 1;
        await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([aktion]), ja: true);
        expect(stand.sperren, hasLength(1));
        // Ein zweiter Auftrag fragt nicht und schreibt nicht.
        final zweite = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([aktion]));
        expect(zweite, contains('aendern_status'));
        expect(doppel.schreibversuche, hasLength(1));
      });
    }
  });

  test('Serverfehler beim Senden ohne Wirkung: Ausgang unklar, gesperrt', () async {
    doppel.ablehnenAb = 1;
    doppel.ablehnenSeitenStatus = HttpStatus.internalServerError;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
  });

  const ueberschrift = {'art': 'neu', 'text': 'ZZ Auswerten', 'zustand': 'ueberschrift'};

  test('Eintrag gespeichert, dann HTTP 500: gesperrt, keine Art und keine weitere Aktion', () async {
    final formular = doppel.formulare[_seite]!;
    doppel.formulare[_seite] = SeitenFormular((query, felder) {
      formular.speichern(query, felder);
      throw const MoodleFehlerAntwort(500, '<div class="errorbox">ZZ Fehler nach dem Speichern</div>');
    }, zeigtSeite: true);

    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([ueberschrift, loeschen]), ja: true);
    expect(doppel.schreibversuche, [_seite]);
    expect(doppel.eintraege.last.zustand, 'pflicht');
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
  });

  test('Zwei neue Einträge statt einem: berichtet, keine Sperre, keine weitere Aktion', () async {
    final formular = doppel.formulare[_seite]!;
    doppel.formulare[_seite] = SeitenFormular((query, felder) {
      formular.speichern(query, felder);
      formular.speichern(query, felder);
    }, zeigtSeite: true);

    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([ueberschrift, loeschen]), ja: true);
    expect(doppel.schreibversuche, [_seite]);
    expect(a.antwort, contains('NICHT eindeutig angekommen'));
    expect(a.antwort, contains('verified: false'));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    expect(stand.sperren, isEmpty);
  });

  test('Moodle ändert einen anderen Eintrag: berichtet, keine Sperre, keine weitere Aktion', () async {
    doppel.schreibseiten[_seite] = SchreibSeite((_) => doppel.aendern(1, text: 'ZZ Abweichung'),
        wenn: (q) => q.containsKey('action'), zeigtSeite: true);

    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen, neu]), ja: true);
    expect(doppel.schreibversuche, [link(2, 'deleteitem')]);
    expect(a.antwort, contains('loeschen 2: NOCH DA'));
    expect(a.antwort, contains('verified: false'));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    expect(stand.sperren, isEmpty);
  });

  test('Neuer Eintrag angelegt, seine Art abgelehnt: berichtet, keine Sperre, keine weitere Aktion', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([ueberschrift, loeschen]), ja: true);
    expect(doppel.schreibversuche, [_seite, link(100, 'makeheading')]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('ueberschrift 100: NICHT ausgeführt'));
    expect(a.antwort, contains('100 „ZZ Auswerten" [pflicht]'));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    expect(stand.sperren, isEmpty);
  });

  test('Neuer Eintrag angelegt, keine Antwort beim Setzen der Art: gesperrt', () async {
    doppel.ohneAntwortAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([ueberschrift]), ja: true);
    expect(doppel.schreibversuche, [_seite, link(100, 'makeheading')]);
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(doppel.gelesenNach(1), contains(_seite));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: die Liste ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Fehlerseite beim Zurücklesen: kein verified', () async {
    // Moodle löscht nicht und liefert danach statt der Liste HTTP 500.
    doppel.schreibseiten[_seite] =
        SchreibSeite((_) => doppel.lesenScheitert.add(_seite), wenn: (q) => q.containsKey('action'));
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag([loeschen]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, hasLength(1));
  });

  test('Zweite von drei Aktionen scheitert: kein verified, keine Sperre, keine Wiederholung', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(doppel.schreibversuche.take(2), [_seite, link(2, 'deleteitem')]);
    expect(doppel.schreibversuche.where((s) => s == link(2, 'deleteitem')), hasLength(1));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });

  test('Zweite von drei Aktionen scheitert: die dritte wird nicht versucht', () async {
    doppel.ablehnenAb = 2;
    await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(doppel.schreibversuche, [_seite, link(2, 'deleteitem')]);
  });

  test('Zweite von drei Aktionen scheitert: zurückgelesen und je Aktion berichtet', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(doppel.gelesenNach(2), contains(_seite));
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    // Der zurückgelesene Stand: Eintrag 1 geändert, Eintrag 2 noch da.
    expect(a.antwort, allOf(contains('1 „ZZ Neu geplant" [pflicht]'), contains('2 „ZZ Bauen" [pflicht]')));
  });

  test('Keine Antwort bei der zweiten von drei Aktionen: die dritte wird nicht versucht', () async {
    doppel.ohneAntwortAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(doppel.schreibversuche, [_seite, link(2, 'deleteitem')]);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort bei der zweiten von drei Aktionen: die Liste ist gesperrt', () async {
    doppel.ohneAntwortAb = 2;
    await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Keine Antwort bei der zweiten von drei Aktionen: zurückgelesen und je Aktion berichtet', () async {
    doppel.ohneAntwortAb = 2;
    final a = await stand.mitFreigabe('fortschrittsliste_aendern', auftrag(drei), ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.gelesenNach(2), contains(_seite));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([loeschen]));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben),
        contains(contains('Ohne Freigabe (Bestätigungen: keine): Fortschrittsliste ändern?')));
  });

  group('Fälligkeitsdaten', () {
    test('fortschrittsliste_lesen gibt Fälligkeitsdaten je Eintrag aus', () async {
      doppel.aendern(1, faellig: '2026-05-15', faelligSetzen: true);
      doppel.aendern(3, faellig: '2026-06-01', faelligSetzen: true);
      final antwort = await stand.ohneFreigabe('fortschrittsliste_lesen', {'cmid': listeCmid});
      expect(antwort, contains('1 „ZZ Planen" [pflicht] (fällig 2026-05-15)'));
      expect(antwort, contains('2 „ZZ Bauen" [pflicht]\n'));
      expect(antwort, contains('3 „ZZ Prüfen" [optional] (fällig 2026-06-01)'));
    });

    test('neu mit Datum, aendern setzt, entfernt und behält Datum in einem Aufruf', () async {
      doppel.aendern(1, faellig: '2026-05-10', faelligSetzen: true);
      doppel.aendern(2, faellig: '2026-05-20', faelligSetzen: true);
      final a = await stand.mitFreigabe(
          'fortschrittsliste_aendern',
          auftrag([
            // aendern ohne faellig behält das bestehende Datum.
            {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Planen neu'},
            // aendern mit leerem faellig entfernt das Datum (ohne text zu wiederholen).
            {'art': 'aendern', 'eintrag': 2, 'faellig': ''},
            // aendern nur mit faellig setzt das Datum und behält Text und ID.
            {'art': 'aendern', 'eintrag': 3, 'faellig': '2026-06-15'},
            // neu mit faellig setzt das Datum direkt beim Anlegen.
            {'art': 'neu', 'text': 'ZZ Dokumentieren', 'faellig': '2026-07-01'},
          ]),
          ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintraege, [
        (id: 1, text: 'ZZ Planen neu', zustand: 'pflicht', tiefe: 0, link: '', faellig: '2026-05-10'),
        (id: 2, text: 'ZZ Bauen', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
        (id: 3, text: 'ZZ Prüfen', zustand: 'optional', tiefe: 0, link: '', faellig: '2026-06-15'),
        (id: 100, text: 'ZZ Dokumentieren', zustand: 'pflicht', tiefe: 0, link: '', faellig: '2026-07-01'),
      ]);
      expect(stand.sperren, isEmpty);
    });

    test('Ungültiges Fälligkeitsdatum bricht vor der Freigabe ab', () async {
      final antwort = await stand.ohneFreigabe(
          'fortschrittsliste_aendern',
          auftrag([
            {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-02-30'},
          ]));
      expect(antwort, contains('kein gültiges Kalenderdatum'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Fälligkeitsdatum während der Freigabe von Hand geändert: Abbruch vor dem Schreiben', () async {
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-01'},
        ]),
        ja: true,
        waehrenddessen: () => doppel.aendern(1, faellig: '2026-05-01', faelligSetzen: true),
      );
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    });

    test('Datumsänderung erhält openlinkinnewwindow (target=_blank)', () async {
      doppel.aendern(1, link: 'https://moodle.schule.example/zz');
      doppel.extras[1] = (neuesFenster: true, hatKurslink: false, hatGruppierung: false);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-10'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.extras[1]?.neuesFenster, isTrue);
      expect(doppel.eintrag(1).faellig, '2026-06-10');
    });

    test('Eintrag mit Kursverknüpfung oder Gruppierung wird vor der Freigabe abgelehnt', () async {
      doppel.extras[1] = (neuesFenster: false, hatKurslink: true, hatGruppierung: false);
      doppel.extras[2] = (neuesFenster: false, hatKurslink: false, hatGruppierung: true);
      final a1 = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-10'},
        ]),
      );
      final a2 = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 2, 'faellig': '2026-06-10'},
        ]),
      );
      expect(a1, contains('Kursverknüpfung oder Gruppierung'));
      expect(a2, contains('Kursverknüpfung oder Gruppierung'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Datumsänderung ohne text erhält mehrsprachigen Rohtext und verifiziert ihn', () async {
      const multilang =
          '<span lang="de" class="multilang">ZZ Planen</span><span lang="en" class="multilang">ZZ Planning</span>';
      doppel.aendern(1, text: multilang);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-15'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintrag(1).text, multilang);
      expect(doppel.eintrag(1).faellig, '2026-06-15');
      expect(stand.sperren, isEmpty);
    });

    test('Geht mehrsprachiger Rohtext beim Speichern verloren, meldet die Rückleseprobe verified: false', () async {
      const multilang =
          '<span lang="de" class="multilang">ZZ Planen</span><span lang="en" class="multilang">ZZ Planning</span>';
      doppel.aendern(1, text: multilang);
      final altFormular = doppel.formulare[_seite]!;
      doppel.formulare[_seite] = SeitenFormular((q, felder) {
        altFormular.speichern(q, felder);
        // Simuliert Verlust der Multilang-Tags bei unveränderter <label>-Anzeige.
        doppel.aendern(1, text: 'ZZ Planen');
      }, zeigtSeite: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-15'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, isEmpty);
    });

    test('Rohtext während der Freigabe geändert (bei gleicher Anzeige): Abbruch vor dem Schreiben', () async {
      doppel.aendern(
        1,
        text: '<span lang="de" class="multilang">ZZ Planen</span><span lang="en" class="multilang">ZZ Planning</span>',
      );
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-15'},
        ]),
        ja: true,
        waehrenddessen: () => doppel.aendern(
          1,
          text:
              '<span lang="de" class="multilang">ZZ Planen</span><span lang="en" class="multilang">ZZ Planning neu</span>',
        ),
      );
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    });

    test('Französisches Datumsformat (15 juin 2026): neu und aendern werden sprachunabhängig als verified bestätigt',
        () async {
      doppel.datumsSprache = 'fr';
      doppel.aendern(1, faellig: '2026-06-15', faelligSetzen: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'neu', 'text': 'ZZ Französisch neu', 'faellig': '2026-06-15'},
          {'art': 'aendern', 'eintrag': 2, 'faellig': '2026-06-15'},
          {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Planen FR'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintrag(100).faellig, '2026-06-15');
      expect(doppel.eintrag(2).faellig, '2026-06-15');
      expect(doppel.eintrag(1).faellig, '2026-06-15');
      expect(doppel.eintrag(1).text, 'ZZ Planen FR');
      expect(stand.sperren, isEmpty);
    });

    test('Fehlendes Datumsformular nach dem Schreiben (Datum entfernen): Fehler und Sperre statt verified: true',
        () async {
      doppel.aendern(2, faellig: '2026-05-20', faelligSetzen: true);
      final altSeite = doppel.seiten[_seite]!;
      final altFormular = doppel.formulare[_seite]!;
      var nachSchreiben = false;
      doppel.formulare[_seite] = SeitenFormular((q, felder) {
        altFormular.speichern(q, felder);
        nachSchreiben = true;
      }, zeigtSeite: true);
      doppel.seiten[_seite] = (q) => nachSchreiben && q['action'] == 'edititem'
          ? altSeite({...q}..remove('editdates'))
          : altSeite(q);

      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 2, 'faellig': ''},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, hasLength(1));
    });

    test('Nicht existierende Eintrags-ID im Stapel bricht vor der Freigabe ohne Schreibversuch ab', () async {
      final a1 = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu'},
          {'art': 'aendern', 'eintrag': 999, 'text': 'ZZ Fehlt'},
        ]),
      );
      final a2 = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu'},
          {'art': 'loeschen', 'eintrag': 999},
        ]),
      );
      expect(a1, contains('Eintrag 999 gibt es nicht'));
      expect(a2, contains('Eintrag 999 gibt es nicht'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Gelöschte Eintrags-ID in späterer Aktion desselben Stapels bricht vor der Freigabe ab', () async {
      final antwort = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'loeschen', 'eintrag': 2},
          {'art': 'aendern', 'eintrag': 2, 'text': 'ZZ Spät'},
        ]),
      );
      expect(antwort, contains('bereits durch eine frühere Aktion'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });
  });

  group('Block verschieben', () {
    void zweiBloeckeLaden() {
      doppel.eintraege
        ..clear()
        ..addAll([
          (id: 10, text: 'ZZ Block A', zustand: 'ueberschrift', tiefe: 0, link: '', faellig: null),
          (id: 11, text: 'ZZ A1', zustand: 'pflicht', tiefe: 1, link: '', faellig: '2026-05-05'),
          (id: 12, text: 'ZZ A1a', zustand: 'pflicht', tiefe: 2, link: '', faellig: null),
          (id: 20, text: 'ZZ Block B', zustand: 'ueberschrift', tiefe: 0, link: '', faellig: null),
          (id: 21, text: 'ZZ B1', zustand: 'pflicht', tiefe: 1, link: '', faellig: '2026-05-12'),
          (id: 30, text: 'ZZ Block C', zustand: 'ueberschrift', tiefe: 0, link: '', faellig: null),
        ]);
    }

    test('Block nach oben vor anderen Block verschieben erhält alle IDs, Tiefen und Daten', () async {
      zweiBloeckeLaden();
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'vor': 10},
        ]),
        ja: true,
      );
      expect(a.anfrage.punkte, contains('Block „ZZ Block B" (2 Einträge) vor „ZZ Block A" verschieben'));
      expect(a.antwort, contains('verified: true'));
      expect([for (final e in doppel.eintraege) e.id], [20, 21, 10, 11, 12, 30]);
      expect(doppel.eintrag(21).faellig, '2026-05-12');
      expect(doppel.eintrag(11).faellig, '2026-05-05');
      expect(doppel.eintrag(12).tiefe, 2);
      expect(stand.sperren, isEmpty);
    });

    test('Block nach unten hinter anderen Block verschieben (nach setzt hinter dessen Kinder)', () async {
      zweiBloeckeLaden();
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 10, 'nach': 20},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect([for (final e in doppel.eintraege) e.id], [20, 21, 10, 11, 12, 30]);
      expect(stand.sperren, isEmpty);
    });

    test('Block bereits an Zielposition: keine Schreibanfrage, verified: true', () async {
      zweiBloeckeLaden();
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'nach': 10},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Ziel im eigenen Block bricht vor der Freigabe ab', () async {
      zweiBloeckeLaden();
      final antwort = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 10, 'vor': 11},
        ]),
      );
      expect(antwort, contains('innerhalb des verschobenen Blocks'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Blockverschieben, das fremden Block zerreißt oder Tiefe > 0 an Anfang setzt, bricht vor Freigabe ab', () async {
      zweiBloeckeLaden();
      final zerreisst = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'vor': 11},
        ]),
      );
      expect(zerreisst, contains('fremden Block zerreißen'));

      final anAnfang = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 11, 'vor': 10},
        ]),
      );
      expect(anAnfang, contains('nicht an den Anfang der Liste'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Automatische Einträge (autopopulate): Blockverschieben bricht vor der Freigabe ab', () async {
      zweiBloeckeLaden();
      doppel.hatAutomatischenEintrag = true;
      final antwort = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'vor': 10},
        ]),
      );
      expect(antwort, contains('autopopulate'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Verliert Moodle beim Blockverschieben ein Feld (z. B. Tiefe), stoppt es sofort mit verified: false', () async {
      zweiBloeckeLaden();
      final altHandler = doppel.schreibseiten[_seite]!;
      doppel.schreibseiten[_seite] = SchreibSeite((q) {
        altHandler.tun(q);
        if (q['itemid'] == '20') doppel.aendern(20, tiefe: 1);
      }, wenn: altHandler.wenn, zeigtSeite: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'vor': 10},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('block_verschieben mit weiterer Strukturänderung im selben Aufruf bricht vor Freigabe ab', () async {
      zweiBloeckeLaden();
      final antwort = await stand.ohneFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'einruecken', 'eintrag': 20},
          {'art': 'block_verschieben', 'eintrag': 10, 'nach': 30},
        ]),
      );
      expect(antwort, contains('nicht mit weiteren Strukturänderungen'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Datumsänderung ohne link prüft trotzdem, ob bestehender Link erhalten blieb', () async {
      doppel.aendern(1, link: 'https://moodle.schule.example/zz');
      final altFormular = doppel.formulare[_seite]!;
      doppel.formulare[_seite] = SeitenFormular((q, felder) {
        altFormular.speichern(q, felder);
        doppel.aendern(1, link: '');
      }, zeigtSeite: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'faellig': '2026-06-10'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
    });

    test('Moodle bewegt Eintrag beim Blockverschieben nicht: verified: false, keine Sperre', () async {
      zweiBloeckeLaden();
      doppel.schreibenOhneWirkung = true;
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'block_verschieben', 'eintrag': 20, 'vor': 10},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, isEmpty);
    });
  });

  group('Links und Neues Fenster (#289)', () {
    test('aendern und neu normieren Links ohne Schema wie Moodle (http://)', () async {
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'link': 'moodle.schule.example/material'},
          {'art': 'aendern', 'eintrag': 2, 'link': '  https://moodle.schule.example/seite  '},
          {'art': 'neu', 'text': 'ZZ Mit Link', 'link': 'moodle.schule.example/neu'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintrag(1).link, 'http://moodle.schule.example/material');
      expect(doppel.eintrag(2).link, 'https://moodle.schule.example/seite');
      expect(doppel.eintrag(100).link, 'http://moodle.schule.example/neu');
      expect(stand.sperren, isEmpty);
    });

    test('aendern mit Leerzeichen-Link entfernt Link und openlinkinnewwindow', () async {
      doppel.aendern(1, link: 'https://moodle.schule.example/zz');
      doppel.extras[1] = (neuesFenster: true, hatKurslink: false, hatGruppierung: false);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'link': '   '},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintrag(1).link, isEmpty);
      expect(doppel.extras[1]?.neuesFenster, isFalse);
    });

    test('Verwirft Moodle einen ungültigen Link bei aendern still, meldet die Rückleseprobe verified: false', () async {
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'link': 'javascript:alert(1)'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Link abweichend'));
      expect(stand.sperren, isEmpty);
    });

    test('Verwirft Moodle einen ungültigen Link bei neu still, meldet die Rückleseprobe verified: false und setzt keinen Zustand',
        () async {
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'neu', 'text': 'ZZ Kaputter Link', 'link': 'kein gueltiger link', 'zustand': 'ueberschrift'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Link abweichend'));
      expect(doppel.schreibversuche, [_seite]);
      expect(stand.sperren, isEmpty);
    });

    test('Geht openlinkinnewwindow beim Speichern verloren, meldet die Rückleseprobe verified: false', () async {
      doppel.aendern(1, link: 'https://moodle.schule.example/zz');
      doppel.extras[1] = (neuesFenster: true, hatKurslink: false, hatGruppierung: false);
      final altFormular = doppel.formulare[_seite]!;
      doppel.formulare[_seite] = SeitenFormular((q, felder) {
        altFormular.speichern(q, felder);
        doppel.extras[1] = (neuesFenster: false, hatKurslink: false, hatGruppierung: false);
      }, zeigtSeite: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Neues Fenster abweichend'));
      expect(stand.sperren, isEmpty);
    });

    test('aendern ohne link normalisiert vorhandenen relativen Link nicht um', () async {
      doppel.aendern(1, link: '/mod/page/view.php?id=3');
      final altFormular = doppel.formulare[_seite]!;
      doppel.formulare[_seite] = SeitenFormular((q, felder) {
        altFormular.speichern(q, felder);
        // Simuliert, dass Moodle den unveränderten relativen Link beibehält.
        doppel.aendern(1, link: felder['linkurl']?.last ?? '');
      }, zeigtSeite: true);
      final a = await stand.mitFreigabe(
        'fortschrittsliste_aendern',
        auftrag([
          {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Text geändert'},
        ]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eintrag(1).link, '/mod/page/view.php?id=3');
      expect(stand.sperren, isEmpty);
    });
  });
}
