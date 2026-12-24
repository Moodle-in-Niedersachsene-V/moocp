// Feedback. feedback_update_instance speichert nur die Einstellungen und löscht
// nichts; die Fragen ändert das Formular nicht. Mit Abgaben soll mod_form.php
// „multiple_submit“ einfrieren („multiple_submit_static“), tut es ohne Gruppen
// aber nicht (gemessen): kein Zeichen dafür, dass es keine Abgaben gibt.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _zeit = Einstellung.personen('Ändert, wann ausgefüllt werden kann.');

const feedback = Artbeschreibung(
  modul: 'feedback',
  bezeichnung: 'Feedback',
  lesen: {'aktivitaet_lesen', 'feedback_lesen'},
  eigeneWerkzeuge: {'feedback_lesen', 'feedback_aendern'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'timeopen': _zeit,
    'timeclose': _zeit,
    // anonymous_response steht ab dem Beginn einer Abgabe fest; feedback_get_incomplete_users
    // zählt bei der Liste der Säumigen auch anonyme Abgaben.
    'anonymous': Einstellung.personen(
        'Ändert, ob neue Antworten mit Namen gespeichert werden; schon begonnene und abgegebene bleiben, wie sie '
        'begonnen wurden. Mit Namen zeigt Moodle auch, wer noch fehlt, anonyme Abgaben eingerechnet.'),
    'multiple_submit': Einstellung.personen('Ändert, ob Lernende mehrmals ausfüllen können.',
        zeichen: 'Moodle friert das Feld ein, wenn es Abgaben findet, aber nicht verlässlich.'),
    'multiple_submit_static': Einstellung.gesperrt(
        'Moodle friert „Mehrfaches Ausfüllen“ ein, weil schon jemand abgegeben hat.'),
    'email_notification': Einstellung.personen('Ändert, wer bei Abgaben benachrichtigt wird.'),
    'autonumbering': Einstellung.frei(),
    'publish_stats': Einstellung.personen(
        'Ändert, ob Lernende nach der Abgabe die Auswertung sehen, auch über schon Abgegebenes.'),
    'site_after_submit': Einstellung.personen('Ändert, wohin Lernende nach der Abgabe weitergeleitet werden.'),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'page_after_submit_editor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['anonymous', 'multiple_submit', 'timeopen', 'timeclose', 'publish_stats', 'email_notification'],
  sicherungstexte: [
    beschreibungstext,
    (element: 'page_after_submit', formular: 'page_after_submit_editor[text]', anzeige: 'Seite nach der Abgabe'),
  ],
  ungeleseneTexte: 'Fragen',
  beleg: 'mod/feedback: mod_form.php, lib.php (feedback_update_instance), classes/completion.php',
);
