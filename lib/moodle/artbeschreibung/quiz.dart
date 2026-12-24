// Test. quiz_update_instance rechnet bei geänderter Bewertungsmethode alle
// Noten neu und passt offene Versuche an geänderte Zeiten an; gelöscht werden
// nur Vorschauen. Das Gesamtfeedback ist Text der Lehrkraft.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _zeit = Einstellung.personen('Ändert, wann und wie lange getestet wird, auch für begonnene Versuche.');
const _versuche = Einstellung.personen('Ändert, wie Versuche ablaufen und zählen.');
const _zugang = Einstellung.personen('Ändert, wer den Test unter welchen Bedingungen beginnen kann.');
const _einsicht = Einstellung.personen('Ändert, was Lernende nach und während eines Versuchs sehen.');
const _darstellung = Einstellung.frei();

const test = Artbeschreibung(
  modul: 'quiz',
  bezeichnung: 'Test',
  lesen: {'aktivitaet_lesen', 'test_lesen'},
  eigeneWerkzeuge: {'test_lesen', 'test_aendern', 'test_ueberschreibungen_lesen', 'test_ueberschreibung_setzen', 'test_ueberschreibung_loeschen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'timeopen': _zeit,
    'timeclose': _zeit,
    'timelimit': _zeit,
    'overduehandling': _zeit,
    'graceperiod': _zeit,
    'precreateattempts': Einstellung.personen('Moodle legt Versuche schon vor dem Öffnen an.'),
    'attempts': _versuche,
    'grademethod': Einstellung.personen('Moodle rechnet alle Testnoten neu.'),
    'questionsperpagegrp': Einstellung.frei(folge: 'Neu umbrochen wird nur, solange es keine Versuche gibt.'),
    'navmethod': _versuche,
    'shuffleanswers': _darstellung,
    'preferredbehaviour': _versuche,
    'canredoquestions': _versuche,
    'attemptonlast': _versuche,
    'duringoptionsgrp': _einsicht,
    'immediatelyoptionsgrp': _einsicht,
    'openoptionsgrp': _einsicht,
    'closedoptionsgrp': _einsicht,
    'showuserpicture': _darstellung,
    'decimalpoints': _darstellung,
    'questiondecimalpoints': _darstellung,
    'showblocks': _darstellung,
    'quizpassword': _zugang,
    'subnet': _zugang,
    'delay1': _zugang,
    'delay2': _zugang,
    'browsersecurity': _zugang,
    'seb_quitpassword': _zugang,
    'gesamtfeedback_grenzen': _einsicht,
  },
  muster: {
    ...gemeinsameMuster,
    r'^(attempt|correctness|maxmarks|marks|specificfeedback|generalfeedback|rightanswer|overallfeedback)'
        r'(during|immediately|open|closed)$': _einsicht,
    r'^seb_': _zugang,
  },
  inhaltsfelder: {'introeditor', 'feedbacktext', 'filemanager_sebconfigfile'},
  geheim: {},
  wegwerfkennwoerter: {'quizpassword', 'seb_quitpassword'},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: null,
  beleg: 'mod/quiz: mod_form.php, lib.php (quiz_update_instance, quiz_process_options)',
);
