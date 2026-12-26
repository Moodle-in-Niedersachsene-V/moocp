import '../lernsituation_pruefung.dart';
import '../lernsituation_html.dart';

typedef PruefGliederung = (List<int>, List<String>, List<int>);

/// Nummerierte Abschnitte, Bildunterschriften und Aufgaben eines Blatts.
PruefGliederung pruefGliederung(String t) => (
  [for (final n in findeGruppe(pruefAbschnittKopf, t)) pruefZahl(n)],
  findeGruppe(pruefAbbUnterschrift, t),
  [for (final n in findeGruppe(pruefAufgabeKopf, t)) pruefZahl(n)],
);

bool pruefListenGleich<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---- SchuCu-Tabelle ----------------------------------------------------------

class PruefZelle {
  PruefZelle(this.klasse, this.colspan);
  final String? klasse;
  final String? colspan;
  String text = '';
  String span = '';
  final links = <List<String?>>[];
}

/// Zerlegt die SchuCu-Tabelle in Zeilen und Zellen.
///
/// Je Zelle: Klasse, colspan, Text ohne <span> (das ist die Beschriftung),
/// Text im <span>, Links (href, Text). Dazu die Absätze unter der Tabelle,
/// je als [style, Text].
class _SchucuLeser extends PyHtmlLeser {
  final zeilen = <List<PruefZelle>>[];
  PruefZelle? zelle;
  int span = 0;
  List<String?>? a;
  final absaetze = <(String?, String)>[];
  bool inP = false;

  @override
  void starttag(String tag, List<Attribut> attrs) {
    final at = attributMap(attrs);
    if (tag == 'tr') {
      zeilen.add([]);
    } else if (tag == 'td') {
      zelle = PruefZelle(
        at.containsKey('class') ? at['class'] : '',
        at.containsKey('colspan') ? at['colspan'] : '1',
      );
      // Eine Zelle vor jeder Zeile gibt es in keiner Vorlage; sie steht dann
      // in einer eigenen Zeile und weicht so von der Vorlage ab.
      if (zeilen.isEmpty) zeilen.add([]);
      zeilen.last.add(zelle!);
    } else if (tag == 'span' && zelle != null) {
      span++;
    } else if (tag == 'a' && zelle != null) {
      a = [at.containsKey('href') ? at['href'] : '', ''];
      zelle!.links.add(a!);
    } else if (tag == 'br' && zelle != null) {
      zelle!.text += ' ';
    } else if (tag == 'p' && zelle == null) {
      inP = true;
      absaetze.add((at['style'], ''));
    } else if (tag == 'br' && inP) {
      final (s, t) = absaetze.last;
      absaetze.last = (s, '$t ');
    }
  }

  @override
  void endtag(String tag) {
    if (tag == 'td') {
      zelle = null;
    } else if (tag == 'span' && span > 0) {
      span--;
    } else if (tag == 'a') {
      a = null;
    } else if (tag == 'p') {
      inP = false;
    }
  }

  @override
  void daten(String d) {
    final z = zelle;
    if (z != null) {
      if (span > 0) {
        z.span += d;
      } else {
        z.text += d;
      }
      if (a != null) a![1] = '${a![1]}$d';
    } else if (inP) {
      final (s, t) = absaetze.last;
      absaetze.last = (s, t + d);
    }
  }
}

(List<List<PruefZelle>>, List<(String?, String)>) pruefLiesTabelle(String roh) {
  final l = _SchucuLeser()..lesen(roh);
  for (final z in l.zeilen) {
    for (final c in z) {
      c.text = textNorm(c.text);
      c.span = textNorm(c.span);
      for (final link in c.links) {
        link[1] = textNorm(link[1]!);
      }
    }
  }
  return (l.zeilen, [for (final (s, t) in l.absaetze) (s, textNorm(t))]);
}

typedef PruefGeruest = List<List<(String?, String?, String?)>>;

/// Aufbau ohne Inhalt: je Zelle Klasse, colspan und -- außer bei
/// Datenzellen -- die Beschriftung.
PruefGeruest pruefGeruestVon(List<List<PruefZelle>> zeilen) => [
  for (final z in zeilen)
    [for (final c in z) (c.klasse, c.colspan, c.klasse == 'lsdata' ? null : c.text)],
];

bool pruefZeileGleich(List<(String?, String?, String?)> a, List<(String?, String?, String?)> b) =>
    pruefListenGleich(a, b);

bool pruefLinksGleich(List<List<String?>> a, List<List<String?>> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!pruefListenGleich(a[i], b[i])) return false;
  }
  return true;
}

typedef PruefVorlage = (PruefGeruest, List<List<PruefZelle>>, List<(String?, String)>);

String pruefZeilenumbrueche(String t) => t.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
