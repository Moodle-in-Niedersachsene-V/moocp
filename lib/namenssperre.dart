// Die Regel, nach der moocp einen Text auf mögliche Namen prüft (E36): Jede
// Antwort eines Plugins an die KI und jede Zeile, die ein Plugin ins Protokoll
// schreibt, prüft die App gegen alle Namen, die sie seit ihrem Start für
// dieses Plugin geladen hat. Ein Treffer sperrt nichts von selbst: Bei einer
// Antwort entscheidet die Lehrkraft in einer Datenschutzwarnung, ob sie
// trotzdem an die KI geht (datenschutz.dart); eine Protokollzeile erscheint
// nur als Platzhalter. Hier steht die Regel selbst, ohne Flutter und ohne Ein-
// und Ausgabe; wo geprüft wird, steht in datenschutz.dart (Antworten,
// Pfade), laufende_plugins/aufruf_ausfuehrung.dart, app_adresse/endpunkte.dart und, für Gruppennamen,
// moodle/gruppen_ausgabe.dart.
//
// Die Regel ist bewusst einfach; Tippfehler, Dateiformate und alles Weitere
// fängt das Plugin ab, und falsche Treffer kosten die Lehrkraft nur einen
// Klick:
//
// - Ein Wort ist eine ununterbrochene Folge von Buchstaben, Ziffern und
//   Zeichen, die zu einem Buchstaben gehören (kombinierende Akzente, Unicode
//   \p{L}, \p{N}, \p{M}), dazu unsichtbare Formatzeichen (\p{Cf}, etwa das
//   weiche Trennzeichen), die beim Vergleich wegfallen. Alles andere trennt:
//   Leerraum, Zeilenwechsel, Satzzeichen, Bindestrich, Apostroph, Punkt,
//   Komma, Schrägstrich, Unterstrich, Klammern, Anführungszeichen, Zeichen
//   aus HTML und JSON. Der Unterstrich trennt, damit `erika_mustermann` in
//   einem Dateinamen trifft; der Apostroph, damit „Brien“ auch allein trifft.
// - Namen zerfallen nach derselben Regel in Teile, und jeder Teil trifft für
//   sich, schon der Vorname allein: „Müller-Lüdenscheidt“ trifft
//   „Müller-Lüdenscheidt“, „Müller“ und „Lüdenscheidt“. Wer die Klasse kennt,
//   erkennt eine Person oft am Vornamen.
// - Getroffen wird nur ein ganzes Wort („Max“ trifft nicht „Maximal“), ohne
//   Mindestlänge (auch „Li“ und „Jo“ treffen), gleich in welcher Groß- und
//   Kleinschreibung.
// - Die Schreibweise von Umlauten und Akzenten zählt nicht: ä, ö, ü treffen
//   ae, oe, ue und auch a, o, u, ß trifft ss, und Akzente fallen weg („René“
//   = „Rene“). Ob ein Akzent als eigenes Zeichen kommt oder mit dem
//   Buchstaben verbunden (Unicode-Normalform NFD oder NFC), ist gleich.
// - Falsche Treffer sind in Kauf genommen: Ein Max in der Klasse trifft auch
//   „max. 10 Punkte“. Deshalb sieht die Lehrkraft das Wort im Zusammenhang
//   und entscheidet.
// - Leere Teile und reine Satzzeichen treffen nichts.
// - Einfache Kodierungen zählen nicht ([kodierungenAufgeloest]): Geprüft wird
//   der Text, wie er ist, und dazu in den Formen, die sich durch Auflösen von
//   Unicode-Escapes (Backslash, `u` und vier Hexadezimalziffern wie in JSON,
//   `\u{fc}` wie in JavaScript) und HTML-Zeichenreferenzen (`&#252;`,
//   `&#xfc;`, `&uuml;`) ergeben, auch ineinander geschachtelt bis zu einer
//   festen Tiefe. Was sich nicht auflösen lässt, bleibt stehen, wie es ist;
//   ungültige Kodierung wirft nie und lässt nie etwas durch, denn die Rohform
//   zählt immer mit. Prozentkodierung löst die Prüfung nicht auf: Sie kommt in
//   Antworten von Plugins kaum vor, und falsche Treffer wären häufiger als
//   echte. Das Wort für die Warnung ist das, wie es aufgelöst dasteht.
//
// Nicht abgedeckt: Namen, die ohne Trennung in einem längeren Wort stecken
// („ErikaMustermann“, „Erikas“), Schreibweisen über das hinaus, was die
// Tabelle unten kennt (Vollbreitenbuchstaben, Ligaturen wie „ﬁ“, Buchstaben
// außerhalb der lateinischen Schrift bleiben, wie sie sind, und treffen nur
// sich selbst), andere Kodierungen (Prozent, Base64, Kompression, eigene
// Formate), tiefer geschachtelte Kodierungen und Tippfehler. Base64 bleibt
// mit Absicht draußen: Jede Folge von Buchstaben ließe sich als Base64 lesen,
// und die Prüfung träfe beliebige Wörter.
//
// Schnell auch bei vielen Namen und langen Texten: Jedes Wort des Texts wird
// einmal in seine Vergleichsform gebracht und in einer Menge nachgeschlagen;
// kein regulärer Ausdruck je Name.
//
// Die Namen stehen nur im Arbeitsspeicher, bis die App endet: in keiner Datei,
// keinem Protokoll, keiner Einstellung, keiner Fehlermeldung und keiner
// Antwort. Darum hat keine Klasse hier ein toString, das sie nennt, und es gibt
// keinen Weg, sie auszulesen oder zu entfernen.

