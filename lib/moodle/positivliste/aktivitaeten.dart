// Positivliste, Bereich Aktivitäten (E3): Formulare lesen, anlegen und speichern,
// samt den Aufzählungen der Aktivitätsarten.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// Aktivitätstypen, deren Formular die App kennt: anlegen und ändern.
/// Ein Typ kommt erst hinein, wenn sein Formular im Testkurs gemessen ist.
/// Die Übersicht „Unterstützte Aktivitäten und Fragetypen" in README.md
/// (Teil 2) im selben Zug nachziehen.
const Set<String> schreibbareModule = {
  'page',
  'label',
  'assign',
  'folder',
  'subsection',
  'book',
  'quiz',
  'qbank', //
  'checklist', 'wiki', 'board', 'kanban', 'url', 'resource', 'subcourse', 'questionnaire',
};

/// Nur bestehende Formulare: kein Anlegen und keine Dateiverwaltung.
/// Werte und Auswahloptionen werden aus dem jeweiligen Formular ermittelt.
/// Bei `choicegroup` ist `generallimitation` bewusst ausgeschlossen: Moodle
/// speichert das Feld nicht; im Browser füllt es nur per Schaltfläche die
/// versteckten `group_<id>_limit`-Felder. Die setzt `gruppenlimits`
/// (formular.dart), nur für die ausgewählten Gruppen; die Auswahl selbst
/// setzt `gruppenauswahl` aus Gruppen, die es im Kurs schon gibt.
const Map<String, Set<String>> optionsModule = {
  'choicegroup': {'name', 'showdescription', 'multipleenrollmentspossible',
    'maxenrollments', 'showresults', 'publish', 'allowupdate', 'showunanswered',
    'onlyactive', 'limitanswers', 'sortgroupsby',
    'defaultgroupdescriptionstate', 'timerestrict', 'timeopen', 'timeclose',
    'groupmode', 'groupingid', 'gruppenauswahl', 'gruppenlimits',
    'availabilityconditionsjson'},
  'lightboxgallery': {'name', 'showdescription', 'perpage', 'captionfull',
    'captionpos', 'sortby', 'autoresizegroup', 'resize', 'comments', 'ispublic', 'extinfo',
    'availabilityconditionsjson'},
};

/// Aktivitätstypen, bei denen `aendern` ausschließlich Gruppenmodus,
/// Gruppierung und Voraussetzungen ändert -- keine Texte, Dateien oder
/// anderen Einstellungen, kein Anlegen. Ein Typ kommt erst hinein, wenn sein Formular so im
/// Testkurs gemessen ist (E33). Die Positivliste und die Prüfungen in
/// formular_schreiben.dart richten sich nach dieser einen Stelle.
const Set<String> nurGruppenModule = {'collabora'};

/// Die Gruppenfelder eines Aktivitätsformulars.
const List<String> gruppenFelder = ['groupmode', 'groupingid'];

/// Die Einstellungen, die bei [nurGruppenModule] geändert werden dürfen.
const List<String> nurGruppenAenderbar = [
  ...gruppenFelder,
  'availabilityconditionsjson',
];

/// Module, die das allgemeine Werkzeug anlegen kann. Lernlandkarten
/// verwenden ihr eigenes, separat geprüftes Änderungswerkzeug.
const Set<String> anlegbareModule = {
  ...schreibbareModule,
  'learningmap',
};

final List<Erlaubt> aktivitaetRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/course/modedit\.php$',
    'Bearbeitungsformular lesen',
    parameter: (q) => q.length == 1 && istZahl(q['update']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/learningmap/view\.php$',
    'Lernlandkarte ansehen',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/course/modedit\.php$',
    'Formular „Aktivität anlegen"',
    parameter: (q) =>
        nurSchluessel(q, {
          'add',
          'type',
          'course',
          'section',
          'return',
          'sr',
        }) &&
        anlegbareModule.contains(q['add']) &&
        istZahl(q['course']) &&
        istZahl(q['section']),
  ),
  Erlaubt(
    'POST',
    r'^/course/modedit\.php$',
    'Aktivität speichern',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final modul = wertIn(f, 'modulename');
      // Befragung: nie die Fragen einer Vorlage übernehmen (#26).
      if (modul == 'questionnaire' && (wertIn(f, 'create') ?? 'new-0') != 'new-0') return false;
      return istZahl(wertIn(f, 'course')) &&
          (schreibbareModule.contains(modul) &&
                  wertIn(f, '_qf__mod_${modul}_mod_form') != null ||
              optionsModule.containsKey(modul) &&
                  wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
                  istNummer(wertIn(f, 'update')) ||
              nurGruppenModule.contains(modul) &&
                  wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
                  istNummer(wertIn(f, 'update')) &&
                  const {'0', '1', '2'}.contains(wertIn(f, 'groupmode')) &&
                  istZahl(wertIn(f, 'groupingid')) ||
              modul == 'learningmap' &&
                  wertIn(f, '_qf__mod_learningmap_mod_form') != null &&
                  wertIn(f, 'placestore') != null &&
                  (wertIn(f, 'update') == null
                      ? istZahl(wertIn(f, 'section'))
                      : istZahl(wertIn(f, 'update'))));
    },
  ),
]);
