// Werkzeug lernsituation_pruefen: prüft eine Lernsituation auf das, was sich
// prüfen lässt -- den Entwurf im Arbeitsordner oder den Stand eines
// Abschnitts in Moodle, wie der Skill moodle ihn gerade gelesen hat.
//
// Der Entwurf ist ein Ordner im Arbeitsordner der App, schon in der Form, die
// die Werkzeuge nehmen (references/vorlagen.md im Skill bbs-niedersachsen):
// lernsituation.json mit dem Abschnitt und den Aktivitäten in ihrer
// Reihenfolge, je Aktivität ein Ordner mit page.html bzw. introeditor.html und
// dateien/, ein Buch mit kapitel.json und kapitel-<id>/content_editor.html.
// Die zweite Form prüft einen Abschnitt, den der Skill moodle gerade gelesen
// hat (kurs_uebersicht, aktivitaet_lesen je Aktivität, buch_lesen je Buch) --
// dieselben Prüfungen, dazu die Links zwischen den Blättern (unten, „Entwurf
// und Stand in Moodle").
//
// Geprüft wird die FORM aus references/vorlagen.md -- nicht, ob die
// Lernsituation gut ist. Das kann keine Prüfung. Was sie kann:
//
//   - Handreichung vorhanden, ohne SchuCu-Tabelle, mit eigenen Abschnitten zu
//     Lernumgebung und Leistungsbewertung (sie kommt ohne die Tabelle aus)
//   - Seite „SchuCu" mit nichts als der Tabelle nach einer der CD-Vorlagen
//     (references/schucu-*.html) -- Zeilen, Klassen und Kopflink unverändert,
//     jede Datenzelle gefüllt, keine Platzhalter; darunter die Absätze der
//     Vorlage, der KI-Hinweis wörtlich
//   - jedes Arbeitsblatt (auch Hilfe und Vertiefung) hat eine Lösung
//   - der Name jedes Blatts beginnt mit seiner Kennung („Arbeitsblatt 2: …")
//   - jedes Blatt außer den Lösungen steht mit seiner Kennung im Ablaufplan
//     oder mit seinem Namen in der Materialübersicht; jede genannte Kennung
//     gibt es
//   - Zeiten im Ablaufplan: Summenzeile stimmt, Summe passt zum Zeitrichtwert
//   - jede Aufgabe auf einem Arbeitsblatt trägt (n min · Sozialform · AFB x)
//   - Aufgabenzeiten je Blatt gegen „Zeit gesamt" im Kopf
//   - Lösung hat dieselben Aufgabennummern wie das Blatt
//   - Checkliste vollständig beantwortet, mit Begründung
//   - Links ausgeschrieben (kein „hier" als Linktext), keine protokollrelativen
//     Adressen
//   - Zeichnungen: eingebundene SVG vorhanden, mit <title> und <desc>
//   - jedes Blatt steht für sich: Abschnitte „1. …", Abbildungen und Aufgaben
//     zählen je Blatt ab 1 ohne Präfix; „Abb. n" ohne Blattkennung gibt es auf
//     dem eigenen Blatt; Verweise auf Abschnitte, Abbildungen und Aufgaben
//     anderer Blätter treffen etwas, das es dort gibt; jedes Infoblatt wird
//     von einem Arbeitsblatt unter „Dazu" oder in einer „Lies"-Zeile genannt
//   - jede weitere Aktivität (Board, Kanban, Wiki, Fortschrittsliste, Test,
//     Verzeichnis, Datei, Link) trägt keine Kennung und steht mit ihrem Namen
//     in Anführungszeichen im Ablaufplan oder in der Materialübersicht; was
//     dort in Anführungszeichen steht, gibt es
//   - nur im Entwurf: lernsituation.json vollständig, jeder Ordner darin
//     genannt, jedes Bild in dateien/ seines Blatts, die HTML-Regeln
//     (references/html.md), keine Formelfehler, keine Platzhalter, kein
//     Markdown, kein Name eines Ordners oder einer Zeichnung im Text; jede
//     weitere Aktivität mit dem, was ihre Übertragung braucht (Spalten,
//     Einträge, Seiten, Fragen mit Sachnummer und Ort, Dateien, Adresse)
//   - nur in Moodle: jede Nennung eines Blatts ist ein Link auf seine
//     Aktivität, mit passendem Text, ebenso der Name einer weiteren Aktivität
//     in Anführungszeichen, und keine für Lernende erreichbare Seite verlinkt
//     eine Lösung
//
// Das Ergebnis: 0 = keine Befunde, 1 = Befunde, 2 = nichts zu prüfen.
//
// Gelesen wird nur im Arbeitsordner, an Moodle geht keine Anfrage. Ein Pfad
// aus lernsituation.json oder seiten.json, der aus dem Arbeitsordner
// herausführt, gilt als nicht vorhanden: Die Befunde zitieren Text, und Text
// von außerhalb ginge so an die KI. Reiner Dart-Code ohne Flutter; die
// Vorlagen der SchuCu-Tabelle bekommt die Prüfung vom Aufrufer (main.dart
// lädt sie als Assets, die Tests aus dem Skill-Ordner).
library;


