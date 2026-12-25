import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../lernsituation_pruefung.dart';
import '../lernsituation_html.dart';
import 'schucu_leser.dart';

String pruefHtmlText(String? s) => textNorm(pyUnescape((s ?? '').replaceAll(pruefTag, ' ')));

bool _wahrMoodle(Object? x) => x == true || x == 1 || x == '1' || x == 'true';

/// `str(x or '')` in Python.
String pruefStr(Object? x) => pyWahr(x) ? pyStr(x) : '';

/// `int(x)` in Python für Werte aus JSON.
int _pyInt(Object? x) => switch (x) {
  int i => i,
  double d => d.truncate(),
  bool b => b ? 1 : 0,
  String s => int.parse(pyStrip(s)),
  _ => throw FormatException('keine Zahl: ${pyRepr(x)}'),
};

/// `for x in wert` in Python für Werte aus JSON: eine Liste je Element, ein
/// Objekt je Schlüssel, ein Text je Zeichen.
Iterable<Object?> pruefPyIter(Object? x) => switch (x) {
  List<Object?> l => l,
  Map<Object?, Object?> m => m.keys,
  String s => s.runes.map(String.fromCharCode),
  _ => const [],
};

/// Der Zugang zu den Dateien: nur im Arbeitsordner. Was außerhalb liegt
/// (auch über eine Verknüpfung), gibt es für die Prüfung nicht.
class PruefDateien {
  PruefDateien(String wurzel) : _wurzel = _echt(wurzel) ?? p.normalize(p.absolute(wurzel));
  final String _wurzel;

