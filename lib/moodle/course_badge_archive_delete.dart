// Tools kursbadge_archivieren and kursbadge_loeschen (#590, ADR 0048).
//
// Both use the two requests of Moodle's badge overview (badges/index.php with
// archive=… or delete=…, confirm=1; checked in the Moodle source,
// MOODLE_405_STABLE and MOODLE_501_STABLE; not measured on an instance).
// Deleting an issued badge removes the awards from the learners, so the app
// only ever deletes a badge that is switched off, not archived and, as far as
// the overview says, never issued.

import '../freigabe.dart';
import 'course_badge_pages.dart';
import 'course_badges.dart';
import 'kurs.dart';
import 'course_badge_client.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

/// The checks both tools share before anything else: a course, a badge of it
/// and the name Moodle shows.
Future<CourseBadge> _namedBadge(MoodleZugang moodle, int course, int badge, String name) async {
  if (course < 2) throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges ändert die App nicht.');
  final found = await courseBadgeOfCourse(moodle, course, badge);
  nameBestaetigen(name, found.name, 'Badge $badge');
  return found;
}

Map<String, String> _stateOf(CourseBadge b) => {
      'name': b.name,
      'archiviert': '${b.archived}',
      'aktiv': '${b.active}',
      'verliehen': '${b.awarded}',
    };

/// Sends the request with [send]. Moodle answers a done removal with a
/// redirect. A missing right or switched off badges are checked before anything
/// is stored; every other answer leaves the outcome unclear (E37).
Future<void> _sendRemoval(Future<Antwort> Function() send) async {
  final r = await send();
  if (r.status >= 300 && r.status < 400) return;
  const refusals = {'nopermissions', 'badgesdisabled', 'coursebadgesdisabled'};
  if (r.status < 500 && (r.status == 403 || moodleErrorCodes(r.text).any(refusals.contains))) {
    throw FormularAbgelehnt(badgeAccessProblem(r.status, r.text) ?? 'Moodle hat die Aktion abgelehnt.');
  }
  throw MoodleFehler('Moodle hat nicht wie erwartet geantwortet (HTTP ${r.status}).');
}

/// The badge in the fresh overview, or null if it is gone.
Future<CourseBadge?> _after(MoodleZugang moodle, int course, int badge) async =>
    (await CourseBadgeClient(moodle).readBadges(course)).where((b) => b.id == badge).firstOrNull;

/// Archives the badge [badge] of the course [course], named [name] in Moodle,
/// after an approval from the level "mittel".
Future<String> archiveCourseBadge(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
}) async {
  final found = await _namedBadge(moodle, course, badge, name);
  if (found.archived) {
    return 'Badge „${found.name}“ (ID $badge) ist schon archiviert. Nichts geschrieben.';
  }
  final courseName = await kursBezeichnung(moodle, course);
  final result = await schreibvorgang<CourseBadge>(
    moodle,
    freigaben,
    Schreibauftrag<CourseBadge>(
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (b) => b.name, was: 'Badge $badge'),
      lesen: () => courseBadgeOfCourse(moodle, course, badge),
      stand: _stateOf,
      zielstand: (b) => {..._stateOf(b), 'archiviert': 'true', 'aktiv': 'false'},
      anfrage: (b) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [course], loescht: [b.name]),
        titel: 'Kursbadge archivieren?',
        punkte: [
          courseName,
          'Badge „${b.name}“ (ID $badge)',
          'Der Badge wird nicht mehr verliehen. Bisherige Verleihungen bleiben erhalten.',
          'Moodle hat keinen Knopf zurück: Korrigieren lässt sich nur mit einer Kopie ohne die bisherigen '
              'Verleihungen.',
        ],
        vergleich: const [],
        knopf: 'Archivieren',
        ohneEntscheidung: 'wird nichts archiviert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (b) => [
        Schreibaktion('Badge „${b.name}“ archivieren', () async {
          // Before sending: a failure here has not reached the overview.
          await moodle.sesskey();
          return () => _sendRemoval(() => CourseBadgeClient(moodle).archiveBadge(b));
        }),
      ],
      pruefen: (_) async {
        final after = await _after(moodle, course, badge);
        if (after == null) return const Rueckprobe(abweichungen: ['Badge steht nicht mehr in der Liste']);
        return Rueckprobe(abweichungen: [if (!after.archived) 'Status: ${after.status}']);
      },
      meldung: (b, asPlanned) => 'Badge „${b.name}“ (ID $badge) in $courseName '
          '${asPlanned ? 'ist jetzt archiviert' : 'ist nicht wie verlangt archiviert'}.',
    ),
  );
  return result.text;
}

/// Why the badge may not be deleted, and what to do instead.
MoodleFehler _notDeletable(CourseBadge b) {
  final reason = switch (b) {
    _ when b.archived => 'Er ist archiviert; archivierte Badges löscht die App nicht.',
    _ when b.awarded == true => 'Er wurde schon verliehen, und Moodles Löschen nähme den Lernenden die '
        'Verleihungen weg. Stattdessen mit kursbadge_archivieren archivieren.',
    _ when b.awarded == null =>
      'Ob er verliehen wurde, ist nicht lesbar. Stattdessen mit kursbadge_archivieren archivieren.',
    _ when b.locked => 'Er ist gesperrt. Stattdessen mit kursbadge_archivieren archivieren.',
    _ => 'Er ist eingeschaltet. Erst mit kursbadge_schalten ausschalten oder mit kursbadge_archivieren '
        'archivieren.',
  };
  return MoodleFehler('Badge „${b.name}“ (ID ${b.id}) wird nicht gelöscht. $reason');
}

/// Deletes the badge [badge] of the course [course], named [name] in Moodle: only
/// one that is switched off, not archived and never issued, after an approval on
/// every level. The state is checked before the approval and again after it.
Future<String> deleteCourseBadge(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
}) async {
  await _namedBadge(moodle, course, badge, name);
  final courseName = await kursBezeichnung(moodle, course);

  Future<CourseBadge> read() async {
    final current = await courseBadgeOfCourse(moodle, course, badge);
    if (!current.deletable) throw _notDeletable(current);
    return current;
  }

  final result = await schreibvorgang<CourseBadge>(
    moodle,
    freigaben,
    Schreibauftrag<CourseBadge>(
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (b) => b.name, was: 'Badge $badge'),
      lesen: read,
      stand: _stateOf,
      zielstand: (b) => {'name': b.name, 'gelöscht': 'true'},
      anfrage: (b) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [course], loescht: [b.name]),
        titel: 'Kursbadge löschen?',
        punkte: [
          courseName,
          'Badge „${b.name}“ (ID $badge), ausgeschaltet und nie verliehen',
          'Moodle löscht den Badge mit Kriterien, Bild und Benachrichtigung. Das lässt sich nicht rückgängig machen.',
        ],
        vergleich: const [],
        knopf: 'Löschen',
        ohneEntscheidung: 'wird nichts gelöscht',
        ab: Bestaetigungen.keine,
      ),
      aktionen: (b) => [
        Schreibaktion('Badge „${b.name}“ löschen', () async {
          await moodle.sesskey();
          return () => _sendRemoval(() => CourseBadgeClient(moodle).deleteBadge(b));
        }),
      ],
      pruefen: (_) async {
        final after = await _after(moodle, course, badge);
        return Rueckprobe(abweichungen: [if (after != null) 'Badge steht noch in der Liste']);
      },
      meldung: (b, asPlanned) => 'Badge „${b.name}“ (ID $badge) in $courseName '
          '${asPlanned ? 'ist gelöscht' : 'ist nicht gelöscht'}.',
    ),
  );
  return result.text;
}
