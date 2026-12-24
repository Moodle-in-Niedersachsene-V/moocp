// Lernlandkarte. Anlegen wie andere Arten; ändern nur über
// lernlandkarte_verknuepfungen_setzen (Ortsziele in placestore).
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();

const lernlandkarte = Artbeschreibung(
  modul: 'learningmap',
  bezeichnung: 'Lernlandkarte',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {'lernlandkarte_zielkontext', 'lernlandkarte_verknuepfungen_setzen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.eigenesWerkzeug,
  einstellungen: {
    ...gemeinsam,
    'showmaponcoursepage': _darstellung,
    'backlink': _darstellung,
    'usemodal': _darstellung,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'backgroundfile', 'svgcode', 'placestore'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: true,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [],
  ungeleseneTexte: null,
  // Die Beschriftungen der Orte in der Grafik folgen den Zielen; ein neues
  // Formular würfelt die Kartenkennung (mod_form.php, data_preprocessing: uniqid).
  mitgeaendert: {
    'placestore': {r'^svgcode$'},
  },
  neuBeimAnlegen: {'placestore', 'svgcode'},
  beleg: 'bycs-lp/mod_learningmap: mod_form.php, lib.php (learningmap_update_instance)',
);
