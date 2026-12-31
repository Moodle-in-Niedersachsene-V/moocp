import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const attendance = Artbeschreibung(
  modul: 'attendance',
  bezeichnung: 'Anwesenheit',
  lesen: {'aktivitaet_lesen', 'anwesenheit_lesen'},
  eigeneWerkzeuge: {
    'anwesenheit_lesen',
    'anwesenheit_termin_setzen',
    'anwesenheit_status_setzen',
  },
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    ...gemeinsam,
    'grade': Einstellung.personen(
      'Ändert die Punkteinstellung der Anwesenheit.',
    ),
    'subnet': Einstellung.gesperrt(
      'IP-Beschränkungen werden über moocp nicht gesetzt.',
    ),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['groupmode'],
  sicherungstexte: [],
  ungeleseneTexte:
      'Anwesenheitslisten, personenbezogene Einträge und deren Auswertung',
  beleg:
      'danmarsden/moodle-mod_attendance (Commit 5cf9c60): mod_form.php, lib.php, '
      'manage.php, sessions.php, preferences.php, classes/form/addsession.php, '
      'classes/form/updatesession.php und classes/output/renderer.php. '
      'Im Testkurs gemessen am 31.12.2026 (Anlegen, Termine und Status ändern, Rücklesen).',
);