import 'dart:typed_data';

import 'datenschutzwarnung.dart' show Herkunft;

/// Ein Wort im Sinn der Sperre (siehe oben).
final _wort = RegExp(r'[\p{L}\p{N}\p{M}\p{Cf}]+', unicode: true);

/// Schnelle Latin-1-Klassifikation (0..255), exakt abgeleitet aus [_wort]:
/// 1 = ASCII-Wortzeichen (0-9, A-Z, a-z),
/// 2 = sonstiges Latin-1-Wortzeichen (exakt wie `\p{L}\p{N}\p{M}`, u. a. Umlaute, ª, º, µ, ², ½),
/// 0 = Trenner (0xAD weiches Trennzeichen bleibt 0 und geht in den Sonderfall).
final Uint8List _latin1Wort = () {
  final t = Uint8List(256);
  for (var c = 0x30; c <= 0x39; c++) {
    t[c] = 1;
  }
  for (var c = 0x41; c <= 0x5A; c++) {
    t[c] = 1;
  }
  for (var c = 0x61; c <= 0x7A; c++) {
    t[c] = 1;
  }
  for (var c = 0x80; c <= 0xFF; c++) {
    if (c != 0xAD && _wort.hasMatch(String.fromCharCode(c))) t[c] = 2;
  }
  return t;
}();

/// Wie oft die Prüfung Kodierungen ineinander auflöst: genug für eine
/// dreifach verschachtelte Referenz, und klein genug, dass ein langer Text
/// schnell geprüft ist (höchstens drei Formen zusätzlich).
const _kodierTiefe = 3;

/// [text], wie er ist, und danach jede verschiedene Form, die sich durch
/// Auflösen von Unicode-Escapes und HTML-Zeichenreferenzen
/// ([_escapesAufgeloest]) ergibt, Stufe für Stufe bis zur [_kodierTiefe].
/// Faul: Wer schon in der Rohform trifft, löst nichts auf.
Iterable<String> kodierungenAufgeloest(String text) sync* {
  yield text;
  var aktuell = text;
  for (var i = 0; i < _kodierTiefe; i++) {
    final neu = _escapesAufgeloest(aktuell);
    if (identical(neu, aktuell) || neu == aktuell) return;
    yield neu;
    aktuell = neu;
  }
}

/// Unicode-Escapes wie in JSON und JavaScript (`\uXXXX`, `\u{X…}`) und
/// HTML-Zeichenreferenzen (`&#…;`, `&#x…;`, benannte aus [_benannt]).
final _escape = RegExp(
  r'\\u\{([0-9A-Fa-f]{1,8})\}|\\u([0-9A-Fa-f]{4})|&#[xX]([0-9A-Fa-f]{1,8});|&#([0-9]{1,10});|&([A-Za-z][A-Za-z0-9]{1,7});',
);

/// Die benannten HTML-Zeichenreferenzen, die die Sperre kennt: die
/// Buchstaben aus Latin-1 (U+00C0 bis U+00FF, in dieser Reihenfolge, mit
/// `times` und `divide` an ihren Plätzen), einige aus Latin Extended-A und die
/// Zeichen, die selbst kodieren (`&amp;`, damit `&amp;#69;` aufgeht).
final Map<String, String> _benannt = () {
  const latin1 =
      'Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml '
      'ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig '
      'agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml '
      'eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml';
  final namen = latin1.split(' ');
  return {
    for (var i = 0; i < namen.length; i++) namen[i]: String.fromCharCode(0xC0 + i),
    'OElig': String.fromCharCode(0x152),
    'oelig': String.fromCharCode(0x153),
    'Scaron': String.fromCharCode(0x160),
    'scaron': String.fromCharCode(0x161),
    'Yuml': String.fromCharCode(0x178),
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
  };
}();

