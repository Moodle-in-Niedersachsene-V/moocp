// Positivliste, Bereich STACK (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> stackRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/question/type/stack/questiontestrun\.php$',
    'STACK: Fragetests und Varianten',
    parameter: (q) =>
        nurSchluessel(q, {'questionid', 'cmid', 'seed'}) &&
        istZahl(q['questionid']),
  ),
  // Nur über eine Frage: Ohne questionid öffnet STACK den Notizblock nur
  // Administratoren (stack.dart, stackCas).
  Erlaubt(
    'GET',
    r'^/question/type/stack/adminui/caschat\.php$',
    'STACK: CAS-Notizblock',
    parameter: (q) =>
        q.length == 2 && istZahl(q['questionid']) && istZahl(q['cmid']),
    lesend: true,
  ),
  // Das Formular der Testseite: mehrere zufällige oder genau eine
  // Variante, je nach Knopf (stack.dart, stackVarianten).
  Erlaubt(
    'GET',
    r'^/question/type/stack/deploy\.php$',
    'STACK: Varianten einsetzen',
    parameter: (q) =>
        istZahl(q['questionid']) &&
        istZahl(q['cmid']) &&
        istGesetzt(q['sesskey']) &&
        ((q.length == 5 &&
                istZahl(q['deploy']) &&
                q['deploysinglebtn'] == '1') ||
            (q.length == 6 &&
                istZahl(q['deploymany']) &&
                q['deploymanybtn'] == '1' &&
                q['deployhalt'] == 'on')),
  ),
  // Der Notizblock rechnet nur. Mit questionid hat sein Formular auch
  // „Speichern" (action = savechat), das Variablen und Feedback ohne neue
  // Version in die Frage schreibt -- darum genau ein action, und das ist go.
  Erlaubt(
    'POST',
    r'^/question/type/stack/adminui/caschat\.php$',
    'STACK: Ausdruck ausrechnen',
    parameter: (q) =>
        q.length == 2 && istZahl(q['questionid']) && istZahl(q['cmid']),
    formular: (f) =>
        f.every(
          (e) =>
              const {'cas', 'maximavars', 'simp', 'action'}.contains(e.key),
        ) &&
        f.where((e) => e.key == 'action').map((e) => e.value).join('|') ==
            'go',
  ),
]);
