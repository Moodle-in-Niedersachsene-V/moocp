// Shared handling of the Moodle forms of course badges (#585, #588).

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'formular_schreiben.dart';
import 'moodle_zugang.dart';

/// The form of the page that carries the class marker [marker].
dom.Element? badgeFormWith(String html, String marker) => html_parser
    .parse(html)
    .querySelectorAll('form')
    .where((f) => f.querySelector('input[name="$marker"]') != null)
    .firstOrNull;

/// A Moodle form answered without redirect: throws [FormularAbgelehnt] only if
/// the form came back with a field error (or a filter refused it), which proves
/// nothing was saved (E37, as in `absenden`). Only errors of fields the caller
/// set are quoted.
Never refusedBadgeForm(Antwort response, String marker, String what, Set<String> fields) {
  final form = response.status == 200 ? badgeFormWith(response.text, marker) : null;
  final rows = [
    for (final row in form?.querySelectorAll('.fitem.has-danger') ?? const <dom.Element>[])
      (
        name: row.id.replaceFirst(RegExp(r'^f(item|group)_id_'), ''),
        text: row.querySelector('.invalid-feedback[id^="id_error_"]')?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '',
      ),
  ].where((r) => r.text.isNotEmpty).toList();
  if (response.status != 403 && rows.isEmpty) {
    throw MoodleFehler('Moodle antwortete beim Speichern ($what) mit HTTP ${response.status}. Der Schreibausgang ist unklar.');
  }
  final errors = <String>{};
  var other = false;
  for (final row in rows) {
    if (fields.contains(row.name)) {
      errors.add('${row.name}: ${row.text}');
    } else {
      other = true;
    }
  }
  throw FormularAbgelehnt([
    'Moodle hat $what nicht angenommen (HTTP ${response.status}).',
    ...errors,
    if (other) 'Fehler in weiteren Feldern, etwa den Angaben der Instanz.',
  ].join(' '));
}

/// A date given as `JJJJ-MM-TT`.
DateTime badgeDate(Object? raw, String what) {
  final text = '${raw ?? ''}'.trim();
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  if (m != null) {
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    if (isoDate(d) == text) return d;
  }
  throw MoodleFehler('$what: ein Datum in der Form JJJJ-MM-TT angeben.');
}

/// [d] as `JJJJ-MM-TT`.
String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
