// Unterkurs. subcourse_update_instance holt danach die Noten des Zielkurses.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();

const unterkurs = Artbeschreibung(
  modul: 'subcourse',
  bezeichnung: 'Unterkurs',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'refcourse': Einstellung.personen('Die Noten kommen aus einem anderen Kurs und werden ersetzt.'),
    'refcoursecurrent': Einstellung.personen('Behält den bisherigen Zielkurs, solange es angehakt ist.'),
    'fetchpercentage': Einstellung.personen('Ändert, wie die Noten übernommen werden.'),
    'instantredirect': _darstellung,
    'blankwindow': _darstellung,
    'coursepageprintprogress': _darstellung,
    'coursepageprintgrade': _darstellung,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['refcourse', 'fetchpercentage', 'instantredirect', 'blankwindow'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: null,
  beleg: 'catalyst/moodle-mod_subcourse (MOODLE_503_STABLE): mod_form.php, lib.php (subcourse_update_instance)',
);
