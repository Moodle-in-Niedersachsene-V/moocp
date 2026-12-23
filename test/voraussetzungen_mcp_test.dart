// voraussetzungen_lesen und voraussetzungen_setzen über MCP gegen das
// Moodle-Doppel (#566): Freigabe abgelehnt, erfolgreich, Stand geändert,
// unklarer Ausgang -- und was das Werkzeug an der Bedingung selbst prüft.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/verfuegbarkeit_init.dart';
import 'package:moocp/moodle/voraussetzungen.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';
import 'hilfen/voraussetzungen_doppel.dart';

const _speichern = '/course/modedit.php';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
  _baum();
}

void _faelle(String basispfad) {
  late VoraussetzungenDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = VoraussetzungenDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> operationen, {String name = seiteName}) =>
      {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid, 'name': name, 'operationen': operationen};

  Map<String, Object?> gruppeA() => {
    'aktion': 'hinzufuegen',
    'bedingung': {'art': 'gruppe', 'gruppe': 'ZZ Gruppe A'},
  };

  Object? gespeichert() => doppel.voraussetzungen.isEmpty ? null : jsonDecode(doppel.voraussetzungen);

  Map<String, Object?> fuer(int cmid, String name) =>
      {'kurs': MoodleDoppel.kurs, 'cmid': cmid, 'name': name, 'operationen': [gruppeA()]};

  String vorgangsnummer(String antwort) => RegExp(r'aendern_status\(vorgang: "([^"]+)"').firstMatch(antwort)!.group(1)!;

  group('andere Ziele und Arten', () {
    test('Forum: Voraussetzungen lassen sich speichern, übrige Werte bleiben', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', fuer(forumCmid, 'ZZ Forum'), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, [_speichern]);
      expect(doppel.weitere, 'ZZ Wert');
    });

    for (final (cmid, name, was) in [
      (seiteCmid, seiteName, 'Textseite mit hochgezähltem revision'),
      (aufgabeCmid, 'ZZ Aufgabe', 'Aufgabe mit neuer Entwurfsnummer in introattachments'),
    ]) {
      test('$was: verified', () async {
        final a = await stand.mitFreigabe('voraussetzungen_setzen', fuer(cmid, name), ja: true);
        expect(a.antwort, contains('verified: true'));
        expect(doppel.schreibversuche, [_speichern]);
      });
    }

    test('Abschnitt über abschnitt_id', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', {
        'kurs': MoodleDoppel.kurs,
        'abschnitt_id': abschnittId,
        'name': abschnittName,
        'operationen': [gruppeA()],
      }, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, ['/course/editsection.php']);
    });

    test('Verlorene Felder: verified false', () async {
      doppel.speichernVerliert = true;
      final a = await stand.mitFreigabe('voraussetzungen_setzen', fuer(forumCmid, 'ZZ Forum'), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('weitere'));
    });

    test('Gruppenwahl: verlorene Gruppenauswahl ist kein verified', () async {
      doppel.speichernVerliert = true;
      final a = await stand.mitFreigabe('voraussetzungen_setzen', fuer(wahlCmid, 'ZZ Wahl'), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Gruppenauswahl'));
    });

    test('selbst verborgen angelegt: auf Stufe mittel keine Freigabe (E20)', () async {
      stand.zugang.selbstAngelegt.add(seiteCmid);
      final antwort = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]));
      expect(antwort, contains('verified: true'));
    });

    for (final angekommen in [true, false]) {
      test('aendern_status nach unklarem Ausgang, ${angekommen ? 'angekommen' : 'nicht angekommen'}', () async {
        doppel.ohneAntwortAb = 1;
        doppel.ohneAntwortWendetAn = angekommen;
        final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
        final status = await stand.ohneFreigabe('aendern_status', {'vorgang': vorgangsnummer(a.antwort)});
        if (angekommen) {
          expect(status, contains('verified: true'));
          expect(stand.sperren, isEmpty);
        } else {
          expect(status, contains('Ausgangsstand unverändert'));
          expect(stand.sperren, hasLength(1));
        }
        expect(doppel.schreibversuche, hasLength(1));
      });
    }
  });

  group('voraussetzungen_lesen', () {
    test('zeigt keine Voraussetzungen und das Angebot mit Nummern und Namen', () async {
      final text = await stand.ohneFreigabe('voraussetzungen_lesen', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      expect(text, contains('keine Voraussetzungen'));
      expect(text, contains('ZZ Gruppe A (Nr. 1)'));
      expect(text, contains('„ZZ Test" (Nr. 31)'));
      expect(text, contains('„Die vorige Aktivität" (Nr. -1)'));
      expect(text, contains('E-Mail-Adresse (email)'));
      expect(text, contains('Arten aus Plugins: zusatz'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('zeigt vorhandene Bedingungen in Worten mit ihrer Stelle', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 2},
          {
            'op': '|',
            'c': [
              {'type': 'completion', 'cm': 102, 'e': 2},
              {'type': 'zusatz', 'x': 1},
            ],
          },
        ],
        'showc': [false, true],
      });
      final text = await stand.ohneFreigabe('voraussetzungen_lesen', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      expect(text, contains('1 Gruppe: ZZ Gruppe B (Nr. 2) -- wenn nicht erfüllt: verborgen'));
      expect(text, contains('2.1 Abschluss: „ZZ Blatt" (Nr. 102) ist bestanden'));
      expect(text, contains('2.2 Art „zusatz" (dieser moocp unbekannt, bleibt unverändert)'));
    });
  });

  group('Namen der Teilnehmenden in Gruppennamen (#569)', () {
    Future<String> lesen() =>
        stand.ohneFreigabe('voraussetzungen_lesen', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});

    test('Bedingung und Angebot zeigen bei einem Treffer nur die Nummer', () async {
      doppel.teilnehmende = ['Bea ZZ Muster', 'Ina Gruppierung'];
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 2},
          {'type': 'grouping', 'id': 10},
        ],
        'showc': [true, true],
      });
      final text = await lesen();
      expect(text, contains('1 Gruppe: Gruppe Nr. 2 (Name zurückgehalten)'));
      expect(text, contains('2 Gruppierung: Gruppierung Nr. 10 (Name zurückgehalten)'));
      expect(text, contains('Gruppen: Gruppe Nr. 1 (Name zurückgehalten), Gruppe Nr. 2 (Name zurückgehalten)'));
      expect(text, contains('Gruppierungen: Gruppierung Nr. 10 (Name zurückgehalten)'));
      expect(text, isNot(matches(RegExp('ZZ Gruppe|ZZ Gruppierung|Muster|Bea|Ina'))));
    });

    test('Teilnehmende nicht lesbar: alle Namen zurückgehalten', () async {
      doppel.teilnehmende = null;
      final text = await lesen();
      expect(text, isNot(matches(RegExp('ZZ Gruppe|ZZ Gruppierung'))));
      expect(text, contains('Gruppe Nr. 1 (Name zurückgehalten)'));
    });

    test('die Fehlermeldung zu einer unbekannten Gruppe nennt keine Treffer', () async {
      doppel.teilnehmende = ['Bea Gruppe'];
      final a = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppe', 'gruppe': 99}},
      ]));
      expect(a, contains('Möglich: Gruppe Nr. 1 (Name zurückgehalten)'));
      expect(a, isNot(contains('ZZ Gruppe')));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Setzen nach Nummer: Dialog nennt den Namen, die Antwort nicht', () async {
      doppel.teilnehmende = ['Bea Gruppe'];
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppe', 'gruppe': 1}},
      ]), ja: true);
      expect(a.anfrage.punkte.join('\n'), contains('ZZ Gruppe A (Nr. 1)'));
      expect(a.antwort, contains('Gruppe Nr. 1 (Name zurückgehalten)'));
      expect(a.antwort, isNot(contains('ZZ Gruppe')));
    });
  });

  group('voraussetzungen_setzen', () {
    test('Abgelehnte Freigabe: nichts wird geschrieben', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: false);
      expect(a.anfrage.titel, 'Voraussetzungen ändern?');
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Freigegeben: Gruppe nach Name hinzugefügt, zurückgelesen, verified', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(a.antwort, contains('ZZ Gruppe A (Nr. 1)'));
      expect(doppel.schreibversuche, [_speichern]);
      expect(gespeichert(), {
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
        ],
        'showc': [true],
      });
      expect(stand.sperren, isEmpty);
    });

    test('Vorhandenes und Unbekanntes bleiben; das Neue kommt dazu, ODER mit verborgener Anzeige', () async {
      final vorher = {
        'op': '|',
        'c': [
          {'type': 'zusatz', 'wert': [1, 2]},
          {'type': 'date', 'd': '>=', 't': 1700000000},
        ],
        'show': true,
      };
      doppel.voraussetzungen = jsonEncode(vorher);
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppierung', 'gruppierung': 'ZZ Gruppierung'}},
        {'aktion': 'anzeige', 'anzeige': 'verborgen'},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(gespeichert(), {
        'op': '|',
        'c': [
          ...vorher['c'] as List,
          {'type': 'grouping', 'id': 10},
        ],
        'show': false,
      });
    });

    test('ändern und entfernen einer einzelnen Bedingung, NICHT-Menge', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
          {'type': 'grade', 'id': 31, 'min': 50},
        ],
        'showc': [true, false],
      });
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'aendern', 'nr': '1', 'bedingung': {'art': 'gruppe', 'gruppe': 2}},
        {'aktion': 'entfernen', 'nr': '2'},
        {'aktion': 'hinzufuegen', 'menge': {'op': 'nicht_oder'}},
        {'aktion': 'hinzufuegen', 'in': '2', 'bedingung': {'art': 'datum', 'richtung': 'bis', 'zeit': '2026-12-24T08:00:00+01:00'}},
        {'aktion': 'hinzufuegen', 'in': '2', 'bedingung': {'art': 'profil', 'feld': 'Klasse', 'operator': 'isempty'}},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(gespeichert(), {
        'op': '&',
        'c': [
          {'type': 'group', 'id': 2},
          {
            'op': '!|',
            'c': [
              {'type': 'date', 'd': '<', 't': 1798095600},
              {'type': 'profile', 'op': 'isempty', 'cf': 'klasse'},
            ],
          },
        ],
        'showc': [true, true],
      });
    });

    test('Wechsel der Verknüpfung stellt die Anzeige um; verschiedene bisherige Anzeigen verlangen eine Angabe', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
          {'type': 'group', 'id': 2},
        ],
        'showc': [true, false],
      });
      final fehler = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'verknuepfung', 'op': 'oder'},
      ]));
      expect(fehler, contains('Gib anzeige an'));
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'verknuepfung', 'op': 'oder', 'anzeige': 'grau'},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect((gespeichert()! as Map)['show'], true);
      expect((gespeichert()! as Map).containsKey('showc'), isFalse);
    });

    test('verknuepfung ohne Wechsel der Anzeigeart wendet anzeige an', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
        ],
        'showc': [true],
      });
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'verknuepfung', 'op': 'nicht_oder', 'anzeige': 'verborgen'},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect((gespeichert()! as Map)['showc'], [false]);
    });

    test('verknuepfung, dann hinzufuegen im selben Aufruf', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
        ],
        'showc': [true],
      });
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'verknuepfung', 'op': 'nicht_oder', 'anzeige': 'verborgen'},
        gruppeA(),
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect((gespeichert()! as Map)['showc'], [false, true]);
    });

    test('anzeige, dann entfernen im selben Aufruf', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
          {'type': 'group', 'id': 2},
        ],
        'showc': [true, true],
      });
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'anzeige', 'anzeige': 'verborgen'},
        {'aktion': 'entfernen', 'nr': '1'},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect((gespeichert()! as Map)['showc'], [false]);
    });

    test('Werte persönlicher Profilfelder: in der Freigabe sichtbar, nie in der Antwort (A1)', () async {
      const wert = 'e.mustermann@schule.example';
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'profil', 'feld': 'email', 'operator': 'isequalto', 'wert': wert}},
      ]), ja: true);
      expect(a.anfrage.punkte.join('\n'), contains(wert));
      expect(a.antwort, contains('Wert gesetzt, nicht gezeigt'));
      expect(a.antwort, isNot(contains(wert)));
      final gelesen = await stand.ohneFreigabe('voraussetzungen_lesen', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      expect(gelesen, contains('Wert gesetzt, nicht gezeigt'));
      expect(gelesen, isNot(contains(wert)));
    });

    group('aktivitaet_lesen, abschnitt_lesen und aendern zeigen den Wert nicht (A1, #579)', () {
      const wert = 'e.mustermann@schule.example';
      const anderer = 'erika.mustermann@schule.example';
      String baum(String v, {String feld = 'email'}) => jsonEncode({
        'op': '&',
        'c': [
          {'type': 'profile', 'op': 'isequalto', 'sf': feld, 'v': v},
        ],
        'showc': [true],
      });

      String ordnerAus(String antwort) => RegExp(r'^Ordner: (.+)$', multiLine: true).firstMatch(antwort)!.group(1)!;

      Future<String> lesen() => stand.ohneFreigabe('aktivitaet_lesen', {'cmid': seiteCmid});

      /// Alles, was im gelesenen Ordner liegt: Die KI kann jede Datei öffnen.
      String ordnerInhalt(String ordner) => [
        for (final f in Directory(ordner).listSync(recursive: true).whereType<File>()) f.readAsStringSync(),
      ].join('\n');

      /// Die Voraussetzungen, wie die KI sie in einstellungen.json liest.
      String gelesenerBaum(String ordner) =>
          (jsonDecode(File('$ordner/einstellungen.json').readAsStringSync()) as List)
              .firstWhere((e) => e['schluessel'] == 'availabilityconditionsjson')['wert'] as String;

      Map<String, Object?> aendern(String ordner, String json) =>
          {'ordner': ordner, 'einstellungen': {'availabilityconditionsjson': json}};

      setUp(() => doppel.voraussetzungen = baum(wert));

      test('Übersicht, einstellungen.json und der Ordner nennen ihn nicht', () async {
        final antwort = await lesen();
        expect(antwort, contains('Wert gesetzt, nicht gezeigt'));
        expect(antwort, isNot(contains(wert)));
        expect(ordnerInhalt(ordnerAus(antwort)), isNot(contains(wert)));
      });

      test('abschnitt_lesen ebenso', () async {
        final antwort = await stand.ohneFreigabe('abschnitt_lesen', {'abschnitt_id': abschnittId});
        expect(antwort, contains('Wert gesetzt, nicht gezeigt'));
        expect(antwort, isNot(contains(wert)));
        expect(ordnerInhalt(ordnerAus(antwort)), isNot(contains(wert)));
      });

      test('Felder ohne Personenbezug bleiben lesbar', () async {
        doppel.voraussetzungen = baum('ZZ 10a', feld: 'institution');
        expect(await lesen(), contains('ZZ 10a'));
      });

      test('aendern mit dem maskierten Baum: Der Wert bleibt in Moodle erhalten, verified', () async {
        final ordner = ordnerAus(await lesen());
        final neu = jsonDecode(gelesenerBaum(ordner)) as Map;
        neu['showc'] = [false];
        final a = await stand.mitFreigabe('aendern', aendern(ordner, jsonEncode(neu)), ja: true);
        expect(a.antwort, contains('verified: true'));
        expect(a.antwort, isNot(contains(wert)));
        expect(jsonDecode(doppel.voraussetzungen), jsonDecode(baum(wert).replaceFirst('[true]', '[false]')));
        expect(a.anfrage.punkte.join('\n'), contains(wert));
        expect(ordnerInhalt(ordner), isNot(contains(wert)));
      });

      test('aendern: Nur der verborgene Wert in Moodle geändert -> nichts überschrieben', () async {
        final ordner = ordnerAus(await lesen());
        final maskiert = gelesenerBaum(ordner);
        doppel.voraussetzungen = baum(anderer);
        final antwort = await stand.ohneFreigabe('aendern', aendern(ordner, maskiert.replaceFirst('[true]', '[false]')));
        expect(antwort, contains('wurde in Moodle seit dem Lesen geändert'));
        expect(antwort, isNot(contains(wert)));
        expect(antwort, isNot(contains(anderer)));
        expect(doppel.schreibversuche, isEmpty);
      });

      test('aendern: Moodle speichert einen anderen Wert -> verified false', () async {
        final ordner = ordnerAus(await lesen());
        final maskiert = gelesenerBaum(ordner);
        doppel.speichertAnders = (gesendet) => gesendet.replaceFirst(wert, anderer);
        final a = await stand.mitFreigabe('aendern', aendern(ordner, maskiert.replaceFirst('[true]', '[false]')), ja: true);
        expect(a.antwort, contains('verified: false'));
        expect(a.antwort, isNot(contains(wert)));
        expect(a.antwort, isNot(contains(anderer)));
      });

      test('aendern mit kaputtem JSON samt Marke speichert nichts', () async {
        final ordner = ordnerAus(await lesen());
        final kaputt = gelesenerBaum(ordner).replaceFirst('}', '');
        final antwort = await stand.ohneFreigabe('aendern', aendern(ordner, kaputt));
        expect(antwort, contains('kein gültiges JSON'));
        expect(antwort, contains('Nichts gespeichert'));
        expect(antwort, isNot(contains(wert)));
        expect(doppel.schreibversuche, isEmpty);
      });

      test('Verschachtelte Menge: Wert verborgen und beim Zurückschreiben erhalten', () async {
        doppel.voraussetzungen = jsonEncode({
          'op': '&',
          'c': [
            {'op': '|', 'c': [jsonDecode(baum(wert))['c'][0]]},
          ],
          'showc': [true],
        });
        final vorher = doppel.voraussetzungen;
        final antwort = await lesen();
        expect(antwort, contains('Wert gesetzt, nicht gezeigt'));
        expect(antwort, isNot(contains(wert)));
        final ordner = ordnerAus(antwort);
        expect(ordnerInhalt(ordner), isNot(contains(wert)));
        final neu = gelesenerBaum(ordner).replaceFirst('[true]', '[false]');
        final a = await stand.mitFreigabe('aendern', aendern(ordner, neu), ja: true);
        expect(a.antwort, contains('verified: true'));
        expect(a.antwort, isNot(contains(wert)));
        expect(jsonDecode(doppel.voraussetzungen), jsonDecode(vorher.replaceFirst('[true]', '[false]')));
      });

      test('Die Marke lässt sich nicht in ein lesbares Feld verschieben', () async {
        final ordner = ordnerAus(await lesen());
        final antwort = await stand.ohneFreigabe(
          'aendern',
          aendern(ordner, gelesenerBaum(ordner).replaceFirst('"email"', '"institution"')),
        );
        expect(antwort, contains('Nichts gespeichert'));
        expect(antwort, isNot(contains(wert)));
        expect(doppel.schreibversuche, isEmpty);
      });

      test('aendern_status nach unklarem Ausgang bestätigt den Stand', () async {
        final ordner = ordnerAus(await lesen());
        doppel.ohneAntwortAb = 1;
        doppel.ohneAntwortWendetAn = true;
        final neu = gelesenerBaum(ordner).replaceFirst('[true]', '[false]');
        final a = await stand.mitFreigabe('aendern', aendern(ordner, neu), ja: true);
        final status = await stand.ohneFreigabe('aendern_status', {'vorgang': vorgangsnummer(a.antwort)});
        expect(status, contains('verified: true'));
      });
    });

    test('Bewertung wird in Prozent genannt', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'bewertung', 'bewertung': 31, 'min': 50}},
      ]), ja: true);
      expect(a.antwort, contains('mindestens 50 %'));
    });

    test('Alles entfernen: keine Voraussetzungen', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
        ],
        'showc': [true],
      });
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'entfernen', 'nr': '1'},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(a.antwort, contains('keine Voraussetzungen'));
    });

    test('Schon so: nichts gefragt, nichts geschrieben', () async {
      doppel.voraussetzungen = jsonEncode({
        'op': '&',
        'c': [
          {'type': 'group', 'id': 1},
        ],
        'showc': [true],
      });
      final antwort = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'aendern', 'nr': '1', 'bedingung': {'art': 'gruppe', 'gruppe': 1}},
      ]));
      expect(antwort, contains('nichts geändert'));
      expect(doppel.schreibversuche, isEmpty);
    });

    group('Fehler vor der Freigabe: nichts gefragt, nichts geschrieben', () {
      Future<String> fehler(List<Map<String, Object?>> ops, {String name = seiteName}) async {
        final antwort = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag(ops, name: name));
        expect(doppel.schreibversuche, isEmpty);
        expect(stand.sperren, isEmpty);
        expect(antwort, isNot(contains('verified: true')));
        return antwort;
      }

      test('anzeige an einer Untermenge', () async {
        doppel.voraussetzungen = jsonEncode({
          'op': '&',
          'c': [
            {'op': '|', 'c': [{'type': 'group', 'id': 1}]},
          ],
          'showc': [true],
        });
        expect(await fehler([{'aktion': 'verknuepfung', 'nr': '1', 'op': 'und', 'anzeige': 'verborgen'}]),
            contains('obersten Ebene'));
      });
      test('Bewertung außerhalb von 0 bis 100 Prozent', () async {
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'art': 'bewertung', 'bewertung': 31, 'min': 150}},
          ]),
          contains('Prozentwerte'),
        );
      });
      test('vorige Aktivität nur, wenn das Formular sie anbietet', () async {
        doppel.angebot = {...doppel.angebot, 'completion': ['availability_completion', true, [<Object?>[]], '0']};
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'art': 'abschluss', 'aktivitaet': 'vorige'}},
          ]),
          contains('Nr. -1 gibt es hier nicht'),
        );
      });
      test('falscher Name', () async => expect(await fehler([gruppeA()], name: 'ZZ Anders'), contains('ZZ Anders')));
      test('unbekannte Gruppe nennt die möglichen', () async {
        final a = await fehler([
          {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppe', 'gruppe': 'ZZ Nope'}},
        ]);
        expect(a, allOf(contains('ZZ Nope'), contains('ZZ Gruppe A (Nr. 1)')));
      });
      test('Nummer, die es nicht gibt', () async {
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppierung', 'gruppierung': 99}},
          ]),
          contains('Nr. 99 gibt es hier nicht'),
        );
      });
      test('Stelle, die es nicht gibt', () async {
        expect(await fehler([{'aktion': 'entfernen', 'nr': '3'}]), contains('Nr. 3 gibt es nicht'));
      });
      test('Datum ohne Zeitzone wird nicht geraten', () async {
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'art': 'datum', 'richtung': 'ab', 'zeit': '2026-12-24 08:00'}},
          ]),
          contains('Zeitzone'),
        );
      });
      test('Art, die das Formular nicht anbietet', () async {
        doppel.angebot = {...doppel.angebot}..remove('grouping');
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppierung', 'gruppierung': 10}},
          ]),
          contains('nicht angeboten'),
        );
      });
      test('Art aus einem Plugin nur als roh, und nur wenn angeboten', () async {
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'bedingung': {'roh': {'type': 'unbekannt'}}},
          ]),
          contains('keine angebotene Art aus einem Plugin'),
        );
      });
      test('leere Menge bleibt nicht stehen', () async {
        expect(
          await fehler([
            {'aktion': 'hinzufuegen', 'menge': {'op': 'oder'}},
          ]),
          contains('Menge ohne Bedingung'),
        );
      });
    });

    test('Art aus einem Plugin lässt sich als roh anlegen', () async {
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([
        {'aktion': 'hinzufuegen', 'bedingung': {'roh': {'type': 'zusatz', 'wert': 3}}},
      ]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(((gespeichert()! as Map)['c'] as List).single, {'type': 'zusatz', 'wert': 3});
    });

    group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
      test('die Voraussetzungen wurden inzwischen von Hand geändert', () async {
        final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true,
            waehrenddessen: () => doppel.voraussetzungen = jsonEncode({
                  'op': '&',
                  'c': [
                    {'type': 'group', 'id': 2},
                  ],
                  'showc': [true],
                }));
        expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
        expect(a.antwort, isNot(contains('verified: true')));
        expect(stand.sperren, isEmpty);
      });

      test('die Aktivität wurde inzwischen umbenannt', () async {
        final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true,
            waehrenddessen: () => doppel.umbenennen(seiteCmid, 'ZZ Von Hand'));
        expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
        expect(stand.sperren, isEmpty);
      });
    });

    test('Moodle lehnt ab: nichts gespeichert, keine Sperre', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
      expect(doppel.schreibversuche, [_speichern]);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(doppel.voraussetzungen, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, keine Wiederholung', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, hasLength(1));
      final zweite = await stand.ohneFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]));
      expect(zweite, contains('aendern_status'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('Moodle meldet Erfolg ohne Wirkung: verified false', () async {
      doppel.schreibenOhneWirkung = true;
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('weichen vom Gewollten ab'));
    });

    test('Moodle speichert etwas anderes als gesendet: verified false', () async {
      doppel.speichertAnders = (_) => '';
      final a = await stand.mitFreigabe('voraussetzungen_setzen', auftrag([gruppeA()]), ja: true);
      expect(a.antwort, contains('verified: false'));
    });
  });
}

