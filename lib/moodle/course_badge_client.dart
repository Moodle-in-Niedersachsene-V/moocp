// Fach-Client für Kursbadges (ADR 0048, E3).
//
// Der private Konstruktor von [CourseBadge] bleibt bibliotheksprivat: Nur
// [CourseBadgeClient.readBadgeList] darf Instanzen erzeugen, nachdem es die
// Kursbadge-Übersicht des Kurses selbst gelesen und geprüft hat.

import 'course_badge_pages.dart';
import 'moodle_zugang.dart';
import 'sperrliste.dart';
import 'formular.dart';

/// A badge of a course that the app found itself in the badge overview of that
/// course (#584, ADR 0048). The pages of a badge name only its number, and a
/// number does not say whether the badge belongs to this course or to the site.
/// The constructor is private, so no number from outside (for instance from the
/// AI) can become a course badge.
final class CourseBadge {
  CourseBadge._(this.course, BadgeRow row)
      : id = row.id,
        name = row.name,
        status = row.status,
        inactive = row.inactive,
        criteria = row.criteria,
        awarded = row.awarded;

  final int course;
  final int id;
  final String name;

  /// Moodle's status text, in the language of the account.
  final String status;

  /// Whether Moodle greys out the row: not available to learners.
  final bool inactive;

  /// The short criteria summary of the overview; empty without criteria.
  final String criteria;

  /// Whether the badge has been issued at least once; null if the overview does
  /// not say. The number itself is not kept.
  final bool? awarded;

  /// Moodle cannot switch an archived badge any more (its switching service
  /// would not check that).
  bool get archived => status.toLowerCase().contains('archiv');

  /// Whether Moodle shows the badge as switched on.
  bool get active => !archived && !inactive;

  /// Whether Moodle marks the badge as locked (it has been issued).
  bool get locked => RegExp('gesperrt|locked', caseSensitive: false).hasMatch(status);

  /// Only such a badge may be deleted (#590): Moodle's deletion takes the
  /// awards of an issued badge away from the learners. An unreadable award state
  /// counts as issued.
  bool get deletable => inactive && !archived && !locked && awarded == false;
}

/// The pages of course badges: the overview, for [badge] the pages of that
/// badge and the two services that switch it, and, for [newBadgeCourse], the
/// form for a new badge of that course. Neither the general blocklist exception
/// nor the general allowlist applies.
class _CourseBadgeCaller extends EingebauterAufrufer {
  _CourseBadgeCaller(
    super.zugang, {
    this.badge,
    this.course,
    this.otherBadges = const {},
    this.newBadgeCourse,
    this.related = const {},
    this.removal,
  });

  final int? badge;
  final int? newBadgeCourse;

  /// The course of [badge] and the badges of that course a criterion may name
  /// (#587); only for saving a criterion.
  final int? course;
  final Set<int> otherBadges;

  /// Other badges of the course of [badge] whose relation this caller may add
  /// or remove (#588).
  final Set<int> related;

  /// Archiving or deleting [badge] (#590); only set by the method for it.
  final BadgeRemoval? removal;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerKursbadge(
        uri,
        badge: badge,
        newBadgeCourse: newBadgeCourse,
        related: related,
        removal: removal,
      );

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      anhang == null &&
      zugang.erlaubtFuerKursbadge(
        methode,
        uri,
        badge: badge,
        course: course,
        otherBadges: otherBadges,
        newBadgeCourse: newBadgeCourse,
        related: related,
        removal: removal,
        formular: formular,
        rumpf: rumpf,
      );
}

/// Transport-Client für Kursbadges auf [MoodleZugang].
class CourseBadgeClient {
  const CourseBadgeClient(this._moodle);

  final MoodleZugang _moodle;

  /// The most pages of the badge overview the app reads (30 badges a page).
  static const _badgePagesAtMost = 100;

  /// The badges of the course [course], from its badge overview (all pages of
  /// the report). Only these can be read further.
  Future<List<CourseBadge>> readBadges(int course) async => (await readBadgeList(course)).badges;

