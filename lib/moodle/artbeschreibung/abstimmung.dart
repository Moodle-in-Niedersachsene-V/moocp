// Abstimmung. choice_update_instance löscht eine Antwortoption, deren Text leer
// ankommt (auch erst nach Moodles HTML-Säuberung), samt den Antworten darauf; die Option hängt an `optionid`, nicht an
// ihrer Stelle im Formular. Mit Antworten friert mod_form.php „allowmultiple“
// ein: Das ist das Zeichen, ohne eine Antwort zu lesen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _wahl = Einstellung.personen('Ändert, wer wie oft wählen oder die Wahl ändern kann.');
const _ergebnisse = Einstellung.personen('Ändert, was Lernende von der Wahl der anderen sehen, auch für schon Abgestimmtes.');
const _zeit = Einstellung.personen('Ändert, wann abgestimmt werden kann.');

const abstimmung = Artbeschreibung(
  modul: 'choice',
  bezeichnung: 'Abstimmung',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    // Keine Formularzeile, sondern option[n], limit[n] und optionid[n] zusammen.
    'antwortoptionen': Einstellung.loescht(
      'Die Antwortoption wird gelöscht; Antworten darauf gingen mit ihr verloren.',
      zeichen: 'Mit Antworten friert Moodle „allowmultiple“ ein.',
      ohneDaten: 'select[name="allowmultiple"]',
      sonst: 'Ändert, was zur Wahl steht und wie viele eine Option wählen können; abgegebene Antworten bleiben bei ihrer Option, auch wenn sich deren Text ändert.',
    ),
    'display': Einstellung.frei(),
    'allowupdate': _wahl,
    'allowmultiple': Einstellung.personen('Ändert, wer wie oft wählen oder die Wahl ändern kann.',
        zeichen: 'Moodle friert das Feld ein, sobald jemand abgestimmt hat.'),
    'limitanswers': Einstellung.personen('Ändert, ob je Option nur begrenzt viele wählen können.'),
    'showavailable': Einstellung.personen('Ändert, ob Lernende die freien Plätze sehen.'),
    'timeopen': _zeit,
    'timeclose': _zeit,
    'showpreview': Einstellung.personen('Ändert, ob Lernende die Optionen schon vor dem Öffnen sehen.'),
    'showresults': _ergebnisse,
    'publish': _ergebnisse,
    'showunanswered': _ergebnisse,
    'includeinactive': _ergebnisse,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['antwortoptionen', 'allowmultiple', 'limitanswers', 'timeopen', 'timeclose', 'showresults', 'publish'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: null,
  beleg: 'mod/choice: mod_form.php, lib.php (choice_update_instance)',
);