/// Ein Zeichen aus seinem Code-Punkt; jenseits von Unicode das Ersatzzeichen
/// U+FFFD, das wie jedes Nicht-Buchstabenzeichen trennt. Ein einzelnes
/// Ersatzzeichen-Halbteil (Surrogat) bleibt eine Code-Einheit: Zwei
/// nebeneinander (`\ud83d\ude00`) ergeben so ein Zeichen, eines allein trennt.
String _zeichen(int wert) => wert > 0x10FFFF ? String.fromCharCode(0xFFFD) : String.fromCharCode(wert);

/// [s] mit aufgelösten Unicode-Escapes und HTML-Zeichenreferenzen. Unbekannte
/// benannte Referenzen bleiben stehen. Ohne `\u` und `&` kommt [s] selbst
/// zurück.
String _escapesAufgeloest(String s) {
  final hatU = s.contains(r'\u');
  final hatAmp = s.contains('&');
  if (!hatU && !hatAmp) return s;
  // Schneller Pfad mit nativem indexOf, wenn nur HTML-Referenzen (&) vorkommen
  // (der Normalfall bei Moodle-HTML-Seiten).
  if (!hatU) return _htmlReferenzenAufgeloest(s);
  var geaendert = false;
  final neu = s.replaceAllMapped(_escape, (m) {
    if (m[1] case final h?) {
      geaendert = true;
      return _zeichen(int.parse(h, radix: 16));
    }
    if (m[2] case final h?) {
      geaendert = true;
      return _zeichen(int.parse(h, radix: 16));
    }
    if (m[3] case final h?) {
      geaendert = true;
      return _zeichen(int.parse(h, radix: 16));
    }
    if (m[4] case final d?) {
      geaendert = true;
      return _zeichen(int.parse(d));
    }
    final ersatz = _benannt[m[5]!];
    if (ersatz == null) return m[0]!;
    geaendert = true;
    return ersatz;
  });
  return geaendert ? neu : s;
}

/// Löst HTML-Zeichenreferenzen (`&#…;`, `&#x…;`, benannte aus [_benannt]) über
/// direktes `indexOf('&')` auf, ohne eine RegExp über den gesamten Text zu
/// schieben.
String _htmlReferenzenAufgeloest(String s) {
  final n = s.length;
  var pos = s.indexOf('&');
  if (pos < 0) return s;
  StringBuffer? buf;
  var kopiert = 0;

  while (pos >= 0 && pos + 2 < n) {
    final c1 = s.codeUnitAt(pos + 1);
    String? ersatz;
    var ende = -1;

    if (c1 == 0x23 /* # */) {
      var j = pos + 2;
      if (j < n && (s.codeUnitAt(j) == 0x78 /* x */ || s.codeUnitAt(j) == 0x58 /* X */)) {
        final hexStart = j + 1;
        j = hexStart;
        final limit = (hexStart + 8 < n) ? hexStart + 8 : n;
        var val = 0;
        while (j < limit) {
          final ch = s.codeUnitAt(j);
          final d = _hexWert(ch);
          if (d < 0) break;
          val = (val << 4) | d;
          j++;
        }
        if (j > hexStart && j < n && s.codeUnitAt(j) == 0x3B /* ; */) {
          ersatz = _zeichen(val);
          ende = j + 1;
        }
      } else {
        final decStart = j;
        final limit = (decStart + 10 < n) ? decStart + 10 : n;
        var val = 0;
        while (j < limit) {
          final ch = s.codeUnitAt(j);
          if (ch < 0x30 || ch > 0x39) break;
          val = val * 10 + (ch - 0x30);
          j++;
        }
        if (j > decStart && j < n && s.codeUnitAt(j) == 0x3B /* ; */) {
          ersatz = _zeichen(val);
          ende = j + 1;
        }
      }
    } else if ((c1 >= 0x41 && c1 <= 0x5A) || (c1 >= 0x61 && c1 <= 0x7A)) {
      var j = pos + 2;
      final limit = (pos + 9 < n) ? pos + 9 : n;
      while (j < limit) {
        final ch = s.codeUnitAt(j);
        if (ch == 0x3B /* ; */) {
          if (j - (pos + 1) >= 2) {
            final gefunden = _benannt[s.substring(pos + 1, j)];
            if (gefunden != null) {
              ersatz = gefunden;
              ende = j + 1;
            }
          }
          break;
        }
        if (ch >= 128 || _latin1Wort[ch] != 1) break;
        j++;
      }
    }

    if (ersatz != null) {
      buf ??= StringBuffer();
      buf.write(s.substring(kopiert, pos));
      buf.write(ersatz);
      kopiert = ende;
      pos = s.indexOf('&', ende);
    } else {
      pos = s.indexOf('&', pos + 1);
    }
  }

  if (buf == null) return s;
  buf.write(s.substring(kopiert));
  return buf.toString();
}

