// Database fields and templates (mod_data): the tools datenbank_lesen and
// datenbank_aendern. Only field.php and templates.php -- never view.php,
// edit.php, export.php, import.php or preset.php (entries and names; A1, block
// list).
//
// From the source of Moodle 5.1 (mod/data), nothing measured:
// - field.php lists the fields; everything else about one is in its form
//   (`mode=display`). Without fields it and templates.php show only a „nothing
//   there yet" page.
// - A field form that omits a parameter empties it, so the whole form is sent.
//   A field type cannot change.
// - Renaming a field replaces its tags in the list, single, search, entry and
//   RSS templates; deleting removes them there, and its contents in all
//   entries (with the last field all entries). No page says whether there are
//   entries, so deleting and removing options only happens in a database the
//   app created hidden in this session and that still is hidden.
// - A new field is appended to a single, entry or RSS template of one's own.
// - A template page shows Moodle's default where the database holds none,
//   without storing it. Only the fields sent are saved. Resetting „all"
//   templates would also reset CSS and JavaScript and is never sent.
// - An entry template with a tag twice is not saved, but Moodle says it is.
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'editor_text_check.dart';
import 'formular.dart';
import 'formular_lesen.dart' show Formularziel;
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'senden.dart';
import 'zeilenvergleich.dart';

part 'database_change.dart';

const _base = '/mod/data';

const _optionTypes = {'menu', 'radiobutton', 'multimenu', 'checkbox'};

/// The templates by their name here: page (`mode`) and field of the form.
const _templates = <String, (String mode, String field)>{
  'liste_kopf': ('listtemplate', 'listtemplateheader'),
  'liste': ('listtemplate', 'listtemplate'),
  'liste_fuss': ('listtemplate', 'listtemplatefooter'),
  'einzel': ('singletemplate', 'singletemplate'),
  'suche': ('asearchtemplate', 'asearchtemplate'),
  'eingabe': ('addtemplate', 'addtemplate'),
  'rss': ('rsstemplate', 'rsstemplate'),
  'rss_titel': ('rsstemplate', 'rsstitletemplate'),
  'css': ('csstemplate', 'csstemplate'),
};

/// What can be reset: a page as a whole, named after its main template.
const _resettable = {'liste', 'einzel', 'suche', 'eingabe', 'rss'};

/// The templates on the page of [name].
List<String> _page(String name) =>
    [for (final e in _templates.entries) if (e.value.$1 == _templates[name]!.$1) e.key];

/// A field as its form shows it now.
class _Field {
  _Field(this.id, this.type, this.values);
  final int id;

  /// Moodle's code (text, menu …), null where the instance lacks the type.
  final String? type;

  /// 'name', 'beschreibung', 'pflicht', 'optionen' (option types), 'parameter'.
  final Map<String, Object?> values;

  String get name => '${values['name']}';
}

typedef _State = ({
  Formular settings,
  List<_Field> fields,

  /// The field types the instance offers (E47).
  Set<String> types,
  int sort,
  bool descending,

  /// Empty as long as there is no field: Moodle then shows no template.
  Map<String, String> templates,
});

String _lines(String s) => s.replaceAll('\r\n', '\n').trim();

List<String> _options(String s) =>
    [for (final l in s.split('\n')) if (l.trim().isNotEmpty) l.trim()];

Future<dom.Document> _document(MoodleZugang moodle, String address) async {
  final r = await moodle.lesen(address);
  if (r.status != 200) throw MoodleFehler('Moodle liefert für die Datenbank HTTP ${r.status}. $kontoHinweis');
  return html_parser.parse(r.text);
}

Future<Formular> _settings(MoodleZugang moodle, int cmid) async {
  final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (f.modul != 'data') throw MoodleFehler('cmid $cmid ist keine Datenbank. Nichts geändert.');
  return f;
}

/// The form for a new field ([type]) or an existing one.
Future<({dom.Element form, Felder fields})> _fieldForm(MoodleZugang moodle, int cmid, {int? id, String? type}) async {
  final query = id == null
      ? 'mode=new&newtype=$type'
      : 'mode=display&fid=$id&sesskey=${Uri.encodeQueryComponent(await moodle.sesskey())}';
  final doc = await _document(moodle, '$_base/field.php?id=$cmid&$query');
  final form = doc.querySelector('form#editfield');
  if (form == null) throw MoodleFehler('Moodle zeigt kein Formular für das Feld.');
  return (form: form, fields: formularFelder(form));
}

bool _isCheckbox(dom.Element form, String name) => form.querySelector('input[type="checkbox"][name="$name"]') != null;

final _parameterKey = RegExp(r'^param\d+$');

