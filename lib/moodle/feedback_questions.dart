// Feedback (mod_feedback): the tools feedback_lesen and feedback_aendern. Only
// the QUESTIONS -- the app never reads answers (A1, block list).
//
// From the source of Moodle 5.1 (mod/feedback):
// - The list of items is `edit.php?id=<cmid>`; type and settings of an item
//   are only in its form (`edit_item.php`).
// - Deleting an item deletes its answers, also unfinished ones, and changed
//   choices give stored answers another meaning (they are stored by position).
// - The only sign without answer data is the number of submissions on
//   `view.php`. The settings form does NOT tell: its frozen
//   „multiple_submit" depends on feedback_get_completeds with groups [false],
//   which finds nothing (measured).
// - Unfinished submissions are counted nowhere. They arise when somebody goes
//   to a next page, so with a page break nothing with answers is deleted.
// - Only descriptions (label) and page breaks store no answer (hasvalue 0).
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';
import 'verfuegbarkeit_init.dart';

const _base = '/mod/feedback';
const _pageBreak = 'pagebreak';

/// A type the app creates and changes: its name in a request, Moodle's `typ`,
/// and its settings as request key → form field.
typedef _Kind = ({String name, String typ, Map<String, String> settings});

const _choice = {
  'optionen': 'values',
  'darstellung': 'subtype',
  'waagerecht': 'horizontal',
  'keine_angabe': 'hidenoselect',
  'leere_ignorieren': 'ignoreempty',
};

const List<_Kind> _kinds = [
  (name: 'auswahl', typ: 'multichoice', settings: _choice),
  (name: 'skala', typ: 'multichoicerated', settings: _choice),
  (name: 'zahl', typ: 'numeric', settings: {'von': 'rangefrom', 'bis': 'rangeto'}),
  (name: 'text', typ: 'textfield', settings: {'breite': 'itemsize', 'max_zeichen': 'itemmaxlength'}),
  (name: 'absatz', typ: 'textarea', settings: {'breite': 'itemwidth', 'hoehe': 'itemheight'}),
  (name: 'info', typ: 'info', settings: {'art_der_angabe': 'presentation'}),
  (name: 'beschriftung', typ: 'label', settings: {}),
  (name: 'seitenumbruch', typ: _pageBreak, settings: {}),
];

_Kind? _kindOf(String typ) => _kinds.where((k) => k.typ == typ).firstOrNull;

const _presentations = {'einfach': 'r', 'mehrfach': 'c', 'auswahlliste': 'd'};
const _infos = {'zeitpunkt': '1', 'kurs': '2', 'kursbereich': '3'};

/// Settings whose change gives stored answers another meaning.
const _reinterprets = {'optionen', 'darstellung', 'art_der_angabe'};

/// An item as it stands in Moodle now. [values] has the keys of a request.
class _Item {
  _Item(this.id, this.typ, {this.dependent = false, this.values = const {}, this.others = const {}});
  final int id;
  final String typ;

  /// The list shows a dependency.
  final bool dependent;
  final Map<String, Object?> values;

  /// The form fields [values] does not show, compared but never listed.
  final Map<String, String> others;

  bool get isPageBreak => typ == _pageBreak;

  /// Page breaks and descriptions have no answers (hasvalue 0 in Moodle).
  bool get hasAnswers => !isPageBreak && typ != 'label';
  String get kind => _kindOf(typ)?.name ?? (typ.isEmpty ? 'nicht unterstützt' : 'nicht unterstützt ($typ)');
  /// The question this one depends on, if the form names it.
  int? get parent => switch (int.tryParse(others['dependitem'] ?? '')) { null || 0 => null, final id => id };
  String get text => '${values['text'] ?? ''}';
  String get label => isPageBreak ? 'Seitenumbruch' : (text.isEmpty ? '[id $id]' : '„${_short(text)}"');
}

typedef _State = ({Formular settings, List<_Item> items});

String _plain(String html) => nameNormal(html_parser.parseFragment(html).text ?? '');
String _short(String html) {
  final t = _plain(html);
  return t.length <= 80 ? t : '${t.substring(0, 80)} …';
}

final _draftUrl = RegExp(r'''https?://[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/''');
String _withoutDraft(String html) => html.replaceAll(_draftUrl, '@@PLUGINFILE@@/').trim();
String _comparableText(Object? html) =>
    vergleichbaresHtml(_withoutDraft('${html ?? ''}')).replaceAll(RegExp(r'\s+'), ' ').trim();

List<String> _lines(String? s) => [
      for (final line in const LineSplitter().convert(s ?? ''))
        if (line.trim().isNotEmpty) line.trim()
    ];