int _hexWert(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
  if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
  return -1;
}

/// Zeichen, die beim Vergleich wegfallen: kombinierende Zeichen und
/// unsichtbare Formatzeichen.
final _wegfallend = RegExp(r'^[\p{M}\p{Cf}]$', unicode: true);

/// Das kombinierende Trema (U+0308): nach a, o oder u ein Umlaut.
const _trema = 0x0308;

/// Kleinbuchstaben mit Akzent oder Sonderform und ihre Vergleichsformen:
/// zuerst die Form mit e für Umlaute, dann die ohne. Abgedeckt sind die
/// Buchstaben aus Latin-1 und Latin Extended-A und die rumänischen ș und ț
/// sowie ǎ, ǐ, ǒ, ǔ aus Latin Extended-B.
final Map<int, (String, String)> _tabelle = () {
  final t = <int, (String, String)>{
    'ä'.runes.single: ('ae', 'a'),
    'ö'.runes.single: ('oe', 'o'),
    'ü'.runes.single: ('ue', 'u'),
    'ß'.runes.single: ('ss', 'ss'),
    'ẞ'.runes.single: ('ss', 'ss'),
    'æ'.runes.single: ('ae', 'ae'),
    'œ'.runes.single: ('oe', 'oe'),
    'þ'.runes.single: ('th', 'th'),
    'ĳ'.runes.single: ('ij', 'ij'),
  };
  const einfach = {
    'a': 'àáâãåāăąǎ',
    'c': 'çćĉċč',
    'd': 'ďđð',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįıǐ',
    'j': 'ĵ',
    'k': 'ķĸ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŉŋ',
    'o': 'òóôõøōŏőǒ',
    'r': 'ŕŗř',
    's': 'śŝşšșſ',
    't': 'ţťŧț',
    'u': 'ùúûũūŭůűųǔ',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  };
  for (final MapEntry(key: basis, value: zeichen) in einfach.entries) {
    for (final r in zeichen.runes) {
      t[r] = (basis, basis);
    }
  }
  return t;
}();

/// Die beiden Vergleichsformen eines Worts: klein geschrieben, ohne Akzente,
/// ohne unsichtbare Zeichen; in der ersten Umlaute als ae, oe, ue, in der
/// zweiten als a, o, u. Leer, wenn nichts bleibt.
(String, String) _formen(String wort) {
  final klein = wort.toLowerCase();
  // Der häufige Fall: nur ASCII, beide Formen gleich.
  if (!klein.runes.any((r) => r > 0x7f)) return (klein, klein);
  final mitE = StringBuffer();
  final ohne = StringBuffer();
  var letzte = -1;
  for (final r in klein.runes) {
    if (r <= 0x7f) {
      mitE.writeCharCode(r);
      ohne.writeCharCode(r);
      letzte = r;
      continue;
    }
    final ersatz = _tabelle[r];
    if (ersatz != null) {
      mitE.write(ersatz.$1);
      ohne.write(ersatz.$2);
      letzte = -1;
      continue;
    }
    if (_wegfallend.hasMatch(String.fromCharCode(r))) {
      // „u“ mit kombinierendem Trema ist ein ü: in der ersten Form „ue“.
      if (r == _trema && (letzte == 0x61 || letzte == 0x6f || letzte == 0x75)) mitE.write('e');
      letzte = -1;
      continue;
    }
    mitE.writeCharCode(r);
    ohne.writeCharCode(r);
    letzte = -1;
  }
  return (mitE.toString(), ohne.toString());
}

/// Ein Wort in einer Form eines Texts, das einen Namensteil trifft, mit Anfang
/// und Ende (ausschließlich) in UTF-16-Codeeinheiten.
typedef NamenFund = ({int anfang, int ende, Set<Herkunft> herkunft});

