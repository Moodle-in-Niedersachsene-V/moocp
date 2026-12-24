// Questionnaire (mod_questionnaire): the tools befragung_lesen and
// befragung_aendern. Only the QUESTIONS -- the app never reads responses,
// respondents, reports or even their number (A1, block list): of the activity
// only questions.php is open.
//
// Measured on the test instance (mod_questionnaire 5.3.3, Moodle 5.1,
// 23.12.2026) and in the source code:
// - The list of questions is `questions.php?id=<cmid>`; the type of a question
//   is only in its edit form (typeid).
// - Whether there are responses shows the delete confirmation of a question
//   (action=confirmdelquestion, a GET without effect): its box
//   `.warning.centerpara` then has a second paragraph. The app reads the number
//   in it only as „there are some" and never passes it on. Only for anonymous
//   questionnaires the settings form additionally locks the respondent type
//   (cannotchangerespondenttype).
// - Saving without the dependency fields deletes the dependency; the form of a
//   dependent question does not even preselect it. Dependent questions are
//   therefore not changed.
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'board.dart' show dienstSchreiben;
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'formular_lesen.dart' show Formularziel;
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

const _path = '/mod/questionnaire/questions.php';
const _pageBreak = 99;

typedef _Kind = ({int typeId, Map<String, String> numbers, bool hasOptions});

/// The question types the app creates and changes, with the form fields of
/// their numbers. Others (slider, file) are not measured.
const Map<String, _Kind> _kinds = {
  'ja_nein': (typeId: 1, numbers: {}, hasOptions: false),
  'text': (typeId: 2, numbers: {'breite': 'length', 'max_zeichen': 'precise'}, hasOptions: false),
  'absatz': (typeId: 3, numbers: {'zeilen': 'length'}, hasOptions: false),
  'auswahl_eine': (typeId: 4, numbers: {}, hasOptions: true),
  'auswahl_mehrere': (typeId: 5, numbers: {'mindestens': 'length', 'hoechstens': 'precise'}, hasOptions: true),
  'dropdown': (typeId: 6, numbers: {}, hasOptions: true),
  'skala': (typeId: 8, numbers: {'stufen': 'length'}, hasOptions: true),
  'datum': (typeId: 9, numbers: {}, hasOptions: false),
  'zahl': (typeId: 10, numbers: {'stellen': 'length', 'nachkommastellen': 'precise'}, hasOptions: false),
  'zwischentext': (typeId: 100, numbers: {}, hasOptions: false),
  'seitenumbruch': (typeId: _pageBreak, numbers: {}, hasOptions: false),
};

String? _kindName(int typeId) => _kinds.entries.where((e) => e.value.typeId == typeId).firstOrNull?.key;

/// A question as it stands in Moodle now. [values] has the same keys as the
/// parameters of a request.
class _Question {
  _Question(this.id, this.typeId, this.dependency, this.values, [this.others = const {}]);
  final int id;
  final int typeId;

  /// Text of the dependency in the list, or null.
  final String? dependency;
  final Map<String, Object?> values;

  /// The form fields [values] does not show, compared but never listed.
  final Map<String, String> others;

  bool get isPageBreak => typeId == _pageBreak;
  String get kind => _kindName(typeId) ?? 'nicht unterstützt (Typ $typeId)';
  String get text => '${values['text'] ?? ''}';
  String get label => isPageBreak ? 'Seitenumbruch' : '„${_short(text)}"';
}

typedef _State = ({Formular settings, List<_Question> questions, Map<int, List<String>> dependents});

String _plain(String html) => nameNormal(html_parser.parseFragment(html).text ?? '');
String _short(String html) {
  final t = _plain(html);
  return t.length <= 80 ? t : '${t.substring(0, 80)} …';
}

final _draftUrl = RegExp(r'''https?://[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/''');

/// Draft addresses change with every request; this keeps the text comparable.
String _withoutDraft(String html) => html.replaceAll(_draftUrl, '@@PLUGINFILE@@/').trim();

/// The text in a comparable form (Moodle may change line breaks).
String _comparableText(Object? html) =>
    vergleichbaresHtml(_withoutDraft('${html ?? ''}')).replaceAll(RegExp(r'\s+'), ' ').trim();