Future<dom.Document> _page(MoodleZugang moodle, String address) async {
  final r = await moodle.lesen(address);
  if (r.status != 200) {
    throw MoodleFehler('Moodle liefert für das Feedback HTTP ${r.status}. $kontoHinweis');
  }
  return html_parser.parse(r.text);
}

/// The form of an item, or null if Moodle shows none (captcha).
Future<dom.Element?> _form(MoodleZugang moodle, String query) async {
  final doc = await _page(moodle, '$_base/edit_item.php?$query');
  return doc.querySelectorAll('form').where((f) => f.querySelector('input[name="typ"]') != null).firstOrNull;
}

/// Which settings a browser sends: Moodle hides or disables the others
/// (hideIf, disabledIf), and saving then sets their default.
Set<String> _sent(String typ, Map<String, String> f) => {
      if (typ == 'multichoice' && f['subtype'] != 'r') 'hidenoselect',
      if (typ == 'multichoicerated' && f['subtype'] == 'd') 'hidenoselect',
      if (typ == 'multichoicerated' && f['required'] == '1') 'ignoreempty',
      if (f['subtype'] == 'd') 'horizontal',
    };

double? _number(String? s) => double.tryParse((s ?? '').trim().replaceFirst(',', '.'));

Map<String, Object?> _values(String typ, Map<String, String> f) {
  final kind = _kindOf(typ);
  if (kind == null) return const {};
  final label = typ == 'label';
  final omitted = _sent(typ, f);
  return {
    'text': _withoutDraft(f[label ? 'presentation_editor[text]' : 'name'] ?? ''),
    if (!label) 'kurzname': f['label'] ?? '',
    if (!label && typ != 'info') 'pflicht': f['required'] == '1',
    for (final e in kind.settings.entries)
      if (!omitted.contains(e.value))
        e.key: switch (e.key) {
          'optionen' when typ == 'multichoicerated' => [
              for (final line in _lines(f[e.value]))
                {
                  'wert': int.tryParse(line.split('/').first) ?? 0,
                  'text': line.substring(line.indexOf('/') + 1),
                }
            ],
          'optionen' => _lines(f[e.value]),
          'darstellung' => _presentations.entries.where((p) => p.value == f[e.value]).firstOrNull?.key ?? f[e.value],
          'art_der_angabe' => _infos.entries.where((p) => p.value == f[e.value]).firstOrNull?.key ?? f[e.value],
          'waagerecht' || 'leere_ignorieren' => f[e.value] == '1',
          // hidenoselect: whether „nicht gewählt" is offered.
          'keine_angabe' => f[e.value] != '1',
          'von' || 'bis' => _number(f[e.value]),
          _ => int.tryParse(f[e.value] ?? '') ?? f[e.value],
        },
  };
}

/// Not part of the question: session, ids, counters, draft numbers, position.
final _technical = RegExp(
    r'^(sesskey|id|cmid|feedback|typ|template|hasvalue|options|clone_item|position|_qf__.*|mform_isexpanded.*)$|'
    r'\[itemid\]$');

Map<String, String> _otherFields(String typ, Map<String, String> f) {
  final kind = _kindOf(typ);
  final shown = {
    typ == 'label' ? 'presentation_editor[text]' : 'name',
    if (typ != 'label') 'label',
    'required',
    ...?kind?.settings.values,
  };
  return {
    for (final e in f.entries)
      if (!shown.contains(e.key) && !_technical.hasMatch(e.key)) e.key: _lines(e.value).join('\n'),
  };
}

