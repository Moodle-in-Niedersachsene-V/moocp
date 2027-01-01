// Was die App je Aktivitätsart tut und aus der Artbeschreibung nimmt (E50,
// #649): an der öffentlichen Schnittstelle festgehalten.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instance_offer.dart';
import 'package:moocp/moodle/wiederherstellung_texte.dart' show quelltexteAus;

void main() {
  test('mit einer fehlenden Art verschwinden genau ihre eigenen Werkzeuge', () {
    const erwartet = {
      'assign': {'abgabebaustein_setzen', 'abgabebausteine_im_kurs_tauschen'},
      'learningmap': {
        'lernlandkarte_prototyp', 'lernlandkarte_zielkontext', 'lernlandkarte_verknuepfungen_setzen', 'lernlandkarte_aendern',
      },
      'board': {'board_lesen', 'board_aendern'},
      'kanban': {'kanban_lesen', 'kanban_aendern'},
      'checklist': {'fortschrittsliste_lesen', 'fortschrittsliste_aendern'},
      'questionnaire': {'befragung_lesen', 'befragung_aendern'},
      'feedback': {'feedback_lesen', 'feedback_aendern'},
      'lesson': {'lektion_lesen', 'lektion_aendern'},
      'data': {'datenbank_lesen', 'datenbank_aendern'},
      'book': {
        'buch_lesen', 'buch_ordnen', 'buchkapitel_anlegen', 'buchkapitel_loeschen', 'buchkapitel_verschieben',
        'buchkapitel_sichtbarkeit_setzen',
      },
      'wiki': {'wiki_lesen', 'wikiseite_schreiben', 'wikiseite_loeschen'},
      'forum': {'forum_thema_anlegen', 'forum_antworten'},
      'glossary': {'glossar_einspielen', 'glossar_exportieren'},
      'lightboxgallery': {'galerie_lesen', 'galerie_aendern'},
      'quiz': {
        'test_lesen', 'test_aendern', 'test_ueberschreibungen_lesen', 'test_ueberschreibung_setzen',
        'test_ueberschreibung_loeschen',
      },
    };
    for (final m in [
      ...erwartet.keys,
      'page', 'label', 'folder', 'subsection', 'qbank', 'url', 'resource', 'subcourse', 'choicegroup',
      'collabora',
    ]) {
      expect(InstanceOffer(missingModules: {m}).hiddenTools, erwartet[m] ?? <String>{}, reason: m);
    }
  });

  test('Texte nach dem Wiederherstellen vergleicht die App bei diesen Arten', () {
    String? luecke(String modul) => quelltexteAus(Uint8List(0), modul: modul, titel: 'x').luecke;
    for (final m in [
      'page', 'label', 'assign', 'folder', 'url', 'resource', 'quiz', 'qbank', 'wiki', 'board', 'kanban', 'checklist',
      'questionnaire', 'subsection', 'subcourse', 'book', 'forum', 'glossary',
    ]) {
      expect(luecke(m), 'Quellaufnahme nicht lesbar', reason: m);
    }
    for (final m in ['learningmap', 'choicegroup', 'collabora', 'lightboxgallery', 'zzfremd']) {
      expect(luecke(m), 'Texte dieser Art werden nicht verglichen', reason: m);
    }
  });
}