  /// [readBadges], and whether a saved filter may hide badges.
  Future<({List<CourseBadge> badges, bool filtered})> readBadgeList(int course) async {
    var filtered = false;
    final badges = <int, CourseBadge>{};
    var last = 0;
    for (var page = 0; page <= last; page++) {
      final r = await _badgePage(
        _CourseBadgeCaller(_moodle),
        '/badges/index.php?type=2&id=$course${page == 0 ? '' : '&page=$page'}',
        'die Badges von Kurs $course',
      );
      // A page of another course would name badges the caller must not open.
      if (Seitenangaben.aus(r.text).kurs != course) {
        throw MoodleFehler('Die Badge-Seite gehört nicht zu Kurs $course.');
      }
      final BadgeOverview overview;
      try {
        overview = parseBadgeOverview(r.text, course: course);
      } on FormatException catch (e) {
        throw MoodleFehler('Die Badges von Kurs $course sind nicht zu lesen: ${e.message}');
      }
      filtered = filtered || overview.filtered;
      for (final row in overview.rows) {
        badges[row.id] = CourseBadge._(course, row);
      }
      if (overview.lastPage > last) last = overview.lastPage;
      if (last > _badgePagesAtMost) throw MoodleFehler('Zu viele Seiten mit Badges in Kurs $course.');
    }
    return (badges: [...badges.values], filtered: filtered);
  }

  static final _warningCodePattern = RegExp(r'^[a-z0-9_]{1,64}$');

  static List<String> _projectSwitchWarnings(String service, Object? raw) {
    final warnings = raw is Map ? raw['warnings'] : null;
    if (warnings is! List) throw MoodleFehler('$service: unerwartete Antwort.');
    return [
      for (final w in warnings)
        if (w is Map)
          w['warningcode'] is String && _warningCodePattern.hasMatch(w['warningcode'] as String)
              ? w['warningcode'] as String
              : 'unbekannt',
    ];
  }

  /// Switches the course badge on or off (#589, Moodle's services of the
  /// overview, 4.5 and newer). Returns the codes of Moodle's warnings (empty if
  /// switched), never the number of awards.
  Future<List<String>> switchBadge(CourseBadge b, {required bool enable}) {
    final service = enable ? 'core_badges_enable_badges' : 'core_badges_disable_badges';
    return _moodle.dienstAlsProjiziert(
      _CourseBadgeCaller(_moodle, badge: b.id),
      service,
      {'badgeids': [b.id]},
      projizieren: (raw) => _projectSwitchWarnings(service, raw),
    );
  }

  /// Archives the course badge (#590): it is no longer issued, awards stay.
  /// Follows no redirect.
  Future<Antwort> archiveBadge(CourseBadge b) => _removeBadge(b, BadgeRemovalAction.archive);

  /// Deletes the course badge (#590), and only one that is switched off, not
  /// archived and never issued ([CourseBadge.deletable]): Moodle would take the
  /// awards of an issued badge away. Refuses before anything is sent. Follows no
  /// redirect.
  Future<Antwort> deleteBadge(CourseBadge b) async {
    if (!b.deletable) {
      throw MoodleFehler('Badge „${b.name}“ (ID ${b.id}) wird nicht gelöscht: Gelöscht wird nur ein ausgeschalteter, '
          'nicht archivierter und nie verliehener Badge.');
    }
    return _removeBadge(b, BadgeRemovalAction.delete);
  }

  Future<Antwort> _removeBadge(CourseBadge b, BadgeRemovalAction action) async {
    final key = await _moodle.sesskey();
    return _moodle.aufrufenAls(
      _CourseBadgeCaller(_moodle, badge: b.id, removal: (action: action, course: b.course)),
      Uri.parse('/badges/index.php?type=2&id=${b.course}&${action.name}=${b.id}&confirm=1&sesskey=$key'),
    );
  }

  /// The badge overview of [course] as Moodle answers it, error page included:
  /// the instance offer reads in it whether badges are switched off (E47).
  Future<Antwort> overviewPage(int course) =>
      _moodle.probeRead(Uri.parse('/badges/index.php?type=2&id=$course'), caller: _CourseBadgeCaller(_moodle));

