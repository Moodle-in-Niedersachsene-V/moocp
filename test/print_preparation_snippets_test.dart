// The HTML and CSS snippets for the Moodle administration (E44) and the
// checks of the logo. The templates are small stand-ins; no file is read.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/print_preparation/fonts.dart';
import 'package:moocp/print_preparation/logo.dart';
import 'package:moocp/print_preparation/snippets.dart';

const _js = '''
(function () {
var AB_VERSION = 3;
var SCHULE = "__SCHULE__";
var THEMA_MIT_ABSCHNITT = true;
var AUSRICHTUNG_FRAGEN = true;
var root = document.getElementById("ab-print-root");
})();
''';

const _css = '''
:root {
--ab-version: 3;
--ab-logo: url("__LOGO__");
--ab-font-body: __FONT_BODY__;
--ab-font-head: __FONT_HEAD__;
--ab-font-meta: var(--ab-font-body);
}
''';

PrintPreparationValues _values({
  String name = 'Muster-Schule',
  bool section = true,
  bool ask = true,
}) => PrintPreparationValues(
  schoolName: name,
  courseWithSection: section,
  askOrientation: ask,
);

LogoFile _logoFile([List<int> bytes = const [1, 2, 3]]) =>
    LogoFile('image/png', bytes);

LogoAccepted _accepted(LogoCheck c) => c as LogoAccepted;
UrlAccepted _urlAccepted(UrlCheck c) => c as UrlAccepted;

bool _ascii(String s) => s.codeUnits.every((c) => c < 128);

