// The submission block (E52): the one script that moocp itself delivers and may
// put into the description of an assignment. Here is the logic without Moodle
// requests and without questions to the teacher: finding the block by its
// markers, telling an unchanged one from free code, inserting and replacing it,
// the messages an element may exchange with it, and the settings the assignment
// needs. The script itself: submission_block_script.dart; the writing:
// submission_block_write.dart.
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:meta/meta.dart';

import 'auswertung.dart' show kurz;
import 'codeausnahme.dart' show plainLine;
import 'elemente.dart' show ElementMuster, elementRahmen, ohneKopf;
import 'formular.dart';
import 'moodle_antwort.dart' show MoodleFehler;
import 'positivliste/erlaubt.dart' show Felder, wertIn;
import 'submission_block_script.dart';

final RegExp _startMark = RegExp(r'/\* moocp:abgabebaustein:\d+:anfang \*/');
const String _endMark = '/* moocp:abgabebaustein:ende */';
final RegExp _script = RegExp(r'<script\b[^>]*>[\s\S]*?</script\s*>', caseSensitive: false);

/// Older versions known besides the delivered ones. Tests put one here, so that
/// what happens to an outdated block is checked while none is delivered.
@visibleForTesting
final Map<int, String> olderSubmissionBlockVersions = {};