List<String> _lines(String? s) => [
      for (final line in const LineSplitter().convert(s ?? ''))
        if (line.trim().isNotEmpty) line.trim()
    ];

Future<dom.Document> _page(MoodleZugang moodle, String address) async {
  final r = await moodle.lesen(address);
  if (r.status != 200) {
    throw MoodleFehler('Moodle liefert für die Befragung HTTP ${r.status}. $kontoHinweis');
  }
  return html_parser.parse(r.text);
}

/// The edit form of a question (or of a new one of a type).
Future<dom.Element> _form(MoodleZugang moodle, int cmid, String question) async {
  final doc = await _page(moodle, '$_path?id=$cmid&action=question&$question');
  final form = doc.querySelectorAll('form.mform').where((f) => f.querySelector('input[name="qid"]') != null).firstOrNull;
  if (form == null) throw MoodleFehler('Moodle zeigt kein Bearbeitungsformular für die Frage.');
  return form;
}

Map<String, String> _fields(dom.Element form) =>
    {for (final e in formularFelder(form)) e.key: e.value};

Map<String, Object?> _values(int typeId, Map<String, String> f) {
  final kind = _kinds[_kindName(typeId)];
  return {
    'text': _withoutDraft(f['content[text]'] ?? ''),
    'kurzname': f['name'] ?? '',
    if (f.containsKey('required')) 'pflicht': f['required'] == 'y',
    if (kind != null) ...{
      for (final n in kind.numbers.entries) n.key: int.tryParse(f[n.value] ?? '') ?? f[n.value],
      if (kind.hasOptions) 'optionen': _lines(f['allchoices']),
      if (typeId == 8)
        'beschriftungen': [for (final line in _lines(f['allnameddegrees'])) line.replaceFirst(RegExp(r'^\d+='), '')],
    },
  };
}

/// Not part of the question: session, ids, counters, draft numbers, folded
/// sections, and extradata (NULL in old questions, the first save makes it 0). The dependency fields depend on the other questions; the list
/// shows whether a question has one.
final _technical = RegExp(
    r'^(sesskey|id|qid|sid|action|typeid|extradata|num_choices|numdependencies|depend|mform_isexpanded|_qf__)|\[itemid\]$');

String _lineBreaks(String s) => _lines(s).join('\n');

Map<String, String> _otherFields(int typeId, Map<String, String> f) {
  final kind = _kinds[_kindName(typeId)];
  final shown = {
    'content[text]', 'name', 'required',
    if (kind != null) ...kind.numbers.values,
    if (kind?.hasOptions == true) 'allchoices',
  };
  return {
    for (final e in f.entries)
      if (!shown.contains(e.key) && !_technical.hasMatch(e.key)) e.key: _lineBreaks(e.value),
  };
}

/// What a field of [_Question.others] is called in Moodle's form.
String _fieldName(int typeId, String field) => switch (field) {
      'precise' when typeId == 8 => 'Skalenmodus (precise)',
      'precise' when typeId == 3 => 'Antwortformat (precise)',
      'length' when typeId == 1 || typeId == 4 => 'Ausrichtung (length)',
      'content[format]' => 'Textformat',
      'allnameddegrees' => 'Nummern der Beschriftungen',
      _ => 'Formularfeld $field',
    };

