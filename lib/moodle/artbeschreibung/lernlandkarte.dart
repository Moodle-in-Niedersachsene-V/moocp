// Lernlandkarte. Anlegen wie andere Arten; ändern nur über
// lernlandkarte_verknuepfungen_setzen (Ortsziele in placestore).
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();

const lernlandkarte = Artbeschreibung(
  modul: 'learningmap',
  bezeichnung: 'Lernlandkarte',
  lesen: {'aktivitaet_lesen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.eigenesWerkzeug,
  einstellungen: {
    ...gemeinsam,
    'showmaponcoursepage': _darstellung,
    'backlink': _darstellung,
    'usemodal': _darstellung,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'svgcode', 'placestore'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: true,
  inAktivitaetsauswahl: true,
  wichtig: [],
  beleg: 'bycs-lp/mod_learningmap: mod_form.php, lib.php (learningmap_update_instance)',
);
