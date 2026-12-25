// Werkzeug lernsituation_pruefen: prüft eine Lernsituation auf das, was sich
// prüfen lässt -- den Entwurf im Arbeitsordner oder den Stand eines
// Abschnitts in Moodle, wie der Skill moodle ihn gerade gelesen hat.
//
// Der Entwurf ist ein Ordner im Arbeitsordner der App, schon in der Form, die
// die Werkzeuge nehmen (references/vorlagen.md im Skill lernsituation):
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

import 'dart:convert';
import 'dart:io';


import 'lernsituation_html.dart';
import 'lernsituation_pruefung/schucu_leser.dart';
import 'lernsituation_pruefung/moodle_dateien.dart';
import 'lernsituation_pruefung/entwurf_leser.dart';

export 'lernsituation_pruefung/entwurf_leser.dart' show entwurfPruefen, moodlePruefen;

const _ustd = 45;

/// Wo die CD-Vorlagen der SchuCu-Tabelle liegen: im Skill, als Asset der App
/// unter demselben Pfad. Sie sind die einzige Quelle für den Aufbau der
/// Tabelle; die Prüfung liest sie, statt eine Abschrift zu führen.
const schucuVorlagenOrdner = 'skills/lernsituation/references';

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
const _blatt = r'(?:(?:Hilfe|Vertiefung)\s+zu\s+)?(?:Arbeitsblatt|Infoblatt)\s+\d+';
// Wie ein Verweis sein Ziel nennt: Kennung oder die Lösung dazu.
const pruefZiel = r'(?:Lösung\s+zur?\s+)?' + _blatt;

/// Wie ein Verweis ein Blatt nennt: die Kennung oder „Lösung zu" davor.
final blattZiel = pyRe(pruefZiel);

// Ein eingebundenes Bild in der Prüfform.
final _bild = pyRe(r'!\[[^\]]*\]\(([^)]+)\)');
// Nummern: „3", „1 und 4", „1 bis 3", „1–3", „1, 2 und 5".
const _nummern = r'\d+(?:\s*(?:,|und|bis|–|-)\s*\d+)*';

final pruefAbschnittKopf = pyRe(r'^##\s+(\d+)\.\s', multiLine: true);
final pruefAbbUnterschrift = pyRe(r'^\*Abb\.\s*([^:*\n]+?)\s*:', multiLine: true);
final pruefAufgabeKopf = pyRe(r'^##\s+Aufgabe\s+(\d+)', multiLine: true);
final _verweisAbschnitt = pyRe('($pruefZiel),\\s*Abschnitte?\\s+($_nummern)');
final _verweisAbb = pyRe('Abb\\.\\s*($_nummern)\\s+(?:auf|in(?:\\s+der)?)\\s+($pruefZiel)');
final _verweisAbbGanz = pyReGanz('Abb\\.\\s*($_nummern)\\s+(?:auf|in(?:\\s+der)?)\\s+($pruefZiel)');
final _verweisAufgabe = pyRe(
  '\\bAufgaben?\\s+($_nummern)\\s+(?:auf|von)\\s+($pruefZiel)|($pruefZiel),\\s*Aufgaben?\\s+($_nummern)',
);
// „**Lies:**", „**Lest noch einmal:**", „**Lesen Sie:**" -- je Anrede; bis zur
// Leerzeile. Nennt sie ein Lehrbuch oder eine Adresse statt eines Infoblatts,
// gibt es hier nichts zu prüfen; ebenso bei „**Recherchiere:**".
final _lies = pyRe(
  r'^\*\*(?:Lies|Lest|Lesen\s+Sie)\b[^*\n]*:\*\*(.*?)(?=\n[ \t]*\n|\Z)',
  multiLine: true,
  dotAll: true,
);
// Kopfzeile; sie darf umbrochen sein und endet am nächsten Feld.
final _dazu = pyRe(r'\*\*Dazu:\*\*(.*?)(?=·|\*\*|\n[ \t]*\n|\Z)', dotAll: true);

final _leer = pyRe(r'\s+');
final _ziffern = RegExp(r'^[0-9]+$');

/// Leerraum zu einem Leerzeichen, außen weg.
String textNorm(String t) => pyStrip(t.replaceAll('\xa0', ' ').replaceAll(_leer, ' '));

bool _istZahl(String s) => _ziffern.hasMatch(s);

/// Eine Ziffernfolge aus dem Entwurf als Zahl; zu lang für `int`: -1. Das passt auf
/// keine Nummer und keine Summe und wird so zum Befund, statt die Prüfung abzubrechen.
int pruefZahl(String s) => int.tryParse(s) ?? -1;

final _nummernTeiler = pyRe(r',|\bund\b');
final _nummernBereich = pyReGanz(r'\s*(\d+)\s*(?:bis|–|-)\s*(\d+)\s*');