/// The items in their order.
Future<List<_Item>> _items(MoodleZugang moodle, int cmid) async {
  final doc = await _page(moodle, '$_base/edit.php?id=$cmid');
  final region = doc.querySelector('[data-region="questions-sortable-list"]');
  // Without the list, another page would read as an empty feedback.
  if (region == null) {
    throw MoodleFehler('cmid $cmid zeigt keine Fragenliste. Ist es ein Feedback, und darf das Konto es bearbeiten?');
  }
  const incomplete = 'Die Fragenliste ließ sich nicht vollständig lesen; nichts geändert.';
  // The links of the action menu name the item.
  final menus = <int, ({bool hasForm, bool dependent})>{};
  for (final menu in region.querySelectorAll('[data-item-actions-menu]')) {
    final data = menu.attributes['data-item-actions-menu']!.replaceAll(r'\/', '/').replaceAll('&amp;', '&');
    final form = RegExp(r'edit_item\.php\?id=(\d+)').firstMatch(data);
    final id = int.tryParse((form ?? RegExp(r'[?&]deleteitem=(\d+)').firstMatch(data))?.group(1) ?? '');
    if (id == null) throw MoodleFehler(incomplete);
    menus[id] = (hasForm: form != null, dependent: menu.querySelector('.feedback_depend') != null);
  }
  for (final e in region.querySelectorAll('[id*="feedback_item_"]')) {
    final id = int.tryParse(RegExp(r'feedback_item_(\d+)').firstMatch(e.id)?.group(1) ?? '');
    if (id != null && !menus.containsKey(id)) throw MoodleFehler(incomplete);
  }
  final out = <_Item>[];
  for (final MapEntry(key: id, value: menu) in menus.entries) {
    if (!menu.hasForm) {
      // A captcha has no link to its form either.
      final isBreak = region.querySelector('hr.feedback_pagebreak#feedback_item_$id') != null;
      out.add(_Item(id, isBreak ? _pageBreak : 'captcha', dependent: menu.dependent));
      continue;
    }
    final form = await _form(moodle, 'id=$id');
    if (form == null) {
      out.add(_Item(id, '', dependent: menu.dependent));
      continue;
    }
    final f = {for (final e in formularFelder(form)) e.key: e.value};
    if (f['id'] != '$id') throw MoodleFehler('Das Formular der Frage $id passt nicht zur Frage; nichts geändert.');
    final typ = f['typ'] ?? '';
    out.add(_Item(id, typ, dependent: menu.dependent, values: _values(typ, f), others: _otherFields(typ, f)));
  }
  return out;
}

String _manual(MoodleZugang moodle, int cmid) =>
    'Das erledigt die Lehrkraft in Moodle: ${moodle.basis}$_base/edit.php?id=$cmid';

/// Aborts unless there is certainly nothing an answer could be lost from.
/// Reads only the number of submissions and never passes it on.
Future<void> _requireNoAnswers(MoodleZugang moodle, int cmid, Formular settings, List<_Item> items) async {
  final refused = 'Fragen löschen oder ihre Auswahl ändern geht dann nicht, Fragetext, Pflicht, neue Fragen und die '
      'Reihenfolge schon. ${_manual(moodle, cmid)}';
  if (items.any((i) => i.isPageBreak)) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Das Feedback hat einen Seitenumbruch. Dann kann es angefangene, '
        'nicht abgegebene Antworten geben, die Moodle nirgends zählt. $refused');
  }
  final unsure = 'Abgebrochen, nichts geändert: Ob jemand abgegeben hat, ließ sich nicht sicher feststellen. $refused';
  // group=0 asks for all participants.
  final doc = await _page(moodle, '$_base/view.php?id=$cmid&group=0');
  final group = doc.querySelector('.groupselector');
  if (group != null &&
      group.querySelector('select[name="group"] option[value="0"]')?.attributes.containsKey('selected') != true &&
      // Without any group Moodle shows only „all participants", without a choice.
      !(group.querySelector('select') == null && _hasNoGroups(settings))) {
    throw MoodleFehler(unsure);
  }
  // Submissions first, then the number of questions (mod_feedback/summary).
  final counts = doc.querySelectorAll('.feedback_info_value');
  final submitted = counts.length == 2 ? int.tryParse(counts.first.text.trim()) : null;
  if (submitted == null) throw MoodleFehler(unsure);
  if (submitted != 0) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Zu diesem Feedback wurde schon abgegeben. $refused');
  }
}

/// Only the restriction offer of the settings form lists all groups of the
/// course; without availability_group it says nothing (then: unknown).
bool _hasNoGroups(Formular settings) {
  final offer = voraussetzungsangebotLesen(settings.antwort.text);
  return offer != null && offer.arten.containsKey('group') && offer.gruppen.isEmpty;
}

Future<Formular> _settings(MoodleZugang moodle, int cmid) async {
  final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (f.modul != 'feedback') throw MoodleFehler('cmid $cmid ist kein Feedback. Nichts geändert.');
  return f;
}

String _shown(Object? v) => v is List
    ? v.map((o) => o is Map ? '${o['wert']}=${o['text']}' : '$o').join(' | ')
    : (v is double && v == v.roundToDouble() ? '${v.round()}' : '$v');

