// Gruppenwahl und Collabora, bei denen sich nur ein Teil ändern lässt.
// choicegroup_update_instance entfernt abgewählte Gruppen aus der Auswahl; die
// getroffene Wahl ist eine Gruppenmitgliedschaft und bleibt bestehen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _wahl = Einstellung.personen('Ändert, wer welche Gruppe wählen oder die Wahl ändern kann.');
const _sichtbar = Einstellung.personen('Ändert, was Lernende über die Wahl der anderen sehen.');
const _zeit = Einstellung.personen('Ändert, wann gewählt werden kann.');

// `generallimitation` fehlt mit Absicht: Moodle speichert das Feld nicht; im
// Browser füllt es nur per Schaltfläche die versteckten `group_<id>_limit`-Felder.
// Die setzt `gruppenlimits` (formular.dart), nur für die ausgewählten Gruppen;
// die Auswahl selbst setzt `gruppenauswahl` aus Gruppen, die es im Kurs schon gibt.
const gruppenwahl = Artbeschreibung(
  modul: 'choicegroup',
  bezeichnung: 'Gruppenwahl',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    ...gruppenEinstellungen,
    'name': Einstellung.frei(),
    'showdescription': Einstellung.frei(),
    'multipleenrollmentspossible': _wahl,
    'maxenrollments': _wahl,
    'minenrollments': _wahl,
    'showresults': _sichtbar,
    'publish': Einstellung.personen('Ändert, ob die Wahl namentlich angezeigt wird.'),
    'allowupdate': _wahl,
    'showunanswered': _sichtbar,
    'onlyactive': _sichtbar,
    'limitanswers': _wahl,
    'sortgroupsby': Einstellung.frei(),
    'defaultgroupdescriptionstate': Einstellung.frei(),
    'timerestrict': _zeit,
    'timeopen': _zeit,
    'timeclose': _zeit,
    'gruppenauswahl': Einstellung.personen(
        'Ändert, welche Gruppen zur Wahl stehen; bestehende Mitgliedschaften bleiben.'),
    'gruppenlimits': _wahl,
  },
  muster: {},
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['limitanswers'],
  sicherungstexte: [],
  ungeleseneTexte: null,
  // Moodle gibt die Auswahl nicht in der gesendeten Reihenfolge zurück; Auswahl
  // und Limits vergleicht gleicheWahlgruppen exakt.
  mitgeaendert: {
    '': {r'^serializedselectedgroups$', r'^group_\d+_limit$'},
  },
  beleg: 'ndunand/moodle-mod_choicegroup: mod_form.php, lib.php (choicegroup_add_instance, choicegroup_update_instance); Anlegen und Erweitern im Testkurs gemessen',
);

const _collaboraDisplay = Einstellung.gesperrt('Die App setzt die Anzeige nur beim Anlegen.');

const collabora = Artbeschreibung(
  modul: 'collabora',
  bezeichnung: 'Collabora',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurGruppen,
  einstellungen: {
    ...gruppenEinstellungen,
    'display': _collaboraDisplay,
    'height': _collaboraDisplay,
    'displayname': _collaboraDisplay,
    'displaydescription': _collaboraDisplay,
  },
  muster: {},
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [],
  ungeleseneTexte: null,
  beleg: 'mod_collabora: mod_form.php (Format, Dateimanager und Link zur Vorlage), '
      'lib.php (add_instance, update_instance, pluginfile). Anlegen mit Vorlage im Testkurs gemessen; das Öffnen des Dokuments nicht.',
);
