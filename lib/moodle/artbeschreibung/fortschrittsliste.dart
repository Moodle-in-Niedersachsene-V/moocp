// Fortschrittsliste. checklist_update_instance rechnet Häkchen und Noten neu.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _haken = Einstellung.personen('Ändert, wer abhakt und welche Häkchen zählen.');

const fortschrittsliste = Artbeschreibung(
  modul: 'checklist',
  bezeichnung: 'Fortschrittsliste',
  lesen: {'aktivitaet_lesen', 'fortschrittsliste_lesen'},
  eigeneWerkzeuge: {'fortschrittsliste_lesen', 'fortschrittsliste_aendern'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'useritemsallowed': Einstellung.personen('Ändert, ob Lernende eigene Punkte ergänzen.'),
    'studentcomments': Einstellung.personen('Ändert, ob Lernende kommentieren.'),
    'teacheredit': _haken,
    'duedatesoncalendar': Einstellung.personen('Setzt Fälligkeiten in den Kalender der Lernenden.'),
    'teachercomments': Einstellung.personen('Ändert, ob Lehrende kommentieren.'),
    'maxgrade': Einstellung.personen('Moodle rechnet die Noten neu.'),
    'emailoncomplete': Einstellung.personen('Ändert, wer bei Abschluss eine E-Mail bekommt.'),
    // removeauto() löscht die übernommenen Punkte samt Häkchen; das Formular
    // zeigt nicht, ob es welche gibt.
    'autopopulate': Einstellung.gesperrt(
        'Abschalten löscht die aus dem Kurs übernommenen Punkte samt Häkchen, ohne Zeichen im Formular.'),
    'autoupdate': _haken,
    'lockteachermarks': _haken,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Listenpunkte',
  beleg: 'davosmith/moodle-checklist: mod_form.php, lib.php, locallib.php (removeauto, deleteitem)',
);