void main() {
  group('HTML snippet', () {
    test('is wrapped in a begin and an end mark with the template version', () {
      final s = htmlSnippet(_js, _values());
      expect(
        s,
        startsWith(
          '<!-- BEGINN moocp-Druckaufbereitung, Version 3 - alles bis ENDE ersetzen -->\n<script>\n',
        ),
      );
      expect(
        s.trimRight(),
        endsWith('</script>\n<!-- ENDE moocp-Druckaufbereitung, Version 3 -->'),
      );
    });

    test('carries school name and both switches in their fixed lines', () {
      final s = htmlSnippet(
        _js,
        _values(name: 'Muster-Schule', section: false, ask: true),
      );
      expect(s, contains('var SCHULE = "Muster-Schule";'));
      expect(s, contains('var THEMA_MIT_ABSCHNITT = false;'));
      expect(s, contains('var AUSRICHTUNG_FRAGEN = true;'));
      expect(s, isNot(contains('__SCHULE__')));
    });

    test('a template with other switch values gets the chosen ones', () {
      final s = htmlSnippet(
        _js.replaceAll(
          'THEMA_MIT_ABSCHNITT = true',
          'THEMA_MIT_ABSCHNITT = __X__',
        ),
        _values(section: true),
      );
      expect(s, contains('var THEMA_MIT_ABSCHNITT = true;'));
    });

    test(
      'escapes umlauts, quotes, backslash, angle bracket and emoji to ASCII',
      () {
        final s = htmlSnippet(
          _js,
          _values(
            name: 'Muster-Schule Großstadt – "Außenstelle" \\ </script> 😀',
          ),
        );
        expect(_ascii(s), isTrue);
        expect(
          s,
          contains(
            r'Gro\u00DFstadt \u2013 \u0022Au\u00DFenstelle\u0022 \u005C ',
          ),
        );
        expect(s, contains(r'\u003C/script>'));
        expect(s, contains(r'\uD83D\uDE00'));
        expect(RegExp('</script').allMatches(s).length, 1);
      },
    );

    test(r'a dollar sign in the name stays a dollar sign', () {
      expect(
        htmlSnippet(_js, _values(name: r'Schule $1')),
        contains(r'var SCHULE = "Schule $1";'),
      );
    });

    test('refuses an empty or too long school name', () {
      expect(() => htmlSnippet(_js, _values(name: '  ')), throwsArgumentError);
      expect(
        () => htmlSnippet(_js, _values(name: 'x' * 81)),
        throwsArgumentError,
      );
      expect(htmlSnippet(_js, _values(name: 'x' * 80)), contains('x' * 80));
    });

    test('fails loudly when the template lacks a line or has it twice', () {
      expect(
        () => htmlSnippet(
          _js.replaceAll('var SCHULE = "__SCHULE__";', ''),
          _values(),
        ),
        throwsStateError,
      );
      expect(
        () => htmlSnippet(
          _js.replaceAll('var AUSRICHTUNG_FRAGEN = true;', ''),
          _values(),
        ),
        throwsStateError,
      );
      expect(() => htmlSnippet('$_js\n$_js', _values()), throwsStateError);
      expect(
        () => htmlSnippet(_js.replaceAll('AB_VERSION', 'AB_V'), _values()),
        throwsStateError,
      );
    });
  });

  group('CSS snippet', () {
    test('puts a file logo as data URI between the marks', () {
      final s = cssSnippet(_css, _logoFile());
      expect(
        s,
        startsWith(
          '/* BEGINN moocp-Druckaufbereitung, Version 3 - alles bis ENDE ersetzen */\n',
        ),
      );
      expect(
        s.trimRight(),
        endsWith('/* ENDE moocp-Druckaufbereitung, Version 3 */'),
      );
      expect(s, contains('--ab-logo: url("data:image/png;base64,AQID");'));
      expect(_ascii(s), isTrue);
    });

    test('puts an https address as it is and escapes quote, backslash and non-ASCII', () {
      final s = cssSnippet(
        _css,
        LogoUrl(Uri.parse('https://bilder.schule.example/logo.png')),
      );
      expect(
        s,
        contains('--ab-logo: url("https://bilder.schule.example/logo.png");'),
      );
      expect(escapeCssString('a"b\\c\nd\u00E4'), r'a\"b\\c\00000a d\0000e4 ');
      expect(_ascii(s), isTrue);
    });

    test('refuses a logo address that is not https', () {
      expect(
        () => cssSnippet(_css, LogoUrl(Uri.parse('http://x.example/l.png'))),
        throwsArgumentError,
      );
    });

    test('font chains are put in, validated and ASCII', () {
      final logo = LogoFile('image/png', [1]);
      final s = cssSnippet(
        _css,
        logo,
        bodyFont: buildFontChain('Arial'),
        headFont: buildFontChain('Größe'),
      );
      expect(
        s,
        contains(
          '--ab-font-body: "Arial", "Liberation Sans", "Arimo", sans-serif;',
        ),
      );
      expect(s, contains(r'--ab-font-head: "Gr\0000f6 \0000df e", sans-serif;'));
      expect(s, contains('--ab-font-meta: var(--ab-font-body);'));
      expect(_ascii(s), isTrue);
      expect(s, isNot(contains('__FONT')));
      expect(
        cssSnippet(_css, logo),
        contains('--ab-font-body: $themeFontChain;'),
      );
    });

    test('a font chain that could break the declaration is refused', () {
      final logo = LogoFile('image/png', [1]);
      for (final bad in [
        'Arial; } body{display:none',
        '"A", url(x)',
        '"A", sans-serif; x:y',
        '',
      ]) {
        expect(
          () => cssSnippet(_css, logo, bodyFont: bad),
          throwsArgumentError,
          reason: bad,
        );
        expect(
          () => cssSnippet(_css, logo, headFont: bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    });

    test('a template lacking a font line is an error', () {
      final logo = LogoFile('image/png', [1]);
      expect(
        () => cssSnippet(_css.replaceAll('__FONT_HEAD__', 'serif'), logo),
        throwsStateError,
      );
    });

    test('fails loudly without the logo line or the version line', () {
      expect(
        () => cssSnippet(
          _css.replaceAll('__LOGO__', 'x'),
          _logoFile([1]),
        ),
        throwsStateError,
      );
      expect(
        () => cssSnippet(
          _css.replaceAll('--ab-version', '--ab-v'),
          _logoFile([1]),
        ),
        throwsStateError,
      );
    });
  });

  group('display of a large logo', () {
    test('a data URI is shortened with its size, the snippet itself is whole', () {
      final logo = _logoFile(List.filled(80 * 1024, 7));
      final snippet = cssSnippet(_css, logo);
      expect(snippet, contains(logo.cssValue));
      final shown = shortenDataUris(snippet);
      expect(shown.length, lessThan(1000));
      expect(shown, contains('data:image/png;base64,'));
      expect(shown, contains('(80 KB)'));
      expect(shown, isNot(contains(logo.cssValue)));
      expect(shown, contains('--ab-version: 3;'));
    });

    test('a short data URI and an address stay as they are', () {
      final small = cssSnippet(_css, _logoFile());
      expect(shortenDataUris(small), small);
      final url = cssSnippet(_css, LogoUrl(Uri.parse('https://bilder.schule.example/l.png')));
      expect(shortenDataUris(url), url);
    });

    test('the data URI of a logo is made once', () {
      final logo = _logoFile(List.filled(1000, 1));
      expect(identical(logo.cssValue, logo.cssValue), isTrue);
    });
  });

  group('placement hints', () {
    test('Boost and Classic name Raw SCSS', () {
      expect(
        cssPlacementHint('/theme/styles.php/boost/1700000000_1/all'),
        contains('Designs > Boost > Erweiterte Einstellungen > Raw SCSS'),
      );
      expect(
        cssPlacementHint('/theme/styles.php/classic/1/all'),
        contains('Designs > Classic'),
      );
    });

    test('another theme is named, an unknown one is described', () {
      expect(
        cssPlacementHint('/theme/styles.php/schultheme/1/all'),
        contains('Einstellungen des Themes „schultheme“'),
      );
      expect(
        cssPlacementHint(null),
        contains('des Themes, das diese Moodle-Instanz verwendet'),
      );
    });

    test('the theme is found with a revision query too', () {
      expect(
        cssPlacementHint('/theme/styles.php/boost/1700000000_1/all?x=1'),
        contains('Boost'),
      );
      expect(
        cssPlacementHint('/theme/styles_debug.php/boost/1/all'),
        contains('des Themes, das diese Moodle-Instanz verwendet'),
      );
    });

    test('all hints say how to replace the old range', () {
      expect(cssPlacementHint(null), contains('von BEGINN bis ENDE ersetzen'));
      expect(htmlPlacementHint(), contains('Zusätzliches HTML'));
      expect(htmlPlacementHint(), contains('Erneut prüfen'));
    });
  });

  group('logo file', () {
    List<int> png(int height, {int extra = 0}) => [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0,
      0,
      0,
      13,
      0x49,
      0x48,
      0x44,
      0x52, //
      0, 0, 1, 0, 0, 0, height >> 8, height & 255, ...List.filled(extra, 0),
    ];

    test('PNG is recognised by its first bytes, height read from IHDR', () {
      final c = _accepted(checkLogoFile(png(300)));
      expect(c.logo.mime, 'image/png');
      expect(c.heightPx, 300);
      expect(c.warnings, isEmpty);
      expect(c.logo.cssValue, startsWith('data:image/png;base64,'));
      expect(c.previewable, isTrue);
    });

    test('a small raster image gets the height hint', () {
      final c = _accepted(checkLogoFile(png(120)));
      expect(c.warnings.single, contains('120 Pixel hoch'));
    });

    test('JPEG height is read from the frame header', () {
      final jpeg = [
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0,
        4,
        0,
        0,
        0xFF,
        0xC0,
        0,
        11,
        8,
        0,
        90,
        0,
        200,
        1,
        1,
        0,
        0,
      ];
      final c = _accepted(checkLogoFile(jpeg));
      expect(c.logo.mime, 'image/jpeg');
      expect(c.heightPx, 90);
      expect(c.warnings, hasLength(1));
    });

    test(
      'SVG is recognised by its text and has no height hint, no preview',
      () {
        final c = _accepted(
          checkLogoFile(
            utf8.encode(
              '<?xml version="1.0"?>\n<svg xmlns="http://www.w3.org/2000/svg"/>',
            ),
          ),
        );
        expect(c.logo.mime, 'image/svg+xml');
        expect(c.warnings, isEmpty);
        expect(c.previewable, isFalse);
      },
    );

    test('warns from 50 KB and refuses above 1 MB', () {
      final big = _accepted(checkLogoFile(png(300, extra: 60 * 1024)));
      expect(big.warnings.single, contains('KB'));
      final tooBig = checkLogoFile(png(300, extra: 1024 * 1024));
      expect((tooBig as LogoRejected).error, contains('zu groß'));
      expect(logoTooLarge(2 * 1024 * 1024).error, contains('zu groß'));
    });

    test('refuses other files and empty ones', () {
      expect(
        (checkLogoFile(utf8.encode('GIF89a....')) as LogoRejected).error,
        contains('kein PNG'),
      );
      expect((checkLogoFile(const []) as LogoRejected).error, contains('leer'));
    });
  });

  group('logo address', () {
    final instanz = Instanzadresse.ausEingabe(
      'https://moodle.schule.example/moodle',
    );

    test('an https address on another server is external and warns about the IP address', () {
      final c = _urlAccepted(
        checkLogoUrl('https://bilder.schule.example/logo.png', instanz),
      );
      expect(c.external, isTrue);
      expect(
        c.privacyWarning,
        contains('lädt jeder Browser das Logo von bilder.schule.example'),
      );
      expect(c.privacyWarning, contains('moocp selbst lädt das Logo nicht.'));
    });

    test('an address on the instance is not external and has no warning', () {
      final c = _urlAccepted(
        checkLogoUrl(
          'https://moodle.schule.example/moodle/pluginfile.php/1/logo.png',
          instanz,
        ),
      );
      expect(c.external, isFalse);
      expect(c.privacyWarning, isNull);
    });

    test('without a login every address counts as external', () {
      expect(
        _urlAccepted(
          checkLogoUrl('https://moodle.schule.example/logo.png', null),
        ).external,
        isTrue,
      );
    });

    test(
      'refuses http, missing host, user info, white space, quote and backslash',
      () {
        for (final bad in [
          'http://x.example/l.png',
          '//x.example/l.png',
          'https:///l.png',
          'https://user:pw@x.example/l.png',
          'https://@x.example/l.png',
          'https://x.example/a b.png',
          'https://x.example/a"b.png',
          r'https://x.example/a\b.png',
          '',
        ]) {
          expect(checkLogoUrl(bad, instanz), isA<UrlRejected>(), reason: bad);
        }
      },
    );

    test('an at sign in the path is allowed', () {
      expect(
        checkLogoUrl('https://x.example/a@b.png', instanz),
        isA<UrlAccepted>(),
      );
    });
  });
}
