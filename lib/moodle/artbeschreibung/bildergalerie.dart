// Bildergalerie: nur Optionen, keine Bilder. lightboxgallery_update_instance
// speichert nur die Einstellungen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();

const bildergalerie = Artbeschreibung(
  modul: 'lightboxgallery',
  bezeichnung: 'Bildergalerie',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.nein,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    'name': Einstellung.frei(),
    'showdescription': Einstellung.frei(),
    'availabilityconditionsjson': voraussetzungen,
    'perpage': _darstellung,
    'perrow': _darstellung,
    'rss': Einstellung.personen('Ändert, ob die Bilder als Nachrichtenfeed abrufbar sind.'),
    'captionfull': _darstellung,
    'captionpos': _darstellung,
    'sortby': Einstellung.frei(nichtBelegt: 'Feld fehlt im aktuellen mod_form.php'),
    'autoresizegroup': _darstellung,
    'resize': _darstellung,
    'comments': Einstellung.personen('Ändert, ob Teilnehmende kommentieren können.'),
    'ispublic': Einstellung.personen('Macht die Bilder ohne Anmeldung abrufbar oder beendet das.'),
    'extinfo': _darstellung,
  },
  muster: {},
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [],
  ungeleseneTexte: null,
  beleg: 'davosmith/moodle-mod_lightboxgallery: mod_form.php, lib.php (lightboxgallery_update_instance)',
);
