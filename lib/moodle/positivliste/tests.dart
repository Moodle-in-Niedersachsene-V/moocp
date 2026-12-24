// Positivliste, Bereich Zusammenstellung eines Tests (E3, E9).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> testRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/quiz/edit\.php$',
    'Zusammenstellung eines Tests',
    parameter: (q) => q.length == 1 && istZahl(q['cmid']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/quiz/edit\.php$',
    'Test: Testabschnitt anlegen',
    parameter: (q) =>
        q.length == 3 && istZahl(q['cmid']) && istZahl(q['addsectionatpage']) && istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/mod/quiz/edit\.php$',
    'Frage in einen Test einfügen',
    parameter: (q) =>
        q.length == 4 &&
        istZahl(q['cmid']) &&
        istZahl(q['addquestion']) &&
        istZahl(q['addonpage']) &&
        istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'POST',
    r'^/mod/quiz/edit\.php$',
    'Test: Seiten neu aufteilen oder Beste Bewertung',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final k = f.map((e) => e.key).toSet();
      return istZahl(wertIn(f, 'cmid')) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          (k.length == 4 &&
                  k.containsAll({'questionsperpage', 'repaginate'}) ||
              k.length == 4 && k.containsAll({'maxgrade', 'savechanges'}));
    },
  ),
  Erlaubt(
    'POST',
    r'^/mod/quiz/edit_rest\.php$',
    'Test: Punkte, Reihenfolge, Platz entfernen, Fragen mischen, Seitenumbruch, Testabschnitte, Bedingung',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final k = f.map((e) => e.key).toSet();
      final klasse = wertIn(f, 'class'),
          feld = wertIn(f, 'field'),
          aktion = wertIn(f, 'action');
      return k.every(
            const {
              'class',
              'field',
              'action',
              'id',
              'maxmark',
              'previousid',
              'page',
              'newshuffle', //
              'value', 'newheading',
              'sesskey', 'courseid', 'quizid',
            }.contains,
          ) &&
          istZahl(wertIn(f, 'id')) &&
          istZahl(wertIn(f, 'quizid')) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          // value und newheading nur beim jeweils eigenen Feld.
          k.contains('value') == (feld == 'updatepagebreak' || feld == 'updatedependency') &&
          k.contains('newheading') == (feld == 'updatesectiontitle') &&
          k.contains('newshuffle') == (feld == 'updateshufflequestions') &&
          ((klasse == 'resource' &&
                  ((aktion == null &&
                          (feld == 'updatemaxmark' ||
                              feld == 'move' ||
                              feld == 'updatepagebreak' && const {'1', '2'}.contains(wertIn(f, 'value')) ||
                              feld == 'updatedependency' && const {'0', '1'}.contains(wertIn(f, 'value')))) ||
                      (aktion == 'DELETE' && feld == null))) ||
              (klasse == 'section' &&
                  ((aktion == null &&
                          (feld == 'updatesectiontitle' ||
                              feld == 'updateshufflequestions' &&
                                  const {'0', '1'}.contains(wertIn(f, 'newshuffle')))) ||
                      (aktion == 'DELETE' && feld == null))));
    },
  ),
]);
