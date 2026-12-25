// Die Werkzeuge für Bücher und ihre Kapitel.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/buch.dart';
import '../../moodle/moodle_antwort.dart';
import '../werkzeug_bereich.dart';

/// Meldet die Werkzeuge zum Lesen und Ordnen von Büchern und zum
/// Anlegen, Löschen und Verschieben ihrer Kapitel an.
void buecherRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) =
      bereich;

  final buchCmid = JsonSchema.integer(
    description: 'cmid des Buchs, die Zahl hinter mod/book/view.php?id=',
  );
  final kapitelId = JsonSchema.integer(
    description: 'id des Kapitels (aus buch_lesen, „[id …]")',
  );
  final kapitelTitel = JsonSchema.string(
    description:
        'Der Titel des Kapitels, wie er jetzt dasteht (aus buch_lesen). Passt er nicht zur id, '
        'bricht das Werkzeug ab, bevor etwas geschieht.',
  );

  aufrufe.registrieren(
    server,
    'buch_lesen',
    titel: 'Buch lesen',
    beschreibung:
        'Liest alle Kapitel eines Buchs, auch verborgene (gekennzeichnet): Reihenfolge, Ebene und id, und jedes Kapitel '
        'vollständig wie aktivitaet_lesen in buch-<cmid>/kapitel-<id>/ (content_editor.html, dateien/, '
        'einstellungen.json), mit Übersicht je Kapitel. Ein Kapitel ändern: dort bearbeiten, dann '
        'aendern(ordner des Kapitels). Nur lesen.',
    parameter: {'cmid': buchCmid},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => buchLesen(moodle, zahl(a, 'cmid'), arbeitsordner),
  );

  aufrufe.registrieren(
    server,
    'buchkapitel_anlegen',
    codeAusnahme: true,
    titel: 'Buchkapitel anlegen',
    beschreibung:
        'Legt ein Kapitel oder Unterkapitel an -- am Ende oder hinter einem Kapitel --, mit '
        'Inhalt aus einem Ordner (content_editor.html, Bilder und interaktive Elemente in dateien/ wie bei aktivitaet_anlegen). '
        'Ist das Buch für Lernende sichtbar, nur nach Freigabe (das Kapitel erscheint sofort). Liest '
        'danach zurück und prüft Position und Ebene.',
    parameter: {
      'cmid': buchCmid,
      'titel': JsonSchema.string(description: 'Titel des neuen Kapitels'),
      'nach_kapitel_id': JsonSchema.integer(
        description: 'Optional: hinter dieses Kapitel; sonst ans Ende',
      ),
      'unterkapitel': JsonSchema.boolean(
        description: 'true = Unterkapitel des vorangehenden Kapitels',
      ),
      'ordner': JsonSchema.string(
        description: 'Optional: Ordner mit content_editor.html',
      ),
    },
    pflicht: ['cmid', 'titel'],
    ausfuehren: (a) => buchkapitelAnlegen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      titel: text(a, 'titel'),
      arbeitsordner: arbeitsordner,
      nachKapitelId: zahlOder(a, 'nach_kapitel_id'),
      unterkapitel: a['unterkapitel'] == true,
      ordner: a['ordner'] as String?,
    ),
  );

  aufrufe.registrieren(
    server,
    'buchkapitel_loeschen',
    titel: 'Buchkapitel löschen',
    beschreibung:
        'Löscht ein Kapitel -- ein Hauptkapitel samt seinen Unterkapiteln -- nur nach Freigabe. '
        'Liest danach die Kapitel neu.',
    parameter: {
      'cmid': buchCmid,
      'kapitel_id': kapitelId,
      'titel': kapitelTitel,
    },
    pflicht: ['cmid', 'kapitel_id', 'titel'],
    zerstoerend: true,
    ausfuehren: (a) => buchkapitelLoeschen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      kapitelId: zahl(a, 'kapitel_id'),
      titel: text(a, 'titel'),
    ),
  );

  aufrufe.registrieren(
    server,
    'buchkapitel_verschieben',
    titel: 'Buchkapitel verschieben',
    beschreibung:
        'Verschiebt ein Kapitel schrittweise nach oben oder unten, nur nach Freigabe. Ein '
        'Hauptkapitel wandert als Block mit seinen Unterkapiteln. Ein Unterkapitel wechselt dabei in '
        'Moodle stillschweigend den Elternteil, und an erster Stelle wird es zum Hauptkapitel -- das '
        'Werkzeug bricht vorher ab, es sei denn, elternwechsel_ok bzw. zu_hauptkapitel_ok. Die '
        'Hauptkapitel insgesamt ordnet buch_ordnen.',
    parameter: {
      'cmid': buchCmid,
      'kapitel_id': kapitelId,
      'titel': kapitelTitel,
      'richtung': JsonSchema.string(
        enumValues: ['hoch', 'runter'],
        description: 'Richtung',
      ),
      'schritte': JsonSchema.integer(
        description: 'Optional: Anzahl der Schritte, Standard 1',
      ),
      'elternwechsel_ok': JsonSchema.boolean(
        description: 'Unterkapitel darf unter ein anderes Kapitel wandern',
      ),
      'zu_hauptkapitel_ok': JsonSchema.boolean(
        description: 'Unterkapitel darf zum Hauptkapitel werden',
      ),
    },
    pflicht: ['cmid', 'kapitel_id', 'titel', 'richtung'],
    zerstoerend: true,
    ausfuehren: (a) => buchkapitelVerschieben(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      kapitelId: zahl(a, 'kapitel_id'),
      titel: text(a, 'titel'),
      hoch: a['richtung'] == 'hoch',
      schritte: zahlOder(a, 'schritte') ?? 1,
      elternwechselOk: a['elternwechsel_ok'] == true,
      zuHauptkapitelOk: a['zu_hauptkapitel_ok'] == true,
    ),
  );

  aufrufe.registrieren(
    server,
    'buchkapitel_sichtbarkeit_setzen',
    titel: 'Buchkapitel verbergen oder zeigen',
    beschreibung:
        'Macht ein Kapitel für Lernende sichtbar oder verbirgt es, nur nach Freigabe in der App. '
        'Liest zuerst und ändert nur, wenn der Zustand abweicht; liest danach zurück (verified). Ein '
        'Kapitel nimmt seine Unterkapitel mit, die Freigabe nennt sie. Beim Zeigen verbirgt die App '
        'wieder, was beim Verbergen schon einzeln verborgen war -- nur, wenn sie das Kapitel selbst '
        'verborgen hat (solange sie läuft); sonst werden alle sichtbar, und die Freigabe sagt das. Ein '
        'Unterkapitel unter einem verborgenen Kapitel lässt sich nicht zeigen.',
    parameter: {
      'cmid': buchCmid,
      'kapitel_id': kapitelId,
      'titel': kapitelTitel,
      'sichtbar': JsonSchema.boolean(description: 'true = sichtbar, false = verborgen'),
    },
    pflicht: ['cmid', 'kapitel_id', 'titel', 'sichtbar'],
    zerstoerend: true,
    ausfuehren: (a) => buchkapitelSichtbarkeitSetzen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      kapitelId: zahl(a, 'kapitel_id'),
      titel: text(a, 'titel'),
      sichtbar: a['sichtbar'] == true,
    ),
  );

  aufrufe.registrieren(
    server,
    'buch_ordnen',
    titel: 'Buch ordnen',
    beschreibung:
        'Bringt die Hauptkapitel eines Buchs in eine Wunschreihenfolge; Unterkapitel wandern '
        'mit ihrem Hauptkapitel. Nur nach Freigabe. Prüft danach Reihenfolge UND Hierarchie.',
    parameter: {
      'cmid': buchCmid,
      'reihenfolge': JsonSchema.array(
        items: JsonSchema.integer(),
        description: 'ids aller Hauptkapitel in der gewünschten Reihenfolge',
      ),
    },
    pflicht: ['cmid', 'reihenfolge'],
    zerstoerend: true,
    ausfuehren: (a) async {
      final r = a['reihenfolge'];
      if (r is! List) {
        throw MoodleFehler(
          'reihenfolge muss eine Liste von Kapitel-ids sein.',
        );
      }
      return buchOrdnen(
        moodle,
        freigaben,
        cmid: zahl(a, 'cmid'),
        reihenfolge: [for (final x in r) (x as num).toInt()],
      );
    },
  );
}