/// The questions in their order, without the recycle bin.
Future<List<_Question>> _questions(MoodleZugang moodle, int cmid) async {
  final doc = await _page(moodle, '$_path?id=$cmid');
  final list = doc.querySelector('.mod_questionnaire_question_manager');
  // Without the list, another page would read as an empty questionnaire.
  if (list == null) {
    throw MoodleFehler('cmid $cmid zeigt keine Fragenübersicht. Ist es eine Befragung, und darf das Konto sie bearbeiten?');
  }
  final out = <_Question>[];
  for (final li in list.querySelectorAll('ul[data-region="question-list"] li[data-question-id]')) {
    final id = int.tryParse(li.attributes['data-question-id'] ?? '');
    if (id == null) throw MoodleFehler('Die Fragenübersicht ließ sich nicht vollständig lesen.');
    if (li.classes.contains('qn-pagebreak-row')) {
      out.add(_Question(id, _pageBreak, null, const {}));
      continue;
    }
    final dependent = li.classes.contains('qn-indent') || li.querySelector('.qn-dependency') != null;
    final form = await _form(moodle, cmid, 'qid=$id');
    final fields = _fields(form);
    final typeId = int.tryParse(fields['typeid'] ?? '');
    if (typeId == null || fields['qid'] != '$id') {
      throw MoodleFehler('Das Formular der Frage $id passt nicht zur Frage; nichts geändert.');
    }
    final dependency = dependent ? nameNormal(li.querySelector('.qn-dependency')?.text ?? 'vorhanden') : null;
    out.add(_Question(id, typeId, dependency, _values(typeId, fields), _otherFields(typeId, fields)));
  }
  return out;
}

const _unsure = 'Ob es zu dieser Befragung schon Antworten gibt, ließ sich nicht sicher feststellen. '
    'Nichts geändert.';
const _hasResponses = 'Abgebrochen, nichts geändert: Zu dieser Befragung gibt es schon Antworten. Dann ändert, '
    'ordnet und löscht moocp keine Fragen, damit keine Antwort verloren geht (A1: gelesen werden sie nicht). '
    'Neue Fragen lassen sich anlegen; für eine geänderte Befragung die Aktivität duplizieren.';

/// Aborts if there are responses or if that cannot be told, and returns which
/// questions have others depending on them (question → names of those).
Future<Map<int, List<String>>> _requireNoResponses(
    MoodleZugang moodle, int cmid, Formular settings, List<_Question> questions) async {
  final locked = wertIn(settings.felder, 'cannotchangerespondenttype');
  if (locked == '1') throw MoodleFehler(_hasResponses);
  if (locked == null) throw MoodleFehler(_unsure);
  final dependents = <int, List<String>>{};
  for (final q in questions) {
    if (q.isPageBreak) continue;
    final doc = await _page(moodle, '$_path?id=$cmid&action=confirmdelquestion&qid=${q.id}');
    final box = doc.querySelectorAll('.warning.centerpara');
    final yes = doc.querySelector('input[name="delq"][value="${q.id}"]');
    final paragraphs = box.length == 1 ? box.single.querySelectorAll('p').length : 0;
    if (yes == null || paragraphs == 0) throw MoodleFehler(_unsure);
    if (paragraphs > 1) throw MoodleFehler(_hasResponses);
    if (doc.querySelectorAll('.warning').length > 1) {
      final containers = doc.querySelectorAll('.qn-container').skip(1);
      dependents[q.id] = [
        for (final c in containers) nameNormal(c.children.firstOrNull?.text ?? c.text)
      ];
    }
  }
  return dependents;
}

Future<Formular> _settings(MoodleZugang moodle, int cmid) async {
  final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (f.modul != 'questionnaire') {
    throw MoodleFehler('cmid $cmid ist keine Befragung. Nichts geändert.');
  }
  return f;
}

String _line(int position, _Question q) {
  if (q.isPageBreak) return '$position. [id ${q.id}] seitenumbruch';
  final values = q.values;
  return [
    '$position. [id ${q.id}] ${q.kind}'
        '${values['pflicht'] == true ? ', Pflicht' : ''}'
        '${'${values['kurzname']}'.isEmpty ? '' : ', kurzname ${values['kurzname']}'}',
    '   text: ${q.text}',
    for (final e in values.entries)
      if (!const {'text', 'kurzname', 'pflicht'}.contains(e.key) && !(e.value is List && (e.value as List).isEmpty))
        '   ${e.key}: ${e.value is List ? (e.value as List).join(' | ') : e.value}',
    if (q.dependency != null) '   bedingung (nicht änderbar): ${q.dependency}',
  ].join('\n');
}

String _list(List<_Question> l) =>
    l.isEmpty ? '  (noch keine Fragen)' : [for (final (i, q) in l.indexed) _line(i + 1, q)].join('\n');

