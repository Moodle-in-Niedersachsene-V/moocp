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
      if (q['add'] != null) return _createForm();
      final cmid = int.tryParse(q['update'] ?? '') ?? assignCmid;
      final shown = assignments[cmid]!;
      final fields = shown.fields(_forEditor);
      return '<form class="mform" method="post" action="$basis/course/modedit.php">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
          '<input type="hidden" name="update" value="$cmid">'
          '${module == 'assign' ? fields : fields.replaceFirst('value="assign"', 'value="page"')}'
          '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>$_cfg$assignDocsLink';
    };
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, sent) {
        final cmid = sent['add']?.last == 'assign' ? _newCmid : int.parse(sent['update']!.last);
        final saved = assignments.putIfAbsent(cmid, AssignSettings.new)..store(sent);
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

  /// A theme no version will ever list, so that the tests do not depend on what
  /// was tested.
  String get _cfg => assignEditCfg.replaceFirst('boost', 'zz');

  /// Assignments whose edit form names no course, that are hidden, and whose
  /// edit page does not answer.
  final noCourse = <int>{}, hidden = <int>{}, unreachable = <int>{};

  static const _newCmid = 201;

  /// Ends the session for good when the edit form of this assignment is read
  /// for the n-th time.
  ({int cmid, int read})? losesSession;
  final _reads = <int, int>{};

  /// Runs when the edit form of an assignment is read for the first time.
  final onFirstRead = <int, void Function()>{};

  String _createForm() => '<form class="mform" method="post" action="$basis/course/modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '<input type="hidden" name="add" value="assign"><input type="hidden" name="section" value="1">'
      '${(AssignSettings()..name = ''..intro = '').fields(_forEditor)}'
      '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>'
      '$_cfg'
      '<script>var repositories = {"4":{"id":"4","name":"Datei hochladen","type":"upload"}};</script>';

  /// Assignments whose saved text loses its scripts.
  final stripsScripts = <int>{};

  String get _drafts => '$basis/draftfile.php/5/user/draft/777/';
  String _forEditor(String html) => html.replaceAll('@@PLUGINFILE@@/', _drafts);

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    // Without the wrapper of the double, which would name the course in `M.cfg`.
    final update = int.tryParse(query['update'] ?? '');
    if (pfad == '/course/modedit.php' && r.method == 'GET' && noCourse.contains(update)) {
      r.response.headers.contentType = ContentType.html;
      r.response.write('<html><body>${seiten[pfad]!(query).replaceFirst(RegExp('<input type="hidden" name="course"[^>]*>'), '')}</body></html>');
      await r.response.close();
      return true;
    }
    if (pfad == '/course/modedit.php' && r.method == 'GET' && update != null) {
      final read = _reads[update] = (_reads[update] ?? 0) + 1;
      if (read == 1) onFirstRead[update]?.call();
      if (losesSession == (cmid: update, read: read)) {
        loseSessionForGood();
        r.response
          ..statusCode = HttpStatus.seeOther
          ..headers.set(HttpHeaders.locationHeader, '$basis/login/index.php');
        await r.response.close();
        return true;
      }
    }
    if (pfad == '/course/modedit.php' && unreachable.contains(int.tryParse(query['update'] ?? ''))) {
      (await r.response.detachSocket(writeHeaders: false)).destroy();
      return true;
    }
    if (pfad == '/repository/repository_ajax.php' || pfad == '/repository/draftfiles_ajax.php') {
      final body = utf8.decode(await r.expand((b) => b).toList(), allowMalformed: true);
      final name = RegExp(r'filename="([^"]+)"').firstMatch(body)?[1];
      if (name != null) files[name] = channelElement();
      r.response.headers.contentType = ContentType.json;
      r.response.write(name == null ? '{}' : jsonEncode({'url': '$_drafts$name'}));
      await r.response.close();
      return true;
    }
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
              {'id': key, 'module': module, 'name': value.name, 'visible': hidden.contains(key) ? 0 : 1, 'sectionid': 1}
          ],
        });
  }
}