String _line(int position, _Item i) {
  if (i.isPageBreak) return '$position. [id ${i.id}] seitenumbruch';
  return [
    '$position. [id ${i.id}] ${i.kind}'
        '${i.values['pflicht'] == true ? ', Pflicht' : ''}'
        '${'${i.values['kurzname'] ?? ''}'.isEmpty ? '' : ', kurzname ${i.values['kurzname']}'}',
    if (i.values.containsKey('text')) '   text: ${i.text}',
    for (final e in i.values.entries)
      if (!const {'text', 'kurzname', 'pflicht'}.contains(e.key) && e.value != null)
        '   ${e.key}: ${_shown(e.value)}',
    if (i.dependent) '   bedingung (nicht änderbar)${i.parent == null ? '' : ': hängt von id ${i.parent} ab'}',
  ].join('\n');
}

String _list(List<_Item> l) =>
    l.isEmpty ? '  (noch keine Fragen)' : [for (final (n, i) in l.indexed) _line(n + 1, i)].join('\n');

Future<String> readFeedbackQuestions(MoodleZugang moodle, int cmid) async {
  final settings = await _settings(moodle, cmid);
  final items = await _items(moodle, cmid);
  return 'Feedback „${settings.name}" (cmid $cmid): ${items.length} Einträge\n${_list(items)}\n'
      'Nur die Fragen; Antworten liest die App nie.';
}

// ---- Request ---------------------------------------------------------------

Map<String, Object?> _changedValues(String action, _Kind kind, Map<String, Object?> a, {required bool isNew}) {
  final label = kind.typ == 'label';
  final allowed = {
    'art',
    if (isNew) 'typ' else 'frage',
    if (kind.typ != _pageBreak) 'text',
    if (kind.typ != _pageBreak && !label) 'kurzname',
    if (kind.typ != _pageBreak && !label && kind.typ != 'info') 'pflicht',
    ...kind.settings.keys,
  };
  final unknown = a.keys.where((k) => !allowed.contains(k)).toList();
  if (unknown.isNotEmpty) {
    throw MoodleFehler('$action: ${unknown.join(', ')} gibt es hier nicht. Möglich: ${allowed.join(', ')}.');
  }
  bool plain(String s) => s.isNotEmpty && !RegExp(r'[|\r\n]|<<<<<|>>>>>|####').hasMatch(s);
  final out = <String, Object?>{};
  for (final MapEntry(key: k, value: w) in a.entries) {
    if (const {'art', 'typ', 'frage'}.contains(k)) continue;
    Never wrong(String what) => throw MoodleFehler('$action: $k $what.');
    switch (k) {
      case 'text':
        final s = '$w'.trim();
        if (s.isEmpty) wrong('darf nicht leer sein');
        if (!label && (s.length > 255 || s.contains('\n'))) wrong('ist eine Zeile mit höchstens 255 Zeichen');
        out[k] = label && !s.startsWith('<') ? '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(s)}</p>' : s;
      case 'kurzname':
        final s = '$w'.trim();
        if (s.length > 255 || s.contains('<')) wrong('ist höchstens 255 Zeichen ohne HTML');
        out[k] = s;
      case 'pflicht' || 'waagerecht' || 'keine_angabe' || 'leere_ignorieren':
        if (w is! bool) wrong('ist true oder false');
        out[k] = w;
      case 'darstellung':
        if (!_presentations.containsKey('$w')) wrong('ist ${_presentations.keys.join(', ')}');
        out[k] = '$w';
      case 'art_der_angabe':
        if (!_infos.containsKey('$w')) wrong('ist ${_infos.keys.join(', ')}');
        out[k] = '$w';
      case 'optionen' when kind.typ == 'multichoicerated':
        final l = w is List ? w : const [];
        if (l.isEmpty ||
            l.any((o) => o is! Map || o.length != 2 || o['wert'] is! int || !plain('${o['text'] ?? ''}'.trim()))) {
          wrong('ist eine Liste aus {wert (ganze Zahl), text}');
        }
        out[k] = [
          for (final o in l.cast<Map>()) {'wert': o['wert'], 'text': '${o['text']}'.trim()}
        ];
      case 'optionen':
        final l = w is List ? [for (final x in w) '$x'.trim()] : <String>[];
        if (l.isEmpty || !l.every(plain)) wrong('ist eine Liste nicht leerer Texte ohne Zeilenumbruch und ohne |');
        out[k] = l;
      case 'von' || 'bis':
        final n = w == null || '$w'.isEmpty ? null : _number('$w');
        if (n == null && w != null && '$w'.isNotEmpty) wrong('ist eine Zahl oder leer (offen)');
        out[k] = n;
      default:
        final n = w is int ? w : int.tryParse('$w');
        if (n == null || n < 0) wrong('ist eine ganze Zahl ab 0');
        out[k] = n;
    }
  }
  if (out['von'] case final double v) {
    if (out['bis'] case final double b when b < v) throw MoodleFehler('$action: von ist höchstens so groß wie bis.');
  }
  return out;
}

