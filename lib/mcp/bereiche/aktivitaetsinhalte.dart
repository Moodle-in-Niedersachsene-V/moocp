// Die Werkzeuge für Inhalte einzelner Aktivitäten: Fortschrittsliste, Wiki,
// Board, Kanban, Befragung und Bewertungsschema lesen und ändern.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/befragung.dart';
import '../../moodle/feedback_questions.dart';
import '../../moodle/lesson_pages.dart';
import '../../moodle/bewertung.dart';
import '../../moodle/board.dart';
import '../../moodle/fortschrittsliste.dart';
import '../../moodle/wiki.dart';
import '../werkzeug_bereich.dart';

/// Meldet die Werkzeuge für Fortschrittsliste, Wiki, Board, Kanban, Befragung
/// und Bewertungsschema an.
void aktivitaetsinhalteRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final ao = bereich.arbeitsordner;
  final cmidDer = JsonSchema.integer(
    description: 'cmid der Aktivität, die Zahl hinter mod/<typ>/view.php?id=',
  );
  final aktionenSchema = JsonSchema.array(
    items: JsonSchema.object(additionalProperties: true),
    description: 'Aktionen',
  );

  aufrufe.registrieren(
    server,
    'fortschrittsliste_lesen',
    titel: 'Fortschrittsliste lesen',
    beschreibung:
        'Liest die Einträge einer Fortschrittsliste (id, Text, Pflicht/optional/Überschrift, Tiefe, Fälligkeitsdatum, '
        'Link), auch die aus Kursaktivitäten übernommenen (mit der Nummer der Aktivität und ob sie ausgeblendet '
        'sind) -- nie, wer abgehakt hat. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => fortschrittslisteLesen(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'fortschrittsliste_aendern',
    titel: 'Fortschrittsliste ändern',
    beschreibung:
        'Ändert Einträge nach EINER Freigabe (bestehende Einträge behalten ihre id und damit den Lernfortschritt). '
        'aktionen, je {art, …}: neu {text, link?, tiefe?, zustand? (pflicht, optional, ueberschrift), faellig? '
        '(JJJJ-MM-TT)}; aendern {eintrag, text?, link? ("" entfernt), faellig? (JJJJ-MM-TT, "" entfernt, weggelassen '
        'behält)}; block_verschieben {eintrag, vor? | nach?} (Eintrag samt tiefer eingerückten Einträgen); loeschen, '
        'hoch, runter, einruecken, ausruecken, pflicht, optional, ueberschrift {eintrag}. Aus Kursaktivitäten '
        'übernommene Einträge: ausblenden und einblenden {eintraege: [Nummern]} (gebündelt; nimmt sie nur aus der '
        'Liste, die Aktivität bleibt; eine Überschrift nimmt ihre Einträge mit), pflicht und optional; löschen, '
        'ändern und verschieben geht bei ihnen nicht.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => fortschrittslisteAendern(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      aktionen: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'wiki_lesen',
    titel: 'Wiki lesen',
    beschreibung:
        'Liest ein gemeinsames Wiki: alle Seiten (Ansicht) nach wiki-<cmid>/seite-<pageid>.html, dazu das '
        'Verweisnetz: tote Verweise (Seite gelöscht, führen zu HTTP 404), nie angelegte Titel, verwaiste Seiten. '
        'Nie, wer was geschrieben hat; persönliche Wikis und Wikis im Gruppenmodus gar nicht. Nur lesen. '
        'Die pageid aus einem Seitenlink (view.php?pageid=) ist keine cmid – dann nach dem Link zum Wiki fragen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => wikiLesen(moodle, zahl(a, 'cmid'), ao),
  );

  aufrufe.registrieren(
    server,
    'wikiseite_schreiben',
    codeAusnahme: true,
    titel: 'Wikiseite schreiben',
    beschreibung:
        'Legt eine Wikiseite an oder ersetzt ihren Inhalt aus einer HTML-Datei im Arbeitsordner; Verweise '
        'auf andere Seiten als [[Titel]]. Ersetzen nur nach Freigabe (ersetzt auch, was andere schrieben); Anlegen '
        'in einem sichtbaren Wiki ebenfalls. Die erste Seite muss den Startseitentitel des Wikis tragen. '
        'Bilder und Dateien im Text (@@PLUGINFILE@@/name) liegen in dateien/ neben der HTML-Datei; alle Seiten '
        'des Wikis teilen eine Dateiablage, also eindeutige Namen wählen: Eine Datei, die schon eine Seite '
        'einbindet, bleibt, und eine mit anderem Inhalt ersetzt sie für jede Seite (Freigabe ab „mittel"). '
        'Kein <iframe>: Moodle entfernt jeden Rahmen in einer Wikiseite, die App weist ihn ab.',
    parameter: {
      'cmid': cmidDer,
      'titel': JsonSchema.string(
        description: 'Titel der Seite (vorhanden = ersetzen, sonst neu)',
      ),
      'datei': JsonSchema.string(description: 'HTML-Datei im Arbeitsordner'),
    },
    pflicht: ['cmid', 'titel', 'datei'],
    zerstoerend: true,
    ausfuehren: (a) => wikiseiteSchreiben(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      titel: text(a, 'titel'),
      datei: text(a, 'datei'),
      arbeitsordner: ao,
    ),
  );

  aufrufe.registrieren(
    server,
    'wikiseite_loeschen',
    titel: 'Wikiseite löschen',
    beschreibung: 'Löscht eine Wikiseite (nicht die Startseite) nach Freigabe; nennt die Seiten, die darauf verweisen.',
    parameter: {
      'cmid': cmidDer,
      'seite': JsonSchema.integer(description: 'pageid'),
      'titel': JsonSchema.string(
        description: 'Titel der Seite, wie er jetzt dasteht',
      ),
    },
    pflicht: ['cmid', 'seite', 'titel'],
    zerstoerend: true,
    ausfuehren: (a) => wikiseiteLoeschen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      pageid: zahl(a, 'seite'),
      titel: text(a, 'titel'),
    ),
  );

  aufrufe.registrieren(
    server,
    'board_lesen',
    titel: 'Board lesen',
    beschreibung: 'Liest die Spalten eines Boards; Notizen anderer werden nur gezählt, eigene mit id gezeigt. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => boardLesen(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'board_aendern',
    titel: 'Board ändern',
    beschreibung:
        'Ändert ein Board nach EINER Freigabe. aktionen: spalte_neu {name}; spalte_umbenennen {spalte, name}; '
        'spalte_loeschen {spalte, mit_notizen?}; spalte_verschieben {spalte, position}; spalte_sperren {spalte, '
        'gesperrt}; notiz_neu {spalte, titel, inhalt}; notiz_aendern {notiz, titel?, inhalt?}; notiz_loeschen {notiz} '
        '-- nur eigene Notizen.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => boardAendern(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      aktionen: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'kanban_lesen',
    titel: 'Kanban lesen',
    beschreibung: 'Liest Spalten und Karten des gemeinsamen Kanban-Boards -- ohne Ersteller und Zuweisungen. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => kanbanLesen(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'kanban_aendern',
    titel: 'Kanban ändern',
    beschreibung:
        'Ändert das Kanban-Board nach EINER Freigabe. aktionen: spalte_neu {titel, nach?}; spalte_umbenennen '
        '{spalte, titel}; spalte_loeschen {spalte, mit_karten?}; spalte_verschieben {spalte, nach}; karte_neu {spalte, '
        'titel, beschreibung?}; karte_aendern {karte, titel?, beschreibung?}; karte_loeschen {karte}; karte_verschieben '
        '{karte, spalte, nach?}.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => kanbanAendern(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      aktionen: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'befragung_lesen',
    titel: 'Befragung lesen',
    beschreibung: 'Liest die Fragen einer Befragung (questionnaire): id, Typ, Text, Pflicht, Optionen und Bedingungen -- '
        'nie Antworten, Antwortende, Auswertungen oder deren Zahl. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readQuestionnaire(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'befragung_aendern',
    titel: 'Befragung ändern',
    beschreibung:
        'Ändert die Fragen einer Befragung nach EINER Freigabe (Einstellungen: aendern). aktionen, je {art, …}: '
        'frage_neu {typ, text, pflicht?, kurzname?, …} (ans Ende); frage_aendern {frage, …} (Typ bleibt); loeschen '
        '{frage} (in den Löschbereich); ordnen {reihenfolge: [alle ids]} (allein). typ und Zusatzangaben: ja_nein; '
        'text {breite?, max_zeichen?}; absatz {zeilen? 5…40}; auswahl_eine {optionen}; auswahl_mehrere {optionen, '
        'mindestens?, hoechstens?}; dropdown {optionen}; skala {optionen (Aussagen), stufen? oder beschriftungen}; '
        'zahl {stellen?, nachkommastellen?}; datum; zwischentext; seitenumbruch. text ist Text oder HTML. Gibt es '
        'schon Antworten, legt die App nur neue Fragen an: nichts ändern, ordnen, löschen. Bedingte Fragen werden '
        'nicht geändert.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => changeQuestionnaire(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      actions: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'feedback_lesen',
    titel: 'Feedback lesen',
    beschreibung: 'Liest die Fragen eines Feedbacks (mod_feedback): id, Typ, Text, Pflicht, Optionen und Bedingungen -- '
        'nie Antworten, Antwortende, Auswertungen oder deren Zahl. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readFeedbackQuestions(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'feedback_aendern',
    titel: 'Feedback-Fragen ändern',
    beschreibung:
        'Ändert die Fragen eines Feedbacks nach EINER Freigabe (Einstellungen: aendern). aktionen, je {art, …}: '
        'frage_neu {typ, text, kurzname?, pflicht?, …} (ans Ende); frage_aendern {frage, …} (Typ bleibt); loeschen '
        '{frage} (endgültig); ordnen {reihenfolge: [alle ids]} (allein). typ und Zusatzangaben: auswahl {optionen, '
        'darstellung? einfach|mehrfach|auswahlliste, waagerecht?, keine_angabe?, leere_ignorieren?}; skala {optionen: '
        '[{wert, text}], darstellung? einfach|auswahlliste, …}; zahl {von?, bis?}; text {breite? 5…255, max_zeichen?}; '
        'absatz {breite? 5…80, hoehe? 5…40}; info {art_der_angabe: kurs|kursbereich|zeitpunkt (nur nicht anonym)} (ohne pflicht); '
        'beschriftung (text ist Text oder HTML, ohne kurzname und pflicht); seitenumbruch. Gibt es eine Abgabe oder '
        'einen Seitenumbruch, löscht die App keine Frage (außer beschriftung) und ändert weder optionen, darstellung '
        'noch art_der_angabe; das macht dann die Lehrkraft in Moodle. Seitenumbrüche entfernen, Bedingungen setzen, '
        'Captcha, Vorlagen und Import kann die App nicht.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => changeFeedbackQuestions(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      actions: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'lektion_lesen',
    titel: 'Lektion lesen',
    beschreibung: 'Liest die Seiten einer Lektion (mod_lesson) in ihrer Reihenfolge: id, Typ, Titel, Text, Antworten, '
        'Rückmeldungen, Punkte und Sprungziele -- nie Versuche, Antworten der Lernenden, Berichte oder Namen. Nur lesen.',
    parameter: {'cmid': cmidDer},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readLesson(moodle, zahl(a, 'cmid')),
  );

  aufrufe.registrieren(
    server,
    'lektion_aendern',
    titel: 'Lektionsseiten ändern',
    beschreibung:
        'Ändert die Seiten einer Lektion nach EINER Freigabe (Einstellungen: aendern). aktionen, je {art, …}: '
        'seite_neu {typ, titel, text, nach? (Seiten-id, „@verweis" oder 0 = Anfang; ohne: Ende), verweis?, …}; '
        'seite_aendern {seite, titel?, text?, …}; loeschen {seite}; ordnen {reihenfolge: [alle Seiten]} (zuletzt). '
        'typ: inhaltsseite {antworten: [{text (Schaltfläche), sprung?}], waagerecht?, im_menue?}; multiple_choice '
        '{antworten: [{text, rueckmeldung?, punkte?, sprung?}], mehrere_antworten?}; wahr_falsch {antworten: genau '
        'richtig, dann falsch}; kurzantwort {antworten, andere_antworten? {rueckmeldung?, punkte?, sprung?}, '
        'regulaere_ausdruecke? (sonst ohne Groß/Klein, * als Platzhalter)}; numerisch {antworten (Zahl oder Bereich '
        'min:max), andere_antworten?}; zuordnung {antworten: '
        '[{text, passt}], richtig?, falsch? {rueckmeldung?, punkte?, sprung?}}; freitext {punkte?, sprung?}; '
        'zweigende, cluster, clusterende {sprung?, titel?, text?}. Bei seite_aendern nennen antworten nur, was sich '
        'ändert: {nr, …} ändert Antwort nr, {nr, entfernen: true} entfernt sie, ohne nr kommt eine hinten dazu. '
        'sprung: diese, nächste, vorherige, ende, ungesehene_zweigseite, zufallsseite, zufallszweig, cluster, eine '
        'Seiten-id oder „@verweis" einer Seite desselben Aufrufs. Ohne sprung: Schaltfläche und erste (richtige) '
        'Antwort nächste, weitere diese. punkte nur mit der Einstellung custom; sonst gilt als richtig, was '
        'weiterführt. Texte sind '
        'Text oder HTML; Bilder und Dateien lädt die App hier nicht hoch. Löschen, Antworten entfernen '
        'und jedes Speichern einer Seite mit „andere Antworten" geht nur an einer Lektion, die die App in '
        'dieser Sitzung verborgen angelegt hat und die noch verborgen ist. Import, Seite duplizieren kann die App nicht.',
    parameter: {'cmid': cmidDer, 'name': nameSchema, 'aktionen': aktionenSchema},
    pflicht: ['cmid', 'name', 'aktionen'],
    zerstoerend: true,
    ausfuehren: (a) => changeLesson(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      actions: objekte(a['aktionen'], 'aktionen'),
    ),
  );

  aufrufe.registrieren(
    server,
    'bewertungsschema_lesen',
    titel: 'Bewertungsschema lesen',
    beschreibung:
        'Liest die DEFINITION der Rubrik oder Bewertungsrichtlinie einer Aufgabe (Kriterien, Level, Punkte, '
        'Optionen wie alwaysshowdefinition = Vorschau für Lernende) nach bewertung-<cmid>.json -- nie eine '
        'Bewertung. Nur lesen.',
    parameter: {
      'cmid': JsonSchema.integer(
        description:
            'cmid der Aufgabe, die Zahl hinter mod/assign/view.php?id=',
      ),
    },
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => bewertungsschemaLesen(moodle, zahl(a, 'cmid'), ao),
  );

  aufrufe.registrieren(
    server,
    'bewertungsschema_setzen',
    titel: 'Bewertungsschema setzen',
    beschreibung:
        'Schreibt eine Rubrik oder Bewertungsrichtlinie aus einer JSON-Datei (Aufbau wie bewertung-<cmid>.json: '
        'bestehende ids behalten, neue Kriterien und Level ohne id, weggelassene werden gelöscht; optionen als '
        '{name: ja/nein bzw. Text der Auswahl}, weggelassene bleiben) -- nach Freigabe mit Vorher-nachher-Vergleich, '
        'danach Rückleseprobe (verified). Die Methode stellt vorher aendern um (advancedgradingmethod_submissions).',
    parameter: {
      'cmid': JsonSchema.integer(
        description:
            'cmid der Aufgabe, die Zahl hinter mod/assign/view.php?id=',
      ),
      'name': nameSchema,
      'datei': JsonSchema.string(description: 'JSON-Datei im Arbeitsordner'),
    },
    pflicht: ['cmid', 'name', 'datei'],
    zerstoerend: true,
    ausfuehren: (a) => bewertungsschemaSetzen(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      datei: text(a, 'datei'),
      arbeitsordner: ao,
    ),
  );
}
