// The tools for course badges ("Kursbadges", #584, #585, #588, #589).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/course_badge_create.dart';
import '../../moodle/course_badge_extras.dart';
import '../../moodle/course_badge_toggle.dart';
import '../../moodle/course_badges.dart';
import '../../moodle/moodle_zugang.dart';
import '../werkzeug_bereich.dart';

/// Registers `kursbadges_lesen`, `kursbadge_anlegen`, `kursbadge_schalten` and
/// `kursbadge_extras_aendern`.
void registerCourseBadges(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) = bereich;

  aufrufe.registrieren(
    server,
    'kursbadges_lesen',
    titel: 'Kursbadges lesen',
    beschreibung:
        'Liest die Badges eines Kurses: ohne badge die Liste mit Nummer, Name, Status, Kriterien in Kurzform und '
        'schon_verliehen (ja oder nein). Mit badge ein einzelner Badge, zusätzlich mit Beschreibung, Ablauf, '
        'ausführlichen Kriterien, Benachrichtigung, Empfehlung, Ausrichtungen (mit Nummer) und verwandten Badges. '
        'Keine Zahlen oder Namen zu Verleihungen, keine Angaben zur ausstellenden Stelle des Badges; '
        'Website-Badges nicht. Nur lesen.',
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

  aufrufe.registrieren(
    server,
    'kursbadge_extras_aendern',
    titel: 'Kursbadge: Empfehlung, Ausrichtung, verwandte Badges',
    beschreibung:
        'Trägt bei einem ausgeschalteten, nicht gesperrten Badge eines Kurses die Empfehlung ein oder ändert sie, fügt '
        'Ausrichtungen hinzu, ändert oder entfernt sie, und verknüpft oder löst verwandte Badges desselben Kurses (keine '
        'Website-Badges und keine Badges anderer Kurse). Alle Werte kommen aus dem Auftrag der Lehrkraft, nichts wird '
        'erraten. Eine Empfehlung kann Moodle nicht entfernen. Namensprüfung, Stand-Prüfung, eine Freigabe je Aufruf '
        '(auf „mittel“ und „alle“), Rückleseprobe (verified). Nach unklarem Ausgang nicht wiederholen, sondern mit '
        'kursbadges_lesen nachsehen.',
    parameter: {
      'kurs': kursSchema,
      'badge': JsonSchema.integer(description: 'Nummer des Badges aus kursbadges_lesen'),
      'name': JsonSchema.string(
        description: 'Der Name, wie ihn kursbadges_lesen jetzt nennt. Passt er nicht zur Nummer, geschieht nichts.',
      ),
      'empfehlung': JsonSchema.object(
        description: 'Eintragen (alle außer kommentar Pflicht) oder ändern (nur Genanntes)',
        properties: {
          'name': JsonSchema.string(description: 'Wer empfiehlt'),
          'email': JsonSchema.string(description: 'E-Mail-Adresse der empfehlenden Stelle'),
          'url': JsonSchema.string(description: 'Webseite der empfehlenden Stelle (http/https)'),
          'datum': JsonSchema.string(description: 'Datum der Empfehlung, JJJJ-MM-TT'),
          'nachweis_url': JsonSchema.string(description: 'Moodles „Claim ID“: Adresse zum Nachweis (http/https)'),
          'kommentar': JsonSchema.string(description: 'Optional; leerer Text entfernt ihn'),
        },
      ),
      'ausrichtungen': JsonSchema.array(
        description: 'Änderungen an Ausrichtungen',
        items: JsonSchema.object(
          properties: {
            'aktion': JsonSchema.string(enumValues: ['hinzufuegen', 'aendern', 'entfernen']),
            'id': JsonSchema.integer(description: 'bei aendern und entfernen: Nummer aus kursbadges_lesen'),
            'bisheriger_name': JsonSchema.string(description: 'bei aendern und entfernen: der jetzige Name'),
            'name': JsonSchema.string(description: 'Name des Ziels'),
            'url': JsonSchema.string(description: 'Adresse des Ziels (http/https)'),
            'rahmen': JsonSchema.string(description: 'Rahmen (Framework)'),
            'code': JsonSchema.string(description: 'Zielcode'),
            'beschreibung': JsonSchema.string(description: 'Reiner Text'),
          },
          required: ['aktion'],
        ),
      ),
      'verwandte_hinzufuegen': JsonSchema.array(
        description: 'Nummern von Badges desselben Kurses',
        items: JsonSchema.integer(),
      ),
      'verwandte_entfernen': JsonSchema.array(
        description: 'Verwandtschaften lösen (der Badge selbst bleibt)',
        items: JsonSchema.object(
          properties: {
            'badge': JsonSchema.integer(description: 'Nummer des verwandten Badges'),
            'name': JsonSchema.string(description: 'sein jetziger Name'),
          },
          required: ['badge', 'name'],
        ),
      ),
    },
    pflicht: ['kurs', 'badge', 'name'],
    ausfuehren: (a) => changeCourseBadgeExtras(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      badge: zahl(a, 'badge'),
      name: text(a, 'name'),
      args: a,
    ),
  );
}
