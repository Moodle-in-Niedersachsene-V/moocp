// The tools for course badges ("Kursbadges", #584, #585, #586, #588, #589, #590).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/course_badge_archive_delete.dart';
import '../../moodle/course_badge_create.dart';
import '../../moodle/course_badge_edit.dart';
import '../../moodle/course_badge_extras.dart';
import '../../moodle/course_badge_toggle.dart';
import '../../moodle/course_badges.dart';
import '../../moodle/moodle_antwort.dart';
import '../werkzeug_bereich.dart';

const _badgeSchema = 'Nummer des Badges aus kursbadges_lesen desselben Kurses';
const _nameSchema = 'Der Name, wie er jetzt in Moodle steht (aus kursbadges_lesen). Passt er nicht zur Nummer, bricht das '
    'Werkzeug ab, bevor etwas geschieht.';

JsonSchema _expirySchema(String description) => JsonSchema.object(
      description: description,
      properties: {
        'art': JsonSchema.string(enumValues: ['nie', 'fest', 'relativ']),
        'datum': JsonSchema.string(description: 'bei fest: JJJJ-MM-TT, in der Zukunft'),
        'dauer': JsonSchema.integer(description: 'bei relativ: Anzahl ab der Verleihung'),
        'einheit': JsonSchema.string(enumValues: ['minuten', 'stunden', 'tage', 'wochen']),
      },
      required: ['art'],
    );

JsonSchema _criterionSchema(String description) => JsonSchema.object(
      description: description,
      properties: {
        'aktivitaeten': JsonSchema.array(items: cmidSchema, description: 'cmids aus kurs_uebersicht'),
        'verknuepfung': JsonSchema.string(enumValues: ['alle', 'eines'], description: 'Vorgabe: alle'),
        'frist': JsonSchema.string(description: 'Optional: abzuschließen bis JJJJ-MM-TT'),
        'beschreibung': JsonSchema.string(description: 'Optional: Text zum Kriterium'),
      },
      required: ['aktivitaeten'],
    );

JsonSchema _method(String description) =>
    JsonSchema.string(enumValues: ['alle', 'eines'], description: description);

JsonSchema get _text => JsonSchema.string(description: 'Optional: Text zum Kriterium');

/// The criteria and how they combine, for creating and for changing (#587).
/// Without [completion] (switched off on the instance, E47) the two criteria
/// that need it are not offered.
Map<String, JsonSchema> _criteriaSchemas(String activity, {required String overall, required bool completion}) => {
      if (completion) 'aktivitaetsabschluss': _criterionSchema(activity),
      if (completion) 'kursabschluss': JsonSchema.object(
        description: 'Kriterium: Abschluss dieses Kurses (Abschlussverfolgung im Kurs nötig)',
        properties: {
          'mindestbewertung': JsonSchema.integer(description: 'Optional: Kursbewertung ab diesem Wert'),
          'frist': JsonSchema.string(description: 'Optional: abzuschließen bis JJJJ-MM-TT'),
          'beschreibung': _text,
        },
      ),
      'andere_badges': JsonSchema.object(
        description: 'Kriterium: andere Badges; nur eingeschaltete Badges desselben Kurses',
        properties: {
          'badges': JsonSchema.array(items: JsonSchema.integer(), description: 'Nummern aus kursbadges_lesen'),
          'verknuepfung': _method('Vorgabe: alle'),
          'beschreibung': _text,
        },
        required: ['badges'],
      ),
      'vergabe_von_hand': JsonSchema.object(
        description: 'Kriterium: Vergabe von Hand durch eine Rolle. Verliehen wird weiterhin nur in Moodle.',
        properties: {
          'rollen': JsonSchema.array(
              items: JsonSchema.string(),
              description: 'Rollennamen, wie Moodle sie im Formular nennt, oder deren Nummern als Text; '
                  'ein unbekannter Name nennt die angebotenen Rollen'),
          'verknuepfung': _method('Vorgabe: alle'),
          'beschreibung': _text,
        },
        required: ['rollen'],
      ),
      'gesamt_verknuepfung': _method(overall),
    };

