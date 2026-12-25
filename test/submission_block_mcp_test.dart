// abgabebaustein_setzen over MCP against the Moodle double (E52): what the
// teacher is asked, what reaches Moodle, what the AI is told. The edit form of
// the assignment is constructed, see hilfen/assign_pages.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/submission_block.dart';
import 'package:moocp/moodle/submission_block_script.dart';

import 'hilfen/assign_pages.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _older = '<script>/* moocp:abgabebaustein:0:anfang */ alt(); /* moocp:abgabebaustein:ende */</script>';

class _AssignDouble extends MoodleDoppel {
  _AssignDouble() {
    seiten['/course/modedit.php'] = (q) {
      final cmid = int.tryParse(q['update'] ?? '') ?? assignCmid;
      final shown = assignments[cmid]!;
      final fields = shown.fields(_forEditor);
      return '<form class="mform" method="post" action="$basis/course/modedit.php">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
          '<input type="hidden" name="update" value="$cmid">'
          '${module == 'assign' ? fields : fields.replaceFirst('value="assign"', 'value="page"')}'
          '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>$assignEditCfg$assignDocsLink';
    };
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, sent) {
        final cmid = int.parse(sent['update']!.last);
        final saved = assignments[cmid]!..store(sent);
        saved.intro = saved.intro.replaceAll(_drafts, '@@PLUGINFILE@@/');
        if (stripsScripts.contains(cmid)) saved.intro = saved.intro.replaceAll(RegExp(r'<script>[\s\S]*?</script>'), '');
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );
  }

  final assignments = {assignCmid: AssignSettings()};
  AssignSettings get settings => assignments[assignCmid]!;
  final files = {elementFile: channelElement()};
  String module = 'assign';

  /// Assignments whose saved text loses its scripts.
  final stripsScripts = <int>{};

  String get _drafts => '$basis/draftfile.php/5/user/draft/777/';
  String _forEditor(String html) => html.replaceAll('@@PLUGINFILE@@/', _drafts);

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    final content = pfad.startsWith('/draftfile.php/') ? files[pfad.split('/').last] : null;
    if (content == null) return false;
    r.response.headers.contentType = ContentType.html;
    r.response.add(utf8.encode(content));
    await r.response.close();
    return true;
  }

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': ['1']
          },
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [...assignments.keys]}
          ],
          'cm': [
            for (final MapEntry(:key, :value) in assignments.entries)
              {'id': key, 'module': module, 'name': value.name, 'visible': 1, 'sectionid': 1}
          ],
        });
  }
}

late _AssignDouble _double;
late SchreibPruefstand _bench;

Map<String, Object?> _args(String action, {String name = 'ZZ Aufgabe'}) => {'cmid': assignCmid, 'name': name, 'aktion': action};

/// Calls the tool and answers every question with the next of [answers]; the
/// questions come back in their order.
Future<({String answer, List<FreigabeAnfrage> asked})> _call(Map<String, Object?> args, {List<bool> answers = const [true, true], String tool = 'abgabebaustein_setzen'}) async {
  final asked = <FreigabeAnfrage>[];
  void decide() {
    final a = _bench.freigaben.aktuell;
    if (a == null || !a.offen || asked.contains(a)) return;
    asked.add(a);
    final yes = asked.length <= answers.length && answers[asked.length - 1];
    scheduleMicrotask(() => _bench.freigaben.entscheiden(yes));
  }

  _bench.freigaben.addListener(decide);
  try {
    return (answer: await _bench.client.tool(tool, args), asked: asked);
  } finally {
    _bench.freigaben.removeListener(decide);
  }
}

