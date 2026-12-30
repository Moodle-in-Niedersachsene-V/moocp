import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/moodle_antwort.dart';
import '../../moodle/ratingallocate.dart';
import '../werkzeug_bereich.dart';

void ratingallocateRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final thema = JsonSchema.integer(
    description: 'Themennummer aus verteilung_themen_lesen',
  );
  aufrufe.registrieren(
    server,
    'verteilung_themen_lesen',
    titel: 'Themen der Gerechten Verteilung lesen',
    beschreibung:
        'Liest die Themen der Gerechten Verteilung mit Nummer, Titel, Beschreibung, Kapazität '
        'und Aktivstatus. Mit thema liest es zusätzlich die Felder und die Gruppennummern dieses Themas. '
        'Einzelwahlen und persönliche Zuteilungen bleiben gesperrt.',
    parameter: {'cmid': cmidSchema, 'thema': thema},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readRatingallocateTopics(
      moodle,
      zahl(a, 'cmid'),
      choice: zahlOder(a, 'thema'),
    ),
  );

  aufrufe.registrieren(
    server,
    'verteilung_thema_setzen',
    titel: 'Thema der Gerechten Verteilung pflegen',
    beschreibung:
        'Legt ein Thema mit Titel und Plätzen an, wenn thema fehlt. Ändert es am selben Kursmodul, '
        'wenn thema und bisheriger_titel angegeben sind. aktiv schaltet es ein oder aus. '
        'gruppen beschränkt das Thema auf vorhandene Kursgruppen (Nummern), eine leere Liste hebt die Beschränkung auf. '
        'loeschen löscht allein das genannte Thema und fragt auf jeder Stufe. Wenn frühere Wahlen nicht '
        'ausgeschlossen sind, muss die Lehrkraft den möglichen unwiederbringlichen Verlust zusätzlich bestätigen. '
        'verified stammt aus der Rückleseprobe. Die Zuteilung und Veröffentlichung erfolgen in Moodle.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'thema': thema,
      'bisheriger_titel': JsonSchema.string(
        description: 'Aktueller Titel laut Themenliste',
      ),
      'titel': JsonSchema.string(description: 'Titel des Themas'),
      'beschreibung': JsonSchema.string(
        description: 'HTML-Beschreibung (leer entfernt die Beschreibung)',
      ),
      'plaetze': JsonSchema.integer(description: 'Maximale Anzahl Plätze ab 0'),
      'aktiv': JsonSchema.boolean(
        description: 'Thema aktivieren oder deaktivieren',
      ),
      'gruppen': JsonSchema.array(
        items: JsonSchema.integer(),
        description:
            'Nummern vorhandener Kursgruppen, leer = ohne Gruppenbeschränkung',
      ),
      'loeschen': JsonSchema.boolean(
        description: 'Thema nach Freigabe löschen',
      ),
    },
    pflicht: ['cmid', 'name'],
    zerstoerend: true,
    ausfuehren: (a) {
      final groups = a['gruppen'];
      if (groups != null &&
          (groups is! List || groups.any((id) => id is! int))) {
        throw MoodleFehler('gruppen muss eine Liste von Gruppennummern sein.');
      }
      return writeRatingallocateTopic(
        moodle,
        freigaben,
        cmid: zahl(a, 'cmid'),
        name: text(a, 'name'),
        choice: zahlOder(a, 'thema'),
        previousTitle: a['bisheriger_titel'] as String?,
        title: a['titel'] as String?,
        description: a['beschreibung'] as String?,
        capacity: zahlOder(a, 'plaetze'),
        active: a['aktiv'] as bool?,
        groups: (groups as List?)?.cast<int>(),
        delete: a['loeschen'] == true,
      );
    },
  );
}