  /// The settings form of a course badge (also as text if Moodle freezes it).
  Future<Antwort> settings(CourseBadge b) => _badgePage(
        _CourseBadgeCaller(_moodle, badge: b.id),
        '/badges/edit.php?id=${b.id}&action=badge',
        'den Badge ${b.id} (Einstellungen)',
      );

  /// The message form of a course badge.
  Future<Antwort> message(CourseBadge b) => _badgePage(
        _CourseBadgeCaller(_moodle, badge: b.id),
        '/badges/edit.php?id=${b.id}&action=message',
        'den Badge ${b.id} (Benachrichtigung)',
      );

  /// The criteria page of a course badge.
  Future<Antwort> criteria(CourseBadge b) => _badgePage(
        _CourseBadgeCaller(_moodle, badge: b.id),
        '/badges/criteria.php?id=${b.id}',
        'den Badge ${b.id} (Kriterien)',
      );

  /// The form for a new badge of the course [course] (#585).
  Future<Antwort> newForm(int course) => _badgePage(
        _CourseBadgeCaller(_moodle, newBadgeCourse: course),
        '/badges/edit.php?courseid=$course&action=new',
        'das Formular für einen neuen Badge in Kurs $course',
      );

  /// Submits the form for a new badge of [course] to its action [path]; follows
  /// no redirect.
  Future<Antwort> create(int course, String path, Felder fields) =>
      _moodle.sendenAls(_CourseBadgeCaller(_moodle, newBadgeCourse: course), Uri.parse(path), fields);

  /// The form of the criterion of [type] of a badge; with [stored] the one
  /// already saved.
  Future<Antwort> criterionForm(CourseBadge b, int type, {bool stored = false}) => _badgePage(
        _CourseBadgeCaller(_moodle, badge: b.id),
        '/badges/criteria_settings.php?badgeid=${b.id}&type=$type${stored ? '&edit=1' : ''}',
        'ein Kriterium von Badge ${b.id}',
      );

  /// Saves the criterion of [type]; follows no redirect. [others] are the badges
  /// the criterion "other badges" may name: only those of the same course.
  Future<Antwort> saveCriterion(
    CourseBadge b,
    int type,
    Felder fields, {
    bool stored = false,
    List<CourseBadge> others = const [],
  }) =>
      _moodle.sendenAls(
        _CourseBadgeCaller(
          _moodle,
          badge: b.id,
          course: b.course,
          otherBadges: {
            for (final o in others)
              if (o.course == b.course && o.id != b.id) o.id,
          },
        ),
        Uri.parse('/badges/criteria_settings.php?badgeid=${b.id}&type=$type${stored ? '&edit=1' : ''}'),
        fields,
      );

  /// Sets whether all or any of the criteria of a badge have to be met (#587).
  Future<Antwort> setAggregation(CourseBadge b, String sesskey, {required bool all}) => _moodle.aufrufenAls(
        _CourseBadgeCaller(_moodle, badge: b.id),
        Uri.parse('/badges/criteria.php?id=${b.id}&sesskey=$sesskey&update=${all ? 1 : 2}'),
      );

  /// Submits the settings or message form of a badge (#586); follows no
  /// redirect.
  Future<Antwort> update(CourseBadge b, String path, Felder fields) =>
      _moodle.sendenAls(_CourseBadgeCaller(_moodle, badge: b.id), Uri.parse(path), fields);

  /// Removes the criterion of [type] of a badge; follows no redirect.
  Future<Antwort> removeCriterion(CourseBadge b, int type, String sesskey) => _moodle.aufrufenAls(
        _CourseBadgeCaller(_moodle, badge: b.id),
        Uri.parse('/badges/criteria_action.php?badgeid=${b.id}&delete=1&type=$type&confirm=1&sesskey=$sesskey'),
      );

  /// Lets Moodle copy a badge: the copy is switched off and not issued. Follows
  /// no redirect; it names the copy.
  Future<Antwort> copy(CourseBadge b, String sesskey) => _moodle.aufrufenAls(
        _CourseBadgeCaller(_moodle, badge: b.id),
        Uri.parse('/badges/action.php?id=${b.id}&copy=1&sesskey=$sesskey'),
      );

  // ---- Extras of a course badge (#588)

