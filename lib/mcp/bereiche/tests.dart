// Die Werkzeuge für Tests: Zusammenstellung lesen und ändern.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/test.dart';
import '../werkzeug_bereich.dart';

/// Meldet `test_lesen` und `test_aendern` an.
void testsRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;

  aufrufe.registrieren(
    server,
    'test_lesen',
    titel: 'Test lesen',
    beschreibung:
        'Liest die Zusammenstellung eines Tests (nie Ergebnisse): Plätze mit Seite, slotid, Typ, '
        'Name, Punkten und questionid, Summe der Punkte, Beste Bewertung, Fragen je Seite, ob die Fragen '
        'gemischt werden (je Testabschnitt), und Befunde '
        '(Beste Bewertung ungleich Summe, Fragen mit 0 Punkten, von Hand gesetzte Seiten, schon Versuche) '
        'und die Herkunft der Fragen (ohne Abzeichen: Bank eines Tests, vermutlich der eigenen; sonst geteilte Fragensammlung, in der Bankliste des Kurses oder nicht). '
        'Einstellungen des Tests: aktivitaet_lesen. Nur lesen.',
    parameter: {
      'cmid': JsonSchema.integer(
        description: 'cmid des Tests, die Zahl hinter mod/quiz/view.php?id=',
      ),
    },
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) async =>
        (await testLesen(moodle, zahl(a, 'cmid'), banken: true)).text(),
  );

  aufrufe.registrieren(
    server,
    'test_aendern',
    titel: 'Test ändern',
    beschreibung:
        'Ändert die Zusammenstellung eines Tests, alle Aktionen nach EINER Freigabe, danach '
        'zurückgelesen. aktionen, je {art, …}: frage_hinzufuegen {frage, seite?}; zufall_hinzufuegen '
        '{kategorie (id), anzahl, unterkategorien?, seite?}; entfernen {platz}; punkte {platz, wert}; '
        'verschieben {platz, hinter (slotid, 0 = an den Anfang), seite?}; reihenfolge {plaetze: alle slotids, '
        'seiten_egal?}; seiten {pro_seite (0 = eine Seite)}; beste_bewertung {wert oder "summe"}; mischen '
        '{an (true/false), abschnitt? (Testabschnitt aus test_lesen, nötig bei mehreren)}. Umsortieren '
        'stellt eine gleichmäßige Seitenaufteilung wieder her; von Hand gesetzte Umbrüche gehen dabei '
        'verloren (nur mit seiten_egal).',
    parameter: {
      'cmid': JsonSchema.integer(
        description: 'cmid des Tests, die Zahl hinter mod/quiz/view.php?id=',
      ),
      'name': nameSchema,
      'aktionen': JsonSchema.array(
        items: JsonSchema.object(additionalProperties: true),
        description: 'Aktionen',
      ),
    },
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => testAendern(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      aktionen: objekte(a['aktionen'], 'aktionen'),
    ),
  );
}
