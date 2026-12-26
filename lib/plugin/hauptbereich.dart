// Schnelle, sichere Extraktion des Hauptbereichs (`#region-main`) und
// Entfernung des sesskey für Antworten an Plugins (E36, #722).
//
// Bei großen Seiten (bis 16 MiB, #721) baut `html_parser.parse` einen
// vollständigen DOM-Baum und serialisiert ihn anschließend wieder – das dauert
// Sekunden und friert auf dem Haupt-Isolate das Fenster ein. Der schnelle
// Scanner unten sucht `<tag ... id="region-main" ...>` direkt über
// Code-Einheiten, überspringt Kommentare, Raw-Text-Elemente (`script`,
// `style`, `textarea`, `title`, `xmp`) und Attributwerte (etwa `iframe
// srcdoc="…"`) und zählt die Schachtelungstiefe desselben Tag-Namens.
// Bei allem Ungewöhnlichen liefert er `null`, sodass der Aufrufer exakt wie
// bisher auf `html_parser.parse` zurückfällt.

import 'dart:isolate';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../moodle/geheimfelder.dart';

/// Ab dieser Länge (64 KiB) läuft die Verarbeitung in einem eigenen Isolate,
/// damit das App-Fenster nicht angehalten wird (#722).
const isolateSchwelleZeichen = 64 * 1024;

final _bodyTagRe = RegExp(r'<body(?:\s|>|$)', caseSensitive: false);
final _cfgSesskeyRe = RegExp(r'"sesskey"\s*:\s*"(\w+)"');
final _sesskeyWertRe = RegExp(
  r'''(sesskey(?:%3D|=|["']?\s*:\s*["']?|["']?\s+value\s*=\s*["']?))[^&"'\s<>]+''',
  caseSensitive: false,
);

const _rawTextTags = {'script', 'style', 'textarea', 'title', 'xmp'};
const _voidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

const _containerTags = {'div', 'section', 'main', 'article', 'aside'};

/// Extrahiert `#region-main` (äußeres HTML), nimmt aus HTML die Werte geheimer
/// Felder ([geheimnisseEntfernen], E49) und entfernt den `sesskey` aus
/// [text]. Wirft [keinHauptbereich] (über [ohneHauptbereich]), wenn eine
/// HTML-Seite keinen Hauptbereich enthält.
String textFuerPluginRoh({
  required String text,
  required String? inhaltstyp,
  required bool zusatzadresse,
  required List<String?> sesskeys,
  required Never Function() ohneHauptbereich,
}) {
  final schluessel = <String>{
    for (final s in sesskeys)
      if (s != null && s.length >= 6) s,
  };
  if (text.contains('"sesskey"')) {
    final m = _cfgSesskeyRe.firstMatch(text);
    final s = m?[1];
    if (s != null && s.length >= 6) schluessel.add(s);
  }

  var aus = text;
  if (inhaltstyp == 'text/html' && (!zusatzadresse || _bodyTagRe.hasMatch(aus))) {
    // Enthält die Seite numerische Zeichenreferenzen (`&#…;`), könnten diese
    // einen bekannten sesskey in einem Attribut maskieren; dann dekodiert
    // `html_parser.parse` (im Isolate) exakt wie bisher.
    final schnell = (schluessel.isNotEmpty && aus.contains('&#')) ? null : extractRegionMainFast(aus);
    if (schnell != null) {
      aus = schnell;
    } else {
      final haupt = html_parser.parse(aus).querySelector('#region-main');
      if (haupt == null) ohneHauptbereich();
      aus = haupt.outerHtml;
    }
  }
  if (inhaltstyp == 'text/html') aus = _ohneGeheimnisse(aus);
  if (_containsSesskeyCaseInsensitive(aus)) {
    aus = aus.replaceAllMapped(_sesskeyWertRe, (m) => '${m[1]}…');
  }
  for (final s in schluessel) {
    if (aus.contains(s)) aus = aus.replaceAll(s, '…');
  }
  return aus;
}

