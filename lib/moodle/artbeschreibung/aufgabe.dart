// Aufgabe. Die Abgabe- und Rückmeldearten sind eigene Plugins: Abschalten
// behält deren Daten (assign::update_plugin_instance); Plugins von Dritten sind
// nicht nachgesehen.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _abgabe = Einstellung.personen('Ändert, was und wie Lernende abgeben können.');
const _frist = Einstellung.personen('Ändert, bis wann oder wie lange abgegeben werden kann.');
const _gesperrtNachAbgaben = 'Moodle friert das Feld ein, sobald es Abgaben oder Bewertungen gibt.';
const _bewertung = Einstellung.personen('Ändert, wie Abgaben bewertet werden und wer was davon sieht.');
const _mail = Einstellung.personen('Ändert, wer bei Abgaben und Bewertungen benachrichtigt wird.');
const _gruppenabgabe = Einstellung.personen('Ändert, wer gemeinsam abgibt.', zeichen: _gesperrtNachAbgaben);
const _plugin = Einstellung.personen('Ändert, was Lernende abgeben oder als Rückmeldung bekommen.',
    nichtBelegt: 'Einstellungen von Abgabe- und Rückmelde-Plugins Dritter');

const aufgabe = Artbeschreibung(
  modul: 'assign',
  bezeichnung: 'Aufgabe',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {'abgabebaustein_setzen', 'abgabebausteine_im_kurs_tauschen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'allowsubmissionsfromdate': _frist,
    'duedate': _frist,
    'cutoffdate': _frist,
    'gradingduedate': _frist,
    'timelimit': _frist,
    'alwaysshowdescription': Einstellung.personen('Ändert, ab wann Lernende die Aufgabenstellung sehen.'),
    'submissionattachments': Einstellung.personen('Ändert, ob Lernende Anhänge nur während der Abgabe sehen.'),
    'recalculatepenalty': Einstellung.personen('Rechnet vergebene Noten mit dem Verspätungsabzug neu.'),
    'gradepenalty': Einstellung.personen('Zieht bei verspäteter Abgabe Punkte ab.'),
    'submissionplugins': _abgabe,
    'feedbackplugins': _bewertung,
    'submissiondrafts': Einstellung.personen('Ändert, ob Abgaben erst eingereicht werden müssen.',
        zeichen: _gesperrtNachAbgaben),
    'requiresubmissionstatement': _abgabe,
    'maxattempts': _abgabe,
    'attemptreopenmethod': _abgabe,
    'teamsubmission': _gruppenabgabe,
    'preventsubmissionnotingroup': _abgabe,
    'requireallteammemberssubmit': _abgabe,
    'teamsubmissiongroupingid': _gruppenabgabe,
    'sendnotifications': _mail,
    'sendlatenotifications': _mail,
    'sendstudentnotifications': _mail,
    'blindmarking': Einstellung.personen('Ändert, ob Bewertende Namen sehen.', zeichen: _gesperrtNachAbgaben),
    'hidegrader': _bewertung,
    'markingworkflow': Einstellung.personen('Ändert, wann Lernende Bewertungen sehen; ohne ihn entfällt die Zuteilung.'),
    'markingallocation': _bewertung,
    'markinganonymous': _bewertung,
    'grade': Einstellung.personen('Ändert Höchstpunktzahl oder Skala; vergebene Noten können umgerechnet werden.'),
  },
  muster: {
    ...gemeinsameMuster,
    r'^assign(submission|feedback)_': _plugin,
  },
  inhaltsfelder: {'introeditor', 'activityeditor', 'introattachments'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [
    'allowsubmissionsfromdate',
    'duedate',
    'cutoffdate',
    'gradingduedate',
    'submissionplugins',
    'assignsubmission_file_maxfiles',
    'grade',
    'teamsubmission',
  ],
  sicherungstexte: [
    beschreibungstext,
    (element: 'activity', formular: 'activityeditor[text]', anzeige: 'Aufgabentext'),
  ],
  ungeleseneTexte: null,
  // assign::update_instance: ohne Bewertungsworkflow keine Zuteilung und kein
  // anonymes Bewerten, letzteres auch nicht ohne anonyme Abgaben.
  mitgeaendert: {
    'markingworkflow': {r'^markingallocation$', r'^markinganonymous$'},
    'blindmarking': {r'^markinganonymous$'},
  },
  beleg: 'mod/assign: mod_form.php, locallib.php (assign::update_instance)',
);