  _CourseBadgeCaller _badgeCaller(CourseBadge b, [Iterable<CourseBadge> others = const []]) {
    // Only badges of the same course: their numbers came from its overview.
    if (others.any((o) => o.course != b.course || o.id == b.id)) {
      throw MoodleFehler('Verwandte Badges müssen andere Badges desselben Kurses sein.');
    }
    return _CourseBadgeCaller(_moodle, badge: b.id, related: {for (final o in others) o.id});
  }

  /// The endorsement form of a course badge (also as text if Moodle freezes it).
  Future<Antwort> endorsement(CourseBadge b) => _badgePage(
        _badgeCaller(b),
        '/badges/endorsement.php?id=${b.id}',
        'den Badge ${b.id} (Empfehlung)',
      );

  Future<Antwort> saveEndorsement(CourseBadge b, Felder fields) =>
      _moodle.sendenAls(_badgeCaller(b), Uri.parse('/badges/endorsement.php?id=${b.id}'), fields);

  /// The list of alignments of a course badge.
  Future<Antwort> alignments(CourseBadge b) => _badgePage(
        _badgeCaller(b),
        '/badges/alignment.php?id=${b.id}',
        'den Badge ${b.id} (Ausrichtungen)',
      );

  /// The form of the alignment [alignment] of a course badge, or for a new one.
  Future<Antwort> alignmentForm(CourseBadge b, {int? alignment}) => _badgePage(
        _badgeCaller(b),
        '/badges/alignment.php?id=${b.id}&action=${alignment == null ? 'add' : 'edit&alignmentid=$alignment'}',
        'den Badge ${b.id} (Ausrichtung)',
      );

  /// Saves an alignment; follows no redirect.
  Future<Antwort> saveAlignment(CourseBadge b, Felder fields, {int? alignment}) => _moodle.sendenAls(
        _badgeCaller(b),
        Uri.parse('/badges/alignment.php?id=${b.id}&action=${alignment == null ? 'add' : 'edit'}'
            '&alignmentid=${alignment ?? 0}'),
        fields,
      );

  Future<Antwort> removeAlignment(CourseBadge b, int alignment) async => _moodle.aufrufenAls(
        _badgeCaller(b),
        Uri.parse('/badges/alignment_action.php?id=${b.id}&alignmentid=$alignment&action=remove&sesskey=${await _moodle.sesskey()}'),
      );

  /// The list of related badges of a course badge.
  Future<Antwort> related(CourseBadge b) => _badgePage(
        _badgeCaller(b),
        '/badges/related.php?id=${b.id}',
        'den Badge ${b.id} (verwandte Badges)',
      );

  /// The form that adds related badges.
  Future<Antwort> relatedForm(CourseBadge b) => _badgePage(
        _badgeCaller(b),
        '/badges/related.php?id=${b.id}&action=add',
        'den Badge ${b.id} (verwandte Badges)',
      );

  /// Adds [others], badges of the same course, as related badges; follows no
  /// redirect.
  Future<Antwort> addRelated(CourseBadge b, List<CourseBadge> others, Felder fields) =>
      _moodle.sendenAls(_badgeCaller(b, others), Uri.parse('/badges/related.php?id=${b.id}&action=add'), fields);

  Future<Antwort> removeRelated(CourseBadge b, CourseBadge other) async => _moodle.aufrufenAls(
        _badgeCaller(b, [other]),
        Uri.parse('/badges/related_action.php?badgeid=${b.id}&relatedid=${other.id}&action=remove&sesskey=${await _moodle.sesskey()}'),
      );

  Future<Antwort> _badgePage(Aufrufer caller, String path, String what) async {
    final Antwort r;
    try {
      r = await _moodle.lesenAls(caller, Uri.parse(path));
    } on AnfrageGesperrt {
      // Without rights Moodle redirects to the front page or to enrolment,
      // which this caller never follows.
      throw MoodleFehler('Moodle zeigt $what dem in moocp angemeldeten Konto nicht: Dafür fehlt das Recht im Kurs, '
          'oder das Konto ist dort nicht eingeschrieben. $kontoHinweis');
    }
    final problem = badgeAccessProblem(r.status, r.text);
    if (problem != null) throw MoodleFehler('$what: $problem');
    return r;
  }
}
