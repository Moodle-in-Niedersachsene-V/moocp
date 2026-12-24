// Positivliste, Bereich Dateien (E3): Entwurfsbereich, Kursdateien, Logo und
// Stylesheet. Das Herunterladen von Sicherungsdateien steht in sicherung.dart.
import '../../print_preparation/format.dart' show themeStylesheetPattern;
import '../../print_preparation/logo.dart' show moodleLogoPattern;
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> dateiRegeln = List.unmodifiable([
  const Erlaubt(
    'GET',
    r'^/draftfile\.php/\d+/user/draft/\d+/.+',
    'Datei im Entwurfsbereich',
    lesend: true,
  ),
  // The site's logo in original resolution, for the preview in the category
  // "Druckaufbereitung" (E44). It names the purpose in the allowlist; it
  // allows nothing the general rule for files below does not allow anyway,
  // so it is `lesend` like that one. Public, without personal data.
  Erlaubt(
    'GET',
    moodleLogoPattern,
    'Moodle-Logo für die Druckaufbereitung',
    parameter: (q) => q.isEmpty,
    lesend: true,
  ),
  const Erlaubt('GET', r'^/pluginfile\.php/\d+/.+', 'Datei im Kurs', lesend: true),
  // Nur für die Versionsprüfung der Druckaufbereitung (E44): Das Stylesheet
  // trägt keine Daten von Personen. Nicht `lesend`: Ein Plugin liest es nicht.
  Erlaubt(
    'GET',
    themeStylesheetPattern,
    'Theme-Stylesheet für die Versionsprüfung der Druckaufbereitung',
    parameter: (q) => q.isEmpty,
  ),
  // Upload einer Datei in den Entwurfsbereich. Eine .mbz-Datei geht nur über
  // die Regel darunter. Die Regel kann nicht sehen, wohin hochgeladen wird; dass
  // eine .mbz nur aus der Wiederherstellung kommt (und nach archivPruefen in
  // wiederherstellen()), erzwingt `MoodleZugang.hochladen` mit seinem Parameter
  // `sicherung`: Der allgemeine Upload (Bilder und Dateien einer Aktivität) weist
  // jede .mbz ab, bevor etwas gesendet wird.
  Erlaubt(
    'POST',
    r'^/repository/repository_ajax\.php$',
    'Datei in den Entwurfsbereich',
    parameter: (q) => q.length == 1 && q['action'] == 'upload',
    anhang: (a) => !a.dateiname.toLowerCase().endsWith('.mbz'),
  ),
  Erlaubt(
    'POST',
    r'^/repository/repository_ajax\.php$',
    'Sicherungsdatei (.mbz) in den Entwurfsbereich',
    parameter: (q) => q.length == 1 && q['action'] == 'upload',
    formular: (f) =>
        istZahl(wertIn(f, 'itemid')) && istGesetzt(wertIn(f, 'sesskey')),
    // UNGEMESSEN: der MIME-Typ, den Moodle für .mbz erwartet.
    anhang: (a) =>
        a.feld == 'repo_upload_file' &&
        RegExp(r'^[A-Za-z0-9_.-]{1,120}\.mbz$').hasMatch(a.dateiname) &&
        (a.mime == 'application/octet-stream' ||
            a.mime == 'application/vnd.moodle.backup'),
  ),
  Erlaubt(
    'POST',
    r'^/repository/draftfiles_ajax\.php$',
    'Unterordner eines Dateibereichs lesen',
    parameter: (q) => q.length == 1 && q['action'] == 'list',
    formular: (f) =>
        f.length == 4 &&
        istZahl(wertIn(f, 'itemid')) &&
        (wertIn(f, 'filepath') ?? '').startsWith('/') &&
        wertIn(f, 'client_id') != null &&
        (wertIn(f, 'sesskey') ?? '').isNotEmpty,
  ),
  Erlaubt(
    'POST',
    r'^/repository/draftfiles_ajax\.php$',
    'Datei im Entwurfsbereich ersetzen',
    parameter: (q) => q.length == 1 && q['action'] == 'delete',
    formular: (f) =>
        istZahl(wertIn(f, 'itemid')) &&
        (wertIn(f, 'filename') ?? '').isNotEmpty &&
        (wertIn(f, 'sesskey') ?? '').isNotEmpty,
  ),
]);
