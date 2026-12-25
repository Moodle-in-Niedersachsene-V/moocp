// Workshop: die Aktivität, ihre Einstellungen und Anweisungen. Phase und
// Beurteilungsformular stehen auf Seiten unter /mod/workshop/, die die App nie
// lädt. workshop_update_instance löscht nichts: Es speichert Einstellungen und
// Anweisungen, ändert die zwei Spalten der Bewertungsübersicht und die
// Kalendereinträge. Verlieren können Lernende erst etwas, wenn sie danach selbst
// erneut speichern: edit_submission leert den Text, wenn Online-Text
// abgeschaltet ist, und file_save_draft_area_files verwirft Dateien über der
// neuen Anzahl oder Größe (Einreichung wie Gesamtrückmeldung). Ob es schon
// Einreichungen gibt, zeigt das Formular nicht; darum ändert die App diese
// Einstellungen eines bestehenden Workshops nie in diese Richtung. Abgeschaltete
// Dateianhänge bleiben gespeichert. „evaluation“ steht nicht im Formular.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _kategorie = Einstellung.personen('Ändert Höchstpunktzahl oder Kategorie; die Bewertungsübersicht rechnet Moodle '
    'erst beim Schließen des Workshops neu.');
const _bestanden = Einstellung.personen('Ändert, wer als bestanden gilt.');
const _anhaenge = 'Ändert, was Lernende an ihre Einreichung anhängen können.';
const _rueckmeldung = 'Ändert, ob und womit Beurteilende eine Gesamtrückmeldung geben.';
const _beispiele = Einstellung.personen(
    'Ändert, ob Lernende Beispiele beurteilen, bevor sie einreichen oder beurteilen; vorhandene Beispiele bleiben.');
const _zeit = Einstellung.personen('Ändert, wann eingereicht und beurteilt werden kann.');
const _wechsel = 'Ist der automatische Wechsel gesetzt, schaltet Moodle nach dem Abgabeende selbst in die '
    'Beurteilungsphase, bei einem vergangenen Zeitpunkt sofort beim nächsten Durchlauf.';

const _verlust = 'Speichern Lernende danach erneut, gingen dabei';

String? _wert(List<MapEntry<String, String>> f, String name) =>
    f.where((e) => e.key == name).lastOrNull?.value;

/// Fewer than before; for a size 0 stands for the largest one.
bool _weniger(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu, String name,
    {bool groesse = false}) {
  int? zahl(List<MapEntry<String, String>> f) {
    final n = int.tryParse(_wert(f, name) ?? '');
    return groesse && n == 0 ? 1 << 62 : n;
  }

  final vorher = zahl(alt), nachher = zahl(neu);
  return vorher != null && nachher != null && nachher < vorher;
}

bool _ohneOnlineText(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu) =>
    _wert(alt, 'submissiontypetextavailable') == '1' && _wert(neu, 'submissiontypetextavailable') == '0';
bool _wenigerAnhaenge(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu) =>
    _weniger(alt, neu, 'nattachments');
bool _kleinereAnhaenge(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu) =>
    _weniger(alt, neu, 'maxbytes', groesse: true);
// Without any file field the form leaves stored files alone.
bool _wenigerRueckdateien(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu) =>
    _wert(neu, 'overallfeedbackfiles') != '0' && _weniger(alt, neu, 'overallfeedbackfiles');
bool _kleinereRueckdateien(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu) =>
    _weniger(alt, neu, 'overallfeedbackmaxbytes', groesse: true);

const workshop = Artbeschreibung(
  modul: 'workshop',
  bezeichnung: 'Workshop',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'strategy': Einstellung.personen('Ändert, wie Beurteilungen erfasst und berechnet werden. Moodle löscht nichts, '
        'doch für die neue Methode ist das Beurteilungsformular in Moodle neu einzurichten, und schon abgegebene '
        'Beurteilungen passen nicht dazu.'),
    'submissiongradegroup': _kategorie,
    'gradinggradegroup': _kategorie,
    'submissiongradepass': _bestanden,
    'gradinggradepass': _bestanden,
    'gradedecimals': Einstellung.frei(),
    'submissiontypes': Einstellung.personen('Ändert, was Lernende einreichen können.',
        nimmtWeg: _ohneOnlineText, grundNieAuf: '$_verlust ihre eingegebenen Texte verloren.'),
    'nattachments': Einstellung.personen(_anhaenge,
        nimmtWeg: _wenigerAnhaenge, grundNieAuf: '$_verlust überzählige Dateien verloren.'),
    'maxbytes': Einstellung.personen(_anhaenge,
        nimmtWeg: _kleinereAnhaenge, grundNieAuf: '$_verlust zu große Dateien verloren.'),
    'submissionfiletypes': Einstellung.personen(_anhaenge),
    'latesubmissions': Einstellung.personen('Ändert, ob auch nach dem Ende der Abgabe noch eingereicht werden kann.'),
    'useselfassessment': Einstellung.personen(
        'Ändert, ob Lernende die eigene Einreichung beurteilen; schon abgegebene Selbstbeurteilungen bleiben.'),
    'overallfeedbackmode': Einstellung.personen(_rueckmeldung),
    'overallfeedbackfiles': Einstellung.personen(_rueckmeldung,
        nimmtWeg: _wenigerRueckdateien, grundNieAuf: '$_verlust überzählige Dateien der Rückmeldung verloren.'),
    'overallfeedbackmaxbytes': Einstellung.personen(_rueckmeldung,
        nimmtWeg: _kleinereRueckdateien, grundNieAuf: '$_verlust zu große Dateien der Rückmeldung verloren.'),
    'overallfeedbackfiletypes': Einstellung.personen(_rueckmeldung),
    'useexamples': _beispiele,
    'examplesmode': _beispiele,
    'submissionstart': _zeit,
    'submissionend': Einstellung.personen('Ändert, wann eingereicht werden kann. $_wechsel'),
    'phaseswitchassessment': Einstellung.personen(_wechsel),
    'assessmentstart': _zeit,
    'assessmentend': _zeit,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'instructauthorseditor', 'instructreviewerseditor', 'conclusioneditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [
    'strategy',
    'submissiontypes',
    'latesubmissions',
    'useselfassessment',
    'submissionstart',
    'submissionend',
    'phaseswitchassessment',
    'assessmentstart',
    'assessmentend',
  ],
  sicherungstexte: [
    beschreibungstext,
    (element: 'instructauthors', formular: 'instructauthorseditor[text]', anzeige: 'Anweisungen für die Einreichung'),
    (element: 'instructreviewers', formular: 'instructreviewerseditor[text]', anzeige: 'Anweisungen zur Beurteilung'),
    (element: 'conclusion', formular: 'conclusioneditor[text]', anzeige: 'Abschluss'),
  ],
  ungeleseneTexte: 'Beurteilungsformular und Beispiele',
  beleg: 'mod/workshop: mod_form.php, lib.php (workshop_update_instance, workshop_grade_item_update, '
      'workshop_calendar_update), locallib.php (edit_submission, edit_assessment, switch_phase), '
      'classes/task/cron_task.php, lib/filelib.php (file_save_draft_area_files)',
);
