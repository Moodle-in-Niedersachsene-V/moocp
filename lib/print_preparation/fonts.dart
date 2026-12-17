// The fonts of the print preparation (E44): two values, the text font and the
// heading font, each a CSS font chain. moocp ships no font file; the chain
// names fonts that must be installed on the computers that print, and ends in
// a generic family so the browser always has a fallback.
//
// The chain goes into the CSS snippet, which the Moodle administration pastes
// into the theme. So a chain is validated strictly (fontChainError): only
// quoted font names, generic families and the one theme expression. Nothing
// that could end the declaration or open a rule gets through.

/// The font of the Moodle theme: Bootstrap 5 (Moodle 5) or Bootstrap 4
/// (Moodle 4.x). Not measured on an instance yet.
const String themeFontChain =
    'var(--bs-body-font-family, var(--font-family-sans-serif, sans-serif))';

/// The chains the template used before the fonts became settings: the book
/// weight of Futura for the text, the light weight for the headings. The
/// "Futura style" in the settings gives the one that fits the field.
const String futuraBodyChain =
    '"Futura Bk BT", "Futura", "Century Gothic", "Questrial", "Trebuchet MS", sans-serif';
const String futuraHeadChain =
    '"Futura Lt BT", "Futura", "Century Gothic", "Questrial", "Trebuchet MS", sans-serif';

/// The longest chain the settings accept.
const int maxFontChain = 400;

/// The generic families a chain may name without quotes.
const Set<String> genericFamilies = {
  'serif',
  'sans-serif',
  'monospace',
  'cursive',
  'fantasy',
  'system-ui',
};

/// A common school font with its kind and metric-compatible substitutes.
class FontSuggestion {
  const FontSuggestion(
    this.name, {
    required this.serif,
    this.substitutes = const [],
  });

  final String name;

  /// Serif (true) or sans serif (false): decides the generic family at the end.
  final bool serif;

  /// Fonts with the same metrics, which often exist where [name] does not
  /// (Linux, LibreOffice).
  final List<String> substitutes;
}

/// The fixed list of common fonts; the settings add the fonts installed on
/// this computer.
const List<FontSuggestion> fontSuggestions = [
  FontSuggestion(
    'Arial',
    serif: false,
    substitutes: ['Liberation Sans', 'Arimo'],
  ),
  FontSuggestion('Calibri', serif: false, substitutes: ['Carlito']),
  FontSuggestion('Cambria', serif: true, substitutes: ['Caladea']),
  FontSuggestion(
    'Times New Roman',
    serif: true,
    substitutes: ['Liberation Serif', 'Tinos'],
  ),
  FontSuggestion(
    'Helvetica',
    serif: false,
    substitutes: ['Arial', 'Liberation Sans'],
  ),
  FontSuggestion(
    'Courier New',
    serif: false,
    substitutes: ['Liberation Mono', 'Cousine'],
  ),
  FontSuggestion('Verdana', serif: false),
  FontSuggestion('Tahoma', serif: false),
  FontSuggestion('Trebuchet MS', serif: false),
  FontSuggestion('Segoe UI', serif: false),
  FontSuggestion('Century Gothic', serif: false),
  FontSuggestion('Open Sans', serif: false),
  FontSuggestion('Georgia', serif: true),
  FontSuggestion('Garamond', serif: true),
  FontSuggestion('Palatino Linotype', serif: true),
];

FontSuggestion? _suggestionFor(String family) {
  final wanted = family.toLowerCase();
  for (final s in fontSuggestions) {
    if (s.name.toLowerCase() == wanted) return s;
  }
  return null;
}

final RegExp _nameChars = RegExp(r'^[\p{L}\p{N} _.\-]+$', unicode: true);

/// Whether [name] is a font name a chain may carry between quotes.
bool isValidFontName(String name) =>
    name.trim().isNotEmpty && name == name.trim() && _nameChars.hasMatch(name);

