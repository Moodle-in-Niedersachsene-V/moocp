// Befragung. instance_admin::update_instance speichert nur Einstellungen; die
// Fragen ändern eigene Werkzeuge.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _ausfuellen = Einstellung.personen('Ändert, wann oder wie oft ausgefüllt werden kann.');
const _ablauf = Einstellung.personen('Ändert den Ablauf beim Ausfüllen.');
const _darstellung = Einstellung.frei();

const befragung = Artbeschreibung(
  modul: 'questionnaire',
  bezeichnung: 'Befragung',
  lesen: {'aktivitaet_lesen', 'befragung_lesen'},
  eigeneWerkzeuge: {'befragung_lesen', 'befragung_aendern'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'opendate': _ausfuellen,
    'closedate': _ausfuellen,
    'qtype': _ausfuellen,
    'respondenttype': Einstellung.personen('Ändert, ob Antworten namentlich oder anonym sind.',
        zeichen: 'Verstecktes Feld „cannotchangerespondenttype“ = 1 bei anonymen Antworten.'),
    'respview': Einstellung.personen('Ändert, wer Ergebnisse sehen kann.'),
    'notifications': Einstellung.personen('Ändert, wer bei Antworten benachrichtigt wird.'),
    'resume': _ablauf,
    'navigate': _ablauf,
    'autonum': _darstellung,
    'progressbar': _darstellung,
    // gradebook::grade_item_update löscht bei „Keine Bewertung" die Spalte.
    'grade': Einstellung.gesperrt(
        'Ohne Bewertung löscht Moodle die Bewertungsspalte samt Noten, ohne Zeichen im Formular.'),
    'create': Einstellung.gesperrt('moocp übernimmt keine Fragen aus Vorlagen (#26).'),
    'removeafter': Einstellung.gesperrt('Moodle löscht damit ältere Antworten selbsttätig.'),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Fragen',
  // Kein Wert, sondern das Zeichen, dass inzwischen Antworten da sind (mod_form.php).
  mitgeaendert: {
    '': {r'^cannotchangerespondenttype$'},
  },
  beleg: 'PoetOS/moodle-mod_questionnaire (MOODLE_503_STABLE): mod_form.php, classes/instance_admin.php, classes/gradebook.php',
);
