// Runs the submission block (E52) in a real browser (Edge, Chrome or Chromium)
// against constructed pages (hilfen/assign_pages.dart -- what they do not prove
// is said there). Only on request, like browser_pipe_integration_test.dart:
//   MOOCP_BROWSER_PIPE=/path/to/browser flutter test test/submission_block_browser_test.dart
// The pages come from a server on this computer; nothing goes to a Moodle.
//
// The page and the element report what happens with a request each; a test
// waits for the reports it needs. Clicks come from the browser itself, so that
// they count as clicks of a person (navigator.userActivation).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_pipe.dart';
import 'package:moocp/moodle/submission_block.dart';
import 'package:moocp/plattform/browser_start.dart';
import 'package:moocp/plattform/plattform.dart';

import 'hilfen/assign_pages.dart';
import 'hilfen/submission_state.dart';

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
  BrowserProzess? _browser;
  late CdpSitzung _tab;
  Directory? _profile;

  /// Code that runs in the element when the page answers it.
  String onLoad = '';

  /// Code of the button in the element.
  String onClick = 'handIn(${jsonEncode(_a)})';

  /// Code in the page before everything else.
  String before = '';
  String Function(String intro) view = (intro) => assignViewPage(intro);
  String Function(String intro) edit = (intro) => assignEditPage(intro);
  String frames = elementFrame;

  /// Holds the element back until it completes, so that the block starts first.
  Future<void>? elementAfter;

  /// Holds the edit form back, so that the page before it stays for a while.
  Future<void>? editAfter;

  /// Holds the answer to the saved edit form back.
  Future<void>? saveAfter;

  /// The online text of the last sent edit form.
  String? posted;

  /// The questions of the browser before a page was left; each is answered with
  /// „leave“, or with „stay“ if [stay].
  final dialogs = <String>[];
  bool stay = false;

  /// Holds the image `/late.svg` back.
  Future<void>? imageAfter;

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
    if (r.uri.path == '/late.svg') {
      await imageAfter;
      r.response.headers.contentType = ContentType('image', 'svg+xml');
      r.response.write('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="300"/>');
      await r.response.close();
      return;
    }
    final report = _report.replaceFirst('ADDRESS', address);
    final String html;
    if (r.uri.path.endsWith(elementFile)) {
      await elementAfter;
      html = channelElement('$report\nreport("loaded", "");\nvar button = document.createElement("button");'
          'button.style = "position:absolute;left:0;top:0;width:100px;height:60px"; document.body.append(button);'
          'button.onclick = function () { report("pressed", ""); $onClick; };'
          'addEventListener("message", function (e) {'
          'report("element", { state: e.data.state, canSubmit: e.data.canSubmit }); $onLoad });');
    } else if (r.uri.path == '/mod/assign/view.php') {
      final intro = insertSubmissionBlock(frames.replaceAll('@@PLUGINFILE@@/', '/pluginfile.php/'));
      if (r.method == 'POST') {
        posted = Uri.splitQueryString(await utf8.decodeStream(r))['onlinetext_editor[text]'];
        await saveAfter;
      }
      final editing = r.uri.queryParameters['action'] == 'editsubmission';
      if (editing) await editAfter;
      final page = editing ? edit(intro) : view(intro);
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
    final folder = _profile = Directory.systemTemp.createTempSync('moocp_block_');
    final profile = await browserStarter.profilAnlegen(folder.path);
    final browser = _browser = await browserStarter.starten(Platform.environment['MOOCP_BROWSER_PIPE']!, [
      '--headless=new', '--remote-debugging-pipe', '--user-data-dir=${profile.path}', '--disable-gpu', //
      '--no-first-run', '--no-default-browser-check', '--disable-extensions', '--no-sandbox', 'about:blank',
    ], profile);
    final pipe = CdpPipe(browser.eingang, browser.senden);
    Map? target;
    while (target == null) {
      final all = (await pipe.senden('Target.getTargets'))['targetInfos'] as List;
      target = all.cast<Map>().where((t) => t['type'] == 'page').firstOrNull;
      if (target == null) await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final session = await pipe.senden('Target.attachToTarget', {'targetId': target['targetId'], 'flatten': true});
    _tab = pipe.sitzung('${session['sessionId']}');
    _tab.ereignisse.where((e) => e['method'] == 'Page.javascriptDialogOpening').listen((e) {
      dialogs.add('${(e['params'] as Map)['type']}');
      unawaited(_tab.senden('Page.handleJavaScriptDialog', {'accept': !stay}));
    });
    await _tab.senden('Page.enable');
    await goTo(query);
  }

  Future<void> reload() => _tab.senden('Page.reload');

  /// Opens the page with [query] in the same tab.
  Future<void> goTo(String query) =>
      _tab.senden('Page.navigate', {'url': '$address/mod/assign/view.php?id=$assignCmid$query'});

  /// The value of [js] in the page.
  Future<Object?> value(String js) async =>
      ((await _tab.senden('Runtime.evaluate', {'expression': js, 'returnByValue': true}))['result'] as Map)['value'];

  /// Waits until [js] is true in the page.
  Future<void> until(String js) async {
    for (var i = 0; i < 100; i++) {
      if (await value(js) == true) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('never true: $js; there are $_reports');
  }

  /// Presses the button in the frame number [index] as a person would.
  Future<void> press({int index = 0}) async {
    await value('document.querySelectorAll("iframe")[$index].scrollIntoView({ block: "center" })');
    final rect = jsonDecode('${await value('JSON.stringify((function (r) { return [r.left, r.top]; })'
        '(document.querySelectorAll("iframe")[$index].getBoundingClientRect()))')}') as List;
    // The browser drops clicks until it has painted the page once.
    final before = all('pressed').length;
    for (var i = 0; i < 10; i++) {
      for (final type in ['mousePressed', 'mouseReleased']) {
        await _tab.senden('Input.dispatchMouseEvent', {
          'type': type, 'x': (rect[0] as num) + 40, 'y': (rect[1] as num) + 30, 'button': 'left', 'clickCount': 1, //
        });
      }
      for (var k = 0; k < 20; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (all('pressed').length > before) return;
      }
    }
    fail('the click did not reach the element; there are $_reports');
  }

  /// Clicks, as a person would, the button [label] of the hint over the element.
  Future<void> choose(String label) => click(_buttonIn(_hint, label));

  /// Clicks, as a person would, what [button] gives in the page, after the time
  /// in which the block holds back presses that follow a hand-in.
  Future<void> click(String button) async {
    await _pause(800);
    await clickNow(button);
  }

  /// The same at once, as the second click of a double click comes.
  Future<void> clickNow(String button) async {
    await value('$button.scrollIntoView({ block: "center" })');
    await tap(await point(button));
  }

  /// The middle of what [element] gives in the page.
  Future<List<Object?>> point(String element) async => jsonDecode('${await value('JSON.stringify((function (r) { return '
      '[r.left + r.width / 2, r.top + r.height / 2]; })($element.getBoundingClientRect()))')}') as List;

  /// A click at [at], which also reaches the page while it is on its way
  /// elsewhere and answers nothing else.
  Future<void> tap(List<Object?> at) async {
    for (final type in ['mousePressed', 'mouseReleased']) {
      await _tab.senden('Input.dispatchMouseEvent', {'type': type, 'x': at[0], 'y': at[1], 'button': 'left', 'clickCount': 1});
    }
  }

  /// Presses Enter, as a person on the button that has the focus.
  Future<void> enter() async {
    await _tab.senden('Input.dispatchKeyEvent',
        {'type': 'keyDown', 'key': 'Enter', 'text': '\r', 'windowsVirtualKeyCode': 13});
    await _tab.senden('Input.dispatchKeyEvent', {'type': 'keyUp', 'key': 'Enter', 'windowsVirtualKeyCode': 13});
  }

  Future<void> key(String name, int code, {bool shift = false}) async {
    for (final type in ['keyDown', 'keyUp']) {
      await _tab.senden('Input.dispatchKeyEvent', 
          {'type': type, 'key': name, 'windowsVirtualKeyCode': code, 'modifiers': shift ? 8 : 0});
    }
  }

  /// Whether the page would ask before it is left, as the page itself reports it
  /// ([_watchAsking]): the browser holds back questions from outside while a
  /// navigation is pending.
  Future<void> reportsAsking(bool asks) async {
    // The second report from now on was certainly made after this call.
    var seen = all('asks').length + 1;
    for (var i = 0; i < 100; i++) {
      final reports = all('asks');
      if (reports.length > seen && reports.last == asks) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('never reported asking=$asks; there are $_reports');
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
    await _browser?.beenden();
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

/// The hint of the block over the element, and whether one lies on the frame
/// number [index] so that a click in the middle of it does not reach the element.
const _hint = 'document.querySelector(".moocp-submission-hint")';
const _noHint = '$_hint === null';

/// Whether the note that says the state is entered is gone.
const _noNote = 'document.querySelector(".alert-info") === null';
String _covers([int index = 0]) => '(function (p, f) { if (!p) return false; f.scrollIntoView({ block: "center" });'
    'var a = p.getBoundingClientRect(), b = f.getBoundingClientRect();'
    'return Math.abs(a.left - b.left) < 1 && Math.abs(a.top - b.top) < 1 && Math.abs(a.width - b.width) < 1 &&'
    'Math.abs(a.height - b.height) < 1 && p.contains(document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2)); })'
    '($_hint, document.querySelectorAll("iframe")[$index])';

String _buttonIn(String within, String label) => 'Array.from($within.querySelectorAll("button")).find(function (b) '
    '{ return b.textContent === ${jsonEncode(label)}; })';

/// The button of the block with [label]; undefined if there is none.
String _button(String label) => _buttonIn('document', label);

/// The button of the block for the large view, the strip of that view, and
/// whether the frame fills the window below the strip, both on top.
final _enlarge = _button('Großansicht');
const _strip = 'document.querySelector("[aria-label=Großansicht]")';
const _noStrip = '$_strip === null';
const _fills = '(function (s, f) { if (!s) return false; var a = f.getBoundingClientRect(), b = s.getBoundingClientRect(), '
    'w = document.documentElement.clientWidth, h = document.documentElement.clientHeight; '
    'return b.top === 0 && b.height > 0 && a.left === 0 && Math.abs(a.top - b.bottom) < 1 && Math.abs(a.width - w) < 1 && '
    'Math.abs(a.bottom - h) < 1 && s.contains(document.elementFromPoint(10, b.height / 2)) && '
    'document.elementFromPoint(w / 2, h / 2) === f; })($_strip, document.querySelector("iframe"))';
const _saveInView = '(function (r) { return r.top >= 0 && r.bottom <= innerHeight; })'
    '(document.querySelector("[name=submitbutton]").getBoundingClientRect())';
const _saveButton = 'document.querySelector("[name=submitbutton]")';

/// The alert that offers a state never saved.
const _offer = 'Array.from(document.querySelectorAll(".alert")).find(function (e) '
    '{ return e.textContent.indexOf("Zuletzt wurde") >= 0 && e.querySelector("button") !== null; })';
const _noOffer = '$_offer === undefined';
const _keptKeys = 'Object.keys(sessionStorage).length';

Map<String, Object?> _load(String? state, {required bool canSubmit}) => {'state': state, 'canSubmit': canSubmit};

/// The kept state as the block puts it into the tab.
String _keep(String state, {String? before}) =>
    'sessionStorage.setItem("moocp-abgabe-$assignCmid-$assignUserId", ${jsonEncode(jsonEncode({
          'token': encodeSubmissionState(state),
          'before': [before == null ? null : encodeSubmissionState(before)],
        }))});';

const _watchAsking = 'setInterval(function () { var e = new Event("beforeunload", { cancelable: true }); '
    'dispatchEvent(e); report("asks", e.defaultPrevented); }, 200);';

/// What stands in the field, and a pause longer than the block's own checks need.
const _field = 'document.querySelector("textarea").value';
Future<void> _pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
String _handIn(String state) => 'handIn(${jsonEncode(state)})';

/// Reports what the element has sent once the block has seen it: the listener of
/// the test stands before that of the block, and both run in one go.
const _watchMessages = 'addEventListener("message", function (e) { var d = e.data; '
    'if (d && d.type === "changes") { report("changes", d.open); } '
    'if (d && d.type === "submit") { report("handed", d.state); } });';

/// As Moodle's core_form/submit does: the save button is dead once the page is
/// about to be left.
const _disablesOnLeaving = 'addEventListener("beforeunload", function () { '
    'document.querySelector("[name=submitbutton]").disabled = true; });';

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

    for (final editor in [EditorKind.none, EditorKind.tiny, EditorKind.late]) {
      test('carries the state into the field and sends nothing itself (editor: ${editor.name})', () async {
        _site.edit = (intro) => assignEditPage(intro, editor: editor);
        await _site.open();
        await _site.wait('element');
        await _site.press();
        expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true), reason: 'the restarted element');
        expect(await _site.wait('alert alert-info'), contains('noch nicht gespeichert'));
        const content = '(window.tinyMCE ? window.tinyMCE.get("id_onlinetext_editor").getContent() : $_field)';
        await _site.until('$content === ${jsonEncode(_saved(_a))}');
        expect(await _site.value('document.querySelector("[name=submissionstatement]").checked'), isFalse,
            reason: 'never ticks the submission statement');
        await _pause(6000);
        expect(await _site.value(content), _saved(_a));
        expect(_site.all('sent'), isEmpty);
        expect(_site.all('alert alert-warning'), isEmpty);
      });
    }

    test('does nothing without a click', () async {
      _site.onLoad = _handIn(_b);
      await _site.open();
      await _site.wait('element');
      await _pause(1500);
      expect(await _site.value('location.search'), isNot(contains('editsubmission')));
      expect(await _site.value('Object.keys(sessionStorage).length'), 0);
    });

    test('takes one state while it opens the form', () async {
      _site.onClick = '${_handIn(_a)}; ${_handIn(_b)}';
      await _site.open();
      await _site.wait('element');
      await _site.press();
      expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true));
    });

    test('on the edit page the last state counts, without a false alarm and without a question after a reload', () async {
      _site
        ..before = 'window.confirm = function (t) { report("asked", t); return false; };'
        ..onClick = 'window.n = (window.n || 0) + 1; n === 1 ? handIn("eins") : handIn("zwei")'
        ..edit = (intro) => assignEditPage(intro, field: _saved(_a));
      await _site.open(query: '&action=editsubmission');
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved('eins'))}');
      await _pause(2000);
      await _site.choose('Weiter bearbeiten');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved('zwei'))}');
      await _pause(5000);
      expect(_site.all('alert alert-warning'), isEmpty);
      await _site.reload();
      expect(await _site.wait('element', count: 2), _load('zwei', canSubmit: true));
      expect(await _site.value(_field), _saved('zwei'));
      expect(_site.all('asked'), isEmpty);
      expect(_site.dialogs, ['beforeunload'], reason: 'entered and not saved');
    });

    test('asks once for the same state', () async {
      _site
        ..before = 'window.confirm = function (t) { report("asked", t); return false; };'
        ..edit = (intro) => assignEditPage(intro, field: '<p>Mein Text</p>');
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.press();
      await _site.wait('asked');
      expect(await _site.wait('alert alert-info'), contains('nicht verändert'));
      await _pause(800);
      await _site.press();
      await _pause(500);
      expect(_site.all('asked'), hasLength(1));
      expect(await _site.value(_field), '<p>Mein Text</p>');
      await _site.value('$_field = ""');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved(_a))}');
    });

    test('a refusal at the start also holds when the field has another valid state', () async {
      _site
        ..before = '${_keep(_b, before: _a)} window.confirm = function (t) { report("asked", t); return false; };'
        ..onClick = _handIn(_b)
        ..edit = (intro) => assignEditPage(intro, field: _saved('anderer'));
      await _site.open(query: '&action=editsubmission');
      await _site.wait('asked');
      expect(await _site.wait('element'), _load(_b, canSubmit: true));
      await _pause(800);
      await _site.press();
      await _pause(500);
      expect(await _site.value(_field), _saved('anderer'));
      expect(_site.all('asked'), hasLength(1));
      await _site.value('$_field = ""');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved(_b))}');
    });

    test('shows the way to saving at the button of Moodle, before the element has registered, and never presses it',
        () async {
      final element = Completer<void>();
      _site
        ..elementAfter = element.future
        ..before = _keep(_a);
      await _site.open(query: '&action=editsubmission');
      expect(await _site.wait('alert alert-info'),
          allOf(contains('noch nicht gespeichert'), contains('„Änderungen sichern“')));
      expect(_site.all('element'), isEmpty);
      expect(await _site.value('document.querySelector(".alert-info").nextElementSibling.dataset.groupname'), 'buttonar');
      // The only frame is the element, so the hint need not wait for it.
      expect(await _site.value('$_hint !== null'), isTrue);
      await _site.until('(function (r) { return r.top >= 0 && r.bottom <= innerHeight; })'
          '(document.querySelector("[name=submitbutton]").getBoundingClientRect())');
      element.complete();
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      expect(_site.all('sent'), isEmpty);
    });

    test('shows the hint above the element where the save button is not recognised', () async {
      _site
        ..before = _keep(_a)
        ..edit = (intro) => assignEditPage(intro, saveButton: false);
      await _site.open(query: '&action=editsubmission');
      expect(await _site.wait('alert alert-info'), contains('Knöpfen von Moodle'));
      await _site.wait('element');
      // The note, then the button for the large view, then the frame.
      expect(await _site.value('document.querySelector(".alert").nextElementSibling.nextElementSibling.tagName'), 'IFRAME');
      expect(await _site.value(_noHint), isTrue, reason: 'there is no button it could name');
    });

    test('lays a hint over the element, gone on request and back with the next hand-in', () async {
      // Hand in, register again as a restarted element does, hand in.
      _site.onClick = 'window.n = (window.n || 0) + 1; if (n === 2) { register(); } else { handIn("stand " + n); }';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      expect(await _site.value(_noHint), isTrue, reason: 'nothing is entered yet');
      await _site.press();
      await _site.until(_covers());
      expect(await _site.value('$_hint.textContent'),
          allOf(contains('noch nicht gespeichert'), contains('„Änderungen sichern“')));
      expect(await _site.value('Array.from($_hint.querySelectorAll("button")).map(function (b) { return b.type; }).join()'),
          'button,button');
      await _site.choose('Weiter bearbeiten');
      await _site.until(_noHint);
      expect(await _site.value('document.activeElement.tagName'), 'IFRAME');
      await _site.press();
      await _site.wait('element', count: 2);
      expect(await _site.value(_noHint), isTrue, reason: 'closed stays closed until the next hand-in');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved('stand 3'))}');
      await _site.until(_covers());
      expect(await _site.value('document.querySelectorAll(".moocp-submission-hint").length'), 1);
      expect(_site.all('sent'), isEmpty);
    });

    test('leads from the hint to the save button and never presses it', () async {
      const inView = '(function (r) { return r.top >= 0 && r.bottom <= innerHeight; })'
          '(document.querySelector("[name=submitbutton]").getBoundingClientRect())';
      _site.before = _keep(_a);
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(inView);
      // The person has moved on and scrolled back up to the element.
      await _site.value('dispatchEvent(new Event("blur")); scrollTo(0, 0)');
      expect(await _site.value(inView), isFalse);
      await _site.choose('Nach unten zum Speichern');
      await _site.until(inView);
      await _pause(500);
      expect(_site.all('sent'), isEmpty);
      // The keyboard goes along: the note in front of the button, from there one step of Tab.
      expect(await _site.value('document.activeElement === document.querySelector(".alert-info")'), isTrue);
      expect(await _site.value('document.activeElement.nextElementSibling.dataset.groupname'), 'buttonar');
      expect(await _site.value('$_hint !== null'), isTrue, reason: 'still due until it is saved or closed');
    });

    test('keeps the hint on the element when the frame changes and something appears above it', () async {
      _site.before = _keep(_a);
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(_covers());
      await _site.value('var f = document.querySelector("iframe"); f.style.width = "500px"; f.style.height = "320px"');
      await _site.until(_covers());
      await _site.value('var f = document.querySelector("iframe"), d = document.createElement("div");'
          'd.style.height = "90px"; f.before(d)');
      await _site.until(_covers());
    });

    test('lays the hint on the frame that registers, not on another one', () async {
      _site
        ..before = _keep(_a)
        ..frames = '<iframe sandbox="allow-scripts" srcdoc="zz"></iframe>$elementFrame';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(_covers(1));
    });

    test('takes the hint back for good when the editor loses the state', () async {
      _site
        ..before = _keep(_a)
        ..onClick = 'register()'
        ..edit = (intro) => assignEditPage(intro, editor: EditorKind.forgetful);
      await _site.open(query: '&action=editsubmission');
      await _site.wait('alert alert-warning');
      await _site.until(_noHint);
      await _site.until(_noNote);
      await _site.press();
      await _site.wait('element', count: 2);
      expect(await _site.value(_noHint), isTrue);
    });

    test('takes the note at the save button back when the state is lost long after the hint was closed', () async {
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.press();
      await _site.until(_covers());
      await _site.choose('Weiter bearbeiten');
      // Past the one check the block makes after entering the state.
      await _pause(5000);
      expect(await _site.value(_noNote), isFalse);
      await _site.value('$_field = ""');
      await _site.until(_noNote);
      expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
    });

    test('takes the line above the element back when the state is lost and no save button is recognised', () async {
      _site
        ..before = _keep(_a)
        ..edit = (intro) => assignEditPage(intro, saveButton: false);
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _pause(5000);
      expect(await _site.value(_noNote), isFalse);
      await _site.value('$_field = ""');
      await _site.until(_noNote);
      expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
    });

    test('watches the field with one timer, as long as something says that the state is entered', () async {
      const timers = 'window.timers.size';
      _site
        ..before = 'window.timers = new Set(); (function (set, clear) {'
            'window.setInterval = function (f, ms) { var id = set(f, ms); window.timers.add(id); return id; };'
            'window.clearInterval = function (id) { window.timers.delete(id); clear(id); };'
            '})(window.setInterval.bind(window), window.clearInterval.bind(window));'
        ..onClick = 'handIn("stand 1"); handIn("stand 2")';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      expect(await _site.value(timers), 0, reason: 'nothing is entered yet');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved('stand 2'))}');
      expect(await _site.value(timers), 1);
      await _site.choose('Weiter bearbeiten');
      await _site.until(_noHint);
      expect(await _site.value(timers), 1, reason: 'the note at the save button is still there');
      // The page is left, and brought back by the browser.
      expect(await _site.value('dispatchEvent(new PageTransitionEvent("pagehide", { persisted: true })), $timers'), 0);
      expect(await _site.value('dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })), $timers'), 1);
      await _site.value('$_field = ""');
      await _site.until('$timers === 0');
      expect(await _site.value(_noNote), isTrue);
    });

    /// Whether what stands after the description's element is below the hint,
    /// and the description, which Moodle lets scroll, has nothing to scroll.
    const roomMade = '(function (p, a) { if (!p) return false; var box = a.closest(".no-overflow");'
        'return a.getBoundingClientRect().top >= p.getBoundingClientRect().bottom - 1 && '
        'box.scrollHeight <= box.clientHeight + 1; })($_hint, document.getElementById("after"))';
    const after = '<p id="after">ZZ danach</p><style>.no-overflow { overflow: auto; }</style>';

    test('makes room for a hint that needs more than a small frame has', () async {
      _site
        ..before = _keep(_a)
        ..frames = '${elementFrame.replaceFirst('height="200"', 'width="220" height="60"')}$after';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(roomMade);
      await _site.choose('Weiter bearbeiten');
      await _site.until('document.getElementById("after").getBoundingClientRect().top - '
          'document.querySelector("iframe").getBoundingClientRect().bottom < 40');
    });

    test('lays the hint over a frame that stands in a paragraph', () async {
      _site
        ..before = _keep(_a)
        ..frames = '<p>$elementFrame</p>$after';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(_covers());
      expect(await _site.value(roomMade), isTrue);
    });

    test('shows no hint over a frame without a size, and shows it once it has one', () async {
      _site
        ..before = _keep(_a)
        ..frames = '${elementFrame.replaceFirst('height="200"', 'style="width: 0; height: 0; border: 0"')}$after';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _pause(500);
      expect(await _site.value('$_hint.getClientRects().length'), 0);
      expect(await _site.value('$_hint.parentElement.offsetHeight'), 0);
      await _site.value('var f = document.querySelector("iframe"); f.style.width = "300px"; f.style.height = "200px"');
      await _site.until(_covers());
    });

    test('follows a frame that an image arriving late moves', () async {
      final image = Completer<void>();
      _site
        ..before = _keep(_a)
        ..imageAfter = image.future
        ..frames = '<p><img src="/late.svg" alt="">$elementFrame</p>';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.until(_covers());
      image.complete();
      await _site.until('document.querySelector("img").width === 200');
      await _site.until(_covers());
    });

    for (final (cause, what) in [
      ('a second element registers', 'var f = document.querySelector("iframe"); f.after(f.cloneNode()); true'),
      ('the browser brings the page back', 'dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))'),
      ('the field is emptied long after the hand-in', '$_field = ""'),
    ]) {
      test('takes the hint back when $cause', () async {
        _site.before = _keep(_a);
        await _site.open(query: '&action=editsubmission');
        await _site.wait('element');
        await _site.until(_covers());
        // Past the one check the block makes after entering the state.
        await _pause(5000);
        await _site.value(what);
        await _site.until(_noHint);
        if (what != '$_field = ""') return;
        await _site.until(_noNote);
        expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
        final notes = _site.all('alert alert-info').length;
        await _site.press();
        expect(await _site.wait('alert alert-info', count: notes + 1), contains('„Änderungen sichern“'));
      });
    }

    test('checks a state that stood in the field already, as one it entered', () async {
      // As a browser restores a form: the field holds the state, the server sent none.
      _site
        ..before = '${_keep(_a)} document.addEventListener("DOMContentLoaded", function () { '
            'document.querySelector("textarea").value = ${jsonEncode(_saved(_a))}; });'
        ..edit = (intro) => assignEditPage(intro, editor: EditorKind.forgetful);
      await _site.open(query: '&action=editsubmission');
      expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
      await _site.until(_noHint);
    });

    test('shows no hint over the element where nothing was entered', () async {
      _site
        ..view = ((intro) => assignViewPage(intro, saved: _saved(_a)))
        ..edit = (intro) => assignEditPage(intro, field: _saved(_a));
      await _site.open();
      expect(await _site.wait('element'), _load(_a, canSubmit: true));
      expect(await _site.value(_noHint), isTrue);
      await _site.goTo('&action=editsubmission');
      expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true));
      expect(await _site.value(_noHint), isTrue);
    });

    /// Whether the browser would ask before the page is left.
    const asks = '(function () { var e = new Event("beforeunload", { cancelable: true }); '
        'dispatchEvent(e); return e.defaultPrevented; })()';
    String report(bool open) => 'parent.postMessage({ moocpSubmission: 1, type: "changes", open: $open }, "*")';

    test('asks before the page is left while the element has changes, and no longer once it says it has none', () async {
      _site.onClick = 'window.n = (window.n || 0) + 1; n === 1 ? ${report(true)} : ${report(false)}';
      await _site.open();
      await _site.wait('element');
      expect(await _site.value(asks), isFalse, reason: 'an element that says nothing, as before');
      await _site.press();
      await _site.until(asks);
      await _site.press();
      await _site.until('!$asks');
    });

    test('stops asking on the way to the form and asks again once the state is in it', () async {
      final form = Completer<void>();
      // Reports changes after handing in as well: the state is on its way, so that must not arm the question again.
      _site
        ..before = _watchAsking
        ..editAfter = form.future
        ..onClick = 'window.n = (window.n || 0) + 1; '
            'if (n === 1) { ${report(true)}; } else { handIn(${jsonEncode(_a)}); ${report(true)}; register(); }';
      await _site.open();
      await _site.wait('element');
      await _site.press();
      await _site.reportsAsking(true);
      await _site.press();
      await _site.wait('element', count: 2);
      // The old page, while the form loads.
      await _site.reportsAsking(false);
      form.complete();
      expect(await _site.wait('element', count: 3), _load(_a, canSubmit: true), reason: 'no question held the page');
      await _site.reportsAsking(true);
      expect(_site.dialogs, isEmpty);
    });

    test('takes messages again and asks as before when the way to the form was stopped', () async {
      final form = Completer<void>();
      addTearDown(form.complete);
      _site
        ..before = _watchAsking
        ..editAfter = form.future
        ..onClick = 'window.n = (window.n || 0) + 1; if (n === 1) { ${report(true)}; } else { handIn(${jsonEncode(_a)}); }';
      await _site.open();
      await _site.wait('element');
      await _site.press();
      await _site.reportsAsking(true);
      await _site.press();
      await _site.reportsAsking(false);
      await _site.reportsAsking(true);
    });

    /// Lets the page wait through the time the block gives the way to the
    /// form, and says whether it asks then.
    Future<Object?> asksAfterTheWindow() async {
      await Future<void>.delayed(const Duration(seconds: 5));
      return _site.all('asks').last;
    }

    for (final (name, during) in [
      ('a second element registers', 'parent.postMessage("zz-clone", "*")'),
      ('the element says that nothing is open any more', report(false)),
    ]) {
      test('does not ask again after a stopped way if $name during it', () async {
        final form = Completer<void>();
        addTearDown(form.complete);
        _site
          ..before = '$_watchAsking addEventListener("message", function (e) { if (e.data !== "zz-clone") return; '
              'var f = document.querySelector("iframe"); f.after(f.cloneNode()); });'
          ..editAfter = form.future
          ..onClick = 'window.n = (window.n || 0) + 1; if (n === 1) { ${report(true)}; } '
              'else { handIn(${jsonEncode(_a)}); $during; }';
        await _site.open();
        await _site.wait('element');
        await _site.press();
        await _site.reportsAsking(true);
        await _site.press();
        await _site.reportsAsking(false);
        expect(await asksAfterTheWindow(), isFalse);
      });
    }

    test('gives a second way to the form its full time', () async {
      final form = Completer<void>();
      addTearDown(form.complete);
      _site
        ..before = '$_watchAsking $_watchMessages addEventListener("message", function (e) { if (e.data === "zz-back") '
            'dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })); });'
        ..editAfter = form.future
        // Back from the first way at once, and two seconds later the second one.
        ..onClick = 'window.n = (window.n || 0) + 1; if (n === 1) { ${report(true)}; } else if (n === 2) { '
            'handIn(${jsonEncode(_a)}); parent.postMessage("zz-back", "*"); } else { handIn(${jsonEncode(_b)}); }';
      await _site.open();
      await _site.wait('element');
      await _site.press();
      await _site.reportsAsking(true);
      await _site.press();
      await _pause(2000);
      await _site.enter();
      expect(await _site.wait('handed', count: 2), _b);
      // The first way would have ended after four seconds, the second ends after six.
      await _pause(3000);
      expect(_site.all('asks').last, isFalse);
    });

    test('asks after a state was entered and not saved, until the field loses it', () async {
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      expect(await _site.value(asks), isFalse, reason: 'nothing is entered');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved(_a))}');
      expect(await _site.value(asks), isTrue);
      await _site.value('$_field = ""');
      await _site.until('!$asks');
    });

    /// The edit page with the state [_a] entered, and the hint closed.
    Future<void> entered() async {
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.press();
      await _site.until(_covers());
      await _site.choose('Weiter bearbeiten');
    }

    test('does not ask when the state is saved with the save button', () async {
      _site.view = (intro) => assignViewPage(intro, saved: _site.posted);
      await entered();
      await _site.click(_saveButton);
      await _site.wait('element', count: 2);
      expect(await _site.value(_keptKeys), 0, reason: 'saved, so nothing is kept');
      expect(_site.posted, _saved(_a));
      expect(_site.dialogs, isEmpty);
      expect(await _site.value(_noOffer), isTrue);
    });

    test('asks again when the sending is stopped, as by a check of the form', () async {
      _site.before = '$_watchAsking addEventListener("submit", function (e) { e.preventDefault(); });';
      await entered();
      await _site.click(_saveButton);
      await _site.wait('sent');
      await _site.reportsAsking(true);
      expect(_site.dialogs, isEmpty);
    });

    test('asks again when the page is still there a while after saving', () async {
      final answer = Completer<void>();
      addTearDown(answer.complete);
      _site
        ..before = _watchAsking
        ..saveAfter = answer.future;
      await entered();
      await _site.click(_saveButton);
      await _site.reportsAsking(false);
      await _site.reportsAsking(true);
      expect(_site.dialogs, isEmpty);
    });

    test('still asks when the form is cancelled', () async {
      await entered();
      await _site.click('document.querySelector("[name=cancel]")');
      await _site.wait('element', count: 2);
      expect(_site.dialogs, ['beforeunload']);
    });

    test('does not save with the second click of a double click that handed in', () async {
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.value('$_enlarge.click()');
      await _site.press();
      await _site.clickNow(_saveButton);
      await _site.until(_noStrip);
      await _pause(500);
      expect(_site.all('sent'), isEmpty);
      await _site.click(_saveButton);
      await _site.wait('element', count: 2);
      expect(_site.posted, _saved(_a));
    });

    test('brings the save button back to life when the person stays', () async {
      _site
        ..before = '$_watchMessages $_disablesOnLeaving'
        ..stay = true
        ..onClick = 'window.n = (window.n || 0) + 1; if (n === 1) { handIn(${jsonEncode(_a)}); } else { ${report(true)}; }';
      await entered();
      await _site.press();
      await _site.wait('changes');
      await _site.click(_saveButton);
      await _site.until('$_saveButton.disabled');
      await _site.until('!$_saveButton.disabled');
      expect(_site.dialogs, ['beforeunload']);
      expect(_site.posted, isNull);
    });

    test('leaves a disabled save button alone where nothing was asked', () async {
      final answer = Completer<void>();
      addTearDown(answer.complete);
      _site
        ..before = 'addEventListener("submit", function () { var button = document.querySelector("[name=submitbutton]"); '
            'setTimeout(function () { button.disabled = true; }); '
            'setTimeout(function () { report("disabled", button.disabled); }, 5000); });'
        ..saveAfter = answer.future;
      await entered();
      await _site.click(_saveButton);
      expect(await _site.wait('disabled'), isTrue);
    });

    test('offers what was handed in while the save before it was on its way', () async {
      final answer = Completer<void>();
      _site
        ..before = _watchMessages
        ..saveAfter = answer.future
        ..view = ((intro) => assignViewPage(intro, saved: _site.posted))
        // Frame and save button in one window: nothing can be asked of the page while the save is on its way.
        ..edit = ((intro) => assignEditPage(intro).replaceFirst('height:1500px', 'height:0'))
        ..onClick = 'window.n = (window.n || 0) + 1; handIn(n === 1 ? ${jsonEncode(_a)} : ${jsonEncode(_b)})';
      await entered();
      await _pause(800);
      final edge = await _site.value('document.querySelector("iframe").getBoundingClientRect().left') as num;
      final save = await _site.point(_saveButton);
      final top = await _site.value('document.querySelector("iframe").getBoundingClientRect().top') as num;
      await _site.tap(save);
      // The button of the element stands in the upper left corner of its frame.
      await _site.tap([edge + 40, top + 30]);
      expect(await _site.wait('handed', count: 2), _b);
      answer.complete();
      expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true));
      expect(await _site.value('$_offer !== undefined'), isTrue);
      expect(await _site.value(_keptKeys), 1);
    });

    test('forgets the entered state when something else is saved over it', () async {
      _site.view = (intro) => assignViewPage(intro, saved: _site.posted);
      await entered();
      await _site.value('$_field = "<p>Mein Text</p>"');
      await _site.until(_noNote);
      await _site.click(_saveButton);
      await _site.wait('element', count: 2);
      expect(await _site.value(_noOffer), isTrue);
      expect(await _site.value(_keptKeys), 0);
    });

    test('asks nothing where the entered state is the saved one, and takes its note back from a page brought back',
        () async {
      _site.edit = (intro) => assignEditPage(intro, field: _saved(_a));
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.press();
      await _site.wait('alert alert-info');
      expect(await _site.value(asks), isFalse);
      await _site.value('dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))');
      expect(await _site.value(_noNote), isTrue);
    });

    test('still asks on saving when the element has changes made after handing in', () async {
      _site.onClick = 'window.n = (window.n || 0) + 1; if (n === 1) { handIn(${jsonEncode(_a)}); } else { ${report(true)}; }';
      _site.before = _watchMessages;
      await entered();
      await _site.press();
      await _site.wait('changes');
      await _site.click(_saveButton);
      await _site.wait('element', count: 2);
      expect(_site.dialogs, ['beforeunload']);
    });

    test('stops asking when a second element registers', () async {
      _site.onClick = report(true);
      await _site.open();
      await _site.wait('element');
      await _site.press();
      await _site.until(asks);
      await _site.value('var f = document.querySelector("iframe"); f.after(f.cloneNode()); true');
      await _site.wait('alert alert-warning');
      await _site.until('!$asks');
    });

    test('runs one watcher for the save button beside that of the hint, and ends each with its cause', () async {
      // Those that watch: the one that keeps the button in view and the one of the hint over the element.
      const watching = 'window.watching.size';
      _site
        ..before = 'window.watching = new Set(); window.ResizeObserver = class extends ResizeObserver {'
            'observe(t) { window.watching.add(this); super.observe(t); }'
            'disconnect() { window.watching.delete(this); super.disconnect(); } };'
        // Two states from one click, well within the life of one watcher.
        ..onClick = 'handIn("stand 1"); handIn("stand 2")';
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _site.press();
      await _site.until('$_field === ${jsonEncode(_saved('stand 2'))}');
      expect(await _site.value(watching), 2);
      expect(await _site.value('dispatchEvent(new Event("blur")), $watching'), 1);
      await _site.choose('Weiter bearbeiten');
      await _site.until('$watching === 0');
    });

    for (final (name, setUp) in [
      ('where nothing can be handed in', null),
      ('in a browser that cannot tell a click', 'Object.defineProperty(navigator, "userActivation", { value: undefined });'),
    ]) {
      test('does not ask $name', () async {
        _site
          ..before = setUp ?? ''
          ..view = ((intro) => assignViewPage(intro, saved: _saved(_a), canEdit: setUp != null))
          // The second answer says that the report before it has arrived.
          ..onClick = '${report(true)}; register()';
        await _site.open();
        expect(await _site.wait('element'), _load(_a, canSubmit: false));
        await _site.press();
        await _site.wait('element', count: 2);
        expect(await _site.value(asks), isFalse);
      });
    }

    test('answers a frame whose sandbox differs only in white space, as the app does', () async {
      _site.frames = elementFrame.replaceFirst('"allow-scripts"', '" allow-scripts "');
      await _site.open();
      expect(await _site.wait('element'), _load(null, canSubmit: true));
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
        expect(await _site.value('$_hint !== null'), yes, reason: 'only what was entered is not saved yet');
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

    group('a state entered and never saved', () {
      /// The state [_b], entered over the saved [before], is in the tab when
      /// the page loads first.
      String entered({String? before = _a}) => 'if (!window.name) { window.name = "zz"; ${_keep(_b, before: before)} }';

      Future<void> open({String? saved = _a, bool canEdit = true, String? before = _a, bool link = false}) async {
        _site
          ..before = entered(before: before)
          ..view = ((intro) =>
              assignViewPage(intro, saved: saved == null ? null : _saved(saved), canEdit: canEdit, link: link))
          ..edit = (intro) => assignEditPage(intro, field: saved == null ? '' : _saved(saved));
        await _site.open();
      }

      test('is offered on the assignment page, which shows the saved one to the element', () async {
        await open();
        expect(await _site.wait('element'), _load(_a, canSubmit: true));
        expect(await _site.value('$_offer.textContent'),
            allOf(contains('Wieder eintragen'), contains('Verwerfen')));
        expect(await _site.value('$_offer.compareDocumentPosition(document.querySelector("iframe")) & 4'), 4);
        expect(await _site.value(_keptKeys), 1);
        // Brought back by the browser from its cache: the same as a fresh load.
        await _site.value('dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))');
        expect(await _site.value('$_offer !== undefined && $_keptKeys === 1'), isTrue);
        expect(await _site.value('document.querySelectorAll(".alert").length'), 1);
      });

      test('goes on the way to the form and is entered there', () async {
        await open();
        await _site.wait('element');
        await _site.click(_button('Wieder eintragen'));
        await _site.until('location.search.indexOf("editsubmission") >= 0');
        await _site.until('document.querySelector("textarea") !== null && $_field === ${jsonEncode(_saved(_b))}');
        expect(await _site.wait('element', count: 2), _load(_b, canSubmit: true));
        expect(await _site.value(_noOffer), isTrue);
        expect(_site.dialogs, isEmpty);
      });

      test('still asks on that way about changes made in the element meanwhile', () async {
        _site.onClick = report(true);
        await open();
        await _site.wait('element');
        await _site.press();
        await _site.until(asks);
        await _site.click(_button('Wieder eintragen'));
        await _site.wait('element', count: 2);
        expect(_site.dialogs, ['beforeunload']);
      });

      for (final link in [false, true]) {
        test('stays out of the form opened with the ${link ? 'link' : 'button'} of Moodle', () async {
          await open(link: link);
          await _site.wait('element');
          await _site.click(link
              ? 'document.querySelector("a[href*=editsubmission]")'
              : 'Array.from(document.querySelectorAll("button")).find(function (b) '
                  '{ return b.textContent === "Abgabe bearbeiten"; })');
          expect(await _site.wait('element', count: 2), _load(_a, canSubmit: true));
          expect(await _site.value(_field), _saved(_a));
          expect(await _site.value(_noNote), isTrue);
          expect(await _site.value(_keptKeys), 1);
          await _site.goTo('');
          await _site.wait('element', count: 3);
          expect(await _site.value('$_offer !== undefined'), isTrue);
        });
      }

      test('is still entered after a reload of the form it was taken to', () async {
        await open();
        await _site.wait('element');
        await _site.click(_button('Wieder eintragen'));
        await _site.wait('element', count: 2);
        await _site.reload();
        expect(await _site.wait('element', count: 3), _load(_b, canSubmit: true));
        expect(await _site.value(_field), _saved(_b));
      });

      test('goes when dismissed', () async {
        await open();
        await _site.wait('element');
        await _site.click(_button('Verwerfen'));
        await _site.until(_noOffer);
        expect(await _site.value(_keptKeys), 0);
        await _site.reload();
        await _site.wait('element', count: 2);
        expect(await _site.value(_noOffer), isTrue);
      });

      test('is offered where nothing was saved before', () async {
        await open(saved: null, before: null);
        await _site.wait('element');
        expect(await _site.value('$_offer !== undefined'), isTrue);
      });

      for (final (name, saved, canEdit) in [
        ('it is saved', _b, true),
        ('something else was saved meanwhile', 'anderer', true),
        ('nothing can be handed in any more', _a, false),
      ]) {
        test('is neither offered nor kept when $name', () async {
          await open(saved: saved, canEdit: canEdit);
          expect(await _site.wait('element'), _load(saved, canSubmit: canEdit));
          expect(await _site.value(_noOffer), isTrue);
          expect(await _site.value(_keptKeys), 0);
        });
      }

      test('is not offered to another person', () async {
        _site.before = 'sessionStorage.setItem("moocp-abgabe-$assignCmid-7", ${jsonEncode(jsonEncode({
              'token': encodeSubmissionState(_b),
              'before': [null],
            }))});';
        await _site.open();
        expect(await _site.wait('element'), _load(null, canSubmit: true));
        expect(await _site.value(_noOffer), isTrue);
        expect(await _site.value(_keptKeys), 0);
      });
    });

    group('the large view', () {
      test('fills the window below a strip of the page, also out of a box that clips and transforms', () async {
        _site.frames = '<div style="transform:translateZ(0);overflow:hidden;width:300px;height:250px">$elementFrame</div>';
        await _site.open();
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        expect(await _site.value(_fills), isTrue);
        expect(await _site.value('document.activeElement.tagName'), 'IFRAME');
        expect(await _site.value('$_strip.textContent'), allOf(contains('Großansicht'), contains('Verkleinern')));
      });

      test('keeps the element alive when it grows and shrinks', () async {
        _site.onClick = 'window.n = (window.n || 0) + 1; report("n", n)';
        await _site.open();
        await _site.wait('element');
        await _site.press();
        await _site.value('$_enlarge.click()');
        await _site.press();
        await _site.click(_button('Verkleinern'));
        await _site.until(_noStrip);
        await _site.press();
        expect(await _site.wait('n', count: 3), 3);
        expect(_site.all('loaded'), hasLength(1));
      });

      for (final way in ['Verkleinern', 'Escape']) {
        test('puts everything back on $way', () async {
          const snapshot = '(function (f, box) { return JSON.stringify([f.getAttribute("style"), f.getAttribute("popover"), '
              'document.documentElement.getAttribute("style"), box.getAttribute("style"), scrollY, box.scrollTop, '
              'f.getBoundingClientRect().top]); })(document.querySelector("iframe"), document.getElementById("box"))';
          _site.frames = '<div id="box" style="height:150px;overflow:auto"><div style="height:40px"></div>'
              '${elementFrame.replaceFirst('height="200"', 'height="200" style="border: 1px solid red"')}</div>'
              '<div style="height:2000px"></div>';
          await _site.open();
          await _site.wait('element');
          await _site.value('scrollTo(0, 60); document.getElementById("box").scrollTop = 30');
          final before = await _site.value(snapshot);
          await _site.value('$_enlarge.click()');
          expect(await _site.value(_fills), isTrue);
          expect(await _site.value('document.documentElement.style.overflow + document.getElementById("box").style.overflow'),
              'hiddenhidden');
          if (way == 'Escape') {
            await _site.value('${_button('Verkleinern')}.focus()');
            await _site.key('Escape', 27);
          } else {
            await _site.click(_button('Verkleinern'));
          }
          await _site.until(_noStrip);
          expect(await _site.value(snapshot), before);
          expect(await _site.value('document.activeElement.textContent'), 'Großansicht');
        });
      }

      test('ends when the element hands in, with the save button in view', () async {
        await _site.open(query: '&action=editsubmission');
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        await _site.press();
        await _site.until('$_field === ${jsonEncode(_saved(_a))}');
        await _site.until(_noStrip);
        await _site.until(_saveInView);
        await _site.until(_covers());
        expect(await _site.value('document.querySelector("iframe").getAttribute("popover")'), isNull);
      });

      test('hides the hint over the element only as long as it is open', () async {
        _site.before = _keep(_a);
        await _site.open(query: '&action=editsubmission');
        await _site.wait('element');
        await _site.until(_covers());
        await _site.value('$_enlarge.click()');
        expect(await _site.value(_noHint), isTrue);
        await _site.value('${_button('Verkleinern')}.click()');
        await _site.until(_covers());
      });

      test('stays open where the block has nothing new to say', () async {
        _site
          ..view = ((intro) => assignViewPage(intro, saved: _saved(_a).replaceFirst('eyJ', 'eyK')))
          ..onClick = 'register()';
        await _site.open();
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        await _site.press();
        await _site.wait('element', count: 2);
        expect(await _site.value(_fills), isTrue);
      });

      test('keeps the keyboard out of the page behind', () async {
        await _site.open(query: '&action=editsubmission');
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        // By a real click the page has the focus, as it has for a person there.
        await _site.clickNow('$_strip.querySelector("strong")');
        await _site.value('${_button('Verkleinern')}.focus()');
        await _site.value('window.seen = []; addEventListener("focusin", function (e) { seen.push(e.target.tagName); }, true)');
        await _site.key('Tab', 9, shift: true);
        expect(await _site.value('seen.length > 0'), isTrue,
            reason: 'it did leave the strip');
        expect(await _site.value('document.activeElement.textContent'), 'Verkleinern');
        await _site.value('document.querySelector("textarea").focus()');
        expect(await _site.value('document.activeElement.textContent'), 'Verkleinern');
        await _site.key('Tab', 9);
        expect(await _site.value('document.activeElement.tagName'), 'IFRAME');
      });

      test('ends when the block has something to say', () async {
        _site.before = _keep(_a);
        await _site.open(query: '&action=editsubmission');
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        await _site.value('$_field = ""');
        await _site.until(_noStrip);
        expect(await _site.wait('alert alert-warning'), contains('funktioniert hier nicht'));
      });

      test('has no button without the Popover API', () async {
        _site.before = 'delete HTMLElement.prototype.showPopover;';
        await _site.open();
        await _site.wait('element');
        expect(await _site.value('$_enlarge === undefined'), isTrue);
      });

      test('has no button, and ends, where two elements want to hand in', () async {
        await _site.open();
        await _site.wait('element');
        await _site.value('$_enlarge.click()');
        await _site.value('var f = document.querySelector("iframe"); f.parentNode.appendChild(f.cloneNode()); true');
        await _site.wait('alert alert-warning');
        await _site.until(_noStrip);
        expect(await _site.value('$_enlarge === undefined'), isTrue);
        expect(await _site.value('document.querySelector("iframe").getAttribute("popover")'), isNull);
      });
    });

    test('reads the state from the online text only', () async {
      _site.view = (intro) => assignViewPage(intro,
          saved: _saved(_a),
          otherCells: '<tr><th>Kommentare</th><td><div class="summary_assignsubmission_comments_7">${_saved(_b)}</div></td></tr>');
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

      test('when the edit button is not recognised', () async {
        _site.view = (intro) => assignViewPage(intro, canEdit: false, canSubmit: true);
        await _site.open();
        expect(await _site.wait('element'), _load(null, canSubmit: false));
        await warned();
      });

      test('when the field is missing, also after opening the form with the button of Moodle', () async {
        _site.edit = (intro) => assignEditPage(intro, withField: false);
        await _site.open(query: '&action=editsubmission');
        await warned();
      });

      test('when the form does not say whose submission it is', () async {
        _site.edit = (intro) => assignEditPage(intro, person: null);
        await _site.open(query: '&action=editsubmission');
        await warned();
        expect(_site.all('element'), isEmpty);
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

    for (final (where, query, person) in [('address', '&userid=7', 7), ('form', '', 7)]) {
      test('does not touch the submission of another person ($where)', () async {
        _site
          ..before = _keep(_b)
          ..edit = (intro) => assignEditPage(intro, field: _saved(_a), person: person);
        await _site.open(query: '&action=editsubmission$query');
        expect((await _page())['field'], _saved(_a));
        await _site.press();
        await _pause(500);
        expect(await _site.value(_field), _saved(_a));
        expect(_site.all('element'), isEmpty);
        expect(_site.all('alert alert-warning'), isEmpty);
        expect(await _site.value(_noHint), isTrue);
      });
    }

    test('answers sandboxed frames of its description only', () async {
      final foreign = elementFrame.replaceAll('@@PLUGINFILE@@/', '/pluginfile.php/');
      _site
        ..frames = '${elementFrame.replaceFirst(' sandbox="allow-scripts"', '')}$elementFrame'
        ..edit = (intro) => assignEditPage(intro, instructions: foreign);
      await _site.open(query: '&action=editsubmission');
      await _site.wait('element');
      await _page();
      await _pause(1000);
      expect(_site.all('element'), hasLength(1));
      expect(_site.all('alert alert-warning'), isEmpty);
    });

    test('takes nothing when two elements of the description want to hand in', () async {
      _site.frames = '$elementFrame$elementFrame';
      await _site.open();
      expect(await _site.wait('alert alert-warning'), contains('mehrere Elemente'));
      for (final index in [0, 1]) {
        await _site.press(index: index);
      }
      await _pause(1000);
      expect(await _site.value('location.search'), isNot(contains('editsubmission')));
      expect(_site.all('element').last, _load(null, canSubmit: false));
    });
  }, skip: browser == null ? 'MOOCP_BROWSER_PIPE nicht gesetzt' : false);
}