/// The version of the delivered block that is exactly [code], apart from white
/// space around it; null for everything else.
int? _versionOf(String code) {
  final trimmed = code.trim();
  for (final MapEntry(:key, :value) in {...submissionBlockVersions, ...olderSubmissionBlockVersions}.entries) {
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

/// The version numbers the start markers in [html] name, changed or not, as the
/// digits stand there: a marker is text anyone can edit.
List<String> markedBlockVersions(String html) => [
      for (final m in _startMark.allMatches(html)) RegExp(r'\d+').firstMatch(m[0]!)![0]!,
    ];

/// The version of a block in [html] that is newer than any this moocp knows;
/// null if there is none. A number too large to read counts as a changed block.
int? newerBlockVersion(String html) {
  for (final digits in markedBlockVersions(html)) {
    final version = int.tryParse(digits);
    if (version != null && version > currentSubmissionBlockVersion) return version;
  }
  return null;
}

/// Replacing a newer block would turn it back into an older one.
void _refuseNewer(String html) {
  if (newerBlockVersion(html) case final version?) {
    throw MoodleFehler('Der Abgabebaustein in der Beschreibung hat Version $version und ist neuer als diese '
        'moocp-Version. Nichts geändert; moocp aktualisieren.');
  }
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
  _refuseNewer(html);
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
  _refuseNewer(html);
  if (_startMark.hasMatch(html) || html.contains(_endMark)) {
    throw MoodleFehler('In der Beschreibung steht schon ein Abgabebaustein. Nichts geändert; mit aktion „tauschen“ '
        'kommt die aktuelle Version hinein.');
  }
  return '${html.trimRight()}\n$_currentBlock';
}

// The three messages an element may send, in exactly the wording of the
// documented contract (docs/plugins/abgabe-aus-elementen.md). State and flag are
// plain names, so that nothing else can stand in the message.
const String _prefix = r'(?<![\w$.])(?:window\s*\.\s*)?';
const String _post = '$_prefix'
    r'parent\s*\.\s*postMessage\s*\(\s*\{\s*moocpSubmission\s*:\s*1\s*,\s*type\s*:\s*';
const String _target = r'''\s*\}\s*,\s*(?:'\*'|"\*")\s*\)''';
const String _register = '$_post(?:\'register\'|"register")$_target';
const String _submit = '$_post(?:\'submit\'|"submit")'
    r'\s*,\s*state(?:\s*:\s*[A-Za-z_$][\w$]*)?'
    '$_target';

const String _changes = '$_post(?:\'changes\'|"changes")'
    r'\s*,\s*open(?:\s*:\s*[A-Za-z_$][\w$]*)?'
    '$_target';

/// [code] without the messages of the submission channel.
String withoutSubmissionMessages(String code, {required ElementMuster muster}) => code
    .replaceAll(muster(_register, true, false, false), 'void 0')
    .replaceAll(muster(_submit, true, false, false), 'void 0')
    .replaceAll(muster(_changes, true, false, false), 'void 0');

// Counting is wider than allowing: `self.parent` and the like reach the block as
// well, so they count as an element that hands in.
final RegExp _registers = RegExp(_register.replaceFirst(_prefix, r'(?<![\w$])'));

/// Whether the element file [text] uses the submission channel.
bool usesSubmissionChannel(String text) => _registers.hasMatch(ohneKopf(text));

/// What the block needs of the assignment, by the field names of Moodle's
/// `mod_assign_mod_form`.
class _Requirement {
  const _Requirement(this.field, this.on, this.reason, [this.change = '']);

  final String field;

  /// What setting it changes, for the report and the code warning.
  final String change;

  /// The needed state: switched on or off.
  final bool on;

  /// Why, for the teacher.
  final String reason;

  /// Whether [fields] meet it. A field that is not sent counts as off, as in PHP.
  bool metBy(Felder fields) => !const {null, '', '0'}.contains(wertIn(fields, field)) == on;
}

const _requirements = [
  _Requirement('submissiondrafts', true,
      '„Abgabetaste muss gedrückt werden“ (submissiondrafts) muss an sein, sonst wäre Speichern schon die endgültige Abgabe', 'Abgabetaste muss gedrückt werden: Ja'),
  _Requirement('assignsubmission_onlinetext_enabled', true,
      '„Texteingabe online“ (assignsubmission_onlinetext_enabled) muss an sein, dort steht der Stand', 'Texteingabe online: Ja'),
  _Requirement('assignsubmission_onlinetext_wordlimit_enabled', false,
      'die Wortgrenze (assignsubmission_onlinetext_wordlimit_enabled) muss aus sein', 'Wortgrenze: Nein'),
  _Requirement('alwaysshowdescription', true,
      '„Beschreibung immer anzeigen“ (alwaysshowdescription) muss an sein, sonst fehlt das Element vor dem Abgabebeginn', 'Beschreibung immer anzeigen: Ja'),
  _Requirement('timelimit[enabled]', false,
      'die Zeitbegrenzung (timelimit) muss aus sein, sonst zeigt Moodle vor dem Formular erst einen Startknopf', 'Zeitbegrenzung: Nein'),
];

/// Fields Moodle freezes once there are submissions or grades. The form then
/// shows the value as text and sends it in a hidden field.
const _freezable = {'submissiondrafts'};

/// The documentation link of Moodle's own edit page of an assignment, footer of
/// Boost and its children: `<docroot>/<branch>/<language>/mod/assign/mod`
/// (get_docs_url, pagetype of course/modedit.php). The path is that of the page
/// itself, so that no link in a text is taken for it.
final RegExp _docsLink = RegExp(r'/(\d)(\d{1,2})/[a-z0-9_]+/mod/assign/mod(?:[?#]|$)');
final RegExp _theme = RegExp(r'M\.cfg\s*=\s*\{[^\n]*?"theme"\s*:\s*"([A-Za-z0-9_]+)"');

/// The Moodle branch and the theme that the edit page of an assignment [html]
/// shows; null where it does not say. The theme is in `M.cfg` of every page. The
/// branch is nowhere in `M.cfg` or in a service a browser session may call; only
/// the documentation link names it, which Moodle leaves out for accounts
/// without that right, without a documentation address and in themes without it.
({String? branch, String? theme}) instanceOfEditPage(String html) {
  String? branch;
  for (final a in html_parser.parse(html).querySelectorAll('a[href]')) {
    final m = _docsLink.firstMatch(a.attributes['href']!);
    if (m != null) {
      branch = '${m[1]}.${int.parse(m[2]!)}';
      break;
    }
  }
  return (branch: branch, theme: _theme.firstMatch(html)?[1]);
}

/// What the answer says if the block [version] was not tested on [instance];
/// null if it was. Without a readable branch the themes alone are compared, and
/// the note says so either way.
String? submissionBlockInstanceNote(
  int version,
  ({String? branch, String? theme}) instance, {
  Map<int, List<TestedInstance>> tested = submissionBlockTestedWith,
}) {
  final (:branch, :theme) = instance;
  final entries = tested[version] ?? const [];
  final themeText = theme == null ? 'Theme nicht lesbar' : 'Theme „$theme“';
  final untested = 'Der Abgabebaustein Version $version ist auf diesem Moodle '
      '(${branch == null ? 'Version nicht lesbar' : 'Moodle $branch'}, $themeText)';
  if (branch != null) {
    return entries.any((e) => e.branch == branch && e.theme == theme)
        ? null
        : '$untested nicht geprüft, bitte einmal mit einem Testkonto abgeben.';
  }
  return entries.any((e) => e.theme == theme)
      ? 'Die Moodle-Version ließ sich hier nicht lesen; verglichen ist nur das Theme „$theme“, mit dem Version $version '
          'erprobt ist.'
      : '$untested nicht geprüft, bitte einmal mit einem Testkonto abgeben. Verglichen ist nur das Theme.';
}

/// What an assignment needs changed for the block.
typedef BlockSettings = ({
  /// The settings to write, as `aendern` takes them.
  Map<String, Object?> changes,

  /// Requirements that are not met and cannot be set, as sentences.
  List<String> refusals,

  /// What [changes] sets, in the words of the edit form.
  List<String> planned,
});

/// Compares the settings in the edit form [form] of an assignment with what the
/// block needs.
BlockSettings submissionBlockSettings(dom.Element form) {
  final fields = formularFelder(form);
  final changes = <String, Object?>{};
  final refusals = <String>[];
  final toSet = <_Requirement>[];
  for (final r in _requirements) {
    if (r.metBy(fields)) continue;
    final setting = settingOfControl(form, r.field, _valueFor(form, r));
    if (setting == null) {
      refusals.add(_reason(form, r));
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
  return (changes: changes, refusals: refusals, planned: [for (final r in toSet) r.change]);
}

/// What the teacher is told if the assignment is handed in by groups: The block
/// takes it, but with several members at work one state overwrites the other.
const String teamSubmissionNote =
    'Hinweis: Die Gruppenabgabe (teamsubmission) ist an. Arbeiten mehrere einer Gruppe gleichzeitig, gilt der zuletzt '
    'gespeicherte Stand.';

/// Whether the assignment with the form [fields] is handed in by groups.
bool handsInAsTeam(Felder fields) => const _Requirement('teamsubmission', true, '').metBy(fields);

/// Why [r] is not met, with the cause if Moodle has frozen the setting in [form].
String _reason(dom.Element form, _Requirement r) {
  final frozen = _freezable.contains(r.field) &&
      form.querySelectorAll('input').any((e) => e.attributes['name'] == r.field && e.attributes['type'] == 'hidden') &&
      !form.querySelectorAll('select').any((e) => e.attributes['name'] == r.field);
  return frozen ? '${r.reason}; festgeschrieben, weil schon Abgaben oder Bewertungen vorliegen' : r.reason;
}

/// The elements in [html] that use the submission channel: the markup of each
/// frame and the file it shows.
Map<String, String> _handingIn(String html, String? Function(String file) read) => {
      for (final r in elementRahmen(html))
        if (r.abgeschottet && usesSubmissionChannel(read(r.datei) ?? '')) r.markup: r.datei,
    };

/// A name from a page as the teacher reads it in the code warning: one line of
/// text, not longer than a title needs to be. Its quotation marks become single
/// ones, so that it cannot end the quotation it stands in and go on as if moocp
/// were speaking.
String shownName(String name) => kurz(
    plainLine(name).replaceAll('„', '‚').replaceAll(RegExp('[“”‟]'), '‘').replaceAll('"', "'"), 80);

/// What the teacher calls the element of [html] that hands in: the title of its
/// frame, without one the name of its file. Only for a description that
/// [submissionElementRefusal] accepts, so that there is exactly one.
String submissionElementName(String html, String? Function(String file) read) {
  final MapEntry(key: markup, value: file) = _handingIn(html, read).entries.single;
  final title = shownName(html_parser.parseFragment(markup).querySelector('iframe')?.attributes['title'] ?? '');
  return title.isEmpty ? shownName(file) : title;
}

/// What an answer about an assignment says if its description [html] holds an
/// element that hands in but no block; null otherwise.
String? missingSubmissionBlockNote(String html, String? Function(String file) read) =>
    carriesSubmissionBlock(html) || _handingIn(html, read).isEmpty
        ? null
        : 'Hinweis: In der Beschreibung steht ein Element, das seinen Stand abgeben kann, aber kein Abgabebaustein; '
            '„Abgeben“ erscheint darin nicht. abgabebaustein_setzen (aktion einfuegen) fügt ihn ein, wenn die Lehrkraft '
            'das Abgeben aus dem Element will.';

/// Exactly one element of the description [html] may hand in: with none the
/// block has nobody to talk to, with several it exchanges nothing. [read] gives
/// the text of an element file, null if it is not there. Null if it fits.
String? submissionElementRefusal(String html, String? Function(String file) read) {
  final files = _handingIn(html, read).values;
  return switch (files.length) {
    1 => null,
    0 => 'in der Beschreibung steht kein Element, das seinen Stand an den Abgabebaustein gibt (Skill moodle: '
        'references/elemente.md, „Abgeben in der Aufgabe“)',
    final n => 'in der Beschreibung stehen $n Elemente, die abgeben (${files.join(', ')}); erlaubt ist eins je Aufgabe',
  };
}

/// Whether [html] carries a submission block, whichever version, changed or not.
bool carriesSubmissionBlock(String html) => _startMark.hasMatch(html);

/// What [fields] of the edit form [form] do not give the block, as sentences.
List<String> unmetSubmissionBlockSettings(dom.Element form, Felder fields) => [
      for (final r in _requirements)
        if (!r.metBy(fields)) _reason(form, r),
    ];

/// The rule for every write to an assignment whose description [html] carries a
/// block: [fields], as they would be sent from [form], meet what it needs, and
/// one element hands in. Throws [MoodleFehler] with the reasons. Does nothing for
/// a description without a block.
void checkSubmissionBlockSetup(
  dom.Element form,
  Felder fields,
  String html,
  String? Function(String file) read,
) {
  if (!carriesSubmissionBlock(html)) return;
  final reasons = [
    ...unmetSubmissionBlockSettings(form, fields),
    ?submissionElementRefusal(html, read),
  ];
  if (reasons.isEmpty) return;
  throw MoodleFehler('In der Beschreibung steht der Abgabebaustein, und dazu passt die Aufgabe so nicht:\n'
      '${reasons.map((r) => '  - $r.').join('\n')}\n'
      'Nichts geschrieben. Die Einstellungen im selben Aufruf mitgeben oder, wenn die Lehrkraft das Abgeben aus dem '
      'Element nicht mehr will, den Abgabebaustein aus der Beschreibung nehmen.');
}

String _valueFor(dom.Element form, _Requirement r) {
  final isSelect = form.querySelectorAll('select').any((e) => e.attributes['name'] == r.field);
  return isSelect ? (r.on ? '1' : '0') : (r.on ? 'ja' : 'nein');
}
