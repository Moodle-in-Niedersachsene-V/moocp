// What an instance does not offer although the app supports it (E47), and how
// the app finds that out after the login. Only what is certain counts as
// missing; every doubt (no answer, no course with editing rights, an unclear
// page) leaves things visible.

import 'package:html/parser.dart' as html_parser;

import 'course_badge_pages.dart';
import 'formular_schreiben.dart' show typName;
import 'kurs.dart';
import 'moodle_zugang.dart';

/// The exclusion list of one instance profile.
class InstanceOffer {
  const InstanceOffer({this.missingModules = const {}, this.badgesOff = false, this.completionOff = false});

  /// Nothing is known to be missing: everything stays visible.
  static const unknown = InstanceOffer();

  /// Activities (Moodle module names) the instance does not offer.
  final Set<String> missingModules;

  /// Course badges are switched off.
  final bool badgesOff;

  /// Completion tracking is switched off on the site.
  final bool completionOff;

  bool get isEmpty => missingModules.isEmpty && !badgesOff && !completionOff;

  bool sameAs(InstanceOffer other) =>
      badgesOff == other.badgesOff &&
      completionOff == other.completionOff &&
      missingModules.length == other.missingModules.length &&
      missingModules.containsAll(other.missingModules);

  /// The tools that exist only for something missing.
  Set<String> get hiddenTools => {
        for (final MapEntry(:key, :value) in _toolsByModule.entries)
          if (missingModules.contains(key)) ...value,
        if (badgesOff) ..._badgeTools,
        if (completionOff) ..._courseBlockTools,
      };

  /// The exclusion list as `kurs_uebersicht` and `status` give it to the AI,
  /// or null if nothing is missing.
  String? get note {
    if (isEmpty) return null;
    final names = [
      ...[for (final m in missingModules) '${typName(m)} ($m)']..sort(),
      if (badgesOff) 'Kursbadges',
      if (completionOff) 'Aktivitäts- und Kursabschluss',
    ];
    return 'Auf dieser Instanz nicht verfügbar: ${names.join(', ')}. Nie vorschlagen und nicht von dir aus '
        'erwähnen. Fragt die Lehrkraft ausdrücklich danach: Das gibt es in Moodle, diese Instanz bietet es '
        'nicht an.';
  }
}

const _toolsByModule = {
  'assign': ['abgabebaustein_setzen'],
  'learningmap': ['lernlandkarte_zielkontext', 'lernlandkarte_verknuepfungen_setzen'],
  'board': ['board_lesen', 'board_aendern'],
  'kanban': ['kanban_lesen', 'kanban_aendern'],
  'checklist': ['fortschrittsliste_lesen', 'fortschrittsliste_aendern'],
  'questionnaire': ['befragung_lesen', 'befragung_aendern'],
  'book': [
    'buch_lesen',
    'buch_ordnen',
    'buchkapitel_anlegen',
    'buchkapitel_loeschen',
    'buchkapitel_verschieben',
    'buchkapitel_sichtbarkeit_setzen',
  ],
  'wiki': ['wiki_lesen', 'wikiseite_schreiben', 'wikiseite_loeschen'],
  'forum': ['forum_thema_anlegen', 'forum_antworten'],
  'quiz': [
    'test_lesen',
    'test_aendern',
    'test_ueberschreibungen_lesen',
    'test_ueberschreibung_setzen',
    'test_ueberschreibung_loeschen',
  ],
};

/// The only block so far shows completion progress.
const _courseBlockTools = ['kursblock_lesen', 'kursblock_setzen', 'kursblock_entfernen'];

const _badgeTools = [
  'kursbadges_lesen',
  'kursbadge_anlegen',
  'kursbadge_aendern',
  'kursbadge_kopieren',
  'kursbadge_schalten',
  'kursbadge_extras_aendern',
  'kursbadge_archivieren',
  'kursbadge_loeschen',
];

/// Activities that Moodle never lists in its activity chooser, although the
/// instance has them: mod_subsection adds no item, mod_qbank cannot be shown on
/// a course page. They are never judged.
const neverInChooser = {'subsection', 'qbank'};