  static String? _echt(String pfad) {
    try {
      return File(pfad).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  bool _innen(String pfad) {
    final e = _echt(pfad);
    return e != null && (e == _wurzel || p.isWithin(_wurzel, e));
  }

  bool datei(String pfad) => FileSystemEntity.isFileSync(pfad) && _innen(pfad);
  bool ordner(String pfad) => FileSystemEntity.isDirectorySync(pfad) && _innen(pfad);

  /// Eine Textdatei, wie Python sie liest: UTF-8, Zeilenenden zu \n.
  String text(String pfad, {bool ersetzen = false}) {
    if (!_innen(pfad)) throw FileSystemException('außerhalb des Arbeitsordners', pfad);
    return pruefZeilenumbrueche(utf8.decode(File(pfad).readAsBytesSync(), allowMalformed: ersetzen));
  }

  List<int> bytes(String pfad) {
    if (!_innen(pfad)) throw FileSystemException('außerhalb des Arbeitsordners', pfad);
    return File(pfad).readAsBytesSync();
  }

  Object? json(String pfad) => jsonDecode(text(pfad));

  /// Die Namen in einem Ordner (`os.listdir`).
  List<String> liste(String pfad) => [
    for (final e in Directory(pfad).listSync(followLinks: false)) p.basename(e.path),
  ];

  /// `os.walk`: je Ordner (oben zuerst) seine Dateien, sortiert. Verknüpfte
  /// Ordner zählen als Ordner und werden nicht betreten.
  Iterable<(String, String)> walk(String pfad) sync* {
    final dateien = <String>[], unter = <String>[];
    for (final e in Directory(pfad).listSync(followLinks: false)) {
      final typ = FileSystemEntity.typeSync(e.path);
      final istOrdner = typ == FileSystemEntityType.directory ||
          (typ == FileSystemEntityType.link && FileSystemEntity.isDirectorySync(e.path));
      (istOrdner ? unter : dateien).add(p.basename(e.path));
    }
    for (final f in dateien..sort()) {
      yield (pfad, f);
    }
    for (final u in unter..sort()) {
      if (FileSystemEntity.typeSync(p.join(pfad, u), followLinks: false) == FileSystemEntityType.link) {
        continue;
      }
      yield* walk(p.join(pfad, u));
    }
  }
}

/// Eine Aktivität, wie beide Leser sie liefern. [ordner]: wo dateien/ und
/// in Moodle uebersicht.json liegen, bei einem Buch je Kapitel einer; [wo]:
/// wie ein Befund sie nennt.
class PruefSeite {
  PruefSeite(this.modul, this.name, this.erreichbar, this.h, this.md, this.ordner, this.wo);
  final String modul;
  final String name;
  final bool erreichbar;
  final String h;
  final String md;
  final List<String> ordner;
  final String wo;
}

/// Sucht im Arbeitsordner die kurs-*.json, die den Abschnitt enthält.
/// Gibt (Kurs, Titel, [(cmid, modul, name, erreichbar)]) in Moodles
/// Reihenfolge, Unterabschnitte eingeschlossen -- oder null.
(int, String, List<(int, String, String, bool)>)? pruefAbschnittAusKurs(
  PruefDateien fs,
  String ao,
  int abschnittId,
) {
  final kursDatei = pyReGanz(r'kurs-\d+\.json');
  for (final f in fs.liste(ao)..sort()) {
    if (!kursDatei.hasMatch(f)) continue;
    final z = fs.json(p.join(ao, f));
    final zm = z is Map ? z : const {};
    final abschnitte = <int, Map>{
      for (final s in pruefPyIter(zm['section']))
        if (s is Map && pyWahr(s['id'])) _pyInt(s['id']): s,
    };
    if (!abschnitte.containsKey(abschnittId)) continue;
    final cms = <int, Map>{
      for (final c in pruefPyIter(zm['cm']))
        if (c is Map && pyWahr(c['id'])) _pyInt(c['id']): c,
    };
    // Ein Unterabschnitt hängt über delegatesectionid an seiner Aktivität,
    // sonst über parentsectionid am Elternabschnitt (wie in kurs.dart).
    final kinder = <int, List<int>>{};
    for (final s in abschnitte.values) {
      if (pyWahr(s['parentsectionid'])) {
        kinder.putIfAbsent(_pyInt(s['parentsectionid']), () => []).add(_pyInt(s['id']));
      }
    }
    final liste = <(int, String, String, bool)>[];
    final gesehen = <int>{};
    final modPraefix = pyRe(r'^mod_');

    void sammle(int sid) {
      if (gesehen.contains(sid) || !abschnitte.containsKey(sid)) return;
      gesehen.add(sid);
      for (final x in pruefPyIter(abschnitte[sid]!['cmlist'])) {
        final c = cms[_pyInt(x)];
        if (c == null) continue;
        final plugin = pruefStr(c['plugin']).replaceFirst(modPraefix, '');
        final modul = pyWahr(c['module'])
            ? pyStr(c['module'])
            : plugin.isNotEmpty
            ? plugin
            : '?';
        liste.add((_pyInt(c['id']), modul, pruefHtmlText(pruefStr(c['name'])), _wahrMoodle(c['visible'])));
        if (pyWahr(c['delegatesectionid'])) sammle(_pyInt(c['delegatesectionid']));
      }
      for (final k in kinder[sid] ?? const <int>[]) {
        sammle(k);
      }
    }

    sammle(abschnittId);
    final s = abschnitte[abschnittId]!;
    final titel = pruefHtmlText(pyWahr(s['title']) ? pyStr(s['title']) : pruefStr(s['rawtitle']));
    return (int.parse(f.substring(5, f.length - 5)), titel, liste);
  }
  return null;
}

/// HTML in die Prüfform: Überschriften als #, Tabellen mit |, <strong>
/// als **, Bilder als ![alt](name). In einer Textseite steht <h3> für ##, im
/// Buch ist ## das Kapitel und <h3> steht für ###. Links auf Aktivitäten
/// bleiben Text -- sie prüft _links eigens --, Links nach draußen werden
/// [Text](Adresse), damit „hier" als Linktext auffällt.
class PruefZuMarkdown extends PyHtmlLeser {
  PruefZuMarkdown({bool buch = false})
    : ebene = {for (final n in [3, 4, 5, 6]) 'h$n': '#' * (n - 1 + (buch ? 1 : 0))};

  final Map<String, String> ebene;
  final bloecke = <String>[];
  String zeile = '', kopf = '';
  List<List<String>>? tabelle;
  List<String>? zelle;
  final listen = <String>[];
  String? href;

  static final _leerraumKurz = RegExp(r'[ \t\r\n]+');

  void text(String t) {
    final z = zelle;
    if (z != null) {
      z[z.length - 1] += t;
    } else {
      zeile += t;
    }
  }

  void absatz() {
    final z = pyStrip(zeile);
    if (z.isNotEmpty) bloecke.add(kopf + z);
    zeile = '';
    kopf = '';
  }

  @override
  void starttag(String tag, List<Attribut> attrs) {
    final a = attributMap(attrs);
    if (tag == 'table') {
      absatz();
      tabelle = [];
    } else if (tag == 'tr' && tabelle != null) {
      tabelle!.add([]);
    } else if ((tag == 'td' || tag == 'th') && tabelle != null) {
      if (tabelle!.isEmpty) tabelle!.add([]);
      tabelle!.last.add('');
      zelle = tabelle!.last;
    } else if (ebene.containsKey(tag)) {
      absatz();
      kopf = '${ebene[tag]} ';
    } else if (tag == 'p' || tag == 'div' || tag == 'blockquote') {
      if (zelle == null) absatz();
    } else if (tag == 'ul' || tag == 'ol') {
      absatz();
      listen.add(tag);
    } else if (tag == 'li') {
      absatz();
      kopf = listen.isNotEmpty && listen.last == 'ol' ? '1. ' : '- ';
    } else if (tag == 'strong' || tag == 'b') {
      text('**');
    } else if (tag == 'em' || tag == 'i') {
      text('*');
    } else if (tag == 'br') {
      text(zelle != null ? ' ' : '\n');
    } else if (tag == 'img') {
      final src = pruefStr(a['src']);
      text('![${pruefStr(a['alt'])}](${pyUnquote(src.split('/').last)})');
    } else if (tag == 'a') {
      final h = pruefStr(a['href']);
      href = h.startsWith('http') && !pruefAktivitaetslink.hasMatch(h) ? h : null;
      if (href != null && href!.isNotEmpty) text('[');
    }
  }

  @override
  void endtag(String tag) {
    if (tag == 'td' || tag == 'th') {
      zelle = null;
    } else if (tag == 'table' && tabelle != null) {
      final zeilen = [
        for (final z in tabelle!)
          if (z.isNotEmpty) [for (final c in z) textNorm(c)],
      ];
      if (zeilen.isNotEmpty) {
        final md = ['| ${zeilen[0].join(' | ')} |', '|${'---|' * zeilen[0].length}'];
        md.addAll([for (final z in zeilen.skip(1)) '| ${z.join(' | ')} |']);
        bloecke.add(md.join('\n'));
      }
      tabelle = null;
    } else if (ebene.containsKey(tag) || const ['p', 'div', 'blockquote', 'li'].contains(tag)) {
      if (zelle == null) absatz();
    } else if (tag == 'ul' || tag == 'ol') {
      absatz();
      if (listen.isNotEmpty) listen.removeLast();
    } else if (tag == 'strong' || tag == 'b') {
      text('**');
    } else if (tag == 'em' || tag == 'i') {
      text('*');
    } else if (tag == 'a' && href != null && href!.isNotEmpty) {
      text('](${href!})');
      href = null;
    }
  }

  @override
  void daten(String d) {
    if (zelle == null) {
      if (zeile.isEmpty && pyStrip(d).isEmpty) return;
      d = d.replaceAll(_leerraumKurz, ' ');
    }
    text(d);
  }

  String ergebnis() {
    absatz();
    return '${bloecke.join('\n\n')}\n';
  }
}

String pruefZuMarkdown(String h, {bool buch = false}) => (PruefZuMarkdown(buch: buch)..lesen(h)).ergebnis();

/// Der Name des Blatts in der Prüfform, aus der Kennung am Anfang seines
/// Namens; null: kein Blatt.
String? _pruefname(String name, Map<String, PruefSeite> belegt) {
  final m = pyMatch(pruefRolle, name);
  if (m == null) return null;
  final loes = m[1], zusatz = m[2], art = m[3], nr = m[4]!;
  final kern = '${art == 'Arbeitsblatt' ? 'AB' : 'IB'}-${pruefZahl(nr).toString().padLeft(2, '0')}-x';
  final rest =
      (zusatz == 'Hilfe'
          ? '-hilfe'
          : zusatz != null && zusatz.isNotEmpty
          ? '-vertiefung'
          : '') +
      (loes != null && loes.isNotEmpty ? '-loesung' : '');
  // Zwei Aktivitäten mit derselben Kennung: getrennt ablegen, damit die
  // Prüfung „dieselbe Kennung" melden kann.
  var n = '';
  while (belegt.containsKey('$kern$n$rest.md')) {
    n = '${int.parse(n.isEmpty ? '1' : n) + 1}';
  }
  return '$kern$n$rest.md';
}

final _ablaufplanKopf = pyRe(r'^##\s+Ablaufplan\s*$', multiLine: true);

/// Der Name der Aktivität in der Prüfform; null: ohne Rolle in der
/// Lernsituation.
String? pruefRolleVon(String name, String h, String md, Map<String, PruefSeite> belegt) {
  if (name == pruefNameSchucu && !belegt.containsKey(pruefSchucu)) return pruefSchucu;
  final blatt = _pruefname(name, belegt);
  if (blatt != null) return blatt;
  if (name == pruefNameSituation && !belegt.containsKey('AB-00-x.md')) return 'AB-00-x.md';
  if ((name == pruefNameHand || _ablaufplanKopf.hasMatch(md)) && !belegt.containsKey(pruefHand)) {
    return pruefHand;
  }
  // Die Tabelle auf einer Seite mit anderem Namen: Die Prüfung sagt dann,
  // wie die Seite heißen muss.
  if (h.contains('<table class="lernsituation"') && !belegt.containsKey(pruefSchucu)) return pruefSchucu;
  return null;
}

String pruefLiesFeld(PruefDateien fs, String o, String modul) => [
  for (final f in inhaltsFelder[modul]!)
    if (fs.datei(p.join(o, '$f.html'))) fs.text(p.join(o, '$f.html')),
].join('\n');

/// Ein Buch aus kapitel.json und `kapitel-<id>/content_editor.html`, so wie
/// buch_lesen es ablegt und der Entwurf es schreibt: (HTML, Prüfform,
/// [(Ordner, HTML, Eintrag aus kapitel.json)]); null ohne kapitel.json.
(String, String, List<(String, String, Map)>)? pruefLiesBuch(PruefDateien fs, String o) {
  final pfad = p.join(o, 'kapitel.json');
  if (!fs.datei(pfad)) return null;
  final teile = <String>[], roh = <String>[];
  final kapitel = <(String, String, Map)>[];
  for (final k in pruefPyIter(fs.json(pfad))) {
    if (k is! Map) continue;
    final ko = p.join(o, 'kapitel-${pyStr(k['id'])}');
    final f = p.join(ko, 'content_editor.html');
    final h = fs.datei(f) ? fs.text(f) : '';
    teile.add(
      '${pyWahr(k['unterkapitel']) ? '###' : '##'} ${textNorm(pruefStr(k['titel']))}\n\n'
      '${pruefZuMarkdown(h, buch: true)}',
    );
    roh.add(h);
    kapitel.add((ko, h, k));
  }
  return (roh.join('\n'), teile.join('\n'), kapitel);
}

// ---- Die HTML-Regeln am Entwurf -------------------------------------------
// Dieselben wie in references/html.md der Skills und in der Auswertung der
// App (auswertung.dart), die sie beim Lesen meldet: Hier fallen sie auf,
// bevor etwas in Moodle steht. Die Grenze für Rahmenlinien ist dieselbe wie
// _mehrAlsRahmen dort -- wer die eine ändert, ändert beide.
const pruefTabellenteile = {'table', 'thead', 'tbody', 'tfoot', 'tr', 'th', 'td', 'col', 'colgroup'};
final pruefRahmenEigenschaft = pyRe(r'^border(-(top|right|bottom|left))?(-(width|style))?$');
final pruefRahmenWert = pyRe(
  r'^(0|\d*\.?\d+(px|pt|em|rem)|thin|medium|thick|none|hidden|dotted|dashed|solid|double'
  r'|groove|ridge|inset|outset)$',
);
// Elemente, die in Moodle-Inhalten vorkommen. Alles andere in spitzen
// Klammern ist ein Platzhalter der Vorlagen: <Titel>, <n>, <du / Sie>.
final pruefHtmlElemente =
    ('a abbr address article aside audio b bdi bdo blockquote br button caption center cite '
            'code col colgroup data dd del details dfn div dl dt em embed figcaption figure font footer h1 h2 h3 h4 h5 h6 '
            'header hr i iframe img input ins kbd label li main mark math nav object ol optgroup option p param picture pre '
            'q rp rt ruby s samp section select small source span strong sub summary sup svg table tbody td textarea tfoot th '
            'thead time tr track u ul var video wbr')
        .split(' ')
        .toSet();
const pruefBlock = {
  'p', 'div', 'li', 'td', 'th', 'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'br', 'table', 'ul', 'ol',
  'blockquote', 'figure', 'figcaption', 'hr', 'dd', 'dt', 'section', 'pre',
};
// Was aus Markdown hängen bleibt, wenn man HTML schreibt -- im Text außerhalb
// von <code> und <pre>.
final pruefMarkdown = [
  (pyRe(r'\*\*[^*\n]+\*\*'), '<strong>'),
  (pyRe(r'^[ \t]*#{1,6}[ \t]+\S.*', multiLine: true), '<h3> bzw. <h4>'),
  (pyRe(r'!?\[[^\]\n]*\]\([^)\s]+\)'), '<a href> bzw. <img>'),
  (pyRe(r'```'), '<pre> oder, zum Ausfüllen, eine Tabelle'),
  (pyRe(r'`[^`\n]+`'), '<code>'),
];

// Interaktive Elemente: Die Regeln stehen in elemente.dart (elementBefunde),
// derselben Prüfung, an der die App das Schreiben abbricht -- hier fällt der
// Befund schon am Entwurf auf. Bewusste Unterschiede zur App (E17, E22):
//  - Den Kopf (Content-Security-Policy, Wächter) setzt erst die App bei der
//    Übertragung; im Entwurf fehlt er, und das Gerüst mit <head> prüft die
//    App erst beim Einsetzen des Kopfes (elementeVorbereiten), der Entwurf
//    meldet es schon hier.
//  - Die Adresse wird wie in der Python-Vorlage gekürzt (pyKurz) und der
//    Satz endet ohne Punkt.
//  - Entwürfe behalten die Unicode-Grenzen der Python-Vorlage; die App nutzt
//    Dart-Muster. Beide wenden dieselben Regeln mit ihrem jeweiligen Leser an.
final pruefKopfTag = pyRe(r'<head\b', caseSensitive: false);
