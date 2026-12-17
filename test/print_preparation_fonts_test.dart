// The font chains of the print preparation (E44): how the app builds a chain,
// what a hand-edited chain may contain, and that no input gets a declaration
// or a rule out of the snippet.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/print_preparation/fonts.dart';

void main() {
  group('building a chain', () {
    test(
      'a known font brings its metric-compatible substitutes and its kind',
      () {
        expect(
          buildFontChain('Arial'),
          '"Arial", "Liberation Sans", "Arimo", sans-serif',
        );
        expect(
          buildFontChain('Times New Roman'),
          '"Times New Roman", "Liberation Serif", "Tinos", serif',
        );
        expect(buildFontChain('Calibri'), '"Calibri", "Carlito", sans-serif');
        expect(buildFontChain('Cambria'), '"Cambria", "Caladea", serif');
        expect(
          buildFontChain('Helvetica'),
          '"Helvetica", "Arial", "Liberation Sans", sans-serif',
        );
        expect(
          buildFontChain('Courier New'),
          '"Courier New", "Liberation Mono", "Cousine", sans-serif',
        );
      },
    );

    test('a known font is found regardless of case; its own kind wins over the argument', () {
      expect(
        buildFontChain('  arial ', serif: true),
        '"arial", "Liberation Sans", "Arimo", sans-serif',
      );
    });

    test('an unknown font ends in the generic family the caller chose', () {
      expect(buildFontChain('Schul Grotesk'), '"Schul Grotesk", sans-serif');
      expect(
        buildFontChain('Schul Antiqua', serif: true),
        '"Schul Antiqua", serif',
      );
    });

    test('a generic family stays itself', () {
      expect(buildFontChain('Serif'), 'serif');
    });

    test('an invalid name is refused', () {
      expect(() => buildFontChain(''), throwsArgumentError);
      expect(() => buildFontChain('Arial"; x'), throwsArgumentError);
      expect(() => buildFontChain('A;B'), throwsArgumentError);
    });

    test('every chain the app builds passes its own validation', () {
      for (final s in fontSuggestions) {
        expect(fontChainError(buildFontChain(s.name)), isNull, reason: s.name);
      }
      expect(fontChainError(buildFontChain('Größe Ärger')), isNull);
    });

    test('the suggestions have unique names', () {
      final names = fontSuggestions.map((s) => s.name.toLowerCase()).toList();
      expect(names.toSet(), hasLength(names.length));
    });
  });

  group('validation: allowed', () {
    for (final chain in [
      themeFontChain,
      futuraBodyChain,
      '"Arial", sans-serif',
      "'Open Sans', 'Segoe UI', sans-serif",
      '"Arial",sans-serif',
      '"Größe", serif',
      'monospace',
      '"Arial", $themeFontChain',
      '"Name-mit_Punkt.1", SANS-SERIF',
    ]) {
      test('accepts $chain', () => expect(fontChainError(chain), isNull));
    }
  });

  group('validation: refused', () {
    final bad = {
      'empty': '',
      'blank': '   ',
      'declaration break': 'Arial; } body{display:none',
      'quoted declaration break': '"Arial"; } body{display:none}, sans-serif',
      'semicolon inside quotes': '"Arial;x", sans-serif',
      'brace inside quotes': '"A}b", sans-serif',
      'url': '"Arial", url(http://x.example/f.woff), sans-serif',
      'url inside quotes': '"url(x)", sans-serif',
      'double slash': '"a//b", sans-serif',
      'comment': '"Arial", /* x */ sans-serif',
      'backslash escape': r'"A\0000e4b", sans-serif',
      'angle brackets': '"A<b", sans-serif',
      'line break': '"Arial",\nsans-serif',
      'unquoted name': 'Arial, sans-serif',
      'unclosed quote': '"Arial, sans-serif',
      'no generic family at the end': '"Arial", "Verdana"',
      'trailing comma': '"Arial", sans-serif,',
      'missing comma': '"Arial" "Verdana", sans-serif',
      'other var expression': 'var(--x, sans-serif)',
      'theme expression with change': 'var(--bs-body-font-family, evil)',
      'empty name': '"", sans-serif',
      'only blanks as name': '"  ", sans-serif',
      'too long': '"${'a' * 450}", sans-serif',
    };
    bad.forEach((title, chain) {
      test(
        'refuses $title',
        () => expect(fontChainError(chain), isNotNull, reason: chain),
      );
    });
  });

  group('recognising the standard chains', () {
    test('the theme chain and the Futura chain are told apart, whatever the spacing and quotes', () {
      expect(isThemeFontChain(themeFontChain), isTrue);
      expect(
        isThemeFontChain(
          'var(--bs-body-font-family,var(--font-family-sans-serif,sans-serif))',
        ),
        isTrue,
      );
      expect(isThemeFontChain(futuraBodyChain), isFalse);
      expect(isFuturaChain(futuraBodyChain), isTrue);
      expect(isFuturaChain(futuraBodyChain.replaceAll('"', "'")), isTrue);
      expect(isFuturaChain(futuraHeadChain), isTrue);
      expect(futuraHeadChain, startsWith('"Futura Lt BT"'));
      expect(isThemeFontChain(futuraHeadChain), isFalse);
      expect(isFuturaChain(buildFontChain('Arial')), isFalse);
    });
  });

  group('first family for the preview', () {
    test('is the first name of the chain', () {
      expect(firstFamily(buildFontChain('Arial')), 'Arial');
      expect(firstFamily("'Open Sans', sans-serif"), 'Open Sans');
      expect(firstFamily(futuraBodyChain), 'Futura Bk BT');
    });

    test('is null for the theme chain and a bare generic family', () {
      expect(firstFamily(themeFontChain), isNull);
      expect(firstFamily('serif'), isNull);
      expect(firstFamily(''), isNull);
    });
  });
}
