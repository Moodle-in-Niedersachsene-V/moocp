// Interaktive Elemente: kleine HTML-Anwendungen in einer Seite, zum
// Ausprobieren und Üben, ohne Bewertung und ohne Gedächtnis. Wofür und wie
// steht für die KI im Skill moodle (references/elemente.md).
//
// Ein Element ist eine eigene HTML-Datei im Dateibereich des Editorfelds,
// eingebunden wie ein Bild:
//   <iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/name.html" title="…" height="…"></iframe>
// Warum so, gemessen auf der Testinstanz (09.10.2026):
//   - Ein Skript direkt im Text läuft in der Sitzung jedes Betrachters, auch
//     der Lehrkraft, und könnte mit deren Rechten lesen und senden -- an der
//     Sperrliste vorbei (A1). Deshalb weist die App neue Skripte im Text ab
//     (skripteImTextPruefen); was schon in Moodle stand, bleibt (E17).
//   - Im Rahmen ohne allow-same-origin hat das Element keine Herkunft:
//     Cookie, localStorage und die Moodle-Seite sperrt der Browser
//     (SecurityError).
//   - Der Inhalt im Text selbst (<iframe srcdoc>) geht nicht: Der
//     Moodle-Editor streicht srcdoc beim nächsten Speichern ersatzlos, und
//     ein Filter vor manchen Instanzen weist Formulare mit srcdoc oder
//     <script> ab (HTTP 403, auf der Testinstanz bei Abschnitt und
//     Buchkapitel, nicht bei Textseite und Textfeld). src und sandbox lässt
//     der Editor stehen, die Datei bleibt Byte für Byte; hochgeladene
//     Dateien lässt der Filter durch.
//   - Den Kopf der Datei setzt die App ([elementKopf]): eine
//     Content-Security-Policy, die jedes Laden und Senden sperrt außer
//     Stylesheets, Schriften und Bildern des eigenen Moodle, und einen
//     Wächter. Die Datei hat eine eigene Adresse; direkt geöffnet liefe sie
//     mit der Herkunft von Moodle und könnte etwa Cookies lesen, die die
//     Policy nicht schützt. Kann der Wächter Cookies lesen, ist das so, und
//     er schaltet den Rest der Datei zu Text um (<plaintext>): Kein weiteres
//     Skript läuft. Das hängt nicht daran, was im Code steht, sondern nur
//     daran, ob der Browser abschottet -- verschleierter Code kommt daran
//     nicht vorbei. Die Prüfung am Text ([elementFehler]) meldet früh, was
//     Policy und Rahmen ohnehin sperren würden, damit kein Element still
//     scheitert. Eine Lücke lässt die Policy: Der Rahmen kann sich selbst
//     auf eine andere Adresse umleiten (location). An Seite und Sitzung
//     kommt er dabei nicht, verriete aber die IP-Adresse; eine fremde
//     Adresse im Text fängt deshalb [elementFehler] ab.
//   - Dasselbe gilt für jede Datei, die der Browser als Dokument öffnet
//     (HTML, SVG, XML): Moodle liefert sie aus dem Dateibereich direkt aus,
//     über einen Link, in einem neuen Tab oder als <embed>, und ihr Code
//     liefe mit der Sitzung des Betrachters. Elemente schützt der Wächter;
//     jede andere solche Datei darf keinen Code enthalten ([dateienPruefen]).
//   - Fehler im Element meldet der Kopf mit postMessage an die Seite; dort
//     hört nur das Bildschirmfoto zu (bildschirmfoto.dart), in Moodle
//     niemand.
//   - Das Stylesheet des Themes kommt von der Anmeldeseite
//     (MoodleZugang.themeStylesheet): Knöpfe und Felder sehen aus wie im Kurs.
//     Eine veraltete Revision liefert Moodle weiter aus, das Element behält
//     sein Aussehen also, wenn die Administration die Caches leert. Bindet
//     das Theme fremde Schriften ein (auf der Testinstanz Google Fonts per
//     @import), sperrt die Policy sie im Element: keine Anfrage.
//   - Gedruckt ersetzt die Druckaufbereitung „Aufgabenblatt-Druck" den Rahmen
//     durch „[Eingebetteter Inhalt – nur online verfügbar]".
//
// Nicht in Fragen und Wikis: In einer Frage gibt es STACK mit JSXGraph, und
// beide Wege schreiben keine eingebundenen Dateien.

