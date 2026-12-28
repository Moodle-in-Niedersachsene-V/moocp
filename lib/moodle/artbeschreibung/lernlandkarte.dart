// Lernlandkarte. Created like other types. `aendern` sets name, description and
// options including the completion rule; image, drawing and map data only
// lernlandkarte_aendern, single targets also lernlandkarte_verknuepfungen_setzen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();
const _mapData = Einstellung.gesperrt('Bild, Zeichnung und Kartendaten ändert aendern nicht.');

const lernlandkarte = Artbeschreibung(
  modul: 'learningmap',
  bezeichnung: 'Lernlandkarte',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {
    'lernlandkarte_prototyp', 'lernlandkarte_zielkontext', 'lernlandkarte_verknuepfungen_setzen', 'lernlandkarte_aendern',
  },
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.eigenesWerkzeug,
  einstellungen: {
    ...gemeinsam,
    'showmaponcoursepage': _darstellung,
    'backlink': _darstellung,
    'usemodal': _darstellung,
    'backgroundfile': _mapData,
    'svgcode': _mapData,
    'placestore': _mapData,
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
