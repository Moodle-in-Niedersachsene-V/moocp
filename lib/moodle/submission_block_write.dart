// Writes the submission block (E52) into the description of an assignment:
// inserts it or replaces it by the current version. The AI names only the
// assignment; it neither sees nor sends the script.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../codewarnung.dart';
import '../freigabe.dart';
import 'codeausnahme.dart';
import 'elemente.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'submission_block.dart';
import 'submission_block_script.dart';

/// The names of the tools, also in the code warning.
const String submissionBlockTool = 'abgabebaustein_setzen';
const String courseSubmissionBlockTool = 'abgabebausteine_im_kurs_tauschen';

enum SubmissionBlockAction { insert, replace }

/// The field of the description; Moodle shows it on the assignment page and
/// above the edit form.
const String _field = 'introeditor';

/// Why the code warning asks; it may carry the delivered block and nothing else
/// ([_onlyTheDeliveredBlock]).
const String _reason = 'moocp setzt seinen eigenen Abgabebaustein ein (Version $currentSubmissionBlockVersion), damit '
    'Lernende den Stand des Elements in das Abgabefeld der genannten Aufgabe übernehmen können.';

/// Throws [MoodleFehler] if writing [text] instead of [old] would bring in code
/// besides the delivered block.
void _onlyTheDeliveredBlock(String old, String text) {
  final findings = codeImTextBefunde({_field: text}, alt: {_field: old}, modul: 'assign');
  if (findings.any((b) => b.regel != CodeRegel.submissionBlock) || unchangedSubmissionBlock(text) == null) {
    throw MoodleFehler('Der Abgabebaustein lässt sich in diese Beschreibung nicht eindeutig einsetzen. Nichts geändert.');
  }
}

/// Reads the description of the assignment [cmid] fresh, inserts or replaces the
/// block and writes it back through the edit form, with the settings the block
/// needs. The teacher decides in the code warning (E43) on every level and then
/// in the usual approval (E20). The answer says whether the block stands in the
/// stored description.
///
/// Reads into a folder of its own, so that changes the AI has not written back
/// yet neither get lost nor slip in here.
Future<String> setSubmissionBlock(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  required SubmissionBlockAction action,
  required String arbeitsordner,
}) async {
  final own = p.join(arbeitsordner, '.abgabebaustein');
  final read = await formularLesen(moodle, Formularziel.aktivitaet(cmid), own);
  nameBestaetigen(name, read.name ?? '', 'die Aktivität $cmid');
  if (read.modul != 'assign') {
    throw MoodleFehler('„${read.name}“ ist keine Aufgabe; der Abgabebaustein steht nur in Aufgaben. Nichts geändert.');
  }
  final old = felderIn(read.ordner)[_field];
  final form = gespeichertesFormular(p.join(read.ordner, '.stand'));
  if (old == null || form == null) {
    throw MoodleFehler('Das Formular der Aufgabe hat kein Beschreibungsfeld. Nichts geändert.');
  }

  final text = switch (action) {
    SubmissionBlockAction.insert => insertSubmissionBlock(old),
    SubmissionBlockAction.replace => replaceSubmissionBlock(old),
  };
  final settings = submissionBlockSettings(form);
  final refusals = [
    ...settings.refusals,
    ?submissionElementRefusal(old, (file) => _readElement(read.ordner, file)),
  ];
  if (refusals.isNotEmpty) {
    throw MoodleFehler('Der Abgabebaustein passt so nicht zu dieser Aufgabe:\n'
        '${refusals.map((r) => '  - $r.').join('\n')}\n'
        'Nichts geändert. Der Weg von Hand bleibt: den Stand als Datei oder als Text abgeben.');
  }
  // Read before anything is written, so that a failure here hides no result.
  final page = (await moodle.lesen(Formularziel.aktivitaet(cmid).adresse)).text;
  final note = [
    if (handsInAsTeam(formularFelder(form))) teamSubmissionNote,
    ?submissionBlockInstanceNote(currentSubmissionBlockVersion, instanceOfEditPage(page)),
  ].map((n) => '\n$n').join();
  if (text == old && settings.changes.isEmpty) {
    return 'Der Abgabebaustein ist schon in der aktuellen Version $currentSubmissionBlockVersion; nichts geschrieben.$note';
  }

  _onlyTheDeliveredBlock(old, text);
  await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);

  final outcome = await Codeausnahme.mit(
    _reason,
    submissionBlockTool,
    freigaben,
    (_) => aendernMitAusgang(
      moodle,
      freigaben,
      ordner: read.ordner,
      arbeitsordner: own,
      einstellungen: settings.changes,
    ),
  );
  // Refused, expired, stopped or without a clear answer: The report says so, and
  // the stored description tells nothing about the block.
  if (!outcome.executed) return outcome.text;
  if (!outcome.verified) return '${outcome.text}\n${await _storedState(moodle, cmid, own)}';
  return '${outcome.text}\nAbgabebaustein Version $currentSubmissionBlockVersion steht in der gespeicherten Beschreibung. '
      'Geprüft ist nur der gespeicherte Text, nicht die Anzeige: Manche Instanzen entfernen Skripte erst dort. Bitte die '
      'Lehrkraft, die Aufgabe einmal als Testlernende oder Testlernender zu öffnen und aus dem Element abzugeben.$note';
}

