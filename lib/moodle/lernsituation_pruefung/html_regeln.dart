import '../lernsituation_pruefung.dart';
import '../elemente.dart';
import '../formeln.dart';
import '../lernsituation_html.dart';
import 'moodle_dateien.dart';

RegExp _entwurfMuster(String muster, bool gross, bool mehrzeilig, bool alles) =>
    pyRe(muster, caseSensitive: gross, multiLine: mehrzeilig, dotAll: alles);

/// Was in einem interaktiven Element nicht geht, je als Satz
/// (references/elemente.md).
List<String> pruefElementFehler(String text) {
  final raus = <String>[];
  if (!pruefKopfTag.hasMatch(ohneKopf(text))) {
    raus.add('braucht ein Gerüst mit <head> (<!DOCTYPE html><html lang="de"><head>…</head><body>…)');
  }
  for (final b in elementBefunde(text, muster: _entwurfMuster)) {
    final adresse = b.adresse;
    raus.add(
      adresse == null
          ? b.satz
          : 'Adresse „${pyKurz(adresse, 60)}": Ein Element lädt nichts und verweist nirgendwohin -- Bilder als SVG im '
                'Element, Verweise in den Text der Seite',
    );
  }
  return raus;
}

// Code in Dateien, die kein Element sind: dieselbe Grenze wie codeInDatei in
// elemente.dart (stellenInDatei). Moodle liefert HTML, SVG und XML direkt
// aus; über einen Link oder in einem neuen Tab geöffnet, liefe ihr Code in
// der Sitzung des Betrachters, und die App lädt so eine Datei nicht hoch.
// Unterschied zur App: Der Entwurf nennt nur die Art der Stelle, nicht ihren
// vollen Text (Befund, nicht Abbruchmeldung).

/// Die Stelle kurz: Tag und Art, ohne Inhalt.
String _stelleKurz(Skriptstelle s) => switch (s.art) {
  SkriptArt.skript => '<script>',
  SkriptArt.srcdoc => '<${s.tag} srcdoc>',
  SkriptArt.javascriptAdresse => 'javascript: an <${s.tag}>',
  SkriptArt.ereignis => '${ereignisName(s.attribut, pyStrip(s.wert))} an <${s.tag}>',
  SkriptArt.komprimiert => skriptstelleText(s),
};

/// Die Stellen mit Code in einer Datei, die der Browser als Dokument öffnet;
/// bei anderen Dateien leer.
List<String> pruefCodeInDatei(String name, List<int> daten) => [
  for (final s in stellenInDatei(name, daten, lesen: _entwurfSkriptstellen)) _stelleKurz(s),
];

// Der Fragmentparser der App repariert HTML und verwirft body-Attribute.
// Entwürfe behalten ihren Leser und ihre Quellreihenfolge; nur die Regel,
// welche Attribute Code auslösen, kommt aus elemente.dart.
List<Skriptstelle> _entwurfSkriptstellen(String html) => (_Skriptstellen()..lesen(html)).stellen;

class _Skriptstellen extends PyHtmlLeser {
  final stellen = <Skriptstelle>[];

  @override
  void starttag(String tag, List<Attribut> attrs) {
    if (tag == 'script') stellen.add((art: SkriptArt.skript, tag: tag, attribut: '', wert: ''));
    for (final (k, w0) in attrs) {
      final w = w0 ?? '';
      final art = skriptArtVonAttribut(k, pyStrip(w), muster: _entwurfMuster);
      if (art != null) stellen.add((art: art, tag: tag, attribut: k, wert: w));
    }
  }

  @override
  void startendtag(String tag, List<Attribut> attrs) => starttag(tag, attrs);
}

// Formelfehler: Die Regeln stehen in formeln.dart (formelBlockPruefen),
// derselben Prüfung, die das Schreiben in Moodle abbricht -- hier fällt der
// Fehler schon am Entwurf auf. Bewusste Unterschiede zur App: Die Blöcke
// liest der Python-nachgebildete Leser (die SchuCu-Tabelle ist vorher
// entfernt), und die Sätze kürzen und normalisieren wie die Python-Vorlage,
// ohne Punkt am Ende.
class _FormelText extends PyHtmlLeser {
  final bloecke = <List<String>>[[]];
  int aus = 0;

