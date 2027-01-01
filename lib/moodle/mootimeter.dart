// Tools mootimeter_lesen and mootimeter_seite_setzen for mod_mootimeter (#868).
//
// Reads and configures Mootimeter pages exclusively via the allowlisted AJAX
// services while Moodle's editing mode is active (editing_mode.dart).
// - New pages are always hidden immediately (store_page_details visible=0)
//   and verified on read-back; teacher controls release live in Moodle.
// - Anonymous participation is the default (anonymousmode='1'); once answers
//   exist, Mootimeter silently ignores changes to anonymousmode and marks the
//   checkbox disabled. The tool rejects changes when locked and verifies on
//   read-back.
// - Result release (showonteacherpermission) and answer correction remain off.

import 'dart:convert';

import '../freigabe.dart';
import 'editing_mode.dart';
import 'formular_transport.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'positivliste/mootimeter.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';

part 'mootimeter_client.dart';

typedef _ReadState = ({
  _MootimeterActivity activity,
  List<_PageListEntry> entries,
  _PageState? page,
});

/// Input for one poll/quiz option.
typedef MootimeterOptionInput = ({String text, bool? isCorrect});

String _cleanPlainText(String value, String label) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw MoodleFehler('$label darf nicht leer sein.');
  }
  if (RegExp(r'[<>]').hasMatch(trimmed)) {
    throw MoodleFehler(
      '$label muss reiner Text ohne HTML-Tags (< oder >) sein.',
    );
  }
  return trimmed;
}

Map<String, Object?> _pageToJson(_PageState page) => {
      'seite': page.pageId,
      'nummer': page.pageNumber,
      'modus': page.tool,
      'verborgen': page.hidden,
      'frage': page.question,
      'anonym': page.anonymous,
      'anonym_gesperrt': page.anonymousLocked,
      if (page.visualization != null)
        'darstellung': _idToVisualization[page.visualization] ??
            '${page.visualization}',
      if (page.maxAnswers != null) 'max_antworten': page.maxAnswers,
      if (page.maxInputs != null) 'max_eingaben': page.maxInputs,
      if (page.allowDuplicates != null)
        'doppelte_erlaubt': page.allowDuplicates,
      if (page.tool == 'poll' || page.tool == 'quiz')
        'optionen': [
          for (final opt in page.options)
            {
              'id': opt.id,
              'text': opt.text,
              if (page.tool == 'quiz') 'richtig': opt.isCorrect,
            },
        ],
      'ergebnisse_freigegeben': page.resultsVisible,
      if (page.tool == 'quiz')
        'aufloesung_freigegeben': page.correctionVisible,
      if (page.anonymousLocked)
        'hinweis':
            'Es liegen bereits Antworten vor. Der Anonymmodus ist im Plugin '
            'festgeschrieben; Änderungen an Frage oder Optionen wirken auf '
            'bestehende Antworten.',
    };

/// Reads the pages and settings of a Mootimeter activity (never learner
/// answers or names).
Future<String> readMootimeter(
  MoodleZugang moodle,
  int cmid, {
  int? pageId,
}) async {
  if (pageId != null && pageId < 1) {
    throw MoodleFehler('seite muss eine positive Seitennummer sein.');
  }
  final client = _MootimeterClient(moodle, cmid);
  final activity = await client.activity();
  final data = await client.readPages(activity.course, pageId: pageId);
  return jsonEncode({
    'cmid': cmid,
    'name': activity.settings.name,
    'unterstuetzte_modi': mootimeterAllowedTools.toList(),
    'seiten': [
      for (final entry in data.entries)
        if (data.pages[entry.pageId] case final page?) _pageToJson(page),
    ],
  });
}

/// Creates a new hidden Mootimeter page or updates an existing one in place.
/// The fields a mode does not take, for the tool and the draft check.
void _checkModeFields(
  String mode, {
  required bool options,
  required bool correctness,
  required bool visualization,
  required bool maxAnswers,
  required bool wordcloudInputs,
}) {
  if (mode == 'wordcloud') {
    if (options || visualization || maxAnswers) {
      throw MoodleFehler('optionen, darstellung und max_antworten gelten nicht für den Modus wordcloud.');
    }
    return;
  }
  if (wordcloudInputs) {
    throw MoodleFehler('max_eingaben und doppelte_erlaubt gelten nur für den Modus wordcloud.');
  }
  if (mode == 'poll' && correctness) {
    throw MoodleFehler('richtig an Antwortoptionen gilt nur für den Modus quiz (Live-Quiz).');
  }
}

