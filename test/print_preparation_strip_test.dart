import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/print_preparation/source_strip.dart';

void main() {
  group('stripJs', () {
    test('removes comments and indentation but keeps the line structure', () {
      const src = '''
/* header */
var a = 1;   // trailing
  // only a comment

  var b = 2;
''';
      expect(stripJs(src), 'var a = 1;\nvar b = 2;\n');
    });

    test('keeps comment markers inside strings', () {
      expect(stripJs('var s = "/* not */ a";\n'), 'var s = "/* not */ a";\n');
      expect(stripJs("var s = '// x';\n"), "var s = '// x';\n");
      expect(stripJs('var u = "a // b";\n'), 'var u = "a // b";\n');
    });

    test('handles escaped quotes in strings', () {
      const src =
          r'var s = "say \"hi\" // there"; // c'
          '\n';
      expect(stripJs(src), 'var s = "say \\"hi\\" // there";\n');
      const single =
          r"var t = 'it\'s /* x */';"
          '\n';
      expect(stripJs(single), "var t = 'it\\'s /* x */';\n");
    });

    test('keeps a regex with comment markers in a character class', () {
      expect(stripJs('var r = /[/*]/;\n'), 'var r = /[/*]/;\n');
      expect(stripJs('var r = /[/]\\//; // c\n'), 'var r = /[/]\\//;\n');
    });

    test('keeps a regex with escaped slashes after a call', () {
      const src = 'if (/\\/admin\\//.test(x)) { go(); } // c\n';
      expect(stripJs(src), 'if (/\\/admin\\//.test(x)) { go(); }\n');
    });

    test('treats / after an operand as a division, not a regex', () {
      // Two divisions on one line must not swallow the text in between as a
      // regex, which would hide the comment marker that follows.
      expect(stripJs('var q = a / b / c; // c\n'), 'var q = a / b / c;\n');
      expect(
        stripJs('x = y / 2; /re/.test(z); // c\n'),
        'x = y / 2; /re/.test(z);\n',
      );
      expect(stripJs('n = (a + b) / 2; // c\n'), 'n = (a + b) / 2;\n');
      expect(stripJs('n = a[1] / 2; // c\n'), 'n = a[1] / 2;\n');
      expect(stripJs('n = i++ / 2; // c\n'), 'n = i++ / 2;\n');
    });

    test('recognizes a regex after return and other keywords', () {
      expect(stripJs('return /x/.test(s); // c\n'), 'return /x/.test(s);\n');
      expect(stripJs('t = typeof /x/; // c\n'), 't = typeof /x/;\n');
      expect(
        stripJs('a = b || /x\\/y/.test(s); // c\n'),
        'a = b || /x\\/y/.test(s);\n',
      );
    });

    test('turns a comment between two tokens into one space', () {
      expect(stripJs('var/* c */a = 1;\n'), 'var a = 1;\n');
      expect(stripJs('a = 1 /* c */ + 2;\n'), 'a = 1 + 2;\n');
    });

    test('a multi-line comment still separates lines', () {
      expect(stripJs('a = 1\n/* x\n y */\nb = 2\n'), 'a = 1\nb = 2\n');
      expect(stripJs('a = 1 /* x\n y */ b = 2\n'), 'a = 1\nb = 2\n');
    });

    test('is idempotent', () {
      const src = '''
/* c */
(function () {
  "use strict";
  var re = /a[/]b\\//g, d = x / 2; // c
  return /y/.test("a // b");
})();
''';
      final once = stripJs(src);
      expect(stripJs(once), once);
    });

    test('normalizes CRLF to LF', () {
      expect(stripJs('a = 1;\r\n  b = 2;\r\n'), 'a = 1;\nb = 2;\n');
    });

    test('throws on a template literal', () {
      expect(() => stripJs('var a = `x`;\n'), throwsFormatException);
    });

    test('throws on a line continuation in a string, naming the line', () {
      expect(
        () => stripJs('var a = 1;\nvar b = "x\\\ny";\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Zeile 2'),
          ),
        ),
      );
    });

    test('throws on unterminated strings, regexes and comments', () {
      expect(() => stripJs('var a = "x;\n'), throwsFormatException);
      expect(() => stripJs('a = /abc\n'), throwsFormatException);
      expect(() => stripJs('a = 1; /* open\n'), throwsFormatException);
      expect(() => stripJs('a = "x'), throwsFormatException);
    });
  });

  group('stripCss', () {
    test('removes comments and whitespace', () {
      const src = '''
/* header */
a {
  color: red;   /* c */
}

''';
      expect(stripCss(src), 'a {\ncolor: red;\n}\n');
    });

    test('keeps comment markers inside strings', () {
      expect(
        stripCss('a::after { content: "/* x */"; }\n'),
        'a::after { content: "/* x */"; }\n',
      );
      expect(
        stripCss("a::after { content: '\\'/*'; }\n"),
        "a::after { content: '\\'/*'; }\n",
      );
    });

    test('keeps an unquoted url with // and /* inside', () {
      const src =
          'a { background: url(data:image/svg+xml;x=//y/*z); } /* c */\n';
      expect(
        stripCss(src),
        'a { background: url(data:image/svg+xml;x=//y/*z); }\n',
      );
    });

    test('keeps a quoted url with // inside', () {
      const src = 'a { background: url("https://host.example/x.png"); }\n';
      expect(stripCss(src), src);
    });

    test('rejects // outside strings, because SCSS reads it as a comment', () {
      expect(
        () => stripCss('a { color: red; // c\n}\n'),
        throwsFormatException,
      );
    });

    test('throws on unterminated strings and comments', () {
      expect(
        () => stripCss('a::after { content: "x; }\n'),
        throwsFormatException,
      );
      expect(() => stripCss('a { } /* open\n'), throwsFormatException);
    });

    test('is idempotent', () {
      const src = '''
:root { --x: url("data:image/svg+xml,%3Csvg xmlns='http://w.example/'%3E"); }
/* c */
a::after { content: "/* x */"; } /* d */
''';
      final once = stripCss(src);
      expect(stripCss(once), once);
    });
  });
}
