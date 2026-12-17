// The two snippets moocp generates for the Moodle administration (E44): the
// HTML snippet (a script for "additional HTML") and the CSS snippet (a block
// for the theme's raw SCSS). Both are made from the templates that ship with
// moocp; the templates come in as parameters, so this file reads no asset.
//
// The values a snippet carries (school name, switches, logo, version) are
// written into lines that occur exactly once in the template. The same lines
// are what state.dart reads back from the instance, so the form of these
// lines is a promise: change it only together with the version number.
//
// Both snippets are pure ASCII: the administration pastes them into a form,
// and a wrong character set would turn the school name into rubbish. They
// start and end with a mark, so the next replacement knows exactly which range
// to replace.

import 'dart:convert';

import 'fonts.dart';

/// The logo the print header shows: a file that goes into the CSS as a data
/// URI, or an https address the browser loads when printing.
sealed class Logo {
  const Logo();

  /// The text that goes between the quotes of `url("…")`.
  String get cssValue;
}

/// A logo file (PNG, JPEG or SVG) embedded in the CSS snippet.
class LogoFile extends Logo {
  const LogoFile(this.mime, this.bytes);

  /// `image/png`, `image/jpeg` or `image/svg+xml`.
  final String mime;
  final List<int> bytes;

  @override
  String get cssValue => 'data:$mime;base64,${base64.encode(bytes)}';
}

/// A logo the browser loads from an https address when printing.
class LogoUrl extends Logo {
  const LogoUrl(this.uri);
  final Uri uri;

  @override
  String get cssValue => uri.toString();
}

/// What the teacher enters in the settings for the HTML snippet.
class PrintPreparationValues {
  const PrintPreparationValues({
    required this.schoolName,
    required this.courseWithSection,
    required this.askOrientation,
    required this.logo,
    this.bodyFont = themeFontChain,
    this.headFont = themeFontChain,
  });

  /// Stands bottom left on every sheet; at most [maxSchoolName] characters.
  final String schoolName;

  /// Header shows course and section.
  final bool courseWithSection;

  /// Asks portrait or landscape before printing.
  final bool askOrientation;
  final Logo logo;

  /// The font chains (fonts.dart) for the text and the headings; they go into
  /// the CSS snippet. Default: the font of the Moodle theme.
  final String bodyFont;
  final String headFont;
}

/// The longest school name that still fits the footer.
const int maxSchoolName = 80;

/// Where the HTML snippet goes, as Moodle names the field. One constant, so a
/// different wording in a Moodle version is one change.
const String htmlPlacementPath =
    'Website-Administration > Darstellung > Zusätzliches HTML > Vor dem Schließen des BODY-Tags';

const String _placementEnd =
    'Bisherigen Bereich von BEGINN bis ENDE ersetzen, sonst ans Ende anhängen; '
    'speichern. moocp erkennt die neue Version bei der nächsten Anmeldung oder mit „Erneut prüfen“.';

/// Where to put the HTML snippet, in words for the administration.
String htmlPlacementHint() => 'In Moodle: $htmlPlacementPath. $_placementEnd';

final RegExp _stylesheetTheme = RegExp(
  r'/theme/styles\.php/([a-z][a-z0-9_]*)/',
);

/// Where to put the CSS snippet, depending on the theme the login page uses
/// ([stylesheetPath] is the path of its stylesheet, `/theme/styles.php/<theme>/…`).
String cssPlacementHint(String? stylesheetPath) {
  final theme = stylesheetPath == null
      ? null
      : _stylesheetTheme.firstMatch(stylesheetPath)?.group(1);
  final String where;
  if (theme == 'boost' || theme == 'classic') {
    final name = theme == 'boost' ? 'Boost' : 'Classic';
    where =
        'Website-Administration > Darstellung > Designs > $name > Erweiterte Einstellungen > Raw SCSS';
  } else if (theme != null) {
    where =
        'das Feld für eigenes SCSS/CSS in den Einstellungen des Themes „$theme“';
  } else {
    where = 'das Feld für eigenes SCSS/CSS in den Einstellungen des Themes, das diese Moodle-Instanz verwendet';
  }
  return 'In Moodle: $where. $_placementEnd';
}

final RegExp _versionInJs = RegExp(r'\bvar AB_VERSION\s*=\s*(\d{1,4})\s*;');
final RegExp _versionInCss = RegExp(r'--ab-version\s*:\s*(\d+)');

/// The template's version, from its own line; a template without exactly one
/// such line is broken.
int _templateVersion(RegExp pattern, String template, String what) {
  final matches = pattern.allMatches(template).toList();
  if (matches.length != 1) {
    throw StateError(
      'Template $what: expected exactly one version line, found ${matches.length}',
    );
  }
  return int.parse(matches.single.group(1)!);
}

/// Replaces the one line [pattern] matches; anything but one match is an
/// error, since the snippet would silently lack the value.
String _replaceOnce(
  String template,
  RegExp pattern,
  String replacement,
  String what,
) {
  final count = pattern.allMatches(template).length;
  if (count != 1) {
    throw StateError(
      'Template line "$what": expected exactly one, found $count',
    );
  }
  return template.replaceFirstMapped(pattern, (_) => replacement);
}

