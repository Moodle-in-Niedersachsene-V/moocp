// Lesson pages (mod_lesson): the tools lektion_lesen and lektion_aendern. Only
// the PAGES -- never attempts, reports, essays or names (A1, block list).
//
// From the source of Moodle 5.1 (mod/lesson), nothing measured:
// - `edit.php?id=<cmid>` lists the pages in their order; everything about a
//   page is only in its form (`editpage.php?…&edit=1`).
// - Deleting a page deletes its attempts. Answers are saved by position: an
//   emptied answer is deleted, and with „all other answers" below the maximum
//   every save deletes and creates that answer anew. No page shows whether
//   attempts exist, so all of this only happens in a lesson the app created
//   hidden in this session and that still is hidden (fuellenAb).
// - A jump the form cannot offer is shown unselected; saving would replace it.
// - End of branch, cluster and end of cluster are created without a form.
// - Stored grades are not recalculated when pages change.
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'formular_lesen.dart' show Formularziel;
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'senden.dart';

part 'lesson_change.dart';

const _base = '/mod/lesson';

enum _Type {
  content('inhaltsseite', 20),
  multichoice('multiple_choice', 3),
  trueFalse('wahr_falsch', 2),
  shortAnswer('kurzantwort', 1),
  numerical('numerisch', 8),
  matching('zuordnung', 5),
  essay('freitext', 10),
  endOfBranch('zweigende', 21),
  cluster('cluster', 30),
  endOfCluster('clusterende', 31);

  const _Type(this.label, this.qtype);
  final String label;
  final int qtype;

  /// Its answers are student data; deleting or reinterpreting them loses it.
  bool get isQuestion => const {1, 2, 3, 5, 8, 10}.contains(qtype);

  /// Moodle creates it without a form.
  bool get isDirect => qtype == 21 || qtype == 30 || qtype == 31;

  /// The answer text is an editor (HTML), not a single line.
  bool get htmlAnswers => this == multichoice || this == trueFalse || this == matching;

  bool get hasOtherAnswers => this == shortAnswer || this == numerical;
  bool get hasAnswers => this != essay && !isDirect;

  /// The first answer slot (matching keeps two for right and wrong).
  int get firstSlot => this == matching ? 2 : 0;

  int get minAnswers => this == multichoice || this == trueFalse || this == matching ? 2 : 1;
}

/// The page switches: request key → type and checkbox.
const _switches = <String, (_Type, String)>{
  'mehrere_antworten': (_Type.multichoice, 'qoption'),
  // The string is called „casesensitive", but the switch means regular expressions.
  'regulaere_ausdruecke': (_Type.shortAnswer, 'qoption'),
  'waagerecht': (_Type.content, 'layout'),
  'im_menue': (_Type.content, 'display'),
};

/// Jump codes of Moodle (locallib.php); any other number is a page.
const _jumps = <String, int>{
  'diese': 0,
  'nächste': -1,
  'vorherige': -40,
  'ende': -9,
  'ungesehene_zweigseite': -50,
  'zufallsseite': -60,
  'zufallszweig': -70,
  'cluster': -80,
};

typedef _Values = Map<String, Object?>;

/// A page as its form shows it now.
class _Page {
  _Page(this.id, this.type, this.form, this.fields, this.values, this.slots, this.capacity);
  final int id;

  /// Null for a type the app does not know.
  final _Type? type;
  final dom.Element form;
  final Felder fields;
  final _Values values;

  /// The form slot of each entry of `values['antworten']`, and their number.
  final List<int> slots;
  final int capacity;

  String get title => '${values['titel']}';
  String get label => '„$title" (id $id)';
}

final _draftUrl = RegExp(r'''https?://[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/''');
String _withoutDraft(String html) => html.replaceAll(_draftUrl, '@@PLUGINFILE@@/').trim();

