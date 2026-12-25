// Erkennung des Theme-Stylesheets einer Moodle-Instanz (/theme/styles.php/...).
//
// Eigenes kleines Modul, damit sowohl der Moodle-Zugang (interaktive Elemente,
// E22) als auch die Positivliste und die Druckaufbereitung (E44) dasselbe
// Muster nutzen, ohne dass MoodleZugang von print_preparation abhängt.

import 'package:html/dom.dart' as dom;

import 'instanzadresse.dart';

/// The path of a theme stylesheet that Moodle reads
/// (`/theme/styles.php/<theme>/<revision>/all`); group 1 is the theme. The
/// allowlist (moodle/positivliste/dateien.dart), the reading of the login page
/// and the hint where the CSS snippet goes all use this one pattern;
/// `styles_debug.php` and every other script do not match.
const String themeStylesheetPattern =
    r'^/theme/styles\.php/([a-z][a-z0-9_]*)/\d+(_\d+)?/all(-rtl)?$';

/// Der Moodle-Pfad des Theme-Stylesheets einer Seite
/// (`/theme/styles.php/<theme>/<revision>/all`), ohne Rechner und ohne
/// Basispfad. Die Adresse im `href` geht roh an [Instanzadresse.relativImInhalt]:
/// Nur ein Stylesheet dieser Instanz zählt. Die Revision ändert sich, wenn die
/// Administration die Caches leert; die App liest sie bei jeder Anmeldung neu.
/// Nur ein Pfad, der [themeStylesheetPattern] erfüllt (ohne die Query), zählt.
String? themeStylesheetIn(dom.Document doc, Instanzadresse instanz) {
  final muster = RegExp(themeStylesheetPattern);
  for (final l in doc.querySelectorAll('link[rel="stylesheet"]')) {
    final pfad = instanz.relativImInhalt(l.attributes['href'] ?? '');
    if (pfad != null && muster.hasMatch(pfad.split('?').first)) return pfad;
  }
  return null;
}
