// Positivliste, Bereich Datenbank: Felder und Vorlagen (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// The template pages the app reads; never the JavaScript one.
const _readModes = {'listtemplate', 'singletemplate', 'asearchtemplate', 'addtemplate', 'rsstemplate', 'csstemplate'};

/// What each writable template page may send: never CSS or JavaScript.
const _templateFields = <String, Set<String>>{
  'listtemplate': {'listtemplate', 'listtemplateheader', 'listtemplatefooter'},
  'singletemplate': {'singletemplate'},
  'asearchtemplate': {'asearchtemplate'},
  'addtemplate': {'addtemplate'},
  'rsstemplate': {'rsstemplate', 'rsstitletemplate'},
};

final _fieldKey =
    RegExp(r'^(sesskey|d|id|mode|type|fid|name|description|required|param\d+(\[\])?|confirm|defaultsort|defaultsortdir)$');

final List<Erlaubt> databaseRegeln = List.unmodifiable([
  // Database (#658): the fields and templates of the activity. Never view.php,
  // edit.php, export.php, import.php or preset.php (entries and names of
  // learners and of preset authors).
  Erlaubt(
    'GET',
    r'^/mod/data/field\.php$',
    'Datenbank: Felder und das Formular eines Feldes',
    parameter: (q) =>
        istZahl(q['id']) &&
        (q.length == 1 ||
            (q.length == 3 && q['mode'] == 'new' && RegExp(r'^[a-z]+$').hasMatch(q['newtype'] ?? '')) ||
            (q.length == 4 && q['mode'] == 'display' && istZahl(q['fid']) && istGesetzt(q['sesskey']))),
  ),
  Erlaubt(
    'POST',
    r'^/mod/data/field\.php$',
    'Datenbank: Feld anlegen, ändern, löschen, Sortierung',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final mode = wertIn(f, 'mode');
      return const {'add', 'update', 'delete', 'sort'}.contains(mode) &&
          (istZahl(wertIn(f, 'id')) || istZahl(wertIn(f, 'd'))) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          (mode != 'delete' || (istZahl(wertIn(f, 'fid')) && wertIn(f, 'confirm') == '1')) &&
          f.every((e) => _fieldKey.hasMatch(e.key));
    },
  ),
  Erlaubt(
    'GET',
    r'^/mod/data/templates\.php$',
    'Datenbank: Vorlagen',
    // Never „useeditor" (a setting) or „action" (resets all templates).
    parameter: (q) => q.length == 2 && istZahl(q['id']) && _readModes.contains(q['mode']),
  ),
  Erlaubt(
    'POST',
    r'^/mod/data/templates\.php$',
    'Datenbank: eine Vorlage speichern oder zurücksetzen',
    parameter: (q) => q.length == 2 && istZahl(q['id']) && _templateFields.containsKey(q['mode']),
    // Without „resetall": it would reset all templates, also CSS and
    // JavaScript. Which fields belong to the page, the tool sees to.
    formular: (f) =>
        istGesetzt(wertIn(f, 'sesskey')) &&
        f.every((e) =>
            e.key == 'sesskey' ||
            (e.key == 'defaultform' && e.value == '1') ||
            _templateFields.values.any((s) => s.contains(e.key))),
  ),
]);