import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'auswertung.dart' show dateiname, kurz;
import 'instanzadresse.dart';
import 'moodle_zugang.dart';
import 'stack_skripte.dart';

const String kopfAnfang = '<!-- moocp: Kopf des Elements, setzt die App -->';
const String kopfEnde = '<!-- /moocp -->';

/// Ob eine eingebundene Datei ein Element sein kann.
bool istElementdatei(String name) => RegExp(r'\.html?$', caseSensitive: false).hasMatch(name);

/// Der Kopf, den die App an den Anfang jeder Elementdatei setzt. [instanz]:
/// die Moodle-Instanz; [stylesheet]: Moodle-Pfad des Theme-Stylesheets oder
/// null. Die CSP nennt nur die Herkunft der Instanz, das Stylesheet kommt von
/// der Instanzadresse (E40).
String elementKopf(Instanzadresse instanz, {String? stylesheet}) {
  final h = instanz.wurzel.origin;
  return [
    kopfAnfang,
    '<meta charset="utf-8">',
    '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; '
        'style-src \'unsafe-inline\' $h; font-src data: $h; img-src data: $h; form-action \'none\'; '
        'base-uri \'none\'">',
    '<script>',
    // Nicht abgeschottet heißt: Cookies lesbar. Dann wird der Rest der Datei
    // Text, und kein Skript darin läuft.
    "try { document.cookie; document.write('<p>Dieses Element läuft nur eingebettet in Moodle.</p>"
        "<plaintext hidden>'); } catch (e) {}",
    "addEventListener('error', function (e) { parent.postMessage({ moocpFehler: e.message + ' (Zeile ' + "
        "e.lineno + ')' }, '*'); });",
    "addEventListener('unhandledrejection', function (e) { parent.postMessage({ moocpFehler: "
        "'Unbehandelt: ' + e.reason }, '*'); });",
    '</script>',
    // Die Adresse ist schon dekodiert; unmaskiert läse der Browser ein
    // wörtliches „&amp;" darin als „&" und lüde eine andere.
    if (stylesheet != null)
      '<link rel="stylesheet" href="${const HtmlEscape(HtmlEscapeMode.attribute).convert(instanz.absolut(stylesheet))}">',
    kopfEnde,
  ].join('\n');
}

/// Der Kopf für die Sitzung von [moodle].
String elementKopfFuer(MoodleZugang moodle) {
  final instanz = moodle.instanz;
  if (instanz == null) throw NichtAngemeldet();
  return elementKopf(instanz, stylesheet: moodle.themeStylesheet);
}

final RegExp _kopf = RegExp('${RegExp.escape(kopfAnfang)}[\\s\\S]*?${RegExp.escape(kopfEnde)}\\n?');

/// Ob die Datei einen Kopf der App trägt (in welcher Fassung auch immer).
bool hatKopf(String text) => _kopf.hasMatch(text);

/// Der Text ohne den Kopf der App.
String ohneKopf(String text) => text.replaceAll(_kopf, '');

/// Setzt [kopf] direkt hinter `<head>`; ein alter Kopf der App fällt weg.
/// Davor darf nur Doctype, `<html>` und Kommentar stehen -- sonst liefe etwas
/// vor dem Wächter.
String mitKopf(String text, String kopf) {
  final t = ohneKopf(text);
  final m = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(t);
  if (m == null) {
    throw MoodleFehler('braucht ein Gerüst mit <head> (<!DOCTYPE html><html lang="de"><head>…</head><body>…)');
  }
  final davor = t
      .substring(0, m.start)
      .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
      .replaceAll(RegExp(r'<!doctype[^>]*>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<html\b[^>]*>', caseSensitive: false), '')
      .trim();
  if (davor.isNotEmpty) throw MoodleFehler('vor <head> steht etwas: „${kurz(davor, 40)}"');
  return '${t.substring(0, m.end)}\n$kopf${t.substring(m.end)}';
}

/// Die Schreibprüfung nutzt Dart-Muster, Entwürfe die Unicode-Semantik ihrer
/// Python-Vorlage. Die Regeln bleiben in beiden Fällen dieselben.
typedef ElementMuster = RegExp Function(String muster, bool caseSensitive, bool multiLine, bool dotAll);

