/// Strips comments and indentation from the print preparation templates.
///
/// The templates in `assets/druckaufbereitung/quelle/` are written for
/// maintainers and carry long comments. What a Moodle administrator pastes
/// into the admin fields is much smaller, so the build tool
/// (`tool/print_preparation_build.dart`) runs the templates through
/// [stripJs] and [stripCss].
///
/// This is a tokenizer, not a minifier. It never renames, reorders or joins
/// anything: line breaks stay (automatic semicolon insertion depends on
/// them), leading and trailing whitespace goes, empty lines go, and a comment
/// between two tokens of one line becomes one space. Whatever it does not
/// understand makes it throw a [FormatException] with the line number, so a
/// template change that confuses it fails the build instead of silently
/// shipping a broken print script.
library;

/// Strips comments and surplus whitespace from JavaScript [source].
///
/// Throws a [FormatException] for template literals (backticks), line
/// continuations in strings, unterminated strings, regular expressions or
/// comments.
String stripJs(String source) => _Stripper(source, isJs: true).run();

/// Strips comments and surplus whitespace from CSS [source].
///
/// Throws a [FormatException] for unterminated strings or comments and for a
/// `//` outside strings (SCSS, which Moodle's "Raw SCSS" field reads, would
/// take it as a comment up to the end of the line).
String stripCss(String source) => _Stripper(source, isJs: false).run();

/// Keywords after which a `/` starts a regular expression, not a division.
const _regexKeywords = {
  'return',
  'typeof',
  'instanceof',
  'in',
  'of',
  'new',
  'delete',
  'void',
  'throw',
  'case',
  'do',
  'else',
  'yield',
  'await',
};

/// Punctuators after which a `/` starts a regular expression.
const _regexAfter = '(,=:[!&|?{};+-*/%<>~^';

class _Stripper {
  _Stripper(String source, {required this.isJs})
    : _src = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  final bool isJs;
  final String _src;

  final StringBuffer _out = StringBuffer();
  final StringBuffer _line = StringBuffer();
  int _pos = 0;
  int _lineNo = 1;

  /// Whether a `/` at this point starts a regular expression (JS only).
  bool _regexAllowed = true;

  /// Source index of the last significant punctuator, to spot `++` and `--`.
  int _lastPunctAt = -2;

  FormatException _fail(String what) =>
      FormatException('$what (Zeile $_lineNo)');

  String run() {
    final n = _src.length;
    while (_pos < n) {
      final c = _src[_pos];
      if (c == '\n') {
        _endLine();
        _pos++;
        _lineNo++;
      } else if (c == ' ' || c == '\t') {
        _space();
        _pos++;
      } else if (c == '/' && _peek(1) == '*') {
        _blockComment();
      } else if (c == '/' && _peek(1) == '/') {
        if (!isJs) {
          throw _fail(
            '"//" ausserhalb von Zeichenketten (SCSS liest es als '
            'Kommentar)',
          );
        }
        _lineComment();
      } else if (c == '"' || c == "'") {
        _string(c);
      } else if (c == '`') {
        throw _fail('Template-Literal (Backtick) wird nicht unterstuetzt');
      } else if (c == '/' && isJs && _regexAllowed) {
        _regex();
      } else if (_isWordChar(c)) {
        _word();
      } else {
        _punct(c);
      }
    }
    _endLine();
    return _out.toString();
  }

  String _peek(int ahead) =>
      _pos + ahead < _src.length ? _src[_pos + ahead] : '';

