// Die Werkzeuge für Voraussetzungen („Zugriff einschränken"): lesen und einzeln ändern (#566).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/voraussetzungen.dart';
import '../werkzeug_bereich.dart';

/// Meldet `voraussetzungen_lesen` und `voraussetzungen_setzen` an.
void voraussetzungenRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  // Without completion tracking on the instance (E47) there is no such condition.
  final completionCondition = bereich.offer.completionOff
      ? ''
      : 'abschluss {aktivitaet (Nummer, Name oder "vorige"), zustand (abgeschlossen | nicht_abgeschlossen | bestanden | '
          'nicht_bestanden)}; ';

  aufrufe.registrieren(
    server,
    'voraussetzungen_lesen',
    titel: 'Voraussetzungen lesen',
    beschreibung:
        'Zeigt die Voraussetzungen („Zugriff einschränken") einer Aktivität oder eines Abschnitts in Worten, '
        'mit Namen und Nummern, und jede Bedingung mit ihrer Stelle (1, 2.1 …), die voraussetzungen_setzen '
        'braucht. Dazu, was das Formular anbietet: die Bedingungsarten dieser Moodle-Instanz (auch aus Plugins) '
        'und die Nummern und Namen, die sie brauchen -- Gruppen, Gruppierungen, Bewertungen, Aktivitäten mit '
        'Abschluss, Profilfelder. Nie Mitglieder oder Werte von Personen; Namen von Gruppen und '
        'Gruppierungen mit Namensteilen von Teilnehmenden hält die App zurück (nur Nummer). Nur lesen.',
    parameter: {'kurs': kursSchema, 'cmid': cmidSchema, 'abschnitt_id': abschnittIdSchema},
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) => voraussetzungenLesen(
      moodle,
      kurs: zahl(a, 'kurs'),
      cmid: zahlOder(a, 'cmid'),
      abschnittId: zahlOder(a, 'abschnitt_id'),
    ),
  );

  aufrufe.registrieren(
    server,
    'voraussetzungen_setzen',
    titel: 'Voraussetzungen ändern',
    beschreibung:
        'Ändert einzelne Voraussetzungen einer Aktivität oder eines Abschnitts, nach Freigabe in der App und mit '
        'Rückleseprobe (verified). Alles, was nicht genannt ist, bleibt: vorhandene Bedingungen und Bedingungen '
        'unbekannter Arten (Plugins). Erst voraussetzungen_lesen: Es nennt die Stellen und die angebotenen Arten. '
        'operationen, der Reihe nach, je {aktion, …}: hinzufuegen {bedingung, in? (Stelle einer Menge, sonst '
        'oberste Ebene), anzeige? (grau | verborgen)} oder {menge: {op}, in?}; aendern {nr, bedingung} (die ganze '
        'neue Bedingung); entfernen {nr}; verknuepfung {nr? (Menge, sonst oberste Ebene), op (und | oder | nicht_und | '
        'nicht_oder), anzeige?}; anzeige {nr? (Bedingung der obersten Ebene bei und/nicht_oder, sonst ohne nr für alle), '
        'anzeige (grau = ausgegraut mit Hinweis, verborgen = ganz unsichtbar)}. bedingung, je {art, …}: '
        '${completionCondition}datum {richtung (ab | bis), zeit (Unix-Zeit oder ISO 8601 mit Zeitzone, etwa '
        '2026-12-24T08:00:00+01:00)}; bewertung {bewertung (Nummer oder Name), min?, max? (Prozent 0 bis 100, keine Punkte)}; gruppe {gruppe? (Nummer '
        'oder Name, ohne = irgendeine Gruppe)}; gruppierung {gruppierung (Nummer oder Name)}; profil {feld (Name oder '
        'Schlüssel), operator (isequalto | contains | doesnotcontain | startswith | endswith | isempty | isnotempty), '
        'wert?}; Arten aus Plugins nur als {roh: {type, …}}. Ein Name, der nicht eindeutig ist, bricht vor dem Schreiben ab. '
        'aendern mit rohem JSON bleibt möglich (availabilityconditionsjson), ersetzt aber den ganzen Baum.',
    parameter: {
      'kurs': kursSchema,
      'cmid': cmidSchema,
      'abschnitt_id': abschnittIdSchema,
      'name': nameSchema,
      'operationen': JsonSchema.array(
        items: JsonSchema.object(additionalProperties: true),
        description: 'Operationen, der Reihe nach',
      ),
    },
    pflicht: ['kurs', 'name', 'operationen'],
    zerstoerend: true,
    ausfuehren: (a) => voraussetzungenSetzen(
      moodle,
      freigaben,
      kurs: zahl(a, 'kurs'),
      cmid: zahlOder(a, 'cmid'),
      abschnittId: zahlOder(a, 'abschnitt_id'),
      name: text(a, 'name'),
      operationen: objekte(a['operationen'], 'operationen'),
    ),
  );
}