Future<String> readQuestionnaire(MoodleZugang moodle, int cmid) async {
  final settings = await _settings(moodle, cmid);
  final questions = await _questions(moodle, cmid);
  return 'Befragung „${settings.name}" (cmid $cmid): ${questions.length} Einträge\n${_list(questions)}\n'
      'Nur die Fragen; Antworten liest die App nie.';
}

// ---- Request ---------------------------------------------------------------

const _common = {'art', 'frage', 'typ', 'text', 'pflicht', 'kurzname'};

/// Checks an action against the type and returns the values it sets.
Map<String, Object?> _changedValues(String action, _Kind kind, Map<String, Object?> a, {required bool isNew}) {
  final allowed = {
    'art',
    if (isNew) 'typ' else 'frage',
    if (kind.typeId != _pageBreak) ...['text', 'kurzname'],
    if (kind.typeId != _pageBreak && kind.typeId != 100) 'pflicht',
    ...kind.numbers.keys,
    if (kind.hasOptions) 'optionen',
    if (kind.typeId == 8) 'beschriftungen',
  };
  final unknown = a.keys.where((k) => !allowed.contains(k)).toList();
  if (unknown.isNotEmpty) {
    throw MoodleFehler('$action: ${unknown.join(', ')} gibt es hier nicht. Möglich: ${allowed.join(', ')}.');
  }
  final out = <String, Object?>{};
  for (final k in a.keys) {
    if (_common.contains(k) && !const {'text', 'pflicht', 'kurzname'}.contains(k)) continue;
    final w = a[k];
    switch (k) {
      case 'pflicht':
        if (w is! bool) throw MoodleFehler('$action: pflicht ist true oder false.');
        out[k] = w;
      case 'text':
        final s = '$w'.trim();
        if (s.isEmpty) throw MoodleFehler('$action: text darf nicht leer sein.');
        out[k] = s.startsWith('<') ? s : '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(s)}</p>';
      case 'kurzname':
        final s = '$w'.trim();
        if (s.length > 30) throw MoodleFehler('$action: kurzname hat höchstens 30 Zeichen.');
        out[k] = s;
      case 'optionen' || 'beschriftungen':
        final l = w is List ? [for (final x in w) '$x'.trim()] : null;
        if (l == null || l.isEmpty || l.any((x) => x.isEmpty || x.contains('\n'))) {
          throw MoodleFehler('$action: $k ist eine Liste nicht leerer Texte ohne Zeilenumbruch.');
        }
        if (k == 'optionen' && kind.typeId == 8 && l.any((x) => RegExp(r'^\d{1,3}=').hasMatch(x))) {
          throw MoodleFehler('$action: Bei einer Skala beginnt eine Zeile nicht mit „Zahl="; dafür gibt es beschriftungen.');
        }
        out[k] = l;
      default:
        final n = w is int ? w : int.tryParse('$w');
        if (n == null || n < 0) throw MoodleFehler('$action: $k ist eine ganze Zahl ab 0.');
        out[k] = n;
    }
  }
  if (out['beschriftungen'] case final List b) {
    if (out['stufen'] case final s? when s != b.length) {
      throw MoodleFehler('$action: stufen und die Zahl der beschriftungen widersprechen sich.');
    }
    out['stufen'] = b.length;
  }
  if (kind.typeId == 8 && out['stufen'] != null && (out['stufen'] as int) < 2) {
    throw MoodleFehler('$action: Eine Skala braucht mindestens 2 Stufen.');
  }
  if (out['zeilen'] case final int z when z < 5 || z > 40 || z % 5 != 0) {
    throw MoodleFehler('$action: zeilen ist 5, 10, 15 … 40.');
  }
  return out;
}

/// A checked action with the state it expects.
typedef _Step = ({String action, _Question? question, _Kind? kind, Map<String, Object?> values, List<int> order});

