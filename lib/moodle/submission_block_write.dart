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
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'submission_block.dart';
import 'submission_block_script.dart';

/// The name of the tool, also in the code warning.
const String submissionBlockTool = 'abgabebaustein_setzen';

enum SubmissionBlockAction { insert, replace }

/// The field of the description; Moodle shows it on the assignment page and
/// above the edit form.
const String _field = 'introeditor';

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

  // The fixed reason below may carry the delivered block and nothing else.
  final findings = codeImTextBefunde({_field: text}, alt: {_field: old}, modul: 'assign');
  if (findings.any((b) => b.regel != CodeRegel.submissionBlock) || unchangedSubmissionBlock(text) == null) {
    throw MoodleFehler('Der Abgabebaustein lässt sich in diese Beschreibung nicht eindeutig einsetzen. Nichts geändert.');
  }
  await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);

  final outcome = await Codeausnahme.mit(
    'moocp setzt seinen eigenen Abgabebaustein ein (Version $currentSubmissionBlockVersion), damit Lernende den Stand '
        'des Elements in das Abgabefeld dieser Aufgabe übernehmen können.',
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
