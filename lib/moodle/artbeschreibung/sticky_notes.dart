import 'artbeschreibung.dart';
import 'gemeinsam.dart';

// mod_form.php reads configuration only; update_instance updates the instance
// record without changing notes, columns or votes. Plugin pages are not needed.
const stickyNotes = Artbeschreibung(
  modul: 'stickynotes',
  bezeichnung: 'Notizen',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    ...gemeinsam,
    'limitstickynotes': Einstellung.personen('Begrenzt, wie viele Notizen jede Person erstellen kann.'),
    'maxstickynotes': Einstellung.personen('Begrenzt, wie viele Notizen jede Person erstellen kann.'),
    'viewauthor': Einstellung.personen('Ändert, ob berechtigte Lehrkräfte die Autorennamen sehen.'),
    'moveallnotes': Einstellung.personen('Ändert, ob Lernende auch fremde Notizen verschieben dürfen.'),
    'seeallnotes': Einstellung.personen('Ändert, ob Lernende alle Notizen oder nur ihre eigenen sehen.'),
    'rotate': Einstellung.frei(),
    'votes': Einstellung.personen('Schaltet die Abstimmung über Notizen ein oder aus; vorhandene Stimmen bleiben erhalten.'),
    'limitvotes': Einstellung.personen('Begrenzt, wie viele Stimmen jede Person abgeben kann.'),
    'maxlimitvotes': Einstellung.personen('Begrenzt, wie viele Stimmen jede Person abgeben kann.'),
    'colors': Einstellung.frei(),
    'displaystickycaption': Einstellung.frei(),
  },
  muster: {
    ...gemeinsameMuster,
    r'^color[1-6]$': Einstellung.frei(),
    r'^color[1-6]_meaning$': Einstellung.frei(),
  },
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['limitstickynotes', 'maxstickynotes', 'viewauthor', 'seeallnotes', 'votes'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Notizbeiträge, Spalten und Stimmen',
  beleg: 'oliviervalentin/moodle-mod_stickynotes 0.7.0 (2025112100): '
      'mod_form.php, lib.php (stickynotes_add_instance, stickynotes_update_instance), '
      'view.php, templates/notes_list.mustache und db/services.php. '
      'Im Testkurs auf zwei Instanzen gemessen am 01.01.2027 '
      '(Anlegen mit Moodle-Vorgaben, Beschreibung und statische Optionen ändern, Rücklesen und Löschen).',
);