void main() {
  setUp(() async {
    _double = _AssignDouble();
    _bench = await SchreibPruefstand.starten(_double);
  });
  tearDown(() => _bench.stoppen());

  test('inserts the block with the settings, after the code warning and the approval', () async {
    final before = _double.settings.intro;
    final r = await _call(_args('einfuegen'));

    expect(r.asked, hasLength(2));
    final warning = r.asked.first.codewarnung!;
    expect(warning.werkzeug, 'abgabebaustein_setzen');
    expect(warning.befunde.single.regel, CodeRegel.submissionBlock);
    expect(warning.befunde.single.zeile, contains('Abgabebaustein von moocp, Version 2, unverändert'));
    expect(r.asked.last.codewarnung, isNull);

    expect(r.answer, allOf(contains('Abgabebaustein Version 2 steht in der gespeicherten Beschreibung'),
        contains('nicht die Anzeige'), contains('Testlernende')));
    expect(_double.settings.intro, startsWith(before));
    expect(unchangedSubmissionBlock(_double.settings.intro)?.version, 2);
    final s = _double.settings;
    expect([s.drafts, s.onlineText, s.wordLimit, s.alwaysShow, s.team], [true, true, false, true, false]);
  });

  test('allows group submission and tells the teacher that the state saved last wins', () async {
    _double.settings.team = true;
    final r = await _call(_args('einfuegen'));
    expect(r.answer, allOf(contains('steht in der gespeicherten Beschreibung'), contains('zuletzt gespeicherte Stand')));
    expect(_double.settings.team, isTrue);
  });

  test('says on which instance the version is not tested', () async {
    final r = await _call(_args('einfuegen'));
    expect(r.answer, contains('Version 2 ist auf diesem Moodle (Moodle 5.1, Theme „boost“) nicht geprüft'));
  });

  test('asks in the code warning even on the level without questions', () async {
    _bench.freigaben.stufe = Bestaetigungen.keine;
    final r = await _call(_args('einfuegen'));
    expect(r.asked.single.codewarnung, isNotNull);
    expect(unchangedSubmissionBlock(_double.settings.intro), isNotNull);
  });

  test('a refused code warning leaves everything as it is', () async {
    final before = _double.settings.intro;
    final r = await _call(_args('einfuegen'), answers: [false]);
    expect(r.asked, hasLength(1));
    expect(r.answer, contains('Nichts geschrieben'));
    expect(_double.schreibversuche, isEmpty);
    expect(_double.settings.intro, before);
  });

  test('a refused approval after the code warning reports only that nothing was written', () async {
    final before = _double.settings.intro;
    final r = await _call(_args('einfuegen'), answers: [true, false]);
    expect(r.asked, hasLength(2));
    expect(_double.schreibversuche, isEmpty);
    expect(_double.settings.intro, before);
    expect(r.answer, isNot(contains('Instanz')));
    expect(r.answer, isNot(contains('Abgabebaustein steht')));
  });

  test('replaces an older version and keeps the text around it', () async {
    _double.settings.intro = '<p>vorher</p>\n$elementFrame$_older\n<p>nachher</p>';
    final r = await _call(_args('tauschen'));
    expect(r.asked, hasLength(2));
    expect(_double.settings.intro, startsWith('<p>vorher</p>\n$elementFrame<script>/* moocp:abgabebaustein:2:anfang */'));
    expect(_double.settings.intro, endsWith('</script>\n<p>nachher</p>'));
  });

  test('the current version with fitting settings is not written again', () async {
    await _call(_args('einfuegen'));
    final writes = _double.schreibversuche.length;
    final r = await _call(_args('tauschen'));
    expect(r.asked, isEmpty);
    expect(r.answer, contains('schon in der aktuellen Version 2'));
    expect(_double.schreibversuche, hasLength(writes));
  });

  test('frozen settings stop it only if they do not fit', () async {
    _double.settings.frozen = true;
    final refused = await _call(_args('einfuegen'));
    expect(refused.asked, isEmpty);
    expect(refused.answer, allOf(contains('submissiondrafts'), contains('festgeschrieben, weil schon Abgaben')));
    expect(_double.schreibversuche, isEmpty);

    _double.settings.drafts = true;
    final inserted = await _call(_args('einfuegen'));
    expect(inserted.answer, contains('steht in der gespeicherten Beschreibung'));
  });

  group('aendern on an assignment with the block', () {
    late String folder;

    setUp(() async {
      await _call(_args('einfuegen'));
      final read = await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid});
      folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    });

    Future<String> change(Map<String, Object?> settings) async {
      final writes = _double.schreibversuche.length;
      final r = await _call({'ordner': folder, 'einstellungen': settings}, tool: 'aendern');
      if (r.answer.contains('dazu passt die Aufgabe so nicht')) expect(_double.schreibversuche, hasLength(writes));
      return r.answer;
    }

    test('refuses a setting that does not fit', () async {
      expect(await change({'submissiondrafts': '0'}), allOf(contains('submissiondrafts'), contains('passt die Aufgabe so nicht')));
      expect(_double.settings.drafts, isTrue);
    });

    test('refuses a text without the element', () async {
      final file = File('$folder/introeditor.html');
      file.writeAsStringSync(file.readAsStringSync().replaceFirst(RegExp(r'<iframe[\s\S]*?</iframe>'), ''));
      expect(await change({}), contains('kein Element, das seinen Stand'));
    });

    test('writes another text', () async {
      final file = File('$folder/introeditor.html');
      file.writeAsStringSync(file.readAsStringSync().replaceFirst('ZZ Beschreibung', 'ZZ Neu'));
      expect(await change({}), contains('verified: true'));
      expect(_double.settings.intro, contains('ZZ Neu'));
    });

    test('takes the block out together with a setting', () async {
      File('$folder/introeditor.html').writeAsStringSync('<p>ZZ ohne</p>');
      expect(await change({'submissiondrafts': '0'}), contains('verified: true'));
      expect(_double.settings.drafts, isFalse);
    });
  });

  test('creating an assignment with the block and settings that do not fit stops before the approval', () async {
    final folder = Directory('${_bench.arbeitsordner}/entwurf/dateien')..createSync(recursive: true);
    File('${folder.path}/$elementFile').writeAsStringSync(channelElement());
    File('${folder.parent.path}/introeditor.html').writeAsStringSync(insertSubmissionBlock(elementFrame));
    final r = await _call({
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'assign',
      'name': 'ZZ Neu',
      'ordner': 'entwurf',
      'code_ausnahme': 'Die Lehrkraft hat den Baustein aus einer Vorlage übernommen und will ihn so behalten.',
    }, tool: 'aktivitaet_anlegen');
    expect(r.answer, allOf(contains('submissiondrafts'), contains('passt die Aufgabe so nicht')));
    expect(r.asked.single.codewarnung, isNotNull, reason: 'only the code warning came, no approval');
    expect(_double.schreibversuche, isEmpty);
  });

  test('an instance that removes scripts is reported', () async {
    _double.stripsScripts.add(assignCmid);
    final r = await _call(_args('einfuegen'));
    expect(r.answer, contains('steht jetzt nicht in der aktuellen Version in der Beschreibung'));
    expect(r.answer, contains('Weg von Hand'));
  });

  group('refuses without a question and without writing:', () {
    Future<void> refused(Map<String, Object?> args, String reason) async {
      final r = await _call(args);
      expect(r.asked, isEmpty);
      expect(r.answer, contains(reason));
      expect(_double.schreibversuche, isEmpty);
    }

    test('no block to replace', () => refused(_args('tauschen'), 'kein Abgabebaustein'));

    test('several blocks', () {
      _double.settings.intro = '$_older$_older';
      return refused(_args('tauschen'), '2 Abgabebausteine');
    });

    test('no element that hands in', () {
      _double.files[elementFile] = '<!DOCTYPE html><html><head></head><body>ZZ</body></html>';
      return refused(_args('einfuegen'), 'kein Element, das seinen Stand');
    });

    test('two elements that hand in', () {
      _double.files['zwei.html'] = channelElement();
      _double.settings.intro += elementFrame.replaceFirst(elementFile, 'zwei.html');
      return refused(_args('einfuegen'), '2 Elemente');
    });

    test('two elements that hand in, also when replacing', () {
      _double.files['zwei.html'] = channelElement().replaceAll('parent.postMessage', 'self.parent.postMessage');
      _double.settings.intro += '${elementFrame.replaceFirst(elementFile, 'zwei.html')}$_older';
      return refused(_args('tauschen'), '2 Elemente');
    });

    test('another name', () => refused(_args('tauschen', name: 'ZZ andere'), 'Nummer und Namen prüfen'));

    test('another activity type', () {
      _double.module = 'page';
      return refused(_args('tauschen'), 'keine Aufgabe');
    });
  });

  group('the whole course', () {
    final first = '<script>${submissionBlockVersions[1]!}</script>';

    /// A further assignment with a block; [change] adjusts its settings.
    AssignSettings add(int cmid, String name, String block, [void Function(AssignSettings s)? change]) {
      final s = _double.assignments[cmid] = AssignSettings()
        ..name = name
        ..intro = '$elementFrame\n$block'
        ..drafts = true
        ..onlineText = true
        ..wordLimit = false
        ..alwaysShow = true;
      change?.call(s);
      return s;
    }

    Future<({String answer, List<FreigabeAnfrage> asked})> run({List<bool> answers = const [true, true]}) =>
        _call({'kurs': MoodleDoppel.kurs}, answers: answers, tool: 'abgabebausteine_im_kurs_tauschen');

    int? version(int cmid) => unchangedSubmissionBlock(_double.assignments[cmid]!.intro)?.version;

    setUp(() => _double.settings.intro = '<p>ZZ ohne Baustein</p>');

    test('replaces the outdated blocks after one code warning and one approval that name them all', () async {
      add(102, 'ZZ Alt eins', first);
      add(103, 'ZZ Alt zwei', first, (s) => s.team = true);
      add(104, 'ZZ Neu', '<script>${submissionBlockVersions[currentSubmissionBlockVersion]!}</script>');
      add(105, 'ZZ Eigen', first.replaceFirst('var PROTOCOL = 1', 'var PROTOCOL = 1;'));
      final changed = _double.assignments[105]!.intro;

      final r = await run();

      expect(r.asked, hasLength(2));
      expect([for (final b in r.asked.first.codewarnung!.befunde) b.zeile],
          [contains('ZZ Alt eins'), contains('ZZ Alt zwei')]);
      expect('${r.asked.last.punkte}', allOf(contains('ZZ Alt eins'), contains('ZZ Alt zwei'), isNot(contains('ZZ Neu'))));
      expect([version(102), version(103), version(104)], List.filled(3, currentSubmissionBlockVersion));
      expect(_double.assignments[105]!.intro, changed);
      expect(_double.schreibversuche, hasLength(2));
      expect(
        r.answer,
        allOf([
          contains('5 Aufgaben, davon 4 mit Abgabebaustein'),
          contains('„ZZ Alt eins“ (cmid 102): Version 1, unverändert, veraltet: wird getauscht'),
          contains('„ZZ Neu“ (cmid 104): Version 2, unverändert, aktuell'),
          contains('verändert oder mehrfach'),
          contains('zuletzt gespeicherte Stand'),
          contains('nicht geprüft, bitte einmal mit einem Testkonto'),
          contains('Gespeichert: 2 Seiten im Kurs'),
        ]),
      );
    });

    test('a failure in one assignment neither stops the others nor hides them', () async {
      add(102, 'ZZ Scheitert', first);
      add(103, 'ZZ Festgeschrieben', first, (s) => s
        ..drafts = false
        ..frozen = true);
      add(104, 'ZZ Gut', first);
      _double.stripsScripts.add(102);

      final r = await run();

      expect([version(103), version(104)], [1, currentSubmissionBlockVersion]);
      expect(
        r.answer,
        allOf([
          contains('„ZZ Festgeschrieben“ (cmid 103): Version 1, unverändert, veraltet: wird nicht getauscht'),
          contains('festgeschrieben'),
          contains('Gespeichert: 1 von 2 Seiten'),
          matches(RegExp(r'ZZ Scheitert[^\n]*NICHT bestätigt')),
          matches(RegExp(r'ZZ Gut[^\n]*verified: true')),
        ]),
      );
    });

    test('asks nothing where nothing is outdated, and writes nothing after a refusal', () async {
      add(102, 'ZZ Neu', '<script>${submissionBlockVersions[currentSubmissionBlockVersion]!}</script>');
      final current = await run();
      expect(current.asked, isEmpty);
      expect(current.answer, contains('Nichts zu tauschen'));

      add(103, 'ZZ Alt', first);
      final refused = await run(answers: [false]);
      expect(refused.asked.single.codewarnung, isNotNull);
      expect(refused.answer, allOf(contains('ZZ Alt'), contains('Nichts geschrieben')));
      expect(_double.schreibversuche, isEmpty);

      // What the refused run left in its folders does not stand in the way of the next one.
      await run();
      expect(version(103), currentSubmissionBlockVersion);
    });
  });

  test('reading, changing and creating an assignment say that the block is missing', () async {
    const missing = 'kein Abgabebaustein';
    final read = await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid});
    expect(read, contains(missing));
    final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    final file = File('$folder/introeditor.html');
    file.writeAsStringSync(file.readAsStringSync().replaceFirst('ZZ Beschreibung', 'ZZ Neu'));
    final changed = await _call({'ordner': folder}, tool: 'aendern');
    expect(changed.answer, allOf(contains('verified: true'), contains(missing), contains('abgabebaustein_setzen')));

    await _call(_args('einfuegen'));
    expect(await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid}), isNot(contains(missing)));

    // Last: the double takes the new assignment for the existing one.
    final draft = Directory('${_bench.arbeitsordner}/entwurf/dateien')..createSync(recursive: true);
    File('${draft.path}/$elementFile').writeAsStringSync(channelElement());
    File('${draft.parent.path}/introeditor.html').writeAsStringSync(elementFrame);
    final created = await _call(
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'typ': 'assign', 'name': 'ZZ Neu', 'ordner': 'entwurf'},
        answers: [false], tool: 'aktivitaet_anlegen');
    expect(created.answer, contains(missing));
  });

  test('unwritten changes in the folder of the AI neither get lost nor slip in', () async {
    final read = await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid});
    final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    final file = File('$folder/introeditor.html')..writeAsStringSync('<p>Entwurf</p>');
    await _call(_args('einfuegen'));
    expect(file.readAsStringSync(), '<p>Entwurf</p>');
    expect(_double.settings.intro, isNot(contains('Entwurf')));
  });
}
