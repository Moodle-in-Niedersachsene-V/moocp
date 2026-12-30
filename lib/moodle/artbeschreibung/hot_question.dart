import 'artbeschreibung.dart';

const hotQuestion = Artbeschreibung(
  modul: 'hotquestion',
  bezeichnung: 'Dringende Frage',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    'name': Einstellung.frei(),
    'anonymouspost': Einstellung.personen('Ändert, ob neue Fragen anonym eingereicht werden können.'),
    'authorhide': Einstellung.personen(
        'Ändert auch bei vorhandenen Fragen, ob Lernende die Namen zu namentlichen Beiträgen sehen.'),
    'viewaftertimeclose': Einstellung.personen('Ändert, ob die Fragen nach dem Ende lesbar sind.'),
  },
  muster: {},
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['anonymouspost', 'authorhide'],
  sicherungstexte: [],
  ungeleseneTexte: 'Fragen und Reaktionen',
  beleg: 'drachels/moodle-mod_hotquestion: mod_form.php, settings.php, lib.php, renderer.php und view.php. '
      'Im Testkurs gemessen am 30.12.2026 (Anlegen, Ändern, Rücklesen).',
);