/// A checked action with what it expects.
typedef _Step = ({String action, _Item? item, _Kind? kind, Map<String, Object?> values, List<int> order});

/// The values that differ from what stands now.
bool _changes(_Step s, String key) => s.values.containsKey(key) && !_same(s.item!.values[key], s.values[key], key);

/// Whether the step can lose answers or give them another meaning.
bool _endangers(_Step s) => switch (s.action) {
      'loeschen' => s.item!.hasAnswers,
      'frage_aendern' => _reinterprets.any((k) => _changes(s, k)),
      _ => false,
    };

List<_Step> _plan(MoodleZugang moodle, int cmid, List<_Item> items, List<Map<String, Object?>> actions) {
  final out = <_Step>[];
  final gone = <int>{};
  _Item find(Object? id) {
    final i = items.where((x) => '${x.id}' == '$id').firstOrNull;
    if (i == null || gone.contains(i.id)) throw MoodleFehler('Die Frage $id gibt es nicht (feedback_lesen).');
    return i;
  }

  for (final a in actions) {
    final action = '${a['art']}';
    switch (action) {
      case 'frage_neu':
        final kind = _kinds.where((k) => k.name == a['typ']).firstOrNull;
        if (kind == null) {
          throw MoodleFehler('typ „${a['typ']}" unterstützt die App nicht. '
              'Möglich: ${_kinds.map((k) => k.name).join(', ')}. ${_manual(moodle, cmid)}');
        }
        final values = _changedValues(action, kind, a, isNew: true);
        if (kind.typ == _pageBreak) {
          final last = out.where((s) => s.action == 'frage_neu').lastOrNull?.kind?.typ ?? items.lastOrNull?.typ;
          if (last == null || last == _pageBreak) throw MoodleFehler('Ein Seitenumbruch steht nur hinter einer Frage.');
        } else if (values['text'] == null) {
          throw MoodleFehler('frage_neu braucht text.');
        }
        if (kind.settings.containsKey('optionen') && values['optionen'] == null) {
          throw MoodleFehler('frage_neu (${kind.name}) braucht optionen.');
        }
        out.add((action: action, item: null, kind: kind, values: values, order: const []));
      case 'frage_aendern':
        final i = find(a['frage']);
        final kind = _kindOf(i.typ);
        if (kind == null || i.isPageBreak) throw MoodleFehler('${i.kind} lässt sich nicht ändern.');
        // The form drops a dependency it cannot show (a question without label).
        if (i.dependent && i.parent == null) {
          throw MoodleFehler('Frage ${i.id} hat eine Bedingung, die das Formular nicht zeigt; beim Speichern ginge sie '
              'verloren. ${_manual(moodle, cmid)}');
        }
        final values = _changedValues(action, kind, a, isNew: false);
        if (values.isEmpty) throw MoodleFehler('frage_aendern nennt nichts, was sich ändern soll.');
        final step = (action: action, item: i, kind: kind, values: values, order: const <int>[]);
        // Dependencies compare the text of a choice.
        if (_endangers(step) && items.any((x) => x.dependent && (x.parent == null || x.parent == i.id))) {
          throw MoodleFehler('Eine Bedingung kann an der Auswahl von Frage ${i.id} hängen. ${_manual(moodle, cmid)}');
        }
        out.add(step);
      case 'loeschen':
        final i = find(a['frage']);
        if (i.isPageBreak) {
          // Removing it would hide that unfinished answers can exist.
          throw MoodleFehler('Einen Seitenumbruch entfernt die App nicht. ${_manual(moodle, cmid)}');
        }
        gone.add(i.id);
        out.add((action: action, item: i, kind: null, values: const {}, order: const []));
      case 'ordnen':
        if (actions.length != 1) throw MoodleFehler('ordnen steht allein in einem Aufruf.');
        final r = a['reihenfolge'];
        final ids = r is List ? [for (final x in r) int.tryParse('$x') ?? -1] : <int>[];
        final existing = [for (final i in items) i.id];
        if (ids.length != existing.length || ids.toSet().length != existing.length || !ids.toSet().containsAll(existing)) {
          throw MoodleFehler('reihenfolge nennt jede id genau einmal: ${existing.join(', ')}.');
        }
        out.add((action: action, item: null, kind: null, values: const {}, order: ids));
      default:
        throw MoodleFehler('art „$action" gibt es nicht. Möglich: frage_neu, frage_aendern, loeschen, ordnen.');
    }
  }
  return out;
}

