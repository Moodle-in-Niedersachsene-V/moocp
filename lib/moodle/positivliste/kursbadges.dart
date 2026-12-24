// Positivliste, Bereich Kursbadges (E3, ADR 0048): die Regeln und was sie über
// Kurs und Badge hinaus prüfen. Sie gelten nur für den Aufrufer für Kursbadges
// (`CourseBadge` in ../moodle_zugang.dart), nie für Plugins.
import 'dart:convert';

import '../sperrliste.dart' show BadgeRemoval, BadgeRemovalAction, courseBadgeCriterionTypes;
import 'erlaubt.dart';

/// Switching course badges on and off (#589). Not in `MoodleZugang.dienste`: only the
/// caller for course badges may call them, for one badge it found itself.
const badgeServices = {'core_badges_enable_badges', 'core_badges_disable_badges'};

/// Only for the caller for course badges: [kursbadgeErlaubt].
final List<Erlaubt> kursbadgeRegeln = List.unmodifiable([
  // ---- Course badges (#584, #585, ADR 0048), only for the caller for course
  // badges (../moodle_zugang.dart, `CourseBadge`).
  Erlaubt(
    'GET', r'^/badges/index\.php$', 'Kursbadges: Übersicht eines Kurses',
    parameter: (q) =>
        q.keys.every(const {'type', 'id', 'page'}.contains) &&
        q['type'] == '2' &&
        istNummer(q['id']) &&
        q['id'] != '1' &&
        (q['page'] == null || istNummer(q['page'])),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/edit\.php$', 'Kursbadge: Einstellungen und Benachrichtigung lesen',
    parameter: (q) => q.length == 2 && istNummer(q['id']) && const {'badge', 'message'}.contains(q['action']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/criteria\.php$', 'Kursbadge: Kriterien lesen',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/edit\.php$', 'Kursbadge: Formular für einen neuen Badge',
    parameter: (q) => q.length == 2 && _istKursnummer(q['courseid']) && q['action'] == 'new',
    nurKursbadge: true,
  ),
  Erlaubt(
    'POST', r'^/badges/edit\.php$', 'Kursbadge anlegen',
    parameter: (q) => q.isEmpty,
    formular: _newBadgeForm,
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/criteria_settings\.php$', 'Kursbadge: ein Kriterium lesen',
    parameter: (q) => _criterionQuery(q, courseBadgeCriterionTypes),
    nurKursbadge: true,
  ),
  // One rule per type: a form is only saved to the address of its own type.
  for (final type in courseBadgeCriterionTypes)
    Erlaubt(
      'POST', r'^/badges/criteria_settings\.php$', 'Kursbadge: ein Kriterium speichern',
      parameter: (q) => _criterionQuery(q, {type}),
      formular: (f) => _criterionForm(type, f),
      nurKursbadge: true,
    ),
  Erlaubt(
    'POST', r'^/badges/edit\.php$', 'Kursbadge ändern',
    parameter: (q) => q.isEmpty,
    formular: _editBadgeForm,
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/criteria_action\.php$', 'Kursbadge: ein Kriterium entfernen',
    parameter: (q) =>
        q.length == 5 &&
        istNummer(q['badgeid']) &&
        q['delete'] == '1' &&
        courseBadgeCriterionTypes.any((t) => q['type'] == '$t') &&
        q['confirm'] == '1' &&
        istGesetzt(q['sesskey']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/criteria\.php$', 'Kursbadge: Verknüpfung der Kriterien setzen',
    parameter: (q) =>
        q.length == 3 && istNummer(q['id']) && istGesetzt(q['sesskey']) && const {'1', '2'}.contains(q['update']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/action\.php$', 'Kursbadge kopieren',
    parameter: (q) => q.length == 3 && istNummer(q['id']) && q['copy'] == '1' && istGesetzt(q['sesskey']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'POST', r'^/lib/ajax/service\.php$', 'Kursbadge ein- oder ausschalten',
    parameter: (q) =>
        q.length == 2 && istGesetzt(q['sesskey']) && badgeServices.contains(q['info']),
    inhalt: (q, rumpf) => _badgeServiceTarget(q, rumpf) != null,
    nurKursbadge: true,
  ),
  // Archiving and deleting (#590): Moodle's overview answers a GET with
  // confirm=1 by doing it and redirecting back.
  for (final action in BadgeRemovalAction.values)
    Erlaubt(
      'GET', r'^/badges/index\.php$',
      action == BadgeRemovalAction.delete ? 'Kursbadge löschen' : 'Kursbadge archivieren',
      parameter: (q) =>
          q.length == 5 &&
          q['type'] == '2' &&
          _istKursnummer(q['id']) &&
          istNummer(q[action.name]) &&
          q['confirm'] == '1' &&
          istGesetzt(q['sesskey']),
      nurKursbadge: true,
    ),
  // ---- Extras of a course badge (#588): endorsement, alignments, related
  // badges. The number of the badge is checked by the caller.
  Erlaubt(
    'GET', r'^/badges/endorsement\.php$', 'Kursbadge: Empfehlung lesen',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'POST', r'^/badges/endorsement\.php$', 'Kursbadge: Empfehlung speichern',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_endorsement|endorsement_form)$')),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/alignment\.php$', 'Kursbadge: Ausrichtungen lesen',
    parameter: (q) =>
        istNummer(q['id']) &&
        (q.length == 1 ||
            q.length == 2 && q['action'] == 'add' ||
            q.length == 3 && q['action'] == 'edit' && istNummer(q['alignmentid'])),
    nurKursbadge: true,
  ),
  Erlaubt(
    'POST', r'^/badges/alignment\.php$', 'Kursbadge: Ausrichtung speichern',
    parameter: (q) =>
        q.length == 3 &&
        istNummer(q['id']) &&
        (q['action'] == 'add' && q['alignmentid'] == '0' || q['action'] == 'edit' && istNummer(q['alignmentid'])),
    formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_alignment|alignment_form)$')),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/alignment_action\.php$', 'Kursbadge: Ausrichtung entfernen',
    parameter: (q) =>
        q.length == 4 && istNummer(q['id']) && istNummer(q['alignmentid']) && q['action'] == 'remove' &&
        istGesetzt(q['sesskey']),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/related\.php$', 'Kursbadge: verwandte Badges lesen',
    parameter: (q) => istNummer(q['id']) && (q.length == 1 || q.length == 2 && q['action'] == 'add'),
    nurKursbadge: true,
  ),
  Erlaubt(
    'POST', r'^/badges/related\.php$', 'Kursbadge: verwandte Badges eintragen',
    parameter: (q) => q.length == 2 && istNummer(q['id']) && q['action'] == 'add',
    formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_related|edit_relatedbadge_form)$')),
    nurKursbadge: true,
  ),
  Erlaubt(
    'GET', r'^/badges/related_action\.php$', 'Kursbadge: verwandten Badge entfernen',
    parameter: (q) =>
        q.length == 4 && istNummer(q['badgeid']) && istNummer(q['relatedid']) && q['action'] == 'remove' &&
        istGesetzt(q['sesskey']),
    nurKursbadge: true,
  ),
]);

/// Whether a rule for course badges allows this request: the overview of a
/// course, a page of exactly [badge], the services that switch exactly [badge]
/// (with their JSON body [rumpf]) or the form for a new badge of exactly
/// [newBadgeCourse]. Only badges in [related] can be added to or removed from
/// the related badges of [badge].
bool kursbadgeErlaubt(String methode, Uri uri,
    {int? badge,
    int? course,
    Set<int> otherBadges = const {},
    int? newBadgeCourse,
    Set<int> related = const {},
    BadgeRemoval? removal,
    Felder? formular,
    String? rumpf}) {
  final q = uri.queryParameters;
  // The parameters exactly as sent: a repeated name would collapse in
  // queryParameters.
  if (uri.hasQuery && uri.query.split('&').length != q.length) return false;
  switch (uri.path) {
    case '/badges/index.php':
      // Archiving and deleting name exactly the badge and course the caller
      // was made for; anything else about them is refused.
      for (final action in BadgeRemovalAction.values) {
        if (q.containsKey(action.name) &&
            (badge == null ||
                removal?.action != action ||
                q[action.name] != '$badge' ||
                q['id'] != '${removal?.course}')) {
          return false;
        }
      }
    case '/lib/ajax/service.php':
      if (badge == null || rumpf == null || _badgeServiceTarget(q, rumpf) != badge) return false;
    case '/badges/criteria_settings.php' || '/badges/criteria_action.php':
      if (badge == null || q['badgeid'] != '$badge') return false;
      // A criterion names only the course of the badge and badges the app
      // found in that course (#587).
      for (final f in formular ?? const <MapEntry<String, String>>[]) {
        if (RegExp(r'^course_\d+$').hasMatch(f.key) && (f.key != 'course_$course' || f.value != '$course')) {
          return false;
        }
        if (f.key == 'badge_badges[]' && !otherBadges.any((id) => f.value == '$id')) return false;
      }
    case '/badges/related_action.php':
      if (badge == null || q['badgeid'] != '$badge' || !related.any((r) => q['relatedid'] == '$r')) return false;
    case '/badges/related.php' when formular != null:
      // Moodle adds a hidden field of the same name without brackets.
      final ids = [for (final f in formular) if (f.key == 'relatedbadgeids[]') f.value];
      if (badge == null || q['id'] != '$badge' || ids.isEmpty || ids.any((i) => !related.any((r) => i == '$r'))) {
        return false;
      }
      if (!_repeatsAddress(formular, q)) return false;
      if (formular.any((f) => f.key == 'relatedbadgeids' && f.value != '_qf__force_multiselect_submission')) {
        return false;
      }
    case '/badges/endorsement.php' || '/badges/alignment.php' when formular != null:
      if (badge == null || q['id'] != '$badge' || !_repeatsAddress(formular, q)) return false;
    case '/badges/edit.php' when newBadgeCourse != null:
      // The course is in the address or, when saving, in the form.
      final courses = formular == null ? [q['courseid']] : [for (final f in formular) if (f.key == 'courseid') f.value];
      if (courses.isEmpty || courses.any((c) => c != '$newBadgeCourse')) return false;
      // Never the form that saves an existing badge: action=new, no id.
      if (formular != null && !_newBadgeForm(formular)) return false;
    case '/badges/edit.php' when formular != null:
      // Saving an existing badge: the number is in the form, never in the
      // address (#586).
      final ids = [for (final f in formular) if (f.key == 'id') f.value];
      if (badge == null || uri.hasQuery || ids.isEmpty || ids.any((i) => i != '$badge')) return false;
    default:
      if (badge == null || q['id'] != '$badge') return false;
  }
  return kursbadgeRegeln.any((e) {
    final param = e.parameter, form = e.formular, content = e.inhalt;
    return e.nurKursbadge &&
        e.methode == methode &&
        RegExp(e.pfad).hasMatch(uri.path) &&
        param != null &&
        param(q) &&
        (form == null ? formular == null : formular != null && form(formular)) &&
        (content == null ? rumpf == null : rumpf != null && content(q, rumpf));
  });
}

/// The one badge a call of a switching service names, or null if the body is
/// anything else.
int? _badgeServiceTarget(Map<String, String> q, String rumpf) {
  try {
    final calls = jsonDecode(rumpf);
    if (calls is! List || calls.length != 1) return null;
    final call = calls.single;
    if (call is! Map || call['methodname'] != q['info']) return null;
    final args = call['args'];
    if (args is! Map || args.length != 1) return null;
    final ids = args['badgeids'];
    if (ids is! List || ids.length != 1) return null;
    final id = ids.single;
    return id is int && id > 0 ? id : null;
  } on FormatException {
    return null;
  }
}

/// A form of an extra of a badge (#588). `id`, `action` and `alignmentid` are
/// checked against the address ([_repeatsAddress]).
bool _extraForm(Felder f, RegExp marker) =>
    hatMarke(f, marker) &&
    istGesetzt(wertIn(f, 'sesskey')) &&
    !f.any((e) => const {'badgeid', 'relatedid', 'cancel'}.contains(e.key));

/// Moodle repeats the query of a form address as hidden fields (formslib,
/// `input_hidden_params`) and reads the body first. They pass only if they
/// say the same as the address.
bool _repeatsAddress(Felder f, Map<String, String> q) =>
    f.every((e) => !const {'id', 'action', 'alignmentid'}.contains(e.key) || e.value == q[e.key]);

/// A course other than the front page.
bool _istKursnummer(String? s) => istNummer(s) && int.parse(s!) > 1;

/// The settings or message form of an existing badge (#586): one `action`,
/// the marker of its form and no button that leaves the form.
bool _editBadgeForm(Felder f) {
  final actions = {for (final e in f) if (e.key == 'action') e.value};
  if (actions.length != 1 || !const {'badge', 'message'}.contains(actions.single)) return false;
  return hatMarke(f, RegExp('^_qf__core_badges_form_${actions.single}\$')) &&
      istGesetzt(wertIn(f, 'sesskey')) &&
      !f.any((e) => e.key == 'cancel');
}

/// The form of a new course badge: exactly one course, the action "new" and
/// no badge number, which would edit an existing badge instead.
bool _newBadgeForm(Felder f) =>
    hatMarke(f, RegExp(r'^_qf__core_badges_form_badge$')) &&
    istGesetzt(wertIn(f, 'sesskey')) &&
    f.every((e) => switch (e.key) {
          'courseid' => _istKursnummer(e.value),
          'action' => e.value == 'new',
          'id' => false,
          _ => true,
        }) &&
    f.any((e) => e.key == 'courseid') &&
    f.any((e) => e.key == 'action');

/// The address of one criterion of a badge; with `edit=1` the stored one.
bool _criterionQuery(Map<String, String> q, Set<int> types) =>
    istNummer(q['badgeid']) &&
    types.any((t) => q['type'] == '$t') &&
    (q.length == 2 || q.length == 3 && q['edit'] == '1');

/// The form of a criterion of [type] with at least one choice. A field that
/// would override the address (Moodle reads the form first) is refused.
bool _criterionForm(int type, Felder f) =>
    hatMarke(f, RegExp(r'^_qf__edit_criteria_form$')) &&
    istGesetzt(wertIn(f, 'sesskey')) &&
    !f.any((e) => const {'badgeid', 'type', 'edit', 'crit', 'addcourse', 'submitcourse', 'cancel'}.contains(e.key)) &&
    f.any((e) => switch (type) {
          1 => RegExp(r'^module_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(7),
          2 => RegExp(r'^role_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(5),
          4 => RegExp(r'^course_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(7),
          7 => e.key == 'badge_badges[]' && istNummer(e.value),
          _ => false,
        });
