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

import 'hilfen/assign_pages.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _older = '<script>/* moocp:abgabebaustein:0:anfang */ alt(); /* moocp:abgabebaustein:ende */</script>';

class _AssignDouble extends MoodleDoppel {
  _AssignDouble() {
    seiten['/course/modedit.php'] = (q) => '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$assignCmid">'
        '${module == 'assign' ? settings.fields(_forEditor) : settings.fields(_forEditor).replaceFirst('value="assign"', 'value="page"')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>$assignEditCfg$docsLink';
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, sent) {
        settings.store(sent);
        settings.intro = settings.intro.replaceAll(_drafts, '@@PLUGINFILE@@/');
        if (stripsScripts) settings.intro = settings.intro.replaceAll(RegExp(r'<script>[\s\S]*?</script>'), '');
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );
  }

  final settings = AssignSettings();
  final files = {elementFile: channelElement()};
  String module = 'assign';
  String docsLink = assignDocsLink;

  /// An instance that takes scripts out when it saves.
  bool stripsScripts = false;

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
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [assignCmid]}
          ],
          'cm': [
            {'id': assignCmid, 'module': module, 'name': settings.name, 'visible': 1, 'sectionid': 1}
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
    expect(warning.befunde.single.zeile, contains('Abgabebaustein von moocp, Version 1, unverändert'));
    expect(r.asked.last.codewarnung, isNull);

    expect(r.answer, allOf(contains('Abgabebaustein Version 1 steht in der gespeicherten Beschreibung'),
        contains('nicht die Anzeige'), contains('Testlernende')));
    expect(_double.settings.intro, startsWith(before));
    expect(unchangedSubmissionBlock(_double.settings.intro)?.version, 1);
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
    _double.docsLink = assignDocsLink.replaceFirst('/501/', '/405/');
    final r = await _call(_args('einfuegen'));
    expect(r.answer, contains('(Moodle 4.5, Theme „boost“) nicht geprüft'));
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
    expect(_double.settings.intro, startsWith('<p>vorher</p>\n$elementFrame<script>/* moocp:abgabebaustein:1:anfang */'));
    expect(_double.settings.intro, endsWith('</script>\n<p>nachher</p>'));
  });

  test('the current version with fitting settings is not written again', () async {
    await _call(_args('einfuegen'));
    final writes = _double.schreibversuche.length;
    final r = await _call(_args('tauschen'));
    expect(r.asked, isEmpty);
    expect(r.answer, contains('schon in der aktuellen Version 1'));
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
    _double.stripsScripts = true;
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

  test('unwritten changes in the folder of the AI neither get lost nor slip in', () async {
    final read = await _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': assignCmid});
    final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    final file = File('$folder/introeditor.html')..writeAsStringSync('<p>Entwurf</p>');
    await _call(_args('einfuegen'));
    expect(file.readAsStringSync(), '<p>Entwurf</p>');
    expect(_double.settings.intro, isNot(contains('Entwurf')));
  });
}