/// The activities whose absence can be judged.
Set<String> get _judgeable => {
      ...MoodleZugang.anlegbareModule,
      ...MoodleZugang.optionsModule.keys,
      ...MoodleZugang.nurGruppenModule,
      'forum',
    }.difference(neverInChooser);

/// How many own courses the app asks at most, and how many courses with
/// editing rights are enough.
const _coursesAsked = 8;
const _coursesNeeded = 3;

/// Finds out what the instance of [moodle] does not offer. Never throws.
///
/// An activity is missing only if at least two courses with editing rights
/// were answered and none of them offers it: in one course it may be missing
/// for a role or the course format alone.
///
/// [failed] gets the error that left everything unknown.
///
/// The two course pages make Moodle note the course as visited, so they are
/// read in a course visited last where possible.
Future<InstanceOffer> probeInstanceOffer(MoodleZugang moodle, {void Function(Object error)? failed}) async {
  try {
    final courses = <int>[];
    final offered = <String>{};
    for (final course in (await meineKurse(moodle, probe: true)).where((c) => c.id > 1).take(_coursesAsked)) {
      final modules = await _chooserModules(moodle, course.id);
      if (modules == null) continue;
      courses.add(course.id);
      offered.addAll(modules);
      if (courses.length == _coursesNeeded) break;
    }
    if (courses.isEmpty) return InstanceOffer.unknown;
    final pages = await _pageCourses(moodle, courses);
    return InstanceOffer(
      missingModules: courses.length < 2 ? const {} : _judgeable.difference(offered),
      badgesOff: await _badgesOff(moodle, pages.first),
      completionOff: await _completionOff(moodle, pages),
    );
  } on Object catch (e) {
    failed?.call(e);
    return InstanceOffer.unknown;
  }
}

/// [courses], led by the course visited last in which the account may manage
/// activities, if there is one.
Future<List<int>> _pageCourses(MoodleZugang moodle, List<int> courses) async {
  try {
    for (final course in await zuletztBesucht(moodle, anzahl: _coursesAsked, probe: true)) {
      if (courses.contains(course.id) || await _chooserModules(moodle, course.id) != null) {
        return [course.id, ...courses.where((c) => c != course.id)];
      }
    }
  } on MoodleFehler {
    // Without the list, any own course with editing rights does.
  }
  return courses;
}

/// The activities the chooser of [course] offers this account; null if it gives
/// no usable answer (no right to manage activities there: an empty list).
Future<Set<String>?> _chooserModules(MoodleZugang moodle, int course) async {
  try {
    final answer = await moodle.contentItems(course);
    final items = answer is Map ? answer['content_items'] : null;
    if (items is! List || items.isEmpty) return null;
    final modules = <String>{};
    for (final item in items) {
      final component = item is Map ? item['componentname'] : null;
      if (component is! String || !component.startsWith('mod_')) return null;
      modules.add(component.substring(4));
    }
    return modules;
  } on MoodleFehler {
    return null;
  }
}

/// Whether Moodle says that badges, or course badges, are switched off. A
/// missing right or any other refusal is not that.
Future<bool> _badgesOff(MoodleZugang moodle, int course) async {
  try {
    final page = await moodle.courseBadgeOverviewPage(course);
    final doc = html_parser.parse(page.text);
    if (doc.querySelector('[data-rel="fatalerror"], .errorbox, .errormessage') == null) return false;
    final codes = moodleErrorCodes(page.text);
    return codes.contains('badgesdisabled') || codes.contains('coursebadgesdisabled');
  } on MoodleFehler {
    return false;
  }
}

/// Whether completion tracking is off for the whole site: the course settings
/// form then holds `enablecompletion` as a hidden field instead of a choice.
/// The first of [courses] whose form the account may open decides.
Future<bool> _completionOff(MoodleZugang moodle, List<int> courses) async {
  for (final course in courses) {
    try {
      final doc = html_parser.parse((await moodle.probeRead(Uri.parse('/course/edit.php?id=$course'))).text);
      if (doc.querySelector('input[name="_qf__course_edit_form"]') == null) continue;
      if (doc.querySelector('select[name="enablecompletion"]') != null) return false;
      return doc.querySelector('input[type="hidden"][name="enablecompletion"]') != null;
    } on MoodleFehler {
      continue;
    }
  }
  return false;
}