import 'lernsituation_html.dart';

export 'lernsituation_pruefung/entwurf_leser.dart' show entwurfPruefen, moodlePruefen;

const pruefUstd = 45;

/// Wo die CD-Vorlagen der SchuCu-Tabelle liegen: im Skill, als Asset der App
/// unter demselben Pfad. Sie sind die einzige Quelle für den Aufbau der
/// Tabelle; die Prüfung liest sie, statt eine Abschrift zu führen.
const schucuVorlagenOrdner = 'skills/bbs-niedersachsen/references';

/// Die Vorlagen nach Schulform, in der Reihenfolge, in der die Prüfung sie
/// vergleicht.
const schucuVorlagenDateien = {
  'Berufsschule': 'schucu-berufsschule.html',
  'Berufliches Gymnasium': 'schucu-bg.html',
};

/// Das Ergebnis einer Prüfung: [code] 0 = keine Befunde, 1 = Befunde, 2 =
/// nichts zu prüfen; [ausgabe] die Befunde und Hinweise.
class LernsituationErgebnis {
  const LernsituationErgebnis(this.code, this.ausgabe);
  final int code;
  final String ausgabe;

  /// Die Antwort des Werkzeugs: eine Zeile mit dem Ergebnis, dann die Ausgabe.
  String get antwort => '${switch (code) {
    0 => 'Ergebnis: keine Befunde.',
    1 => 'Ergebnis: Befunde -- siehe unten.',
    _ => 'Ergebnis: nichts zu prüfen.',
  }}\n\n${ausgabe.trimRight()}';
}

// Die Prüfform (unten, „Entwurf und Stand in Moodle") legt jede Aktivität als
// Textdatei ab; diese Namen trägt sie. Die Handreichung und die Seite
// „SchuCu" -- die SchuCu-Tabelle steht allein auf einer eigenen Seite, in
// Moodle der ersten Aktivität des Abschnitts, damit sie bei einer Inspektion
// sofort zu finden ist.
const pruefHand = '00-lehrerhandreichung.md';
const pruefSchucu = '00-schucu.md';

// Die Tabelle samt den Absätzen, die die Vorlage darunter setzt (KI-Hinweis,
// im Beruflichen Gymnasium davor die Legende der Kompetenzbereiche). Das
// Tag trägt hinter der Klasse sein Aussehen als style (die Vorlage bringt es
// selbst mit, keine Instanz muss CSS für die Klassen haben); Entwürfe nach
// älteren Vorlagen haben es nicht, beide gelten.
final pruefTabelleRe = pyRe(
  r'<table class="lernsituation"[^>]*>.*?</table>(?:\s*<p\b[^>]*>.*?</p>)*',
  dotAll: true,
);

