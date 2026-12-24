// test_aendern über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (A3, E37).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/quiz_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late QuizDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = QuizDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen, {String name = testName}) =>
      {'cmid': testCmid, 'name': name, 'aktionen': aktionen};

  const punkte = {'art': 'punkte', 'platz': 1, 'wert': 3};
  const zufall = {'art': 'zufall_hinzufuegen', 'kategorie': 9, 'anzahl': 1};
  const entfernen = {'art': 'entfernen', 'platz': 2};
  const drei = [punkte, zufall, entfernen];

  const rest = '/mod/quiz/edit_rest.php';

  /// Jede Art von Aktion einmal.
  const alle = [
    punkte,
    {'art': 'frage_hinzufuegen', 'frage': 503},
    zufall,
    {'art': 'verschieben', 'platz': 2, 'hinter': 0},
    {'art': 'entfernen', 'platz': 1},
    {'art': 'mischen', 'an': true},
    {'art': 'seiten', 'pro_seite': 0},
    {'art': 'beste_bewertung', 'wert': 'summe'},
  ];

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('test_aendern', auftrag([punkte], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: false);
    expect(a.anfrage.titel, 'Test ändern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: alle Aktionen geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('test_aendern', auftrag(alle), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [
      rest,
      startsWith('/mod/quiz/edit.php?cmid=$testCmid&addquestion=503&addonpage=0&sesskey='),
      'mod_quiz_add_random_questions',
      rest,
      rest,
      rest,
      '/mod/quiz/edit.php',
      '/mod/quiz/edit.php',
    ]);
    expect(doppel.plaetze.map((x) => x.name), ['ZZ Frage B', 'ZZ Frage 503', 'ZZ Zufall']);
    expect(doppel.beste, 4);
    expect(doppel.mischen, isTrue);
    expect(stand.sperren, isEmpty);
  });

  test('Freigegeben: alle Aktionen als ausgeführt berichtet', () async {
    final a = await stand.mitFreigabe('test_aendern', auftrag(alle), ja: true);
    erwarteStatusJeAktion(a.antwort, List.filled(8, AktionsStatus.ausgefuehrt));
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('test_aendern', auftrag([entfernen]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Abweichend: Platz 2 entfernt'));
    expect(stand.sperren, isEmpty);
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(Map<String, Object?> aktion, void Function() vonHand) async {
      final a = await stand.mitFreigabe('test_aendern', auftrag([aktion]), ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('Test umbenannt', () => abbruch(punkte, () => doppel.umbenennen(testCmid, 'ZZ Von Hand')));

    test('Punkte des Platzes geändert', () => abbruch(punkte, () => doppel.aendern(1, punkte: 5)));

    test('anderer Platz entfernt', () => abbruch(punkte, () => doppel.entfernen(2)));
  });

  group('Unbekannte Platznummer: Abbruch vor Freigabe und Schreiben, keine Sperre', () {
    final faelle = <String, List<Map<String, Object?>>>{
      'entfernen': [punkte, {'art': 'entfernen', 'platz': 99}],
      'punkte': [{'art': 'punkte', 'platz': 99, 'wert': 3}],
      'verschieben': [{'art': 'verschieben', 'platz': 99, 'hinter': 0}],
      'verschieben hinter': [{'art': 'verschieben', 'platz': 1, 'hinter': 99}],
      'im selben Aufruf schon entfernt': [entfernen, {'art': 'punkte', 'platz': 2, 'wert': 3}],
      'reihenfolge mit entferntem Platz': [entfernen, {'art': 'reihenfolge', 'plaetze': [2, 1]}],
    };
    for (final fall in faelle.entries) {
      test(fall.key, () async {
        final antwort = await stand.ohneFreigabe('test_aendern', auftrag(fall.value));
        expect(antwort, contains('Platz'));
        expect(doppel.schreibversuche, isEmpty);
        expect(stand.sperren, isEmpty);
      });
    }
  });

  test('reihenfolge nach entfernen nennt nur die verbleibenden Plätze', () async {
    final a = await stand.mitFreigabe(
        'test_aendern',
        auftrag([
          entfernen,
          {'art': 'reihenfolge', 'plaetze': [1]},
        ]),
        ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    doppel.lesenScheitert.add('core_courseformat_get_state');
    final antwort = await stand.ohneFreigabe('test_aendern', auftrag([punkte]));
    expect(antwort, contains('ZZ Fehler beim Lesen'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  group('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () {
    Future<String> senden(Map<String, Object?> aktion) async {
      doppel.ablehnenAb = 1;
      doppel.ablehnenJsonStatus = HttpStatus.forbidden;
      doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
      final a = await stand.mitFreigabe('test_aendern', auftrag([aktion]), ja: true);
      expect(doppel.schreibversuche, hasLength(1));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
      return a.antwort;
    }

    test('Webservice',
        () async => expect(await senden(zufall), contains('mod_quiz_add_random_questions abgelehnt')));

    test('edit_rest.php: Filter antwortet mit 403',
        () async => expect(await senden(punkte), contains('HTTP 403')));

    test('Formular der Testseite',
        () async => expect(await senden({'art': 'beste_bewertung', 'wert': 20}), contains('verified: false')));
  });

  test('A quiz with attempts: Moodle refuses the removal, no lock, its reason as text (#607)', () async {
    // structure::remove_slot calls check_can_be_edited() before any change.
    doppel.jsonFormulare[rest] = JsonFormular((_) => {
          'error': 'ZZ Zu diesem Test gibt es Versuche. (<a href="report.php?id=1">Versuche: 2</a>)',
          'errorcode': 'cannoteditafterattempts',
        });
    final a = await stand.mitFreigabe('test_aendern', auftrag([entfernen]), ja: true);
    expect(a.antwort, contains('ZZ Zu diesem Test gibt es Versuche. (Versuche: 2)'));
    expect(a.antwort, isNot(contains('<a ')));
    expect(a.antwort, isNot(contains('unklar')));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });

  test('Webservice-Fehler nach eingefügtem Zufallsplatz: gesperrt, keine Wiederholung', () async {
    final schreiben = doppel.schreibdienste['mod_quiz_add_random_questions']!;
    doppel.schreibdienste['mod_quiz_add_random_questions'] = (a) {
      schreiben(a);
      throw const MoodleFehlerAntwort(200, [
        {'error': true, 'exception': {'errorcode': 'codingerror', 'message': 'ZZ Fehler nach dem Speichern'}}
      ]);
    };
    final a = await stand.mitFreigabe('test_aendern', auftrag([zufall]), ja: true);
    expect(doppel.plaetze, hasLength(3));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
    await stand.ohneFreigabe('test_aendern', auftrag([zufall]));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Webservice mit HTTP 500 und Erfolgsdaten: unklar, keine Wiederholung', () async {
    final schreiben = doppel.schreibdienste['mod_quiz_add_random_questions']!;
    doppel.schreibdienste['mod_quiz_add_random_questions'] = (a) {
      schreiben(a);
      throw const MoodleFehlerAntwort(500, [
        {'error': false, 'data': null}
      ]);
    };
    final a = await stand.mitFreigabe('test_aendern', auftrag([zufall]), ja: true);
    expect(doppel.plaetze, hasLength(3));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
    expect(doppel.schreibversuche, hasLength(1));
  });

  for (final status in [200, 500]) {
    test('edit_rest.php Fehler mit HTTP $status nach dem Speichern: Ausgang unklar', () async {
      final schreiben = doppel.jsonFormulare[rest]!.speichern;
      doppel.jsonFormulare[rest] = JsonFormular((f) {
        schreiben(f);
        throw MoodleFehlerAntwort(status, {'error': 'ZZ Fehler nach dem Speichern'});
      });
      final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
      expect(doppel.plaetze.first.punkte, 3);
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, hasLength(1));
      expect(doppel.schreibversuche, [rest]);
    });
  }

  test('edit.php Fehler mit HTTP 404 nach dem Einfügen: kein verified und gesperrt', () async {
    final schreiben = doppel.schreibseiten['/mod/quiz/edit.php']!;
    doppel.schreibseiten['/mod/quiz/edit.php'] = SchreibSeite((q) {
      schreiben.tun(q);
      throw const MoodleFehlerAntwort(404, '<div class="errorbox">ZZ Fehler nach dem Speichern</div>');
    }, wenn: schreiben.wenn);
    final a = await stand.mitFreigabe('test_aendern', auftrag([{'art': 'frage_hinzufuegen', 'frage': 503}]), ja: true);
    expect(doppel.plaetze, hasLength(3));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
  });

  test('Punkte: Rücklesestand widerspricht der Erfolgsantwort, keine Bestätigung', () async {
    doppel.jsonFormulare[rest] = JsonFormular((f) {
      doppel.aendern(1, punkte: 2);
      return {'instancemaxmark': '3,00', 'newsummarks': '4,00'};
    });
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
    expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend:'), contains('2 Punkte')));
    expect(stand.sperren, isEmpty);
  });

  for (final (was, frage, seite) in [('Frage', '504', '1'), ('Seite', '503', '2')]) {
    test('Einfügen: falsche $was wird nicht bestätigt', () async {
      final schreiben = doppel.schreibseiten['/mod/quiz/edit.php']!;
      doppel.schreibseiten['/mod/quiz/edit.php'] = SchreibSeite(
          (q) => schreiben.tun({...q, 'addquestion': frage, 'addonpage': seite}), wenn: schreiben.wenn);
      final a = await stand.mitFreigabe(
          'test_aendern', auftrag([{'art': 'frage_hinzufuegen', 'frage': 503, 'seite': 1}]), ja: true);
      expect(doppel.plaetze, hasLength(3));
      expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend:')));
      expect(stand.sperren, isEmpty);
    });
  }

  test('Einfügen ohne Seite bei voller letzter Seite: neue Seite, bestätigt', () async {
    doppel.jeSeite = 1;
    final a = await stand.mitFreigabe('test_aendern', auftrag([{'art': 'frage_hinzufuegen', 'frage': 503}]), ja: true);
    expect(doppel.plaetze.last.seite, 3);
    expect(a.antwort, contains('verified: true'));
  });

  test('Verschieben hinter einen Platz, die leere Seite entfällt: bestätigt', () async {
    final a = await stand.mitFreigabe(
        'test_aendern', auftrag([{'art': 'verschieben', 'platz': 1, 'hinter': 2}]), ja: true);
    expect(doppel.plaetze.map((x) => (x.id, x.seite)), [(2, 1), (1, 1)]);
    expect(a.antwort, contains('verified: true'));
  });

  test('Zufallsfragen: Kategorie als nicht geprüft genannt', () async {
    final a = await stand.mitFreigabe('test_aendern', auftrag([zufall]), ja: true);
    expect(a.antwort, allOf(contains('verified: true'), contains('Nicht geprüft: Kategorie')));
  });

  test('Zufallsfragen auf falscher Seite werden nicht bestätigt', () async {
    final schreiben = doppel.schreibdienste['mod_quiz_add_random_questions']!;
    doppel.schreibdienste['mod_quiz_add_random_questions'] = (a) => schreiben({...a, 'addonpage': 2});
    final a = await stand.mitFreigabe('test_aendern', auftrag([{...zufall, 'seite': 1}]), ja: true);
    expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend:')));
    expect(stand.sperren, isEmpty);
  });

  test('Verschieben: richtige Position auf falscher Seite wird nicht bestätigt', () async {
    final schreiben = doppel.jsonFormulare[rest]!.speichern;
    doppel.jsonFormulare[rest] = JsonFormular((f) {
      final antwort = schreiben(f);
      doppel.aendern(2, seite: 2);
      return antwort;
    });
    final a = await stand.mitFreigabe(
        'test_aendern', auftrag([{'art': 'verschieben', 'platz': 2, 'hinter': 0, 'seite': 1}]), ja: true);
    expect(doppel.plaetze.first.id, 2);
    expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend:')));
    expect(stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, der Test ist gesperrt', () async {
    doppel.ohneAntwortAb = 1;
    await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
    expect(stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await stand.ohneFreigabe('test_aendern', auftrag([punkte]));
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: der Test ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('test_aendern', auftrag([punkte]), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen nach mehreren Schritten: kein verified', () async {
    doppel.ruecklesenAbreissenAb = 2;
    final a = await stand.mitFreigabe('test_aendern', auftrag([punkte, entfernen]), ja: true);
    expect(doppel.schreibversuche, [rest, rest]);
    expect(doppel.gelesenNach(2), ['/mod/quiz/edit.php']);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Zweite von drei Aktionen scheitert: die dritte wird nicht versucht', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('test_aendern', auftrag(drei), ja: true);
    expect(doppel.schreibversuche, [rest, 'mod_quiz_add_random_questions']);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('Zweite von drei Aktionen scheitert: zurückgelesen und je Aktion berichtet', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('test_aendern', auftrag(drei), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(doppel.schreibversuche, hasLength(2));
    expect(doppel.gelesenNach(2), contains('/mod/quiz/edit.php'));
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    // Der zurückgelesene Stand: neue Punkte an Platz 1, Platz 2 noch da.
    expect(a.antwort, allOf(contains('„ZZ Frage A" · 3 P.'), contains('„ZZ Frage B" · 2 P.')));
  });

  group('Reihenfolge, ein Schritt aus mehreren Anfragen', () {
    const reihenfolge = {'art': 'reihenfolge', 'plaetze': [2, 1]};

    test('Freigegeben: umsortiert, Seitenaufteilung wiederhergestellt, verified', () async {
      final a = await stand.mitFreigabe('test_aendern', auftrag([reihenfolge]), ja: true);
      expect(doppel.schreibversuche, [rest, rest, '/mod/quiz/edit.php']);
      expect(a.antwort, allOf(contains('verified: true'), contains('Seitenaufteilung (1 je Seite) wiederhergestellt')));
      expect(doppel.plaetze.map((x) => (x.id, x.seite)), [(2, 1), (1, 2)]);
      expect(stand.sperren, isEmpty);
    });

    test('mittendrin abgelehnt: zurückgelesen, nicht verified, keine Sperre', () async {
      doppel.ablehnenAb = 2;
      doppel.ablehnenJsonStatus = HttpStatus.forbidden;
      final a = await stand.mitFreigabe('test_aendern', auftrag([reihenfolge]), ja: true);
      expect(doppel.schreibversuche, [rest, rest]);
      expect(doppel.gelesenNach(2), contains('/mod/quiz/edit.php'));
      expect(a.antwort, allOf(contains('verified: false'), contains('HTTP 403'), contains('Test cmid')));
      expect(stand.sperren, isEmpty);
      expect(a.antwort, allOf(contains('Abweichend:'), contains('Seitenaufteilung')));
    });

    test('ohne Antwort mittendrin: gesperrt, keine Wiederholung', () async {
      doppel.ohneAntwortAb = 2;
      final a = await stand.mitFreigabe('test_aendern', auftrag([reihenfolge]), ja: true);
      expect(doppel.schreibversuche, [rest, rest]);
      expect(a.antwort, contains('aendern_status'));
      expect(stand.sperren, hasLength(1));
    });

    test('Seitenwiederherstellung abgelehnt: Abweichung im Teilbericht, keine Sperre', () async {
      doppel
        ..ablehnenAb = 3
        ..ablehnenSeitenStatus = HttpStatus.forbidden;
      final a = await stand.mitFreigabe('test_aendern', auftrag([reihenfolge]), ja: true);
      expect(doppel.schreibversuche, [rest, rest, '/mod/quiz/edit.php']);
      expect(doppel.plaetze.map((p) => p.id), [2, 1]);
      expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend: Seitenaufteilung')));
      expect(stand.sperren, isEmpty);
    });
  });

  group('HTTP-Fehler der Testseite', () {
    const beste = {'art': 'beste_bewertung', 'wert': 20};

    test('403: abgelehnt, keine Sperre', () async {
      doppel
        ..ablehnenAb = 1
        ..ablehnenSeitenStatus = HttpStatus.forbidden;
      final a = await stand.mitFreigabe('test_aendern', auftrag([beste]), ja: true);
      expect(a.antwort, allOf(contains('verified: false'), contains('HTTP 403')));
      expect(stand.sperren, isEmpty);
    });

    test('500: Ausgang unklar, gesperrt', () async {
      doppel
        ..ablehnenAb = 1
        ..ablehnenSeitenStatus = HttpStatus.internalServerError;
      final a = await stand.mitFreigabe('test_aendern', auftrag([beste]), ja: true);
      expect(a.antwort, allOf(contains('verified: false'), contains('HTTP 500')));
      expect(stand.sperren, hasLength(1));
    });
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('test_aendern', auftrag([punkte]));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Test ändern?')));
  });
}
