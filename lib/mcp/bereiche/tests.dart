// Die Werkzeuge für Tests: Zusammenstellung und Gruppenüberschreibungen.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/gruppenueberschreibung.dart';
import '../../moodle/test.dart';
import '../werkzeug_bereich.dart';

/// Meldet `test_lesen`, `test_aendern` und die drei Werkzeuge für
/// Gruppenüberschreibungen an.
void testsRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;

  aufrufe.registrieren(
    server,
    'test_lesen',
    titel: 'Test lesen',
    beschreibung:
        'Liest die Zusammenstellung eines Tests (nie Ergebnisse): Plätze mit Seite, slotid, Typ, '
        'Name, Punkten und questionid, Summe der Punkte, Beste Bewertung, Fragen je Seite, ob die Fragen '
        'gemischt werden (je Testabschnitt, mit Überschrift und erster Seite), ob eine Frage erst nach der vorigen '
        'beantwortbar ist, und Befunde '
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
        'seiten_egal?; nur bei EINEM Testabschnitt}; seiten {pro_seite (0 = eine Seite)}; '
        'seitenumbruch {platz (Umbruch HINTER diesem Platz), an (true/false)}; abschnitt_anlegen {seite (ab 2, '
        'Testabschnitte beginnen am Seitenanfang), name}; abschnitt_umbenennen {abschnitt, name (jetzige '
        'Überschrift, ohne: leer), neuer_name}; abschnitt_loeschen {abschnitt, name} (Fragen bleiben, der erste '
        'ist nicht löschbar); bedingung {platz, an} (erst nach der vorigen Frage beantwortbar); beste_bewertung {wert oder "summe"}; mischen '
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

  final cmid = JsonSchema.integer(
    description: 'cmid des Tests, die Zahl hinter mod/quiz/view.php?id=',
  );
  final gruppe = JsonSchema.string(
    description: 'Gruppe: genauer Name oder Nummer (aus test_ueberschreibungen_lesen oder gruppierungen_lesen). '
        'Nie eine einzelne Person.',
  );

  aufrufe.registrieren(
    server,
    'test_ueberschreibungen_lesen',
    titel: 'Gruppenüberschreibungen eines Tests lesen',
    beschreibung:
        'Liest die Überschreibungen eines Tests für GRUPPEN: je Gruppe die abweichenden und die geltenden Werte '
        '(Zeiten, Zeitbegrenzung, Versuche, Kennwort), die Testeinstellungen und die Gruppen zur Wahl. '
        'Überschreibungen für einzelne Personen liest die App nicht (Datenschutz). Trägt ein Gruppenname einen '
        'Namensteil von Teilnehmenden, steht nur die Nummer da („Name zurückgehalten“). Nur lesen.',
    parameter: {'cmid': cmid},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => gruppenueberschreibungenText(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'test_ueberschreibung_setzen',
    titel: 'Gruppenüberschreibung eines Tests setzen',
    beschreibung:
        'Legt für eine GRUPPE eine Überschreibung eines Tests an oder ändert sie, etwa mehr Zeit: nach Freigabe, '
        'danach zurückgelesen. Nur die angegebenen Werte ändern sich; ein Wert gleich der Testeinstellung '
        'entfernt die Abweichung. „aus", 0 Minuten und ein leeres Kennwort gehen nur, wenn der Test dort selbst '
        'keinen Wert hat (sonst erbte die Gruppe die Testeinstellung). Überschreibungen für einzelne Personen gibt es nicht (Datenschutz); die macht '
        'die Lehrkraft in Moodle.',
    parameter: {
      'cmid': cmid,
      'name': nameSchema,
      'gruppe': gruppe,
      'timeopen': JsonSchema.string(description: 'Test öffnet: „JJJJ-MM-TT SS:MM" oder „aus"'),
      'timeclose': JsonSchema.string(description: 'Test schließt: „JJJJ-MM-TT SS:MM" oder „aus"'),
      'timelimit': JsonSchema.integer(description: 'Zeitbegrenzung in Minuten, 0 = keine'),
      'attempts': JsonSchema.integer(description: 'Erlaubte Versuche 1 bis 10, 0 = unbegrenzt'),
      'password': JsonSchema.string(description: 'Kennwort des Tests für die Gruppe, leer = keins'),
    },
    pflicht: ['cmid', 'name', 'gruppe'],
    zerstoerend: true,
    ausfuehren: (a) => gruppenueberschreibungSetzen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      gruppe: text(a, 'gruppe'),
      neu: verlangteWerte(
        oeffnet: a['timeopen'] as String?,
        schliesst: a['timeclose'] as String?,
        zeitbegrenzung: a['timelimit'],
        versuche: zahlOder(a, 'attempts'),
        kennwort: a['password'] as String?,
      ),
    ),
  );

  aufrufe.registrieren(
    server,
    'test_ueberschreibung_loeschen',
    titel: 'Gruppenüberschreibung eines Tests löschen',
    beschreibung:
        'Entfernt die Überschreibung einer GRUPPE in einem Test, nach Freigabe; danach gelten für die Gruppe '
        'wieder die Testeinstellungen. Überschreibungen für einzelne Personen fasst die App nicht an.',
    parameter: {'cmid': cmid, 'name': nameSchema, 'gruppe': gruppe},
    pflicht: ['cmid', 'name', 'gruppe'],
    zerstoerend: true,
    ausfuehren: (a) => gruppenueberschreibungLoeschen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      gruppe: text(a, 'gruppe'),
    ),
  );
}