late _AssignDouble _double;
late SchreibPruefstand _bench;

Map<String, Object?> _args(String action, {String name = 'ZZ Aufgabe'}) => {'cmid': assignCmid, 'name': name, 'aktion': action};

/// Calls the tool and answers every question with the next of [answers]; the
/// questions come back in their order.
Future<({String answer, List<FreigabeAnfrage> asked})> _call(Map<String, Object?> args,
    {List<bool> answers = const [true, true], String tool = 'abgabebaustein_setzen', void Function(FreigabeAnfrage a)? whileAsked}) async {
  final asked = <FreigabeAnfrage>[];
  void decide() {
    final a = _bench.freigaben.aktuell;
    if (a == null || !a.offen || asked.contains(a)) return;
    asked.add(a);
    final yes = asked.length <= answers.length && answers[asked.length - 1];
    scheduleMicrotask(() {
      whileAsked?.call(a);
      _bench.freigaben.entscheiden(yes);
    });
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
    expect(
        warning.begruendung,
        'Das Element „ZZ Element“ in der Aufgabe „ZZ Aufgabe“ soll seinen Stand als Abgabe speichern können. Dafür '
        'baut moocp seinen Abgabebaustein (Version $currentSubmissionBlockVersion) in die Beschreibung ein.');
    expect(warning.befunde.single.regel, CodeRegel.submissionBlock);
    expect(warning.befunde.single.zeile, contains('Abgabebaustein von moocp, Version $currentSubmissionBlockVersion, unverändert'));
    expect(r.asked.last.codewarnung, isNull);

    expect(r.answer, allOf(contains('Abgabebaustein Version $currentSubmissionBlockVersion steht in der gespeicherten Beschreibung'),
        contains('nicht die Anzeige'), contains('Testlernende')));
    expect(_double.settings.intro, startsWith(before));
    expect(unchangedSubmissionBlock(_double.settings.intro)?.version, currentSubmissionBlockVersion);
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
    expect(r.answer, contains('Version $currentSubmissionBlockVersion ist auf diesem Moodle (Moodle 5.1, Theme „zz“) nicht geprüft'));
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
    expect(_double.settings.intro, startsWith('<p>vorher</p>\n$elementFrame<script>/* moocp:abgabebaustein:$currentSubmissionBlockVersion:anfang */'));
    expect(_double.settings.intro, endsWith('</script>\n<p>nachher</p>'));
  });

  test('replaces a block of a version no longer known, and the code warning says that it replaces', () async {
    _double.settings.intro = '$elementFrame\n$olderBlock';
    final r = await _call(_args('tauschen'));
    expect(
        r.asked.first.codewarnung!.begruendung,
        'Das Element „ZZ Element“ in der Aufgabe „ZZ Aufgabe“ soll seinen Stand als Abgabe speichern können. Dafür '
        'ersetzt moocp seinen Abgabebaustein in der Beschreibung durch die aktuelle Version '
        '$currentSubmissionBlockVersion.');
    expect(unchangedSubmissionBlock(_double.settings.intro)?.version, currentSubmissionBlockVersion);
  });

  test('the current version with fitting settings is not written again', () async {
    await _call(_args('einfuegen'));
    final writes = _double.schreibversuche.length;
    final r = await _call(_args('tauschen'));
    expect(r.asked, isEmpty);
    expect(r.answer, contains('schon in der aktuellen Version $currentSubmissionBlockVersion'));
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
    const first = olderBlock;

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

    setUp(() {
      knowOlderVersion();
      _double.settings.intro = '<p>ZZ ohne Baustein</p>';
    });

    test('reports a block of a version no longer known and leaves it alone', () async {
      olderSubmissionBlockVersions.clear();
      add(102, 'ZZ Unbekannt', first);
      final r = await run();
      expect(r.asked, isEmpty);
      expect(r.answer, contains('„ZZ Unbekannt“ (cmid 102): Version $olderVersion, verändert oder mehrfach: wird nicht angefasst'));
      expect(_double.assignments[102]!.intro, endsWith(olderBlock));
      expect(_double.schreibversuche, isEmpty);
    });

    test('replaces the outdated blocks after one code warning and one approval that name them all', () async {
      add(102, 'ZZ Alt eins', first);
      add(103, 'ZZ Alt zwei', first, (s) => s.team = true);
      add(104, 'ZZ Neu', '<script>${submissionBlockVersions[currentSubmissionBlockVersion]!}</script>');
      add(105, 'ZZ Eigen', first.replaceFirst('alt();', 'alt(); fremd();'));
      final changed = _double.assignments[105]!.intro;

      final r = await run();

      expect(r.asked, hasLength(2));
      expect([for (final b in r.asked.first.codewarnung!.befunde) b.zeile],
          [contains('ZZ Alt eins'), contains('ZZ Alt zwei')]);
      expect('${r.asked.last.punkte}', allOf(contains('ZZ Alt eins'), contains('ZZ Alt zwei'), isNot(contains('ZZ Neu'))));
      expect(r.asked.first.codewarnung!.begruendung, allOf(contains('„ZZ Element“ in der Aufgabe „ZZ Alt eins“'),
          contains('„ZZ Element“ in der Aufgabe „ZZ Alt zwei“'), isNot(contains('ZZ Neu'))));
      expect([version(102), version(103), version(104)], List.filled(3, currentSubmissionBlockVersion));
      expect(_double.assignments[105]!.intro, changed);
      expect(_double.schreibversuche, hasLength(2));
      expect(
        r.answer,
        allOf([
          contains('5 Aufgaben, davon 4 mit Abgabebaustein'),
          contains('„ZZ Alt eins“ (cmid 102): Version $olderVersion, unverändert, veraltet: wird getauscht'),
          contains('„ZZ Neu“ (cmid 104): Version $currentSubmissionBlockVersion, unverändert, aktuell'),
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

      expect([version(103), version(104)], [olderVersion, currentSubmissionBlockVersion]);
      expect(
        r.answer,
        allOf([
          contains('„ZZ Festgeschrieben“ (cmid 103): Version $olderVersion, unverändert, veraltet: wird nicht getauscht'),
          contains('festgeschrieben'),
          contains('Gespeichert: 1 von 2 Seiten'),
          matches(RegExp(r'ZZ Scheitert[^\n]*: gescheitert')),
          matches(RegExp(r'ZZ Gut[^\n]*verified: true')),
        ]),
      );
    });

    test('names what it sets along with the block, in the report and in the code warning', () async {
      add(102, 'ZZ Alt', first, (s) => s.drafts = false);
      add(103, 'ZZ Passt', first);
      final r = await run();
      final lines = [for (final b in r.asked.first.codewarnung!.befunde) b.zeile];
      expect(lines.first, contains('wird mitgesetzt: Abgabetaste muss gedrückt werden: Ja'));
      expect(lines.last, isNot(contains('mitgesetzt')));
      expect(r.answer, contains('Element passt. Wird mitgesetzt: Abgabetaste muss gedrückt werden: Ja.'));
      expect(_double.assignments[102]!.drafts, isTrue);
    });

    test('writes nothing if the approval after the code warning is refused', () async {
      add(102, 'ZZ Alt', first, (s) => s.drafts = false);
      final r = await run(answers: [true, false]);
      expect(r.asked, hasLength(2));
      expect(_double.schreibversuche, isEmpty);
      expect([version(102), _double.assignments[102]!.drafts], [olderVersion, false]);
    });

    test('stops after a declined handover of the protection service', () async {
      add(102, 'ZZ Eins', first);
      add(103, 'ZZ Zwei', first);
      _double.schutzBei.add(1);
      final r = await run(answers: [true, true, false, false]);
      expect(r.asked, hasLength(3));
      expect(_double.schreibversuche, hasLength(1));
      expect(r.answer, matches(RegExp(r'ZZ Zwei[^\n]*nicht versucht')));
    });

    test('stops when the session is gone', () async {
      add(102, 'ZZ Eins', first);
      add(103, 'ZZ Zwei', first);
      _double.sitzungAbgelaufenBei.addAll([1, 2]);
      final r = await run();
      // The app signs in again once; after the second loss the batch ends.
      expect(_double.schreibversuche, hasLength(2));
      expect(r.answer, matches(RegExp(r'ZZ Zwei[^\n]*nicht versucht')));
    });

    for (final (phase, read) in [('the listing', 1), ('the preparation', 2)]) {
      test('stops when logging in again fails during $phase', () async {
        add(102, 'ZZ Eins', first);
        add(103, 'ZZ Weg', first);
        add(104, 'ZZ Danach', first);
        _double.losesSession = (cmid: 103, read: read);
        final r = await run();
        expect(r.asked, isEmpty);
        expect(_double.schreibversuche, isEmpty);
        expect(r.answer, allOf(contains('Abgebrochen, nichts geschrieben'), matches(RegExp(r'ZZ Danach[^\n]*nicht (geprüft|versucht)'))));
      });
    }

    test('stops when logging in again fails during the writing', () async {
      add(102, 'ZZ Eins', first);
      add(103, 'ZZ Zwei', first);
      _double.sitzungAbgelaufenBei.add(1);
      final r = await _call({'kurs': MoodleDoppel.kurs}, tool: 'abgabebausteine_im_kurs_tauschen', whileAsked: (a) {
        if (a.codewarnung == null) _double.anmeldungAblehnen = true;
      });
      expect(_double.schreibversuche, hasLength(1));
      expect(r.answer, matches(RegExp(r'ZZ Zwei[^\n]*nicht versucht')));
    });

    test('reports the whole list when the course cannot be read after the code warning', () async {
      add(102, 'ZZ Eins', first);
      add(103, 'ZZ Zwei', first);
      // Then the course is read again, for what the approval has to ask.
      _bench.zugang.selbstAngelegt.addAll([102, 103]);
      final r = await _call({'kurs': MoodleDoppel.kurs}, tool: 'abgabebausteine_im_kurs_tauschen', whileAsked: (a) {
        if (a.codewarnung != null) _double.loseSessionForGood();
      });
      expect(r.asked, hasLength(1));
      expect(_double.schreibversuche, isEmpty);
      expect(r.answer, contains('Abgebrochen, nichts geschrieben'));
      for (final name in ['ZZ Eins', 'ZZ Zwei']) {
        expect(r.answer, matches(RegExp('$name[^\\n]*nicht versucht')));
      }
    });

    /// A file where reading the assignment needs a folder.
    void block(int cmid) => File('${_bench.arbeitsordner}/.abgabebaustein/.lesen-cm-$cmid').createSync(recursive: true);

    test('goes on when the folder of one assignment cannot be written', () async {
      add(102, 'ZZ Gesperrt', first);
      add(103, 'ZZ Danach', first);
      block(102);
      final r = await run();
      expect(r.answer, matches(RegExp(r'ZZ Gesperrt[^\n]*nicht geprüft')));
      expect(version(103), currentSubmissionBlockVersion);
    });

    test('goes on when a folder cannot be read while preparing', () async {
      add(102, 'ZZ Kaputt', first);
      add(103, 'ZZ Danach', first);
      // Not UTF-8, written after the listing is through with it.
      _double.onFirstRead[103] =
          () => File('${_bench.arbeitsordner}/.abgabebaustein/cm-102/introeditor.html').writeAsBytesSync([0xff, 0xfe, 0xff]);
      final r = await run();
      expect(r.answer, matches(RegExp(r'ZZ Kaputt[^\n]*Nicht gespeichert')));
      expect(version(103), currentSubmissionBlockVersion);
    });

    test('keeps the outcomes when a file error hits the handover', () async {
      add(102, 'ZZ Gespeichert', first);
      add(103, 'ZZ Übergabe', first);
      add(104, 'ZZ Danach', first);
      _double.schutzBei.add(2);
      final r = await _call({'kurs': MoodleDoppel.kurs},
          answers: [true, true, true, true], tool: 'abgabebausteine_im_kurs_tauschen', whileAsked: (a) {
        if (a.titel.contains('selbst in Moodle speichern')) block(103);
      });
      expect(r.answer, matches(RegExp(r'ZZ Gespeichert[^\n]*verified: true')));
      expect(r.answer, matches(RegExp(r'ZZ Übergabe[^\n]*unklar')));
      expect(r.answer, matches(RegExp(r'ZZ Danach[^\n]*nicht versucht')));
    });

    test('stops reading when Moodle does not answer, and writes nothing', () async {
      add(102, 'ZZ Eins', first);
      add(103, 'ZZ Stumm', first);
      add(104, 'ZZ Danach', first);
      _double.unreachable.add(103);
      final r = await run();
      expect(r.asked, isEmpty);
      expect(r.answer, allOf(contains('„ZZ Danach“ (cmid 104): nicht geprüft.'), contains('Abgebrochen, nichts geschrieben')));
    });

    test('reports a write without an answer as unclear, locks it and ends the batch', () async {
      add(102, 'ZZ Unklar', first);
      add(103, 'ZZ Danach', first);
      _double.ohneAntwortAb = 1;
      final r = await run();
      expect(r.answer, matches(RegExp(r'ZZ Unklar[^\n]*: unklar')));
      expect(r.answer, matches(RegExp(r'ZZ Danach[^\n]*nicht versucht')));
      expect(version(103), olderVersion);
      expect(_double.schreibversuche, hasLength(1));

      final again = await run();
      expect(again.answer, contains('aendern_status'));
    });

    test('fails only the assignment whose folder changed during the approval', () async {
      add(102, 'ZZ Geändert', first);
      add(103, 'ZZ Danach', first);
      final r = await _call({'kurs': MoodleDoppel.kurs}, tool: 'abgabebausteine_im_kurs_tauschen', whileAsked: (a) {
        if (a.codewarnung != null) return;
        File('${_bench.arbeitsordner}/.abgabebaustein/cm-102/introeditor.html').writeAsStringSync('<p>anders</p>');
      });
      expect([version(102), version(103)], [olderVersion, currentSubmissionBlockVersion]);
      expect(r.answer, matches(RegExp(r'ZZ Geändert[^\n]*nicht geschrieben')));
    });

    test('fails only the assignment whose form names no course, and leaves it out of the warning', () async {
      add(102, 'ZZ Ohne Kurs', first);
      add(103, 'ZZ Danach', first);
      _double.noCourse.add(102);
      final r = await run();
      expect([for (final b in r.asked.first.codewarnung!.befunde) b.zeile], [contains('ZZ Danach')]);
      expect(
          r.asked.first.codewarnung!.begruendung,
          'Das Element „ZZ Element“ in der Aufgabe „ZZ Danach“ soll seinen Stand als Abgabe speichern können. Dafür '
          'ersetzt moocp seinen Abgabebaustein in der Beschreibung durch die aktuelle Version '
          '$currentSubmissionBlockVersion.');
      expect(r.asked.last.titel, '1 Abgabebaustein tauschen?');
      expect([version(102), version(103)], [olderVersion, currentSubmissionBlockVersion]);
      expect(r.answer, contains('nennt nicht den Kurs'));
    });

    test('leaves newer, unreadable and several blocks alone, and takes hidden assignments', () async {
      const newer = '<script>/* moocp:abgabebaustein:99:anfang */ neu(); /* moocp:abgabebaustein:ende */</script>';
      add(102, 'ZZ Neuer', newer);
      add(103, 'ZZ Riesig', newer.replaceFirst('99', '99999999999999999999'));
      add(104, 'ZZ Doppelt', '$first$first');
      add(105, 'ZZ Verborgen', first);
      _double.hidden.add(105);
      final r = await run();
      expect(
        r.answer,
        allOf(
          contains('„ZZ Neuer“ (cmid 102): Version 99, neuer als diese moocp-Version'),
          contains('„ZZ Riesig“ (cmid 103): Version 99999999999999999999, verändert'),
          contains('„ZZ Doppelt“ (cmid 104): Version $olderVersion und $olderVersion, verändert oder mehrfach'),
        ),
      );
      expect(_double.assignments[102]!.intro, endsWith(newer));
      expect(version(105), currentSubmissionBlockVersion);
    });

    test('reads each edit page once where nothing is written', () async {
      add(102, 'ZZ Neu', '<script>${submissionBlockVersions[currentSubmissionBlockVersion]!}</script>');
      await run();
      expect(_double.lesezugriffe.where((z) => z.was == '/course/modedit.php'), hasLength(2));
    });

    test('does not replace a newer block with the single tool either', () async {
      _double.settings.intro = '$elementFrame<script>/* moocp:abgabebaustein:99:anfang */ /* moocp:abgabebaustein:ende */</script>';
      for (final action in ['tauschen', 'einfuegen']) {
        final r = await _call(_args(action));
        expect(r.answer, contains('neuer als diese moocp-Version'), reason: action);
        expect(r.asked, isEmpty);
      }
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

  group('a missing block', () {
    const missing = 'kein Abgabebaustein';

    Future<String> readAndChange() async {
      final read = await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid});
      expect(read, contains(missing));
      final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
      final file = File('$folder/introeditor.html');
      file.writeAsStringSync(file.readAsStringSync().replaceFirst('ZZ Beschreibung', 'ZZ Neu'));
      return folder;
    }

    test('is noted on reading and after a change, not where the change was refused', () async {
      final folder = await readAndChange();
      final refused = await _call({'ordner': folder}, tool: 'aendern', answers: [false]);
      expect(refused.answer, isNot(contains(missing)));
      final changed = await _call({'ordner': folder}, tool: 'aendern');
      expect(changed.answer, allOf(contains('verified: true'), contains(missing), contains('abgabebaustein_setzen')));

      await _call(_args('einfuegen'));
      expect(await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid}), isNot(contains(missing)));
    });

    test('is noted by aendern_mehrere for what it saved', () async {
      final folder = await readAndChange();
      final refused = await _call({'ordner': [folder]}, tool: 'aendern_mehrere', answers: [false]);
      expect(refused.answer, isNot(contains(missing)));
      final changed = await _call({'ordner': [folder]}, tool: 'aendern_mehrere');
      expect(changed.answer, contains('cm-$assignCmid: Hinweis'));
    });

    test('is noted on creating, not where the creation was refused', () async {
      final draft = Directory('${_bench.arbeitsordner}/entwurf/dateien')..createSync(recursive: true);
      File('${draft.path}/$elementFile').writeAsStringSync(channelElement());
      File('${draft.parent.path}/introeditor.html').writeAsStringSync(elementFrame);
      final args = {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'typ': 'assign', 'name': 'ZZ Neu', 'ordner': 'entwurf', 'sichtbar': true};
      final refused = await _call(args, tool: 'aktivitaet_anlegen', answers: [false]);
      expect(refused.answer, isNot(contains(missing)));
      final created = await _call(args, tool: 'aktivitaet_anlegen');
      expect(_double.assignments, hasLength(2), reason: created.answer);
      expect(created.answer, contains(missing));
    });

    test('never makes reading fail, whatever an element is called', () async {
      _double.settings.intro =
          '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/a%3Fb.html" title="ZZ"></iframe>';
      expect(await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid}), startsWith('Gelesen:'));
    });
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
