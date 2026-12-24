// Positivliste, Bereich Wiki (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> wikiRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/wiki/view\.php$',
    'Wiki: Startseite oder eine Seite',
    parameter: (q) => q.length == 1 && (istZahl(q['id']) || istZahl(q['pageid'])),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/wiki/map\.php$',
    'Wiki: Seitenliste (option 5; 1 und 6 zeigen Namen)',
    parameter: (q) =>
        q.length == 2 && istZahl(q['pageid']) && q['option'] == '5',
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/wiki/create\.php$',
    'Wiki: Formular für eine neue Seite',
    parameter: (q) =>
        (q.length == 3 &&
            istZahl(q['swid']) &&
            istGesetzt(q['title']) &&
            q['action'] == 'new') ||
        // Ohne erste Seite leitet view.php hierher um -- nur das gemeinsame Wiki (uid 0).
        (q.length == 4 &&
            istZahl(q['wid']) &&
            (q['group'] == '' || istZahl(q['group'])) &&
            q['uid'] == '0' &&
            q.containsKey('title')),
  ),
  Erlaubt(
    'POST',
    r'^/mod/wiki/(create|view)\.php$',
    'Wiki: neue Seite anlegen',
    parameter: (q) =>
        nurSchluessel(q, {
          'action',
          'wid',
          'swid',
          'group',
          'uid',
          'title',
          'id',
          'pageid',
        }) &&
        (q['uid'] ?? '0') == '0',
    formular: (f) =>
        istGesetzt(wertIn(f, 'pagetitle')) &&
        hatMarke(f, RegExp(r'^_qf__mod_wiki_create_form$')),
  ),
  Erlaubt(
    'GET',
    r'^/mod/wiki/edit\.php$',
    'Wiki: Bearbeitungsformular (nur zum Speichern)',
    parameter: (q) => q.length == 1 && istZahl(q['pageid']),
  ),
  Erlaubt(
    'POST',
    r'^/mod/wiki/edit\.php$',
    'Wiki: Seite speichern',
    parameter: (q) =>
        nurSchluessel(q, {'pageid', 'section', 'contentformat'}),
    formular: (f) =>
        wertIn(f, 'newcontent_editor[text]') != null &&
        istGesetzt(wertIn(f, 'editoption')),
  ),
  Erlaubt(
    'GET',
    r'^/mod/wiki/admin\.php$',
    'Wiki: Seite löschen',
    parameter: (q) =>
        q.length == 5 &&
        istZahl(q['pageid']) &&
        istZahl(q['delete']) &&
        q['option'] == '1' &&
        q['listall'] == '1' &&
        istGesetzt(q['sesskey']),
  ),
]);