List<_Step> _plan(List<_Question> questions, List<Map<String, Object?>> actions,
    [Map<int, List<String>> dependents = const {}]) {
  final out = <_Step>[];
  final gone = <int>{};
  _Question find(Object? id) {
    final q = questions.where((x) => '${x.id}' == '$id').firstOrNull;
    if (q == null || gone.contains(q.id)) throw MoodleFehler('Die Frage $id gibt es nicht (befragung_lesen).');
    return q;
  }

  for (final a in actions) {
    final action = '${a['art']}';
    switch (action) {
      case 'frage_neu':
        final kind = _kinds['${a['typ']}'];
        if (kind == null) {
          throw MoodleFehler('typ „${a['typ']}" unterstützt die App nicht. Möglich: ${_kinds.keys.join(', ')}.');
        }
        final values = _changedValues(action, kind, a, isNew: true);
        if (kind.typeId == _pageBreak) {
          final last = out.where((s) => s.action == 'frage_neu').lastOrNull?.kind?.typeId ?? questions.lastOrNull?.typeId;
          if (last == null || last == _pageBreak) {
            throw MoodleFehler('Ein Seitenumbruch steht nur hinter einer Frage.');
          }
        } else if (values['text'] == null) {
          throw MoodleFehler('frage_neu braucht text.');
        }
        if (kind.hasOptions && values['optionen'] == null) {
          throw MoodleFehler('frage_neu (${a['typ']}) braucht optionen.');
        }
        if (kind.typeId == 8 && values['stufen'] == null) {
          throw MoodleFehler('frage_neu (skala) braucht stufen oder beschriftungen.');
        }
        out.add((action: action, question: null, kind: kind, values: values, order: const []));
      case 'frage_aendern':
        final q = find(a['frage']);
        final kind = _kinds[_kindName(q.typeId)];
        if (kind == null || q.isPageBreak) throw MoodleFehler('${q.kind} lässt sich nicht ändern.');
        if (q.dependency != null) {
          throw MoodleFehler('Frage ${q.id} hat eine Bedingung (${q.dependency}). Beim Speichern ginge sie verloren; '
              'diese Frage ändert die Lehrkraft in Moodle.');
        }
        final values = _changedValues(action, kind, a, isNew: false);
        if (values.isEmpty) throw MoodleFehler('frage_aendern nennt nichts, was sich ändern soll.');
        // Moodle rewrites options by their position; the dependencies would
        // then silently point to other ones.
        if (values.containsKey('optionen') && dependents[q.id] != null) {
          throw MoodleFehler('Von Frage ${q.id} hängen andere ab (${dependents[q.id]!.join(', ')}). Ihre Optionen '
              'ändert die Lehrkraft in Moodle.');
        }
        out.add((action: action, question: q, kind: kind, values: values, order: const []));
      case 'loeschen':
        final q = find(a['frage']);
        gone.add(q.id);
        out.add((action: action, question: q, kind: null, values: const {}, order: const []));
      case 'ordnen':
        if (actions.length != 1) throw MoodleFehler('ordnen steht allein in einem Aufruf.');
        final r = a['reihenfolge'];
        final ids = r is List ? [for (final x in r) int.tryParse('$x') ?? -1] : <int>[];
        final existing = [for (final q in questions) q.id];
        if (ids.length != existing.length || ids.toSet().length != existing.length || !ids.toSet().containsAll(existing)) {
          throw MoodleFehler('reihenfolge nennt jede id genau einmal: ${existing.join(', ')}.');
        }
        if (questions.any((q) => q.id == ids.first && q.isPageBreak)) {
          throw MoodleFehler('Die Befragung kann nicht mit einem Seitenumbruch beginnen.');
        }
        out.add((action: action, question: null, kind: null, values: const {}, order: ids));
      default:
        throw MoodleFehler('art „$action" gibt es nicht. Möglich: frage_neu, frage_aendern, loeschen, ordnen.');
    }
  }
  return out;
}

/// Checks the questions of a draft (befragung.json) like a request made of
/// nothing but frage_neu (lernsituation_pruefen).
void checkQuestionnaireDraft(List<Map<String, Object?>> questions) =>
    _plan(const [], [for (final q in questions) {...q, 'art': 'frage_neu'}]);

/// The app refuses code in the text (A8), even where Moodle would accept it.
void _checkText(String newText, String oldText) {
  final before = skriptstellen(oldText).toSet();
  if (skriptstellen(newText).any((s) => !before.contains(s))) {
    throw MoodleFehler('Der Fragentext enthält Code; den nimmt die App hier nicht an. Nichts geändert.');
  }
  formelnPruefen({'text': newText});
}

