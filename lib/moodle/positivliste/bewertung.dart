// Positivliste, Bereich Bewertungsschema (E3): nur Definitionen, keine Bewertungen.
// Die Notenstufen eines Kurses stehen in kurs.dart.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> bewertungRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/grade/grading/manage\.php$',
    'Bewertungsmethode einer Aufgabe (Definition, keine Bewertung)',
    parameter: (q) =>
        nurSchluessel(q, {'contextid', 'component', 'area'}) &&
        istZahl(q['contextid']) &&
        q['component'] == 'mod_assign',
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/grade/grading/form/(rubric|guide)/edit\.php$',
    'Bewertungsschema: Definitionsformular',
    parameter: (q) => q.length == 1 && istZahl(q['areaid']),
    lesend: true,
  ),
  Erlaubt(
    'POST',
    r'^/grade/grading/form/(rubric|guide)/edit\.php$',
    'Bewertungsschema speichern (Definition)',
    parameter: (q) => nurSchluessel(q, {'areaid'}),
    formular: (f) =>
        hatMarke(f, RegExp(r'^_qf__gradingform_(rubric|guide)_')) &&
        istZahl(wertIn(f, 'areaid')),
  ),
]);