/// One page of mootimeter.json in a draft (lernsituation_pruefen): what
/// mootimeter_seite_setzen needs for a new page.
void checkMootimeterDraftPage(Map<Object?, Object?> page) {
  final mode = page['modus'];
  if (!mootimeterAllowedTools.contains(mode)) {
    throw MoodleFehler('"modus" muss ${mootimeterAllowedTools.join(', ')} sein.');
  }
  final question = page['frage'];
  _cleanPlainText(question is String ? question : '', 'frage');
  final options = page['optionen'];
  _checkModeFields(
    mode as String,
    options: options != null,
    correctness: options is List && options.any((o) => o is Map && o['richtig'] != null),
    visualization: page['darstellung'] != null,
    maxAnswers: page['max_antworten'] != null,
    wordcloudInputs: page['max_eingaben'] != null || page['doppelte_erlaubt'] != null,
  );
  final visualization = page['darstellung'];
  if (visualization != null && !_visualizationToId.containsKey(visualization)) {
    throw MoodleFehler('"darstellung" muss ${_visualizationToId.keys.join(', ')} sein.');
  }
  if (mode == 'wordcloud') return;
  if (options is! List ||
      options.length < 2 ||
      options.any((o) => o is! Map || o['text'] is! String)) {
    throw MoodleFehler('braucht mindestens 2 "optionen" mit "text".');
  }
  for (final option in options.cast<Map<Object?, Object?>>()) {
    _cleanPlainText(option['text'] as String, 'Option');
  }
  if (mode == 'quiz' && !options.any((o) => (o as Map)['richtig'] == true)) {
    throw MoodleFehler('Ein Live-Quiz braucht mindestens eine richtige Antwort (richtig: true).');
  }
}