String _describe(_Step s, List<_Question> questions, Map<int, List<String>> dependents) {
  switch (s.action) {
    case 'frage_neu':
      if (s.kind!.typeId == _pageBreak) return 'Neuer Seitenumbruch am Ende';
      return 'Neue Frage (${_kindName(s.kind!.typeId)}${s.values['pflicht'] == true ? ', Pflicht' : ''}): '
          '„${_short('${s.values['text']}')}"';
    case 'frage_aendern':
      final parts = [
        for (final e in s.values.entries)
          e.key == 'text' ? 'wird „${_short('${e.value}')}"' : '${e.key}: ${e.value}',
      ];
      return 'Frage ${s.question!.label} ändern: ${parts.join(', ')}';
    case 'loeschen':
      final b = dependents[s.question!.id];
      return '${s.question!.isPageBreak ? 'Seitenumbruch' : 'Frage ${s.question!.label}'} löschen'
          '${s.question!.isPageBreak ? '' : ' (in den Löschbereich der Befragung)'}'
          '${b == null ? '' : '; dabei verlieren diese Fragen ihre Bedingung: ${b.join(', ')}'}';
    default:
      final labels = [for (final id in s.order) questions.firstWhere((q) => q.id == id).label];
      return 'Neue Reihenfolge: ${labels.join(', ')}';
  }
}

String _numbered(List labels) => [for (final (i, b) in labels.indexed) '${i + 1}=$b'].join('\n');

void _applyValues(Felder f, _Kind kind, Map<String, Object?> values, {required String oldText}) {
  for (final e in values.entries) {
    switch (e.key) {
      case 'text':
        // Existing images in the text keep their draft address.
        final prefix = _draftUrl.firstMatch(oldText)?.group(0);
        var newText = '${e.value}';
        if (newText.contains('@@PLUGINFILE@@/')) {
          if (prefix == null) throw MoodleFehler('Neue Dateien im Fragentext lädt die App nicht hoch.');
          newText = newText.replaceAll('@@PLUGINFILE@@/', prefix);
        }
        setze(f, 'content[text]', newText);
      case 'kurzname':
        setze(f, 'name', '${e.value}');
      case 'pflicht':
        setze(f, 'required', e.value == true ? 'y' : 'n');
      case 'optionen':
        setze(f, 'allchoices', (e.value as List).join('\n'));
      case 'beschriftungen':
        setze(f, 'allnameddegrees', _numbered(e.value as List));
      default:
        setze(f, kind.numbers[e.key]!, '${e.value}');
    }
  }
}

/// Fetches the form afresh, sets the values and returns the sending.
Future<Future<void> Function()> _save(MoodleZugang moodle, int cmid, _Step s) async {
  final isNew = s.action == 'frage_neu';
  final form = await _form(moodle, cmid, isNew ? 'typeid=${s.kind!.typeId}' : 'qid=${s.question!.id}');
  final fields = formularFelder(form);
  final oldText = wertIn(fields, 'content[text]') ?? '';
  _applyValues(fields, s.kind!, s.values, oldText: oldText);
  _checkText(wertIn(fields, 'content[text]') ?? '', oldText);
  final button = form.querySelector('input[name="submitbutton"]')?.attributes['value'] ?? '';
  return () async {
    final r = await moodle.senden(_path, [...fields, MapEntry('submitbutton', button)]);
    // If Moodle shows the form again, nothing was saved.
    if (r.status == 200 &&
        html_parser.parse(r.text).querySelector('input[name="_qf__mod_questionnaire_edit_question_form"]') != null) {
      throw FormularAbgelehnt('Moodle hat die Frage nicht angenommen.');
    }
    // After saving, Moodle redirects.
    if (r.status != 200 && r.status != 303) {
      throw MoodleFehler('Moodle antwortete beim Speichern mit HTTP ${r.status}.');
    }
  };
}

