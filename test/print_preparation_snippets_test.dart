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
  });
}
