// Feedback. feedback_update_instance speichert nur die Einstellungen und löscht
// nichts; die Fragen ändert das Formular nicht. Mit Abgaben friert mod_form.php
// „multiple_submit“ ein und zeigt den Wert als „multiple_submit_static“.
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
    // feedback_completed.anonymous_response hält je Abgabe fest, was damals galt.
    'anonymous': Einstellung.personen(
        'Ändert, ob neue Antworten mit Namen gespeichert werden; schon abgegebene bleiben, wie sie abgegeben wurden.'),
    'multiple_submit': Einstellung.personen('Ändert, ob Lernende mehrmals ausfüllen können.',
        zeichen: 'Moodle friert das Feld ein, sobald jemand abgegeben hat.'),
    'multiple_submit_static': Einstellung.gesperrt(
        'Moodle friert „Mehrfaches Ausfüllen“ ein, sobald jemand abgegeben hat.'),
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