  @override
  void starttag(String tag, List<Attribut> attrs) {
    if (formelAuslassen.contains(tag)) {
      aus++;
    } else if (formelBloecke.contains(tag)) {
      bloecke.add([]);
    }
  }

  @override
  void endtag(String tag) {
    if (formelAuslassen.contains(tag)) {
      aus = aus > 0 ? aus - 1 : 0;
    } else if (formelBloecke.contains(tag)) {
      bloecke.add([]);
    }
  }

  @override
  void daten(String d) {
    if (aus == 0) bloecke.last.add(d);
  }
}

String _formelSatz(FormelBefund b) {
  String kurz40(String t) => pyKurz(textNorm(t), 40);
  return switch (b.art) {
    FormelArt.ohneEndeVorAnfang =>
      'Formel ohne Ende: „${kurz40(b.text)}" -- vor dem nächsten Formelanfang fehlt ${b.ende}',
    FormelArt.endeOhneAnfang => 'Formelende „${b.ende}" ohne Anfang: „${textNorm(b.text)}"',
    FormelArt.htmlInFormel =>
      'HTML in der Formel „${kurz40(b.text)}": Zwischen Anfang und Ende steht '
          'ein Tag -- Hervorhebung und Zeilenumbruch macht LaTeX selbst',
    FormelArt.ohneEnde =>
      'Formel ohne Ende: „${kurz40(b.text)}" -- ${b.ende} fehlt im '
          'selben Absatz. Steht ein rohes < darin? Als &lt; oder \\lt schreiben',
    FormelArt.einfacheDollar =>
      'LaTeX zwischen einfachen \$ wird nicht gesetzt: „${kurz40(b.text)}" -- \\( … \\) schreiben',
  };
}

/// Die Formelfehler eines Felds (references/html.md, „Formeln"). Die
/// SchuCu-Tabelle muss vorher heraus.
List<String> pruefFormelFehler(String h) {
  final f = _FormelText()..lesen(h);
  return [
    for (final b in f.bloecke)
      if (b.isNotEmpty)
        for (final x in formelBlockPruefen(b)) _formelSatz(x),
  ];
}

/// Was in einem style-Attribut über Rahmenlinien hinausgeht -- dieselbe
/// Grenze wie _mehrAlsRahmen in auswertung.dart: nur Stärke und Art der
/// Linie, keine Farbe.
List<String> _mehrAlsRahmen(String style) {
  final raus = <String>[];
  for (final d in style.split(';')) {
    final doppel = d.indexOf(':');
    if (doppel < 0) {
      if (pyStrip(d).isNotEmpty) raus.add(pyStrip(d));
      continue;
    }
    final name = pyStrip(d.substring(0, doppel)).toLowerCase();
    final wert = pyStrip(d.substring(doppel + 1)).toLowerCase();
    if (pyMatch(pruefRahmenEigenschaft, name) == null) {
      raus.add(name);
    } else if (pySplit(wert).any((w) => pyMatch(pruefRahmenWert, w) == null)) {
      raus.add('$name: $wert');
    }
  }
  return raus;
}

final _ueberschrift = pyReGanz(r'h[3-6]');
final _htmlDatei = pyRe(r'\.html?$', caseSensitive: false);

/// Prüft ein Feld des Entwurfs gegen die HTML-Regeln: keine
/// style-Attribute außer Rahmenlinien an Tabellen, Überschriften ab <h3>,
/// Bilder mit Alternativtext und img-fluid aus dateien/, Tabellen mit
/// Klasse, <strong>/<em> statt <b>/<i>/<u>, keine leeren Absätze, keine
/// &nbsp;-Ketten, keine Word-Reste, keine übersprungene Überschriftenebene,
/// https statt http, höchstens zwei Kastenarten -- dieselben Befunde wie in
/// auswertung.dart. Dazu Platzhalter der Vorlagen und Markdown-Reste.
/// Sammelt die Dateien, auf die @@PLUGINFILE@@ zeigt. Die SchuCu-Tabelle
/// folgt ihrer Vorlage und kommt vorher heraus.
class PruefHtmlRegeln extends PyHtmlLeser {
  final befunde = <String>[];
  final dateien = <String>[];
  final textStuecke = <String>[];
  final elemente = <String>{}; // Dateien, die ein Rahmen als Element einbindet
  int svg = 0, code = 0;
  int ebene = 2;
  final kaesten = <String>{};
  (int, bool)? absatz;

