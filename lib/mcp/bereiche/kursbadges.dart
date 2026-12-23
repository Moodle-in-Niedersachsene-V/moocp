// The tool for course badges ("Kursbadges", #584).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/course_badges.dart';
import '../werkzeug_bereich.dart';

/// Registers `kursbadges_lesen`.
void registerCourseBadges(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle) = bereich;

  aufrufe.registrieren(
    server,
    'kursbadges_lesen',
    titel: 'Kursbadges lesen',
    beschreibung:
        'Liest die Badges eines Kurses: ohne badge die Liste mit Nummer, Name, Status, Kriterien in Kurzform und '
        'schon_verliehen (ja oder nein). Mit badge ein einzelner Badge, zusätzlich mit Beschreibung, Ablauf, '
        'ausführlichen Kriterien und Benachrichtigung. Keine Zahlen oder Namen zu Verleihungen, keine Angaben zur '
        'ausstellenden Stelle; Website-Badges nicht. Nur lesen.',
    parameter: {
      'kurs': kursSchema,
      'badge': JsonSchema.integer(description: 'Nummer eines Badges aus der Liste desselben Kurses; ohne: alle'),
    },
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) => readCourseBadgesText(moodle, zahl(a, 'kurs'), badge: zahlOder(a, 'badge')),
  );
}
