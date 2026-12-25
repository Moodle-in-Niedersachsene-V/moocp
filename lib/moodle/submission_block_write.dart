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
import 'ordner_aendern.dart';
import 'kurs.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'submission_block.dart';
import 'submission_block_script.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

/// The names of the tools, also in the code warning.
const String submissionBlockTool = 'abgabebaustein_setzen';
const String courseSubmissionBlockTool = 'abgabebausteine_im_kurs_tauschen';

enum SubmissionBlockAction { insert, replace }

/// The field of the description; Moodle shows it on the assignment page and
/// above the edit form.
const String _field = 'introeditor';

/// An assignment and its element, as the code warning names them.
typedef _Target = ({String assignment, String element});

/// Why the code warning asks, in the words of the teacher; it may carry the
/// delivered block and nothing else ([_onlyTheDeliveredBlock]). [replaces]: a
/// block is there already and gives way to the current one.
String _reason(List<_Target> targets, {required bool replaces}) {
  final one = targets.length == 1;
  final does = replaces
      ? 'Dafür ersetzt moocp seinen Abgabebaustein in ${one ? 'der Beschreibung' : 'den Beschreibungen'} durch die '
          'aktuelle Version $currentSubmissionBlockVersion.'
      : 'Dafür baut moocp seinen Abgabebaustein (Version $currentSubmissionBlockVersion) in '
          '${one ? 'die Beschreibung' : 'die Beschreibungen'} ein.';
  if (targets case [final only]) {
    return 'Das Element „${only.element}“ in der Aufgabe „${only.assignment}“ soll seinen Stand als Abgabe speichern '
        'können. $does';
  }
  return [
    'In diesen Aufgaben sollen die Elemente ihren Stand als Abgabe speichern können:',
    for (final t in targets) '- „${t.element}“ in der Aufgabe „${t.assignment}“',
    does,
  ].join('\n');
}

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
  final note = [
    if (handsInAsTeam(formularFelder(form))) teamSubmissionNote,
    ?submissionBlockInstanceNote(currentSubmissionBlockVersion, instanceOfEditPage(read.seite)),
  ].map((n) => '\n$n').join();
  if (text == old && settings.changes.isEmpty) {
    return 'Der Abgabebaustein ist schon in der aktuellen Version $currentSubmissionBlockVersion; nichts geschrieben.$note';
  }

  _onlyTheDeliveredBlock(old, text);
  await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);

  final outcome = await Codeausnahme.mit(
    _reason([
      (assignment: shownName(read.name ?? ''), element: submissionElementName(old, (file) => _readElement(read.ordner, file))),
    ], replaces: action == SubmissionBlockAction.replace),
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
  final targets = <String, _Target>{};
  final codeNotes = <String, String>{};
  final settingsByFolder = <String, Map<String, Object?>>{};
  var withBlock = 0;
  var stopped = false;
  for (final a in assignments) {
    final head = '„${a.name}“ (cmid ${a.cmid})';
    if (stopped) {
      report.add('$head: nicht geprüft.');
      continue;
    }
    try {
      final read = await formularLesen(moodle, Formularziel.aktivitaet(a.cmid), own);
      final html = felderIn(read.ordner)[_field] ?? '';
      if (!carriesSubmissionBlock(html)) continue;
      withBlock++;
      final form = gespeichertesFormular(p.join(read.ordner, '.stand'));
      if (form == null) throw MoodleFehler('Das Formular der Aufgabe fehlt.');
      final fields = formularFelder(form);
      final unchanged = unchangedSubmissionBlock(html);
      final newer = newerBlockVersion(html);
      final outdated = unchanged != null && unchanged.version < currentSubmissionBlockVersion;
      final settings = submissionBlockSettings(form);
      final findings = [
        // What the replacement sets along is no obstacle for an outdated block.
        ...outdated ? settings.refusals : unmetSubmissionBlockSettings(form, fields),
        ?submissionElementRefusal(html, (file) => _readElement(read.ordner, file)),
      ];
      final replace = outdated && findings.isEmpty;
      final state = newer != null
          ? 'Version $newer, neuer als diese moocp-Version: wird nicht angefasst, moocp aktualisieren'
          : unchanged == null
              ? 'Version ${markedBlockVersions(html).join(' und ')}, verändert oder mehrfach: wird nicht angefasst, '
                  'einzeln mit $submissionBlockTool (tauschen)'
              : outdated
                  ? 'Version ${unchanged.version}, unverändert, veraltet: ${replace ? 'wird' : 'wird nicht'} getauscht'
                  : 'Version ${unchanged.version}, unverändert, aktuell';
      final set = replace ? settings.planned.join(', ') : '';
      if (unchanged != null) {
        final note = submissionBlockInstanceNote(
            replace ? currentSubmissionBlockVersion : unchanged.version, instanceOfEditPage(read.seite));
        if (note != null) notes.add(note);
      }
      if (replace) {
        final text = replaceSubmissionBlock(html);
        _onlyTheDeliveredBlock(html, text);
        await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);
        names[read.ordner] = 'Aufgabe „${a.name}“';
        targets[read.ordner] = (
          assignment: shownName(a.name),
          element: submissionElementName(html, (file) => _readElement(read.ordner, file)),
        );
        if (set.isNotEmpty) codeNotes[read.ordner] = ' (wird mitgesetzt: $set)';
        settingsByFolder[read.ordner] = settings.changes;
      }
      report.add([
        '$head: $state.',
        if (findings.isNotEmpty) '  Passt nicht: ${findings.join('; ')}.'
        else if (set.isNotEmpty) '  Element passt. Wird mitgesetzt: $set.'
        else '  Einstellungen und Element passen.',
        if (handsInAsTeam(fields)) '  $teamSubmissionNote',
      ].join('\n'));
    } on MoodleFehler catch (x) {
      report.add('$head: nicht geprüft – ${x.meldung}');
      stopped = endsTheBatch(x);
    } on FileSystemException catch (x) {
      report.add('$head: nicht geprüft – ${x.message}');
    }
  }

  var written = stopped ? 'Abgebrochen, nichts geschrieben.' : 'Nichts zu tauschen, nichts geschrieben.';
  if (!stopped && names.isNotEmpty) {
    try {
      written = await Codeausnahme.mit(
        _reason([...targets.values], replaces: true),
        courseSubmissionBlockTool,
        freigaben,
        (_) => aendernMehrere(
          moodle,
          freigaben,
          ordner: [...names.keys],
          arbeitsordner: own,
          course: (
            id: kurs,
            names: names,
            codeNotes: codeNotes,
            title: (n) => n == 1 ? '1 Abgabebaustein tauschen?' : '$n Abgabebausteine tauschen?',
            reason: (folders) => _reason([for (final f in folders) targets[f]!], replaces: true),
          ),
          einstellungen: settingsByFolder,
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
/// lie in [folder], with the note of a missing block where it applies; [label]
/// names the assignment where an answer is about several. Never throws: the
/// answer may report a write that is done.
String withMissingBlockNote(String answer, String folder, {String? label}) {
  try {
    final description = File(p.join(folder, '$_field.html'));
    if (!description.existsSync()) return answer;
    final note = missingSubmissionBlockNote(
        utf8.decode(description.readAsBytesSync(), allowMalformed: true), (file) => _readElement(folder, file));
    if (note == null) return answer;
    return '$answer\n${label == null ? '' : '$label: '}$note';
  } on MoodleFehler {
    return answer;
  } on FileSystemException {
    return answer;
  }
}

/// Whether the folder [folder], read from Moodle, is that of an assignment.
bool isAssignmentFolder(String folder) {
  try {
    final form = gespeichertesFormular(p.join(folder, '.stand'));
    return form != null && wertIn(formularFelder(form), 'modulename') == 'assign';
  } on FileSystemException {
    return false;
  }
}

/// The text of the element [file] in the read [folder]; null if it is not there.
String? _readElement(String folder, String file) {
  final String path;
  try {
    path = lokaleDatei(p.join(folder, 'dateien'), file);
  } on MoodleFehler {
    // A name that no local file may carry: nothing was read under it.
    return null;
  }
  final f = File(path);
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