  void befund(String t) {
    if (!befunde.contains(t)) befunde.add(t);
  }

  @override
  void starttag(String tag, List<Attribut> attrs) {
    element(tag, attributMap(attrs), starttagText ?? tag);
    if (tag == 'svg') {
      svg++;
    } else if ((tag == 'code' || tag == 'pre') && svg == 0) {
      code++;
    }
  }

  @override
  void startendtag(String tag, List<Attribut> attrs) =>
      element(tag, attributMap(attrs), starttagText ?? tag);

  @override
  void endtag(String tag) {
    if (tag == 'svg' && svg > 0) {
      svg--;
    } else if ((tag == 'code' || tag == 'pre') && code > 0 && svg == 0) {
      code--;
    }
    if (tag == 'p' && absatz != null && svg == 0) {
      final (anfang, mitInhalt) = absatz!;
      if (!mitInhalt && pyStrip(textStuecke.skip(anfang).join().replaceAll('\xa0', ' ')).isEmpty) {
        befund('leerer Absatz -- Abstand kommt aus den Stylesheets, nicht aus leeren Zeilen');
      }
      absatz = null;
    }
    if (pruefBlock.contains(tag)) textStuecke.add('\n');
  }

  @override
  void daten(String d) {
    if (svg > 0) return;
    if (d.contains('\xa0\xa0')) befund('&nbsp;-Kette zum Einrücken -- eine Liste oder ein neuer Absatz');
    if (code == 0) textStuecke.add(d);
  }