/// [html] (Hauptbereich oder Stück) ohne die Werte geheimer Felder. Ohne
/// einen solchen Wert bleibt der Text, wie er ist. Geparst wird nur, wenn
/// überhaupt ein Name nach Kennwort oder Schlüssel klingt; jedes Kennwortfeld
/// enthält „password“.
String _ohneGeheimnisse(String html) {
  if (!kennwortSchluessel.hasMatch(html)) return html;
  final huelle = dom.Element.tag('div')..append(html_parser.parseFragment(html, container: 'div'));
  final vorher = huelle.innerHtml;
  geheimnisseEntfernen(huelle);
  final nachher = huelle.innerHtml;
  return nachher == vorher ? html : nachher;
}

/// Wie [textFuerPluginRoh], aber ab [isolateSchwelleZeichen] auf einem eigenen
/// Isolate, sodass das Haupt-Isolate nicht blockiert. Liefert `null`, wenn
/// eine HTML-Seite keinen Hauptbereich hat.
Future<String?> textFuerPluginImIsolate({
  required String text,
  required String? inhaltstyp,
  required bool zusatzadresse,
  required List<String?> sesskeys,
}) {
  if (text.length < isolateSchwelleZeichen) {
    return Future<String?>.value(
      _textOderNull(text: text, inhaltstyp: inhaltstyp, zusatzadresse: zusatzadresse, sesskeys: sesskeys),
    );
  }
  return Isolate.run(
    () => _textOderNull(text: text, inhaltstyp: inhaltstyp, zusatzadresse: zusatzadresse, sesskeys: sesskeys),
  );
}

String? _textOderNull({
  required String text,
  required String? inhaltstyp,
  required bool zusatzadresse,
  required List<String?> sesskeys,
}) {
  var fehlt = false;
  try {
    return textFuerPluginRoh(
      text: text,
      inhaltstyp: inhaltstyp,
      zusatzadresse: zusatzadresse,
      sesskeys: sesskeys,
      ohneHauptbereich: () {
        fehlt = true;
        throw const _Fehlt();
      },
    );
  } on _Fehlt {
    return fehlt ? null : null;
  }
}

class _Fehlt implements Exception {
  const _Fehlt();
}

bool _containsSesskeyCaseInsensitive(String s) {
  // Schnelle Vorprüfung für den häufigsten Fall (Kleinschreibung).
  if (s.contains('sesskey')) return true;
  if (!s.contains('S') && !s.contains('s')) return false;
  return _sesskeyWertRe.hasMatch(s);
}

/// Schneller Scanner für das erste Element mit `id="region-main"`.
/// Gibt das äußere HTML zurück oder `null`, wenn der Fall dem vollständigen
/// `html_parser` überlassen werden soll.
String? extractRegionMainFast(String html) {
  final n = html.length;
  var pos = 0;

  while (pos < n) {
    final lt = html.indexOf('<', pos);
    if (lt < 0 || lt + 1 >= n) return null;
    final c1 = html.codeUnitAt(lt + 1);

    // Kommentar oder Deklaration: <!-- ... -->, <!DOCTYPE ...>, <?...?>
    if (c1 == 0x21 /* ! */) {
      if (lt + 3 < n && html.codeUnitAt(lt + 2) == 0x2D && html.codeUnitAt(lt + 3) == 0x2D) {
        final end = html.indexOf('-->', lt + 4);
        if (end < 0) return null;
        pos = end + 3;
        continue;
      }
      if (html.startsWith('<![CDATA[', lt)) return null;
      final end = html.indexOf('>', lt + 2);
      if (end < 0) return null;
      pos = end + 1;
      continue;
    }
    if (c1 == 0x3F /* ? */) {
      final end = html.indexOf('>', lt + 2);
      if (end < 0) return null;
      pos = end + 1;
      continue;
    }
    // Schließendes Tag vor #region-main überspringen.
    if (c1 == 0x2F /* / */) {
      final end = html.indexOf('>', lt + 2);
      if (end < 0) return null;
      pos = end + 1;
      continue;
    }
    if (!_isAsciiAlpha(c1)) {
      pos = lt + 1;
      continue;
    }

    final nameEnd = _scanTagNameEnd(html, lt + 1);
    final tagName = html.substring(lt + 1, nameEnd).toLowerCase();
    final tag = _scanOpeningTag(html, nameEnd, checkRegionMain: true);
    if (tag == null) return null;

    if (tag.isRegionMain) {
      if (tag.selfClosing || !_containerTags.contains(tagName)) {
        return null;
      }
      return _scanMatchingClose(html, lt, tag.end + 1, tagName);
    }

    if (!tag.selfClosing && _rawTextTags.contains(tagName)) {
      final afterRaw = _skipRawText(html, tag.end + 1, tagName);
      if (afterRaw < 0) return null;
      pos = afterRaw;
    } else {
      pos = tag.end + 1;
    }
  }
  return null;
}