/// Die Namen eines Plugins, gegen die die App seine Texte prüft. Namen
/// lassen sich nur hinzufügen, nie entfernen oder abfragen.
class Namenssperre {
  /// Die Vergleichsformen aller Namensteile, je mit ihrer Herkunft.
  final _teile = <String, Set<Herkunft>>{};

  /// Die verschiedenen Namen, je als Folge ihrer Teile; nur zum Zählen.
  final _namen = <String>{};

  /// Schneller Vorfilter für reine ASCII-Wörter:
  /// 1. Je Anfangsbuchstabe (0..127, klein) eine Längen-Bitmaske.
  /// 2. Ein 4096-Bit-Bloom-Filter über den direkt beim Scannen berechneten
  ///    Kleinbuchstaben-Hash. Lehnt >99,5 % aller Wörter ohne Substring-
  ///    Allokation und ohne Map-Nachschlagen ab.
  final Uint32List _asciiLaengen = Uint32List(128);
  final Uint8List _bloom = Uint8List(512);

  /// Schnappschuss der Vergleichsformen für die Prüfung in einem eigenen
  /// Isolate (ohne Verweis auf diese Instanz).
  Map<String, List<Herkunft>> schnappschuss() => {
    for (final e in _teile.entries) e.key: e.value.toList(growable: false),
  };

  /// Erzeugt eine reine Lese-Instanz aus einem [schnappschuss] (für Isolate).
  static Namenssperre ausSchnappschuss(Map<String, List<Herkunft>> daten) {
    final s = Namenssperre();
    for (final e in daten.entries) {
      s._teile[e.key] = e.value.toSet();
      s._indexieren(e.key);
    }
    return s;
  }

  void _indexieren(String schluessel) {
    if (schluessel.isEmpty) return;
    final c = schluessel.codeUnitAt(0);
    if (c < 128) {
      final bit = schluessel.length >= 31 ? 31 : schluessel.length;
      _asciiLaengen[c] |= (1 << bit);
      var h = 0;
      for (var i = 0; i < schluessel.length; i++) {
        final cu = schluessel.codeUnitAt(i);
        if (cu >= 128) return;
        h = ((h * 31) + cu) & 0x7FFFFFFF;
      }
      final idx = h & 4095;
      _bloom[idx >> 3] |= (1 << (idx & 7));
    }
  }

  /// Wie viele verschiedene Namen geladen sind (gleich geschrieben im Sinn
  /// der Regel zählt einmal).
  int get anzahl => _namen.length;

  /// Ob noch kein Name geladen ist.
  bool get leer => _teile.isEmpty;

  /// Ob [name] mindestens einen Teil hat, der trifft: nicht leer, nicht nur
  /// Satzzeichen.
  static bool hatTeile(String name) => _teileVon(name).isNotEmpty;

  /// Die Teile eines Namens als Paare von Vergleichsformen.
  static List<(String, String)> _teileVon(String name) => [
    for (final m in _wort.allMatches(name))
      if (_formen(m[0]!) case final f when f.$1.isNotEmpty) f,
  ];

  /// Nimmt [namen] aus [herkunft] auf; jeder Teil jedes Namens trifft von nun
  /// an für sich. Namen ohne Teile (leer, nur Satzzeichen) treffen nichts.
  void hinzufuegen(Iterable<String> namen, {Herkunft herkunft = Herkunft.pluginName}) {
    for (final name in namen) {
      final teile = _teileVon(name);
      if (teile.isEmpty) continue;
      _namen.add(teile.map((t) => t.$1).join(' '));
      for (final (mitE, ohne) in teile) {
        (_teile[mitE] ??= {}).add(herkunft);
        _indexieren(mitE);
        (_teile[ohne] ??= {}).add(herkunft);
        _indexieren(ohne);
      }
    }
  }

  Set<Herkunft>? _herkunft(String wort) {
    final (mitE, ohne) = _formen(wort);
    if (mitE.isEmpty) return null;
    final a = _teile[mitE];
    final b = _teile[ohne];
    if (a == null) return b;
    if (b == null || identical(a, b)) return a;
    return {...a, ...b};
  }

  Set<Herkunft>? _herkunftAscii(String form, int start, int ende, bool hatGross, int c0Lower, int hash) {
    final len = ende - start;
    final bit = len >= 31 ? 31 : len;
    if ((_asciiLaengen[c0Lower] & (1 << bit)) == 0) return null;
    final idx = hash & 4095;
    if ((_bloom[idx >> 3] & (1 << (idx & 7))) == 0) return null;
    final teil = form.substring(start, ende);
    return _teile[hatGross ? teil.toLowerCase() : teil];
  }

