// Lernpaket (SCORM): die Aktivität, ihre Einstellungen und die eine Paketdatei.
// Versuche und Berichte (/mod/scorm/*) liest die App nicht (A1).
// scorm_update_instance speichert das Paket bei jedem Speichern neu; neu
// eingelesen (scorm_parse) wird ein hochgeladenes nur, wenn sich sein Inhalt
// ändert. scorm_parse_scorm behält dabei die Teile (SCOs) mit gleicher Kennung
// samt Versuchsdaten und löscht alle übrigen mit ihren Daten
// (scorm_delete_tracks). Ob es schon Versuche gibt, zeigt das Formular nicht;
// darum die Grenzen in scorm_schutz.dart. Pakete von außen liest Moodle bei
// jedem Speichern neu ein, die App speichert sie deshalb nicht.
// Jedes Speichern rechnet die Bewertungen aus den Versuchen neu
// (scorm_update_grades).
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _bewertung = Einstellung.personen('Moodle rechnet die Bewertungen aus den Versuchen neu.');
const _zeit = Einstellung.personen('Ändert, wann Lernende das Paket bearbeiten können.');
const _von = Einstellung.gesperrt('moocp bindet nur hochgeladene Pakete ein; Moodle lüde sonst von außen nach.');

const scorm = Artbeschreibung(
  modul: 'scorm',
  bezeichnung: 'Lernpaket',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'scormtype': _von,
    'packageurl': _von,
    'updatefreq': _von,
    'popup': Einstellung.frei(),
    'width': Einstellung.frei(),
    'height': Einstellung.frei(),
    'winoptgrp': Einstellung.frei(),
    'skipview': Einstellung.frei(),
    'displaycoursestructure': Einstellung.frei(),
    'hidetoc': Einstellung.frei(),
    'nav': Einstellung.frei(),
    'navpositionleft': Einstellung.frei(),
    'navpositiontop': Einstellung.frei(),
    'displayattemptstatus': Einstellung.frei(),
    'auto': Einstellung.frei(),
    'autocommit': Einstellung.frei(),
    'hidebrowse': Einstellung.personen('Ändert, ob Lernende das Paket ohne Wertung vorab ansehen können.'),
    'timeopen': _zeit,
    'timeclose': _zeit,
    'grademethod': _bewertung,
    'maxgrade': _bewertung,
    'whatgrade': _bewertung,
    'maxattempt': Einstellung.personen(
        'Ändert, wie oft Lernende das Paket bearbeiten können; vorhandene Versuche bleiben. Moodle '
        'rechnet die Bewertungen neu; Versuche über der Höchstzahl zählen dabei nicht mehr.'),
    'forcenewattempt': Einstellung.personen(
        'Ändert, ob Moodle beim nächsten Öffnen von selbst einen neuen Versuch beginnt; er zählt zur Höchstzahl.'),
    'lastattemptlock': Einstellung.personen(
        'Ändert, ob Lernende das Paket nach dem letzten erlaubten Versuch noch öffnen können.'),
    'forcecompleted': Einstellung.personen(
        'Ändert, ob Moodle einen Stand mit Punktzahl als abgeschlossen wertet, auch wenn das Paket '
        '„unvollständig“ meldet.'),
    'masteryoverride': Einstellung.personen(
        'Ändert, ob die Bestehensgrenze des Pakets den gemeldeten Status überschreibt.'),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'packagefile'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['grademethod', 'maxgrade', 'maxattempt', 'forcenewattempt', 'popup'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: null,
  paket: (
    feld: 'packagefile',
    endung: '.zip',
    hinweis: 'Das Lernpaket bringt Code mit, der in der Moodle-Sitzung der Betrachter läuft.',
    austausch: 'Moodle liest das Paket neu ein: Teile, deren Kennung im neuen Paket fehlt, verschwinden samt ihren '
        'Versuchsdaten. War die Aktivität zwischendurch sichtbar (etwa in Moodle selbst geschaltet), trifft das '
        'auch Versuche von Lernenden.',
    nichtGeprueft: 'Ob Moodle das Paket abspielt, ist nicht geprüft.',
    mitCode: true,
  ),
  // Moodle schreibt die Startseite und die Paketart beim Einlesen neu.
  mitgeaendert: {
    '': {r'^launch$', r'^pkgtype$'},
    'popup': {r'^winoptgrp$', r'^(scrollbars|directories|location|menubar|toolbar|status)$'},
  },
  beleg: 'mod/scorm: mod_form.php, lib.php (scorm_update_instance, scorm_grade_item_update), locallib.php '
      '(scorm_parse), datamodels/scormlib.php (scorm_parse_scorm)',
);
