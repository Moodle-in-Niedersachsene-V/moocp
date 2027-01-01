// Positivliste, Bereich Aktivitäten (E3): Formulare lesen, anlegen und speichern.
// Die Modulnamen hier öffnen die Adressen und sonst nichts; was an einer Art
// lesbar und änderbar ist, sagt ihre Artbeschreibung (E50), die keine Adresse
// öffnet. Ein Test hält die Namen auf beiden Seiten gleich.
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
  'checklist', 'wiki', 'board', 'kanban', 'url', 'resource', 'subcourse', 'questionnaire', 'choice',
  'feedback',
  'forum',
  'glossary',
  'h5pactivity',
  'scorm',
  'lesson',
  'workshop',
  'data',
};

/// Existing activities whose form is saved only for descriptions and settings.
const Set<String> optionsModule = {
  'stickynotes',
  'choicegroup',
  'lightboxgallery',
  'etherpadlite',
  'hotquestion',
  'ratingallocate',
  'mootimeter',
  'attendance',
};

/// Module whose existing forms can be saved for group settings (E33).
const Set<String> nurGruppenModule = {'collabora'};

/// Module, die das allgemeine Werkzeug anlegen kann. Lernlandkarten
/// verwenden ihr eigenes, separat geprüftes Änderungswerkzeug.
const Set<String> anlegbareModule = {
  'stickynotes',
  ...schreibbareModule,
  'learningmap',
  'choicegroup',
  'lightboxgallery',
  'collabora',
  'etherpadlite',
  'hotquestion',
  'ratingallocate',
  'mootimeter',
  'attendance',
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
  // The map editor for the map prototype (lernlandkarte_editor.dart): these two
  // modules, each alone (revision -1), and no other script of the instance.
  Erlaubt(
    'GET',
    r'^/lib/requirejs\.php/-1/mod_learningmap/(placestore|learningmap)\.js$',
    'Module des Karteneditors laden',
    parameter: (q) => q.isEmpty,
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
      if (!istZahl(wertIn(f, 'course')) || wertIn(f, '_qf__mod_${modul}_mod_form') == null) return false;
      if (schreibbareModule.contains(modul)) return true;

      final update = wertIn(f, 'update');
      final add = wertIn(f, 'add');
      final section = wertIn(f, 'section');
      if (modul == 'learningmap') {
        return wertIn(f, 'placestore') != null && istZahl(update ?? section);
      }
      final groupsOnly = nurGruppenModule.contains(modul);
      if (!optionsModule.contains(modul) && !groupsOnly) return false;

      const unset = {null, '', '0'};
      if (!unset.contains(add)) {
        return add == modul && anlegbareModule.contains(modul) &&
            unset.contains(update) && istZahl(section) &&
            (modul != 'lightboxgallery' || wertIn(f, 'visible') == '0') &&
            (modul != 'collabora' ||
                wertIn(f, 'visible') == '0' && wertIn(f, 'format') == 'upload' &&
                istNummer(wertIn(f, 'initialfile_filemanager')));
      }
      return istNummer(update) &&
          (!groupsOnly ||
              const {'0', '1', '2'}.contains(wertIn(f, 'groupmode')) &&
                  istZahl(wertIn(f, 'groupingid')));
    },
  ),
]);
