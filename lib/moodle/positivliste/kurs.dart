// Positivliste, Bereich Kurs (E3): Kursseite, Abschnitte, Filter, Notenstufen,
// Kursblöcke und Kursformulare.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

bool _foundBlock(PositivStand stand, Map<String, String> q, String key) =>
    stand.courseBlocks.contains((course: int.tryParse(q['id'] ?? ''), block: int.tryParse(q[key] ?? '')));

final _blockFormField = RegExp(
  r'^(blockid|blockname|blockregion|pagehash|sesskey|_qf__block_completion_progress_edit_form|'
  r'mform_(isexpanded|showmore)_id_\w+|_qf__force_multiselect_submission|'
  r'config_(orderby|longbars|progressBarIcons|showpercentage|progressTitle|activitiesincluded|group)|'
  r'config_selectactivities(\[\])?|bui_(pagetypepattern|subpagepattern|contexts|defaultregion|defaultweight|visible|region|weight)|'
  r'submitbutton)$',
);

bool _isLetterForm(PositivStand stand, Map<String, String> q) =>
    q.length == 2 && stand.letterContexts.contains(q['id']) && q['edit'] == '1';

final _letterFormField = RegExp(
  r'^(id|sesskey|_qf__edit_letter_form|mform_isexpanded_id_gradeletters|gradeentrycount|override|submitbutton|'
  r'(gradeletter|gradeboundary)\[\d+\])$',
);

List<Erlaubt> kursRegeln(PositivStand stand) => [
  Erlaubt(
    'GET',
    r'^/course/editsection\.php$',
    'Abschnittsformular lesen',
    parameter: (q) => nurSchluessel(q, {'id', 'sr'}) && istZahl(q['id']),
    lesend: true,
  ),
  // Nur lesen: Mit Formularwerten würde dieselbe Adresse Filter umschalten.
  Erlaubt(
    'GET',
    r'^/filter/manage\.php$',
    'Filtereinstellungen eines Kurses oder einer Aktivität (kurs_filter)',
    parameter: (q) => q.length == 1 && istZahl(q['contextid']),
    lesend: true,
  ),
  // Schreiben nur, was das Formular der Seite sendet: Kontext, sesskey, je
  // Filter ein Wert (1 an, -1 aus, 0 Standard) und der Knopf savechanges
  // (filter_setzen). Kein `filter=` (die Seite mit den Einstellungen eines
  // einzelnen Filters), kein `return`.
  Erlaubt(
    'POST',
    r'^/filter/manage\.php$',
    'Textfilter eines Kurses oder einer Aktivität setzen (filter_setzen)',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        stand.filterKontexte.contains(wertIn(f, 'contextid')) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        wertIn(f, 'savechanges') != null &&
        f.every(
          (e) =>
              const {'contextid', 'sesskey', 'savechanges'}.contains(e.key) ||
              (RegExp(r'^[a-z][a-z0-9_]{0,60}$').hasMatch(e.key) && const {'1', '0', '-1'}.contains(e.value)),
        ),
  ),
  // Letter steps of a course (#568): only the form, only for a course the app
  // determined itself ([stand.letterContexts]).
  Erlaubt(
    'GET',
    r'^/grade/edit/letter/index\.php$',
    'Notenstufen eines Kurses: Formular lesen',
    parameter: (q) => _isLetterForm(stand, q),
  ),
  Erlaubt(
    'POST',
    r'^/grade/edit/letter/index\.php$',
    'Notenstufen eines Kurses speichern (notenstufen_setzen)',
    parameter: (q) => _isLetterForm(stand, q),
    formular: (f) =>
        stand.letterContexts.contains(wertIn(f, 'id')) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        wertIn(f, '_qf__edit_letter_form') == '1' &&
        f.every((e) => _letterFormField.hasMatch(e.key)),
  ),
  Erlaubt(
    'POST',
    r'^/course/editsection\.php$',
    'Abschnitt speichern',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        istZahl(wertIn(f, 'id')) && f.any((e) => e.key.startsWith('_qf__')),
  ),
  // Wiederherstellen (wiederherstellung.dart): die gemessenen Schritte.
  Erlaubt(
    'GET',
    r'^/course/view\.php$',
    'Kurs ansehen (Gegenlesen, Kontext; UNGEMESSEN)',
    parameter: (q) => nurSchluessel(q, {'id'}) && istZahl(q['id']),
  ),
  // Course blocks (course_blocks.dart, #216): editing on and off for the
  // app's session, adding a completion progress block, and for a block found
  // on the course page its settings form and its removal.
  Erlaubt(
    'GET',
    r'^/course/view\.php$',
    'Kursblock: Bearbeiten ein- oder ausschalten',
    parameter: (q) =>
        q.length == 3 && istZahl(q['id']) && const {'0', '1'}.contains(q['edit']) && istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/course/view\.php$',
    'Kursblock „Abschlussfortschritt“ hinzufügen',
    parameter: (q) =>
        q.length == 3 && istZahl(q['id']) && q['bui_addblock'] == 'completion_progress' && istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/course/view\.php$',
    'Kursblock: Einstellungsformular lesen',
    parameter: (q) => q.length == 3 && _foundBlock(stand, q, 'bui_editid') && istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'POST',
    r'^/course/view\.php$',
    'Kursblock: Einstellungen speichern',
    parameter: (q) => q.length == 2 && _foundBlock(stand, q, 'bui_editid'),
    formular: (f) =>
        f.every((e) => _blockFormField.hasMatch(e.key)) &&
        wertIn(f, 'blockname') == 'completion_progress' &&
        wertIn(f, '_qf__block_completion_progress_edit_form') == '1' &&
        istGesetzt(wertIn(f, 'sesskey')),
  ),
  Erlaubt(
    'GET',
    r'^/course/view\.php$',
    'Kursblock entfernen',
    parameter: (q) =>
        q.length == 4 && _foundBlock(stand, q, 'bui_deleteid') && q['bui_confirm'] == '1' && istGesetzt(q['sesskey']),
  ),
  // Kursformular (nur für die Kategorie eines neuen Kurses): ohne Angabe oder mit category.
  Erlaubt(
    'GET',
    r'^/course/edit\.php$',
    'Kursformular lesen (Kategorie des neuen Kurses)',
    parameter: (q) =>
        nurSchluessel(q, {'category'}) &&
        (q['category'] == null || istZahl(q['category'])),
  ),
  // The settings form of a course, only to see whether completion tracking
  // is on for the site (instance offer, E47). Read by the app alone.
  Erlaubt(
    'GET',
    r'^/course/edit\.php$',
    'Kursformular lesen (Abschlussverfolgung der Instanz)',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
  ),
  // Kursverwaltung der Kategorie (Kontext der Kategorie; UNGEMESSEN).
  Erlaubt(
    'GET',
    r'^/course/management\.php$',
    'Kategorie ansehen (Kontext; UNGEMESSEN)',
    parameter: (q) =>
        nurSchluessel(q, {'categoryid'}) && istZahl(q['categoryid']),
  ),
];