/// The app refuses code in texts (A8), even where Moodle would accept it.
void _checkCode(Map<String, Object?> values, _Item? old) {
  String all(Object? text, Object? options) => '${text ?? ''}\n${_shown(options ?? '')}';
  final before = skriptstellen(all(old?.values['text'], old?.values['optionen'])).toSet();
  final after = all(values['text'], values['optionen']);
  if (skriptstellen(after).any((s) => !before.contains(s))) {
    throw MoodleFehler('Der Fragentext enthält Code; den nimmt die App hier nicht an. Nichts geändert.');
  }
  formelnPruefen({'text': after});
}

String _describe(_Step s, List<_Item> items) {
  switch (s.action) {
    case 'frage_neu':
      if (s.kind!.typ == _pageBreak) return 'Neuer Seitenumbruch am Ende';
      return 'Neue Frage (${s.kind!.name}${s.values['pflicht'] == true ? ', Pflicht' : ''}): '
          '„${_short('${s.values['text']}')}"';
    case 'frage_aendern':
      final parts = [
        for (final e in s.values.entries)
          e.key == 'text' ? 'wird „${_short('${e.value}')}"' : '${e.key}: ${_shown(e.value ?? 'offen')}',
      ];
      // Moodle disables „leere_ignorieren" on a required scale and saves 0.
      final resets = s.kind!.typ == 'multichoicerated' &&
          s.values['pflicht'] == true &&
          s.item!.values['leere_ignorieren'] == true;
      return 'Frage ${s.item!.label} ändern: ${parts.join(', ')}'
          '${s.item!.hasAnswers && _changes(s, 'text') ? ' (abgegebene Antworten bleiben und stehen dann unter dem neuen Text)' : ''}'
          '${resets ? '; Moodle setzt dabei „leere Abgaben nicht auswerten" zurück' : ''}';
    case 'loeschen':
      final dependents = [for (final x in items) if (x.parent == s.item!.id) x.label];
      return 'Frage ${s.item!.label} löschen (endgültig'
          '${s.item!.hasAnswers ? '; Moodle zählt keine Abgabe' : ''})'
          '${dependents.isEmpty ? '' : '; dabei verlieren diese Fragen ihre Bedingung: ${dependents.join(', ')}'}';
    default:
      return 'Neue Reihenfolge: ${[for (final id in s.order) items.firstWhere((i) => i.id == id).label].join(', ')}';
  }
}

void _apply(Felder f, _Kind kind, Map<String, Object?> values, {required String oldText}) {
  for (final MapEntry(key: k, value: v) in values.entries) {
    switch (k) {
      case 'text' when kind.typ == 'label':
        // Existing images in the text keep their draft address.
        final prefix = _draftUrl.firstMatch(oldText)?.group(0);
        var text = '$v';
        if (text.contains('@@PLUGINFILE@@/')) {
          if (prefix == null) throw MoodleFehler('Neue Dateien in der Beschriftung lädt die App nicht hoch.');
          text = text.replaceAll('@@PLUGINFILE@@/', prefix);
        }
        setze(f, 'presentation_editor[text]', text);
      case 'text':
        setze(f, 'name', '$v');
      case 'kurzname':
        setze(f, 'label', '$v');
      case 'pflicht':
        setze(f, 'required', v == true ? '1' : '0');
      case 'optionen':
        setze(f, 'values',
            [for (final o in v as List) o is Map ? '${o['wert']}/${o['text']}' : '$o'].join('\n'));
      case 'darstellung':
        setze(f, 'subtype', _presentations[v]!);
      case 'art_der_angabe':
        setze(f, 'presentation', _infos[v]!);
      case 'waagerecht' || 'leere_ignorieren':
        setze(f, kind.settings[k]!, v == true ? '1' : '0');
      case 'keine_angabe':
        setze(f, 'hidenoselect', v == true ? '0' : '1');
      case 'von' || 'bis':
        setze(f, kind.settings[k]!, v == null ? '-' : _shown(v));
      default:
        setze(f, kind.settings[k]!, '$v');
    }
  }
}

