// Handlers of mod_data for the [MoodleDoppel]: the list of fields and their
// forms (field.php) and the template pages (templates.php). Built after the
// source of Moodle 5.1, not measured: an omitted parameter is emptied, renaming
// and deleting a field change the templates, a new field is appended to own
// single, entry and RSS templates, a template page shows the default where the
// database holds none, and an entry template with a tag twice is not saved but
// reported as saved. No page shows entries.
import 'dart:convert';

import 'moodle_doppel.dart';

const databaseCmid = 501;
const databaseName = 'ZZ Datenbank';

const _fieldPage = '/mod/data/field.php';
const _templatePage = '/mod/data/templates.php';

class ZzField {
  ZzField(this.id, this.type, this.name, {this.description = '', this.required = false, Map<String, String>? params})
      : params = params ?? {};
  final int id;
  final String type;
  String name;
  String description;
  bool required;
  final Map<String, String> params;
}

const _pages = <String, List<String>>{
  'listtemplate': ['listtemplateheader', 'listtemplate', 'listtemplatefooter'],
  'singletemplate': ['singletemplate'],
  'asearchtemplate': ['asearchtemplate'],
  'addtemplate': ['addtemplate'],
  'rsstemplate': ['rsstemplate', 'rsstitletemplate'],
  'csstemplate': ['csstemplate'],
  'jstemplate': ['jstemplate'],
};

class DatabaseDoppel extends MoodleDoppel {
  DatabaseDoppel({super.basispfad}) {
    aktivitaet(databaseCmid, 'data', databaseName);
    seiten[_fieldPage] = _field;
    seiten[_templatePage] = _template;
    formulare[_fieldPage] = SeitenFormular(_saveField, zeigtSeite: true);
    formulare[_templatePage] = SeitenFormular(_saveTemplate, zeigtSeite: true);
    fields.addAll([
      ZzField(1, 'text', 'Titel', required: true, params: {'param1': ''}),
      ZzField(2, 'menu', 'Art', params: {'param1': 'Alt\nNeu'}),
    ]);
  }

  final fields = <ZzField>[];
  final types = ['checkbox', 'menu', 'picture', 'text', 'textarea'];
  int sort = 0;
  int sortDirection = 0;

  /// Empty means: Moodle shows the default.
  final templates = <String, String>{};

  /// Every post of a template page.
  final sent = <Map<String, String>>[];

  int _next = 100;

  ZzField field(int id) => fields.firstWhere((f) => f.id == id);

  static String _esc(String s) => const HtmlEscape().convert(s);
  static String _attr(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);
  static String _hidden(String n, String v) => '<input type="hidden" name="$n" value="${_attr(v)}">';

  String _zeroState() => '<div data-region="empty-message">Keine Felder</div>${_newLinks()}';

  String _newLinks() => [
        for (final t in types) '<a href="$basis$_fieldPage?id=$databaseCmid&amp;mode=new&amp;newtype=$t">$t</a>'
      ].join();

  String _field(Map<String, String> q) => switch (q['mode']) {
        'new' => _fieldForm(null, q['newtype']!),
        'display' => _fieldForm(field(int.parse(q['fid']!)), field(int.parse(q['fid']!)).type),
        _ => _fieldList(),
      };

  String _fieldList() {
    if (fields.isEmpty) return _zeroState();
    String link(ZzField f, String mode) =>
        '<a href="$basis$_fieldPage?d=9&amp;fid=${f.id}&amp;sesskey=${MoodleDoppel.sesskey}&amp;mode=$mode">$mode</a>';
    final rows = [
      for (final f in fields)
        '<tr><td>${_esc(f.name)}</td><td>${f.type}</td><td>${f.required ? 'Ja' : 'Nein'}</td><td></td>'
            '<td>${link(f, 'display')}${link(f, 'delete')}</td></tr>'
    ].join();
    String option(int value, String label, int selected) =>
        '<option value="$value"${value == selected ? ' selected="selected"' : ''}>${_esc(label)}</option>';
    return '${_newLinks()}<table>$rows</table><form method="get">'
        '<select name="defaultsort">${[for (final f in fields) option(f.id, f.name, sort)].join()}'
        '${option(0, 'Zeitpunkt', sort)}</select>'
        '<select name="defaultsortdir">${option(0, 'auf', sortDirection)}${option(1, 'ab', sortDirection)}</select>'
        '</form>';
  }