/// Checks every assignment of the course [kurs] that carries a submission block
/// and replaces the outdated ones with ONE code warning and ONE approval that
/// name each of them. Each assignment has its own form read, settings check and
/// read-back; a failure in one is reported and does not touch the others.
///
/// Only an unchanged older version is replaced. A changed block or several may
/// be somebody's work: those are reported and replaced one at a time
/// ([setSubmissionBlock]).
Future<String> replaceSubmissionBlocksInCourse(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required String arbeitsordner,
}) async {
  final own = p.join(arbeitsordner, '.abgabebaustein');
  final course = await kursLesen(moodle, kurs);
  final assignments = [
    for (final a in course.nachCmid.values)
      if (a.modul == 'assign') a,
  ];
  final report = <String>[];
  final notes = <String>{};
  final names = <String, String>{};
  final settingsByFolder = <String, Map<String, Object?>>{};
  var withBlock = 0;
  for (final a in assignments) {
    final head = '„${a.name}“ (cmid ${a.cmid})';
    try {
      final read = await formularLesen(moodle, Formularziel.aktivitaet(a.cmid), own);
      final html = felderIn(read.ordner)[_field] ?? '';
      if (!carriesSubmissionBlock(html)) continue;
      withBlock++;
      final form = gespeichertesFormular(p.join(read.ordner, '.stand'));
      if (form == null) throw MoodleFehler('Das Formular der Aufgabe fehlt.');
      final fields = formularFelder(form);
      final unchanged = unchangedSubmissionBlock(html);
      final outdated = unchanged != null && unchanged.version < currentSubmissionBlockVersion;
      final settings = submissionBlockSettings(form);
      final findings = [
        // What the replacement sets along is no obstacle for an outdated block.
        ...outdated ? settings.refusals : unmetSubmissionBlockSettings(form, fields),
        ?submissionElementRefusal(html, (file) => _readElement(read.ordner, file)),
      ];
      final state = unchanged == null
          ? 'Version ${markedBlockVersions(html).join(' und ')}, verändert oder mehrfach: wird nicht angefasst, einzeln '
              'mit $submissionBlockTool (tauschen)'
          : outdated
              ? 'Version ${unchanged.version}, unverändert, veraltet'
                  '${findings.isEmpty ? ': wird getauscht' : ': wird nicht getauscht'}'
              : 'Version ${unchanged.version}, unverändert, aktuell';
      report.add([
        '$head: $state.',
        findings.isEmpty ? '  Einstellungen und Element passen.' : '  Passt nicht: ${findings.join('; ')}.',
        if (handsInAsTeam(fields)) '  $teamSubmissionNote',
      ].join('\n'));
      if (unchanged == null) continue;
      final page = (await moodle.lesen(Formularziel.aktivitaet(a.cmid).adresse)).text;
      final replace = outdated && findings.isEmpty;
      final note = submissionBlockInstanceNote(
          replace ? currentSubmissionBlockVersion : unchanged.version, instanceOfEditPage(page));
      if (note != null) notes.add(note);
      if (replace) {
        final text = replaceSubmissionBlock(html);
        _onlyTheDeliveredBlock(html, text);
        await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);
        names[read.ordner] = 'Aufgabe „${a.name}“';
        settingsByFolder[read.ordner] = settings.changes;
      }
    } on MoodleFehler catch (x) {
      report.add('$head: nicht geprüft – ${x.meldung}');
    }
  }

  var written = 'Nichts zu tauschen, nichts geschrieben.';
  if (names.isNotEmpty) {
    try {
      written = await Codeausnahme.mit(
        _reason,
        courseSubmissionBlockTool,
        freigaben,
        (_) => aendernMehrere(
          moodle,
          freigaben,
          ordner: [...names.keys],
          arbeitsordner: own,
          course: names,
          einstellungen: settingsByFolder,
          titel: names.length == 1 ? '1 Abgabebaustein tauschen?' : '${names.length} Abgabebausteine tauschen?',
        ),
      );
    } on MoodleFehler catch (x) {
      // Refused or expired code warning among others: The report still counts.
      written = x.meldung;
    }
  }
  return [
    'Kurs $kurs: ${assignments.length} Aufgaben, davon $withBlock mit Abgabebaustein '
        '(aktuell ist Version $currentSubmissionBlockVersion).',
    ...report,
    ...notes,
    written,
  ].join('\n\n');
}

