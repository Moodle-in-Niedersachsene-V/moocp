// bewertungsschema_setzen über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (#230, #231).
// Das Werkzeug schreibt in einem einzigen Formular; den Fall „eine Aktion von
// mehreren scheitert" gibt es hier nicht.
//
// Unter einem Basispfad nennt das Doppel der Falltabelle in Link und
// Formularziel den Pfad ab der Wurzel des Rechners (E40). Wie Moodle mit ganzen
// Adressen antwortet, prüft ein eigener Fall.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/bewertung_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _definition = BewertungDoppel.definition;
const _gesendet = '$_definition?areaid=424';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      group('Falltabelle', () => _faelle(basispfad));
      _ganzeAdressen(basispfad);
    });
  }
}

final _datei = RegExp(r'Texten der Stufen: (.+?\.json)\. Ändern');

/// Liest das Schema wie die KI, ändert die gelesene Datei und gibt den Auftrag
/// für bewertungsschema_setzen zurück.
Future<Map<String, Object?>> _auftrag(SchreibPruefstand stand,
    {String name = aufgabeName, void Function(Map<String, dynamic> schema)? aendern}) async {
  final antwort = await stand.ohneFreigabe('bewertungsschema_lesen', {'cmid': aufgabeCmid});
  final pfad = _datei.firstMatch(antwort)?[1];
  expect(pfad, isNotNull, reason: antwort);
  final datei = File(pfad!);
  final schema = jsonDecode(datei.readAsStringSync()) as Map<String, dynamic>;
  (aendern ?? _umformulieren)(schema);
  datei.writeAsStringSync(jsonEncode(schema));
  return {'cmid': aufgabeCmid, 'name': name, 'datei': pfad};
}

void _umformulieren(Map<String, dynamic> schema) =>
    ((schema['kriterien'] as List).first as Map)['description'] = 'ZZ Gliederung';

void _ganzeAdressen(String basispfad) {
  test('Link und Formularziel als ganze Adressen: gelesen, geschrieben, verified', () async {
    final doppel = BewertungDoppel(basispfad: basispfad, ganzeAdressen: true);
    final stand = await SchreibPruefstand.starten(doppel);
    addTearDown(stand.stoppen);
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [_gesendet]);
  });
}

