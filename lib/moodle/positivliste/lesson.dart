// Positivliste, Bereich Lektionsseiten (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// The page types with a form, and those Moodle creates right away
/// (lesson_pages.dart): endofbranch, cluster, endofcluster.
const _formTypes = {'1', '2', '3', '5', '8', '10', '20'};
const _directTypes = {'21', '30', '31'};

final _field = RegExp(r'^(sesskey|id|pageid|qtype|title|edit|firstpage|submitbutton|qoption|layout|display|'
    r'enableotheranswers|mform_isexpanded_id_\w+|_qf__lesson_add_page_form_\w+|'
    r'contents_editor\[(text|format|itemid)\]|(answer|response)_editor\[\d+\](\[(text|format|itemid)\])?|'
    r'(jumpto|score)\[\d+\])$');

final List<Erlaubt> lessonRegeln = List.unmodifiable([
  // Lessons (#389): the list of pages, the form of a page, deleting and
  // moving. Never report.php, essay.php, view.php, grade.php (attempts and
  // names) or import.php. Without „mode": it would set a user preference.
  Erlaubt(
    'GET',
    r'^/mod/lesson/edit\.php$',
    'Lektion: die Seiten',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
  ),
  Erlaubt(
    'GET',
    r'^/mod/lesson/editpage\.php$',
    'Lektion: Formular einer Seite',
    // Never a sesskey: with one, this GET creates structure pages.
    parameter: (q) =>
        istZahl(q['id']) &&
        istZahl(q['pageid']) &&
        ((q.length == 3 && q['edit'] == '1') ||
            (_formTypes.contains(q['qtype']) && (q.length == 3 || (q.length == 4 && q['firstpage'] == '1')))),
  ),
  Erlaubt(
    'POST',
    r'^/mod/lesson/editpage\.php$',
    'Lektion: Seite speichern',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        istZahl(wertIn(f, 'id')) &&
        istZahl(wertIn(f, 'pageid')) &&
        _formTypes.union(_directTypes).contains(wertIn(f, 'qtype')) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        f.every((e) => _field.hasMatch(e.key)),
  ),
  Erlaubt(
    'POST',
    r'^/mod/lesson/lesson\.php$',
    'Lektion: Seite löschen oder verschieben',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final action = wertIn(f, 'action');
      return istZahl(wertIn(f, 'id')) &&
          istZahl(wertIn(f, 'pageid')) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          ((action == 'delete' && f.length == 4) ||
              (action == 'moveit' && f.length == 5 && istZahl(wertIn(f, 'after'))));
    },
  ),
]);
