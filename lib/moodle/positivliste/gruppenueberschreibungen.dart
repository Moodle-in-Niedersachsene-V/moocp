// Positivliste, Bereich Gruppenüberschreibungen beim Test (E3).
import 'erlaubt.dart';

/// Das Formular einer Gruppenüberschreibung (#567). Die Angaben, um wen und
/// was es geht (`cmid`, `id`, `action`), stehen nur in der Adresse, nie im
/// Formular, und ein `userid` gibt es nie.
bool _gruppenueberschreibungsFormular(Felder f) =>
    wertIn(f, '_qf__mod_quiz_form_edit_override_form') == '1' &&
    istGesetzt(wertIn(f, 'sesskey')) &&
    !f.any((e) => const {'userid', 'cmid', 'id', 'action', 'reset', 'resetbutton'}.contains(e.key)) &&
    (wertIn(f, 'groupid') == null || istNummer(wertIn(f, 'groupid')));

final List<Erlaubt> gruppenueberschreibungRegeln = List.unmodifiable([
  // ---- Gruppenüberschreibungen beim Test (#567). Nur der Gruppenmodus:
  // Liste und neues Formular nennen Gruppen, keine Personen (am
  // Moodle-Quelltext geprüft). Was eine Nummer braucht, gilt nur für die
  // Überschreibungen, die die Gruppenliste genannt hat.
  Erlaubt(
    'GET', r'^/mod/quiz/overrides\.php$', 'Test: Liste der Gruppenüberschreibungen',
    parameter: (q) => q.length == 2 && istNummer(q['cmid']) && q['mode'] == 'group',
  ),
  Erlaubt(
    'GET', r'^/mod/quiz/overrideedit\.php$', 'Test: Formular für eine neue Gruppenüberschreibung',
    parameter: (q) => q.length == 2 && istNummer(q['cmid']) && q['action'] == 'addgroup',
  ),
  Erlaubt(
    'POST', r'^/mod/quiz/overrideedit\.php$', 'Test: neue Gruppenüberschreibung speichern',
    parameter: (q) => q.length == 2 && istNummer(q['cmid']) && q['action'] == 'addgroup',
    formular: (f) => _gruppenueberschreibungsFormular(f) && istNummer(wertIn(f, 'groupid')),
  ),
  Erlaubt(
    'GET', r'^/mod/quiz/overrideedit\.php$', 'Test: Formular einer Gruppenüberschreibung',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    nurGruppenueberschreibung: true,
  ),
  Erlaubt(
    'POST', r'^/mod/quiz/overrideedit\.php$', 'Test: Gruppenüberschreibung speichern',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    formular: _gruppenueberschreibungsFormular,
    nurGruppenueberschreibung: true,
  ),
  Erlaubt(
    'POST', r'^/mod/quiz/overridedelete\.php$', 'Test: Gruppenüberschreibung löschen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        f.length == 3 && istNummer(wertIn(f, 'id')) && wertIn(f, 'confirm') == '1' && istGesetzt(wertIn(f, 'sesskey')),
    nurGruppenueberschreibung: true,
  ),
]);
