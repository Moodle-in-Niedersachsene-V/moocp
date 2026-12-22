// Die Werkzeuge für Gruppierungen: lesen und anlegen.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/gruppierung.dart';
import '../werkzeug_bereich.dart';

/// Meldet `gruppierungen_lesen` und `gruppierung_anlegen` an.
void gruppierungenRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;

  aufrufe.registrieren(
    server,
    'gruppierungen_lesen',
    titel: 'Gruppierungen eines Kurses',
    beschreibung:
        'Zeigt die Gruppierungen eines Kurses mit den Gruppen darin und die Gruppen ohne Gruppierung, je Gruppe mit '
        'Moodles interner Nummer (Nr.) -- die Nummer braucht eine Voraussetzung nach Gruppe. Nur Namen und Nummern, '
        'nie Mitglieder oder ihre Zahl; das Freitextfeld „Gruppen-ID" wird nie gelesen. '
        'Gruppen und Gruppierungen werden bei Sicherung und Wiederherstellung nicht mitgenommen; im Quellkurs '
        'zeigt dieses Werkzeug, was im Zielkurs gebraucht wird. Trägt ein Gruppen- oder Gruppierungsname einen Namensteil von Teilnehmenden, steht nur die Nummer da („Name zurückgehalten“); sie genügt zum Arbeiten. Übrige Namen nicht weitergeben. Eine Aktivität zeigt ihre Gruppierung mit Name und Nummer in '
        'aktivitaet_lesen (Einstellung groupingid, bei Aufgaben auch teamsubmissiongroupingid). Nur lesen.',
    parameter: {'kurs': kursSchema},
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) => gruppierungenLesenText(moodle, zahl(a, 'kurs')),
  );

  aufrufe.registrieren(
    server,
    'gruppierung_anlegen',
    titel: 'Gruppierung anlegen',
    beschreibung:
        'Legt in einem Kurs eine neue Gruppierung an, legt die genannten Gruppen an, soweit es sie im Kurs '
        'noch nicht gibt, und ordnet sie der Gruppierung zu. Ohne Mitglieder. Erst aufrufen, wenn die '
        'Lehrkraft gefragt wurde und zugestimmt hat -- aendern bricht bei einer fehlenden Gruppierung mit '
        'genau dieser Rückfrage ab. Die Gruppen der Quelle zeigt gruppierungen_lesen im Quellkurs. '
        'Gibt es die Gruppierung schon, ergänzt das Werkzeug nur fehlende Gruppen -- es entfernt und benennt nichts um --, '
        'so lässt sich ein abgebrochener Aufruf wiederholen. Danach groupingid mit aendern setzen. '
        'Nach Freigabe in der App; zurückgelesen wird die Gruppierung mit ihren Gruppen (verified). '
        'Namen mit „(Name zurückgehalten)" sind Platzhalter und werden abgelehnt.',
    parameter: {
      'kurs': kursSchema,
      'name': JsonSchema.string(description: 'Name der Gruppierung, genau wie in der Quelle'),
      'gruppen': JsonSchema.array(
        items: JsonSchema.string(),
        description: 'Namen der Gruppen in der Gruppierung, genau wie in der Quelle',
      ),
    },
    pflicht: ['kurs', 'name'],
    ausfuehren: (a) => gruppierungAnlegen(
      moodle,
      freigaben,
      kurs: zahl(a, 'kurs'),
      name: text(a, 'name'),
      gruppen: [for (final g in (a['gruppen'] as List? ?? const [])) '$g'],
    ),
  );
}