// ---- Jedes Blatt steht für sich --------------------------------------------
// Ein Blatt wird einzeln gedruckt, ausgeteilt und Wochen später einzeln
// nachgelesen; in Moodle ist es eine eigene Seite. Deshalb zählt jedes Blatt
// ab 1, und ein Bezug auf ein anderes Blatt nennt dessen Kennung und die
// Stelle. Die Formen sind fest (references/vorlagen.md), weil sich nur feste
// Formen prüfen lassen: „Abb. 1" ohne Kennung meint das eigene Blatt, eine
// Kennung irgendwo in der Nähe zählt nicht. Alle Muster erlauben Zeilenumbrüche
// zwischen den Wörtern.
//
// Die Kennung ist der Anfang des Namens der Aktivität -- so findet man jedes
// genannte Blatt in der Kursübersicht wieder: „Arbeitsblatt 2", „Infoblatt 1",
// „Hilfe zu Arbeitsblatt 3", „Vertiefung zu Arbeitsblatt 2", „Lösung zu
// Arbeitsblatt 2", „Lösung zur Hilfe zu Arbeitsblatt 3". In Moodle wird jeder
// Verweis ein Link mit der Kennung als Text -- online zum Klicken, gedruckt
// bleibt der Text. Dieselben Formen setzt links_setzen (links.dart); wer eine
// ändert, prüft beide.
const pruefBlatt = r'(?:(?:Hilfe|Vertiefung)\s+zu\s+)?(?:Arbeitsblatt|Infoblatt)\s+\d+';
// Wie ein Verweis sein Ziel nennt: Kennung oder die Lösung dazu.
const pruefZiel = r'(?:Lösung\s+zur?\s+)?' + pruefBlatt;

/// Wie ein Verweis ein Blatt nennt: die Kennung oder „Lösung zu" davor.
final blattZiel = pyRe(pruefZiel);

// Ein eingebundenes Bild in der Prüfform.
final pruefBild = pyRe(r'!\[[^\]]*\]\(([^)]+)\)');
// Nummern: „3", „1 und 4", „1 bis 3", „1–3", „1, 2 und 5".
const _nummern = r'\d+(?:\s*(?:,|und|bis|–|-)\s*\d+)*';

final pruefAbschnittKopf = pyRe(r'^##\s+(\d+)\.\s', multiLine: true);
final pruefAbbUnterschrift = pyRe(r'^\*Abb\.\s*([^:*\n]+?)\s*:', multiLine: true);
final pruefAufgabeKopf = pyRe(r'^##\s+Aufgabe\s+(\d+)', multiLine: true);
final pruefVerweisAbschnitt = pyRe('($pruefZiel),\\s*Abschnitte?\\s+($_nummern)');
final pruefVerweisAbb = pyRe('Abb\\.\\s*($_nummern)\\s+(?:auf|in(?:\\s+der)?)\\s+($pruefZiel)');
final pruefVerweisAbbGanz = pyReGanz('Abb\\.\\s*($_nummern)\\s+(?:auf|in(?:\\s+der)?)\\s+($pruefZiel)');
final pruefVerweisAufgabe = pyRe(
  '\\bAufgaben?\\s+($_nummern)\\s+(?:auf|von)\\s+($pruefZiel)|($pruefZiel),\\s*Aufgaben?\\s+($_nummern)',
);
// „**Lies:**", „**Lest noch einmal:**", „**Lesen Sie:**" -- je Anrede; bis zur
// Leerzeile. Nennt sie ein Lehrbuch oder eine Adresse statt eines Infoblatts,
// gibt es hier nichts zu prüfen; ebenso bei „**Recherchiere:**".
final pruefLies = pyRe(
  r'^\*\*(?:Lies|Lest|Lesen\s+Sie)\b[^*\n]*:\*\*(.*?)(?=\n[ \t]*\n|\Z)',
  multiLine: true,
  dotAll: true,
);
// Kopfzeile; sie darf umbrochen sein und endet am nächsten Feld.
final pruefDazu = pyRe(r'\*\*Dazu:\*\*(.*?)(?=·|\*\*|\n[ \t]*\n|\Z)', dotAll: true);

final _leer = pyRe(r'\s+');
final _ziffern = RegExp(r'^[0-9]+$');

/// Leerraum zu einem Leerzeichen, außen weg.
String textNorm(String t) => pyStrip(t.replaceAll('\xa0', ' ').replaceAll(_leer, ' '));

