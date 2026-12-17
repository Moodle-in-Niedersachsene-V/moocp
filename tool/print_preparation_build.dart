// Builds the shipped print preparation templates and the test pages.
//
//   dart run tool/print_preparation_build.dart
//
// Reads the sources in assets/druckaufbereitung/quelle/, strips them with
// lib/print_preparation/source_strip.dart and writes
//   assets/druckaufbereitung/druckaufbereitung.js
//   assets/druckaufbereitung/druckaufbereitung.css
//   test/druckaufbereitung/hochkant.html, quer.html, umbruch.html
//
// The test pages keep their hand-written body between <!-- AB-RUMPF --> and
// <!-- /AB-RUMPF -->; everything around it is generated from the stripped
// templates, so a test page cannot fall behind the sources.
//
// The substitution of the placeholders below is a small stand-in for the
// snippet generation in lib/print_preparation/snippets.dart. It can be
// switched to that code later; until then it only has to be right for the
// fixed test values.

import 'dart:io';

import 'package:moocp/print_preparation/fonts.dart';
import 'package:moocp/print_preparation/source_strip.dart';

/// School name used on the test pages. It carries a non-ASCII dash and
/// umlauts on purpose: the pages must prove that the \uXXXX escape works.
const testSchoolName = 'Muster-Schule Gro\u00DFstadt \u2013 Au\u00DFenstelle';

/// Logo of the test pages: a neutral placeholder next to the pages.
const testLogoUrl = 'muster-logo.svg';

const _quelleDir = 'assets/druckaufbereitung/quelle';
const _assetDir = 'assets/druckaufbereitung';
const _testDir = 'test/druckaufbereitung';

class _TestPage {
  const _TestPage(this.file, this.title, this.width, this.height);
  final String file;
  final String title;
  final String width;
  final String height;
}

const _testPages = [
  _TestPage(
    'hochkant.html',
    'Druckaufbereitung Test hochkant',
    '21cm',
    '29.7cm',
  ),
  _TestPage('quer.html', 'Druckaufbereitung Test quer', '29.7cm', '21cm'),
  _TestPage('umbruch.html', 'Druckaufbereitung Test Umbruch', '21cm', '29.7cm'),
];

/// Escapes [text] for a double-quoted JavaScript string in ASCII.
///
/// Everything outside 0x20-0x7E, plus `"`, `\` and `<` (never a literal
/// `</script`), becomes \uXXXX. Surrogate pairs stay two escapes, which is
/// exactly how JavaScript reads them.
String jsStringEscape(String text) {
  final out = StringBuffer();
  for (final u in text.codeUnits) {
    final plain = u >= 0x20 && u <= 0x7E && u != 0x22 && u != 0x5C && u != 0x3C;
    if (plain) {
      out.writeCharCode(u);
    } else {
      out.write('\\u${u.toRadixString(16).toUpperCase().padLeft(4, '0')}');
    }
  }
  return out.toString();
}

/// Replaces [placeholder] in [text]; it must occur exactly once.
String _replaceOnce(String text, String placeholder, String value) {
  final n = placeholder.allMatches(text).length;
  if (n != 1) {
    throw StateError('Platzhalter $placeholder kommt $n-mal vor, erwartet 1');
  }
  return text.replaceFirst(placeholder, value);
}

void _requireAscii(String name, String text) {
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    for (final u in lines[i].codeUnits) {
      if (u > 0x7E || (u < 0x20 && u != 0x09)) {
        throw StateError(
          '$name enthaelt ein Zeichen ausserhalb von ASCII '
          '(Zeile ${i + 1}, U+${u.toRadixString(16).toUpperCase()}): '
          '${lines[i]}',
        );
      }
    }
  }
}

String _read(Directory root, String relative) =>
    File('${root.path}/$relative').readAsStringSync();

/// Builds all generated files; the keys are paths relative to [root].
Map<String, String> buildAll(Directory root) {
  final js = stripJs(_read(root, '$_quelleDir/druckaufbereitung.js'));
  final css = stripCss(_read(root, '$_quelleDir/druckaufbereitung.css'));
  _requireAscii('druckaufbereitung.js', js);
  _requireAscii('druckaufbereitung.css', css);

  final testJs = _fillJs(js);
  var testCss = _replaceOnce(css, '__LOGO__', testLogoUrl);
  // The test pages print with the Futura chain, as they always did.
  testCss = _replaceOnce(testCss, '__FONT_BODY__', futuraChain);
  testCss = _replaceOnce(
    testCss,
    '__FONT_HEAD__',
    futuraChain.replaceFirst('Futura Bk BT', 'Futura Lt BT'),
  );

  final files = <String, String>{
    '$_assetDir/druckaufbereitung.js': js,
    '$_assetDir/druckaufbereitung.css': css,
  };
  for (final page in _testPages) {
    final path = '$_testDir/${page.file}';
    final old = _read(root, path);
    final m = RegExp(
      r'<!-- AB-RUMPF -->(.*?)<!-- /AB-RUMPF -->',
      dotAll: true,
    ).firstMatch(old);
    if (m == null) throw StateError('Marker AB-RUMPF fehlt in $path');
    files[path] = _testPage(page, testCss, m.group(1) ?? '', testJs);
  }
  return files;
}

String _fillJs(String js) {
  var out = _replaceOnce(js, '__SCHULE__', jsStringEscape(testSchoolName));
  out = _replaceOnce(out, '__THEMA_MIT_ABSCHNITT__', 'true');
  out = _replaceOnce(out, '__AUSRICHTUNG_FRAGEN__', 'true');
  _requireAscii('Testseiten-Skript', out);
  return out;
}

String _testPage(_TestPage page, String css, String body, String js) {
  return '<!doctype html>\n'
      '<html lang="de"><head><meta charset="utf-8"><title>${page.title}</title>\n'
      '<style>\n'
      '/* Vorschau-Rahmen (nur fuer diesen Test, NICHT Teil des Moodle-CSS) */\n'
      'body { background:#888; margin:0; }\n'
      '#page-wrapper { width:${page.width}; min-height:${page.height}; '
      'margin:1cm auto; padding:2cm; box-sizing:border-box; background:#fff; }\n'
      '</style>\n'
      '<style>\n'
      '$css'
      '</style>\n'
      '</head>\n'
      '<body>\n'
      '<!-- AB-RUMPF -->$body<!-- /AB-RUMPF -->\n'
      '<script>\n'
      '$js'
      '</script>\n'
      '</body></html>\n';
}

void main() {
  final root = File.fromUri(Platform.script).parent.parent;
  final files = buildAll(root);
  for (final e in files.entries) {
    File('${root.path}/${e.key}').writeAsStringSync(e.value);
    stdout.writeln('${e.key}: ${e.value.length} Zeichen');
  }
}
