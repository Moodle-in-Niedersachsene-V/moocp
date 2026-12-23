// Tool kursbadges_lesen: the badges of a course, with status, criteria and
// "issued: yes or no" (#584, ADR 0046).
//
// Every badge read here comes from the badge overview of the course
// (MoodleZugang.readCourseBadges); its pages are only reachable through that
// [CourseBadge]. What leaves the app is put together from named fields
// (course_badge_pages.dart): never a number of recipients, a name or the issuer.

import 'course_badge_criteria.dart';
import 'course_badge_extras.dart';
import 'course_badge_pages.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';

T _parsed<T>(T Function() parse, int badge) {
  try {
    return parse();
  } on FormatException catch (e) {
    throw MoodleFehler('Badge $badge ist nicht zu lesen: ${e.message}');
  }
}

String _indent(String text, String by) => text.split('\n').join('\n$by');

/// The status Moodle shows, plus what can be told independent of the wording of
/// the account's language: Moodle greys out badges that are not available.
String _status(CourseBadge b) {
  final flags = [
    b.archived ? 'archiviert' : (b.inactive ? 'inaktiv' : 'aktiv'),
    if (b.locked) 'gesperrt',
  ];
  return '${b.status} (${flags.join(', ')})';
}

String _issued(bool? awarded) => switch (awarded) {
      true => 'ja',
      false => 'nein',
      null => 'nicht lesbar',
    };

/// What the overview of the course says about one badge.
List<String> _overviewLines(CourseBadge b) => [
      'ID ${b.id} „${b.name}“',
      '  Status: ${_status(b)}',
      '  schon_verliehen: ${_issued(b.awarded)}',
    ];

Future<BadgeSettings> _settings(MoodleZugang moodle, CourseBadge b) async {
  final page = await moodle.courseBadgeSettings(b);
  return _parsed(() => parseBadgeSettings(page.text), b.id);
}

/// The badge [id] of the course [course] as its overview shows it now; throws
/// if the course has no such badge.
Future<CourseBadge> courseBadgeOfCourse(MoodleZugang moodle, int course, int id) async =>
    _pick(await moodle.readCourseBadges(course), course, id);

CourseBadge _pick(List<CourseBadge> badges, int course, int id) =>
    badges.where((b) => b.id == id).firstOrNull ??
    (throw MoodleFehler('Badge $id ist kein Badge von Kurs $course. Die Liste zeigt ihn nicht; '
        'kursbadges_lesen ohne badge nennt die Badges des Kurses.'));

/// All badges of the course [kurs] as its overview shows them, or, with
/// [badge], that one in detail. Only the detail reads the pages of the badge: a
/// course can have well over a hundred badges.
Future<String> readCourseBadgesText(MoodleZugang moodle, int kurs, {int? badge}) async {
  if (kurs < 2) {
    throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges liest die App nicht.');
  }
  final badges = await moodle.readCourseBadges(kurs);
  final course = await kursBezeichnung(moodle, kurs);
  if (badge == null) {
    if (badges.isEmpty) return '$course hat keine Kursbadges.';
    final lines = ['Kursbadges in $course: ${badges.length}'];
    for (final b in badges) {
      lines.addAll([
        ..._overviewLines(b),
        '  Kriterien: ${b.criteria.isEmpty ? 'keine' : _indent(b.criteria, '    ')}',
      ]);
    }
    return lines.join('\n');
  }
  final b = _pick(badges, kurs, badge);
  final settings = await _settings(moodle, b);
  final criteriaPage = await moodle.courseBadgeCriteria(b);
  final criteria = parseBadgeCriteria(criteriaPage.text);
  final messagePage = await moodle.courseBadgeMessage(b);
  final message = _parsed(() => parseBadgeMessage(messagePage.text), b.id);
  final extras = await readBadgeExtras(moodle, b);
  return [
    'Kursbadge in $course',
    ..._overviewLines(b),
    if (settings.description.isNotEmpty) '  Beschreibung: ${_indent(settings.description, '    ')}',
    '  Ablauf: ${settings.expiry}',
    if (settings.version.isNotEmpty) '  Version: ${settings.version}',
    if (settings.language.isNotEmpty) '  Sprache: ${settings.language}',
    if (settings.caption.isNotEmpty) '  Bildbeschreibung: ${settings.caption}',
    'Kriterien:${criteria.isEmpty ? ' keine' : ''}',
    for (final c in criteria) '  ${c.title}\n    ${_indent(c.details, '    ')}',
    if (overallAggregation(criteriaPage.text) case final all?) '  Gesamt-Verknüpfung: ${overallWords(all)}',
    if (criteria.isNotEmpty && b.criteria.isNotEmpty) '  Zusammengefasst: ${_indent(b.criteria, '    ')}',
    'Benachrichtigung:',
    '  Betreff: ${message.subject}',
    '  Text: ${_indent(message.body, '    ')}',
    '  Benachrichtigung an Ersteller: ${message.notification}',
    '  Badge als Anhang: ${message.attachment ? 'ja' : 'nein'}',
    ...badgeExtraLines(extras, courseBadgeIds: {for (final other in badges) other.id}),
  ].join('\n');
}