bool pruefIstZahl(String s) => _ziffern.hasMatch(s);

/// Eine Ziffernfolge aus dem Entwurf als Zahl; zu lang für `int`: -1. Das passt auf
/// keine Nummer und keine Summe und wird so zum Befund, statt die Prüfung abzubrechen.
int pruefZahl(String s) => int.tryParse(s) ?? -1;

final _nummernTeiler = pyRe(r',|\bund\b');
final _nummernBereich = pyReGanz(r'\s*(\d+)\s*(?:bis|–|-)\s*(\d+)\s*');

/// „1 und 4" -> [1, 4]; „1 bis 3" und „1–3" -> [1, 2, 3].
List<int> pruefNummernListe(String s) {
  final raus = <int>[];
  for (final teil in s.split(_nummernTeiler)) {
    final m = pyMatch(_nummernBereich, teil);
    if (m != null) {
      final von = pruefZahl(m[1]!), bis = pruefZahl(m[2]!);
      // Einen Bereich über mehr als 1000 Nummern gibt es auf keinem Blatt; er wird
      // nicht ausgeschrieben, sondern trifft nichts und wird so zum Befund.
      if (von >= 0 && bis >= von && bis - von < 1000) {
        for (var n = von; n <= bis; n++) {
          raus.add(n);
        }
      } else {
        raus.add(-1);
      }
    } else if (pruefIstZahl(pyStrip(teil))) {
      raus.add(pruefZahl(pyStrip(teil)));
    }
  }
  return raus;
}

final _kennungDatei = pyRe(r'(AB|IB)-(\d+)-.*?(-hilfe|-vertiefung)?(-loesung)?\.md$');

/// Aus dem Namen in der Prüfform: AB-02-x-vertiefung.md ->
/// ('Vertiefung zu Arbeitsblatt 2', false), die Lösung dazu ->
/// ('Vertiefung zu Arbeitsblatt 2', true), AB-00-x.md ->
/// ('Handlungssituation', false), alles, was kein Blatt ist -> (null, false).
(String?, bool) pruefKennung(String datei) {
  final m = pyMatch(_kennungDatei, datei);
  if (m == null) return (null, false);
  final nr = pruefZahl(m[2]!);
  if (m[1] == 'AB' && nr == 0) return ('Handlungssituation', false);
  var k = '${m[1] == 'AB' ? 'Arbeitsblatt' : 'Infoblatt'} $nr';
  if (m[3] != null) k = '${m[3] == '-hilfe' ? 'Hilfe' : 'Vertiefung'} zu $k';
  return (k, m[4] != null);
}

/// Womit der Titel beginnt: die Kennung, bei einer Lösung mit
/// „Lösung zu" / „Lösung zur" davor.
String pruefTitelSoll(String k, bool loesung) {
  if (!loesung) return k;
  return (k.startsWith('Hilfe') || k.startsWith('Vertiefung') ? 'Lösung zur ' : 'Lösung zu ') + k;
}

final _loesungZur = pyRe(r'^Lösung zur ');

/// Ein Verweisziel so, wie es im Verzeichnis der Blätter steht.
String verweisSchluessel(String s) => textNorm(s).replaceFirst(_loesungZur, 'Lösung zu ');

// ---- Die Prüfform ----------------------------------------------------------

