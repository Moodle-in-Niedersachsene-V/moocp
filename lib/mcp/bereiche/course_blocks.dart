// The tools for the blocks of a course (#216).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/course_blocks.dart';
import '../werkzeug_bereich.dart';

/// Registers `kursblock_lesen`, `kursblock_setzen` and `kursblock_entfernen`.
void registerCourseBlocks(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final block = JsonSchema.string(
    enumValues: courseBlockTypes,
    description: 'Art des Blocks: completion_progress (Abschlussfortschritt)',
  );
  final blockid = JsonSchema.integer(description: 'Nummer des Blocks aus kursblock_lesen');

  aufrufe.registrieren(
    server,
    'kursblock_lesen',
    titel: 'Kursblock lesen',
    beschreibung:
        'Sagt, ob der Block „Abschlussfortschritt“ (Fortschrittsbalken) im Kurs ist, mit Nummer und Einstellungen, ob '
        'er sich hinzufügen lässt und ob die Abschlussverfolgung im Kurs an ist. Nie, was der Block anzeigt, und '
        'nichts zu einzelnen Personen. Nur lesen.',
    parameter: {'kurs': kursSchema},
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) => readCourseBlocks(moodle, zahl(a, 'kurs')),
  );

  aufrufe.registrieren(
    server,
    'kursblock_setzen',
    titel: 'Kursblock hinzufügen oder einstellen',
    beschreibung:
        'Fügt den Block „Abschlussfortschritt“ in einen Kurs ein (aktion hinzufuegen; Vorgabe: auf allen Seiten des '
        'Kurses, Reihenfolge wie im Kurs) oder ändert seine Einstellungen (aktion einstellen, mit blockid; nur das '
        'Angegebene ändert sich), nach Freigabe in der App und mit Rückleseprobe (verified). Lernende sehen den Block '
        'sofort. Ist die Abschlussverfolgung im Kurs aus (kursblock_lesen), vorher sagen.',
    parameter: {
      'kurs': kursSchema,
      'block': block,
      'aktion': JsonSchema.string(enumValues: ['hinzufuegen', 'einstellen']),
      'blockid': blockid,
      'titel': JsonSchema.string(description: 'Überschrift des Blocks; leer: die Vorgabe von Moodle'),
      'reihenfolge': JsonSchema.string(
          enumValues: ['kurs', 'termin'], description: 'wie im Kurs oder nach „Erinnerung in der Zeitleiste“'),
      'lange_balken': JsonSchema.string(enumValues: ['skaliert', 'scrollen', 'umbruch']),
      'symbole': JsonSchema.boolean(description: 'Symbole im Balken'),
      'prozent': JsonSchema.boolean(description: 'Prozentanzeige für Lernende'),
      'erscheint': JsonSchema.string(
          enumValues: ['alle_seiten', 'kursseiten', 'kursseite'],
          description: 'alle_seiten: Kurs und Aktivitäten; kursseiten: ohne Aktivitäten; kursseite: nur die Kursseite'),
    },
    pflicht: ['kurs', 'block', 'aktion'],
    zerstoerend: true,
    ausfuehren: (a) => setCourseBlock(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      action: text(a, 'aktion'),
      block: zahlOder(a, 'blockid'),
      settings: a,
    ),
  );

  aufrufe.registrieren(
    server,
    'kursblock_entfernen',
    titel: 'Kursblock entfernen',
    beschreibung:
        'Entfernt den Block „Abschlussfortschritt“ aus einem Kurs, nach Freigabe in der App und mit Rückleseprobe '
        '(verified). Seine Einstellungen gehen verloren.',
    parameter: {
      'kurs': kursSchema,
      'block': block,
      'blockid': blockid,
      'titel': JsonSchema.string(
          description: 'Der eigene Titel des Blocks, wie kursblock_lesen ihn nennt; ohne eigenen Titel leer'),
    },
    pflicht: ['kurs', 'block', 'blockid', 'titel'],
    zerstoerend: true,
    ausfuehren: (a) => removeCourseBlock(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      block: zahl(a, 'blockid'),
      title: a['titel'] is String ? (a['titel'] as String).trim() : '',
    ),
  );
}
