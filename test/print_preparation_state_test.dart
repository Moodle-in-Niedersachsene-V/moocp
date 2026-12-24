// What the print preparation on an instance looks like (E44): reading the
// login page and the stylesheet, the verdict against the expected version, the
// log line, and the round trip of generated snippets.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/print_preparation/fonts.dart';
import 'package:moocp/print_preparation/snippets.dart';
import 'package:moocp/print_preparation/state.dart';

const _js = '''
(function () {
var AB_VERSION = 2;
var SCHULE = "__SCHULE__";
var THEMA_MIT_ABSCHNITT = true;
var AUSRICHTUNG_FRAGEN = true;
var root = document.getElementById("ab-print-root");
})();
''';

const _css =
    ':root {\n--ab-version: 2;\n--ab-logo: url("__LOGO__");\n--ab-font-body: __FONT_BODY__;\n--ab-font-head: __FONT_HEAD__;\n--ab-font-meta: var(--ab-font-body);\n}\n';

String _page(String body) =>
    '<html><head><title>Anmeldung</title></head><body>$body</body></html>';

ScriptFinding _script(List<int> versions) =>
    ScriptFinding(present: true, versions: versions);
CssCheck _cssRead(int? version) => CssRead(
  version == null
      ? const CssFinding.absent()
      : CssFinding(present: true, version: version),
);