/// Moodle stores a decimal point and shows the sign of the language.
String _number(String s) => s.replaceAllMapped(RegExp(r'(\d),(?=\d)'), (m) => '${m[1]}.');
String _plain(String html) => nameNormal(html_parser.parseFragment(html).text ?? '');
String _comparableHtml(Object? html) =>
    vergleichbaresHtml(_withoutDraft('${html ?? ''}')).replaceAll(RegExp(r'\s+'), ' ').trim();

Future<dom.Document> _document(MoodleZugang moodle, String address) async {
  final r = await moodle.lesen(address);
  if (r.status != 200) throw MoodleFehler('Moodle liefert für die Lektion HTTP ${r.status}. $kontoHinweis');
  return html_parser.parse(r.text);
}

/// The page ids in their order.
Future<List<int>> _ids(MoodleZugang moodle, int cmid) async {
  // Moodle shows the list as table or with all contents, as the user last chose.
  final doc = await _document(moodle, '$_base/edit.php?id=$cmid');
  final ids = <int>{
    for (final a in doc.querySelectorAll('th > a[id], td > a[id]'))
      if (RegExp(r'^lesson-(\d+)$').firstMatch(a.id) case final m?) int.parse(m.group(1)!)
  };
  // Without pages and without the offer to add the first one, another page
  // would read as an empty lesson.
  if (ids.isEmpty && doc.querySelector('.firstpageoptions') == null) {
    throw MoodleFehler('cmid $cmid zeigt keine Seitenliste. Ist es eine Lektion, und darf das Konto sie bearbeiten?');
  }
  return ids.toList();
}

dom.Element? _pageForm(dom.Document doc) => doc
    .querySelectorAll('form')
    .where((f) => f.querySelector('input[name^="_qf__lesson_add_page_form"]') != null)
    .firstOrNull;

/// The selected target, or null if the form offers no matching one.
int? _jump(dom.Element form, String name) =>
    int.tryParse(form.querySelector('select[name="$name"] option[selected]')?.attributes['value'] ?? '');

Future<_Page> _page(MoodleZugang moodle, int cmid, int id) async {
  final form = _pageForm(await _document(moodle, '$_base/editpage.php?id=$cmid&pageid=$id&edit=1'));
  if (form == null) throw MoodleFehler('Moodle zeigt kein Formular für die Seite $id.');
  final fields = formularFelder(form);
  final f = {for (final e in fields) e.key: e.value};
  if (f['pageid'] != '$id') throw MoodleFehler('Das Formular der Seite $id passt nicht zur Seite; nichts geändert.');
  final type = _Type.values.where((t) => '${t.qtype}' == f['qtype']).firstOrNull;
  final values = <String, Object?>{
    'titel': nameNormal(f['title'] ?? ''),
    'text': _withoutDraft(f['contents_editor[text]'] ?? ''),
  };
  final slots = <int>[];
  var capacity = 0;
  if (type == null) return _Page(id, null, form, fields, values, slots, capacity);

  _Values outcome(int slot, {bool response = true}) => {
        if (response) 'rueckmeldung': _withoutDraft(f['response_editor[$slot][text]'] ?? ''),
        if (f.containsKey('score[$slot]')) 'punkte': int.tryParse(f['score[$slot]']!.trim()) ?? f['score[$slot]'],
        'sprung': _jump(form, 'jumpto[$slot]'),
      };

  for (final e in _switches.entries) {
    if (e.value.$1 == type) values[e.key] = f.containsKey(e.value.$2);
  }
  if (type.hasAnswers) {
    final answers = <_Values>[];
    final suffix = type.htmlAnswers ? '[text]' : '';
    for (var slot = type.firstSlot; f.containsKey('answer_editor[$slot]$suffix'); slot++) {
      capacity++;
      final raw = f['answer_editor[$slot]$suffix']!;
      if (raw.trim().isEmpty) continue;
      slots.add(slot);
      answers.add({
        'text': type.htmlAnswers ? _withoutDraft(raw) : (type == _Type.numerical ? _number(raw) : raw),
        ...switch (type) {
          _Type.matching => {'passt': f['response_editor[$slot]'] ?? ''},
          _Type.content => {'sprung': _jump(form, 'jumpto[$slot]')},
          _ => outcome(slot),
        },
      });
    }
    values['antworten'] = answers;
  }
  if (type == _Type.matching) {
    _Values side(int slot) =>
        {'rueckmeldung': _withoutDraft(f['answer_editor[$slot][text]'] ?? ''), ...outcome(slot, response: false)};
    values['richtig'] = side(0);
    values['falsch'] = side(1);
  }
  if (type.hasOtherAnswers) {
    values['andere_antworten'] = f['enableotheranswers'] == '1' ? outcome(_otherSlot(f)) : false;
  }
  if (type == _Type.essay || type.isDirect) values.addAll(outcome(0, response: false));
  return _Page(id, type, form, fields, values, slots, capacity);
}