RegExp _dartMuster(String muster, bool caseSensitive, bool multiLine, bool dotAll) =>
    RegExp(muster, caseSensitive: caseSensitive, multiLine: multiLine, dotAll: dotAll);

String _code(String t, ElementMuster muster) => [
      for (final m in muster(r'<script\b[^>]*>(.*?)</script\s*>', false, false, true).allMatches(t)) m.group(1)!,
      for (final m in muster(r'''\son[a-z]+\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''', false, false, false).allMatches(t))
        m.group(1) ?? m.group(2) ?? m.group(3)!,
    ].join('\n');

/// Ein Befund an einem Element: entweder eine fremde [adresse] (der Satz
/// dazu hängt vom Aufrufer ab, weil er die Adresse anders kürzt) oder der
/// fertige [satz].
typedef ElementBefund = ({String? adresse, String satz});

/// Die Regeln für ein Element in fester Reihenfolge, geprüft ohne den Kopf
/// der App. Die einzige Quelle: [elementFehler] (Schreiben) und die Prüfung
/// von Entwürfen (`lernsituation_pruefen`) bilden daraus je ihren Wortlaut.
List<ElementBefund> elementBefunde(String text, {ElementMuster muster = _dartMuster}) {
  final t = ohneKopf(text);
  final code = _code(t, muster);
  final aus = <ElementBefund>[];
  RegExp bauen(String text, bool gross, bool mehrzeilig) => muster(text, gross, mehrzeilig, false);
  void wenn(String muster, String satz, {bool gross = false, bool nurCode = false}) {
    if (bauen(muster, gross, false).hasMatch(nurCode ? code : t)) aus.add((adresse: null, satz: satz));
  }

  // Adressen in Attributen, CSS und Zeichenketten. Namensräume des W3C
  // (SVG, XLink, MathML) sind keine Quelle, createElementNS braucht sie.
  for (final m in bauen('''(?:[=("'`]\\s*|@import\\s+)((?:https?:)?//[^\\s"'`)<>]+)''', false, false)
      .allMatches(t)) {
    final adresse = m.group(1)!;
    if (bauen(r'^(?:https?:)?//www\.w3\.org/', false, false).hasMatch(adresse)) continue;
    aus.add((adresse: adresse, satz: ''));
    break;
  }
  for (final (muster, was) in netzSchnittstellen) {
    if (bauen(muster.pattern, muster.isCaseSensitive, muster.isMultiLine).hasMatch(code)) {
      aus.add((adresse: null, satz: 'Im Code steht $was: Ein Element lädt und sendet nichts.'));
    }
  }
  wenn(r'\b(?:localStorage|sessionStorage|indexedDB)\b|document\s*\.\s*cookie',
      'Speichern im Browser: Ein Element merkt sich nichts, und der Rahmen sperrt es.', gross: true, nurCode: true);
  wenn(r'(?<![\w$.])(?:window\s*\.\s*)?(?:parent|top|opener)\s*\.',
      'Zugriff auf die Moodle-Seite (parent/top/opener): Der Rahmen sperrt ihn.', gross: true, nurCode: true);
  wenn(r'<script\b[^>]*\bsrc\s*=', 'Nachgeladenes Skript (<script src>): Der Code steht im Element selbst.');
  wenn(r'<(?:iframe|frame|object|embed)\b', 'Rahmen oder Einbettung im Element: Ein Element bettet nichts ein.');
  wenn(r'<meta\b[^>]*http-equiv', '<meta http-equiv> setzt nur die App (im Kopf).');
  wenn(r'<base\b', '<base> verbiegt Adressen und ist gesperrt.');
  return aus;
}

/// Was in einem Element nicht geht, je als Satz -- geprüft ohne den Kopf der
/// App. Leer: in Ordnung.
List<String> elementFehler(String text) => [
      for (final b in elementBefunde(text))
        b.adresse == null
            ? b.satz
            : 'Adresse „${kurz(b.adresse!, 60)}": Ein Element lädt nichts und verweist nirgendwohin -- Bilder als SVG '
                'im Element, Verweise in den Text der Seite.',
    ];

/// Wie Code an einer Stelle läuft.
enum SkriptArt { skript, ereignis, srcdoc, javascriptAdresse, komprimiert }

/// Eine Stelle, an der Code läuft: Tag, Attribut und Wert (bei `skript` der
/// Inhalt, ohne Attribut).
typedef Skriptstelle = ({SkriptArt art, String tag, String attribut, String wert});