Future<_Field> _field(MoodleZugang moodle, int cmid, int id) async {
  final (:form, :fields) = await _fieldForm(moodle, cmid, id: id);
  final f = {for (final e in fields) e.key: e.value};
  if (f['fid'] != '$id') throw MoodleFehler('Das Formular des Feldes $id passt nicht zum Feld; nichts geändert.');
  final type = f['type'];
  final options = _optionTypes.contains(type);
  return _Field(id, type, {
    'name': (f['name'] ?? '').trim(),
    'beschreibung': (f['description'] ?? '').trim(),
    'pflicht': f.containsKey('required'),
    if (options) 'optionen': _options(f['param1'] ?? ''),
    'parameter': <String, Object>{
      for (final e in form.querySelectorAll('[name]'))
        if (e.attributes['name'] case final String n
            when _parameterKey.hasMatch(n) && !(options && n == 'param1') && e.attributes['type'] != 'hidden')
          n: _isCheckbox(form, n) ? f.containsKey(n) : _lines(f[n] ?? ''),
    },
  });
}

int? _query(dom.Element link, String key) =>
    int.tryParse(Uri.tryParse(link.attributes['href'] ?? '')?.queryParameters[key] ?? '');

Future<_State> _read(MoodleZugang moodle, int cmid) async {
  final settings = await _settings(moodle, cmid);
  final doc = await _document(moodle, '$_base/field.php?id=$cmid');
  final types = {
    for (final a in doc.querySelectorAll('a[href*="newtype="]'))
      ?Uri.tryParse(a.attributes['href'] ?? '')?.queryParameters['newtype'],
  };
  final links = doc.querySelectorAll('a[href*="mode=delete"]');
  // Without fields and without the „nothing there yet" page, another page would
  // read as an empty database.
  if (links.isEmpty && doc.querySelector('[data-region="empty-message"]') == null) {
    throw MoodleFehler('cmid $cmid zeigt keine Felderliste. Darf das Konto die Datenbank bearbeiten?');
  }
  final editable = {
    for (final a in doc.querySelectorAll('a[href*="mode=display"]')) ?_query(a, 'fid'),
  };
  final fields = <_Field>[];
  for (final link in links) {
    final id = _query(link, 'fid');
    if (id == null) continue;
    if (editable.contains(id)) {
      fields.add(await _field(moodle, cmid, id));
    } else {
      var row = link.parent;
      while (row != null && row.localName != 'tr') {
        row = row.parent;
      }
      fields.add(_Field(id, null, {'name': row?.querySelector('td')?.text.trim() ?? ''}));
    }
  }
  int selected(String name) => int.tryParse(
          doc.querySelector('select[name="$name"] option[selected]')?.attributes['value'] ?? '') ??
      0;
  final templates = <String, String>{};
  if (fields.isNotEmpty) {
    final pages = <String, dom.Document>{};
    for (final MapEntry(key: name, value: (mode, field)) in _templates.entries) {
      final page = pages[mode] ??= await _document(moodle, '$_base/templates.php?id=$cmid&mode=$mode');
      final area = page.querySelector('form#edittemplateform textarea[name="$field"]');
      if (area == null) throw MoodleFehler('Moodle zeigt die Vorlage $name nicht.');
      templates[name] = _lines(area.text);
    }
  }
  return (
    settings: settings,
    fields: fields,
    types: types,
    sort: selected('defaultsort'),
    descending: selected('defaultsortdir') == 1,
    templates: templates,
  );
}

// ---- Output ----------------------------------------------------------------

String _describeField(int position, _Field f) {
  final v = f.values;
  final parameters = (v['parameter'] as Map<String, Object>?) ?? const {};
  return [
    '$position. [id ${f.id}] ${f.type ?? 'nicht unterstützter Feldtyp'} „${f.name}"${v['pflicht'] == true ? ', Pflicht' : ''}',
    if ('${v['beschreibung'] ?? ''}'.isNotEmpty) '   beschreibung: ${v['beschreibung']}',
    if (v['optionen'] case final List<String> o) '   optionen: ${jsonEncode(o)}',
    for (final e in parameters.entries)
      if (e.value != '' && e.value != false) '   ${e.key}: ${jsonEncode(e.value)}',
  ].join('\n');
}

String _listed(_State s, {bool templates = true}) {
  final sort = s.sort == 0
      ? 'Zeitpunkt des Eintrags'
      : '„${s.fields.where((f) => f.id == s.sort).firstOrNull?.name ?? s.sort}"';
  return [
    if (s.fields.isEmpty) '(noch keine Felder; Vorlagen gibt es erst mit dem ersten Feld)',
    for (final (n, f) in s.fields.indexed) _describeField(n + 1, f),
    if (s.fields.isNotEmpty) 'Sortiert nach $sort, ${s.descending ? 'absteigend' : 'aufsteigend'}.',
    if (templates)
      for (final e in s.templates.entries)
        '--- Vorlage ${e.key}${e.key == 'css' ? ' (nur lesen)' : ''}${e.value.isEmpty ? ': leer' : '\n${e.value}'}',
  ].join('\n');
}

Future<String> readDatabase(MoodleZugang moodle, int cmid) async {
  final s = await _read(moodle, cmid);
  return 'Datenbank „${s.settings.name}" (cmid $cmid): ${s.fields.length} Felder\n${_listed(s)}\n'
      'Feldtypen dieser Instanz: ${s.types.join(', ')}. Ohne eigene Vorlage zeigt Moodle die Standardvorlage; '
      'sie steht dann hier. Die JavaScript-Vorlage und die Einträge liest die App nie.';
}