/// Fetches the form afresh, sets the values and returns the sending.
Future<Future<void> Function()> _save(MoodleZugang moodle, int cmid, _Step s) async {
  final isNew = s.action == 'frage_neu';
  final form = await _form(moodle, isNew ? 'cmid=$cmid&typ=${s.kind!.typ}' : 'id=${s.item!.id}');
  if (form == null) throw MoodleFehler('Moodle zeigt kein Formular für die Frage.');
  final fields = formularFelder(form);
  _apply(fields, s.kind!, s.values, oldText: wertIn(fields, 'presentation_editor[text]') ?? '');
  final now = {for (final e in fields) e.key: e.value};
  // A select that lacks the value would silently keep another one.
  for (final k in s.values.keys) {
    final name = s.kind!.settings[k];
    final select = name == null ? null : form.querySelector('select[name="$name"]');
    if (select != null && !select.querySelectorAll('option').any((o) => o.attributes['value'] == now[name])) {
      throw MoodleFehler('$k: ${s.values[k]} bietet Moodle bei dieser Frage nicht an'
          '${s.values[k] == 'zeitpunkt' ? ' (nur, wenn das Feedback nicht anonym ist)' : ''}. Nichts geändert.');
    }
  }
  final omitted = _sent(s.kind!.typ, now);
  for (final k in s.values.keys) {
    if (omitted.contains(s.kind!.settings[k])) {
      throw MoodleFehler('$k gibt es bei dieser Darstellung oder als Pflichtfrage nicht. Nichts geändert.');
    }
  }
  fields.removeWhere((e) => omitted.contains(e.key));
  if (isNew) {
    // At the end.
    final last = form.querySelectorAll('select[name="position"] option').lastOrNull?.attributes['value'];
    if (last != null) setze(fields, 'position', last);
  }
  final buttonName = isNew ? 'save_item' : 'update_item';
  final button = form.querySelector('input[name="$buttonName"]')?.attributes['value'] ?? '';
  return () async {
    final r = await formularSenden(moodle, '$_base/edit_item.php', [...fields, MapEntry(buttonName, button)]);
    // If Moodle shows the form again, nothing was saved.
    if (r.status == 200 && html_parser.parse(r.text).querySelector('input[name="typ"]') != null) {
      throw FormularAbgelehnt('Moodle hat die Frage nicht angenommen.');
    }
    if (r.status != 200 && r.status != 303) throw MoodleFehler('Moodle antwortete beim Speichern mit HTTP ${r.status}.');
  };
}

Future<Future<void> Function()> _prepare(MoodleZugang moodle, int cmid, _Step s) async {
  Future<void> Function() send(String page, Felder fields) => () async {
        final r = await formularSenden(moodle, '$_base/$page', fields);
        if (r.status != 200 && r.status != 303) throw MoodleFehler('Moodle antwortete mit HTTP ${r.status}.');
      };
  switch (s.action) {
    case 'frage_neu' when s.kind!.typ == _pageBreak:
      final sesskey = await moodle.sesskey();
      return send('edit_item.php',
          [MapEntry('cmid', '$cmid'), const MapEntry('typ', _pageBreak), MapEntry('sesskey', sesskey)]);
    case 'frage_neu' || 'frage_aendern':
      return _save(moodle, cmid, s);
    case 'loeschen':
      final sesskey = await moodle.sesskey();
      return send('edit.php',
          [MapEntry('id', '$cmid'), MapEntry('deleteitem', '${s.item!.id}'), MapEntry('sesskey', sesskey)]);
    default:
      return () => dienstSchreiben(
          moodle, 'mod_feedback_questions_reorder', {'cmid': cmid, 'itemorder': s.order.join(',')});
  }
}

bool _same(Object? actual, Object? expected, String key) => switch (key) {
      'text' => _comparableText(actual) == _comparableText(expected),
      'von' || 'bis' => actual == expected,
      _ => jsonEncode(actual) == jsonEncode(expected),
    };