/// Ob das Attribut [k] (klein geschrieben) mit dem Wert [w] Code auslöst:
/// Ereignis-Attribut (auch per SVG-Animation gesetzt: attributeName="on…"),
/// `srcdoc` oder eine `javascript:`-Adresse. Die einzige Regel dafür, für
/// Felder ([skriptstellen]) wie für Entwürfe (`lernsituation_pruefen`).
SkriptArt? skriptArtVonAttribut(String k, String w, {ElementMuster muster = _dartMuster}) {
  if (k.startsWith('on') || (k == 'attributename' && w.trim().toLowerCase().startsWith('on'))) {
    return SkriptArt.ereignis;
  }
  if (k == 'srcdoc') return SkriptArt.srcdoc;
  if (w.replaceAll(muster(r'[\s\x00-\x1f]', true, false, false), '').toLowerCase().startsWith('javascript:')) {
    return SkriptArt.javascriptAdresse;
  }
  return null;
}

/// Der Name des Ereignisses, das ein Attribut auslöst: das Attribut selbst,
/// bei attributeName="on…" der Wert.
String ereignisName(String k, String w) => k.startsWith('on') ? k : w.trim();

/// Die Stellen, an denen in [html] Code läuft: `<script>`, Ereignis-Attribute,
/// `javascript:`-Adressen und `srcdoc`.
List<Skriptstelle> skriptstellenGenau(String html) {
  if (!RegExp(r'''script|\bon[a-z]+\s*=|srcdoc|attributename\s*=\s*["']?\s*on''', caseSensitive: false)
      .hasMatch(html)) {
    return const [];
  }
  final aus = <Skriptstelle>[];
  // Der Code einer STACK-Zeichnung ist kein HTML; ein „a<b" darin hielte der
  // Parser für einen Tag (stack_skripte.dart prüft ihn eigens).
  for (final e in html_parser.parseFragment(ohneJsxgraphCode(html)).querySelectorAll('*')) {
    final tag = e.localName ?? '';
    if (tag == 'script') aus.add((art: SkriptArt.skript, tag: tag, attribut: '', wert: e.text));
    for (final a in e.attributes.entries) {
      final k = '${a.key}'.toLowerCase(), w = a.value;
      final art = skriptArtVonAttribut(k, w);
      if (art != null) aus.add((art: art, tag: tag, attribut: k, wert: w));
    }
  }
  return aus;
}

/// Eine Stelle als voller Text, damit [skripteImTextPruefen] alte von neuen
/// unterscheiden kann.
String skriptstelleText(Skriptstelle s) => switch (s.art) {
      SkriptArt.skript => '<script>${s.wert}</script>',
      SkriptArt.srcdoc => '<${s.tag} srcdoc="${s.wert}">',
      SkriptArt.komprimiert => 'komprimierte SVG, die sich nicht entpacken lässt',
      SkriptArt.ereignis || SkriptArt.javascriptAdresse => '<${s.tag} ${s.attribut}="${s.wert}">',
    };

/// Stellen im Text eines Editorfelds, an denen Code läuft ([skriptstellenGenau]),
/// je als voller Text.
List<String> skriptstellen(String html) => [for (final s in skriptstellenGenau(html)) skriptstelleText(s)];

/// Ein Rahmen, der eine HTML-Datei des Felds einbindet.
typedef ElementRahmen = ({String datei, bool abgeschottet, String markup});

/// Die Rahmen im Text eines Editorfelds, die eine Elementdatei einbinden.
/// Abgeschottet heißt: `sandbox` mit genau `allow-scripts` -- jedes weitere
/// Recht (allow-same-origin, allow-top-navigation …) höbe die Abschottung
/// ganz oder teilweise auf -- und weder `allow` noch `allowfullscreen`, die
/// dem Rahmen Vollbild, Zwischenablage oder Geräte freigeben.
List<ElementRahmen> elementRahmen(String html) {
  if (!html.toLowerCase().contains('<iframe')) return const [];
  return [
    for (final e in html_parser.parseFragment(ohneJsxgraphCode(html)).querySelectorAll('iframe'))
      if (_feldDatei(e.attributes['src'] ?? '') case final datei? when istElementdatei(datei))
        (
          datei: datei,
          abgeschottet: (e.attributes['sandbox'] ?? '-').trim().split(RegExp(r'\s+')).toSet().join(' ') ==
                  'allow-scripts' &&
              !e.attributes.containsKey('allow') &&
              !e.attributes.containsKey('allowfullscreen'),
          markup: e.outerHtml,
        )
  ];
}