/// Registers `kursbadges_lesen`, `kursbadge_anlegen`, `kursbadge_aendern`,
/// `kursbadge_kopieren`, `kursbadge_schalten`,
/// `kursbadge_extras_aendern`, `kursbadge_archivieren` and `kursbadge_loeschen`.
void registerCourseBadges(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) = bereich;
  final completion = !bereich.offer.completionOff;
  // The criteria as the descriptions name them.
  final completionCriteria = completion ? 'Aktivitätsabschluss, Kursabschluss, ' : '';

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
        'Ablauf und auf Wunsch Kriterien: ${completionCriteria}andere Badges, Vergabe von Hand. Die Angaben zur ausstellenden Stelle kommen aus den '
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
            'ablauf': _expirySchema('Ohne Angabe: läuft nie ab'),
            ..._criteriaSchemas(
              'Kriterium: Abschluss von Aktivitäten mit Abschlussverfolgung',
              overall: 'Bei mindestens zwei Kriterien: alle oder eines davon; Vorgabe von Moodle: alle',
              completion: completion,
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
    'kursbadge_aendern',
    titel: 'Kursbadge ändern',
    beschreibung:
        'Ändert einen ausgeschalteten, nie verliehenen Badge eines Kurses: Name, Beschreibung, Bild (aus dem '
        'Arbeitsordner), Ablauf, Benachrichtigung und die Kriterien ${completionCriteria}andere Badges '
        'und Vergabe von Hand (ändern, hinzufügen oder entfernen) samt ihrer Gesamt-Verknüpfung. Nur Angegebenes '
        'ändert sich; ein Kriterium wird als Ganzes ersetzt. Aktive oder gesperrte Badges '
        'bleiben unverändert, die Antwort nennt den Weg (ausschalten oder kursbadge_kopieren). name ist der Name, wie '
        'er jetzt in Moodle steht. Freigabe auf den Stufen „mittel“ und „alle“; hat sich der Badge seit dem Lesen '
        'geändert, wird nichts geschrieben. Rückleseprobe (verified); das Bild wird nicht zurückgelesen (nicht '
        'geprüft). Die Angaben zur ausstellenden Stelle bleiben, wie sie sind.',
    parameter: {
      'kurs': kursSchema,
      'badge': JsonSchema.integer(description: _badgeSchema),
      'name': JsonSchema.string(description: _nameSchema),
      'neuer_name': JsonSchema.string(description: 'Neuer Name des Badges'),
      'beschreibung': JsonSchema.string(description: 'Neue Beschreibung als reiner Text'),
      'bild': JsonSchema.string(description: 'Neue Bilddatei im Arbeitsordner (PNG, JPG, GIF; höchstens 256 KB)'),
      'ablauf': _expirySchema('Neuer Ablauf'),
      'benachrichtigung': JsonSchema.object(
        description: 'Nachricht an Empfänger und Häufigkeit der Nachricht an den Ersteller; nur Angegebenes ändert sich',
        properties: {
          'betreff': JsonSchema.string(),
          'text': JsonSchema.string(description: 'Nachricht als reiner Text, Leerzeilen trennen Absätze'),
          'html': JsonSchema.string(
              description: 'Statt text, für Links: die Nachricht als HTML; Platzhalter wie %badgename% bleiben'),
          'anhang': JsonSchema.boolean(description: 'Badge als Anhang, soweit die Instanz es anbietet'),
          'haeufigkeit': JsonSchema.string(
              enumValues: ['nie', 'immer', 'taeglich', 'woechentlich', 'monatlich'],
              description: 'Benachrichtigung an den Ersteller'),
        },
      ),
      ..._criteriaSchemas('Kriterium Aktivitätsabschluss neu festlegen',
          overall: 'Alle oder eines der Kriterien (ab zwei Kriterien)', completion: completion),
      for (final (name, label) in const [
        ('aktivitaetsabschluss', 'Aktivitätsabschluss'),
        ('kursabschluss', 'Kursabschluss'),
        ('andere_badges', 'Andere Badges'),
        ('vergabe_von_hand', 'Vergabe von Hand'),
      ])
        '${name}_entfernen': JsonSchema.boolean(description: 'true = das Kriterium $label entfernen'),
    },
    pflicht: ['kurs', 'badge', 'name'],
    zerstoerend: true,
    ausfuehren: (a) => editCourseBadge(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      badge: zahl(a, 'badge'),
      name: text(a, 'name'),
      arguments: a,
      workFolder: arbeitsordner,
    ),
  );

  aufrufe.registrieren(
    server,
    'kursbadge_kopieren',
    titel: 'Kursbadge kopieren',
    beschreibung:
        'Kopiert einen Badge eines Kurses, etwa um einen gesperrten (schon verliehenen) zu korrigieren: Es entsteht ein '
        'neuer, ausgeschalteter Badge ohne Verleihungen mit den Angaben und Kriterien des alten; der alte bleibt. '
        'Empfehlung, Ausrichtungen und verwandte Badges kopiert Moodle nicht mit. '
        'Danach kursbadge_aendern auf die Kopie. name ist der Name, wie er jetzt in Moodle steht. Freigabe nur auf der '
        'Stufe „alle“. Rückleseprobe (verified). Nach unklarem Ausgang nicht wiederholen, sondern mit '
        'kursbadges_lesen nachsehen.',
    parameter: {
      'kurs': kursSchema,
      'badge': JsonSchema.integer(description: _badgeSchema),
      'name': JsonSchema.string(description: _nameSchema),
    },
    pflicht: ['kurs', 'badge', 'name'],
    ausfuehren: (a) => copyCourseBadge(
      moodle,
      freigaben,
      course: zahl(a, 'kurs'),
      badge: zahl(a, 'badge'),
      name: text(a, 'name'),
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
