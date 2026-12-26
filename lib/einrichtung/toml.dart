import 'umgebung.dart';

// Der Kopf eines Blocks: [mcp_servers.moodle] oder [mcp_servers."moodle"],
// auch mit Unterblöcken wie [mcp_servers.moodle.http_headers].
RegExp _tomlKopf(String name) =>
    RegExp(r'^[ \t]*\[[ \t]*mcp_servers[ \t]*\.[ \t]*"?' + RegExp.escape(name) + r'"?[ \t]*(\.[^\]]*)?\][ \t]*$');

bool _istKopf(String zeile) => RegExp(r'^[ \t]*\[').hasMatch(zeile);

bool _leerOderKommentar(String zeile) {
  final z = zeile.trim();
  return z.isEmpty || z.startsWith('#');
}

/// Der Text des Blocks `[mcp_servers.<name>]` samt seiner Unterblöcke, oder
/// null, wenn es ihn nicht gibt. Bewusst kein vollständiger TOML-Leser: Es
/// geht nur um einen Block, den diese App selbst geschrieben hat, und jede
/// Abhängigkeit müsste nach E14 auf ihre Lizenz geprüft werden.
String? tomlBlock(String text, String name) {
  final zeilen = text.replaceAll('\r\n', '\n').split('\n');
  final (von, bis) = _tomlGrenzen(zeilen, name);
  return von < 0 ? null : zeilen.sublist(von, bis).join('\n');
}

/// Erste und hinter der letzten Zeile des Blocks. Leerzeilen und Kommentare
/// vor dem nächsten Kopf gehören zu diesem, nicht zu unserem Block: Wer über
/// `[mcp_servers.github]` notiert hat, wofür er ist, soll das behalten.
(int, int) _tomlGrenzen(List<String> zeilen, String name) {
  final kopf = _tomlKopf(name);
  final von = zeilen.indexWhere(kopf.hasMatch);
  if (von < 0) return (-1, -1);
  var bis = von + 1;
  while (bis < zeilen.length && !(_istKopf(zeilen[bis]) && !kopf.hasMatch(zeilen[bis]))) {
    bis++;
  }
  while (bis > von + 1 && _leerOderKommentar(zeilen[bis - 1])) {
    bis--;
  }
  return (von, bis);
}

/// Liest einen Wert in Anführungszeichen aus einem Blocktext, gleich ob er
/// als eigener Schlüssel, in einer Inline-Tabelle oder in einem Unterblock
/// steht: `url = "…"`, `http_headers = { Authorization = "…" }` und
/// `[mcp_servers.moodle.http_headers]` mit `Authorization = "…"` ergeben
/// dasselbe. Der Schlüssel muss für sich stehen, `token_url` ist nicht `url`.
String? tomlWert(String block, String schluessel) =>
    RegExp(r'(?<![\w-])' + RegExp.escape(schluessel) + r'[ \t]*=[ \t]*"([^"]*)"').firstMatch(block)?.group(1);

/// Ein Text, wie TOML ihn schreibt: in einfachen Anführungszeichen (wörtlich,
/// ohne Escapes: so stehen Windows-Pfade darin) oder in doppelten (mit `\\` und
/// `\"`).
String? tomlText(String block, String schluessel) {
  final m = RegExp(r'(?<![\w-])' + RegExp.escape(schluessel) + r"""[ \t]*=[ \t]*(?:'([^'\n]*)'|"((?:[^"\\\n]|\\.)*)")""")
      .firstMatch(block);
  if (m == null) return null;
  return m.group(1) ?? _tomlEntschluesseln(m.group(2)!);
}

String _tomlEntschluesseln(String t) => t.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);

/// Eine Liste von Texten wie `args = ["--profil", "moodle"]`; null, wenn sie
/// fehlt.
List<String>? tomlListe(String block, String schluessel) {
  final m = RegExp(r'(?<![\w-])' + RegExp.escape(schluessel) + r'[ \t]*=[ \t]*\[([^\]]*)\]').firstMatch(block);
  if (m == null) return null;
  return [
    for (final e in RegExp(r"""'([^'\n]*)'|"((?:[^"\\\n]|\\.)*)" """.trim()).allMatches(m.group(1)!))
      e.group(1) ?? _tomlEntschluesseln(e.group(2)!),
  ];
}

/// Ein Text für TOML: wörtlich in einfachen Anführungszeichen, wenn er das
/// zulässt (so bleiben Windows-Pfade lesbar), sonst in doppelten mit Escapes.
String _tomlSchreiben(String t) {
  if (!t.contains("'") && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(t)) return "'$t'";
  return '"${t.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')}"';
}

/// Eine Zahl aus einem Blocktext wie `tool_timeout_sec = 2100`, auch als
/// `2100.0`; null, wenn sie fehlt oder keine ganze Zahl ist.
num? tomlZahl(String block, String schluessel) {
  final m = RegExp(r'(?<![\w-])' + RegExp.escape(schluessel) + r'[ \t]*=[ \t]*([0-9]+(\.0+)?)(?![\w.])')
      .firstMatch(block);
  return m == null ? null : num.parse(m.group(1)!);
}

/// Wendet [aendern] auf die Zeilen an und behält die Zeilenenden der Datei:
/// Wer CRLF hat, bekommt CRLF zurück.
String _zeilenweise(String text, List<String> Function(List<String> zeilen) aendern) {
  final crlf = text.contains('\r\n');
  final neu = aendern(text.replaceAll('\r\n', '\n').split('\n')).join('\n');
  return crlf ? neu.replaceAll('\n', '\r\n') : neu;
}

/// Setzt den Block `[mcp_servers.<name>]` auf die Brücke [befehl] mit
/// [argumente] und das Zeitlimit dieser App und lässt alles andere
/// unberührt. Einen vorhandenen Block ersetzt er samt Unterblöcken, sonst
/// hängt er ihn an. Ohne `tool_timeout_sec` bricht Codex jeden Werkzeugaufruf
/// nach 60 Sekunden ab ([clientZeitlimit]).
String tomlBlockSetzen(String text, String name, String befehl, List<String> argumente) {
  final block = [
    '[mcp_servers.$name]',
    'command = ${_tomlSchreiben(befehl)}',
    'args = [${argumente.map(_tomlSchreiben).join(', ')}]',
    'tool_timeout_sec = ${clientZeitlimit.inSeconds}',
  ];
  return _zeilenweise(text, (zeilen) {
    final (von, bis) = _tomlGrenzen(zeilen, name);
    if (von >= 0) return [...zeilen.sublist(0, von), ...block, ...zeilen.sublist(bis)];
    while (zeilen.isNotEmpty && zeilen.last.trim().isEmpty) {
      zeilen.removeLast();
    }
    return [...zeilen, if (zeilen.isNotEmpty) '', ...block, ''];
  });
}

/// Entfernt den Block `[mcp_servers.<name>]` samt Unterblöcken und den
/// Leerzeilen, die davor standen.
String tomlBlockEntfernen(String text, String name) => _zeilenweise(text, (zeilen) {
      final (von, bis) = _tomlGrenzen(zeilen, name);
      if (von < 0) return zeilen;
      var anfang = von;
      while (anfang > 0 && zeilen[anfang - 1].trim().isEmpty) {
        anfang--;
      }
      final rest = [...zeilen.sublist(0, anfang), ...zeilen.sublist(bis)];
      while (rest.isNotEmpty && rest.last.trim().isEmpty) {
        rest.removeLast();
      }
      return rest.isEmpty ? [] : [...rest, ''];
    });
