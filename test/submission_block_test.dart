// The submission block without Moodle (lib/moodle/submission_block.dart,
// E52): the encoding of the state (hilfen/submission_state.dart), finding, recognising
// and replacing the block, the messages an element may send, and the settings of
// the assignment. The script itself runs in submission_block_browser_test.dart.
// The forms are constructed, see hilfen/assign_pages.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moocp/codewarnung.dart';
import 'package:moocp/moodle/auswertung.dart';
import 'package:moocp/moodle/elemente.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/formular.dart' show formularFelder;
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/submission_block.dart';
import 'package:moocp/moodle/submission_block_script.dart';
import 'package:moocp/moodle/submission_block_write.dart' show isAssignmentFolder;

import 'hilfen/assign_pages.dart';
import 'hilfen/submission_state.dart';

final _delivered = submissionBlockVersions[currentSubmissionBlockVersion]!;
final _block = '<script>$_delivered</script>';
final _instance = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
const _older = '<script>/* moocp:abgabebaustein:0:anfang */ alt(); /* moocp:abgabebaustein:ende */</script>';

Matcher _refuses(String text) => throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains(text)));

List<CodeRegel> _rules(String html, {String field = 'introeditor', String? modul = 'assign', String old = ''}) =>
    [for (final b in codeImTextBefunde({field: html}, alt: {field: old}, modul: modul)) b.regel];

BlockSettings _settings(void Function(AssignSettings s) change) {
  final s = AssignSettings();
  change(s);
  return submissionBlockSettings(html_parser.parse('<form class="mform">${s.fields((h) => h)}</form>').querySelector('form')!);
}

