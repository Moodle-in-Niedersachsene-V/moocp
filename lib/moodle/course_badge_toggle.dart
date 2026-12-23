// Tool kursbadge_schalten (#589, ADR 0046): switches a course badge on or off.
//
// Moodle's own overview does that with the services core_badges_enable_badges
// and core_badges_disable_badges (checked in the Moodle source, MOODLE_405_STABLE
// and MOODLE_501_STABLE; badges/action.php only copies in both; not measured on
// an instance). Enabling reviews the criteria at once and answers with the number
// of awards, which never leaves the app (MoodleZugang.switchCourseBadge). The
// services check neither the archived state, so the app does.

import '../freigabe.dart';
import 'course_badge_pages.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

/// The badge as the overview shows it now, and its criteria page as text.
typedef _State = ({CourseBadge badge, String criteria});

Future<CourseBadge> _courseBadge(MoodleZugang moodle, int course, int id) async {
  final badge = (await moodle.readCourseBadges(course)).where((b) => b.id == id).firstOrNull;
  if (badge == null) {
    throw MoodleFehler('Badge $id ist kein Badge von Kurs $course. Die Liste zeigt ihn nicht; '
        'kursbadges_lesen ohne badge nennt die Badges des Kurses.');
  }
  if (badge.archived) {
    throw MoodleFehler('Badge „${badge.name}“ ist archiviert und kann nicht mehr ein- oder ausgeschaltet werden. '
        'Zum Weiterverwenden den Badge in Moodle kopieren; die Kopie ist ein neuer, ausgeschalteter Badge.');
  }
  return badge;
}

/// Switches the badge [badge] of the course [course], named [name] in Moodle, on
/// ([active]) or off, after an approval from the level "mittel".
Future<String> switchCourseBadge(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
  required bool active,
}) async {
  if (course < 2) throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges schaltet die App nicht.');
  final what = 'Badge $badge';
  final found = await _courseBadge(moodle, course, badge);
  nameBestaetigen(name, found.name, what);
  if (found.active == active) {
    return 'Badge „${found.name}“ (ID $badge) ist schon ${active ? 'eingeschaltet' : 'ausgeschaltet'}. '
        'Nichts geschrieben.';
  }
  final courseName = await kursBezeichnung(moodle, course);

  Future<_State> read() async {
    final current = await _courseBadge(moodle, course, badge);
    final criteria = parseBadgeCriteria((await moodle.courseBadgeCriteria(current)).text);
    if (active && criteria.isEmpty) {
      throw MoodleFehler('Badge „${current.name}“ hat kein Kriterium und wird nicht eingeschaltet. '
          'Zuerst ein Kriterium eintragen.');
    }
    return (badge: current, criteria: [for (final c in criteria) '${c.title}: ${c.details}'].join('\n'));
  }

  bool? awardedAfter;
  final result = await schreibvorgang<_State>(
    moodle,
    freigaben,
    Schreibauftrag<_State>(
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.badge.name, was: what),
      lesen: read,
      stand: (s) => {'name': s.badge.name, 'aktiv': '${s.badge.active}', 'kriterien': s.criteria},
      zielstand: (s) => {'name': s.badge.name, 'aktiv': '$active', 'kriterien': s.criteria},
      anfrage: (s) async => FreigabeAnfrage(
        titel: active ? 'Kursbadge einschalten?' : 'Kursbadge ausschalten?',
        punkte: [
          courseName,
          'Badge „${s.badge.name}“ (ID $badge)',
          if (active)
            'Moodle verleiht den Badge sofort an alle Lernenden, die die Kriterien bereits erfüllen, und kann '
                'Benachrichtigungen auslösen.'
          else
            'Der Badge wird nicht mehr automatisch verliehen; bisherige Verleihungen bleiben erhalten.',
          if (active) 'Kriterien: ${s.criteria}',
        ],
        vergleich: const [],
        knopf: active ? 'Einschalten' : 'Ausschalten',
        ohneEntscheidung: 'wird nichts geschaltet',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (s) => [
        Schreibaktion('Badge „${s.badge.name}“ ${active ? 'einschalten' : 'ausschalten'}', () async {
          // Before sending: a failure here has not reached Moodle's service.
          await moodle.sesskey();
          return () async {
            final warnings = await moodle.switchCourseBadge(s.badge, enable: active);
            if (warnings.isNotEmpty) {
              throw FormularAbgelehnt('Moodle hat den Badge nicht geschaltet (${warnings.join(', ')}).');
            }
          };
        }),
      ],
      pruefen: (_) async {
        final after = (await moodle.readCourseBadges(course)).where((b) => b.id == badge).firstOrNull;
        if (after == null) return const Rueckprobe(abweichungen: ['Badge steht nicht mehr in der Liste']);
        awardedAfter = after.awarded;
        return Rueckprobe(
          abweichungen: [
            if (after.archived || after.active != active) 'Status: ${after.status}',
          ],
          nichtGeprueft: [if (active) 'Benachrichtigungen an Lernende'],
        );
      },
      meldung: (s, asPlanned) => 'Badge „${s.badge.name}“ (ID $badge) in $courseName '
          '${asPlanned ? 'ist jetzt ${active ? 'eingeschaltet' : 'ausgeschaltet'}' : 'ist nicht wie verlangt geschaltet'}. '
          'schon_verliehen: ${switch (awardedAfter) { true => 'ja', false => 'nein', null => 'nicht lesbar' }}.',
    ),
  );
  return result.text;
}