String _hex(int value, int digits) =>
    value.toRadixString(16).padLeft(digits, '0');

/// A JavaScript string content: printable ASCII stays except `"`, `\` and `<`
/// (which could end the script); everything else becomes `\uXXXX`.
String escapeJsString(String text) {
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    final plain =
        unit >= 0x20 &&
        unit <= 0x7E &&
        unit != 0x22 &&
        unit != 0x5C &&
        unit != 0x3C;
    out.write(
      plain ? String.fromCharCode(unit) : '\\u${_hex(unit, 4).toUpperCase()}',
    );
  }
  return out.toString();
}

/// A CSS string content: `"`, `\`, line breaks and everything outside
/// printable ASCII become escapes; a six-digit escape needs no terminator.
String escapeCssString(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    if (rune == 0x22) {
      out.write(r'\"');
    } else if (rune == 0x5C) {
      out.write(r'\\');
    } else if (rune >= 0x20 && rune <= 0x7E) {
      out.writeCharCode(rune);
    } else {
      out.write('\\${_hex(rune, 6)}');
    }
  }
  return out.toString();
}

/// The HTML snippet: [jsTemplate] (the script without its `<script>` tags)
/// with the values of [values], between the begin and end mark.
/// Throws [ArgumentError] for a school name that is empty or too long, and
/// [StateError] if the template lacks one of its fixed lines.
String htmlSnippet(String jsTemplate, PrintPreparationValues values) {
  final name = values.schoolName.trim();
  if (name.isEmpty) throw ArgumentError('Der Schulname fehlt.');
  if (name.length > maxSchoolName) {
    throw ArgumentError('Der Schulname ist länger als $maxSchoolName Zeichen.');
  }
  final version = _templateVersion(_versionInJs, jsTemplate, 'JS');
  var js = jsTemplate.replaceAll('\r\n', '\n').trim();
  js = _replaceOnce(
    js,
    RegExp(r'var SCHULE\s*=\s*"__SCHULE__"\s*;'),
    'var SCHULE = "${escapeJsString(name)}";',
    'SCHULE',
  );
  js = _replaceOnce(
    js,
    RegExp(r'var THEMA_MIT_ABSCHNITT\s*=\s*[^;]*;'),
    'var THEMA_MIT_ABSCHNITT = ${values.courseWithSection};',
    'THEMA_MIT_ABSCHNITT',
  );
  js = _replaceOnce(
    js,
    RegExp(r'var AUSRICHTUNG_FRAGEN\s*=\s*[^;]*;'),
    'var AUSRICHTUNG_FRAGEN = ${values.askOrientation};',
    'AUSRICHTUNG_FRAGEN',
  );
  return '<!-- BEGINN moocp-Druckaufbereitung, Version $version - alles bis ENDE ersetzen -->\n'
      '<script>\n$js\n</script>\n'
      '<!-- ENDE moocp-Druckaufbereitung, Version $version -->\n';
}

/// A font chain as CSS: validated, non-ASCII characters of the names as
/// `\00XXXX` escapes (the snippet stays ASCII). Throws [ArgumentError].
String _fontChainCss(String chain, String what) {
  final error = fontChainError(chain);
  if (error != null) throw ArgumentError('$what: $error');
  final out = StringBuffer();
  for (final rune in chain.runes) {
    if (rune > 0x7E) {
      out.write('\\${_hex(rune, 6)}');
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

/// The CSS snippet: [cssTemplate] with [logo] and the font chains [bodyFont]
/// and [headFont], between the begin and end mark.
/// Throws [ArgumentError] for a URL logo that is not https or a font chain
/// that [fontChainError] rejects, [StateError] if the template lacks its
/// logo, font or version line.
String cssSnippet(
  String cssTemplate,
  Logo logo, {
  String bodyFont = themeFontChain,
  String headFont = themeFontChain,
}) {
  if (logo is LogoUrl &&
      (logo.uri.scheme != 'https' || logo.uri.host.isEmpty)) {
    throw ArgumentError('Die Logo-Adresse muss mit https:// beginnen.');
  }
  final body = _fontChainCss(bodyFont, 'Schrift für den Text');
  final head = _fontChainCss(headFont, 'Schrift für die Überschriften');
  final version = _templateVersion(_versionInCss, cssTemplate, 'CSS');
  var css = cssTemplate.replaceAll('\r\n', '\n').trim();
  css = _replaceOnce(
    css,
    RegExp(r'--ab-logo\s*:\s*url\(\s*"__LOGO__"\s*\)'),
    '--ab-logo: url("${escapeCssString(logo.cssValue)}")',
    '--ab-logo',
  );
  css = _replaceOnce(
    css,
    RegExp(r'--ab-font-body\s*:\s*__FONT_BODY__\s*;'),
    '--ab-font-body: $body;',
    '--ab-font-body',
  );
  css = _replaceOnce(
    css,
    RegExp(r'--ab-font-head\s*:\s*__FONT_HEAD__\s*;'),
    '--ab-font-head: $head;',
    '--ab-font-head',
  );
  return '/* BEGINN moocp-Druckaufbereitung, Version $version - alles bis ENDE ersetzen */\n'
      '$css\n'
      '/* ENDE moocp-Druckaufbereitung, Version $version */\n';
}