Future<String> writeMootimeterPage(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int? pageId,
  String? mode,
  String? question,
  bool? anonymous,
  List<MootimeterOptionInput>? options,
  String? visualization,
  int? maxAnswers,
  int? maxInputs,
  bool? allowDuplicates,
}) async {
  if (pageId != null && pageId < 1) {
    throw MoodleFehler('seite muss eine positive Seitennummer sein.');
  }
  if (pageId == null && mode == null) {
    throw MoodleFehler(
      'Für eine neue Mootimeter-Seite muss modus angegeben werden '
      '(${mootimeterAllowedTools.join(', ')}).',
    );
  }
  if (mode != null && !mootimeterAllowedTools.contains(mode)) {
    throw MoodleFehler(
      'Modus „$mode“ wird nicht unterstützt. Erlaubt: '
      '${mootimeterAllowedTools.join(', ')}.',
    );
  }
  final cleanQuestion =
      question == null ? null : _cleanPlainText(question, 'frage');
  if (pageId == null && cleanQuestion == null) {
    throw MoodleFehler('Eine neue Mootimeter-Seite braucht eine frage.');
  }

  final cleanOptions = options == null
      ? null
      : [
          for (var i = 0; i < options.length; i++)
            (
              text: _cleanPlainText(options[i].text, 'Option ${i + 1}'),
              isCorrect: options[i].isCorrect,
            ),
        ];

  int? visuId;
  if (visualization != null) {
    visuId = _visualizationToId[visualization];
    if (visuId == null) {
      throw MoodleFehler(
        'darstellung „$visualization“ ist ungültig. Erlaubt: '
        '${_visualizationToId.keys.join(', ')}.',
      );
    }
  }
  if (maxAnswers != null && maxAnswers < 0) {
    throw MoodleFehler('max_antworten muss mindestens 0 sein (0 = unbegrenzt).');
  }
  if (maxInputs != null && maxInputs < 0) {
    throw MoodleFehler('max_eingaben muss mindestens 0 sein (0 = unbegrenzt).');
  }

  if (pageId != null &&
      cleanQuestion == null &&
      anonymous == null &&
      cleanOptions == null &&
      visuId == null &&
      maxAnswers == null &&
      maxInputs == null &&
      allowDuplicates == null) {
    throw MoodleFehler(
      'Mindestens eine Änderung (frage, anonym, optionen, darstellung, '
      'max_antworten, max_eingaben oder doppelte_erlaubt) angeben.',
    );
  }

  final client = _MootimeterClient(moodle, cmid);

  Future<_ReadState> readState() async {
    final activity = await client.activity();
    final data = await client.readPages(activity.course, pageId: pageId);
    final existing = pageId == null ? null : data.pages[pageId];
    final effectiveMode = existing?.tool ?? mode!;
    if (!mootimeterAllowedTools.contains(effectiveMode)) {
      throw MoodleFehler(
        'Seite $pageId hat den nicht unterstützten Modus „$effectiveMode“.',
      );
    }
    if (existing != null && mode != null && mode != existing.tool) {
      throw MoodleFehler(
        'Der Modus einer bestehenden Seite ($pageId: ${existing.tool}) lässt '
        'sich nicht auf „$mode“ umstellen.',
      );
    }
    _checkModeFields(
      effectiveMode,
      options: cleanOptions != null,
      correctness: cleanOptions?.any((o) => o.isCorrect != null) ?? false,
      visualization: visuId != null,
      maxAnswers: maxAnswers != null,
      wordcloudInputs: maxInputs != null || allowDuplicates != null,
    );
    if (effectiveMode == 'poll' || effectiveMode == 'quiz') {
      if (pageId == null && (cleanOptions == null || cleanOptions.length < 2)) {
        throw MoodleFehler(
          'Eine neue ${effectiveMode == 'quiz' ? 'Live-Quiz-Seite' : 'Echtzeitbefragung'} '
          'braucht mindestens 2 Antwortoptionen '
          '(Mootimeter legt beim Erstellen 2 leere Optionen an).',
        );
      }
      if (effectiveMode == 'quiz' &&
          cleanOptions != null &&
          !cleanOptions.indexed.any((o) =>
              o.$2.isCorrect ??
              (o.$1 < (existing?.options.length ?? 0) &&
                  existing!.options[o.$1].isCorrect == true))) {
        throw MoodleFehler(
          'Eine Live-Quiz-Seite braucht mindestens eine richtige Antwort '
          '(richtig: true).',
        );
      }
      if (existing != null &&
          cleanOptions != null &&
          cleanOptions.length < existing.options.length) {
        throw MoodleFehler(
          'Antwortoptionen einer bestehenden Seite lassen sich über moocp '
          'nicht entfernen (${existing.options.length} vorhanden, '
          '${cleanOptions.length} angegeben), da dabei Antworten verloren '
          'gehen können.',
        );
      }
    }
    if (existing != null &&
        existing.anonymousLocked &&
        anonymous != null &&
        anonymous != existing.anonymous) {
      throw MoodleFehler(
        'Der Anonymmodus von Seite $pageId lässt sich nicht mehr ändern, '
        'weil bereits Antworten vorliegen (aktuell: '
        '${existing.anonymous ? 'anonym' : 'nicht anonym'}).',
      );
    }
    return (activity: activity, entries: data.entries, page: existing);
  }

  bool expectedAnonymous(_ReadState s) =>
      anonymous ?? s.page?.anonymous ?? true;

  int? expectedVisualization(_ReadState s) => visuId ?? s.page?.visualization;

  int expectedMaxAnswers(_ReadState s) =>
      maxAnswers ?? s.page?.maxAnswers ?? 1;

  int expectedMaxInputs(_ReadState s) => maxInputs ?? s.page?.maxInputs ?? 0;

  bool expectedAllowDuplicates(_ReadState s) =>
      allowDuplicates ?? s.page?.allowDuplicates ?? false;

  // An omitted "richtig" keeps what the existing option at that place has.
  List<MootimeterOptionInput> expectedOptions(_ReadState s) {
    final before = s.page?.options ?? const <_OptionState>[];
    return cleanOptions == null
        ? [for (final opt in before) (text: opt.text, isCorrect: opt.isCorrect)]
        : [
            for (final (i, opt) in cleanOptions.indexed)
              (
                text: opt.text,
                isCorrect: opt.isCorrect ??
                    (i < before.length ? before[i].isCorrect : false),
              ),
          ];
  }

  // Answers hang on the option, so a new text or mark reinterprets them.
  bool reinterpretsAnswers(_ReadState s) {
    final page = s.page;
    if (page == null || !page.anonymousLocked || cleanOptions == null) return false;
    final after = expectedOptions(s);
    return page.options.indexed.any((o) =>
        o.$1 < after.length &&
        (after[o.$1].text != o.$2.text ||
            (page.tool == 'quiz' && (after[o.$1].isCorrect == true) != (o.$2.isCorrect == true))));
  }

  String expectedQuestion(_ReadState s) =>
      cleanQuestion ?? s.page?.question ?? '';

  int? savedPageId = pageId;

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_ReadState>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(
        genannt: name,
        inMoodle: (s) => s.activity.settings.name,
        was: 'Mootimeter cmid $cmid',
      ),
      lesen: readState,
      stand: (s) => {
        'name': s.activity.settings.name,
        'instanz': '${s.activity.instance}',
        'seiten': jsonEncode([
          for (final e in s.entries)
            [e.pageId, e.tool, e.hidden, e.tooltip],
        ]),
        if (s.page case final p?) ...{
          'frage': p.question,
          'anonym': '${p.anonymous}',
          'anonym_gesperrt': '${p.anonymousLocked}',
          'verborgen': '${p.hidden}',
          if (p.visualization != null) 'darstellung': '${p.visualization}',
          if (p.maxAnswers != null) 'max_antworten': '${p.maxAnswers}',
          if (p.maxInputs != null) 'max_eingaben': '${p.maxInputs}',
          if (p.allowDuplicates != null)
            'doppelte_erlaubt': '${p.allowDuplicates}',
          'optionen': jsonEncode([
            for (final o in p.options) [o.id, o.text, o.isCorrect],
          ]),
        },
      },
      zielstand: (s) {
        final effectiveMode = s.page?.tool ?? mode!;
        return {
          'modus': effectiveMode,
          'frage': expectedQuestion(s),
          'anonym': '${expectedAnonymous(s)}',
          if (pageId == null) 'verborgen': 'true',
          if (effectiveMode == 'poll' || effectiveMode == 'quiz') ...{
            if (expectedVisualization(s) case final v?) 'darstellung': '$v',
            'max_antworten': '${expectedMaxAnswers(s)}',
            'optionen': jsonEncode([
              for (final o in expectedOptions(s))
                if (effectiveMode == 'quiz')
                  [o.text, o.isCorrect == true]
                else
                  o.text,
            ]),
          },
          if (effectiveMode == 'wordcloud') ...{
            'max_eingaben': '${expectedMaxInputs(s)}',
            'doppelte_erlaubt': '${expectedAllowDuplicates(s)}',
          },
        };
      },
      anfrage: (s) async {
        final effectiveMode = s.page?.tool ?? mode!;
        final modeLabel = switch (effectiveMode) {
          'poll' => 'Echtzeitbefragung',
          'wordcloud' => 'Wortwolke',
          'quiz' => 'Live-Quiz',
          _ => effectiveMode,
        };
        final anon = expectedAnonymous(s);
        final visu = visualization ??
            (s.page?.visualization != null
                ? _idToVisualization[s.page!.visualization]
                : null);
        return FreigabeAnfrage(
          titel: pageId == null
              ? 'Mootimeter-Seite anlegen?'
              : 'Mootimeter-Seite ändern?',
          testziel: Testziel(kurse: [s.activity.course]),
          punkte: [
            await kursBezeichnung(moodle, s.activity.course),
            'Mootimeter „${s.activity.settings.name}“ (cmid $cmid)',
            if (pageId == null)
              'Neue Seite ($modeLabel): bleibt verborgen; Ergebnisfreigabe '
                  '${effectiveMode == 'quiz' ? 'und Auflösung bleiben' : 'bleibt'} aus.'
            else
              'Seite Nr. ${s.page!.pageNumber} (ID $pageId, $modeLabel)',
            if (s.page?.anonymousLocked == true)
              'Achtung: Es liegen bereits Antworten vor. Änderungen an Frage '
                  'oder Optionen wirken auf bestehende Antworten.',
            if (cleanQuestion != null) 'Frage: $cleanQuestion',
            if (pageId == null || anonymous != null)
              'Teilnahme: ${anon ? 'anonym' : 'NICHT anonym (namentlich)'}',
            if ((effectiveMode == 'poll' || effectiveMode == 'quiz') &&
                visu != null &&
                (pageId == null || visualization != null))
              'Darstellung: ${_visualizationLabels[visu] ?? visu}',
            if ((effectiveMode == 'poll' || effectiveMode == 'quiz') &&
                (pageId == null || maxAnswers != null))
              'Max. Antworten pro Person: '
                  '${expectedMaxAnswers(s) == 0 ? 'unbegrenzt' : expectedMaxAnswers(s)}',
            if (effectiveMode == 'wordcloud' &&
                (pageId == null || maxInputs != null))
              'Max. Eingaben pro Person: '
                  '${expectedMaxInputs(s) == 0 ? 'unbegrenzt' : expectedMaxInputs(s)}',
            if (effectiveMode == 'wordcloud' &&
                (pageId == null || allowDuplicates != null))
              'Mehrfache gleiche Begriffe pro Person: '
                  '${expectedAllowDuplicates(s) ? 'erlaubt' : 'nicht erlaubt'}',
            if (cleanOptions != null)
              'Antwortoptionen (${cleanOptions.length}): '
                  '${expectedOptions(s).map((o) => effectiveMode == 'quiz' && o.isCorrect == true ? '${o.text} [richtig]' : o.text).join(' · ')}',
          ],
          vergleich: const [],
          ab: pageId == null
              ? await fuellenAb(moodle, s.activity.course, [cmid])
              : reinterpretsAnswers(s)
                  ? Bestaetigungen.keine
                  : Bestaetigungen.mittel,
          knopf: pageId == null ? 'Anlegen' : 'Speichern',
          ohneEntscheidung: 'wird nichts geändert',
        );
      },
      aktionen: (s) {
        late final Schreibaktion write;
        Future<T> accepted<T>(Future<T> request) async {
          final value = await request;
          write.teilweise = true;
          return value;
        }

        return [
        write = Schreibaktion(
          pageId == null ? 'Mootimeter-Seite anlegen' : 'Mootimeter-Seite speichern',
          () async => () async {
            await sendWhileEditing(moodle, s.activity.course, () async {
              late int targetPageId;
              List<_OptionState> currentOptions;
              if (pageId == null) {
                targetPageId = await accepted(client.addNewPage(
                  s.activity.instance,
                  mode!,
                ));
                savedPageId = targetPageId;
                // Always hide newly created pages immediately (add_new_page
                // uses the site's default_new_page_visibility).
                await accepted(client.hidePage(targetPageId));
                if (mode == 'poll' || mode == 'quiz') {
                  // Read back the newly created page to obtain the IDs of the
                  // two default empty options created by hook_after_new_page_created.
                  final created = await client.pageDetails((
                    pageId: targetPageId,
                    pageNumber: s.entries.length + 1,
                    tool: mode,
                    hidden: true,
                    tooltip: '',
                  ));
                  currentOptions = created.options;
                } else {
                  currentOptions = const [];
                }
              } else {
                targetPageId = pageId;
                savedPageId = targetPageId;
                currentOptions = s.page!.options;
              }

              // Set anonymousmode BEFORE anything else on new pages (plugin
              // default is off, and it locks after the first answer).
              if (pageId == null || anonymous != null) {
                await accepted(client.storeSetting(
                  targetPageId,
                  'anonymousmode',
                  expectedAnonymous(s) ? '1' : '0',
                ));
              }
              if (cleanQuestion != null) {
                await accepted(client.storeSetting(
                  targetPageId,
                  'question',
                  cleanQuestion,
                ));
              }
              if (visuId != null) {
                await accepted(client.storeVisualization(targetPageId, visuId));
              }
              if (maxAnswers != null) {
                await accepted(client.storeSetting(
                  targetPageId,
                  'maxanswersperuser',
                  '$maxAnswers',
                ));
              }
              if (maxInputs != null) {
                await accepted(client.storeSetting(
                  targetPageId,
                  'maxinputsperuser',
                  '$maxInputs',
                ));
              }
              if (allowDuplicates != null) {
                await accepted(client.storeSetting(
                  targetPageId,
                  'allowduplicateanswers',
                  allowDuplicates ? '1' : '0',
                ));
              }
              if (cleanOptions != null) {
                final effectiveMode = s.page?.tool ?? mode!;
                final options = expectedOptions(s);
                final optionIds = [for (final o in currentOptions) o.id];
                while (optionIds.length < cleanOptions.length) {
                  optionIds.add(await accepted(client.newAnswerOption(targetPageId)));
                }
                for (var i = 0; i < cleanOptions.length; i++) {
                  await accepted(client.storeOptionText(
                    targetPageId,
                    optionIds[i],
                    cleanOptions[i].text,
                  ));
                  if (effectiveMode == 'quiz') {
                    await accepted(client.storeOptionCorrect(
                      targetPageId,
                      optionIds[i],
                      options[i].isCorrect == true,
                    ));
                  }
                }
              }
            });
          },
        ),
        ];
      },
      pruefen: (s) async {
        final id = savedPageId;
        if (id == null) {
          return const Rueckprobe(abweichungen: ['Seitennummer fehlt']);
        }
        final after = await client.readPages(s.activity.course, pageId: id);
        final actual = after.pages[id];
        if (actual == null) {
          return const Rueckprobe(
            abweichungen: ['Seite fehlt nach dem Speichern'],
          );
        }
        final diffs = <String>[];
        if (pageId == null && !actual.hidden) {
          diffs.add('Neue Seite ist nicht verborgen');
        }
        // New pages stay unpublished; on existing ones the teacher decides.
        if (actual.resultsVisible != (s.page?.resultsVisible ?? false)) {
          diffs.add('Ergebnisfreigabe weicht ab');
        }
        if (actual.tool == 'quiz' &&
            actual.correctionVisible != (s.page?.correctionVisible ?? false)) {
          diffs.add('Auflösung weicht ab');
        }
        if (actual.question != expectedQuestion(s)) {
          diffs.add('Frage weicht ab');
        }
        if (actual.anonymous != expectedAnonymous(s)) {
          diffs.add(
            actual.anonymousLocked
                ? 'Anonymmodus weicht ab (bereits durch Antworten gesperrt)'
                : 'Anonymmodus weicht ab',
          );
        }
        final expVisu = expectedVisualization(s);
        if (expVisu != null && actual.visualization != expVisu) {
          diffs.add('Darstellung weicht ab');
        }
        if (maxAnswers != null && actual.maxAnswers != maxAnswers) {
          diffs.add('max_antworten weicht ab');
        }
        if (maxInputs != null && actual.maxInputs != maxInputs) {
          diffs.add('max_eingaben weicht ab');
        }
        if (allowDuplicates != null &&
            actual.allowDuplicates != allowDuplicates) {
          diffs.add('doppelte_erlaubt weicht ab');
        }
        if (cleanOptions != null) {
          if (actual.options.length != cleanOptions.length) {
            diffs.add(
              'Anzahl Antwortoptionen weicht ab '
              '(${actual.options.length} statt ${cleanOptions.length})',
            );
          } else {
            for (var i = 0; i < cleanOptions.length; i++) {
              if (actual.options[i].text != cleanOptions[i].text) {
                diffs.add('Option ${i + 1}: Text weicht ab');
              }
              if (actual.tool == 'quiz' &&
                  actual.options[i].isCorrect !=
                      (expectedOptions(s)[i].isCorrect == true)) {
                diffs.add('Option ${i + 1}: Richtig-Markierung weicht ab');
              }
            }
          }
        }
        return Rueckprobe(abweichungen: diffs);
      },
      meldung: (s, ok) => ok
          ? 'Mootimeter-Seite $savedPageId in „${s.activity.settings.name}“ '
              '${pageId == null ? 'verborgen angelegt' : 'gespeichert'}.'
          : 'Mootimeter-Seite $savedPageId in „${s.activity.settings.name}“ '
              'weicht vom Auftrag ab.',
    ),
  );
  return result.text;
}
