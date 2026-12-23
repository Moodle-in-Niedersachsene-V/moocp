// befragung_lesen und befragung_aendern über MCP gegen das Moodle-Doppel (#26).
// Antworten liest die App nie; gibt es welche, ändert, ordnet und löscht sie
// keine Fragen.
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

  test('Lesen nennt Typ, Text, Pflicht, Kurzname und Optionen', () async {
    final antwort = await stand.ohneFreigabe('befragung_lesen', {'cmid': befragungCmid});
    expect(antwort, contains('ZZ Ja oder nein?'));
    expect(antwort, contains('ja_nein'));
    expect(antwort, contains('auswahl_eine'));
    expect(antwort, contains('Rot'));
    expect(antwort, contains('zwischentext'));
    expect(antwort, isNot(contains('999')), reason: 'Der Löschbereich zählt nicht.');
  });

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben; die Frage zum Löschen nennt den Text', () async {
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([loeschen]), ja: false);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), contains('ZZ Wahl eins'));
    expect(a.antwort, abgelehnt);
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Neue Frage: angelegt und zurückgelesen', () async {
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([neu]), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.fragen.last.felder['allchoices'], 'A\nB\nC');
    expect(doppel.fragen.last.felder['length'], '1');
    expect(doppel.fragen.last.felder['precise'], '2');
    expect(doppel.fragen.last.felder['required'], 'y');
    expect(doppel.fragen.last.felder['content'], '<p>ZZ Was?</p>');
    expect(stand.sperren, isEmpty);
  });

  test('Ändern, Ordnen, Löschen und Seitenumbruch ohne Antworten', () async {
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

  group('Gibt es Antworten, bleibt alles stehen', () {
    for (final aktion in [aendern, loeschen, ordnen]) {
      test('${aktion['art']}: Abbruch vor dem Schreiben', () async {
        doppel.antworten.add(1);
        final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([aktion]));
        expect(antwort, contains('Antworten'));
        expect(antwort, isNot(contains('1 Antwort')), reason: 'Keine Zahl der Antworten an die KI.');
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('auch wenn das Einstellungsformular es so zeigt', () async {
      doppel.gesperrtAnonym = '1';
      final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen]));
      expect(antwort, contains('Antworten'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('nach der Freigabe eingetroffene Antworten brechen auch ab', () async {
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([loeschen]), ja: true,
          waehrenddessen: () => doppel.antworten.add(1));
      expect(a.antwort, contains('Antworten'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Neue Fragen dürfen trotzdem dazu', () async {
      doppel.antworten.add(1);
      final a = await stand.mitFreigabe('befragung_aendern', auftrag([neu]), ja: true);
      expect(a.antwort, contains('verified: true'));
    });
  });

  test('Lässt sich nicht feststellen, ob es Antworten gibt: Abbruch', () async {
    doppel.bestaetigungErsatz = '<div>ZZ unerwartet</div>';
    final antwort = await stand.ohneFreigabe('befragung_aendern', auftrag([loeschen]));
    expect(antwort, contains('nicht sicher'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Eine bedingte Frage wird genannt und nicht geändert', () async {
    doppel.frage(2).bedingung = 'Übergeordnete Frage: q1->Ja';
    final gelesen = await stand.ohneFreigabe('befragung_lesen', {'cmid': befragungCmid});
    expect(gelesen, contains('q1->Ja'));
    final antwort = await stand.ohneFreigabe(
        'befragung_aendern', auftrag([const {'art': 'frage_aendern', 'frage': 2, 'text': 'ZZ'}]));
    expect(antwort, contains('Bedingung'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Löschen einer Frage, an der andere hängen, nennt sie in der Freigabe', () async {
    doppel.abhaengige[1] = 'Position 5 (dep)';
    final a = await stand.mitFreigabe('befragung_aendern', auftrag([const {'art': 'loeschen', 'frage': 1}]), ja: false);
    expect(a.anfrage.punkte.join('\n'), contains('Position 5 (dep)'));
  });

  test('Nicht gemessene Fragetypen und Code im Text werden abgelehnt', () async {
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

  test('Neu angelegt ist die Befragung anonym, und die Freigabe sagt es', () async {
    final a = await stand.mitFreigabe('aktivitaet_anlegen', {...anlegen, 'sichtbar': true}, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Antworten anonym'));
    expect(doppel.angelegt.single['respondenttype'], 'anonymous');
  });

  test('Vorlagen und das Aufräumen alter Antworten bietet die App nicht an', () async {
    for (final e in [
      const {'create': 'public-7'},
      const {'removeafter': '1'},
    ]) {
      await stand.ohneFreigabe('aktivitaet_anlegen', {...anlegen, 'einstellungen': e});
    }
    expect(doppel.angelegt, isEmpty);
  });
}
