// Seitenumbrüche, Testabschnitte und die Bedingung zur vorigen Frage (#567),
// über MCP gegen das Moodle-Doppel: test_lesen und test_aendern.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/quiz_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  test('Positivliste: nur genau diese Anfragen', () {
    final z = MoodleZugang(Protokoll());
    bool post(Map<String, String> f) => z.erlaubt('POST', Uri.parse('https://m.example/mod/quiz/edit_rest.php'),
        [...{'id': '1', 'quizid': '7', 'courseid': '2', 'sesskey': 'abc', ...f}.entries]);
    const platz = {'class': 'resource'}, abschnitt = {'class': 'section'};
    for (final f in [
      {...platz, 'field': 'updatepagebreak', 'value': '1'},
      {...platz, 'field': 'updatepagebreak', 'value': '2'},
      {...platz, 'field': 'updatedependency', 'value': '0'},
      {...platz, 'field': 'updatedependency', 'value': '1'},
      {...abschnitt, 'field': 'updatesectiontitle', 'newheading': 'ZZ'},
      {...abschnitt, 'action': 'DELETE'},
    ]) {
      expect(post(f), isTrue, reason: '$f');
    }
    for (final f in [
      {...platz, 'field': 'updatepagebreak', 'value': '3'},
      {...platz, 'field': 'updatepagebreak'},
      {...platz, 'field': 'updatedependency', 'value': '2'},
      {...platz, 'field': 'move', 'value': '1'},
      {...platz, 'field': 'move', 'newheading': 'ZZ'},
      {...abschnitt, 'field': 'updatesectiontitle'},
      {...abschnitt, 'field': 'updatesectiontitle', 'newheading': 'ZZ', 'value': '1'},
      {...abschnitt, 'field': 'updatepagebreak', 'value': '1'},
      {...abschnitt, 'action': 'DELETE', 'field': 'updatesectiontitle', 'newheading': 'ZZ'},
      {...platz, 'field': 'deletemultiple'},
    ]) {
      expect(post(f), isFalse, reason: '$f');
    }
    bool get(String q) => z.erlaubt('GET', Uri.parse('https://m.example/mod/quiz/edit.php?$q'));
    expect(get('cmid=5&addsectionatpage=2&sesskey=abc'), isTrue);
    expect(get('cmid=5&addsectionatpage=2'), isFalse);
    expect(get('cmid=5&addsectionatpage=x&sesskey=abc'), isFalse);
    expect(get('cmid=5&addsectionatpage=2&sesskey=abc&remove=1'), isFalse);
  });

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

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen) =>
      {'cmid': testCmid, 'name': testName, 'aktionen': aktionen};

  Future<String> ausfuehren(List<Map<String, Object?>> aktionen) async {
    final a = await stand.mitFreigabe('test_aendern', auftrag(aktionen), ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    return a.antwort;
  }

  /// Abbruch vor Freigabe und erstem Schreiben, ohne Sperre.
  Future<void> abgewiesen(Map<String, Object?> aktion, String grund) async {
    final antwort = await stand.ohneFreigabe('test_aendern', auftrag([aktion]));
    expect(antwort, contains(grund));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  }

  Future<String> lesen() => stand.ohneFreigabe('test_lesen', {'cmid': testCmid});

  void zweiterAbschnitt() => doppel.abschnitte.add((id: 6, name: 'ZZ Teil 2', mischen: false, ab: 2));

  test('test_lesen nennt Testabschnitte mit Überschrift und Seite und die Bedingung', () async {
    zweiterAbschnitt();
    doppel.bedingungen.add(2);
    final text = await lesen();
    expect(text, contains('(Testabschnitt 5), ab Seite 1'));
    expect(text, contains('(Testabschnitt 6 „ZZ Teil 2"), ab Seite 2'));
    expect(text, contains('· 502 · erst nach der vorigen Frage'));
    expect(text, isNot(contains('· 501 · erst nach')));
  });

  test('Überschriften: & bleibt &, ohne Überschrift leer (sr-only wie visually-hidden)', () async {
    zweiterAbschnitt();
    doppel.abschnitte.last = (id: 6, name: 'A & B', mischen: false, ab: 2);
    for (final klasse in ['visually-hidden', 'sr-only']) {
      doppel.versteckt = klasse;
      final text = await lesen();
      expect(text, contains('(Testabschnitt 5), ab Seite 1'), reason: klasse);
      expect(text, contains('(Testabschnitt 6 „A & B"), ab Seite 2'), reason: klasse);
    }
  });

  group('Seitenumbruch', () {
    test('entfernen und wieder setzen, zurückgelesen', () async {
      var antwort = await ausfuehren([
        {'art': 'seitenumbruch', 'platz': 1, 'an': false},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.plaetze.map((x) => x.seite), [1, 1]);

      antwort = await ausfuehren([
        {'art': 'seitenumbruch', 'platz': 1, 'an': true},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.plaetze.map((x) => x.seite), [1, 2]);
    });

    test('ist schon so: Moodle bekommt nichts (ein zweites Trennen verschöbe die Seiten)', () async {
      final antwort = await ausfuehren([
        {'art': 'seitenumbruch', 'platz': 1, 'an': true},
      ]);
      expect(antwort, contains('war schon so'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('hinter der letzten Frage gibt es keinen', () =>
        abgewiesen({'art': 'seitenumbruch', 'platz': 2, 'an': true}, 'letzten'));

    test('vor einem Testabschnitt lässt er sich nicht entfernen', () async {
      zweiterAbschnitt();
      await abgewiesen({'art': 'seitenumbruch', 'platz': 1, 'an': false}, 'Testabschnitt');
    });

    test('nicht bei Versuchen', () async {
      doppel.hatVersuche = true;
      await abgewiesen({'art': 'seitenumbruch', 'platz': 1, 'an': false}, 'Versuche');
    });

    test('Moodle meldet Erfolg ohne Wirkung: Abweichung', () async {
      doppel.schreibenOhneWirkung = true;
      final antwort = await ausfuehren([
        {'art': 'seitenumbruch', 'platz': 1, 'an': false},
      ]);
      expect(antwort, contains('verified: false'));
      expect(antwort, contains('Abweichend: Seitenumbruch'));
    });
  });

  group('Testabschnitte', () {
    test('anlegen mit Überschrift', () async {
      final antwort = await ausfuehren([
        {'art': 'abschnitt_anlegen', 'seite': 2, 'name': 'ZZ Neu'},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.abschnitte.map((a) => (a.name, a.ab)), [('', 1), ('ZZ Neu', 2)]);
      expect(doppel.schreibversuche.first, startsWith('/mod/quiz/edit.php?cmid=$testCmid&addsectionatpage=2&sesskey='));
    });

    test('anlegen: nur ab einer vorhandenen Seite ohne Abschnittsbeginn, mit Überschrift', () async {
      await abgewiesen({'art': 'abschnitt_anlegen', 'seite': 1, 'name': 'ZZ'}, 'Seite 1');
      await abgewiesen({'art': 'abschnitt_anlegen', 'seite': 3, 'name': 'ZZ'}, 'Seite 3');
      await abgewiesen({'art': 'abschnitt_anlegen', 'seite': 2}, 'name');
      zweiterAbschnitt();
      await abgewiesen({'art': 'abschnitt_anlegen', 'seite': 2, 'name': 'ZZ'}, 'beginnt schon');
    });

    test('umbenennen mit dem jetzigen Namen', () async {
      zweiterAbschnitt();
      final antwort = await ausfuehren([
        {'art': 'abschnitt_umbenennen', 'abschnitt': 6, 'name': 'ZZ Teil 2', 'neuer_name': 'ZZ Teil B'},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.abschnitte.last.name, 'ZZ Teil B');
    });

    test('falscher Name, unbekannte Nummer, spitze Klammern: nichts geschieht', () async {
      zweiterAbschnitt();
      await abgewiesen({'art': 'abschnitt_umbenennen', 'abschnitt': 6, 'name': 'ZZ X', 'neuer_name': 'Y'}, 'heißt');
      await abgewiesen({'art': 'abschnitt_loeschen', 'abschnitt': 6, 'name': 'ZZ X'}, 'heißt');
      await abgewiesen({'art': 'abschnitt_loeschen', 'abschnitt': 99, 'name': ''}, '99');
      await abgewiesen(
          {'art': 'abschnitt_umbenennen', 'abschnitt': 6, 'name': 'ZZ Teil 2', 'neuer_name': 'a <b>'}, '<');
    });

    test('löschen: die Fragen bleiben', () async {
      zweiterAbschnitt();
      final antwort = await ausfuehren([
        {'art': 'abschnitt_loeschen', 'abschnitt': 6, 'name': 'ZZ Teil 2'},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.abschnitte.map((a) => a.id), [5]);
      expect(doppel.plaetze, hasLength(2));
    });

    test('den ersten Testabschnitt kann Moodle nicht löschen', () =>
        abgewiesen({'art': 'abschnitt_loeschen', 'abschnitt': 5, 'name': ''}, 'erste'));

    test('reihenfolge bei mehreren Testabschnitten wird abgewiesen', () async {
      zweiterAbschnitt();
      await abgewiesen({'art': 'reihenfolge', 'plaetze': [2, 1]}, 'Testabschnitte');
    });

    test('seiten rechnet mit dem Seitenbeginn je Testabschnitt', () async {
      zweiterAbschnitt();
      final antwort = await ausfuehren([
        {'art': 'seiten', 'pro_seite': 0},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.plaetze.map((x) => x.seite), [1, 2]);
    });

    test('die einzige Frage eines Testabschnitts: weder entfernen noch verschieben', () async {
      zweiterAbschnitt();
      await abgewiesen({'art': 'entfernen', 'platz': 2}, 'einzige Frage');
      await abgewiesen({'art': 'verschieben', 'platz': 1, 'hinter': 2}, 'einzige Frage');
    });

    test('nach abschnitt_loeschen ist die Frage wieder entfernbar', () async {
      zweiterAbschnitt();
      final antwort = await ausfuehren([
        {'art': 'abschnitt_loeschen', 'abschnitt': 6, 'name': 'ZZ Teil 2'},
        {'art': 'entfernen', 'platz': 2},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.plaetze, hasLength(1));
    });

    test('erst durch Schritt 1 allein im Abschnitt: Abschnitt angelegt, Entfernen abgewiesen, keine Sperre', () async {
      final antwort = await ausfuehren([
        {'art': 'abschnitt_anlegen', 'seite': 2, 'name': 'ZZ Neu'},
        {'art': 'entfernen', 'platz': 2},
      ]);
      expect(antwort, contains('einzige Frage'));
      expect(doppel.plaetze, hasLength(2));
      expect(stand.sperren, isEmpty);
    });

    test('reihenfolge nach abschnitt_anlegen: Abschnitt angelegt, Umsortieren abgewiesen, keine Sperre', () async {
      final antwort = await ausfuehren([
        {'art': 'abschnitt_anlegen', 'seite': 2, 'name': 'ZZ Neu'},
        {'art': 'reihenfolge', 'plaetze': [2, 1]},
      ]);
      expect(antwort, contains('mehreren Testabschnitten'));
      expect(doppel.plaetze.map((x) => x.id), [1, 2]);
      expect(stand.sperren, isEmpty);
    });

    test('Umbruch und Abschnitt in einem Aufruf', () async {
      doppel.aendern(2, seite: 1);
      final antwort = await ausfuehren([
        {'art': 'seitenumbruch', 'platz': 1, 'an': true},
        {'art': 'abschnitt_anlegen', 'seite': 2, 'name': 'ZZ Neu'},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.abschnitte.last.ab, 2);
    });
  });

  group('Bedingung zur vorigen Frage', () {
    test('setzen und aufheben, zurückgelesen', () async {
      var antwort = await ausfuehren([
        {'art': 'bedingung', 'platz': 2, 'an': true},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.bedingungen, {2});

      antwort = await ausfuehren([
        {'art': 'bedingung', 'platz': 2, 'an': false},
      ]);
      expect(antwort, contains('verified: true'));
      expect(doppel.bedingungen, isEmpty);
    });

    test('nicht bei der ersten Frage', () => abgewiesen({'art': 'bedingung', 'platz': 1, 'an': true}, 'vorige'));

    test('nicht, wenn die vorige Frage nicht während des Versuchs abschließbar ist', () async {
      doppel.sofortAbschliessbar = false;
      await abgewiesen({'art': 'bedingung', 'platz': 2, 'an': true}, 'während des Versuchs');
    });
  });
}