void main() {
  group('script on the login page', () {

    test('a script without version line counts as version 0, switches default to true', () {
      final f = scriptFindingIn(
        _page('<script>var x = "ab-print-root";</script>'),
      );
      expect(f.present, isTrue);
      expect(f.versions, [0]);
      expect(f.courseWithSection, isTrue);
      expect(f.askOrientation, isTrue);
      expect(f.schoolName, isNull);
    });

    test('version, switches and school name are read, escapes decoded', () {
      final f = scriptFindingIn(
        _page(
          '<script>\nvar AB_VERSION = 12;\n'
          r'var SCHULE = "Gro\u00DFstadt \"Mitte\" \\ \u003C";'
          '\nvar THEMA_MIT_ABSCHNITT = false;\nvar AUSRICHTUNG_FRAGEN = true;\nab-print-root</script>',
        ),
      );
      expect(f.versions, [12]);
      expect(f.schoolName, r'Großstadt "Mitte" \ <');
      expect(f.courseWithSection, isFalse);
      expect(f.askOrientation, isTrue);
    });

    test(
      'different versions in one page are listed, the same one twice only once',
      () {
        expect(
          scriptFindingIn(
            'ab-print-root var AB_VERSION = 1; var AB_VERSION = 2;',
          ).versions,
          [1, 2],
        );
        expect(
          scriptFindingIn(
            'ab-print-root var AB_VERSION = 1; var AB_VERSION = 1;',
          ).versions,
          [1],
        );
        expect(
          scriptFindingIn(
            'ab-print-root var AB_VERSION = 1; var AB_VERSION = 2;',
          ).multiple,
          isTrue,
        );
      },
    );
  });

  group('stylesheet', () {

    test('version and logo are read from the readable form', () {
      final f = cssFindingIn(
        ':root {\n  --ab-version: 3;\n  --ab-logo: url("https://bilder.schule.example/l.png");\n}',
      );
      expect(f.version, 3);
      expect(f.logo, isA<LogoUrl>());
      expect((f.logo as LogoUrl).uri.host, 'bilder.schule.example');
    });

    test('the minifier form (no spaces, no quotes) is read as well', () {
      final f = cssFindingIn(
        ':root{--ab-version:4;--ab-logo:url(https://bilder.schule.example/l.png)}body{x:y}',
      );
      expect(f.version, 4);
      expect(
        (f.logo as LogoUrl).uri.toString(),
        'https://bilder.schule.example/l.png',
      );
      final g = cssFindingIn(
        ":root{--ab-version:4;--ab-logo:url('data:image/png;base64,AQID')}",
      );
      expect((g.logo as LogoFile).bytes, [1, 2, 3]);
    });

    test('a marker without version line is version 0; a logo that is neither data nor https gives no logo', () {
      final f = cssFindingIn('x{--ab-logo:url(http://x.example/l.png)}');
      expect(f.present, isTrue);
      expect(f.version, 0);
      expect(f.logo, isNull);
    });
  });

  group('verdict', () {
    PrintPreparationStatus status(
      ScriptFinding s,
      CssCheck c, [
      int expected = 2,
    ]) => evaluate(s, c, expected).status;

    test('both parts at the expected version are current', () {
      expect(status(_script([2]), _cssRead(2)), PrintPreparationStatus.current);
    });

    test('nothing found is not set up', () {
      expect(
        status(const ScriptFinding.absent(), _cssRead(null)),
        PrintPreparationStatus.notSetUp,
      );
      expect(
        status(const ScriptFinding.absent(), const CssUnreadable('404')),
        PrintPreparationStatus.notSetUp,
      );
    });

    test('both parts equal and older are outdated, also version 0', () {
      expect(
        status(_script([1]), _cssRead(1)),
        PrintPreparationStatus.outdated,
      );
      expect(
        status(_script([0]), _cssRead(0)),
        PrintPreparationStatus.outdated,
      );
    });

    test('anything newer than moocp knows wins over everything else', () {
      expect(status(_script([3]), _cssRead(3)), PrintPreparationStatus.newer);
      expect(
        status(_script([3]), _cssRead(null)),
        PrintPreparationStatus.newer,
      );
      expect(
        status(_script([1, 3]), _cssRead(1)),
        PrintPreparationStatus.newer,
      );
      expect(
        status(const ScriptFinding.absent(), _cssRead(3)),
        PrintPreparationStatus.newer,
      );
    });

    test('one part missing, different versions or a script pasted twice are incomplete', () {
      expect(
        status(_script([2]), _cssRead(null)),
        PrintPreparationStatus.incomplete,
      );
      expect(
        status(const ScriptFinding.absent(), _cssRead(2)),
        PrintPreparationStatus.incomplete,
      );
      expect(
        status(_script([2]), _cssRead(1)),
        PrintPreparationStatus.incomplete,
      );
      expect(
        status(_script([1, 2]), _cssRead(2)),
        PrintPreparationStatus.incomplete,
      );
    });

    test('without a readable stylesheet the script decides, with a note', () {
      for (final c in [
        const CssUnreadable('Zeitüberschreitung'),
        const CssMissingPath(),
      ]) {
        final cur = evaluate(_script([2]), c, 2);
        expect(cur.status, PrintPreparationStatus.current);
        expect(cur.cssChecked, isFalse);
        expect(cur.cssNote, isNotNull);
      }
      expect(
        status(_script([1]), const CssUnreadable('x')),
        PrintPreparationStatus.outdated,
      );
      expect(
        status(_script([1, 2]), const CssUnreadable('x')),
        PrintPreparationStatus.incomplete,
      );
    });
  });

  group('log line and key', () {
    String line(ScriptFinding s, CssCheck c, [int e = 1]) =>
        logLine(evaluate(s, c, e));

    test('the line carries nothing but version numbers from the instance', () {
      final f = scriptFindingIn(
        'ab-print-root var AB_VERSION = 1; var SCHULE = "Muster-Schule";',
      );
      expect(line(f, _cssRead(1)), isNot(contains('Muster-Schule')));
    });
  });

  group('round trip: generated snippets are read back', () {
    final logoUrl = LogoUrl(
      Uri.parse('https://bilder.schule.example/logo.png'),
    );
    const name = 'Muster-Schule Großstadt – "Außenstelle" \\ 😀 <b>';

    PrintPreparationValues values({bool section = false, bool ask = true}) => PrintPreparationValues(
      schoolName: name,
      courseWithSection: section,
      askOrientation: ask,
    );

    test(
      'school name, switches and version come back from the HTML snippet',
      () {
        final f = scriptFindingIn(
          _page(htmlSnippet(_js, values(section: false, ask: true))),
        );
        expect(f.present, isTrue);
        expect(f.versions, [2]);
        expect(f.schoolName, name);
        expect(f.courseWithSection, isFalse);
        expect(f.askOrientation, isTrue);
        final g = scriptFindingIn(
          _page(htmlSnippet(_js, values(section: true, ask: false))),
        );
        expect(g.courseWithSection, isTrue);
        expect(g.askOrientation, isFalse);
      },
    );

    test('an address logo and a file logo come back from the CSS snippet', () {
      final url = cssFindingIn(cssSnippet(_css, logoUrl));
      expect(url.version, 2);
      expect((url.logo as LogoUrl).uri, logoUrl.uri);
      final file = LogoFile('image/png', [137, 80, 78, 71, 0, 255, 254]);
      final data = cssFindingIn(cssSnippet(_css, file));
      expect((data.logo as LogoFile).mime, 'image/png');
      expect((data.logo as LogoFile).bytes, file.bytes);
    });

    test(
      'the font chains come back from the CSS snippet, also non-ASCII names',
      () {
        final body = buildFontChain('Größe Ärger');
        final head = buildFontChain('Times New Roman');
        final snippet = cssSnippet(
          _css,
          logoUrl,
          bodyFont: body,
          headFont: head,
        );
        expect(snippet.codeUnits.every((c) => c < 128), isTrue);
        final f = cssFindingIn(snippet);
        expect(f.bodyFont, body);
        expect(f.headFont, head);
        expect(fontChainError(f.bodyFont!), isNull);
      },
    );

    test('a family name with an umlaut followed by a space survives the round trip', () {
      // A six-digit escape swallows one white space: the writer must add its
      // own, or "B\u00fc Sans" would read back as "B\u00fcSans".
      final body = buildFontChain('B\u00fc Sans');
      final snippet = cssSnippet(_css, logoUrl, bodyFont: body);
      expect(snippet.codeUnits.every((c) => c < 128), isTrue);
      expect(cssFindingIn(snippet).bodyFont, body);
      final tight = buildFontChain('B\u00fcd');
      expect(cssFindingIn(cssSnippet(_css, logoUrl, bodyFont: tight)).bodyFont, tight);
    });

    test('the theme chain is the default and comes back', () {
      final f = cssFindingIn(cssSnippet(_css, logoUrl));
      expect(f.bodyFont, themeFontChain);
      expect(f.headFont, themeFontChain);
    });

    test('fonts survive a minifier that removed spaces and changed quotes', () {
      final snippet = cssSnippet(
        _css,
        logoUrl,
        bodyFont: futuraBodyChain,
        headFont: buildFontChain('Arial'),
      ).replaceAll(': ', ':').replaceAll(', ', ',').replaceAll('"', "'");
      final f = cssFindingIn(snippet);
      expect(isFuturaChain(f.bodyFont!), isTrue);
      expect(f.headFont, "'Arial','Liberation Sans','Arimo',sans-serif");
      expect(f.version, 2);
    });

    test('a stylesheet of version 0 with the old Futura chain reads it back', () {
      final f = cssFindingIn(
        ':root{--ab-logo:url(x.png);--ab-font-body:$futuraBodyChain;--ab-font-head:$futuraHeadChain;}',
      );
      expect(isFuturaChain(f.bodyFont!), isTrue);
      expect(isFuturaChain(f.headFont!), isTrue);
    });
  });
}