String? _scanMatchingClose(String html, int start, int bodyStart, String targetTag) {
  final n = html.length;
  var pos = bodyStart;
  // Offener Tag-Stapel innerhalb von #region-main: schließt ein Tag, das
  // innerhalb von #region-main gar nicht geöffnet wurde (etwa ein äußeres
  // `</div>`), brechen wir mit `null` ab und überlassen den Fall `html_parser`.
  final stapel = <String>[targetTag];

  while (pos < n) {
    final lt = html.indexOf('<', pos);
    if (lt < 0 || lt + 1 >= n) return null;
    final c1 = html.codeUnitAt(lt + 1);

    if (c1 == 0x21 /* ! */) {
      if (lt + 3 < n && html.codeUnitAt(lt + 2) == 0x2D && html.codeUnitAt(lt + 3) == 0x2D) {
        final end = html.indexOf('-->', lt + 4);
        if (end < 0) return null;
        pos = end + 3;
        continue;
      }
      if (html.startsWith('<![CDATA[', lt)) return null;
      final end = html.indexOf('>', lt + 2);
      if (end < 0) return null;
      pos = end + 1;
      continue;
    }
    if (c1 == 0x3F /* ? */) {
      final end = html.indexOf('>', lt + 2);
      if (end < 0) return null;
      pos = end + 1;
      continue;
    }
    if (c1 == 0x2F /* / */) {
      final nameStart = lt + 2;
      final nameEnd = _scanTagNameEnd(html, nameStart);
      final gt = html.indexOf('>', nameEnd);
      if (gt < 0) return null;
      final closeTag = html.substring(nameStart, nameEnd).toLowerCase();
      if (_voidTags.contains(closeTag)) {
        pos = gt + 1;
        continue;
      }
      // Tag muss im inneren Stapel offen sein; ein fremdes End-Tag könnte ein
      // umschließendes Element außerhalb von #region-main schließen.
      var matchIdx = -1;
      for (var k = stapel.length - 1; k >= 0; k--) {
        if (stapel[k] == closeTag) {
          matchIdx = k;
          break;
        }
      }
      if (matchIdx < 0) return null;
      // Wenn ein inneres Tag noch offen ist und targetTag selbst geschlossen
      // werden soll, oder ein äußeres Element geschlossen wird: sauber trennen.
      if (matchIdx == 0) {
        return stapel.length == 1 ? html.substring(start, gt + 1) : null;
      }
      stapel.length = matchIdx;
      pos = gt + 1;
      continue;
    }
    if (!_isAsciiAlpha(c1)) {
      pos = lt + 1;
      continue;
    }

    final nameStart = lt + 1;
    final nameEnd = _scanTagNameEnd(html, nameStart);
    final nameLen = nameEnd - nameStart;
    final tagEnd = _skipOpeningTag(html, nameEnd);
    if (tagEnd < 0) return null;
    final selfClosing = tagEnd > nameEnd && html.codeUnitAt(tagEnd - 1) == 0x2F;

    if (!selfClosing) {
      if (nameLen >= 3 && nameLen <= 8) {
        final raw = _matchRawTextTag(html, nameStart, nameLen);
        if (raw != null) {
          final afterRaw = _skipRawText(html, tagEnd + 1, raw);
          if (afterRaw < 0) return null;
          pos = afterRaw;
          continue;
        }
      }
      final openTag = html.substring(nameStart, nameEnd).toLowerCase();
      if (!_voidTags.contains(openTag)) {
        stapel.add(openTag);
      }
    }
    pos = tagEnd + 1;
  }
  return null;
}

/// Überspringt ein öffnendes Tag ab [pos] bis zum schließenden `>` und springt
/// dabei über Anführungszeichen (`"…"` und `'…'`) hinweg.
int _skipOpeningTag(String html, int pos) {
  final n = html.length;
  var i = pos;
  while (i < n) {
    final c = html.codeUnitAt(i);
    if (c == 0x3E /* > */) return i;
    if (c == 0x22 /* " */) {
      final end = html.indexOf('"', i + 1);
      if (end < 0) return -1;
      i = end + 1;
      continue;
    }
    if (c == 0x27 /* ' */) {
      final end = html.indexOf("'", i + 1);
      if (end < 0) return -1;
      i = end + 1;
      continue;
    }
    i++;
  }
  return -1;
}

