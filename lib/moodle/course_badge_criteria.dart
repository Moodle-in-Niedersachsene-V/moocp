// The criteria of a course badge (#585, #587): activity completion, manual
// award by role, course completion and other badges of the same course, and how
// they combine.
//
// The forms are badges/criteria_settings.php?type=1|2|4|7 and the choice "all
// or any" on badges/criteria.php (checked in the Moodle source,
// MOODLE_405_STABLE and MOODLE_501_STABLE; not measured on an instance). The
// app never opens award.php: awarding by hand stays in Moodle. Competencies
// (type 9) stay out.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'course_badge_pages.dart';
import 'formular.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'course_badge_client.dart';
import 'moodle_zugang.dart';

const activityType = 1, manualType = 2, courseType = 4, otherBadgesType = 7;

const _labels = {
  activityType: 'Aktivitätsabschluss',
  manualType: 'Vergabe von Hand',
  courseType: 'Kursabschluss',
  otherBadgesType: 'Andere Badges',
};

/// The name of the tool argument of each type.
const criterionArgumentNames = {
  activityType: 'aktivitaetsabschluss',
  courseType: 'kursabschluss',
  otherBadgesType: 'andere_badges',
  manualType: 'vergabe_von_hand',
};

String criterionLabel(int type) => _labels[type]!;

