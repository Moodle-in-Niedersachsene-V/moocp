// Shared Moodle session editing-mode helper for tools that only see settings
// while $USER->editing is active (e.g. course blocks, mod_mootimeter).
//
// Because $USER->editing belongs to the entire Moodle session, all callers
// serialize on the same lock, switch editing on for one step, and switch it
// off again afterwards if it was off before.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';

/// Session-wide lock shared by every caller that toggles $USER->editing.
const editingModeLock = 'moodle-bearbeitungsmodus';

String _courseAddress(int course, [String more = '']) =>
    '/course/view.php?id=$course$more';

Future<({bool editing, dom.Document document})> _readCoursePage(
  MoodleZugang moodle,
  int course,
) async {
  final response = await moodle.lesen(_courseAddress(course));
  final document = html_parser.parse(response.text);
  final classes = document.body?.classes ?? <String>{};
  final courseId = classes
      .map((c) => c.startsWith('course-') ? int.tryParse(c.substring(7)) : null)
      .nonNulls
      .firstOrNull;
  if (courseId != course) {
    throw MoodleFehler(
      'Kurs $course ist nicht zu lesen (HTTP ${response.status}). Kurs-ID prüfen (meine_kurse).',
    );
  }
  return (editing: classes.contains('editing'), document: document);
}

/// Runs [step] with Moodle's editing mode enabled in [course] and restores it
/// afterwards if it was off. Never wrap an approval dialog in this helper
/// (the teacher may take long and the session may renew meanwhile) and never
/// nest calls (the lock is not reentrant).
Future<T> whileEditing<T>(
  MoodleZugang moodle,
  int course,
  Future<T> Function(dom.Document document) step,
) =>
    ordnerSperre(editingModeLock, () async {
      var page = await _readCoursePage(moodle, course);
      if (page.editing) return step(page.document);
      Future<void> edit(int on) async => moodle.aufrufen(
        _courseAddress(course, '&edit=$on&sesskey=${await moodle.sesskey()}'),
      );
      await edit(1);
      try {
        page = await _readCoursePage(moodle, course);
        if (!page.editing) {
          throw MoodleFehler(
            'Der Bearbeitungsmodus lässt sich in Kurs $course nicht einschalten. '
            'Darf dieses Konto den Kurs bearbeiten?',
          );
        }
        return await step(page.document);
      } finally {
        try {
          await edit(0);
        } on MoodleFehler {
          // Only the display preference of the app's session stays on; the
          // result or error of the step matters more.
        }
      }
    });

/// Runs one write [send] with editing mode enabled. If editing mode cannot be
/// switched on, nothing was sent yet, so there is no unclear outcome (E37).
Future<void> sendWhileEditing(
  MoodleZugang moodle,
  int course,
  Future<void> Function() send,
) async {
  var sending = false;
  try {
    await whileEditing(moodle, course, (_) {
      sending = true;
      return send();
    });
  } on SitzungAbgelaufen {
    rethrow;
  } on SsoSitzungAbgelaufen {
    rethrow;
  } on SchutzPruefung {
    rethrow;
  } on MoodleFehler catch (e) {
    if (sending) rethrow;
    throw FormularAbgelehnt(e.meldung);
  }
}