// Entwurf und Stand in Moodle
// Der Entwurf hat schon die Form, die die Werkzeuge der App nehmen, und was
// der Skill moodle aus einem Abschnitt liest, liegt in derselben Form im
// Arbeitsordner: je Aktivität page.html bzw. introeditor.html und dateien/,
// ein Buch als kapitel.json mit kapitel-<id>/content_editor.html. Im Entwurf
// nennt lernsituation.json Reihenfolge, Typ und Name; in Moodle tut es
// kurs-<kurs>.json (von kurs_uebersicht, die Antwort von
// core_courseformat_get_state), und aktivitaet_lesen legt cm-<cmid>/ an,
// buch_lesen buch-<cmid>/. Beide werden deshalb gleich gelesen und gleich
// geprüft -- maßgeblich ist, was in Moodle steht, und die Lehrkraft ändert
// dort auch von Hand.
//
// Geprüft wird an einer Prüfform: je Aktivität ein Text, das HTML in die
// Schreibweise gebracht, an der sich die festen Formen der Vorlagen am
// einfachsten lesen lassen (PruefZuMarkdown). Niemand schreibt sie; sie lebt nur
// während der Prüfung, im Speicher. Welche Rolle eine Aktivität hat, sagt ihr
// Name -- die Kennung, „SchuCu", „Lehrerhandreichung", „Handlungssituation" --
// oder ihr Inhalt (SchuCu-Tabelle, Ablaufplan).
//
// Nur am Entwurf: lernsituation.json, die Ordner und die HTML-Regeln. In
// Moodle meldet die App Verstöße gegen die HTML-Regeln selbst beim Lesen, und
// was die Lehrkraft im Editor gestaltet, ist ihre Sache. Nur in Moodle: die
// Links zwischen den Blättern, die erst nach dem Anlegen entstehen können.

const pruefManifest = 'lernsituation.json';

/// Weitere Aktivitäten: keine Blätter und ohne Kennung. Ihr Name sagt, wozu
/// sie da sind, und Blätter wie Handreichung nennen ihn in Anführungszeichen
/// (references/vorlagen.md, „Weitere Aktivitäten im Entwurf"); in Moodle wird
/// genau diese Nennung ein Link (links_setzen). Was im Ordner liegt, prüft
/// _weitereAktivitaet.
const weitereTypen = {
  'stickynotes',
  // The teacher creates it in Moodle (#873); the draft only hands it over.
  'kialo',
  'board', 'kanban', 'checklist', 'wiki', 'quiz', 'folder', 'resource', 'url', 'learningmap', 'subcourse', 'questionnaire', 'choice',
  'choicegroup',
  'lightboxgallery',
  'collabora',
  'etherpadlite',
  'hotquestion',
  'ratingallocate',
  'mootimeter',
  'attendance',
  'feedback',
  'forum',
  'glossary',
  'h5pactivity',
  'scorm',
  'lesson',
  'workshop',
  'data',
};
// Dieselben Anführungszeichen sucht links_setzen (links.dart).
const _zitiertMuster = r'[„“"»]([^„“”"«»\n]+?)[“”"«]';
final pruefZitiert = pyRe(_zitiertMuster);
final pruefZitiertGanz = pyReGanz(_zitiertMuster);

/// Ein Name in Anführungszeichen: so nennen Blätter eine weitere Aktivität.
final zitierterName = pruefZitiert;

// Der Name einer Aktivität, die ein Blatt ist: Kennung, dann Doppelpunkt.
final pruefRolle = pyRe(
  r'(Lösung\s+zur?\s+)?(?:(Hilfe|Vertiefung)\s+zu\s+)?(Arbeitsblatt|Infoblatt)\s+(\d+)\s*(?::|$)',
);
// Die Namen der Prüfform, wenn sie in einem Befund stehen.
final pruefEntwurfImText = pyRe(
  r'\b(?:AB|IB)-\d+-x\d*(?:-hilfe|-vertiefung)?(?:-loesung)?\.md\b'
  r'|\b00-(?:schucu|lehrerhandreichung)\.md\b',
);
final pruefAktivitaetslink = pyRe(r'/mod/\w+/view\.php\?id=\d+');

/// Wo der Inhalt einer Aktivität steht, in dieser Reihenfolge; das erste Feld
/// braucht der Entwurf, damit aktivitaet_anlegen einen Inhalt findet.
const inhaltsFelder = {
  'page': ['page'],
  'assign': ['introeditor', 'activityeditor'],
  'label': ['introeditor'],
};
// Rollen ohne Kennung, am Namen erkannt.
const pruefNameSchucu = 'SchuCu', pruefNameHand = 'Lehrerhandreichung', pruefNameSituation = 'Handlungssituation';

final pruefTag = pyRe(r'<[^>]+>');

// ---- Die beiden Leser ------------------------------------------------------

