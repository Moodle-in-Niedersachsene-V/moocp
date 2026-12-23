// The tools for course badges ("Kursbadges", #584, #585, #589, #590).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/course_badge_archive_delete.dart';
import '../../moodle/course_badge_create.dart';
import '../../moodle/course_badge_toggle.dart';
import '../../moodle/course_badges.dart';
import '../../moodle/moodle_zugang.dart';
import '../werkzeug_bereich.dart';

/// Registers `kursbadges_lesen`, `kursbadge_anlegen`, `kursbadge_schalten`,
/// `kursbadge_archivieren` and `kursbadge_loeschen`.
void registerCourseBadges(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) = bereich;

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

  aufrufe.registrieren(
    server,
    'kursbadge_anlegen',
    titel: 'Kursbadges anlegen',
    beschreibung:
        'Legt Badges eines Kurses an, einen oder mehrere gleichartige in einem Aufruf (etwa je Abschnittstest einen), '
        'ausgeschaltet. Je Badge Name, Beschreibung, Bild aus dem Arbeitsordner (PNG, JPG oder GIF, höchstens 256 KB), '
        'Ablauf und auf Wunsch das Kriterium Aktivitätsabschluss. Die Angaben zur ausstellenden Stelle kommen aus den '
        'Vorgaben der Instanz. Eine Freigabe je Aufruf, nur auf der Stufe „alle“. Rückleseprobe je Badge (verified); das '
        'Bild wird nicht zurückgelesen (nicht geprüft). Bei Teilfehlern nennt die Antwort jeden Badge einzeln. Nach '
        'unklarem Ausgang nicht wiederholen, sondern mit kursbadges_lesen nachsehen.',
    parameter: {
      'kurs': kursSchema,
      'badges': JsonSchema.array(
        description: 'Die neuen Badges, 1 bis $maxBadgesPerCall',
        items: JsonSchema.object(
          properties: {
            'name': JsonSchema.string(description: 'Name des Badges'),
            'beschreibung': JsonSchema.string(description: 'Beschreibung als reiner Text'),
            'bild': JsonSchema.string(description: 'Bilddatei im Arbeitsordner (PNG, JPG, GIF; höchstens 256 KB)'),
            'ablauf': JsonSchema.object(
              description: 'Ohne Angabe: läuft nie ab',
              properties: {
                'art': JsonSchema.string(enumValues: ['nie', 'fest', 'relativ']),
                'datum': JsonSchema.string(description: 'bei fest: JJJJ-MM-TT, in der Zukunft'),
                'dauer': JsonSchema.integer(description: 'bei relativ: Anzahl ab der Verleihung'),
                'einheit': JsonSchema.string(enumValues: ['minuten', 'stunden', 'tage', 'wochen']),
              },
              required: ['art'],
            ),
            'aktivitaetsabschluss': JsonSchema.object(
              description: 'Kriterium: Abschluss von Aktivitäten mit Abschlussverfolgung; ohne Angabe kein Kriterium',
              properties: {
                'aktivitaeten': JsonSchema.array(items: cmidSchema, description: 'cmids aus kurs_uebersicht'),
                'verknuepfung': JsonSchema.string(enumValues: ['alle', 'eines'], description: 'Vorgabe: alle'),
                'frist': JsonSchema.string(description: 'Optional: abzuschließen bis JJJJ-MM-TT'),
                'beschreibung': JsonSchema.string(description: 'Optional: Text zum Kriterium'),
              },
              required: ['aktivitaeten'],
            ),
          },
          required: ['name', 'beschreibung', 'bild'],
        ),
      ),
    },
    pflicht: ['kurs', 'badges'],
    ausfuehren: (a) => createCourseBadges(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      badges: objekte(a['badges'], 'badges'),
      workFolder: arbeitsordner,
    ),
  );

  aufrufe.registrieren(
    server,
    'kursbadge_schalten',
    titel: 'Kursbadge ein- oder ausschalten',
    beschreibung:
        'Schaltet einen Badge eines Kurses ein (aktiv: true) oder aus (aktiv: false). Beim Einschalten verleiht Moodle '
        'sofort an alle Lernenden, die die Kriterien schon erfüllen, und kann sie benachrichtigen; beim Ausschalten '
        'bleiben bisherige Verleihungen. Ein Badge ohne Kriterium wird nicht eingeschaltet, ein archivierter nicht '
        'geschaltet. Namensprüfung, Freigabe auf „mittel“ und „alle“, Rückleseprobe (verified). Die Antwort nennt '
        'schon_verliehen (ja oder nein), nie eine Zahl.',
    parameter: {
      'kurs': kursSchema,
      'badge': JsonSchema.integer(description: 'Nummer des Badges aus kursbadges_lesen'),
      'name': JsonSchema.string(
        description: 'Der Name, wie ihn kursbadges_lesen jetzt nennt. Passt er nicht zur Nummer, geschieht nichts.',
      ),
      'aktiv': JsonSchema.boolean(description: 'true: einschalten, false: ausschalten'),
    },
    pflicht: ['kurs', 'badge', 'name', 'aktiv'],
    ausfuehren: (a) async => switchCourseBadge(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      badge: zahl(a, 'badge'),
      name: text(a, 'name'),
      active: a['aktiv'] == true
          ? true
          : a['aktiv'] == false
              ? false
              : throw MoodleFehler('aktiv muss true oder false sein.'),
    ),
  );

  final removalParameters = {
    'kurs': kursSchema,
    'badge': JsonSchema.integer(description: 'Nummer des Badges aus kursbadges_lesen'),
    'name': JsonSchema.string(
      description: 'Der Name, wie ihn kursbadges_lesen jetzt nennt. Passt er nicht zur Nummer, geschieht nichts.',
    ),
  };

  aufrufe.registrieren(
    server,
    'kursbadge_archivieren',
    titel: 'Kursbadge archivieren',
    beschreibung:
        'Archiviert einen Badge eines Kurses: Er wird nicht mehr verliehen, bisherige Verleihungen bleiben. Moodle hat '
        'keinen Knopf zurück; korrigieren lässt sich nur mit einer Kopie ohne die bisherigen Verleihungen. Der Weg für '
        'schon verliehene Badges. Namensprüfung, Freigabe auf „mittel“ und „alle“, Rückleseprobe (verified). Ein schon '
        'archivierter Badge wird nur gemeldet.',
    parameter: removalParameters,
    pflicht: ['kurs', 'badge', 'name'],
    zerstoerend: true,
    ausfuehren: (a) => archiveCourseBadge(moodle, freigaben,
        course: zahl(a, 'kurs'), badge: zahl(a, 'badge'), name: text(a, 'name')),
  );

  aufrufe.registrieren(
    server,
    'kursbadge_loeschen',
    titel: 'Kursbadge löschen',
    beschreibung:
        'Löscht einen Badge eines Kurses unwiderruflich, aber nur, wenn er ausgeschaltet, nicht archiviert und nie '
        'verliehen ist; sonst bricht das Werkzeug ab, ohne etwas zu senden (dann ausschalten oder archivieren). '
        'Verleihungen werden nie entfernt. Namensprüfung, Freigabe auf jeder Stufe, auch „keine“, Rückleseprobe '
        '(verified).',
    parameter: removalParameters,
    pflicht: ['kurs', 'badge', 'name'],
    zerstoerend: true,
    ausfuehren: (a) => deleteCourseBadge(moodle, freigaben,
        course: zahl(a, 'kurs'), badge: zahl(a, 'badge'), name: text(a, 'name')),
  );
}