void main() {
  test('takes a folder whose form cannot be read for no assignment', () {
    final folder = Directory.systemTemp.createTempSync('moocp_block_');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/.stand/formular.html')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0xff, 0xfe, 0xff]);
    expect(isAssignmentFolder(folder.path), isFalse);
  });

  group('state', () {
    test('comes back unchanged, with umlauts and characters outside the basic plane', () {
      for (final state in ['{"a":1}', '{"t":"Größe µ 𝛀 „x“ \$\$ \\\\("}', 'x' * submissionStateMaxBytes]) {
        final token = encodeSubmissionState(state)!;
        expect(token, matches(RegExp(r'^MOOCP-STAND:1:[0-9a-f]{8}:[A-Za-z0-9+/]+=*$')));
        expect(decodeSubmissionState(token), state);
      }
    });

    test('has a fixed wording', () {
      expect(encodeSubmissionState('{"a":1}'), 'MOOCP-STAND:1:${_crcOf('eyJhIjoxfQ==')}:eyJhIjoxfQ==');
    });

    test('is refused when empty, too large, damaged or of another format', () {
      expect(encodeSubmissionState(''), isNull);
      expect(encodeSubmissionState('ä' * (submissionStateMaxBytes ~/ 2 + 1)), isNull);
      final token = encodeSubmissionState('{"a":1}')!;
      for (final broken in [
        token.substring(0, token.length - 3),
        token.replaceFirst('eyJ', 'eyK'),
        token.replaceFirst(':1:', ':2:'),
        token.replaceFirst('MOOCP', 'ANDERS'),
        '$token:mehr',
        'MOOCP-STAND:1:00000000:ä',
        '',
      ]) {
        expect(decodeSubmissionState(broken), isNull, reason: broken);
      }
    });
  });

  group('markers', () {
    String block(String version) => '<script>/* moocp:abgabebaustein:$version:anfang */ /* moocp:abgabebaustein:ende */</script>';

    test('take a number too large to read for a changed block', () {
      expect(markedBlockVersions(block('99999999999999999999')), ['99999999999999999999']);
      expect(newerBlockVersion(block('99999999999999999999')), isNull);
    });

    test('never replace a newer block', () {
      expect(newerBlockVersion(block('99')), 99);
      expect(() => replaceSubmissionBlock(block('99')), throwsA(isA<MoodleFehler>()));
      expect(() => insertSubmissionBlock(block('99')),
          throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'message', contains('aktualisieren'))));
    });
  });

  group('delivered script', () {
    // A released version is never edited: blocks in courses would turn into
    // free code. A change is a new version.
    test('keeps version 4 as delivered', () {
      expect(_crcOf(submissionBlockVersions[4]!.replaceAll('\r\n', '\n')), '2c258d7c');
    });

    test('recognises an older known version as unchanged and outdated', () {
      knowOlderVersion();
      expect(unchangedSubmissionBlock(olderBlock)?.version, olderVersion);
      expect(currentSubmissionBlockVersion, greaterThan(olderVersion));
      expect(unchangedSubmissionBlock(replaceSubmissionBlock(olderBlock))?.version, currentSubmissionBlockVersion);
    });

    test('carries its markers and its version', () {
      for (final MapEntry(:key, :value) in submissionBlockVersions.entries) {
        expect(value, startsWith('/* moocp:abgabebaustein:$key:anfang */'));
        expect(value, endsWith('/* moocp:abgabebaustein:ende */'));
      }
    });

    test('holds nothing that text filters of Moodle or a placeholder would change', () {
      for (final value in submissionBlockVersions.values) {
        for (final text in [r'$$', r'\', 'http:', 'https:', 'www.', '[[', '@@', '<!--', '</script', 'src="']) {
          expect(value, isNot(contains(text)), reason: text);
        }
      }
    });

    test('makes no request, sends no form, ticks nothing and never touches the session key', () {
      for (final value in submissionBlockVersions.values) {
        for (final text in [
          'fetch', 'XMLHttpRequest', 'sendBeacon', 'WebSocket', 'EventSource', 'import(', 'require(', '.submit(', //
          'requestSubmit', '.click(', '.checked', 'sesskey', 'cookie', 'localStorage', 'eval(', 'innerHTML', 'submissionstatement',
        ]) {
          expect(value, isNot(contains(text)), reason: text);
        }
      }
    });
  });

  group('exchange', () {
    test('replaces an older version and leaves the rest as it is', () {
      expect(replaceSubmissionBlock('<p>a</p>\n$_older<p>b</p>'), '<p>a</p>\n$_block<p>b</p>');
      expect(replaceSubmissionBlock('<p>a</p>$_block'), '<p>a</p>$_block');
    });

    test('replaces a block of a version that is no longer known, found by its markers', () {
      expect(unchangedSubmissionBlock(olderBlock), isNull);
      expect(replaceSubmissionBlock('<p>a</p>$olderBlock'), '<p>a</p>$_block');
    });

    test('replaces a changed block together with what was added to its script', () {
      final changed = '<script type="text/javascript">// <![CDATA[\n$_delivered\nfremd();\n// ]]></script>';
      expect(replaceSubmissionBlock('<p>a</p>$changed'), '<p>a</p>$_block');
    });

    test('refuses none, several and incomplete markers', () {
      expect(() => replaceSubmissionBlock('<p>a</p><script>x()</script>'), _refuses('kein Abgabebaustein'));
      expect(() => replaceSubmissionBlock('$_older$_block'), _refuses('2 Abgabebausteine'));
      expect(() => replaceSubmissionBlock('<script>/* moocp:abgabebaustein:1:anfang */ x();</script>'), _refuses('unvollständig'));
      expect(() => replaceSubmissionBlock('$_block<p>/* moocp:abgabebaustein:ende */</p>'), _refuses('unvollständig'));
    });

    test('inserts only where there is none yet', () {
      expect(insertSubmissionBlock('<p>a</p>\n'), '<p>a</p>\n$_block');
      expect(() => insertSubmissionBlock('<p>a</p>$_older'), _refuses('schon ein Abgabebaustein'));
    });
  });

  group('code check', () {
    test('names the unchanged block in the description of an assignment', () {
      final found = codeImTextBefunde({'introeditor': '<p>a</p>$_block'}, modul: 'assign', ort: (k) => 'cm-1/$k.html').single;
      expect(found.regel, CodeRegel.submissionBlock);
      expect(
        found.zeile,
        'cm-1/introeditor.html: Abgabebaustein von moocp, Version 4, unverändert: trägt den Stand des Elements ins '
        'Abgabefeld ein und liest den gespeicherten Stand der angemeldeten Person',
      );
      expect(codeMeldung([found]), contains('Abgebrochen, nichts geschrieben'), reason: 'without consent it stays refused');
    });

    test('takes every deviation for free code', () {
      for (final html in [
        '<script>${_delivered.replaceFirst('var PROTOCOL = 1', 'var PROTOCOL = 2')}</script>',
        '<script>$_delivered fremd();</script>',
        '<script>fremd();$_delivered</script>',
        '<script src="datei.js">$_delivered</script>',
        '<script type="module">$_delivered</script>',
        _older,
      ]) {
        expect(_rules(html), [CodeRegel.codeImText], reason: html.substring(0, 40));
      }
      expect(_rules('$_block$_block'), [CodeRegel.codeImText, CodeRegel.codeImText], reason: 'two blocks');
    });

    test('knows the block nowhere else', () {
      expect(_rules(_block, modul: 'page'), [CodeRegel.codeImText]);
      expect(_rules(_block, modul: null), [CodeRegel.codeImText]);
      expect(_rules(_block, field: 'activityeditor'), [CodeRegel.codeImText]);
      expect(
        [for (final b in codeImTextBefunde({'introeditor': _block}, feldart: Feldart.frage)) b.regel],
        [CodeRegel.codeImText],
      );
    });

    test('still reports free code next to the block', () {
      expect(_rules('$_block<script>fremd()</script><p onclick="x()">a</p>'),
          [CodeRegel.submissionBlock, CodeRegel.codeImText, CodeRegel.codeImText]);
    });

    test('reading names the block instead of advising to remove it', () {
      final read = feldAuswerten('introeditor', '<p>a</p>$_block', instanz: _instance, modul: 'assign');
      expect('${read.befunde.zeilen}', contains('Abgabebaustein von moocp, Version 4'));
      expect('${read.befunde.zeilen}', isNot(contains('läuft ohne Abschottung')));
      for (final modul in ['page', null]) {
        final elsewhere = feldAuswerten('introeditor', '<p>a</p>$_block', instanz: _instance, modul: modul);
        expect('${elsewhere.befunde.zeilen}', contains('läuft ohne Abschottung'), reason: '$modul');
      }
    });

    test('takes a script with other attributes for a new one', () {
      final withSrc = _block.replaceFirst('<script>', '<script src="datei.js">');
      expect(_rules(withSrc, old: _block), [CodeRegel.codeImText]);
      expect(_rules(_block, old: withSrc), [CodeRegel.submissionBlock]);
      for (final (old, now) in [
        ('<script src="a.js"></script>', '<script src="b.js"></script>'),
        ('<script>x()</script>', '<script type="module">x()</script>'),
        ('<svg><script href="a.js"></script></svg>', '<svg><script href="b.js"></script></svg>'),
        ('''<script a='x" src="evil.js'></script>''', '<script a="x" src="evil.js"></script>'),
        ('<svg><script xlink:href="a.js"></script></svg>', '<svg><script xlink:href="b.js"></script></svg>'),
      ]) {
        expect(_rules(now, old: old), [CodeRegel.codeImText], reason: now);
        expect(_rules(old, old: old), isEmpty, reason: 'E17: $old');
      }
      expect(_rules('<script b="1" a="2">x()</script>', old: '<script a="2" b="1">x()</script>'), isEmpty);
    });
  });

  group('element check', () {
    String element(String code) => '<!DOCTYPE html><html><head></head><body><script>$code</script></body></html>';

    test('allows exactly the documented messages', () {
      expect(elementFehler(channelElement()), isEmpty);
      for (final code in [
        "parent.postMessage({ moocpSubmission: 1, type: 'register' }, '*');",
        'window.parent.postMessage({moocpSubmission:1,type:"register"},"*")',
        "parent.postMessage({ moocpSubmission: 1, type: 'submit', state: stand }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'submit', state }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'changes', open: true }, '*');",
        "window.parent.postMessage({ moocpSubmission: 1, type: 'changes', open: offen }, '*');",
      ]) {
        expect(elementFehler(element(code)), isEmpty, reason: code);
      }
    });

    test('a message in any other form stays a finding', () {
      for (final code in [
        "parent.postMessage({ moocpSubmission: 1, type: 'other' }, '*');",
        "parent.postMessage({ moocpSubmission: 2, type: 'register' }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'register', mehr: 1 }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'submit', state: hole() }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'submit', state: parent.document }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'changes', open: hole() }, '*');",
        "parent.postMessage(nachricht, '*');",
        "top.postMessage({ moocpSubmission: 1, type: 'register' }, '*');",
        "opener.postMessage({ moocpSubmission: 1, type: 'register' }, '*');",
        "parent.postMessage({ moocpSubmission: 1, type: 'register' }, '*'); parent.location = 'x';",
        'parent.document.title;',
      ]) {
        expect(elementFehler(element(code)), [contains('Moodle-Seite')], reason: code);
      }
    });

    test('the example for authors passes and is the same in the contract and in the skill', () {
      String example(String path) => RegExp(r'```js\n(var beruehrt[\s\S]*?)```').firstMatch(File(path).readAsStringSync())![1]!;
      final contract = example('docs/plugins/abgabe-aus-elementen.md');
      expect(example('skills/gemeinsam/elemente.md'), contract);
      expect(elementFehler(element(contract)), isEmpty);
      expect(usesSubmissionChannel(element(contract)), isTrue);
    });

    test('an element uses the channel if it registers', () {
      expect(usesSubmissionChannel(channelElement()), isTrue);
      expect(usesSubmissionChannel(element('var a = 1;')), isFalse);
      for (final way in ['self.parent', 'window.parent', 'globalThis.parent']) {
        expect(usesSubmissionChannel(element("$way.postMessage({ moocpSubmission: 1, type: 'register' }, '*');")), isTrue,
            reason: way);
      }
    });
  });

  group('tested with', () {
    String page({String theme = 'boost', String link = assignDocsLink}) =>
        '<html><head>${assignEditCfg.replaceFirst('boost', theme)}</head><body>$link</body></html>';

    test('reads branch and theme of the edit page', () {
      expect(instanceOfEditPage(page()), (branch: '5.1', theme: 'boost'));
      expect(instanceOfEditPage(page(link: assignDocsLink.replaceFirst('/501/', '/405/'))), (branch: '4.5', theme: 'boost'));
      for (final (digits, branch) in [('311', '3.11'), ('39', '3.9')]) {
        expect(instanceOfEditPage(page(link: assignDocsLink.replaceFirst('/501/', '/$digits/'))).branch, branch);
      }
      expect(
        instanceOfEditPage(page(link: '<a href="https://schule.example/hilfe/doku/405/de/mod/assign/mod">x</a>')).branch,
        '4.5',
      );
      // A link into the documentation of another page or in a field says nothing.
      expect(
        instanceOfEditPage(page(
            link: '<a href="https://docs.moodle.org/311/de/mod/assign/view">x</a>'
                '<textarea>&lt;a href="https://docs.moodle.org/311/de/mod/assign/mod"&gt;</textarea>')),
        (branch: null, theme: 'boost'),
      );
    });

    test('adds a note outside the list, and only the theme counts without a branch', () {
      const tested = {7: [(branch: '5.1', theme: 'boost')]};
      String? note(String? branch, String? theme) =>
          submissionBlockInstanceNote(7, (branch: branch, theme: theme), tested: tested);
      expect(note('5.1', 'boost'), isNull);
      for (final (branch, theme) in [('5.2', 'boost'), ('5.1', 'classic'), ('5.1', null), (null, 'classic')]) {
        expect(note(branch, theme), contains('nicht geprüft, bitte einmal mit einem Testkonto abgeben'), reason: '$branch $theme');
      }
      expect(note(null, 'boost'), allOf(contains('nicht lesen'), isNot(contains('nicht geprüft'))));
    });

    test('adds no note for version 4 on Moodle 5.1 with Boost', () {
      expect(submissionBlockInstanceNote(4, (branch: '5.1', theme: 'boost')), isNull);
    });

    test('lists what was tested for delivered versions only', () {
      expect(submissionBlockTestedWith.keys, everyElement(isIn(submissionBlockVersions.keys)));
    });
  });

  group('settings', () {
    test('sets what is missing, in rows with several controls by their label', () {
      final s = _settings((s) => s.timeLimit = true);
      expect(s.refusals, isEmpty);
      expect(s.changes, {
        'submissiondrafts': '1',
        'submissionplugins': {'Texteingabe online': 'ja'},
        'assignsubmission_onlinetext_wordlimit_group': {'Aktivieren': 'nein'},
        'alwaysshowdescription': 'ja',
        'timelimit': {'Aktivieren': 'nein'},
      });
    });

    test('changes nothing when everything fits', () {
      final s = _settings((s) => s
        ..drafts = true
        ..onlineText = true
        ..wordLimit = false
        ..alwaysShow = true);
      expect(s.changes, isEmpty);
      expect(s.refusals, isEmpty);
    });

    test('leaves the group submission as it is', () {
      final s = _settings((s) => s.team = true);
      expect(s.changes.keys, isNot(contains('teamsubmission')));
      expect(s.refusals, isEmpty);
    });

    test('reads frozen settings and says why they cannot be set', () {
      expect(_settings((s) => s
        ..drafts = true
        ..frozen = true).refusals, isEmpty);
      final s = _settings((s) => s
        ..team = true
        ..frozen = true);
      expect(s.refusals, [allOf(contains('submissiondrafts'), contains('festgeschrieben, weil schon Abgaben'))]);
      expect(s.changes.keys, isNot(contains('submissiondrafts')));
    });

    test('refuses when the instance does not offer online text', () {
      final form = html_parser
          .parse('<form>${AssignSettings().fields((h) => h).replaceAll('assignsubmission_onlinetext_enabled', 'anderes')}</form>')
          .querySelector('form')!;
      expect(submissionBlockSettings(form).refusals, [contains('assignsubmission_onlinetext_enabled')]);
    });

    test('names the element by the title of its frame, without one by its file, as one short line', () {
      String name(String frame) => submissionElementName(frame, (_) => channelElement());

      expect(name(elementFrame), 'ZZ Element');
      expect(name(elementFrame.replaceFirst(' title="ZZ Element"', '')), elementFile);
      expect(name(elementFrame.replaceFirst('ZZ Element', ' &#10; ')), elementFile);
      expect(name(elementFrame.replaceFirst('ZZ Element', '&#8238;ZZ&#10;${'x' * 200}')), 'ZZ ${'x' * 76}…');
      expect(name(elementFrame.replaceFirst('ZZ Element', '&#8203;&#8206;&#1564;&#8288;')), elementFile);
      expect(name(elementFrame.replaceFirst('ZZ Element', 'Z&#8203;Z&#8207;')), 'ZZ');
    });

    test('a name can neither break the line apart at the cut nor end its quotation', () {
      // The cut falls between the two halves of the emoji.
      expect(shownName('${'x' * 78}😀yz'), '${'x' * 78}…');
      expect(shownName('${'x' * 77}😀yz'), '${'x' * 77}😀…');
      expect(shownName('a\ud83db\ude00'), 'a\ufffdb\ufffd');
      expect(shownName('A“ und „B” "C‟'), 'A‘ und ‚B‘ \'C‘');
    });

    test('every write to a description with a block needs fitting settings and one element', () {
      void check(AssignSettings s, String html, {String Function()? element}) {
        final form = html_parser.parse('<form>${s.fields((h) => h)}</form>').querySelector('form')!;
        checkSubmissionBlockSetup(form, formularFelder(form), html, (_) => (element ?? channelElement)());
      }

      final fits = AssignSettings()
        ..drafts = true
        ..onlineText = true
        ..wordLimit = false
        ..alwaysShow = true;
      final html = '$elementFrame$_block';
      check(fits, html);
      check(AssignSettings(), elementFrame);
      expect(() => check(AssignSettings(), html), _refuses('submissiondrafts'));
      expect(() => check(fits, _block), _refuses('kein Element'));
      expect(() => check(fits, html, element: () => '<html></html>'), _refuses('kein Element'));
      expect(() => check(fits, '$html${elementFrame.replaceFirst('height="200"', '')}'), _refuses('2 Elemente'));
    });
  });
}

/// CRC-32 written out, so that the test does not repeat the library it checks.
String _crcOf(String text) {
  var crc = 0xFFFFFFFF;
  for (final c in text.codeUnits) {
    crc ^= c;
    for (var k = 0; k < 8; k++) {
      crc = (crc >> 1) ^ (crc.isOdd ? 0xEDB88320 : 0);
    }
  }
  return (crc ^ 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}
