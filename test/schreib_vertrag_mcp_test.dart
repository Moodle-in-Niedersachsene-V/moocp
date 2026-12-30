// Jedes Schreibwerkzeug besteht denselben Vertrag (#645). Die Fälle und die
// Regeln für einen Eintrag stehen in hilfen/schreib_vertrag.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/befragung_doppel.dart';
import 'hilfen/board_doppel.dart';
import 'hilfen/database_doppel.dart';
import 'hilfen/feedback_doppel.dart';
import 'hilfen/lesson_doppel.dart';
import 'hilfen/fortschrittsliste_doppel.dart';
import 'hilfen/glossar_doppel.dart';
import 'hilfen/karten_doppel.dart';
import 'hilfen/lightbox_gallery_doppel.dart';
import 'hilfen/schreib_vertrag.dart';

void main() {
  for (final v in [_board, _kanban, _befragung, _fortschrittsliste, _feedback, _lektion, _datenbank, _glossar, _karte, _galerie]) {
    pruefeVertrag(v);
  }
}

final _karte = Vertrag(
  werkzeug: 'lernlandkarte_aendern',
  cmid: mapCmid,
  name: mapName,
  aufbau: () {
    final d = KartenDoppel();
    return (
      doppel: d,
      vonHand: () => d.svg = d.svg.replaceFirst('cx="100"', 'cx="110"'),
      mehrfachStand: () {},
    );
  },
  // Each entry is a changed place; the tool writes the map in one request.
  auftrag: (orte) => {'cmid': mapCmid, 'name': mapName, 'karte': {'orte': orte}},
  wege: {'Formular': {'id': 'p0', 'x': 200}},
  zwei: [{'id': 'p0', 'x': 200}, {'id': 'p2', 'x': 350}],
  mehrfach: [{'id': 'p0', 'x': 200}],
  ohne: {
    Fall.teilausfall: 'ein Auftrag speichert die Karte in einer Anfrage',
    Fall.mehrereAmSelbenObjekt: 'ein Auftrag speichert die Karte in einer Anfrage',
  },
);

final _board = Vertrag(
  werkzeug: 'board_aendern',
  cmid: boardCmid,
  name: boardName,
  aufbau: () {
    final d = BoardDoppel();
    return (
      doppel: d,
      vonHand: () => d.aendern(1, name: 'ZZ Von Hand'),
      mehrfachStand: () => expect((d.spalten.first.name, d.spalten.first.gesperrt), ('ZZ Zuletzt', true)),
    );
  },
  wege: {
    'Dienst': {'art': 'spalte_loeschen', 'spalte': 2},
    'Formular': {'art': 'spalte_umbenennen', 'spalte': 1, 'name': 'ZZ Neu'},
    'Anlege-Formular': {'art': 'spalte_neu', 'name': 'ZZ Neu'},
  },
  zwei: [
    {'art': 'spalte_umbenennen', 'spalte': 1, 'name': 'ZZ Neu'},
    {'art': 'spalte_loeschen', 'spalte': 2},
  ],
  mehrfach: [
    {'art': 'spalte_umbenennen', 'spalte': 1, 'name': 'ZZ Erst'},
    {'art': 'spalte_sperren', 'spalte': 1, 'gesperrt': true},
    {'art': 'spalte_umbenennen', 'spalte': 1, 'name': 'ZZ Zuletzt'},
  ],
);

final _kanban = Vertrag(
  werkzeug: 'kanban_aendern',
  cmid: kanbanCmid,
  name: kanbanName,
  aufbau: () {
    final d = KanbanDoppel();
    return (
      doppel: d,
      vonHand: () => d.karteAendern(11, titel: 'ZZ Von Hand'),
      mehrfachStand: () {
        expect(d.spalten.last.karten.single, (id: 11, titel: 'ZZ Zuletzt', beschreibung: 'ZZ Text'));
      },
    );
  },
  wege: {
    'Dienst': {'art': 'karte_loeschen', 'karte': 12},
    'Dynamisches Formular': {'art': 'spalte_umbenennen', 'spalte': 2, 'titel': 'ZZ Neu'},
    'Anlegen und Benennen': {'art': 'karte_neu', 'spalte': 1, 'titel': 'ZZ Neu'},
  },
  zwei: [
    {'art': 'karte_aendern', 'karte': 11, 'titel': 'ZZ Neu'},
    {'art': 'karte_loeschen', 'karte': 12},
  ],
  mehrfach: [
    {'art': 'karte_aendern', 'karte': 11, 'titel': 'ZZ Erst', 'beschreibung': 'ZZ Text'},
    {'art': 'karte_verschieben', 'karte': 11, 'spalte': 2},
    {'art': 'karte_aendern', 'karte': 11, 'titel': 'ZZ Zuletzt'},
  ],
);

