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
      'danmarsden/moodle-mod_attendance (Commit 21e9a8a): mod_form.php, lib.php, '
      'manage.php, sessions.php, preferences.php, classes/form/addsession.php, '
      'classes/form/updatesession.php und classes/output/renderer.php. '
      'Auf der Testinstanz noch nicht gemessen.',
);
