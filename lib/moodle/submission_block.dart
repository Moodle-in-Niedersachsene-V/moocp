// The submission block (E51): the one script that moocp itself delivers and may
// put into the description of an assignment. Here is the logic without Moodle
// requests and without questions to the teacher: finding the block by its
// markers, telling an unchanged one from free code, inserting and replacing it,
// the messages an element may exchange with it, and the settings the assignment
// needs. The script itself: submission_block_script.dart; the writing:
// submission_block_write.dart.
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'elemente.dart' show ElementMuster, ohneKopf;
import 'formular.dart';
import 'moodle_zugang.dart' show MoodleFehler;
import 'positivliste/erlaubt.dart' show Felder, wertIn;
import 'submission_block_script.dart';

final RegExp _startMark = RegExp(r'/\* moocp:abgabebaustein:\d+:anfang \*/');
const String _endMark = '/* moocp:abgabebaustein:ende */';
final RegExp _script = RegExp(r'<script\b[^>]*>[\s\S]*?</script\s*>', caseSensitive: false);

/// The version of the delivered block that is exactly [code], apart from white
/// space around it; null for everything else.
int? _versionOf(String code) {
  final trimmed = code.trim();
  for (final MapEntry(:key, :value) in submissionBlockVersions.entries) {
    if (value == trimmed) return key;
  }
  return null;
}

/// The unchanged submission block in the field text [html]: its version and
/// `script`, the place as `skriptstellen` (elemente.dart) names it. Null if there
/// is none, if there are several, if its wording differs in any character from the
/// delivered one, or if its tag carries an attribute (a `src` would load
/// something else).
({int version, String script})? unchangedSubmissionBlock(String html) {
  if (!_startMark.hasMatch(html)) return null;
  final marked = [
    for (final e in html_parser.parseFragment(html).querySelectorAll('script'))
      if (_startMark.hasMatch(e.text)) e,
  ];
  if (marked.length != 1 || marked.single.attributes.isNotEmpty) return null;
  final version = _versionOf(marked.single.text);
  return version == null ? null : (version: version, script: '<script>${marked.single.text}</script>');
}

/// The places in [html] where a submission block stands, found by its markers
/// alone: whichever version, changed or not.
List<({int start, int end})> submissionBlockPlaces(String html) => [
      for (final m in _script.allMatches(html))
        if (_startMark.hasMatch(m[0]!) && m[0]!.contains(_endMark)) (start: m.start, end: m.end),
    ];

String get _currentBlock => '<script>${submissionBlockVersions[currentSubmissionBlockVersion]!}</script>';

/// [html] with the current block instead of the one it has. Throws
/// [MoodleFehler] if there is none, more than one, or a marker without its
/// counterpart: Then nothing says for sure what may be replaced.
String replaceSubmissionBlock(String html) {
  final places = submissionBlockPlaces(html);
  final marks = _startMark.allMatches(html).length;
  final ends = _endMark.allMatches(html).length;
  if (places.isEmpty && marks == 0 && ends == 0) {
    throw MoodleFehler('In der Beschreibung steht kein Abgabebaustein. Nichts geändert.');
  }
  if (places.length > 1) {
    throw MoodleFehler('In der Beschreibung stehen ${places.length} Abgabebausteine, erlaubt ist einer. Nichts geändert; '
        'die Lehrkraft entfernt die überzähligen in Moodle.');
  }
  if (places.length != 1 || marks != 1 || ends != 1) {
    throw MoodleFehler('Die Marken des Abgabebausteins in der Beschreibung sind unvollständig oder doppelt. Nichts '
        'geändert; die Lehrkraft entfernt den Rest in Moodle, danach lässt er sich neu einfügen.');
  }
  return html.replaceRange(places.single.start, places.single.end, _currentBlock);
}

/// [html] with the current block at its end. Throws [MoodleFehler] if a block
/// or a part of one is already there.
String insertSubmissionBlock(String html) {
  if (_startMark.hasMatch(html) || html.contains(_endMark)) {
    throw MoodleFehler('In der Beschreibung steht schon ein Abgabebaustein. Nichts geändert; mit aktion „tauschen“ '
        'kommt die aktuelle Fassung hinein.');
  }
  return '${html.trimRight()}\n$_currentBlock';
}