({int end, bool selfClosing, bool isRegionMain})? _scanOpeningTag(
  String html,
  int pos, {
  required bool checkRegionMain,
}) {
  final n = html.length;
  var i = pos;
  var isRegionMain = false;

  while (i < n) {
    final c = html.codeUnitAt(i);
    if (c == 0x3E /* > */) {
      final selfClosing = i > pos && html.codeUnitAt(i - 1) == 0x2F;
      return (end: i, selfClosing: selfClosing, isRegionMain: isRegionMain);
    }
    if (c <= 0x20 || c == 0x2F) {
      i++;
      continue;
    }
    // Attributname lesen.
    final attrStart = i;
    while (i < n) {
      final ch = html.codeUnitAt(i);
      if (ch <= 0x20 || ch == 0x3D || ch == 0x3E || ch == 0x2F) break;
      i++;
    }
    final isIdAttr = checkRegionMain && (i - attrStart == 2) && _equalsAsciiLower(html, attrStart, 'id');

    while (i < n && html.codeUnitAt(i) <= 0x20) {
      i++;
    }
    if (i < n && html.codeUnitAt(i) == 0x3D /* = */) {
      i++;
      while (i < n && html.codeUnitAt(i) <= 0x20) {
        i++;
      }
      if (i >= n) return null;
      final q = html.codeUnitAt(i);
      if (q == 0x22 /* " */ || q == 0x27 /* ' */) {
        final valStart = i + 1;
        final valEnd = html.indexOf(q == 0x22 ? '"' : "'", valStart);
        if (valEnd < 0) return null;
        if (isIdAttr && valEnd - valStart == 11 && html.startsWith('region-main', valStart)) {
          isRegionMain = true;
        }
        i = valEnd + 1;
      } else {
        final valStart = i;
        while (i < n) {
          final ch = html.codeUnitAt(i);
          if (ch <= 0x20 || ch == 0x3E) break;
          i++;
        }
        if (isIdAttr && i - valStart == 11 && html.startsWith('region-main', valStart)) {
          isRegionMain = true;
        }
      }
    }
  }
  return null;
}

int _skipRawText(String html, int pos, String tagName) {
  final n = html.length;
  final tagLen = tagName.length;
  var i = pos;
  while (i < n) {
    final lt = html.indexOf('</', i);
    if (lt < 0) return -1;
    final nameStart = lt + 2;
    if (nameStart + tagLen < n && _equalsAsciiLower(html, nameStart, tagName)) {
      final after = html.codeUnitAt(nameStart + tagLen);
      if (after == 0x3E || after <= 0x20 || after == 0x2F) {
        final gt = html.indexOf('>', nameStart + tagLen);
        return gt < 0 ? -1 : gt + 1;
      }
    }
    i = lt + 2;
  }
  return -1;
}

String? _matchRawTextTag(String html, int start, int len) => switch (len) {
  3 when _equalsAsciiLower(html, start, 'xmp') => 'xmp',
  5 when _equalsAsciiLower(html, start, 'style') => 'style',
  5 when _equalsAsciiLower(html, start, 'title') => 'title',
  6 when _equalsAsciiLower(html, start, 'script') => 'script',
  8 when _equalsAsciiLower(html, start, 'textarea') => 'textarea',
  _ => null,
};

int _scanTagNameEnd(String html, int start) {
  final n = html.length;
  var i = start;
  while (i < n) {
    final c = html.codeUnitAt(i);
    if (c <= 0x20 || c == 0x3E || c == 0x2F) break;
    i++;
  }
  return i;
}

bool _isAsciiAlpha(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

bool _equalsAsciiLower(String s, int start, String lower) {
  final len = lower.length;
  if (start + len > s.length) return false;
  for (var i = 0; i < len; i++) {
    var c = s.codeUnitAt(start + i);
    if (c >= 0x41 && c <= 0x5A) c += 32;
    if (c != lower.codeUnitAt(i)) return false;
  }
  return true;
}