  bool _isWordChar(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 0x30 && u <= 0x39) ||
        (u >= 0x41 && u <= 0x5A) ||
        (u >= 0x61 && u <= 0x7A) ||
        u == 0x5F ||
        u == 0x24 ||
        u > 0x7F ||
        (!isJs && u == 0x2D);
  }

  /// A single space, but never at the start of a line or doubled.
  void _space() {
    if (_line.isEmpty) return;
    final s = _line.toString();
    if (s.endsWith(' ')) return;
    _line.write(' ');
  }

  void _endLine() {
    final s = _line.toString().trimRight();
    _line.clear();
    if (s.isNotEmpty) {
      _out.write(s);
      _out.write('\n');
    }
  }

  void _blockComment() {
    final start = _lineNo;
    final end = _src.indexOf('*/', _pos + 2);
    if (end < 0) {
      throw FormatException('Kommentar nicht beendet (Zeile $start)');
    }
    final text = _src.substring(_pos, end + 2);
    final breaks = '\n'.allMatches(text).length;
    _pos = end + 2;
    if (breaks > 0) {
      // A comment with a line break counts as a line break (ASI).
      _endLine();
      _lineNo += breaks;
    } else {
      _space();
    }
  }

  void _lineComment() {
    final end = _src.indexOf('\n', _pos);
    _pos = end < 0 ? _src.length : end;
  }

  void _string(String quote) {
    final start = _pos;
    var i = _pos + 1;
    final n = _src.length;
    while (true) {
      if (i >= n) throw _fail('Zeichenkette nicht beendet');
      final c = _src[i];
      if (c == '\n') throw _fail('Zeichenkette nicht beendet');
      if (c == '\\') {
        if (i + 1 >= n) throw _fail('Zeichenkette nicht beendet');
        if (_src[i + 1] == '\n') {
          throw _fail(
            'Zeilenfortsetzung in Zeichenkette wird nicht '
            'unterstuetzt',
          );
        }
        i += 2;
        continue;
      }
      i++;
      if (c == quote) break;
    }
    _line.write(_src.substring(start, i));
    _pos = i;
    _regexAllowed = false;
  }

  void _regex() {
    final start = _pos;
    var i = _pos + 1;
    final n = _src.length;
    var inClass = false;
    while (true) {
      if (i >= n || _src[i] == '\n') {
        throw _fail('regulaerer Ausdruck nicht beendet');
      }
      final c = _src[i];
      if (c == '\\') {
        if (i + 1 >= n || _src[i + 1] == '\n') {
          throw _fail('regulaerer Ausdruck nicht beendet');
        }
        i += 2;
        continue;
      }
      i++;
      if (c == '[') {
        inClass = true;
      } else if (c == ']') {
        inClass = false;
      } else if (c == '/' && !inClass) {
        break;
      }
    }
    _line.write(_src.substring(start, i));
    _pos = i;
    _regexAllowed = false;
  }

  void _word() {
    final start = _pos;
    var i = _pos;
    while (i < _src.length && _isWordChar(_src[i])) {
      i++;
    }
    final word = _src.substring(start, i);
    _line.write(word);
    final afterDot = start > 0 && _src[start - 1] == '.';
    _pos = i;
    if (isJs) {
      _regexAllowed = !afterDot && _regexKeywords.contains(word);
    } else if (word.toLowerCase() == 'url' && _peek(0) == '(') {
      _cssUrl();
    }
  }

  /// Copies `(...)` after `url`, verbatim when the argument is not quoted.
  void _cssUrl() {
    var i = _pos + 1;
    final n = _src.length;
    while (i < n && (_src[i] == ' ' || _src[i] == '\t' || _src[i] == '\n')) {
      i++;
    }
    if (i < n && (_src[i] == '"' || _src[i] == "'")) {
      return; // quoted: the normal string handling takes over
    }
    final end = _src.indexOf(')', _pos);
    if (end < 0) throw _fail('url( nicht beendet');
    final text = _src.substring(_pos, end + 1);
    _line.write(text);
    _lineNo += '\n'.allMatches(text).length;
    _pos = end + 1;
  }

  void _punct(String c) {
    _line.write(c);
    if (isJs) {
      if ((c == '+' || c == '-') &&
          _lastPunctAt == _pos - 1 &&
          _src[_pos - 1] == c) {
        _regexAllowed = false; // postfix ++ / --: a division may follow
      } else {
        _regexAllowed = _regexAfter.contains(c);
      }
    }
    _lastPunctAt = _pos;
    _pos++;
  }
}
