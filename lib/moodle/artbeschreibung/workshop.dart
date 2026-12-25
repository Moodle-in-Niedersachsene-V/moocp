// Workshop: die Aktivität, ihre Einstellungen und Anweisungen. Phase und
// Beurteilungsbogen stehen auf Seiten unter /mod/workshop/, die die App nie
// lädt. workshop_update_instance löscht nichts: Es speichert Einstellungen und
// Anweisungen, ändert die zwei Spalten der Bewertungsübersicht und die
// Kalendereinträge. Verlieren können Lernende erst etwas, wenn sie danach selbst
// erneut speichern: edit_submission leert den Text, wenn Online-Text
// abgeschaltet ist, und file_save_draft_area_files verwirft Dateien über der
// neuen Anzahl oder Größe (Einreichung wie Gesamtrückmeldung). Davor warnt die
// Freigabe; gesperrt ist es nicht (E50). Abgeschaltete Dateianhänge bleiben
// gespeichert. „evaluation“ steht nicht im Formular.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _kategorie = Einstellung.personen('Ändert Höchstpunktzahl oder Kategorie und damit Kursnoten, eine neue '
    'Kategorie sofort; die Workshop-Noten selbst überträgt Moodle erst beim Schließen des Workshops neu.');
const _bestanden = Einstellung.personen('Ändert, wer als bestanden gilt.');
const _anhaenge = 'Ändert, was Lernende an ihre Einreichung anhängen können.';
const _grenze = Einstellung.personen('$_anhaenge Wird die Grenze enger: $_verlust überzählige oder zu große Dateien verloren, '
    'auch Bilder im Text.');
const _rueckmeldung = 'Ändert, ob und womit Beurteilende eine Gesamtrückmeldung geben.';
const _rueckgrenze = Einstellung.personen('$_rueckmeldung Wird die Grenze enger, außer bei 0 Dateien: $_verlust überzählige oder zu große Dateien verloren.');
const _beispiele = Einstellung.personen(
    'Ändert, ob Lernende Beispiele beurteilen, bevor sie einreichen oder beurteilen; vorhandene Beispiele bleiben.');
const _zeit = Einstellung.personen('Ändert, wann eingereicht und beurteilt werden kann.');
const _wechsel = 'Ist der automatische Wechsel gesetzt, schaltet Moodle nach dem Abgabeende selbst in die '
    'Beurteilungsphase, bei einem vergangenen Zeitpunkt sofort beim nächsten Durchlauf.';

const _verlust = 'Moodle löscht dabei nichts, aber speichern Lernende danach erneut, gehen';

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
        'doch für die neue Methode ist der Beurteilungsbogen in Moodle neu einzurichten, und schon abgegebene '
        'Beurteilungen passen nicht dazu.'),
    'submissiongradegroup': _kategorie,
    'gradinggradegroup': _kategorie,
    'submissiongradepass': _bestanden,
    'gradinggradepass': _bestanden,
    'gradedecimals': Einstellung.frei(),
    'submissiontypes': Einstellung.personen(
        'Ändert, was Lernende einreichen können. Ohne Online-Text: $_verlust ihre eingegebenen Texte verloren.'),
    'nattachments': _grenze,
    'maxbytes': _grenze,
    'submissionfiletypes': Einstellung.personen(_anhaenge),
    'latesubmissions': Einstellung.personen('Ändert, ob auch nach dem Ende der Abgabe noch eingereicht werden kann.'),
    'useselfassessment': Einstellung.personen(
        'Ändert, ob Lernende die eigene Einreichung beurteilen; schon abgegebene Selbstbeurteilungen bleiben.'),
    'overallfeedbackmode': Einstellung.personen(_rueckmeldung),
    'overallfeedbackfiles': _rueckgrenze,
    'overallfeedbackmaxbytes': _rueckgrenze,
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
  ungeleseneTexte: 'Beurteilungsbogen und Beispiele',
  beleg: 'mod/workshop: mod_form.php, lib.php (workshop_update_instance, workshop_grade_item_update, '
      'workshop_calendar_update), locallib.php (edit_submission, edit_assessment, switch_phase), '
      'classes/task/cron_task.php, lib/filelib.php (file_save_draft_area_files)',
);
