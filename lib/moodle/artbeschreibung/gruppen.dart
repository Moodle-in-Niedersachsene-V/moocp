// Gruppenwahl und Collabora, bei denen sich nur ein Teil ändern lässt.
// choicegroup_update_instance entfernt abgewählte Gruppen aus der Auswahl; die
// getroffene Wahl ist eine Gruppenmitgliedschaft und bleibt bestehen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _wahl = Einstellung.personen('Ändert, wer welche Gruppe wählen oder die Wahl ändern kann.');
const _sichtbar = Einstellung.personen('Ändert, was Lernende über die Wahl der anderen sehen.');
const _zeit = Einstellung.personen('Ändert, wann gewählt werden kann.');

const gruppenwahl = Artbeschreibung(
  modul: 'choicegroup',
  bezeichnung: 'Gruppenwahl',
  lesen: {'aktivitaet_lesen'},
  anlegen: Anlegen.nein,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    ...gruppenEinstellungen,
    'name': Einstellung.frei(),
    'showdescription': Einstellung.frei(),
    'multipleenrollmentspossible': _wahl,
    'maxenrollments': _wahl,
    'showresults': _sichtbar,
    'publish': Einstellung.personen('Ändert, ob die Wahl namentlich angezeigt wird.',
        nichtBelegt: 'Feld fehlt im aktuellen mod_form.php, ältere Fassungen haben es'),
    'allowupdate': _wahl,
    'showunanswered': _sichtbar,
    'onlyactive': _sichtbar,
    'limitanswers': _wahl,
    'sortgroupsby': Einstellung.frei(),
    'defaultgroupdescriptionstate': Einstellung.frei(nichtBelegt: 'Feld fehlt im aktuellen mod_form.php'),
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
  beleg: 'ndunand/moodle-mod_choicegroup: mod_form.php, lib.php (choicegroup_update_instance)',
);

const collabora = Artbeschreibung(
  modul: 'collabora',
  bezeichnung: 'Collabora',
  lesen: {'aktivitaet_lesen'},
  anlegen: Anlegen.nein,
  aendern: Aendern.nurGruppen,
  einstellungen: gruppenEinstellungen,
  muster: {},
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  beleg: 'nur die Felder aus moodleform_mod; der Quelltext von mod_collabora ist nicht nachgesehen (E33)',
);