// The two messages an element may send, in exactly the wording of the
// documented contract (docs/plugins/abgabe-aus-elementen.md). The state is a plain name,
// so that nothing else can stand in the message.
const String _post = r'(?<![\w$.])(?:window\s*\.\s*)?parent\s*\.\s*postMessage\s*\(\s*\{\s*moocpSubmission\s*:\s*1\s*,\s*type\s*:\s*';
const String _target = r'''\s*\}\s*,\s*(?:'\*'|"\*")\s*\)''';
const String _register = '$_post(?:\'register\'|"register")$_target';
const String _submit = '$_post(?:\'submit\'|"submit")'
    r'\s*,\s*state(?:\s*:\s*[A-Za-z_$][\w$]*)?'
    '$_target';

/// [code] without the messages of the submission channel.
String withoutSubmissionMessages(String code, {required ElementMuster muster}) => code
    .replaceAll(muster(_register, true, false, false), 'void 0')
    .replaceAll(muster(_submit, true, false, false), 'void 0');

/// Whether the element file [text] uses the submission channel.
bool usesSubmissionChannel(String text) => RegExp(_register).hasMatch(ohneKopf(text));

/// What the block needs of the assignment, by the field names of Moodle's
/// `mod_assign_mod_form`.
class _Requirement {
  const _Requirement(this.field, this.on, this.reason);

  final String field;

  /// The needed state: switched on or off.
  final bool on;

  /// Why, for the teacher.
  final String reason;

  /// Whether [fields] meet it. A field that is not sent counts as off, as in PHP.
  bool metBy(Felder fields) => !const {null, '', '0'}.contains(wertIn(fields, field)) == on;
}

const _requirements = [
  _Requirement('submissiondrafts', true,
      '„Abgabetaste muss gedrückt werden“ (submissiondrafts) muss an sein, sonst wäre Speichern schon die endgültige Abgabe'),
  _Requirement('assignsubmission_onlinetext_enabled', true,
      '„Texteingabe online“ (assignsubmission_onlinetext_enabled) muss an sein, dort steht der Stand'),
  _Requirement('assignsubmission_onlinetext_wordlimit_enabled', false,
      'die Wortgrenze (assignsubmission_onlinetext_wordlimit_enabled) muss aus sein'),
  _Requirement('alwaysshowdescription', true,
      '„Beschreibung immer anzeigen“ (alwaysshowdescription) muss an sein, sonst fehlt das Element vor dem Abgabebeginn'),
  _Requirement('teamsubmission', false,
      'Gruppenabgabe (teamsubmission) muss aus sein, sonst würde die gemeinsame Abgabe überschrieben'),
  _Requirement('timelimit[enabled]', false,
      'die Zeitbegrenzung (timelimit) muss aus sein, sonst zeigt Moodle vor dem Formular erst einen Startknopf'),
];

/// Fields Moodle freezes once there are submissions or grades; the form then
/// shows their value only as text and sends none.
const _freezable = {'submissiondrafts', 'teamsubmission'};

/// What an assignment needs changed for the block.
typedef BlockSettings = ({
  /// The settings to write, as `aendern` takes them.
  Map<String, Object?> changes,

  /// Requirements that are not met and cannot be set, as sentences.
  List<String> refusals,

  /// Requirements whose value the form no longer tells, because Moodle froze it.
  List<String> frozen,
});

/// Compares the settings in the edit form [form] of an assignment with what the
/// block needs.
BlockSettings submissionBlockSettings(dom.Element form) {
  final fields = formularFelder(form);
  final changes = <String, Object?>{};
  final refusals = <String>[];
  final frozen = <String>[];
  final toSet = <_Requirement>[];
  for (final r in _requirements) {
    final present = form.querySelectorAll('input, select').any((e) => e.attributes['name'] == r.field);
    if (!present && _freezable.contains(r.field)) {
      frozen.add(r.reason);
      continue;
    }
    if (r.metBy(fields)) continue;
    final setting = settingOfControl(form, r.field, _valueFor(form, r));
    if (setting == null) {
      refusals.add(r.reason);
      continue;
    }
    final before = changes[setting.key];
    final value = setting.value;
    changes[setting.key] = before is Map && value is Map ? {...before, ...value} : value;
    toSet.add(r);
  }
  // Labels decide in rows with several controls; only the result says whether
  // the right one was hit.
  final after = [...fields];
  einstellungenSetzen(form, after, changes);
  refusals.addAll([for (final r in toSet) if (!r.metBy(after)) r.reason]);
  return (changes: changes, refusals: refusals, frozen: frozen);
}

String _valueFor(dom.Element form, _Requirement r) {
  final isSelect = form.querySelectorAll('select').any((e) => e.attributes['name'] == r.field);
  return isSelect ? (r.on ? '1' : '0') : (r.on ? 'ja' : 'nein');
}