void _baum() {
  group('Baum und Angebot ohne Moodle', () {
    test('baumKanon ist unabhängig von der Reihenfolge der Schlüssel; ein leerer Baum ist leer', () {
      expect(baumKanon({'op': '&', 'c': [], 'showc': []}), '');
      expect(
        baumKanon({'c': [{'type': 'group', 'id': 1}], 'op': '&', 'showc': [true]}),
        baumKanon({'op': '&', 'showc': [true], 'c': [{'id': 1, 'type': 'group'}]}),
      );
    });

    test('ein JSON, das kein Baum ist, bricht ab', () {
      expect(() => baumLesen('[1]'), throwsA(anything));
      expect(() => baumLesen('{"op":"x","c":[]}'), throwsA(anything));
      expect(baumLesen('  ')['c'], isEmpty);
    });

    test('ohne Angebot lässt sich keine Bedingung anlegen', () {
      expect(
        () => operationenAnwenden(baumLesen(''), [
          {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppe'}},
        ], null),
        throwsA(anything),
      );
    });

    test('ohne Gruppennummer: irgendeine Gruppe', () {
      final a = voraussetzungsangebotLesen(
        'M.core_availability.form.init({"group":["availability_group",true,[[{"id":1,"name":"G"}]],"0"]})',
      );
      final b = operationenAnwenden(baumLesen(''), [
        {'aktion': 'hinzufuegen', 'bedingung': {'art': 'gruppe'}},
      ], a);
      expect((b['c'] as List).single, {'type': 'group'});
      expect(baumText(b, a), contains('irgendeine Gruppe'));
    });
  });
}