  String _fieldForm(ZzField? f, String type) {
    String text(String n, String v) => '<input type="text" name="$n" id="$n" value="${_attr(v)}">';
    String box(String n, bool on) => '<input type="checkbox" name="$n" id="$n"${on ? ' checked="checked"' : ''}>';
    String param(int i, [String fallback = '']) => f?.params['param$i'] ?? fallback;
    final params = switch (type) {
      'menu' || 'checkbox' => '<textarea name="param1">${_esc(param(1))}</textarea>',
      'text' => box('param1', param(1).isNotEmpty),
      'textarea' => '${text('param2', param(2, '60'))}${text('param3', param(3, '35'))}${_hidden('param4', '1')}'
          '${text('param5', param(5, '0'))}',
      'picture' => '${text('param1', param(1))}${text('param2', param(2))}${text('param4', param(4))}'
          '${text('param5', param(5))}<select name="param3"><option value="0" selected>Grenze</option>'
          '<option value="1024">1 kB</option></select>',
      _ => '',
    };
    return '<form id="editfield" method="post" action="$basis$_fieldPage">${_hidden('d', '9')}'
        '${f == null ? _hidden('mode', 'add') : '${_hidden('fid', '${f.id}')}${_hidden('mode', 'update')}'}'
        '${_hidden('type', type)}${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${text('name', f?.name ?? '')}${text('description', f?.description ?? '')}'
        '${box('required', f?.required ?? false)}$params'
        '<input type="submit" name="cancel" value="Abbrechen"><input type="submit" value="Speichern"></form>';
  }

  void _saveField(Map<String, String> q, Map<String, List<String>> felder) {
    final f = {for (final e in felder.entries) e.key: e.value.last};
    switch (f['mode']) {
      case 'add':
        final field = ZzField(_next++, f['type']!, f['name']!.trim(),
            description: (f['description'] ?? '').trim(), required: f.containsKey('required'));
        for (var i = 1; i <= 5; i++) {
          if (f['param$i'] case final v?) field.params['param$i'] = v.trim();
        }
        fields.add(field);
        for (final t in ['singletemplate', 'addtemplate', 'rsstemplate']) {
          final old = templates[t] ?? '';
          if (old.isNotEmpty && !old.contains('##otherfields##')) templates[t] = '$old\n<p>[[${field.name}]]</p>';
        }
      case 'update':
        final field = this.field(int.parse(f['fid']!));
        _replace(field.name, f['name']!.trim());
        field
          ..name = f['name']!.trim()
          ..description = (f['description'] ?? '').trim()
          ..required = f.containsKey('required');
        field.params.clear();
        for (var i = 1; i <= 5; i++) {
          if (f['param$i'] case final v?) field.params['param$i'] = v.trim();
        }
      case 'delete':
        final field = this.field(int.parse(f['fid']!));
        _replace(field.name, null);
        fields.remove(field);
        if (sort == field.id) sort = sortDirection = 0;
      case 'sort':
        sort = int.parse(f['defaultsort']!);
        sortDirection = int.parse(f['defaultsortdir']!);
    }
  }

  void _replace(String from, String? to) {
    for (final t in ['listtemplate', 'singletemplate', 'asearchtemplate', 'addtemplate', 'rsstemplate']) {
      if (templates[t] case final old?) {
        templates[t] = old.replaceAll('[[$from]]', to == null ? '' : '[[$to]]');
      }
    }
  }

  String _default(String name) => const {'listtemplateheader', 'listtemplatefooter', 'rsstitletemplate', 'csstemplate', 'jstemplate'}
          .contains(name)
      ? ''
      : '<div class="defaulttemplate-$name">${[for (final f in fields) '<p>[[${f.name}]]</p>'].join()}</div>';

  String shown(String name) => (templates[name] ?? '').isEmpty ? _default(name) : templates[name]!;

  String _template(Map<String, String> q) {
    if (fields.isEmpty) return _zeroState();
    final areas = [
      for (final n in _pages[q['mode']]!) '<textarea id="$n" name="$n" data-fieldtype="editor">${_esc(shown(n))}</textarea>'
    ].join();
    return '<form id="edittemplateform" method="post">${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${_hidden('defaultform', '')}${_hidden('resetall', '')}$areas</form>';
  }

  void _saveTemplate(Map<String, String> q, Map<String, List<String>> felder) {
    final f = {for (final e in felder.entries) e.key: e.value.last};
    sent.add({'mode': q['mode']!, ...f});
    final names = _pages[q['mode']]!;
    if ((f['defaultform'] ?? '').isNotEmpty) {
      for (final n in names) {
        templates.remove(n);
      }
      return;
    }
    final entry = f['addtemplate'];
    if (entry != null && fields.any((x) => '[[${x.name}]]'.allMatches(entry).length > 1)) return;
    for (final n in names) {
      if (f[n] case final v?) templates[n] = v;
    }
  }
}