/// Compares the state read back with the planned one: every action and every
/// item none of them touched.
List<String> _deviations(List<_Item> before, List<_Step> plan, List<_Item> after) {
  final out = <String>[];
  final expected = {for (final i in before) i.id: Map<String, Object?>.of(i.values)};
  final others = {for (final i in before) i.id: Map<String, String>.of(i.others)};
  var order = [for (final i in before) i.id];
  final deleted = <int>{};
  final added = <_Step>[];
  for (final s in plan) {
    switch (s.action) {
      case 'frage_neu':
        added.add(s);
      case 'frage_aendern':
        expected[s.item!.id]!.addAll(s.values);
      case 'loeschen':
        deleted.add(s.item!.id);
        expected.remove(s.item!.id);
        order.remove(s.item!.id);
        if (after.any((i) => i.id == s.item!.id)) out.add('Frage ${s.item!.id} ist noch da');
      default:
        order = s.order;
    }
  }
  final now = {for (final i in after) i.id: i};
  for (final e in expected.entries) {
    final old = before.firstWhere((i) => i.id == e.key);
    final i = now[e.key];
    if (i == null) {
      out.add('Frage ${e.key} fehlt');
      continue;
    }
    if (i.typ != old.typ) out.add('Frage ${e.key}: Typ ist jetzt ${i.kind}');
    for (final w in e.value.entries) {
      // Moodle's form no longer offers it (other presentation, required).
      if (!i.values.containsKey(w.key)) continue;
      if (!_same(i.values[w.key], w.value, w.key)) out.add('Frage ${e.key}: ${w.key} ist „${_shown(i.values[w.key])}"');
    }
    final wanted = others[e.key]!;
    // Moodle removes the dependencies on a deleted question.
    if (deleted.contains(old.parent)) wanted.addAll({'dependitem': '0', 'dependvalue': ''});
    for (final k in {...wanted.keys, ...i.others.keys}) {
      if (wanted[k] != i.others[k]) out.add('Frage ${e.key}: Formularfeld $k ist „${i.others[k] ?? '(fehlt)'}"');
    }
  }
  final placed = <int>[];
  final free = [for (final i in after) if (!before.any((v) => v.id == i.id)) i];
  for (final s in added) {
    final i = free.where((x) => x.typ == s.kind!.typ).firstOrNull;
    if (i == null) {
      out.add('Die neue Frage (${s.kind!.name}) ist nicht da');
      continue;
    }
    free.remove(i);
    placed.add(i.id);
    for (final w in s.values.entries) {
      if (i.values.containsKey(w.key) && !_same(i.values[w.key], w.value, w.key)) {
        out.add('Neue Frage ${i.id}: ${w.key} ist „${_shown(i.values[w.key])}"');
      }
    }
  }
  // New items belong at the end, in the order of their actions.
  final actual = [for (final i in after) i.id];
  final wanted = [for (final id in order) if (now.containsKey(id)) id, ...placed];
  if (jsonEncode(wanted) != jsonEncode([for (final id in actual) if (wanted.contains(id)) id])) {
    out.add('Die Reihenfolge ist jetzt ${actual.join(', ')}');
  }
  return out;
}

Future<String> changeFeedbackQuestions(MoodleZugang moodle, Freigaben approvals,
    {required int cmid, required String name, required List<Map<String, Object?>> actions}) async {
  if (actions.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  List<_Item>? after;
  List<_Step> planFor(_State s) => _plan(moodle, cmid, s.items, actions);
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.settings.name, was: 'cmid $cmid'),
      lesen: () async {
        final state = (settings: await _settings(moodle, cmid), items: await _items(moodle, cmid));
        // Runs before the approval and once more right before writing.
        if (planFor(state).any(_endangers)) await _requireNoAnswers(moodle, cmid, state.settings, state.items);
        return state;
      },
      stand: (s) => {
        'fragen': jsonEncode([
          for (final i in s.items) [i.id, i.typ, i.dependent, i.values, i.others]
        ]),
      },
      zielstand: (_) => {'aktionen': jsonEncode(actions)},
      anfrage: (s) async {
        final steps = planFor(s);
        for (final x in steps) {
          _checkCode(x.values, x.item);
        }
        final form = s.settings;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [form.kurs], loescht: [
            for (final x in steps)
              if (x.action == 'loeschen') _plain(x.item!.text),
          ]),
          titel: 'Feedback-Fragen ändern?',
          punkte: [
            'Feedback „${form.name}" (cmid $cmid${form.kurs == null ? '' : ', ${await kursBezeichnung(moodle, form.kurs!)}'})',
            for (final x in steps) _describe(x, s.items),
          ],
          vergleich: const [],
          knopf: 'Ändern',
          // What can delete answers asks on every level (E20, E50).
          ab: steps.any(_endangers) ? Bestaetigungen.keine : await fuellenAb(moodle, form.kurs, [cmid]),
        );
      },
      aktionen: (s) => [
        for (final x in planFor(s))
          Schreibaktion(_describe(x, s.items), () async {
            // A batch takes a while; look for submissions again right before.
            if (_endangers(x)) await _requireNoAnswers(moodle, cmid, s.settings, await _items(moodle, cmid));
            return _prepare(moodle, cmid, x);
          }),
      ],
      pruefen: (s) async {
        final readBack = after = await _items(moodle, cmid);
        return Rueckprobe(abweichungen: _deviations(s.items, planFor(s), readBack));
      },
      meldung: (_, ok) => ok ? 'Feedback geändert.' : 'Feedback nicht wie geplant geändert.',
      nachsatz: (_) => after == null ? null : 'Jetzt:\n${_list(after!)}',
    ),
  );
  return result.text;
}
