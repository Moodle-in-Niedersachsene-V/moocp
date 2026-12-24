// Runs the submission block (E51) in a real browser (Edge, Chrome or Chromium)
// against constructed pages (hilfen/assign_pages.dart -- what they do not prove
// is said there). Only on request, like browser_pipe_integration_test.dart:
//   MOOCP_BROWSER_PIPE=/path/to/browser flutter test test/submission_block_browser_test.dart
// The pages come from a server on this computer; nothing goes to a Moodle.
//
// The page and the element report what happens with a request each; a test
// waits for the reports it needs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/submission_block.dart';
import 'package:moocp/moodle/submission_state.dart';

import 'hilfen/assign_pages.dart';

const _a = '{"state":"A, größer als Ω"}';
const _b = '{"state":"B"}';
const _sentence = '<p>Stand des interaktiven Elements dieser Aufgabe. Bitte nicht verändern.</p>';

String _saved(String state) => '$_sentence<pre>${encodeSubmissionState(state)}</pre>';

/// Reports from the sandboxed element as well: `no-cors` needs no origin.
const _report = 'function report(kind, value) { fetch("ADDRESS/report", { method: "POST", mode: "no-cors", '
    'body: JSON.stringify([kind, value]) }); }';

/// Watches the page: warnings and hints, the content of the field, and any
/// form that is sent.
const _probe = '''
addEventListener("submit", function () { report("sent", ""); }, true);
new MutationObserver(function (all) { all.forEach(function (m) { m.addedNodes.forEach(function (n) {
  if (n.classList && n.classList.contains("alert")) { report(n.className, n.textContent); } }); }); })
  .observe(document, { childList: true, subtree: true });
addEventListener("load", function () { setTimeout(function () {
  var area = document.querySelector("textarea"), box = document.querySelector("[name=submissionstatement]");
  var editor = window.tinyMCE && window.tinyMCE.get(area.id);
  report("page", { action: new URLSearchParams(location.search).get("action"), box: box ? box.checked : null,
    field: area ? (editor ? editor.getContent() : area.value) : null, kept: Object.keys(sessionStorage) });
}, 300); });''';

class _Site {
  _Site._(this._server);

  final HttpServer _server;
  final _reports = <(String, Object?)>[];
  final _arrived = StreamController<void>.broadcast();
  Process? _browser;
  Directory? _profile;

  /// Code that runs in the element when the page answers it.
  String onLoad = '';

  /// Code in the page before everything else.
  String before = '';
  String Function(String intro) view = (intro) => assignViewPage(intro);
  String Function(String intro) edit = (intro) => assignEditPage(intro);
  String frames = elementFrame;

  String get address => 'http://127.0.0.1:${_server.port}';

  static Future<_Site> start() async {
    final site = _Site._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    site._server.listen(site._answer);
    return site;
  }

  Future<void> _answer(HttpRequest r) async {
    if (r.uri.path == '/report') {
      final [kind, value] = jsonDecode(await utf8.decodeStream(r)) as List;
      _reports.add(('$kind', value));
      _arrived.add(null);
      await r.response.close();
      return;
    }
    final report = _report.replaceFirst('ADDRESS', address);
    final String html;
    if (r.uri.path.endsWith(elementFile)) {
      html = channelElement('$report\naddEventListener("message", function (e) {'
          'report("element", { state: e.data.state, canSubmit: e.data.canSubmit }); $onLoad });');
    } else if (r.uri.path == '/mod/assign/view.php') {
      final intro = insertSubmissionBlock(frames.replaceAll('@@PLUGINFILE@@/', '/pluginfile.php/'));
      final page = r.uri.queryParameters['action'] == 'editsubmission' ? edit(intro) : view(intro);
      html = page.replaceFirst('<head>', '<head><script>$report\n$_probe\n$before</script>');
    } else {
      r.response.statusCode = HttpStatus.notFound;
      await r.response.close();
      return;
    }
    r.response.headers.contentType = ContentType.html;
    r.response.write(html);
    await r.response.close();
  }

  Future<void> open({String query = ''}) async {
    final profile = _profile = Directory.systemTemp.createTempSync('moocp_block_');
    _browser = await Process.start(Platform.environment['MOOCP_BROWSER_PIPE']!, [
      '--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check', '--disable-extensions', //
      '--no-sandbox', '--user-data-dir=${profile.path}',
      '$address/mod/assign/view.php?id=$assignCmid$query',
    ]);
    unawaited(_browser!.stdout.drain<void>());
    unawaited(_browser!.stderr.drain<void>());
  }