/// The slot of „all other answers": behind the normal ones, after a gap.
int _otherSlot(Map<String, String> f) => f.keys
    .map((k) => int.tryParse(RegExp(r'^jumpto\[(\d+)\]$').firstMatch(k)?.group(1) ?? ''))
    .nonNulls
    .fold(0, (a, b) => b > a ? b : a);

typedef _State = ({Formular settings, List<_Page> pages});

Future<List<_Page>> _pages(MoodleZugang moodle, int cmid) async =>
    [for (final id in await _ids(moodle, cmid)) await _page(moodle, cmid, id)];

Future<Formular> _settings(MoodleZugang moodle, int cmid) async {
  final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (f.modul != 'lesson') throw MoodleFehler('cmid $cmid ist keine Lektion. Nichts geändert.');
  return f;
}

// ---- Output ----------------------------------------------------------------

String _jumpText(Object? jump, List<_Page> pages) {
  if (jump == null) return 'Ziel, das Moodle hier nicht mehr anbietet';
  if (jump is! int) return '$jump';
  final word = _jumps.entries.where((e) => e.value == jump).firstOrNull?.key;
  if (word != null) return '$word ($jump)';
  final page = pages.where((p) => p.id == jump).firstOrNull;
  return page == null ? 'Seite $jump' : 'Seite „${page.title}" ($jump)';
}

String _outcome(_Values v, List<_Page> pages) => [
      if ('${v['passt'] ?? ''}'.isNotEmpty) 'passt zu: ${v['passt']}',
      if ('${v['rueckmeldung'] ?? ''}'.isNotEmpty) 'Rückmeldung: ${v['rueckmeldung']}',
      if (v.containsKey('punkte')) 'Punkte: ${v['punkte']}',
      if (v.containsKey('sprung')) 'Sprung: ${_jumpText(v['sprung'], pages)}',
    ].join(' · ');

String _describePage(int position, _Page p, List<_Page> pages) {
  final v = p.values;
  return [
    '$position. [id ${p.id}] ${p.type?.label ?? 'nicht unterstützter Seitentyp'} „${p.title}"'
        '${[for (final k in _switches.keys) if (v[k] == true) ', $k'].join()}',
    if ('${v['text']}'.isNotEmpty) '   text: ${v['text']}',
    for (final (n, a) in ((v['antworten'] as List<_Values>?) ?? const <_Values>[]).indexed)
      '   Antwort ${n + 1}: ${a['text']} · ${_outcome(a, pages)}',
    for (final k in const ['richtig', 'falsch', 'andere_antworten'])
      if (v[k] case final _Values side) '   $k: ${_outcome(side, pages)}',
    if (v.containsKey('sprung')) '   ${_outcome(v, pages)}',
  ].join('\n');
}

String _list(List<_Page> pages) => pages.isEmpty
    ? '  (noch keine Seiten)'
    : [for (final (n, p) in pages.indexed) _describePage(n + 1, p, pages)].join('\n');

Future<String> readLesson(MoodleZugang moodle, int cmid) async {
  final settings = await _settings(moodle, cmid);
  final pages = await _pages(moodle, cmid);
  return 'Lektion „${settings.name}" (cmid $cmid): ${pages.length} Seiten\n${_list(pages)}\n'
      'Nur die Seiten; Versuche, Antworten der Lernenden und Berichte liest die App nie.';
}
