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
import 'format.dart';

/// The logo the print header shows: a file that goes into the CSS as a data
/// URI, or an https address the browser loads when printing.
sealed class Logo {
  const Logo();

  /// The text that goes between the quotes of `url("…")`.
  String get cssValue;
}

/// A logo file (PNG, JPEG or SVG) embedded in the CSS snippet.
class LogoFile extends Logo {
  LogoFile(this.mime, this.bytes);

  /// `image/png`, `image/jpeg` or `image/svg+xml`.
  final String mime;
  final List<int> bytes;

  /// The data URI, made once per logo: a file of up to 1 MB gives more than a
  /// million characters, which the settings ask for on every change of a
  /// font.
  @override
  late final String cssValue = 'data:$mime;base64,${base64.encode(bytes)}';
}

/// A logo the browser loads from an https address when printing.
class LogoUrl extends Logo {
  const LogoUrl(this.uri);
  final Uri uri;

  @override
  String get cssValue => uri.toString();
}

/// What the teacher enters in the settings for the HTML snippet. Logo and
/// fonts belong to the CSS snippet ([cssSnippet]).
class PrintPreparationValues {
  const PrintPreparationValues({
    required this.schoolName,
    required this.courseWithSection,
    required this.askOrientation,
  });

  /// Stands bottom left on every sheet; at most [maxSchoolName] characters.
  final String schoolName;

  /// Header shows course and section.
  final bool courseWithSection;

  /// Asks portrait or landscape before printing.
  final bool askOrientation;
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

/// Where to put the CSS snippet, depending on the theme the login page uses
/// ([stylesheetPath] is the path of its stylesheet, `/theme/styles.php/<theme>/…`).
String cssPlacementHint(String? stylesheetPath) {
  final theme = stylesheetPath == null
      ? null
      : RegExp(
          themeStylesheetPattern,
        ).firstMatch(stylesheetPath.split('?').first)?.group(1);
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

/// The one way to write non-ASCII characters into CSS: `\00XXXX` plus a
/// space. The space is part of the escape and is swallowed when the CSS is
/// read; without it a following hex digit or space would change the
/// character or vanish ("B\0000fc Sans" would read as "BüSans").
String _cssEscape(int rune) => '\\${_hex(rune, 6)} ';

final RegExp _needsCssEscape = RegExp(r'["\\]|[^\x20-\x7E]');

/// CSS text with everything outside printable ASCII escaped. With
/// [inString] (a quoted string content) `"` and `\` are escaped too and so
/// are control characters; without it (a font chain, which holds its own
/// quotes and no backslash) only characters above `~` are.
String _escapeCss(String text, {required bool inString}) {
  if (!_needsCssEscape.hasMatch(text)) return text;
  final out = StringBuffer();
  for (final rune in text.runes) {
    if (inString && rune == 0x22) {
      out.write(r'\"');
    } else if (inString && rune == 0x5C) {
      out.write(r'\\');
    } else if (rune > 0x7E || (inString && rune < 0x20)) {
      out.write(_cssEscape(rune));
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

/// A CSS string content: `"`, `\`, line breaks and everything outside
/// printable ASCII become escapes.
String escapeCssString(String text) => _escapeCss(text, inString: true);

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
  final version = _templateVersion(jsVersionLine, jsTemplate, 'JS');
  var js = jsTemplate.replaceAll('\r\n', '\n').trim();
  js = _replaceOnce(
    js,
    jsSchoolPlaceholder,
    'var SCHULE = "${escapeJsString(name)}";',
    'SCHULE',
  );
  js = _replaceOnce(
    js,
    jsSwitchPlaceholder(courseWithSectionVariable),
    'var $courseWithSectionVariable = ${values.courseWithSection};',
    courseWithSectionVariable,
  );
  js = _replaceOnce(
    js,
    jsSwitchPlaceholder(askOrientationVariable),
    'var $askOrientationVariable = ${values.askOrientation};',
    askOrientationVariable,
  );
  return '<!-- BEGINN moocp-Druckaufbereitung, Version $version - alles bis ENDE ersetzen -->\n'
      '<script>\n$js\n</script>\n'
      '<!-- ENDE moocp-Druckaufbereitung, Version $version -->\n';
}

/// A font chain as CSS: validated, non-ASCII characters of the names as
/// escapes (the snippet stays ASCII). Throws [ArgumentError].
String _fontChainCss(String chain, String what) {
  final error = fontChainError(chain);
  if (error != null) throw ArgumentError('$what: $error');
  return _escapeCss(chain, inString: false);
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
  final version = _templateVersion(cssVersionLine, cssTemplate, 'CSS');
  var css = cssTemplate.replaceAll('\r\n', '\n').trim();
  css = _replaceOnce(
    css,
    cssLogoPlaceholder,
    '--ab-logo: url("${escapeCssString(logo.cssValue)}")',
    '--ab-logo',
  );
  css = _replaceOnce(
    css,
    cssFontPlaceholder(cssBodyFontProperty, '__FONT_BODY__'),
    '$cssBodyFontProperty: $body;',
    cssBodyFontProperty,
  );
  css = _replaceOnce(
    css,
    cssFontPlaceholder(cssHeadFontProperty, '__FONT_HEAD__'),
    '$cssHeadFontProperty: $head;',
    cssHeadFontProperty,
  );
  return '/* BEGINN moocp-Druckaufbereitung, Version $version - alles bis ENDE ersetzen */\n'
      '$css\n'
      '/* ENDE moocp-Druckaufbereitung, Version $version */\n';
}

/// The CSS snippet for display: each embedded data URI shortened to its first
/// characters and its size, e.g. `data:image/png;base64,iVBORw0KGgoA…(82 KB)…`.
/// For the text field only; what is copied is always the whole snippet.
String shortenDataUris(String css) => css.replaceAllMapped(
  RegExp(r'(data:[a-z]+/[a-z0-9.+-]+;base64,)([A-Za-z0-9+/=]{12})([A-Za-z0-9+/=]{40,})'),
  (m) {
    final bytes = ((m.group(2)!.length + m.group(3)!.length) * 3 / 4).round();
    final size = bytes >= 1024 ? '${(bytes / 1024).round()} KB' : '$bytes Byte';
    return '${m.group(1)}${m.group(2)}…($size)…';
  },
);
