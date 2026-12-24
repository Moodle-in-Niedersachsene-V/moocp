// Die Einstellungen, die moodleform_mod jeder Aktivität gibt. Welche davon ein
// Formular wirklich zeigt, hängt von Art, Kurs und Instanz ab. Die Schlüssel
// sind aus dem Quelltext abgeleitet, nicht an jedem Formular gemessen.
import 'artbeschreibung.dart';

/// Die Gruppenfelder eines Aktivitätsformulars.
const List<String> gruppenFelder = ['groupmode', 'groupingid'];

const Sicherungstext beschreibungstext =
    (element: 'intro', formular: 'introeditor[text]', anzeige: 'Beschreibung');

const sichtbarkeit = Einstellung.personen('Lernende sehen die Aktivität oder sehen sie nicht mehr.');
const gruppen = Einstellung.personen('Ändert, wer wessen Beiträge in der Aktivität sieht.');
const voraussetzungen = Einstellung.personen('Ändert, wer die Aktivität öffnen kann.');

/// Die Einstellungen, die bei jeder Art mit Gruppen dieselben sind.
const Map<String, Einstellung> gruppenEinstellungen = {
  'groupmode': gruppen,
  'groupingid': gruppen,
  'availabilityconditionsjson': voraussetzungen,
};

const Map<String, Einstellung> gemeinsam = {
  'name': Einstellung.frei(),
  'showdescription': Einstellung.frei(),
  'visible': sichtbarkeit,
  'cmidnumber': Einstellung.frei(),
  'lang': Einstellung.frei(),
  'downloadcontent': Einstellung.frei(),
  'tags': Einstellung.frei(),
  'enableaitools': Einstellung.personen('Schaltet KI-Werkzeuge in der Aktivität ein oder aus.'),
  'coursecontentnotification': Einstellung.personen('Moodle benachrichtigt die Teilnehmenden über die Änderung.'),
  'gradecat': Einstellung.personen('Verschiebt die Bewertung in eine andere Kategorie; Kursnoten ändern sich.'),
  'gradepass': Einstellung.personen('Ändert, wer als bestanden gilt.'),
  // Added to every activity form where competencies are switched on (tool_lp, not measured).
  'competencies': Einstellung.personen('Ändert, welche Kompetenzen die Aktivität nachweist.'),
  'competency_rule': Einstellung.personen('Ändert, was der Abschluss der Aktivität bei den Kompetenzen bewirkt.'),
  ...gruppenEinstellungen,
};

// Gibt es schon Abschlussstände, friert Moodle die Felder ein (form_trait.php).
// Sind sie änderbar, kann also kein Stand verloren gehen.
const _abschluss = Einstellung.personen(
  'Ändert, wann die Aktivität als abgeschlossen gilt; Moodle rechnet neu.',
  zeichen: 'Die Abschlussfelder sind eingefroren und das Formular bietet „unlockcompletion“.',
);

const Map<String, Einstellung> gemeinsameMuster = {
  r'^completionexpected': Einstellung.personen('Setzt den erwarteten Abschlusstermin im Kalender der Lernenden.'),
  // Abschlussregeln, auch die eigenen der Art (form_trait, modlib.php).
  r'^completion(?!expected)': _abschluss,
  // Since Moodle 4.3 the completion conditions are one row of checkboxes.
  r'^conditionsgroup$': _abschluss,
  r'^advancedgradingmethod': Einstellung.personen('Ändert, wie bewertet wird.'),
  r'^outcome_': Einstellung.personen('Fügt ein Lernziel zur Bewertung hinzu.'),
  // moodleform_mod: the AI actions of the activity, a list of on and off.
  r'^action-': Einstellung.personen('Schaltet eine KI-Funktion in der Aktivität ein oder aus.'),
};