String? _feldDatei(String adresse) {
  final a = adresse.trim();
  if (a.startsWith('@@PLUGINFILE@@/') || a.contains('/draftfile.php/') || a.contains('/pluginfile.php/')) {
    return dateiname(a.replaceAll('&amp;', '&'));
  }
  return null;
}

Map<String, int> _zaehlen(Iterable<String> l) {
  final m = <String, int>{};
  for (final s in l) {
    m[s] = (m[s] ?? 0) + 1;
  }
  return m;
}

/// Was in [neu] dazukommt, gegen [alt] gezählt.
List<String> _dazu(List<String> neu, List<String> alt) {
  final vorher = _zaehlen(alt);
  final aus = <String>[];
  for (final s in neu) {
    final n = vorher[s] ?? 0;
    if (n > 0) {
      vorher[s] = n - 1;
    } else {
      aus.add(s);
    }
  }
  return aus;
}

/// Bricht ab, wenn ein Feld eine neue Stelle bekommt, an der Code läuft, oder
/// einen neuen Rahmen ohne Abschottung -- bevor etwas an Moodle geht.
/// [felder]: Feldname -> HTML; [alt]: der Stand beim Lesen (leer beim
/// Anlegen). Was schon in Moodle stand, darf bleiben. [elementeErlaubt]:
/// false in Fragen und Wikis.
void skripteImTextPruefen(Map<String, String> felder,
    {Map<String, String> alt = const {}, bool elementeErlaubt = true}) {
  final fehler = <String>[];
  for (final e in felder.entries) {
    for (final s in _dazu(skriptstellen(e.value), skriptstellen(alt[e.key] ?? ''))) {
      fehler.add('${e.key}.html: ${kurz(s, 80)}');
    }
    final rahmen = elementRahmen(e.value);
    if (!elementeErlaubt) {
      for (final r in rahmen) {
        fehler.add('${e.key}.html: Element ${r.datei} -- hier nicht vorgesehen (nur in Textseite, Textfeld, Buchkapitel, '
            'Abschnitt und Beschreibung einer Aktivität)');
      }
      continue;
    }
    final offen = [for (final r in rahmen) if (!r.abgeschottet) r.markup];
    final altOffen = [for (final r in elementRahmen(alt[e.key] ?? '')) if (!r.abgeschottet) r.markup];
    for (final m in _dazu(offen, altOffen)) {
      fehler.add('${e.key}.html: Rahmen nicht abgeschottet (nur sandbox="allow-scripts", ohne allow und '
          'allowfullscreen): ${kurz(m, 80)}');
    }
  }
  if (fehler.isEmpty) return;
  throw MoodleFehler('Abgebrochen, nichts geschrieben: Code ohne Abschottung.\n'
      '${fehler.map((f) => '  - $f').join('\n')}\n'
      'Code im Text oder in einem offenen Rahmen liefe in der Sitzung jedes Betrachters, auch der Lehrkraft. '
      'Interaktives gehört als Element in einen abgeschotteten Rahmen (Skill moodle: references/elemente.md). '
      'Was schon in Moodle stand, darf bleiben.');
}

/// Was im Text eines Editorfelds Code am Rahmen vorbei wäre, als Zahlen und
/// Dateinamen: Stellen mit Code ([skriptstellen]), Rahmen ohne genau die
/// Abschottung ([ElementRahmen.abgeschottet]) und die Dateien, die abgeschottete
/// Rahmen einbinden. Für die Prüfung eines Archivs, das beim Wiederherstellen
/// dieselben Regeln trifft wie [skripteImTextPruefen] beim Schreiben, aber nichts
/// aus dem Text in eine Meldung setzt (E11).
({int code, int offeneRahmen, List<String> elemente}) codeImText(String html) {
  final rahmen = elementRahmen(html);
  return (
    code: skriptstellen(html).length,
    offeneRahmen: rahmen.where((r) => !r.abgeschottet).length,
    elemente: [for (final r in rahmen) if (r.abgeschottet) r.datei],
  );
}

