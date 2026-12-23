// The tools for the letter steps of a course ("Notenstufen", #568).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/letter_steps.dart';
import '../werkzeug_bereich.dart';

/// Registers `notenstufen_lesen` and `notenstufen_setzen`.
void registerLetterSteps(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;

  aufrufe.registrieren(
    server,
    'notenstufen_lesen',
    titel: 'Notenstufen lesen',
    beschreibung:
        'Liest die Notenstufen eines Kurses: je Stufe der Name und ab wie viel Prozent sie gilt, und ob der Kurs '
        'eigene Stufen hat oder den Standard der Website übernimmt. Nur die Einrichtung des Kurses, nichts zu '
        'einzelnen Personen. Nur lesen.',
    parameter: {'kurs': kursSchema},
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) => readLetterSteps(moodle, zahl(a, 'kurs')),
  );

  aufrufe.registrieren(
    server,
    'notenstufen_setzen',
    titel: 'Notenstufen festlegen',
    beschreibung:
        'Legt die Notenstufen eines Kurses fest, nach Freigabe in der App mit Vorher-nachher-Vergleich und mit '
        'Rückleseprobe (verified). Genau eines angeben: stufen = alle Stufen [{stufe, ab}] (ab in Prozent, 0 bis 100; '
        'sie ersetzen die bisherigen ganz) oder standard: true (eigene Stufen entfernen, der Standard der Website gilt '
        'wieder). Wirkt auf die Darstellung im Kurs; gespeicherte Werte bleiben.',
    parameter: {
      'kurs': kursSchema,
      'stufen': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'stufe': JsonSchema.string(description: 'Name der Stufe, etwa "A" oder "gut"'),
            'ab': JsonSchema.number(description: 'gilt ab diesem Prozentwert, 0 bis 100'),
          },
          required: ['stufe', 'ab'],
        ),
        description: 'Alle Stufen des Kurses',
      ),
      'standard': JsonSchema.boolean(description: 'true: zurück zum Standard der Website'),
    },
    pflicht: ['kurs'],
    zerstoerend: true,
    ausfuehren: (a) => setLetterSteps(
      moodle,
      freigaben,
      kurs: zahl(a, 'kurs'),
      stufen: a['stufen'] == null ? null : objekte(a['stufen'], 'stufen'),
      standard: a['standard'] == true,
    ),
  );
}