/// [answer] of a tool about the assignment whose description and element files
/// lie in [folder], with the note of a missing block where it applies.
String withMissingBlockNote(String answer, String folder) {
  final description = File(p.join(folder, '$_field.html'));
  if (!description.existsSync()) return answer;
  final note = missingSubmissionBlockNote(
      utf8.decode(description.readAsBytesSync(), allowMalformed: true), (file) => _readElement(folder, file));
  return note == null ? answer : '$answer\n$note';
}

/// Whether the folder [folder], read from Moodle, is that of an assignment.
bool isAssignmentFolder(String folder) {
  final form = gespeichertesFormular(p.join(folder, '.stand'));
  return form != null && wertIn(formularFelder(form), 'modulename') == 'assign';
}

/// The text of the element [file] in the read [folder]; null if it is not there.
String? _readElement(String folder, String file) {
  final f = File(lokaleDatei(p.join(folder, 'dateien'), file));
  return f.existsSync() ? utf8.decode(f.readAsBytesSync(), allowMalformed: true) : null;
}

/// What the read-back found when it did not confirm the change.
Future<String> _storedState(MoodleZugang moodle, int cmid, String folder) async {
  final stored = await formularLesen(moodle, Formularziel.aktivitaet(cmid), folder);
  final html = felderIn(stored.ordner)[_field] ?? '';
  final version = unchangedSubmissionBlock(html)?.version;
  return version == currentSubmissionBlockVersion
      ? 'Der Abgabebaustein Version $version steht unverändert in der Beschreibung; die Abweichung liegt woanders.'
      : 'Der Abgabebaustein steht jetzt nicht in der aktuellen Version in der Beschreibung. Wurde gespeichert, entfernt '
          'oder verändert diese Instanz Skripte im Text: Dann geht das Abgeben aus dem Element hier nicht, und es bleibt '
          'der Weg von Hand. Sag das der Lehrkraft.';
}