/// „1 und 4" -> [1, 4]; „1 bis 3" und „1–3" -> [1, 2, 3].
List<int> _nummernListe(String s) {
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
    } else if (_istZahl(pyStrip(teil))) {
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
String _titelSoll(String k, bool loesung) {
  if (!loesung) return k;
  return (k.startsWith('Hilfe') || k.startsWith('Vertiefung') ? 'Lösung zur ' : 'Lösung zu ') + k;
}

final _loesungZur = pyRe(r'^Lösung zur ');

/// Ein Verweisziel so, wie es im Verzeichnis der Blätter steht.
String verweisSchluessel(String s) => textNorm(s).replaceFirst(_loesungZur, 'Lösung zu ');

// ---- Die Prüfform ----------------------------------------------------------

/// Eine Datei der Prüfform: ein Text, den die Prüfung geschrieben hat, oder
/// eine Datei aus dateien/ einer Aktivität, die dorthin kopiert wäre.
class Pruefdatei {
  Pruefdatei.text(String this.text) : pfad = null;
  Pruefdatei.kopie(String this.pfad) : text = null;
  final String? text;
  final String? pfad;
}

class Pruefung {
  /// [bilddateien]: ob ein eingebundenes Bild, das in der Prüfform fehlt,
  /// ein Befund ist. Am Entwurf nicht -- dort meldet [PruefEntwurfLeser]
  /// genauer, in welchem dateien/ es fehlt. [weitere]: {Name: wie ein Befund
  /// sie nennt} der weiteren Aktivitäten (_weitere), die keine Blätter sind.
  Pruefung(
    this.ordner,
    this.vorlagen,
    this.aus, {
    this.bilddateien = true,
    Map<String, String> weitere = const {},
  }) : weitere = Map.of(weitere);

  final Map<String, Pruefdatei> ordner;
  final Map<String, PruefVorlage> vorlagen;
  final StringBuffer aus;
  final bool bilddateien;
  final Map<String, String> weitere;
  // Namen in Anführungszeichen in Ablaufplan und Materialübersicht.
  final zitiert = <String>{};
  final befunde = <(String, String)>[];
  final hinweise = <String>[];

  void befund(String datei, String text) {
    // Derselbe Verweis kann auf einem Blatt mehrmals stehen; ein Befund genügt.
    if (!befunde.contains((datei, text))) befunde.add((datei, text));
  }

  void hinweis(String text) => hinweise.add(text);

  String lies(String name) {
    final d = ordner[name]!;
    return pruefZeilenumbrueche(d.text ?? utf8.decode(File(d.pfad!).readAsBytesSync()));
  }

  // ---- Tabellen -------------------------------------------------------------

  /// Alle Markdown-Tabellen als Liste von Zeilenlisten (Zellen getrimmt).
  static List<List<List<String>>> tabellen(String text) {
    final raus = <List<List<String>>>[];
    var akt = <List<String>>[];
    for (final z in text.split('\n')) {
      final s = pyStrip(z);
      if (s.startsWith('|')) {
        akt.add([for (final c in _stripZeichen(s, '|').split('|')) pyStrip(c)]);
      } else {
        if (akt.isNotEmpty) raus.add(akt);
        akt = [];
      }
    }
    if (akt.isNotEmpty) raus.add(akt);
    return raus;
  }

  static String _stripZeichen(String s, String z) {
    var a = 0, e = s.length;
    while (a < e && s[a] == z) {
      a++;
    }
    while (e > a && s[e - 1] == z) {
      e--;
    }
    return s.substring(a, e);
  }

  static final _trenner = pyReGanz(r':?-{2,}:?');

  static bool istTrenner(List<String> zeile) =>
      zeile.where((c) => c.isNotEmpty).every((c) => _trenner.hasMatch(c));

  // ---- Handreichung ---------------------------------------------------------
  static const checkliste = [
    'realistische Handlungssituation', 'konkrete Problemstellung',
    'mehrere Lösungswege', 'Entscheidungen', 'Phasen der vollständigen Handlung',
    'Handlungsergebnis', 'Personalkompetenzen', 'selbstständig',
    'kooperative', 'Reflexionsphase', 'Dienen die Inhalte', 'Rahmen',
    'schulische Entscheidungen',
  ];

  static final _materialKennung = pyRe('(?:Lösung\\s+zur?\\s+)?$_blatt|Handlungssituation');
  static final _schritt = pyRe(r'^###\s+Schritt\s+\d+', multiLine: true);
  static final _phasen = pyRe(r'^##\s+Phasen', multiLine: true);

  /// Prüft die Handreichung; [richt] ist der Zeitrichtwert aus der
  /// SchuCu-Tabelle in Minuten (oder null).
  (Set<String>, List<String>) handreichung(String name, int? richt) {
    // Eine SchuCu-Tabelle hier meldet schon, wer die Seiten liest (unten,
    // „Entwurf und Stand in Moodle") -- die Prüfform hat keine Tags mehr.
    final t = lies(name);
    platzhalter(name, t);
    final tabs = tabellen(t);

    // Ablaufplan
    List<List<String>>? plan;
    for (final tab in tabs) {
      final kopf = [for (final c in tab[0]) c.toLowerCase()];
      if (kopf.any((c) => c.contains('zeit')) && kopf.any((c) => c.contains('material'))) {
        plan = tab;
        break;
      }
    }
    final genannt = <String>{};
    if (plan == null) {
      befund(name, 'Ablaufplan-Tabelle (Spalten Zeit und Material) fehlt');
    } else {
      final kopf = [for (final c in plan[0]) c.toLowerCase()];
      final iz = kopf.indexWhere((c) => c.contains('zeit'));
      final im = kopf.indexWhere((c) => c.contains('material'));
      final ip = kopf.indexWhere((c) => c.contains('phase'));
      final isf = kopf.indexWhere((c) => c.contains('sozialform'));
      var summe = 0, nr = 0;
      int? summenzeile;
      final groesster = iz > im ? iz : im;
      // Eine Zeile mit weniger Zellen als der Kopf hat in der Spalte nichts.
      String zelle(List<String> z, int i) => i < z.length ? z[i] : '';
      for (final z in plan.skip(1)) {
        if (istTrenner(z) || z.length <= groesster) continue;
        final zeit = pyStrip(z[iz].replaceAll('*', ''));
        if (z.join(' ').toLowerCase().contains('summe')) {
          summenzeile = _istZahl(zeit) ? pruefZahl(zeit) : null;
          continue;
        }
        nr++;
        if (!_istZahl(zeit)) {
          befund(name, 'Ablaufplan Zeile $nr: Zeit ist keine Zahl (${pyRepr(zeit)})');
        } else {
          summe += pruefZahl(zeit);
        }
        if (ip >= 0 && pyStrip(zelle(z, ip)).isEmpty) {
          befund(name, 'Ablaufplan Zeile $nr: Phase fehlt');
        }
        if (isf >= 0 && pyStrip(zelle(z, isf)).isEmpty) {
          befund(name, 'Ablaufplan Zeile $nr: Sozialform fehlt');
        }
        // Material: Kennungen und Namen weiterer Aktivitäten in
        // Anführungszeichen, durch Komma getrennt, oder „—".
        for (final k in findeAlle(_materialKennung, z[im])) {
          genannt.add(verweisSchluessel(k));
        }
        for (final q in findeGruppe(pruefZitiert, z[im])) {
          zitiert.add(textNorm(q));
        }
      }
      if (summenzeile == null) {
        befund(name, 'Ablaufplan: Summenzeile fehlt oder nicht lesbar');
      } else if (summenzeile != summe) {
        befund(name, 'Ablaufplan: Summenzeile sagt $summenzeile, die Zeilen ergeben $summe');
      }
      if (richt != null && summe != 0) {
        final abw = summe - richt;
        if (abw.abs() > richt * 0.1) {
          befund(
            name,
            'Ablaufplan: $summe min geplant bei Zeitrichtwert $richt min (${abw >= 0 ? '+' : ''}$abw)',
          );
        } else {
          hinweis('Ablaufplan: $summe min bei Richtwert $richt min');
        }
      }
      // Je Zeile ein Detailabschnitt? In der Textseite <h4>, im Buch
      // ein Unterkapitel -- beides ### in der Prüfform.
      final schritte = _schritt.allMatches(t).length;
      if (schritte < nr) {
        befund(
          name,
          'Ablaufplan hat $nr Zeilen, aber nur $schritte Schritte -- je Zeile eine '
          'Überschrift „Schritt n: …" unter „Die Schritte im Einzelnen"',
        );
      }
    }

    // Materialübersicht: je Zeile der Name eines Blatts, so wie er im Titel
    // steht und in Moodle heißt -- dort wird er ein Link mit genau diesem
    // Text. Zeichnungen stehen nicht darin; sie gehören zu ihrem Blatt.
    final namen = <String>[];
    for (final tab in tabs) {
      final kopf = [for (final c in tab[0]) c.toLowerCase()];
      if (kopf.isNotEmpty && kopf[0].contains('datei')) {
        befund(
          name,
          'Materialübersicht nennt Dateien -- in Moodle gibt es nur '
          'Aktivitäten; erste Spalte "Blatt" mit dem Namen des Blatts',
        );
      }
      if (kopf.isNotEmpty && kopf[0] == 'blatt') {
        for (final z in tab.skip(1)) {
          if (istTrenner(z) || pyStrip(z[0]).isEmpty) continue;
          if (_verweisAbbGanz.hasMatch(pyStrip(z[0]))) {
            befund(
              name,
              'Materialübersicht: "${textNorm(z[0])}" -- Zeichnungen gehören zu ihrem '
              'Blatt und stehen hier nicht',
            );
            continue;
          }
          final q = pyMatch(_zitiertGanz, pyStrip(z[0]));
          if (q != null) {
            // eine weitere Aktivität
            zitiert.add(textNorm(q[1]!));
            continue;
          }
          namen.add(textNorm(z[0]));
        }
      }
    }

    // Checkliste
    var gefunden = 0;
    for (final tab in tabs) {
      final kopf = tab[0].join(' ').toLowerCase();
      if (kopf.contains('frage') && kopf.contains('ja/nein')) {
        for (final z in tab.skip(1)) {
          if (istTrenner(z) || z.length < 2) continue;
          gefunden++;
          final antwort = pyStrip(z[1]).toLowerCase();
          if (antwort != 'ja' && antwort != 'nein') {
            befund(name, 'Checkliste: "${pyKurz(z[0], 50)}" ohne Ja/Nein');
          }
          if (z.length < 3 || pyLen(pyStrip(z[2])) < 8) {
            befund(name, 'Checkliste: "${pyKurz(z[0], 50)}" ohne Begründung');
          }
        }
      }
    }
    if (gefunden < checkliste.length) {
      befund(name, 'Checkliste: $gefunden von ${checkliste.length} Fragen gefunden');
    }

    // Phasen genannt?
    if (!_phasen.hasMatch(t)) {
      befund(name, 'Abschnitt „Phasen der vollständigen Handlung" fehlt');
    }

    // Die Handreichung kommt ohne die SchuCu-Tabelle aus: Was dort nur
    // kurz steht, steht hier ausführlich.
    for (final abschnitt in ['Lernumgebung', 'Leistungsfeststellung und -bewertung']) {
      if (!pyRe('^##\\s+${pyEscape(abschnitt)}\\s*\$', multiLine: true).hasMatch(t)) {
        befund(
          name,
          'Abschnitt „$abschnitt" fehlt -- die Handreichung muss ohne '
          'die SchuCu-Tabelle auskommen',
        );
      }
    }

    links(name, t);
    // Auch die Handreichung verweist auf Abbildungen der Blätter; ohne
    // Kennung meint „Abb. n" ihre eigene.
    fuerSich(name, t);
    return (genannt, namen);
  }

  // ---- SchuCu-Tabelle -------------------------------------------------------

  /// Prüft die SchuCu-Seite: Überschrift, nichts als die Tabelle, die
  /// Tabelle selbst. Gibt den Zeitrichtwert in Minuten zurück (oder null).
  int? schucuSeite(List<String> dateien) {
    const name = pruefSchucu;
    if (!dateien.contains(name)) {
      befund(
        name,
        'Seite „SchuCu" fehlt -- die Tabelle aus references/schucu-*.html '
        'steht allein auf einer Textseite dieses Namens, als erster Aktivität',
      );
      return null;
    }
    final t = lies(name);
    final umbruch = t.indexOf('\n');
    final kopf = umbruch < 0 ? t : t.substring(0, umbruch);
    final rumpf = umbruch < 0 ? '' : t.substring(umbruch + 1);
    if (pyStrip(kopf) != '# SchuCu') {
      befund(name, 'Die Seite mit der SchuCu-Tabelle muss „SchuCu" heißen');
    }
    final tabellen = findeAlle(pruefTabelleRe, rumpf);
    final rest = pyStrip(rumpf.replaceAll(pruefTabelleRe, ''));
    if (tabellen.isNotEmpty && rest.isNotEmpty) {
      befund(name, 'Auf der SchuCu-Seite steht mehr als die Tabelle: "${pyKurz(pruefHtmlText(rest), 60)}"');
    }
    return schucu(name, tabellen);
  }

  static final _markdownLink = pyRe(r'\[[^\]]+\]\(');
  static final _platzhalterTag = pyRe(r'<[^>]+>');
  static final _punkte = pyRe(r'\.\.\.|…');
  static final _minuten = pyRe(r'(\d+)\s*min');
  static final _stunden = pyRe(r'(\d+)\s*UStd');
  static final _legende = pyRe(r'\b([A-Z]):');
  static final _bereich = pyRe(r'[^\s,;]+');

  /// Prüft die SchuCu-Tabelle gegen die CD-Vorlagen; gibt den
  /// Zeitrichtwert in Minuten zurück (oder null).
  int? schucu(String name, List<String> tabellen) {
    if (tabellen.isEmpty) {
      befund(
        name,
        'SchuCu-Tabelle fehlt (<table class="lernsituation"> '
        'aus references/schucu-*.html)',
      );
      return null;
    }
    if (tabellen.length > 1) {
      befund(name, 'SchuCu-Tabelle steht ${tabellen.length}-mal da');
    }
    final roh = tabellen[0];
    if (roh.contains('**') || _markdownLink.hasMatch(roh)) {
      befund(
        name,
        'Markdown in der SchuCu-Tabelle wird nicht umgesetzt -- '
        '<strong> und <a href> verwenden',
      );
    }

    final (zeilen, absaetze) = pruefLiesTabelle(roh);
    final ger = pruefGeruestVon(zeilen);
    String? art;
    for (final e in vorlagen.entries) {
      if (_listenGleichMit(e.value.$1, ger)) {
        art = e.key;
        break;
      }
    }
    if (art == null) {
      // Die nächste Vorlage suchen, um die erste Abweichung zu nennen.
      int gleich(PruefGeruest g) {
        var n = 0;
        while (n < g.length && n < ger.length && pruefZeileGleich(g[n], ger[n])) {
          n++;
        }
        return n;
      }

      // Wie max() in Python: bei Gleichstand die erste.
      late String naechste;
      late PruefGeruest g;
      var bester = -1;
      for (final e in vorlagen.entries) {
        final n = gleich(e.value.$1);
        if (n > bester) {
          bester = n;
          naechste = e.key;
          g = e.value.$1;
        }
      }
      final i = gleich(g);
      String zeig(List<(String?, String?, String?)> zl) =>
          [for (final x in zl) (x.$3 != null && x.$3!.isNotEmpty) ? x.$3 : x.$1].join(' | ');
      final soll = i < g.length ? zeig(g[i]) : '(Ende)';
      final ist = i < ger.length ? zeig(ger[i]) : '(Ende)';
      befund(
        name,
        'SchuCu-Tabelle weicht von der Vorlage $naechste ab, Zeile ${i + 1}: '
        'erwartet "$soll", steht da "$ist"',
      );
      return null;
    }
    hinweis('SchuCu-Tabelle: Vorlage $art');
    final (_, vorlage, vorlageAbs) = vorlagen[art]!;

    // Kopflink unverändert
    if (!pruefLinksGleich(zeilen[0][0].links, vorlage[0][0].links)) {
      befund(name, 'SchuCu-Kopf: Link "offizielle Erläuterungen" geändert');
    }

    // Absätze unter der Tabelle wie in der Vorlage: dieselbe Zahl und
    // dieselbe Form. Einer ohne Platzhalter (der KI-Hinweis) steht
    // wörtlich da, einer mit Platzhalter wird ausgefüllt (die Legende).
    final ausgefuellt = <String>[];
    if (!pruefListenGleich([for (final (s, _) in absaetze) s], [for (final (s, _) in vorlageAbs) s])) {
      befund(
        name,
        'SchuCu: unter der Tabelle stehen nicht die Absätze der Vorlage '
        '$art -- erwartet ${[for (final (_, v) in vorlageAbs) '"$v"'].join(' + ')}',
      );
    } else {
      for (var i = 0; i < absaetze.length; i++) {
        final ist = absaetze[i].$2, soll = vorlageAbs[i].$2;
        if (soll.contains('<')) {
          ausgefuellt.add(ist);
        } else if (ist != soll) {
          befund(name, 'SchuCu: Absatz unter der Tabelle geändert -- erwartet "$soll"');
        }
      }
    }

    // Datenzellen: gefüllt, ohne Platzhalter der Vorlage
    final werte = <String?, String>{};
    String? titel;
    String ohneDoppelpunkt(String? t) => _rechtsOhne(t ?? 'None', ':');
    for (final z in zeilen) {
      for (final c in z) {
        if (c.klasse == 'lshead' || c.klasse == 'lssubhead') {
          titel = c.text;
        } else if (c.klasse == 'lsdata') {
          werte[titel] = c.text;
          if (pyStrip(c.text.replaceAll(_punkte, '')).isEmpty) {
            befund(name, 'SchuCu-Zeile leer: ${ohneDoppelpunkt(titel)}');
          } else if (_platzhalterTag.hasMatch(c.text)) {
            befund(name, 'SchuCu-Zeile mit Platzhalter der Vorlage: ${ohneDoppelpunkt(titel)}');
          }
        }
      }
    }

    // Zeitrichtwert
    int? richt;
    final w = werte['gepl. Zeitrichtwert:'] ?? '';
    final mm = _minuten.firstMatch(w);
    final us = _stunden.firstMatch(w);
    if (mm != null) {
      richt = pruefZahl(mm[1]!);
    } else if (us != null) {
      richt = pruefZahl(us[1]!) * _ustd;
    }
    if (richt == null) {
      befund(name, 'Zeitrichtwert nicht lesbar (erwartet "n UStd" oder "n min")');
    }

    if (art == 'Berufliches Gymnasium') {
      // Lehrplan des Fachs unter „Curricularer Bezug"
      final bezug = zeilen
          .expand((z) => z)
          .firstWhere((c) => c.klasse == 'lssubhead' && c.text == 'Curricularer Bezug:');
      for (final link in bezug.links) {
        final href = link[0], text = link[1]!;
        if (href == null || !href.startsWith('http') || '$href$text'.contains('<') || text.isEmpty) {
          befund(name, 'SchuCu: Link zum Lehrplan des Fachs nicht ausgefüllt');
        }
      }
      if (bezug.links.isEmpty && (bezug.span.isEmpty || bezug.span.contains('<'))) {
        befund(name, 'SchuCu: Lehrplan des Fachs fehlt unter "Curricularer Bezug"');
      }
      // Kompetenzbereiche: nur abgedeckte Buchstaben, jeder in der Legende
      var legende = <String>{};
      final absatz = ausgefuellt.isNotEmpty ? ausgefuellt[0] : null;
      if (absatz == null || absatz.isEmpty || absatz.contains('<')) {
        befund(name, 'SchuCu: Legende der Kompetenzbereiche unter der Tabelle fehlt');
      } else {
        legende = findeGruppe(_legende, absatz).toSet();
      }
      final bereiche = werte['Abgedeckte Kompetenzbereiche'] ?? '';
      if (legende.isNotEmpty && bereiche.isNotEmpty && !bereiche.contains('<')) {
        final falsch = [
          for (final b in findeAlle(_bereich, bereiche))
            if (!legende.contains(b)) b,
        ];
        if (falsch.isNotEmpty) {
          befund(
            name,
            'SchuCu: Kompetenzbereich(e) ${falsch.join(', ')} stehen nicht in der '
            'Legende',
          );
        }
      }
    }
    return richt;
  }

  static bool _listenGleichMit(PruefGeruest a, PruefGeruest b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!pruefZeileGleich(a[i], b[i])) return false;
    }
    return true;
  }

  static String _rechtsOhne(String s, String z) {
    var e = s.length;
    while (e > 0 && s[e - 1] == z) {
      e--;
    }
    return s.substring(0, e);
  }

  // ---- Blätter --------------------------------------------------------------
  static final _aufgabe = pyRe(r'^##\s+Aufgabe\s+(\d+)\s*\(([^)]*)\)', multiLine: true);
  static final _klammerTeiler = pyRe(r'[·•]');
  static final _zeitMin = pyReGanz(r'(\d+)\s*min');
  static final _afb = pyReGanz(r'AFB\s*(I{1,3})');
  static final _zeitGesamt = pyRe(r'Zeit gesamt:\*?\*?\s*(\d+)\s*min');

  /// Prüft ein Arbeitsblatt, eine Hilfe oder Vertiefung; gibt die
  /// Nummern seiner Aufgaben zurück.
  List<int> arbeitsblatt(String name) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    final aufgaben = [for (final m in _aufgabe.allMatches(t)) (m[1]!, m[2]!)];
    if (aufgaben.isEmpty) {
      befund(name, 'keine Aufgabe in der Form <h3>Aufgabe n (n min · Sozialform · AFB x)</h3>');
      return [];
    }
    final nummern = [for (final (nr, _) in aufgaben) pruefZahl(nr)];
    if (!pruefListenGleich(nummern, [for (var i = 1; i <= nummern.length; i++) i])) {
      befund(name, 'Aufgaben ${nummern.join(', ')} -- jedes Blatt zählt seine Aufgaben ab 1, ohne Lücke');
    }
    var summe = 0;
    for (final (nr, klammer) in aufgaben) {
      final teile = [for (final x in klammer.split(_klammerTeiler)) pyStrip(x)];
      if (teile.length != 3) {
        befund(name, 'Aufgabe $nr: Klammer braucht drei Teile (Zeit · Sozialform · AFB)');
        continue;
      }
      final [zeit, sozial, afb] = teile;
      final m = pyMatch(_zeitMin, zeit);
      if (m == null) {
        befund(name, 'Aufgabe $nr: Zeit fehlt oder nicht "n min" (${pyRepr(zeit)})');
      } else {
        summe += pruefZahl(m[1]!);
      }
      if (sozial.isEmpty) befund(name, 'Aufgabe $nr: Sozialform fehlt');
      if (pyMatch(_afb, afb) == null) {
        befund(name, 'Aufgabe $nr: AFB fehlt oder nicht I/II/III (${pyRepr(afb)})');
      }
    }
    final m = _zeitGesamt.firstMatch(t);
    if (m == null) {
      befund(name, 'Kopf: "Zeit gesamt: n min" fehlt');
    } else if (pruefZahl(m[1]!) != summe) {
      befund(name, 'Kopf sagt ${m[1]} min, die Aufgaben ergeben $summe');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
    return nummern;
  }

  /// [blatt] sind die Aufgabennummern des Blatts.
  void loesung(String name, List<int> blatt) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    final n = [for (final x in findeGruppe(pruefAufgabeKopf, t)) pruefZahl(x)];
    if (n.length != blatt.length) {
      befund(name, 'Lösung hat ${n.length} Aufgabenabschnitte, das Blatt ${blatt.length}');
    } else if (!pruefListenGleich(n, blatt)) {
      befund(name, 'Lösung hat die Aufgaben ${n.join(', ')}, das Blatt ${blatt.join(', ')}');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
  }

  void infoblatt(String name) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    if (_aufgabe.hasMatch(t)) {
      befund(name, 'Informationsblatt enthält Aufgaben — die gehören auf ein Arbeitsblatt');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
  }

  // ---- Jedes Blatt steht für sich -------------------------------------------

  /// Der Name beginnt mit der Kennung: Unter diesem Namen steht das
  /// Blatt in der Kursübersicht, und mit ihr verweisen die anderen
  /// Blätter hierher.
  void titel(String name, String t) {
    final (k, loes) = pruefKennung(name);
    final soll = _titelSoll(k!, loes);
    final erste = pyLstrip(t).split('\n').first;
    if (pyMatch(pyRe('#\\s+${pyEscape(soll)}(?::|\\s*\$)'), erste) == null) {
      befund(
        name,
        'Name muss mit „$soll:" beginnen -- mit dieser Kennung verweisen '
        'andere Blätter hierher',
      );
    }
  }

  static final _abbOhneKennung = pyRe(r'\bAbb\.\s*([A-Za-z]?\d+)');

  /// Zählung ab 1 und „Abb. n" ohne Kennung -- was sich an einem Blatt
  /// allein prüfen lässt.
  void fuerSich(String name, String t) {
    final (abschnitte, abb, _) = pruefGliederung(t);
    if (!pruefListenGleich(abschnitte, [for (var i = 1; i <= abschnitte.length; i++) i])) {
      befund(name, 'Abschnitte ${abschnitte.join(', ')} -- jedes Blatt zählt seine Abschnitte ab 1, ohne Lücke');
    }
    if (!pruefListenGleich(abb, [for (var i = 1; i <= abb.length; i++) '$i'])) {
      befund(
        name,
        'Abbildungen ${[for (final a in abb) 'Abb. $a'].join(', ')} -- jedes Blatt zählt ab Abb. 1, fortlaufend, ohne '
        'Präfix',
      );
    }
    final rest = t.replaceAll(pruefAbbUnterschrift, ' ').replaceAll(_verweisAbb, ' ');
    for (final m in _abbOhneKennung.allMatches(rest)) {
      final n = m[1]!;
      if (!abb.contains(n)) {
        befund(
          name,
          '"Abb. $n" ohne Blattkennung, aber dieses Blatt hat keine Abb. $n '
          '-- auf einem anderen Blatt: "Abb. $n auf Infoblatt n"',
        );
      }
    }
  }

  static final _infoblattNennung = pyRe(r'Infoblatt\s+\d+');

  /// Verweise zwischen den Blättern. [texte]: Name in der Prüfform ->
  /// Inhalt, alle Seiten außer der SchuCu-Seite.
  void querverweise(Map<String, String> texte) {
    final verzeichnis = <String, String>{}; // Kennung und „Lösung zu …" -> Datei
    for (final d in texte.keys.toList()..sort()) {
      final (k, loes) = pruefKennung(d);
      if (k != null) {
        final schl = loes ? 'Lösung zu $k' : k;
        if (verzeichnis.containsKey(schl)) {
          befund(d, 'dieselbe Kennung "$schl" wie ${verzeichnis[schl]} -- ein Verweis darauf wäre mehrdeutig');
        }
        verzeichnis[schl] = d;
      }
    }
    final glied = {for (final e in texte.entries) e.key: pruefGliederung(e.value)};
    final gemeldet = <(String, String)>{}; // (Datei, Kennung) schon als fehlend gemeldet

    String? ziel(String roh, String d) {
      final z = verzeichnis[verweisSchluessel(roh)];
      if (z == null) gemeldet.add((d, verweisSchluessel(roh)));
      return z;
    }

    // Verweise auf Abschnitte, Abbildungen und Aufgaben anderer Blätter
    // treffen etwas, das es dort gibt -- nach einer Teilung oder
    // Umnummerierung zeigen sie sonst ins Leere.
    for (final MapEntry(key: d, value: t) in texte.entries) {
      for (final m in _verweisAbschnitt.allMatches(t)) {
        final z = ziel(m[1]!, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in _nummernListe(m[2]!))
            if (!glied[z]!.$1.contains(n)) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keinen Abschnitt ${fehlt.join(', ')}');
        }
      }
      for (final m in _verweisAbb.allMatches(t)) {
        final z = ziel(m[2]!, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in _nummernListe(m[1]!))
            if (!glied[z]!.$2.contains('$n')) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keine Abb. ${fehlt.join(', ')}');
        }
      }
      for (final m in _verweisAufgabe.allMatches(t)) {
        final (nrn, blatt) = m[1] != null ? (m[1]!, m[2]!) : (m[4]!, m[3]!);
        final z = ziel(blatt, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in _nummernListe(nrn))
            if (!glied[z]!.$3.contains(n)) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keine Aufgabe ${fehlt.join(', ')}');
        }
      }
      // Jede Kennung, die irgendwo steht, gibt es -- auch im Ablaufplan
      // und in „hilft die Vertiefung zu Arbeitsblatt 3". In Moodle wird
      // daraus ein Link, und der braucht ein Ziel.
      for (final m in blattZiel.allMatches(t)) {
        final s = verweisSchluessel(m[0]!);
        if (!verzeichnis.containsKey(s) && !gemeldet.contains((d, s))) {
          gemeldet.add((d, s));
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
        }
      }
    }

    // Jedes Infoblatt nennt ein Arbeitsblatt (auch Hilfe oder Vertiefung)
    // unter „Dazu" oder in einer „Lies"-Zeile -- eines, das keines nennt,
    // liest niemand. Verwiesen wird nur in diese Richtung; Rückverweise
    // auf dem Infoblatt stünden doppelt und veralteten still.
    final genannt = <String>{};
    for (final MapEntry(key: d, value: t) in texte.entries) {
      final (k, loes) = pruefKennung(d);
      if (k == null || loes || !k.contains('Arbeitsblatt')) continue;
      final m = _dazu.firstMatch(t);
      final zeilen = [?m?[1], ...findeGruppe(_lies, t)];
      for (final zeile in zeilen) {
        genannt.addAll(findeAlle(_infoblattNennung, zeile).map(textNorm));
      }
    }
    for (final k in verzeichnis.keys.toList()..sort()) {
      if (k.startsWith('Infoblatt') && !genannt.contains(k)) {
        befund(verzeichnis[k]!, 'kein Arbeitsblatt nennt $k unter "Dazu" oder in einer "Lies"-Zeile');
      }
    }
  }

  // ---- Querschnitt ----------------------------------------------------------
  static const _html = {'ul', '/ul', 'li', '/li', 'br', 'br/', 'br /'};
  static final _spitz = pyRe(r'<([^>\n]+)>');

  void platzhalter(String name, String t) {
    // Alles in spitzen Klammern, was kein erlaubtes HTML-Element ist,
    // ist ein Platzhalter aus der Vorlage -- auch <n> und <du / Sie>.
    for (final m in _spitz.allMatches(t)) {
      final innen = pyStrip(m[1]!);
      if (_html.contains(innen.toLowerCase()) || innen.startsWith('http')) continue;
      befund(name, 'Platzhalter steht noch da: <${pyKurz(innen, 60)}>');
      return;
    }
  }

  static final _mdLink = pyRe(r'\[([^\]]*)\]\((https?://[^)]+)\)');
  static final _protokollrelativ = pyRe(r'\(//[a-z0-9.-]+/');

  void links(String name, String t) {
    for (final m in _mdLink.allMatches(t)) {
      final text = pyStrip(m[1]!), url = m[2]!;
      if (!text.contains(url) && const ['hier', 'link', 'video', 'dokument', 'mehr', ''].contains(text.toLowerCase())) {
        befund(name, 'Link ohne ausgeschriebene Adresse im Text: [$text](${pyKurz(url, 40)})');
      }
    }
    if (_protokollrelativ.hasMatch(t)) {
      befund(name, 'protokollrelative Adresse (//…) — auf Papier unvollständig');
    }
  }

  static final _bildMitAlt = pyRe(r'!\[([^\]]*)\]\(([^)]+)\)');
  static final _xmlns = pyRe(r'xmlns="[^"]+"');

  void bilder(String name, String t) {
    for (final m in _bildMitAlt.allMatches(t)) {
      final alt = pyStrip(m[1]!), datei = pyStrip(m[2]!);
      if (alt.isEmpty) befund(name, 'Bild ohne Beschreibung: $datei');
      final da = ordner[datei];
      final vorhanden = da != null && (da.text != null || File(da.pfad!).existsSync());
      if (!vorhanden) {
        if (bilddateien) befund(name, 'eingebundene Datei fehlt: $datei');
      } else if (datei.toLowerCase().endsWith('.svg')) {
        final svg = lies(datei);
        if (!svg.contains('<title') || !svg.contains('<desc')) {
          befund(datei, 'SVG ohne <title> und <desc>');
        }
        if (svg.contains('<script') || svg.replaceAll(_xmlns, '').contains('http')) {
          befund(datei, 'SVG mit Skript oder externem Verweis');
        }
      }
    }
  }

  // ---- Hauptlauf ------------------------------------------------------------

  /// Schreibt Hinweise und Befunde; [anzeige] übersetzt die Namen der
  /// Prüfform in das, was der Leser kennt: die Aktivität mit ihrem Ordner
  /// im Entwurf oder ihrer cmid in Moodle.
  int ausgabe(String was, [String Function(String)? anzeige]) {
    for (final h in hinweise) {
      aus.writeln('  $h');
    }
    if (befunde.isEmpty) {
      aus.writeln(
        'OK -- $was, Form vollständig. Ob die Lernsituation trägt, '
        'sagt die Checkliste, nicht diese Prüfung.',
      );
      return 0;
    }
    aus.writeln('${befunde.length} Befund(e):');
    for (var (datei, text) in befunde) {
      if (anzeige != null) {
        datei = anzeige(datei);
        text = text.replaceAllMapped(_entwurfImText, (m) => anzeige(m[0]!));
      }
      aus.writeln('  ${pyLinks(datei, 40)} $text');
    }
    return 1;
  }

  static final _ab00 = pyRe(r'AB-00-.*\.md$');
  static final _abDatei = pyRe(r'AB-\d+-.*\.md$');
  static final _ibDatei = pyRe(r'IB-\d+-.*\.md$');
  static final _materialName = pyRe('$pruefZiel|Handlungssituation');

  /// Alle Prüfungen an der Prüfform; [imTextVerboten] sind Namen des
  /// Entwurfs, die in keinem Text stehen dürfen. Gibt die Dateien der
  /// Prüfform zurück, null: nichts zu prüfen.
  List<String>? pruefen([Set<String> imTextVerboten = const {}]) {
    final dateien = ordner.keys.where((d) => !d.startsWith('.')).toList()..sort();
    const hand = pruefHand;
    if (!dateien.contains(hand)) {
      aus.writeln('Keine Lehrerhandreichung -- ohne sie ist nichts zu prüfen.');
      return null;
    }

    final richt = schucuSeite(dateien);
    final (genannt, namen) = handreichung(hand, richt);

    // AB-00 ist die Handlungssituation für sich: keine Aufgaben, keine Lösung.
    final situation = [for (final d in dateien) if (pyMatch(_ab00, d) != null) d];
    final abs = [
      for (final d in dateien)
        if (pyMatch(_abDatei, d) != null && !situation.contains(d) && !d.endsWith('-loesung.md')) d,
    ];
    final ibs = [for (final d in dateien) if (pyMatch(_ibDatei, d) != null) d];
    if (abs.isEmpty) {
      befund('(Lernsituation)', 'kein Arbeitsblatt -- eine Aktivität „Arbeitsblatt 1: …"');
    }
    for (final d in situation) {
      final t = lies(d);
      titel(d, t);
      fuerSich(d, t);
      platzhalter(d, t);
      links(d, t);
      bilder(d, t);
    }
    for (final ab in abs) {
      final n = arbeitsblatt(ab);
      final loes = '${ab.substring(0, ab.length - 3)}-loesung.md';
      if (!dateien.contains(loes)) {
        final (k, _) = pruefKennung(ab);
        befund(ab, 'Lösung fehlt: „${_titelSoll(k!, true)}: …"');
      } else if (n.isNotEmpty) {
        loesung(loes, n);
      }
    }
    for (final ib in ibs) {
      infoblatt(ib);
    }
    querverweise({
      for (final d in dateien)
        if (d.endsWith('.md') && d != pruefSchucu) d: lies(d),
    });

    // Die Materialübersicht nennt jedes Blatt mit seinem Namen, so wie er
    // in Moodle heißt; ein veralteter Name wäre dort ein Link mit falschem
    // Text.
    final titelVon = <String, String>{}; // Kennung -> Titel des Blatts
    for (final d in dateien) {
      final (k, loes) = pruefKennung(d);
      if (k != null && d.endsWith('.md')) {
        final erste = pyLstrip(lies(d)).split('\n').first;
        titelVon[loes ? 'Lösung zu $k' : k] = textNorm(_linksOhne(erste, '#'));
      }
    }
    for (final n in namen) {
      final m = pyMatch(_materialName, n);
      final s = m != null ? verweisSchluessel(m[0]!) : null;
      if (s != null && titelVon[s] == n) {
        genannt.add(s);
      } else {
        befund(
          hand,
          'Materialübersicht: "${pyKurz(n, 60)}" ist nicht der Name eines Blatts -- '
          'dort steht der Titel, wie er in Moodle heisst',
        );
      }
    }

    // Jedes Blatt kommt in der Handreichung vor.
    for (final d in dateien) {
      if (d == hand || d == pruefSchucu || d.endsWith('-loesung.md')) continue;
      final (k, _) = pruefKennung(d);
      if (k != null && !genannt.contains(k)) {
        befund(d, 'steht weder im Ablaufplan noch in der Materialübersicht');
      }
    }
    // Ebenso jede weitere Aktivität, mit ihrem Namen in Anführungszeichen --
    // und was dort in Anführungszeichen steht, gibt es.
    for (final MapEntry(key: n, value: wo) in weitere.entries) {
      if (!zitiert.contains(n)) {
        befund(
          wo,
          'steht weder im Ablaufplan noch in der Materialübersicht -- dort mit ihrem '
          'Namen in Anführungszeichen („$n")',
        );
      }
    }
    for (final n in zitiert.where((n) => !weitere.containsKey(n)).toList()..sort()) {
      befund(
        hand,
        '„$n" in Ablaufplan oder Materialübersicht ist keine Aktivität dieser Lernsituation '
        '-- in Anführungszeichen steht dort nur der Name einer weiteren Aktivität',
      );
    }

    // Kein Name aus dem Entwurf im Text: In Moodle gibt es nur Aktivitäten,
    // und ein Blatt heißt dort nach seiner Kennung.
    final muster = [
      for (final n in imTextVerboten.toList()..sort())
        (n, pyRe('(?<![\\w.-])${pyEscape(n)}(?![\\w-])')),
    ];
    for (final d in dateien) {
      if (d.endsWith('.md')) {
        final t = lies(d).replaceAll(_bild, ' ');
        for (final (n, m) in muster) {
          if (m.hasMatch(t)) {
            befund(
              d,
              'Name aus dem Entwurf im Text: $n -- in Moodle gibt es ihn nicht; '
              'ein Blatt mit seiner Kennung nennen („Arbeitsblatt 1")',
            );
          }
        }
      }
    }
    return dateien;
  }

  static String _linksOhne(String s, String z) {
    var a = 0;
    while (a < s.length && s[a] == z) {
      a++;
    }
    return s.substring(a);
  }
}

// ---------------------------------------------------------------------------
// Entwurf und Stand in Moodle
// ---------------------------------------------------------------------------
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
  'board', 'kanban', 'checklist', 'wiki', 'quiz', 'folder', 'resource', 'url', 'learningmap', 'subcourse', 'questionnaire', 'choice',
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
final _zitiertGanz = pyReGanz(_zitiertMuster);

/// Ein Name in Anführungszeichen: so nennen Blätter eine weitere Aktivität.
final zitierterName = pruefZitiert;

// Der Name einer Aktivität, die ein Blatt ist: Kennung, dann Doppelpunkt.
final pruefRolle = pyRe(
  r'(Lösung\s+zur?\s+)?(?:(Hilfe|Vertiefung)\s+zu\s+)?(Arbeitsblatt|Infoblatt)\s+(\d+)\s*(?::|$)',
);
// Die Namen der Prüfform, wenn sie in einem Befund stehen.
final _entwurfImText = pyRe(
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