  void element(String tag, Map<String, String?> a, String roh) {
    // Code im Text: dieselbe Grenze wie codeImTextBefunde in elemente.dart
    // -- die App schriebe das Blatt nicht. Auch in einer eingebetteten
    // Zeichnung, die sonst eigene Regeln hat.
    if (tag == 'script') {
      befund('Code im Text (<script>) -- Interaktives als Element in einen Rahmen (references/elemente.md)');
      return;
    }
    for (final MapEntry(key: k, value: w0) in a.entries) {
      final w = w0 ?? '';
      // Welche Attribute Code sind, entscheidet die App (skriptArtVonAttribut);
      // die Sätze sind die des Entwurfs.
      switch (skriptArtVonAttribut(k, pyStrip(w), muster: _entwurfMuster)) {
        case SkriptArt.ereignis:
          befund(
            'Code im Text (${ereignisName(k, pyStrip(w))} an <$tag>) -- Interaktives als Element '
            '(references/elemente.md)',
          );
        case SkriptArt.srcdoc:
          befund('<$tag srcdoc>: Der Moodle-Editor löscht ihn -- als Elementdatei in dateien/ einbinden');
        case SkriptArt.javascriptAdresse:
          befund('javascript:-Adresse an <$tag> -- Code gehört in ein Element');
        case _:
          break;
      }
    }
    if (svg > 0) return; // eine eingebettete Zeichnung hat eigene Elemente
    if (pruefBlock.contains(tag)) textStuecke.add('\n');
    if (tag == 'iframe') {
      final src = pruefStr(a['src']);
      if (src.startsWith('@@PLUGINFILE@@/') && _htmlDatei.hasMatch(src)) {
        elemente.add(pyUnquote(src.substring('@@PLUGINFILE@@/'.length)));
        final sandbox = pySplit(pruefStr(a['sandbox']).isEmpty ? '-' : pruefStr(a['sandbox'])).toSet().toList()..sort();
        if (sandbox.join(' ') != 'allow-scripts') {
          befund('Element ${src.substring(15)} ohne sandbox="allow-scripts" -- die App schreibt es so nicht');
        }
        if (a.containsKey('allow') || a.containsKey('allowfullscreen')) {
          befund('Element ${src.substring(15)} mit allow oder allowfullscreen -- die App schreibt es so nicht');
        }
        if (pyStrip(pruefStr(a['title'])).isEmpty) {
          befund('Element ${src.substring(15)} ohne title -- er sagt Screenreadern, was es ist');
        }
      }
    }
    if (!pruefHtmlElemente.contains(tag)) {
      befund('Platzhalter steht noch da: ${pyKurz(textNorm(roh), 60)}');
      return;
    }
    final style = a['style'];
    if (style != null) {
      if (!pruefTabellenteile.contains(tag)) {
        befund('style-Attribut an <$tag> -- das Aussehen kommt aus den Stylesheets von Moodle');
      } else if (_mehrAlsRahmen(style).isNotEmpty) {
        befund('style-Attribut an <$tag> mit mehr als Rahmenlinien (${_mehrAlsRahmen(style).join(', ')})');
      }
    }
    final klassen = pySplit(pruefStr(a['class']));
    if (klassen.any((k) => k.startsWith('Mso'))) {
      befund('Word-Rest class="Mso…" -- das HTML neu schreiben, nicht übernehmen');
    }
    if (tag == 'p') {
      absatz = (textStuecke.length, false);
    } else if (const ['img', 'iframe', 'video', 'audio', 'object'].contains(tag) && absatz != null) {
      absatz = (absatz!.$1, true);
    }
    if (klassen.contains('alert')) {
      kaesten.addAll(klassen.where((k) => k.startsWith('alert-')));
    }
    if (tag == 'h1' || tag == 'h2') {
      befund('<$tag>: Überschriften beginnen bei <h3>, h1 und h2 sind Moodle vorbehalten');
    } else if (_ueberschrift.hasMatch(tag)) {
      final n = int.parse(tag[1]);
      if (n > ebene + 1) befund('<$tag> folgt auf <h$ebene>: Ebene übersprungen');
      ebene = n;
    } else if (const ['b', 'i', 'font', 'center'].contains(tag)) {
      befund('<$tag> -- zur Hervorhebung <strong> oder <em>, sonst nichts');
    } else if (tag == 'u') {
      befund('<u> -- Unterstrichenes hält jeder für einen Link; <strong> oder <em>');
    } else if (tag == 'table' && !klassen.contains('table')) {
      befund('Tabelle ohne class="table" (etwa "table table-bordered")');
    } else if (tag == 'img') {
      final src = pruefStr(a['src']);
      if (pyStrip(pruefStr(a['alt'])).isEmpty) befund('Bild ohne Alternativtext: ${pyKurz(src, 60)}');
      if (!klassen.contains('img-fluid')) befund('Bild ohne class="img-fluid": ${pyKurz(src, 60)}');
      if (!src.startsWith('@@PLUGINFILE@@/')) {
        befund(
          'Bild „${pyKurz(src, 60)}": src="@@PLUGINFILE@@/<name>" und die Datei in dateien/ -- '
          'Moodle speichert sie so selbst',
        );
      }
    }
    for (final attr in ['href', 'src']) {
      final w = pruefStr(a[attr]);
      if (w.startsWith('@@PLUGINFILE@@/')) {
        dateien.add(pyUnquote(w.substring('@@PLUGINFILE@@/'.length)));
      } else if (w.startsWith('//')) {
        befund('protokollrelative Adresse ${pyKurz(w, 60)} -- mit https: davor, auf Papier sonst unvollständig');
      } else if (w.startsWith('http://')) {
        befund('unverschlüsselte Adresse ${pyKurz(w, 60)} -- https://');
      }
    }
  }

  List<String> ergebnis() {
    if (kaesten.length > 2) {
      befund('mehr als zwei Kastenarten: ${(kaesten.toList()..sort()).join(', ')} -- höchstens zwei je Seite');
    }
    final text = textStuecke.join();
    for (final (muster, ersatz) in pruefMarkdown) {
      final m = muster.firstMatch(text);
      if (m != null) befund('Markdown im HTML: „${pyKurz(textNorm(m[0]!), 40)}" -- $ersatz');
    }
    return befunde;
  }
}
