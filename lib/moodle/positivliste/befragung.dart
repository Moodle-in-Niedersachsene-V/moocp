// Positivliste, Bereich Befragung (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// Die Typen der Befragungsfragen, deren Formular gemessen ist (befragung.dart).
const _befragungsTypen = {'1', '2', '3', '4', '5', '6', '8', '9', '10', '100'};

bool _befragungLesend(Map<String, String> q) {
  if (!istZahl(q['id'])) return false;
  return switch (q['action']) {
    null => q.length == 1 ||
        // Ziel der Umleitung nach dem Speichern.
        nurSchluessel(q, {'id', 'lasttypeid', 'lastrequired'}),
    'question' => q.length == 3 && (istZahl(q['qid']) || _befragungsTypen.contains(q['typeid'])),
    'confirmdelquestion' => q.length == 3 && istZahl(q['qid']),
    _ => false,
  };
}

final _befragungsFeld = RegExp(r'^(sesskey|id|qid|sid|typeid|action|_qf__mod_questionnaire_edit_question_form|'
    r'mform_isexpanded_id_\w+|name|required|length|precise|content\[(text|format|itemid)\]|allchoices|'
    r'allnameddegrees|num_choices|extradata|numdependencies_(and|or)|depend(questions|logic)_(and|or)\[\d+\]|'
    r'submitbutton)$');

/// Nie makecopy, delq, togglerequired oder ein anderer Schalter, den
/// questions.php auch aus dem Formular liest.
bool _befragungFrage(Felder f) =>
    wertIn(f, '_qf__mod_questionnaire_edit_question_form') == '1' &&
    wertIn(f, 'action') == 'question' &&
    istZahl(wertIn(f, 'id')) &&
    _befragungsTypen.contains(wertIn(f, 'typeid')) &&
    f.every((e) => _befragungsFeld.hasMatch(e.key));

final List<Erlaubt> befragungRegeln = List.unmodifiable([
  // Befragung (#26): nur die Fragenübersicht, die Formulare der gemessenen
  // Typen und die Löschbestätigung (sie zeigt, ob es Antworten gibt).
  // Nicht `lesend`: Ein Plugin bekäme die Zahl der Antworten sonst ungefiltert.
  const Erlaubt(
    'GET',
    r'^/mod/questionnaire/questions\.php$',
    'Befragung: die Fragen',
    parameter: _befragungLesend,
  ),
  Erlaubt(
    'POST',
    r'^/mod/questionnaire/questions\.php$',
    'Befragung: Frage speichern',
    parameter: (q) => q.isEmpty,
    formular: _befragungFrage,
  ),
  Erlaubt(
    'POST',
    r'^/mod/questionnaire/questions\.php$',
    'Befragung: Frage in den Löschbereich verschieben',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        f.length == 3 && istZahl(wertIn(f, 'id')) && istGesetzt(wertIn(f, 'sesskey')) && istZahl(wertIn(f, 'delq')),
  ),
  Erlaubt(
    'POST',
    r'^/mod/questionnaire/questions\.php$',
    'Befragung: Seitenumbruch anlegen',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    formular: (f) =>
        f.length == 4 &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        wertIn(f, 'lastrequired') == '' &&
        wertIn(f, 'typeid') == '99' &&
        wertIn(f, 'addqbutton') == '1',
  ),
]);