Future<Future<void> Function()> _prepare(MoodleZugang moodle, int cmid, _Step s) async {
  Future<Future<void> Function()> send(String address, Felder fields) async => () async {
        final r = await moodle.senden(address, fields);
        if (r.status != 200 && r.status != 303) {
          throw MoodleFehler('Moodle antwortete beim Ändern mit HTTP ${r.status}.');
        }
      };
  switch (s.action) {
    case 'frage_neu' when s.kind!.typeId == _pageBreak:
      final sesskey = await moodle.sesskey();
      return send('$_path?id=$cmid', [
        MapEntry('sesskey', sesskey),
        const MapEntry('lastrequired', ''),
        const MapEntry('typeid', '$_pageBreak'),
        const MapEntry('addqbutton', '1'),
      ]);
    case 'frage_neu' || 'frage_aendern':
      return _save(moodle, cmid, s);
    case 'loeschen':
      final sesskey = await moodle.sesskey();
      return send(_path, [MapEntry('id', '$cmid'), MapEntry('sesskey', sesskey), MapEntry('delq', '${s.question!.id}')]);
    default:
      return () async {
        try {
          await dienstSchreiben(
              moodle, 'mod_questionnaire_question_reorder', {'cmid': cmid, 'itemorder': s.order.join(',')});
        } on MoodleFehler catch (x) {
          if (!const {'reorderdependency', 'reordermismatch', 'reorderpagebreakfirst'}.contains(x.dienstFehlercode)) {
            rethrow;
          }
          throw FormularAbgelehnt(x.meldung);
        }
      };
  }
}

bool _same(Object? actual, Object? expected, String key) => switch (key) {
      'text' => _comparableText(actual) == _comparableText(expected),
      _ => jsonEncode(actual) == jsonEncode(expected),
    };

/// Compares the state read back with the planned one: every action and every
/// question none of them touched. Of page breaks only what the request names
/// counts; Moodle also adds and removes them on its own.
List<String> _deviations(List<_Question> before, List<_Step> plan, List<_Question> after) {
  final out = <String>[];
  final expected = {for (final q in before) q.id: Map<String, Object?>.of(q.values)};
  final others = {for (final q in before) q.id: Map<String, String>.of(q.others)};
  var order = [for (final q in before) q.id];
  final added = <_Step>[];
  for (final s in plan) {
    switch (s.action) {
      case 'frage_neu':
        added.add(s);
      case 'frage_aendern':
        expected[s.question!.id]!.addAll(s.values);
        if (s.values['beschriftungen'] case final List l) others[s.question!.id]!['allnameddegrees'] = _numbered(l);
      case 'loeschen':
        expected.remove(s.question!.id);
        order.remove(s.question!.id);
        if (after.any((q) => q.id == s.question!.id)) out.add('Frage ${s.question!.id} ist noch da');
      default:
        order = s.order;
    }
  }
  final now = {for (final q in after) q.id: q};
  for (final e in expected.entries) {
    final old = before.firstWhere((q) => q.id == e.key);
    final q = now[e.key];
    if (q == null) {
      if (!old.isPageBreak) out.add('Frage ${e.key} fehlt');
      continue;
    }
    if (q.typeId != old.typeId) out.add('Frage ${e.key}: Typ ist jetzt ${q.kind}');
    if ((q.dependency == null) != (old.dependency == null) && !plan.any((s) => s.action == 'loeschen')) {
      out.add('Frage ${e.key}: die Bedingung hat sich geändert');
    }
    for (final w in e.value.entries) {
      if (!_same(q.values[w.key], w.value, w.key)) out.add('Frage ${e.key}: ${w.key} ist „${q.values[w.key]}"');
    }
    final wanted = others[e.key]!;
    for (final k in {...wanted.keys, ...q.others.keys}) {
      if (wanted[k] != q.others[k]) {
        out.add('Frage ${e.key}: ${_fieldName(old.typeId, k)} ist „${q.others[k] ?? '(fehlt)'}"');
      }
    }
  }
  List<int> questionOrder(Iterable<int> ids) =>
      [for (final id in ids) if (now[id]?.isPageBreak == false && expected.containsKey(id)) id];
  final actual = [for (final q in after) q.id];
  // When reordering, the page breaks count too: Moodle removes double ones and
  // the last one.
  final reorders = plan.any((s) => s.action == 'ordnen');
  if (reorders) {
    for (final q in before) {
      if (q.isPageBreak && !actual.contains(q.id)) out.add('Seitenumbruch ${q.id} hat Moodle entfernt');
    }
    for (final q in after) {
      if (q.isPageBreak && !before.any((v) => v.id == q.id)) out.add('Seitenumbruch ${q.id} hat Moodle ergänzt');
    }
  }
  if (reorders
      ? jsonEncode(order) != jsonEncode(actual)
      : jsonEncode(questionOrder(order)) != jsonEncode(questionOrder(actual))) {
    out.add('Die Reihenfolge ist jetzt ${actual.join(', ')}');
  }
  final extra = [for (final q in after) if (!before.any((v) => v.id == q.id)) q];
  final free = [...extra];
  for (final s in added) {
    final q = free.where((x) => x.typeId == s.kind!.typeId).firstOrNull;
    if (q == null) {
      out.add('Die neue Frage (${_kindName(s.kind!.typeId)}) ist nicht da');
      continue;
    }
    free.remove(q);
    for (final w in s.values.entries) {
      if (!_same(q.values[w.key], w.value, w.key)) out.add('Neue Frage ${q.id}: ${w.key} ist „${q.values[w.key]}"');
    }
  }
  return out;
}