/// What the words of a criterion are put together from.
typedef CriterionNames = ({Map<int, KursAktivitaet> activities, Map<int, String> badges, Map<int, String> roles});

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _escaped(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String _plain(String html) => (html_parser.parseFragment(html).text ?? '').trim();

dom.Element? _checkbox(dom.Element form, String name) => form.querySelector('input[type="checkbox"][name="$name"]');

/// The ticked boxes `<prefix>_<n>` of a form.
List<int> _ticked(Felder fields, String prefix) => [
      for (final f in fields)
        if (RegExp('^${prefix}_(\\d+)\$').firstMatch(f.key) case final m? when f.value == m[1]) int.parse(m[1]!),
    ];

/// Ticks exactly [ids] among the boxes `<prefix>_<n>`; the hidden zeros stay,
/// as a browser sends them.
Felder _tick(Felder read, String prefix, Iterable<int> ids) {
  final box = RegExp('^${prefix}_\\d+\$');
  final fields = [
    for (final f in read)
      if (!box.hasMatch(f.key) || f.value == '0') f,
  ];
  for (final id in ids) {
    setze(fields, '${prefix}_$id', '$id');
  }
  return fields;
}

DateTime? _storedDate(Felder fields, String prefix) {
  if (wertIn(fields, '$prefix[enabled]') != '1') return null;
  final y = int.tryParse(wertIn(fields, '$prefix[year]') ?? '');
  final m = int.tryParse(wertIn(fields, '$prefix[month]') ?? '');
  final d = int.tryParse(wertIn(fields, '$prefix[day]') ?? '');
  return y != null && m != null && d != null ? DateTime(y, m, d) : null;
}

void _setDate(Felder fields, String prefix, DateTime d) {
  setze(fields, '$prefix[day]', '${d.day}');
  setze(fields, '$prefix[month]', '${d.month}');
  setze(fields, '$prefix[year]', '${d.year}');
  setze(fields, '$prefix[enabled]', '1');
}

/// One criterion, as wanted or as stored.
sealed class CriterionSpec {
  const CriterionSpec({this.all = true, this.description = ''});

  /// All of the chosen things, or any of them.
  final bool all;

  /// The text of the criterion: plain as wanted, HTML as stored.
  final String description;

  int get type;
  String get label => criterionLabel(type);

  /// This criterion with what its form offers. Throws [MoodleFehler] if Moodle
  /// does not offer what is wanted.
  CriterionSpec bind(dom.Element form);

  /// The fields of the form [read] with this criterion.
  Felder fields(Felder read) {
    final fields = _choices(read);
    if (description.isNotEmpty) setze(fields, 'description[text]', '<p>${_escaped(description)}</p>');
    setze(fields, 'submitbutton', 'Speichern');
    return fields;
  }

  Felder _choices(Felder read);

  /// How [stored], the fields of the stored criterion, differs.
  List<String> deviations(Felder stored) => [
        ..._choiceDeviations(stored),
        if (description.isNotEmpty && _plain(wertIn(stored, 'description[text]') ?? '') != description)
          'Beschreibung des Kriteriums „$label“ nicht wie verlangt',
      ];

  List<String> _choiceDeviations(Felder stored);

  /// The criterion in words, without its description.
  String words(CriterionNames names);

  /// What tells two criteria of one type apart, for the stale check.
  String get key;
}

class ActivityCriterion extends CriterionSpec {
  const ActivityCriterion(this.activities, {super.all, this.by, super.description});
  final List<int> activities;
  final DateTime? by;

  @override
  int get type => activityType;

  @override
  CriterionSpec bind(dom.Element form) {
    final missing = [
      for (final cmid in activities)
        if (_checkbox(form, 'module_$cmid') == null) cmid,
    ];
    if (missing.isNotEmpty) {
      throw MoodleFehler('Ohne Abschlussverfolgung ist cmid ${missing.join(', ')} kein mögliches Kriterium.');
    }
    return this;
  }

  @override
  Felder _choices(Felder read) {
    // A stored criterion carries its own dates: only the wanted ones remain.
    final fields = _tick([
      for (final f in read)
        if (!RegExp(r'^bydate_\d+\[enabled\]$').hasMatch(f.key)) f,
    ], 'module', activities);
    if (by case final d?) {
      for (final cmid in activities) {
        _setDate(fields, 'bydate_$cmid', d);
      }
    }
    setze(fields, 'agg', all ? '1' : '2');
    return fields;
  }

  @override
  List<String> _choiceDeviations(Felder stored) {
    final ticked = _ticked(stored, 'module').toSet();
    return [
      if (ticked.length != activities.length || !ticked.containsAll(activities))
        'Aktivitäten im Kriterium: ${ticked.join(', ')}',
      if (wertIn(stored, 'agg') != (all ? '1' : '2')) 'Verknüpfung der Aktivitäten nicht wie verlangt',
      for (final cmid in activities)
        if (_storedDate(stored, 'bydate_$cmid') != by) 'Frist bei cmid $cmid nicht wie verlangt',
    ];
  }

  @override
  String words(CriterionNames names) => 'Abschluss ${all ? 'aller' : 'einer'} von: '
      '${activities.map((id) => names.activities[id] == null ? 'cmid $id' : '„${names.activities[id]!.name}“').join(', ')}'
      '${by == null ? '' : ' bis ${_isoDate(by!)}'}';

  @override
  String get key => '${activities.join(',')} $all $by';
}

class CourseCompletionCriterion extends CriterionSpec {
  const CourseCompletionCriterion(this.course, {this.grade, this.by, super.description});
  final int course;
  final int? grade;
  final DateTime? by;

  @override
  int get type => courseType;

  @override
  CriterionSpec bind(dom.Element form) {
    if (form.querySelector('input[name="course_$course"]') == null) {
      throw MoodleFehler('Moodle bietet den Kursabschluss nicht an. Ist die Abschlussverfolgung im Kurs eingeschaltet?');
    }
    if (grade != null && form.querySelector('input[name="grade_$course"]') == null) {
      throw MoodleFehler('Moodle bietet beim Kursabschluss keine Mindestbewertung an.');
    }
    if (by != null && form.querySelector('[name="bydate_$course[enabled]"]') == null) {
      throw MoodleFehler('Moodle bietet beim Kursabschluss keine Frist an.');
    }
    return this;
  }

  @override
  Felder _choices(Felder read) {
    final fields = [
      for (final f in read)
        if (f.key != 'bydate_$course[enabled]') f,
    ];
    setze(fields, 'course_$course', '$course');
    setze(fields, 'grade_$course', '${grade ?? ''}');
    if (by case final d?) _setDate(fields, 'bydate_$course', d);
    return fields;
  }

  @override
  List<String> _choiceDeviations(Felder stored) => [
        if (wertIn(stored, 'course_$course') != '$course') 'Kurs im Kriterium nicht wie verlangt',
        if (int.tryParse(wertIn(stored, 'grade_$course') ?? '') != grade) 'Mindestbewertung nicht wie verlangt',
        if (_storedDate(stored, 'bydate_$course') != by) 'Frist des Kursabschlusses nicht wie verlangt',
      ];

  @override
  String words(CriterionNames names) => 'Abschluss dieses Kurses'
      '${grade == null ? '' : ' mit Mindestbewertung $grade'}'
      '${by == null ? '' : ' bis ${_isoDate(by!)}'}';

  @override
  String get key => '$grade $by';
}

class OtherBadgesCriterion extends CriterionSpec {
  const OtherBadgesCriterion(this.badges, {super.all, super.description});
  final List<int> badges;

  @override
  int get type => otherBadgesType;

  static Set<int> _offered(dom.Element form) => {
        for (final o in form.querySelectorAll('select[name="badge_badges[]"] option'))
          ?int.tryParse(o.attributes['value'] ?? ''),
      };

  @override
  CriterionSpec bind(dom.Element form) {
    final offered = _offered(form);
    final missing = [
      for (final id in badges)
        if (!offered.contains(id)) id,
    ];
    if (missing.isNotEmpty) {
      throw MoodleFehler('Moodle bietet Badge ${missing.join(', ')} nicht als Kriterium an; nur eingeschaltete '
          'Badges stehen zur Wahl.');
    }
    return this;
  }

  @override
  Felder _choices(Felder read) {
    final fields = [
      for (final f in read)
        if (f.key != 'badge_badges[]') f,
      for (final id in badges) MapEntry('badge_badges[]', '$id'),
    ];
    setze(fields, 'agg', all ? '1' : '2');
    return fields;
  }

  static List<int> _selected(Felder fields) => [
        for (final f in fields)
          if (f.key == 'badge_badges[]') ?int.tryParse(f.value),
      ];

  @override
  List<String> _choiceDeviations(Felder stored) {
    final selected = _selected(stored).toSet();
    return [
      if (selected.length != badges.length || !selected.containsAll(badges)) 'Badges im Kriterium: ${selected.join(', ')}',
      if (wertIn(stored, 'agg') != (all ? '1' : '2')) 'Verknüpfung der anderen Badges nicht wie verlangt',
    ];
  }

  @override
  String words(CriterionNames names) => '${all ? 'alle' : 'einer'} der Badges: '
      '${badges.map((id) => names.badges[id] == null ? 'Badge $id' : '„${names.badges[id]}“').join(', ')}';

  @override
  String get key => '${badges.join(',')} $all';
}

class ManualCriterion extends CriterionSpec {
  const ManualCriterion(this.roles, {super.all, super.description});

  /// Role numbers, or names as given before [bind].
  final List<Object> roles;

  @override
  int get type => manualType;

  @override
  CriterionSpec bind(dom.Element form) {
    final offered = offeredRoles(form);
    final list = offered.entries.map((e) => '${e.key} „${e.value}“').join(', ');
    final ids = <int>{};
    for (final role in roles) {
      final id = role is int
          ? (offered.containsKey(role) ? role : null)
          : offered.entries.where((e) => e.value.toLowerCase() == '$role'.toLowerCase()).firstOrNull?.key;
      if (id == null) {
        throw MoodleFehler('Die Rolle $role bietet Moodle für die Vergabe von Hand nicht an. '
            '${offered.isEmpty ? 'Es steht keine Rolle zur Wahl.' : 'Zur Wahl stehen: $list.'}');
      }
      ids.add(id);
    }
    return ManualCriterion([...ids], all: all, description: description);
  }

  @override
  Felder _choices(Felder read) {
    final fields = _tick(read, 'role', roles.cast<int>());
    setze(fields, 'agg', all ? '1' : '2');
    return fields;
  }

  @override
  List<String> _choiceDeviations(Felder stored) {
    final ticked = _ticked(stored, 'role').toSet();
    return [
      if (ticked.length != roles.length || !ticked.containsAll(roles)) 'Rollen im Kriterium: ${ticked.join(', ')}',
      if (wertIn(stored, 'agg') != (all ? '1' : '2')) 'Verknüpfung der Rollen nicht wie verlangt',
    ];
  }

  @override
  String words(CriterionNames names) => 'Vergabe durch ${all ? 'alle' : 'eine'} der Rollen: '
      '${roles.map((r) => r is int && names.roles[r] != null ? '„${names.roles[r]}“' : 'Rolle $r').join(', ')}';

  @override
  String get key => '${roles.join(',')} $all';
}

/// The roles the form of the manual criterion offers: number and name.
Map<int, String> offeredRoles(dom.Element form) {
  final roles = <int, String>{};
  for (final box in form.querySelectorAll('input[type="checkbox"][name^="role_"]')) {
    final id = int.tryParse(box.attributes['name']!.substring(5));
    if (id == null) continue;
    final label = box.parent?.localName == 'label'
        ? box.parent
        : form.querySelector('label[for="${box.attributes['id']}"]');
    final name = (label?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    roles[id] = name.isEmpty ? 'Rolle $id' : name;
  }
  return roles;
}

/// The stored criterion of [type], from the fields of its form. [course] is the
/// course of the badge.
CriterionSpec storedCriterion(int type, int course, Felder fields) {
  final all = wertIn(fields, 'agg') == '1';
  final description = wertIn(fields, 'description[text]') ?? '';
  switch (type) {
    case activityType:
      final activities = _ticked(fields, 'module');
      final dates = [for (final id in activities) ?_storedDate(fields, 'bydate_$id')];
      return ActivityCriterion(activities, all: all, by: dates.lastOrNull, description: description);
    case courseType:
      return CourseCompletionCriterion(course,
          grade: int.tryParse(wertIn(fields, 'grade_$course') ?? ''),
          by: _storedDate(fields, 'bydate_$course'),
          description: description);
    case otherBadgesType:
      return OtherBadgesCriterion(OtherBadgesCriterion._selected(fields), all: all, description: description);
    case manualType:
      return ManualCriterion(_ticked(fields, 'role'), all: all, description: description);
  }
  throw ArgumentError.value(type, 'type');
}

// ---------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------

/// The arguments of the four criteria and of the overall method.
typedef CriteriaArguments = ({List<CriterionSpec> criteria, bool? overallAll});

Map<String, Object?> _object(Object? raw, String what) {
  if (raw is! Map) throw MoodleFehler('$what muss ein Objekt sein.');
  return raw.cast<String, Object?>();
}

bool _method(Object? raw, String what) {
  final method = raw ?? 'alle';
  if (method != 'alle' && method != 'eines') throw MoodleFehler('$what ist alle oder eines.');
  return method == 'alle';
}

List<int> _numbers(Object? raw, String what) {
  if (raw is! List || raw.isEmpty || raw.any((c) => c is! num || c != c.toInt() || c < 1)) {
    throw MoodleFehler('$what (mindestens eine).');
  }
  return {for (final c in raw) (c as num).toInt()}.toList();
}

/// Reads the criteria from the arguments [a] of a badge of [course]. [date]
/// reads a date argument.
CriteriaArguments criteriaArguments(Map<String, Object?> a, String what,
    {required int course, required DateTime Function(Object?, String) date}) {
  final criteria = <CriterionSpec>[];
  for (final MapEntry(key: type, value: name) in criterionArgumentNames.entries) {
    if (a[name] == null) continue;
    final o = _object(a[name], '$what, $name');
    final description = '${o['beschreibung'] ?? ''}'.trim();
    final by = o['frist'] == null ? null : date(o['frist'], '$what, $name.frist');
    bool all() => _method(o['verknuepfung'], '$what: verknuepfung');
    switch (type) {
      case activityType:
        final activities = _numbers(o['aktivitaeten'], '$what: $name.aktivitaeten ist eine Liste von cmids');
        criteria.add(ActivityCriterion(activities, all: all(), by: by, description: description));
      case courseType:
        final grade = o['mindestbewertung'];
        if (grade != null && (grade is! num || grade != grade.toInt() || grade < 1)) {
          throw MoodleFehler('$what: $name.mindestbewertung ist eine ganze Zahl ab 1.');
        }
        criteria.add(CourseCompletionCriterion(course,
            grade: (grade as num?)?.toInt(), by: by, description: description));
      case otherBadgesType:
        final badges = _numbers(o['badges'], '$what: $name.badges ist eine Liste von Badge-Nummern');
        criteria.add(OtherBadgesCriterion(badges, all: all(), description: description));
      case manualType:
        final roles = o['rollen'];
        if (roles is! List ||
            roles.isEmpty ||
            roles.any((r) => !(r is String && r.trim().isNotEmpty) && !(r is num && r == r.toInt() && r > 0))) {
          throw MoodleFehler('$what: $name.rollen ist eine Liste von Rollennamen oder Rollennummern (mindestens eine).');
        }
        criteria.add(ManualCriterion(
            [for (final r in roles) r is num ? r.toInt() : int.tryParse((r as String).trim()) ?? r.trim()],
            all: all(), description: description));
    }
  }
  return (
    criteria: criteria,
    overallAll: a['gesamt_verknuepfung'] == null
        ? null
        : _method(a['gesamt_verknuepfung'], '$what: gesamt_verknuepfung'),
  );
}

/// Refuses badges the criterion "other badges" cannot name: only switched-on
/// badges of the same course, never the badge itself ([self]).
void checkOtherBadges(Iterable<CriterionSpec> criteria, List<CourseBadge> courseBadges, {int? self}) {
  for (final c in criteria.whereType<OtherBadgesCriterion>()) {
    final byId = {for (final b in courseBadges) b.id: b};
    final unknown = [
      for (final id in c.badges)
        if (!byId.containsKey(id)) id,
    ];
    if (unknown.isNotEmpty) {
      throw MoodleFehler('Kein Badge dieses Kurses: ${unknown.join(', ')}. kursbadges_lesen nennt die Badges des '
          'Kurses. Nichts geschrieben.');
    }
    if (self != null && c.badges.contains(self)) {
      throw MoodleFehler('Ein Badge kann nicht sich selbst als Kriterium haben. Nichts geschrieben.');
    }
    final off = [
      for (final id in c.badges)
        if (!byId[id]!.active) id,
    ];
    if (off.isNotEmpty) {
      throw MoodleFehler('Moodle nimmt nur eingeschaltete Badges als Kriterium; ausgeschaltet: ${off.join(', ')}. '
          'Nichts geschrieben.');
    }
  }
}

// ---------------------------------------------------------------------------
// The forms
// ---------------------------------------------------------------------------

const criterionFormMarker = '_qf__edit_criteria_form';

dom.Element criterionForm(String html, int type) =>
    html_parser
        .parse(html)
        .querySelectorAll('form')
        .where((f) => f.querySelector('input[name="$criterionFormMarker"]') != null)
        .firstOrNull ??
    (throw MoodleFehler('Moodle zeigt kein Formular für das Kriterium ${criterionLabel(type)}.'
        '${type == activityType || type == courseType ? ' Ist die Abschlussverfolgung im Kurs eingeschaltet?' : ''}'));

/// The stored criterion of [type] of [badge] and the fields of its form.
Future<({CriterionSpec criterion, Felder fields, Map<int, String> roles})> readStoredCriterion(
    MoodleZugang moodle, CourseBadge badge, int type) async {
  final page = await CourseBadgeClient(moodle).criterionForm(badge, type, stored: true);
  final form = criterionForm(page.text, type);
  final fields = formularFelder(form);
  return (
    criterion: storedCriterion(type, badge.course, fields),
    fields: fields,
    roles: type == manualType ? offeredRoles(form) : const <int, String>{},
  );
}

/// How the stored criteria of [badge] differ from [wanted] and [overallAll].
Future<List<String>> criteriaDeviations(
    MoodleZugang moodle, CourseBadge badge, List<CriterionSpec> wanted, bool? overallAll) async {
  if (wanted.isEmpty && overallAll == null) return const [];
  final page = await CourseBadgeClient(moodle).criteria(badge);
  final types = storedCriterionTypes(page.text);
  return [
    for (final c in wanted)
      if (!types.contains(c.type))
        'Kriterium ${c.label} fehlt'
      else
        ...c.deviations((await readStoredCriterion(moodle, badge, c.type)).fields),
    if (overallAll != null && overallAggregation(page.text) != overallAll) 'Gesamt-Verknüpfung nicht wie verlangt',
  ];
}

/// The sending of the already bound [fields] of a criterion.
Future<void> Function() sendCriterion(
  MoodleZugang moodle,
  CourseBadge badge,
  int type,
  Felder fields, {
  required bool stored,
  required List<CourseBadge> others,
  required Never Function(Antwort) refused,
}) =>
    () async {
      final response = await CourseBadgeClient(moodle).saveCriterion(badge, type, fields, stored: stored, others: others);
      final target = moodle.umleitungsziel(response);
      if (target != null && target.path.endsWith('/badges/criteria.php')) return;
      refused(response);
    };

/// Reads the criteria page of [badge] and returns the setting of the overall
/// method.
Future<Future<void> Function()> prepareOverall(MoodleZugang moodle, CourseBadge badge, bool all) async {
  final page = await CourseBadgeClient(moodle).criteria(badge);
  if (overallAggregation(page.text) == null) {
    throw MoodleFehler('Moodle bietet die Gesamt-Verknüpfung nicht an: Dafür braucht der Badge mindestens zwei '
        'Kriterien.');
  }
  final sesskey = await moodle.sesskey();
  return () async {
    final response = await CourseBadgeClient(moodle).setAggregation(badge, sesskey, all: all);
    if (response.status == 200) return;
    if (response.status == 403) {
      throw FormularAbgelehnt('Moodle hat das Ändern der Gesamt-Verknüpfung nicht erlaubt (HTTP 403).');
    }
    throw MoodleFehler('Moodle antwortete bei der Gesamt-Verknüpfung mit HTTP ${response.status}. Der Schreibausgang '
        'ist unklar.');
  };
}

String overallWords(bool all) => all ? 'alle Kriterien' : 'eines der Kriterien';