void _faelle(String basispfad) {
  late BewertungDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = BewertungDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('bewertungsschema_setzen', await _auftrag(stand, name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: false);
    expect(a.anfrage.titel, 'Bewertungsschema ändern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.first, contains('Bewertungsraster der Aufgabe „ZZ Aufgabe" (cmid 104'));
    expect(a.anfrage.vergleich.map((z) => z.text), contains(contains('ZZ Gliederung')));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: in einem Formular geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe(
        'bewertungsschema_setzen',
        await _auftrag(stand, aendern: (s) {
          _umformulieren(s);
          s['beschreibung'] = 'ZZ Beschreibung';
          (s['kriterien'] as List).add({
            'description': 'ZZ Sprache',
            'level': [
              {'definition': 'knapp', 'punkte': '0'},
              {'definition': 'klar', 'punkte': '3'},
            ],
          });
          s['optionen'] = {'alwaysshowdefinition': 'nein'};
        }),
        ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [_gesendet]);
    expect(doppel.kriterien.map((k) => k.text), ['ZZ Gliederung', 'ZZ Sprache']);
    expect(doppel.beschreibung, 'ZZ Beschreibung');
    expect(doppel.vorschau, isFalse);
    expect(stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Kriterium 1, description: „ZZ Aufbau" statt „ZZ Gliederung"'));
    expect(stand.sperren, isEmpty);
  });

  test('Moodle verwirft einen Teil: die Antwort nennt die Abweichung', () async {
    doppel.verwirftBeschreibung = true;
    final a = await stand.mitFreigabe(
        'bewertungsschema_setzen', await _auftrag(stand, aendern: (s) => s['beschreibung'] = 'ZZ Beschreibung'),
        ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Beschreibung weicht ab'));
    expect(stand.sperren, isEmpty);
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(void Function() vonHand) async {
      final a =
          await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('Aufgabe umbenannt', () => abbruch(() => doppel.name = 'ZZ Von Hand'));

    test('Kriterium geändert', () => abbruch(() => doppel.kriteriumAendern('12', 'ZZ Von Hand')));

    test('Option geändert', () => abbruch(() => doppel.vorschau = false));

    test('Bewertungsmethode abgeschaltet', () => abbruch(() => doppel.methode = ''));
  });

  group('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () {
    for (final (seite, name, meldung) in [
      (BewertungDoppel.aufgabenformular, 'Aufgabenformular', 'HTTP 500'),
      (BewertungDoppel.verwaltung, 'Verwaltungsseite', 'Kein Definitionsformular'),
      (BewertungDoppel.definition, 'Definitionsformular', 'Definitionsformular nicht lesbar'),
    ]) {
      test(name, () async {
        final auftrag = await _auftrag(stand);
        doppel.lesenScheitert.add(seite);
        final antwort = await stand.ohneFreigabe('bewertungsschema_setzen', auftrag);
        expect(antwort, contains(meldung));
        expect(doppel.schreibversuche, isEmpty);
        expect(stand.sperren, isEmpty);
      });
    }
  });

  test('Beim Senden abgelehnt: ein Versuch, keine Sperre', () async {
    doppel.ablehnenAb = 1;
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(doppel.schreibversuche, [_gesendet]);
    expect(a.antwort, contains('Moodle hat das Schema nicht angenommen: ZZ abgelehnt'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('Filter vor Moodle weist die Anfrage mit HTTP 403 ab: keine Sperre', () async {
    doppel.ablehnenAb = 1;
    doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });

  for (final (was, status) in [
    ('Meldung ohne Formular (HTTP 200)', HttpStatus.ok),
    ('Serverfehler', HttpStatus.internalServerError),
  ]) {
    test('$was beim Senden: keine belegte Ablehnung, gesperrt', () async {
      // Eine Seite mit Fehlermeldung, aber ohne das Definitionsformular.
      doppel.formulare[_definition] = SeitenFormular((_, _) {});
      doppel.ablehnenAb = 1;
      doppel.ablehnenSeitenStatus = status;
      final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
      expect(doppel.schreibversuche, [_gesendet]);
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, hasLength(1));
    });
  }

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(doppel.schreibversuche, [_gesendet]);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, das Schema ist gesperrt', () async {
    doppel.ohneAntwortAb = 1;
    final auftrag = await _auftrag(stand);
    await stand.mitFreigabe('bewertungsschema_setzen', auftrag, ja: true);
    expect(stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await stand.ohneFreigabe('bewertungsschema_setzen', auftrag);
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(doppel.schreibversuche, [_gesendet]);
    expect(doppel.gelesenNach(1), contains(BewertungDoppel.aufgabenformular));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: das Schema ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('bewertungsschema_setzen', await _auftrag(stand), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    final auftrag = await _auftrag(stand);
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('bewertungsschema_setzen', auftrag);
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben),
        contains(contains('Ohne Freigabe (Bestätigungen: keine): Bewertungsschema ändern?')));
  });

  test('bewertungsschema_lesen bei direkter Bewertung nennt die Optionen der Instanz statt „Bewertungsraster"', () async {
    doppel.methode = '';
    doppel.methodenOptionen = {'': 'Einfache direkte Bewertung', 'guide': 'Bewertungsrichtlinie', 'rubric': 'Rubrik'};
    final antwort = await stand.ohneFreigabe('bewertungsschema_lesen', {'cmid': aufgabeCmid});
    expect(antwort, isNot(contains('Bewertungsraster')));
    expect(antwort, contains('"guide" (Bewertungsrichtlinie), "rubric" (Rubrik)'));
  });

  test('bewertungsschema_lesen bei direkter Bewertung ohne Select fällt sprachunabhängig zurück', () async {
    doppel.methode = '';
    final antwort = await stand.ohneFreigabe('bewertungsschema_lesen', {'cmid': aufgabeCmid});
    expect(antwort, isNot(contains('Bewertungsraster')));
    expect(antwort, contains('"rubric" bzw. "guide"'));
  });

  test('Abgelehnte neue Rubrik: leere NEWID-Zeile zählt nicht als Kriterium und Meldungen sind getrennt', () async {
    doppel.rasterName = '';
    doppel.kriterien
      ..clear()
      ..add((
        id: 'NEWID1',
        text: '',
        stufen: [
          (id: 'NEWID2', text: '', punkte: '0'),
          (id: 'NEWID3', text: '', punkte: '1'),
        ],
      ));
    doppel.ablehnenAb = 1;
    doppel.ablehnenFehlerHtml =
        '<div class="invalid-feedback">Name fehlt<br>Kriterium unvollständig</div>';
    final auftrag = await _auftrag(stand, aendern: (s) {
      s['name'] = 'ZZ Neu';
      s['kriterien'] = [
        {
          'description': 'ZZ Inhalt',
          'level': [
            {'definition': 'fehlt', 'punkte': '0'},
            {'definition': 'gut', 'punkte': '2'},
          ],
        }
      ];
    });
    final a = await stand.mitFreigabe('bewertungsschema_setzen', auftrag, ja: true);
    expect(a.antwort, contains('Zurückgelesen: 0 Kriterien (erwartet 1)'));
    expect(a.antwort, contains('0 Kriterien statt 1'));
    expect(a.antwort, contains('Moodle hat das Schema nicht angenommen: Name fehlt | Kriterium unvollständig.'));
    expect(a.antwort, isNot(contains('Name fehltKriterium unvollständig')));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });
}
