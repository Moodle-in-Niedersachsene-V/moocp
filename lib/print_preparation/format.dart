// The lines of the templates that carry values, in one place (E44).
//
// snippets.dart writes these lines (into the template placeholders) and
// state.dart reads them back from the Moodle instance. They are two sides of
// one promise: change a pattern here only together with the version number
// (version.dart) so an old installation is still read correctly.
//
// Where writing and reading differ, both patterns stand next to each other:
// writing matches the placeholder of the shipped template, reading is
// tolerant of what Moodle's minifier makes of the CSS (no spaces, other
// quotes, no semicolon at the end).

/// The names of the two switches in the script.
const String courseWithSectionVariable = 'THEMA_MIT_ABSCHNITT';
const String askOrientationVariable = 'AUSRICHTUNG_FRAGEN';

/// Reads the version of the script: `var AB_VERSION = 1;`. Group 1: the
/// number. Used for the shipped template and for the page of an instance.
final RegExp jsVersionLine = RegExp(
  r'\bvar\s+AB_VERSION\s*=\s*(\d{1,4})\s*(?=[;,\s]|$)',
);

/// Writes the school name: the placeholder line of the template.
final RegExp jsSchoolPlaceholder = RegExp(
  r'\bvar\s+SCHULE\s*=\s*"__SCHULE__"\s*;',
);

/// Reads the school name; group 1 or 2 is the string content (double or
/// single quotes).
final RegExp jsSchoolLine = RegExp(
  r'''\bvar\s+SCHULE\s*=\s*(?:"((?:[^"\\\n]|\\.)*)"|'((?:[^'\\\n]|\\.)*)')''',
);

/// Writes a switch: the whole line of the template.
RegExp jsSwitchPlaceholder(String name) =>
    RegExp('\\bvar\\s+$name\\s*=\\s*[^;]*;');

/// Reads a switch; group 1 is `true`, `false` or a minified `!0` / `!1`.
RegExp jsSwitchLine(String name) =>
    RegExp('\\bvar\\s+$name\\s*=\\s*(true|false|!0|!1)');

/// Reads the version of the stylesheet: `--ab-version: 1`. Group 1: the
/// number.
final RegExp cssVersionLine = RegExp(r'--ab-version\s*:\s*(\d+)');

/// Writes the logo: the placeholder line of the template.
final RegExp cssLogoPlaceholder = RegExp(
  r'--ab-logo\s*:\s*url\(\s*"__LOGO__"\s*\)',
);

/// Reads the logo; group 1 or 2 is the content of a quoted URL, group 3 an
/// unquoted one.
final RegExp cssLogoLine = RegExp(
  '--ab-logo\\s*:\\s*url\\(\\s*(?:"((?:[^"\\\\]|\\\\.)*)"|\'((?:[^\'\\\\]|\\\\.)*)\'|([^)"\'\\s]*))\\s*\\)',
  dotAll: true,
);

/// The custom property of the font of the text and of the headings.
const String cssBodyFontProperty = '--ab-font-body';
const String cssHeadFontProperty = '--ab-font-head';

/// Writes a font: the placeholder line of the template, e.g.
/// `--ab-font-body: __FONT_BODY__;`.
RegExp cssFontPlaceholder(String property, String placeholder) =>
    RegExp('${RegExp.escape(property)}\\s*:\\s*$placeholder\\s*;');

/// Reads a font: group 1 is the value up to `;` or `}`.
RegExp cssFontLine(String property) =>
    RegExp('${RegExp.escape(property)}\\s*:\\s*([^;}]*)');

/// The path of a theme stylesheet that moodle reads
/// (`/theme/styles.php/<theme>/<revision>/all`); group 1 is the theme. The
/// allowlist (moodle/positivliste/dateien.dart), the reading of the login page and the hint
/// where the CSS snippet goes all use this one pattern; `styles_debug.php`
/// and every other script do not match.
const String themeStylesheetPattern =
    r'^/theme/styles\.php/([a-z][a-z0-9_]*)/\d+(_\d+)?/all(-rtl)?$';
