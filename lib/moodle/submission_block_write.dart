// Writes the submission block (E51) into the description of an assignment:
// inserts it or replaces it by the current version. The AI names only the
// assignment; it neither sees nor sends the script.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../codewarnung.dart';
import '../freigabe.dart';
import 'codeausnahme.dart';
import 'elemente.dart';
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

  final String text;
  switch (action) {
    case SubmissionBlockAction.insert:
      _requireOneElement(old, read.ordner);
      text = insertSubmissionBlock(old);
    case SubmissionBlockAction.replace:
      text = replaceSubmissionBlock(old);
  }
  final settings = submissionBlockSettings(form);
  final refusals = [
    ...settings.refusals,
    // Whoever inserts must know them. For a block that is already there they were
    // checked when it was inserted.
    if (action == SubmissionBlockAction.insert)
      for (final f in settings.frozen)
        '$f; Moodle hat die Einstellung festgeschrieben, weil es schon Abgaben oder Bewertungen gibt',
  ];
  if (refusals.isNotEmpty) {
    throw MoodleFehler('Der Abgabebaustein passt nicht zu den Einstellungen dieser Aufgabe, und moocp kann sie nicht '
        'setzen:\n${refusals.map((r) => '  - $r.').join('\n')}\n'
        'Nichts geändert. Der Weg von Hand bleibt: den Stand als Datei oder als Text abgeben.');
  }
  final frozenHint = settings.frozen.isEmpty
      ? ''
      : '\nNicht nachprüfbar, weil Moodle sie nach den ersten Abgaben oder Bewertungen festschreibt:\n'
          '${settings.frozen.map((f) => '  - $f.').join('\n')}';
  if (text == old && settings.changes.isEmpty) {
    return 'Der Abgabebaustein ist schon in der aktuellen Fassung $currentSubmissionBlockVersion; nichts geschrieben.'
        '$frozenHint';
  }

  // The fixed reason below may carry the delivered block and nothing else.
  final findings = codeImTextBefunde({_field: text}, alt: {_field: old}, modul: 'assign');
  if (findings.any((b) => b.regel != CodeRegel.submissionBlock) || unchangedSubmissionBlock(text) == null) {
    throw MoodleFehler('Der Abgabebaustein lässt sich in diese Beschreibung nicht eindeutig einsetzen. Nichts geändert.');
  }
  await File(p.join(read.ordner, '$_field.html')).writeAsString(text, encoding: utf8);

  final (report, verified) = await Codeausnahme.mit(
    'moocp setzt seinen eigenen Abgabebaustein ein (Fassung $currentSubmissionBlockVersion), damit Lernende den Stand '
        'des Elements in das Abgabefeld dieser Aufgabe übernehmen können.',
    submissionBlockTool,
    freigaben,
    (_) => aendernMitErgebnis(
      moodle,
      freigaben,
      ordner: read.ordner,
      arbeitsordner: own,
      einstellungen: settings.changes,
    ),
  );
  if (verified) {
    return '$report\nAbgabebaustein Fassung $currentSubmissionBlockVersion steht in der gespeicherten Beschreibung.$frozenHint';
  }
  return '$report\n${await _storedState(moodle, cmid, own)}$frozenHint';
}

/// Exactly one element of the description may hand in; otherwise the block
/// would have nobody to talk to, or the order of loading would decide.
void _requireOneElement(String html, String folder) {
  final files = [
    for (final r in elementRahmen(html))
      if (r.abgeschottet && _usesChannel(File(lokaleDatei(p.join(folder, 'dateien'), r.datei)))) r.datei,
  ];
  if (files.length == 1) return;
  throw MoodleFehler(files.isEmpty
      ? 'In der Beschreibung steht kein Element, das seinen Stand an den Abgabebaustein gibt (Skill moodle: '
          'references/elemente.md, „Abgeben in der Aufgabe“). Nichts geändert.'
      : 'In der Beschreibung stehen ${files.length} Elemente, die abgeben (${files.join(', ')}); erlaubt ist eins je '
          'Aufgabe. Nichts geändert.');
}

bool _usesChannel(File file) =>
    file.existsSync() && usesSubmissionChannel(utf8.decode(file.readAsBytesSync(), allowMalformed: true));

/// What the read-back found when it did not confirm the change.
Future<String> _storedState(MoodleZugang moodle, int cmid, String folder) async {
  final stored = await formularLesen(moodle, Formularziel.aktivitaet(cmid), folder);
  final html = felderIn(stored.ordner)[_field] ?? '';
  final version = unchangedSubmissionBlock(html)?.version;
  return version == currentSubmissionBlockVersion
      ? 'Der Abgabebaustein Fassung $version steht unverändert in der Beschreibung; die Abweichung liegt woanders.'
      : 'Der Abgabebaustein steht jetzt nicht in der aktuellen Fassung in der Beschreibung. Wurde gespeichert, entfernt '
          'oder verändert diese Instanz Skripte im Text: Dann geht das Abgeben aus dem Element hier nicht, und es bleibt '
          'der Weg von Hand. Sag das der Lehrkraft.';
}
