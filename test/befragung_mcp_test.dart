// befragung_lesen and befragung_aendern over MCP against the Moodle double (#26).
// The app never reads responses; if there are any, it changes, reorders and
// deletes no questions.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/befragung_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late BefragungDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = BefragungDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen, {String name = befragungName}) =>
      {'cmid': befragungCmid, 'name': name, 'aktionen': aktionen};

  const neu = {'art': 'frage_neu', 'typ': 'auswahl_mehrere', 'text': 'ZZ Was?', 'optionen': ['A', 'B', 'C'],
      'mindestens': 1, 'hoechstens': 2, 'pflicht': true};
  const aendern = {'art': 'frage_aendern', 'frage': 1, 'text': '<p>ZZ Geändert?</p>'};
  const loeschen = {'art': 'loeschen', 'frage': 2};
  const ordnen = {'art': 'ordnen', 'reihenfolge': [2, 1, 3]};

  test('reading names type, text, required, short name and options', () async {
    final antwort = await stand.ohneFreigabe('befragung_lesen', {'cmid': befragungCmid});
    expect(antwort, contains('ZZ Ja oder nein?'));
    expect(antwort, contains('ja_nein'));
    expect(antwort, contains('auswahl_eine'));
    expect(antwort, contains('Rot'));
    expect(antwort, contains('zwischentext'));
    expect(antwort, isNot(contains('999')), reason: 'The recycle bin does not count.');
  });

  test('wrong name: nothing is asked or written', () async {
    final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('rejected approval: nothing is written; the deletion prompt names the text', () async {
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([loeschen]), ja: false);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), contains('ZZ Wahl eins'));
    expect(a.antwort, abgelehnt);
    expect(doppel.schreibversuche, isEmpty);
  });

  test('new question: created and read back', () async {
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([neu]), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.fragen.last.felder['allchoices'], 'A\nB\nC');
    expect(doppel.fragen.last.felder['length'], '1');
    expect(doppel.fragen.last.felder['precise'], '2');
    expect(doppel.fragen.last.felder['required'], 'y');
    expect(doppel.fragen.last.felder['content'], '<p>ZZ Was?</p>');
    expect(stand.sperren, isEmpty);
  });

  test('change, reorder, delete and page break without responses', () async {
    for (final aktionen in [
      [aendern],
      [ordnen],
      [loeschen],
      [const {'art': 'frage_neu', 'typ': 'seitenumbruch'}],
    ]) {
      final a = await stand.mitFreigabe('befragung_aendern', auftrag(aktionen), ja: true);
      expect(a.antwort, contains('verified: true'), reason: '$aktionen');
    }
    expect(doppel.frage(1).felder['content'], '<p>ZZ Geändert?</p>');
    expect(doppel.frage(1).felder['name'], 'q1');
    expect(doppel.frage(1).felder['required'], 'y');
    expect([for (final f in doppel.fragen) f.typ], [1, 100, 99]);
  });

  group('fields the output does not show are compared too', () {
    for (final (typ, feld, name) in [
      (8, 'precise', 'Skalenmodus'),
      (3, 'precise', 'Antwortformat'),
      (1, 'length', 'Ausrichtung'),
    ]) {
      ZzFrage frage() => ZzFrage(1, typ, felder: {
            'name': 'q1',
            'required': 'y',
            'content': '<p>ZZ Frage</p>',
            if (typ == 8) 'allchoices': 'Rot',
            'length': '5',
            'precise': '1',
          });

      test('lost on saving (type $typ, $feld): verified: false names it', () async {
        doppel.fragen[0] = frage();
        doppel.verliert.add(feld);
        final a = await stand.mitFreigabe('befragung_aendern', auftrag([aendern]), ja: true);
        expect(a.antwort, contains('verified: false'));
        expect(a.antwort, contains(name));
      });

      test('changed during the approval (type $typ, $feld): aborts', () async {
        doppel.fragen[0] = frage();
        final a = await stand.mitFreigabe('befragung_aendern', auftrag([aendern]), ja: true,
            waehrenddessen: () => doppel.frage(1).felder = {...doppel.frage(1).felder, feld: '2'});
        expect(a.antwort, contains('Nichts geändert'));
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('extradata turning from empty into 0 on the first save is no deviation', () async {
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([aendern]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.frage(1).felder['extradata'], '0');
    });

    test('new labels of a scale are expected', () async {
      doppel.fragen[0] = ZzFrage(1, 8, felder: {
        'name': 'q1', 'required': 'y', 'content': '<p>ZZ Frage</p>', 'allchoices': 'Rot',
        'length': '2', 'precise': '0', 'allnameddegrees': '1=ja\n2=nein',
      });
      final a = await stand.mitFreigabe('befragung_aendern',
          auftrag([const {'art': 'frage_aendern', 'frage': 1, 'beschriftungen': ['gut', 'mittel', 'schlecht']}]), ja: true);
      expect(a.antwort, contains('verified: true'));
    });
  });

  group('with responses everything stays', () {
    for (final aktion in [aendern, loeschen, ordnen]) {
      test('${aktion['art']}: aborts before writing', () async {
        doppel.antworten.add(1);
        final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([aktion]));
        expect(antwort, contains('Antworten'));
        expect(antwort, isNot(contains('1 Antwort')), reason: 'No number of responses for the AI.');
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('also when only the settings form shows it', () async {
      doppel.gesperrtAnonym = '1';
      final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen]));
      expect(antwort, contains('Antworten'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('responses arriving after the approval abort too', () async {
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([loeschen]), ja: true,
          waehrenddessen: () => doppel.antworten.add(1));
      expect(a.antwort, contains('Antworten'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('new questions may still be added', () async {
      doppel.antworten.add(1);
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([neu]), ja: true);
      expect(a.antwort, contains('verified: true'));
    });
  });

  test('unclear whether there are responses: abort', () async {
    doppel.bestaetigungErsatz = '<div>ZZ unerwartet</div>';
    final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen]));
    expect(antwort, contains('nicht sicher'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('a dependent question is named and not changed', () async {
    doppel.frage(2).bedingung = 'Übergeordnete Frage: q1->Ja';
    final gelesen = await stand.ohneFreigabe('befragung_lesen', {'cmid': befragungCmid});
    expect(gelesen, contains('q1->Ja'));
    final antwort = await stand.ohneFreigabe(
        'befragung_aendern', auftrag([const {'art': 'frage_aendern', 'frage': 2, 'text': 'ZZ'}]));
    expect(antwort, contains('Bedingung'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('the app does not change the options of a question others depend on', () async {
    doppel.abhaengige[2] = 'Position 5 (dep)';
    final antwort = await stand.ohneFreigabe('befragung_aendern',
        auftrag([const {'art': 'frage_aendern', 'frage': 2, 'optionen': ['Blau', 'Rot']}]));
    expect(antwort, contains('Position 5 (dep)'));
    expect(doppel.schreibversuche, isEmpty);
    final text = await stand.mitFreigabe('befragung_aendern',
        auftrag([const {'art': 'frage_aendern', 'frage': 2, 'text': 'ZZ neu'}]), ja: true);
    expect(text.antwort, contains('verified: true'));
  });

  test('reorder: a page break removed by Moodle is a deviation', () async {
    doppel.fragen.insert(1, ZzFrage(7, 99));
    doppel.raeumtUmbrueche = true;
    final a = await stand.mitFreigabe(
        'befragung_aendern', auftrag([const {'art': 'ordnen', 'reihenfolge': [1, 2, 3, 7]}]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Seitenumbruch 7'));
  });

  test('a refused reorder is not an unclear outcome', () async {
    for (final code in ['reorderdependency', 'reordermismatch', 'reorderpagebreakfirst']) {
      doppel.ablehnenAb = doppel.schreibversuche.length + 1;
      doppel.ablehnenCode = code;
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([ordnen]), ja: true);
      expect(a.antwort, isNot(contains('unklar')), reason: code);
      expect(stand.sperren, isEmpty, reason: code);
    }
  });

  test('responses arriving during a batch stop the next deletion', () async {
    doppel.nachLoeschen = () => doppel.antworten.add(1);
    final a = await stand.mitFreigabe(
        'befragung_aendern', auftrag([loeschen, const {'art': 'loeschen', 'frage': 1}]), ja: true);
    expect(a.antwort, contains('Antworten'));
    expect([for (final f in doppel.fragen) f.id], [1, 3]);
  });

  test('deleting a question others depend on names them in the approval', () async {
    doppel.abhaengige[1] = 'Position 5 (dep)';
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([const {'art': 'loeschen', 'frage': 1}]), ja: false);
    expect(a.anfrage.punkte.join('\n'), contains('Position 5 (dep)'));
  });

  test('unmeasured question types and code in the text are refused', () async {
    for (final aktion in [
      const {'art': 'frage_neu', 'typ': 'schieberegler', 'text': 'ZZ'},
      const {'art': 'frage_neu', 'typ': 'ja_nein', 'text': '<script>x()</script>'},
      const {'art': 'frage_neu', 'typ': 'ja_nein', 'text': 'ZZ', 'optionen': ['A']},
    ]) {
      final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([aktion]));
      expect(antwort, isNot(contains('verified: true')), reason: '$aktion');
    }
    expect(doppel.schreibversuche, isEmpty);
  });

  const anlegen = {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'typ': 'questionnaire', 'name': 'ZZ Neu'};

  test('a new questionnaire is anonymous, and the approval says so', () async {
    final a = await stand.mitFreigabe('aktivitaet_anlegen', {...anlegen, 'sichtbar': true}, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Antworten anonym'));
    expect(doppel.angelegt.single['respondenttype'], 'anonymous');
  });

  test('anonymity is decided by the form value, also for the label', () async {
    for (final (wert, satz) in [('Anonym', 'Antworten anonym'), ('Vollständiger Name', 'NICHT anonym')]) {
      final a = await stand.mitFreigabe(
          'aktivitaet_anlegen', {...anlegen, 'sichtbar': true, 'einstellungen': {'respondenttype': wert}}, ja: false);
      expect(a.anfrage.punkte.join('\n'), contains(satz), reason: wert);
    }
  });

  test('the app offers neither templates nor the cleanup of old responses', () async {
    for (final e in [
      const {'create': 'public-7'},
      const {'removeafter': '1'},
    ]) {
      await stand.ohneFreigabe('aktivitaet_anlegen', {...anlegen, 'einstellungen': e});
    }
    expect(doppel.angelegt, isEmpty);
  });
}
