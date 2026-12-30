import 'artbeschreibung.dart';

const ratingallocate = Artbeschreibung(
  modul: 'ratingallocate',
  bezeichnung: 'Gerechte Verteilung',
  lesen: {'aktivitaet_lesen', 'verteilung_themen_lesen'},
  eigeneWerkzeuge: {'verteilung_themen_lesen', 'verteilung_thema_setzen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    'strategy': Einstellung.personen(
      'Ändert das Wahlverfahren, solange Moodle es zur Bearbeitung anbietet.',
    ),
    'accesstimestart': Einstellung.personen(
      'Ändert, ab wann Themen gewählt werden können.',
    ),
    'accesstimestop': Einstellung.personen(
      'Ändert, bis wann Themen gewählt werden können.',
    ),
    'publishdate': Einstellung.frei(
      folge: 'Zeigt den voraussichtlichen Termin an.',
    ),
    'runalgorithmbycron': Einstellung.personen(
      'Mit dieser Option kann Moodle nach Wahlende automatisch zuteilen.',
    ),
  },
  muster: {
    r'^strategyopt\[[a-z]+\]\[[a-zA-Z0-9_]+\]$': Einstellung.personen(
      'Ändert die Regeln des Wahlverfahrens.',
    ),
    r'^completion(vote|allocation)(?:_\w+)?$': Einstellung.personen(
      'Ändert die Regeln für den Aktivitätsabschluss.',
    ),
  },
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [
    'strategy',
    'accesstimestart',
    'accesstimestop',
    'publishdate',
    'runalgorithmbycron',
  ],
  sicherungstexte: [],
  ungeleseneTexte: 'Einzelwahlen und persönliche Zuteilungen',
  beleg:
      'learnweb/moodle-mod_ratingallocate: mod_form.php, lib.php, renderer.php, form_modify_choice.php '
      'und classes/ratingallocate.php. Verhalten im Testkurs noch nicht geprüft.',
);