  List<Object?> all(String kind) => [for (final (k, v) in _reports) if (k == kind) v];

  /// Waits until [count] reports of [kind] are there and gives the last one.
  Future<Object?> wait(String kind, {int count = 1}) async {
    while (all(kind).length < count) {
      await _arrived.stream.first.timeout(const Duration(seconds: 25),
          onTimeout: () => fail('no report "$kind" ($count); there are $_reports'));
    }
    return all(kind)[count - 1];
  }

  Future<void> stop() async {
    _browser?.kill();
    await _browser?.exitCode;
    await _server.close(force: true);
    // The helper processes of the browser let go of the profile a little later.
    for (var i = 0; i < 40 && (_profile?.existsSync() ?? false); i++) {
      try {
        _profile!.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }
}

late _Site _site;

Map<String, Object?> _load(String? state, {required bool canSubmit}) => {'state': state, 'canSubmit': canSubmit};

/// The kept state as the block puts it into the tab.
String _keep(String state, {String? before}) =>
    'sessionStorage.setItem("moocp-abgabe-$assignCmid-$assignUserId", ${jsonEncode(jsonEncode({
          'token': encodeSubmissionState(state),
          'before': before == null ? null : encodeSubmissionState(before),
        }))});';

/// Hands in [state] once, on the assignment page.
String _handInOnce(String state) => 'if (!window.done) { window.done = 1; handIn(${jsonEncode(state)}); }';

Future<Map<String, Object?>> _page({int count = 1}) async =>
    (await _site.wait('page', count: count) as Map).cast<String, Object?>();