bool _gleich(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Bereitet die Elementdateien vor, die [felder] einbinden: prüft jede, die
/// neu ist oder sich gegen [stand] geändert hat, und setzt [kopf] ein. Die
/// Datei im Arbeitsordner wird dabei umgeschrieben, damit Hochladen, Freigabe
/// und Rückleseprobe dieselben Bytes sehen. Unverändertes bleibt, wie es in
/// Moodle steht. Bricht ab, bevor etwas an Moodle geht.
void elementeVorbereiten(String quelle, Map<String, String> felder, String kopf, {String? stand}) {
  final fehler = <String>[];
  final namen = {for (final h in felder.values) for (final r in elementRahmen(h)) r.datei};
  for (final n in namen) {
    final f = File(p.join(quelle, 'dateien', n));
    if (!f.existsSync()) continue; // meldet der Aufrufer als fehlend
    final bytes = f.readAsBytesSync();
    if (stand != null) {
      final s = File(p.join(stand, 'dateien', n));
      if (s.existsSync() && _gleich(bytes, s.readAsBytesSync())) continue;
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      fehler.add('$n: kein Text in UTF-8');
      continue;
    }
    final probleme = elementFehler(text);
    if (probleme.isNotEmpty) {
      fehler.addAll(probleme.map((x) => '$n: $x'));
      continue;
    }
    try {
      final neu = mitKopf(text, kopf);
      if (neu != text) f.writeAsStringSync(neu, encoding: utf8);
    } on MoodleFehler catch (x) {
      fehler.add('$n: ${x.meldung}');
    }
  }
  if (fehler.isEmpty) return;
  throw MoodleFehler('Abgebrochen, nichts geschrieben: Elemente, die so nicht laufen würden.\n'
      '${fehler.map((f) => '  - $f').join('\n')}\n'
      'Wie ein Element aussieht: Skill moodle, references/elemente.md.');
}

/// Dateien, die der Browser als Dokument öffnet und deren Code dann mit der
/// Herkunft von Moodle liefe.
final RegExp _dokument = RegExp(r'\.(?:x?html?|xht|shtml|svgz?|xml|xslt?)$', caseSensitive: false);

/// Die Stellen mit Code ([skriptstellenGenau]) in einer Datei, die der
/// Browser als Dokument öffnet; bei anderen Dateien leer. [lesen] bestimmt
/// die Traversierung: Entwürfe behalten ihren Leser in Quellreihenfolge,
/// die Schreibprüfung nutzt den HTML-Fragmentparser.
List<Skriptstelle> stellenInDatei(String name, List<int> bytes,
    {List<Skriptstelle> Function(String) lesen = skriptstellenGenau}) {
  if (!_dokument.hasMatch(name)) return const [];
  var b = bytes;
  if (name.toLowerCase().endsWith('.svgz')) {
    try {
      b = gzip.decode(bytes);
    } on FormatException {
      return const [(art: SkriptArt.komprimiert, tag: '', attribut: '', wert: '')];
    }
  }
  return lesen(utf8.decode(b, allowMalformed: true));
}

/// [stellenInDatei], je als voller Text.
List<String> codeInDatei(String name, List<int> bytes) => [
      for (final s in stellenInDatei(name, bytes)) skriptstelleText(s),
    ];

/// Bricht ab, wenn eine Datei, die hochgeladen werden soll, Code enthält --
/// bevor etwas an Moodle geht. [dateien]: Pfad für die Meldung (dateien/…,
/// bereiche/…) -> Inhalt; ohne die Elemente, die [elementeVorbereiten] schon
/// geprüft und mit dem Kopf versehen hat.
void dateienPruefen(Map<String, List<int>> dateien) {
  final fehler = [
    for (final e in dateien.entries)
      for (final s in codeInDatei(e.key, e.value)) '${e.key}: ${kurz(s, 80)}'
  ];
  if (fehler.isEmpty) return;
  throw MoodleFehler('Abgebrochen, nichts geschrieben: Code in einer Datei, die kein Element ist.\n'
      '${fehler.map((f) => '  - $f').join('\n')}\n'
      'Moodle liefert solche Dateien direkt aus; über einen Link oder in einem neuen Tab geöffnet, liefe der Code '
      'in der Sitzung des Betrachters. Interaktives gehört als Element in einen abgeschotteten Rahmen '
      '(Skill moodle: references/elemente.md).');
}