final _befragung = Vertrag(
  werkzeug: 'befragung_aendern',
  cmid: befragungCmid,
  name: befragungName,
  aufbau: () {
    final d = BefragungDoppel();
    return (
      doppel: d,
      vonHand: () => d.frage(1).felder = {...d.frage(1).felder, 'content': '<p>ZZ Von Hand</p>'},
      mehrfachStand: () {
        expect(d.frage(1).felder['content'], '<p>ZZ Zuletzt</p>');
        expect(d.frage(1).felder['required'], 'n');
      },
    );
  },
  wege: {
    'Formular': {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Neu'},
    'Anlege-Formular': {'art': 'frage_neu', 'typ': 'ja_nein', 'text': 'ZZ Neu'},
    'Seitenumbruch': {'art': 'frage_neu', 'typ': 'seitenumbruch'},
    'Löschen': {'art': 'loeschen', 'frage': 2},
    'Dienst': {'art': 'ordnen', 'reihenfolge': [2, 1, 3]},
  },
  zwei: [
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Neu'},
    {'art': 'loeschen', 'frage': 2},
  ],
  mehrfach: [
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Erst'},
    {'art': 'frage_aendern', 'frage': 1, 'pflicht': false},
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Zuletzt'},
  ],
);

final _fortschrittsliste = Vertrag(
  werkzeug: 'fortschrittsliste_aendern',
  cmid: listeCmid,
  name: listeName,
  aufbau: () {
    final d = FortschrittslisteDoppel()..uebernommenAnlegen(11, 'ZZ Aufgabe', cmid: 4101);
    return (
      doppel: d,
      vonHand: () => d.aendern(1, text: 'ZZ Von Hand'),
      mehrfachStand: () {
        expect((d.eintrag(2).text, d.eintrag(2).zustand), ('ZZ Zuletzt', 'optional'));
      },
    );
  },
  wege: {
    'Anlege-Formular': {'art': 'neu', 'text': 'ZZ Neu'},
    'Formular': {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu'},
    'Aktionslink': {'art': 'loeschen', 'eintrag': 2},
    'Sammelformular': {'art': 'ausblenden', 'eintraege': [11]},
    // block_verschieben fehlt: Es sendet mehrere Anfragen je Aktion.
  },
  zwei: [
    {'art': 'aendern', 'eintrag': 1, 'text': 'ZZ Neu'},
    {'art': 'loeschen', 'eintrag': 2},
  ],
  mehrfach: [
    {'art': 'aendern', 'eintrag': 2, 'text': 'ZZ Erst'},
    {'art': 'optional', 'eintrag': 2},
    {'art': 'aendern', 'eintrag': 2, 'text': 'ZZ Zuletzt'},
  ],
);

// One call is one request to Moodle and nothing can be read back (#325): there
// are no cases with several steps or with "verified: true".
final _glossar = Vertrag(
  werkzeug: 'glossar_einspielen',
  cmid: glossarCmid,
  name: glossarName,
  auftrag: (eintraege) => {'cmid': glossarCmid, 'name': glossarName, 'eintraege': eintraege},
  aufbau: () {
    final d = GlossarDoppel();
    return (doppel: d, vonHand: () => d.doppelteErlaubt = true, mehrfachStand: () {});
  },
  wege: {
    'Importformular': {'begriff': 'ZZ Neu', 'erklaerung': 'ZZ Text'},
  },
  zwei: [
    {'begriff': 'ZZ Eins', 'erklaerung': 'ZZ Text'},
    {'begriff': 'ZZ Zwei', 'erklaerung': 'ZZ Text'},
  ],
  mehrfach: const [],
  ohne: const {
    Fall.teilausfall: 'Alle Begriffe gehen in einer Anfrage an Moodle.',
    Fall.mehrereAmSelbenObjekt: 'Ohne Rückleseprobe nie verified: true.',
  },
);

final _feedback = Vertrag(
  werkzeug: 'feedback_aendern',
  cmid: feedbackCmid,
  name: feedbackName,
  // Deleting a question deletes its answers in Moodle: it asks on every level.
  ab: Bestaetigungen.keine,
  aufbau: () {
    final d = FeedbackDoppel();
    return (
      doppel: d,
      vonHand: () => d.item(1).fields = {...d.item(1).fields, 'name': 'ZZ Von Hand'},
      mehrfachStand: () {
        expect(d.item(1).fields['name'], 'ZZ Zuletzt');
        expect(d.item(1).fields['required'], '0');
      },
    );
  },
  wege: {
    'Formular': {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Neu'},
    'Anlege-Formular': {'art': 'frage_neu', 'typ': 'text', 'text': 'ZZ Neu'},
    'Seitenumbruch': {'art': 'frage_neu', 'typ': 'seitenumbruch'},
    'Löschen': {'art': 'loeschen', 'frage': 2},
    'Dienst': {'art': 'ordnen', 'reihenfolge': [2, 1, 3]},
  },
  zwei: [
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Neu'},
    {'art': 'loeschen', 'frage': 2},
  ],
  mehrfach: [
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Erst'},
    {'art': 'frage_aendern', 'frage': 1, 'pflicht': false},
    {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Zuletzt'},
  ],
);

final _datenbank = Vertrag(
  werkzeug: 'datenbank_aendern',
  cmid: databaseCmid,
  name: databaseName,
  aufbau: () {
    final d = DatabaseDoppel();
    return (
      doppel: d,
      vonHand: () => d.field(1).name = 'ZZ Von Hand',
      mehrfachStand: () => expect((d.field(1).name, d.field(1).required), ('ZZ Zuletzt', false)),
    );
  },
  wege: {
    'Formular Feld': {'art': 'feld_neu', 'typ': 'text', 'name': 'ZZ Neu'},
    'Formular Vorlage': {'art': 'vorlage_speichern', 'vorlage': 'eingabe', 'text': '<p>[[Titel]]</p>'},
    'Link': {'art': 'sortierung', 'feld': 1, 'absteigend': true},
  },
  zwei: [
    {'art': 'feld_aendern', 'feld': 1, 'name': 'ZZ Neu'},
    {'art': 'feld_aendern', 'feld': 2, 'beschreibung': 'ZZ Anders'},
  ],
  mehrfach: [
    {'art': 'feld_aendern', 'feld': 1, 'name': 'ZZ Erst'},
    {'art': 'feld_aendern', 'feld': 1, 'pflicht': false},
    {'art': 'feld_aendern', 'feld': 1, 'name': 'ZZ Zuletzt'},
  ],
);

final _lektion = Vertrag(
  werkzeug: 'lektion_aendern',
  cmid: lessonCmid,
  name: lessonName,
  aufbau: () {
    final d = LessonDoppel();
    return (
      doppel: d,
      vonHand: () => d.page(2).title = 'ZZ Von Hand',
      mehrfachStand: () {
        expect(d.page(2).title, 'ZZ Zuletzt');
        expect(d.page(2).answers.first.score, 4);
      },
    );
  },
  wege: {
    'Formular': {'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Neu'},
    'Anlege-Formular': {'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Neu', 'text': 'x'},
    'Ohne Formular': {'art': 'seite_neu', 'typ': 'cluster'},
    'Verschieben': {'art': 'ordnen', 'reihenfolge': [2, 1]},
  },
  zwei: [
    {'art': 'seite_aendern', 'seite': 1, 'titel': 'ZZ Eins'},
    {'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Zwei'},
  ],
  mehrfach: [
    {'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Erst', 'text': 'x'},
    {'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Zuletzt', 'antworten': [{'nr': 1, 'punkte': 4}]},
  ],
);

final _galerie = Vertrag(
  werkzeug: 'galerie_aendern',
  cmid: galleryCmid,
  name: galleryName,
  aufbau: () {
    final d = LightboxGalleryDoppel(isPublic: '1');
    return (
      doppel: d,
      vonHand: () => d.image('alpha.png').caption = 'ZZ Von Hand',
      mehrfachStand: () {
        expect(d.image('alpha.png').caption, 'ZZ Zuletzt');
        expect(d.sortBy, '1');
      },
    );
  },
  wege: {
    'Beschriftung': {'art': 'beschriftung', 'bild': 'alpha.png', 'text': 'ZZ Neu'},
    'Sortierung': {'art': 'sortierung', 'nach': 'beschriftung'},
    'Betrachtungsmodus': {'art': 'betrachtungsmodus'},
  },
  zwei: [
    {'art': 'beschriftung', 'bild': 'alpha.png', 'text': 'ZZ Eins'},
    {'art': 'beschriftung', 'bild': 'beta.png', 'text': 'ZZ Zwei'},
  ],
  mehrfach: [
    {'art': 'beschriftung', 'bild': 'alpha.png', 'text': 'ZZ Erst'},
    {'art': 'sortierung', 'nach': 'beschriftung'},
    {'art': 'beschriftung', 'bild': 'alpha.png', 'text': 'ZZ Zuletzt'},
  ],
);