  /// Das erste Wort in [text] oder einer seiner aufgelösten Formen
  /// ([kodierungenAufgeloest]), das einen Namensteil trifft, so wie es dort
  /// steht; null ohne Treffer.
  String? treffer(String text) {
    if (_teile.isEmpty || text.isEmpty) return null;
    for (final form in kodierungenAufgeloest(text)) {
      final liste = fundeIn(form);
      if (liste.isNotEmpty) {
        final f = liste.first;
        return form.substring(f.anfang, f.ende);
      }
    }
    return null;
  }

  /// Jedes Wort in [form], das einen Namensteil trifft, der Reihenfolge
  /// nach. [form] ist ein Text oder eine seiner aufgelösten Formen
  /// ([kodierungenAufgeloest]); die aufgelösten sieht diese Suche nicht.
  List<NamenFund> fundeIn(String form) {
    if (_teile.isEmpty || form.isEmpty) return const <NamenFund>[];
    final aus = <NamenFund>[];
    final n = form.length;
    var i = 0;
    while (i < n) {
      final c = form.codeUnitAt(i);
      if (c < 256) {
        final kl = _latin1Wort[c];
        if (kl == 0) {
          if (c == 0xAD) {
            // Weiches Trennzeichen (\p{Cf}) kann ein Wort beginnen oder verbinden.
            final m = _wort.matchAsPrefix(form, i);
            if (m != null) {
              final h = _herkunft(m[0]!);
              if (h != null) aus.add((anfang: m.start, ende: m.end, herkunft: h));
              i = m.end;
              continue;
            }
          }
          i++;
          continue;
        }
        final start = i;
        var nurAscii = kl == 1;
        var hatGross = c >= 0x41 && c <= 0x5A;
        final c0Lower = hatGross ? c + 32 : c;
        var hash = c0Lower;
        i++;
        var ueberLatin1 = false;
        while (i < n) {
          final ch = form.codeUnitAt(i);
          if (ch < 256) {
            final k = _latin1Wort[ch];
            if (k == 0) {
              if (ch == 0xAD) {
                ueberLatin1 = true;
              }
              break;
            }
            if (k == 1) {
              if (nurAscii) {
                if (ch >= 0x41 && ch <= 0x5A) {
                  hatGross = true;
                  hash = ((hash * 31) + (ch + 32)) & 0x7FFFFFFF;
                } else {
                  hash = ((hash * 31) + ch) & 0x7FFFFFFF;
                }
              }
            } else {
              nurAscii = false;
            }
            i++;
          } else {
            ueberLatin1 = true;
            break;
          }
        }
        if (ueberLatin1) {
          final m = _wort.matchAsPrefix(form, start);
          if (m != null) {
            final h = _herkunft(m[0]!);
            if (h != null) aus.add((anfang: m.start, ende: m.end, herkunft: h));
            i = m.end;
          } else {
            i = start + 1;
          }
        } else if (nurAscii) {
          final h = _herkunftAscii(form, start, i, hatGross, c0Lower, hash);
          if (h != null) aus.add((anfang: start, ende: i, herkunft: h));
        } else {
          final h = _herkunft(form.substring(start, i));
          if (h != null) aus.add((anfang: start, ende: i, herkunft: h));
        }
      } else {
        final m = _wort.matchAsPrefix(form, i);
        if (m != null) {
          final h = _herkunft(m[0]!);
          if (h != null) aus.add((anfang: m.start, ende: m.end, herkunft: h));
          i = m.end;
        } else {
          i++;
        }
      }
    }
    return aus;
  }
}

/// Alle Texte in einem JSON-Wert: Schlüssel, Zeichenketten und Zahlen, in
/// beliebiger Tiefe. Geprüft wird jeder Text für sich, nicht das kodierte
/// JSON: Darin stünde ein Zeilenwechsel als `\n`, und das n klebte am
/// nächsten Wort.
Iterable<String> texteIn(Object? json) sync* {
  switch (json) {
    case final String s:
      yield s;
    case final num n:
      yield '$n';
    case final Map<Object?, Object?> m:
      for (final e in m.entries) {
        yield* texteIn(e.key);
        yield* texteIn(e.value);
      }
    case final Iterable<Object?> l:
      for (final x in l) {
        yield* texteIn(x);
      }
  }
}