void main() {
  final browser = Platform.environment['MOOCP_BROWSER_PIPE'];

  group('submission block', () {
    setUp(() async => _site = await _Site.start());
    tearDown(() => _site.stop());

    test('gives a new learner no state and the right to hand in', () async {
      await _site.open();
      expect(await _site.wait('element'), _load(null, canSubmit: true));
      expect(_site.all('alert alert-warning'), isEmpty);
    });

    test('restores the saved state, also next to a shortened text and with a link as button', () async {
      _site.view = (intro) => assignViewPage(intro, saved: _saved(_a), shortened: true, link: true);
      await _site.open();
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      expect(_site.all('alert alert-warning'), isEmpty);
    });

    test('restores after the final submission, without the right to hand in', () async {
      _site.view = (intro) => assignViewPage(intro, saved: _saved(_a), canEdit: false);
      await _site.open();
      expect(await _site.wait('element'), _load(_a, canSubmit: false));
    });

    test('says that a damaged state is damaged and loads nothing', () async {
      _site.view = (intro) => assignViewPage(intro, saved: _saved(_a).replaceFirst('eyJ', 'eyK'));
      await _site.open();
      expect(await _site.wait('element'), _load(null, canSubmit: true));
      expect(await _site.wait('alert alert-warning'), contains('beschädigt'));
    });

    for (final editor in [EditorKind.none, EditorKind.tiny]) {
      test('carries the state into the field and sends nothing itself (editor: ${editor.name})', () async {
        _site
          ..onLoad = 'if (!e.data.state) { ${_handInOnce(_a)} }'
          ..edit = (intro) => assignEditPage(intro, editor: editor);
        await _site.open();
        expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true), reason: 'the restarted element');
        expect(await _site.wait('alert alert-info'), contains('noch nicht gespeichert'));
        final page = _site.all('page').cast<Map>().where((p) => p['action'] == 'editsubmission').firstOrNull ??
            await _page(count: _site.all('page').length + 1);
        expect(page['field'], _saved(_a));
        expect(page['box'], isFalse, reason: 'never ticks the submission statement');
        expect(_site.all('sent'), isEmpty);
        expect(_site.all('alert alert-warning'), isEmpty);
      });
    }

    test('on the edit page a later state replaces the entered one', () async {
      _site
        ..onLoad = _handInOnce(_b)
        ..edit = (intro) => assignEditPage(intro, field: _saved(_a), editor: EditorKind.none);
      _site.before = 'addEventListener("load", function () { setTimeout(function () {'
          'report("later", document.querySelector("textarea").value); }, 1500); });';
      await _site.open(query: '&action=editsubmission');
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      expect(await _site.wait('later'), _saved(_b));
    });

    for (final yes in [true, false]) {
      test('asks before it replaces foreign text: ${yes ? 'yes' : 'no'}', () async {
        _site
          ..before = '${_keep(_a)} window.confirm = function (t) { report("asked", t); return $yes; };'
          ..edit = (intro) => assignEditPage(intro, field: '<p>Mein Text</p>');
        await _site.open(query: '&action=editsubmission');
        expect(await _site.wait('asked'), contains('ersetzen'));
        expect((await _page())['field'], yes ? _saved(_a) : '<p>Mein Text</p>');
        expect(await _site.wait('element'), _load(_a, canSubmit: true), reason: 'the work stays in the element');
      });
    }

    test('does not ask when the field holds what was saved before', () async {
      _site
        ..before = '${_keep(_b, before: _a)} window.confirm = function (t) { report("asked", t); return false; };'
        ..edit = (intro) => assignEditPage(intro, field: _saved(_a));
      await _site.open(query: '&action=editsubmission');
      expect((await _page())['field'], _saved(_b));
      expect(_site.all('asked'), isEmpty);
    });

    test('forgets the kept state once it is saved, and what others left in the tab', () async {
      _site
        ..before = '${_keep(_a)} sessionStorage.setItem("moocp-abgabe-$assignCmid-7", "x");'
        ..view = (intro) => assignViewPage(intro, saved: _saved(_a));
      await _site.open();
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      expect((await _page())['kept'], isEmpty);
    });

    test('brings back an entered state that was never saved', () async {
      _site
        ..before = _keep(_b, before: _a)
        ..view = (intro) => assignViewPage(intro, saved: _saved(_a));
      await _site.open();
      expect(await _site.wait('element'), _load(_b, canSubmit: true));
    });

    test('a state saved elsewhere in the meantime wins', () async {
      _site
        ..before = _keep(_b)
        ..view = (intro) => assignViewPage(intro, saved: _saved(_a));
      await _site.open();
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
    });

    group('warns once and changes nothing', () {
      Future<void> warned() async {
        expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
        expect(_site.all('alert alert-warning'), hasLength(1));
        expect(_site.all('sent'), isEmpty);
      }

      test('when the table is missing', () async {
        _site.view = (intro) => assignViewPage(intro, table: false);
        await _site.open();
        expect(await _site.wait('element'), _load(null, canSubmit: false));
        await warned();
      });

      test('when the field is missing', () async {
        _site
          ..before = _keep(_a)
          ..edit = (intro) => assignEditPage(intro, withField: false);
        await _site.open(query: '&action=editsubmission');
        await warned();
      });

      test('when the page does not say who is there', () async {
        _site.view = (intro) => assignViewPage(intro, ids: false);
        await _site.open();
        await warned();
        expect(_site.all('element'), isEmpty);
      });

      test('when the editor loses the state', () async {
        _site
          ..before = _keep(_a)
          ..edit = (intro) => assignEditPage(intro, editor: EditorKind.forgetful);
        await _site.open(query: '&action=editsubmission');
        await warned();
      });
    });

    test('stays silent where there is no form and no submission, as for a teacher', () async {
      _site.view = (intro) => assignViewPage(intro, canEdit: false, table: false);
      await _site.open();
      await _page();
      expect(_site.all('element'), isEmpty);
      expect(_site.all('alert alert-warning'), isEmpty);
    });

    test('does not touch the submission of another person', () async {
      _site
        ..onLoad = _handInOnce(_b)
        ..edit = (intro) => assignEditPage(intro, field: _saved(_a));
      await _site.open(query: '&action=editsubmission&userid=7');
      expect((await _page())['field'], _saved(_a));
      expect(_site.all('element'), isEmpty);
    });

    test('talks to one sandboxed frame only', () async {
      _site.frames = '${elementFrame.replaceFirst(' sandbox="allow-scripts"', '')}$elementFrame$elementFrame';
      await _site.open();
      await _site.wait('element');
      await _page();
      expect(_site.all('element'), hasLength(1));
    });
  }, skip: browser == null ? 'MOOCP_BROWSER_PIPE nicht gesetzt' : false);
}
