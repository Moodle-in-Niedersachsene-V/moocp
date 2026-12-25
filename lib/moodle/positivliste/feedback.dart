// Positivliste, Bereich Feedback-Fragen (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// The item types whose form the app fills (feedback_questions.dart).
const _types = {'multichoice', 'multichoicerated', 'numeric', 'textfield', 'textarea', 'info', 'label'};

final _field = RegExp(r'^(sesskey|cmid|id|feedback|template|typ|hasvalue|options|position|clone_item|'
    r'save_item|update_item|required|name|label|dependitem|dependvalue|mform_isexpanded_id_\w+|'
    r'subtype|horizontal|hidenoselect|ignoreempty|values|rangefrom|rangeto|itemsize|itemmaxlength|'
    r'itemwidth|itemheight|presentation|presentation_editor\[(text|format|itemid)\])$');

/// Never „save as new item" (clone_item), and only the form of a known type.
bool _itemForm(Felder f) {
  final type = wertIn(f, 'typ');
  return _types.contains(type) &&
      wertIn(f, '_qf__feedback_${type}_form') == '1' &&
      istZahl(wertIn(f, 'cmid')) &&
      (wertIn(f, 'clone_item') ?? '0') == '0' &&
      f.every((e) => e.key == '_qf__feedback_${type}_form' || _field.hasMatch(e.key));
}

final List<Erlaubt> feedbackRegeln = List.unmodifiable([
  // Feedback (#654): the list of questions, their forms and the overview,
  // which names only the number of submissions. Not `lesend`: a plugin would
  // get that number unfiltered. Never import.php (it can delete all
  // questions), never show_entries.php or analysis.php (answers, block list).
  Erlaubt(
    'GET',
    r'^/mod/feedback/edit\.php$',
    'Feedback: die Fragen',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
  ),
  Erlaubt(
    'GET',
    r'^/mod/feedback/view\.php$',
    'Feedback: Übersicht mit der Zahl der Abgaben',
    parameter: (q) => q.length == 2 && istZahl(q['id']) && q['group'] == '0',
  ),
  Erlaubt(
    'GET',
    r'^/mod/feedback/edit_item\.php$',
    'Feedback: Formular einer Frage',
    // Never typ=pagebreak: that GET would create one.
    parameter: (q) =>
        (q.length == 1 && istZahl(q['id'])) || (q.length == 2 && istZahl(q['cmid']) && _types.contains(q['typ'])),
  ),
  Erlaubt(
    'POST',
    r'^/mod/feedback/edit_item\.php$',
    'Feedback: Frage speichern',
    parameter: (q) => q.isEmpty,
    formular: _itemForm,
  ),
  Erlaubt(
    'POST',
    r'^/mod/feedback/edit_item\.php$',
    'Feedback: Seitenumbruch anlegen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        f.length == 3 &&
        istZahl(wertIn(f, 'cmid')) &&
        wertIn(f, 'typ') == 'pagebreak' &&
        istGesetzt(wertIn(f, 'sesskey')),
  ),
  Erlaubt(
    'POST',
    r'^/mod/feedback/edit\.php$',
    'Feedback: Frage löschen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        f.length == 3 && istZahl(wertIn(f, 'id')) && istZahl(wertIn(f, 'deleteitem')) && istGesetzt(wertIn(f, 'sesskey')),
  ),
]);