Future<String> changeQuestionnaire(MoodleZugang moodle, Freigaben approvals,
    {required int cmid, required String name, required List<Map<String, Object?>> actions}) async {
  if (actions.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  final touchesExisting = actions.any((a) => a['art'] != 'frage_neu');
  List<_Question>? after;
  List<_Step> planFor(_State s) => _plan(s.questions, actions, s.dependents);
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.settings.name, was: 'cmid $cmid'),
      lesen: () async {
        final settings = await _settings(moodle, cmid);
        final questions = await _questions(moodle, cmid);
        // Runs before the approval and once more right before writing.
        final dependents = touchesExisting
            ? await _requireNoResponses(moodle, cmid, settings, questions)
            : const <int, List<String>>{};
        return (settings: settings, questions: questions, dependents: dependents);
      },
      stand: (s) => {
        'fragen': jsonEncode([
          for (final q in s.questions) [q.id, q.typeId, q.dependency, q.values, q.others]
        ]),
        'abhaengige': jsonEncode({for (final e in s.dependents.entries) '${e.key}': e.value}),
      },
      zielstand: (_) => {'aktionen': jsonEncode(actions)},
      anfrage: (s) async {
        final steps = planFor(s);
        for (final x in steps) {
          if (x.values['text'] case final String t) _checkText(t, x.question?.text ?? '');
        }
        final form = s.settings;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [form.kurs], loescht: [
            for (final x in steps)
              if (x.action == 'loeschen') x.question!.isPageBreak ? 'Seitenumbruch' : _plain(x.question!.text),
          ]),
          titel: 'Befragung ändern?',
          punkte: [
            'Befragung „${form.name}" (cmid $cmid${form.kurs == null ? '' : ', ${await kursBezeichnung(moodle, form.kurs!)}'})',
            for (final x in steps) _describe(x, s.questions, s.dependents),
          ],
          vergleich: const [],
          knopf: 'Ändern',
          ab: await fuellenAb(moodle, form.kurs, [cmid]),
        );
      },
      aktionen: (s) => [
        for (final x in planFor(s))
          Schreibaktion(_describe(x, s.questions, s.dependents), () async {
            // A batch takes a while; look for responses again before each deletion.
            if (x.action == 'loeschen') {
              await _requireNoResponses(moodle, cmid, await _settings(moodle, cmid), await _questions(moodle, cmid));
            }
            return _prepare(moodle, cmid, x);
          }),
      ],
      pruefen: (s) async {
        final readBack = after = await _questions(moodle, cmid);
        return Rueckprobe(abweichungen: _deviations(s.questions, planFor(s), readBack));
      },
      meldung: (_, ok) => ok ? 'Befragung geändert.' : 'Befragung nicht wie geplant geändert.',
      nachsatz: (_) => after == null ? null : 'Jetzt:\n${_list(after!)}',
    ),
  );
  return result.text;
}
