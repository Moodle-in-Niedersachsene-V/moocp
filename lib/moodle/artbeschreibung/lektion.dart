// Lektion: die Aktivität und ihre Einstellungen; Seiten und Sprünge stehen in
// keinem Formular von modedit, sondern in lesson_pages.dart. lesson_update_instance löscht keine Daten von
// Lernenden: Es speichert die Einstellungen, ersetzt die verlinkte Datei und die
// Kalendereinträge und rechnet die Bewertungen aus den abgeschlossenen
// Versuchen neu (lesson_update_grades). Als Übungslektion oder ohne Bewertung
// verschwinden sie aus der Bewertungsübersicht, die Versuche bleiben. Weniger
// Antwortfelder (maxanswers) entfernen nichts; das Formular einer Seite zeigt
// dann nur weniger (Folge für „andere Antworten“: lesson_change.dart). Die Voraussetzung einer anderen Lektion bietet Moodle nur
// noch an, wo schon eine eingetragen ist. Ein leeres Kennwort speichert Moodle
// nicht (lesson_process_pre_save).
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _zeit = Einstellung.personen(
    'Ändert, wann und wie lange Lernende die Lektion bearbeiten können, auch bei begonnenen Versuchen.');
const _zugang = Einstellung.personen('Ändert, wer die Lektion unter welchen Bedingungen öffnen kann.');
const _punkte = Einstellung.personen('Ändert, wie Punkte und Bewertung neuer Versuche berechnet werden.');
const _fragen = Einstellung.personen('Ändert, wie oft Lernende eine Frage beantworten können.');
const _weg = Einstellung.personen('Ändert, welche Seiten Lernende nach einer Antwort und wie viele sie sehen.');
const _menue = Einstellung.personen('Ändert, ob Lernende über ein Menü zwischen den Seiten springen können.');

const lektion = Artbeschreibung(
  modul: 'lesson',
  bezeichnung: 'Lektion',
  lesen: {'aktivitaet_lesen', 'lektion_lesen'},
  eigeneWerkzeuge: {'lektion_lesen', 'lektion_aendern'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'progressbar': Einstellung.frei(),
    'slideshow': Einstellung.frei(),
    'maxanswers': Einstellung.frei(),
    'activitylink': Einstellung.frei(),
    'ongoing': Einstellung.personen('Ändert, ob Lernende während der Lektion ihren Punktestand sehen.'),
    'displayleft': _menue,
    'displayleftif': _menue,
    'feedback': Einstellung.personen('Ändert, welche Rückmeldung Lernende bekommen, wo keine eigene steht.'),
    'available': _zeit,
    'deadline': _zeit,
    'timelimit': _zeit,
    'usepassword': _zugang,
    'password': _zugang,
    'dependency': _zugang,
    'timespent': _zugang,
    'completed': _zugang,
    'gradebetterthan': _zugang,
    'allowofflineattempts':
        Einstellung.personen('Ändert, ob Lernende die Lektion in der Moodle-App ohne Netz bearbeiten können.'),
    'modattempts': Einstellung.personen(
        'Ändert, ob Lernende die Lektion nach dem Ende noch einmal durchgehen können; neue Antworten zählen nicht.'),
    'review': _fragen,
    'maxattempts': _fragen,
    'nextpagedefault': _weg,
    'maxpages': _weg,
    'grade': Einstellung.personen('Ändert Höchstpunktzahl oder Skala; Moodle rechnet die Bewertungen neu.'),
    'practice': Einstellung.personen(
        'Eine Übungslektion fehlt in der Bewertungsübersicht; die Versuche bleiben, Moodle rechnet neu.'),
    'custom': _punkte,
    'minquestions': _punkte,
    'retake': Einstellung.personen(
        'Ändert, ob Lernende die Lektion mehr als einmal bearbeiten können; Moodle rechnet die Bewertungen neu.'),
    'usemaxgrade': Einstellung.personen(
        'Ändert, ob der Mittelwert oder der beste Versuch zählt; Moodle rechnet die Bewertungen neu.'),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'mediafile'},
  geheim: {},
  // `usepassword` ist nur der Schalter dazu; der Name klingt nach einem Kennwort.
  wegwerfkennwoerter: {'password', 'usepassword'},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['practice', 'retake', 'maxattempts', 'timelimit', 'deadline', 'usepassword'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Seiten der Lektion',
  // Mit der Bewertung entsteht oder verschwindet ihre Bestehensgrenze (leer oder 0).
  mitgeaendert: {
    'grade': {r'^gradepass$'},
  },
  beleg: 'mod/lesson: mod_form.php, lib.php (lesson_update_instance, lesson_process_pre_save, '
      'lesson_process_post_save, lesson_grade_item_update, lesson_update_grades), locallib.php',
);