/// The chain for [family]: the name in quotes, the metric-compatible
/// substitutes if known, then `serif` or `sans-serif`. A known font brings
/// its own kind; for an unknown one [serif] decides (default: sans serif).
/// A generic family alone stays itself. Throws [ArgumentError] if [family] is
/// no valid font name.
String buildFontChain(String family, {bool? serif}) {
  final name = family.trim();
  if (genericFamilies.contains(name.toLowerCase())) return name.toLowerCase();
  if (!isValidFontName(name)) {
    throw ArgumentError(
      'Ungültiger Schriftname: nur Buchstaben, Ziffern, Leerzeichen, - _ und .',
    );
  }
  final known = _suggestionFor(name);
  final isSerif = known?.serif ?? serif ?? false;
  return [
    '"$name"',
    for (final s in known?.substitutes ?? const <String>[]) '"$s"',
    isSerif ? 'serif' : 'sans-serif',
  ].join(', ');
}

/// Why [chain] is not allowed, or null if it is. Allowed: font names in `"…"`
/// or `'…'` (letters, digits, spaces, `- _ .`), generic families, and exactly
/// [themeFontChain], separated by commas; the last element is a generic
/// family or the theme expression.
String? fontChainError(String chain) {
  if (chain.trim().isEmpty) return 'Die Schriftkette ist leer.';
  if (chain.length > maxFontChain) {
    return 'Die Schriftkette ist länger als $maxFontChain Zeichen.';
  }
  for (final bad in const [
    ';',
    '{',
    '}',
    '<',
    '>',
    r'\',
    'url(',
    '//',
    '/*',
    '\n',
    '\r',
  ]) {
    if (chain.contains(bad)) {
      return 'Die Schriftkette darf „${bad.trim().isEmpty ? 'Zeilenumbruch' : bad}“ nicht enthalten.';
    }
  }
  var i = 0;
  var lastIsFallback = false;
  void skipSpace() {
    while (i < chain.length && (chain[i] == ' ' || chain[i] == '\t')) {
      i++;
    }
  }

  while (true) {
    skipSpace();
    if (i >= chain.length) return 'Nach dem letzten Komma fehlt eine Schrift.';
    if (chain.startsWith(themeFontChain, i)) {
      i += themeFontChain.length;
      lastIsFallback = true;
    } else if (chain[i] == '"' || chain[i] == "'") {
      final quote = chain[i];
      final end = chain.indexOf(quote, i + 1);
      if (end < 0) return 'Ein Anführungszeichen ist nicht geschlossen.';
      final name = chain.substring(i + 1, end);
      if (!isValidFontName(name)) {
        return 'Der Schriftname „$name“ darf nur Buchstaben, Ziffern, Leerzeichen, - _ und . enthalten.';
      }
      i = end + 1;
      lastIsFallback = false;
    } else {
      final m = RegExp(r'[A-Za-z-]+').matchAsPrefix(chain, i);
      final word = m?.group(0)?.toLowerCase();
      if (word == null || !genericFamilies.contains(word)) {
        final shown = chain.substring(i).split(',').first.trim();
        return 'Schriftnamen stehen in Anführungszeichen; „$shown“ ist weder das noch eine allgemeine Familie '
            '(serif, sans-serif, monospace, …).';
      }
      i += m!.group(0)!.length;
      lastIsFallback = true;
    }
    skipSpace();
    if (i >= chain.length) break;
    if (chain[i] != ',') return 'Zwischen den Schriften fehlt ein Komma.';
    i++;
  }
  if (!lastIsFallback) {
    return 'Die Kette muss mit einer allgemeinen Familie enden (sans-serif oder serif).';
  }
  return null;
}

String _normalized(String chain) =>
    chain.replaceAll(RegExp(r'\s+'), '').replaceAll("'", '"').toLowerCase();

/// Whether [chain] is the theme font.
bool isThemeFontChain(String chain) =>
    _normalized(chain) == _normalized(themeFontChain);

/// Whether [chain] is one of the two Futura chains (text or headings).
bool isFuturaChain(String chain) =>
    _normalized(chain) == _normalized(futuraBodyChain) ||
    _normalized(chain) == _normalized(futuraHeadChain);

/// The first font name of [chain] for a preview, or null if it starts with a
/// generic family or the theme expression (then the preview has no name to
/// look for).
String? firstFamily(String chain) {
  final m = RegExp(r'''^\s*(?:"([^"]+)"|'([^']+)')''').firstMatch(chain);
  final name = m?.group(1) ?? m?.group(2);
  if (name == null || name.trim().isEmpty) return null;
  return name.trim();
}
