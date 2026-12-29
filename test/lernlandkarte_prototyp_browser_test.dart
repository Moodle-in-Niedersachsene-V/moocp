// Opens a finished map prototype as a file in a real browser (Edge, Chrome or
// Chromium), like the teacher would. Only on request:
//   MOOCP_BROWSER_PIPE=/path/to/browser flutter test test/lernlandkarte_prototyp_browser_test.dart
// Add MOOCP_LEARNINGMAP_SRC=<mod_learningmap>/amd/build to drag with the real
// editor of the plugin instead of the stand-in.
// The file is built by the tool itself (no Moodle needed for planned places; the
// targets are checked against a constructed course).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_pipe.dart';

import 'hilfen/browser_tab.dart';
import 'hilfen/map_editor_stand_in.dart';
import 'hilfen/map_prototype_pages.dart';
import 'hilfen/schreib_pruefstand.dart';

class _Page {
  final _browser = BrowserTab();
  CdpSitzung get _tab => _browser.session;

  Future<void> open(String file) async {
    await _browser.start('moocp_map_', arguments: ['--window-size=1000,1400']);
    await _tab.senden('Page.navigate', {'url': Uri.file(file).toString()});
    await until('!!window.moocpPrototype');
  }

  Future<void> _mouse(String type, (double, double) at, {String button = 'left', int clicks = 1}) async {
    await _tab.senden('Input.dispatchMouseEvent', {
      'type': type,
      'x': at.$1,
      'y': at.$2,
      'button': button,
      'buttons': type == 'mouseReleased' ? 0 : (button == 'right' ? 2 : 1),
      'clickCount': clicks,
    });
  }

  Future<void> click((double, double) at, {String button = 'left', int clicks = 1}) async {
    await _mouse('mousePressed', at, button: button, clicks: clicks);
    await _mouse('mouseReleased', at, button: button, clicks: clicks);
  }

  Future<void> doubleClick((double, double) at) async {
    await click(at);
    await click(at, clicks: 2);
  }

  Future<void> drag((double, double) from, (double, double) to) async {
    await _mouse('mousePressed', from);
    for (var i = 1; i <= 5; i++) {
      await _mouse('mouseMoved', (from.$1 + (to.$1 - from.$1) * i / 5, from.$2 + (to.$2 - from.$2) * i / 5));
    }
    await _mouse('mouseReleased', to);
  }

  Future<void> type(String text) => _tab.senden('Input.insertText', {'text': text});

  /// Waits until the reported map matches: the frame reports on its own time.
  Future<Map<String, Object?>> stateWhere(Object? Function(Map<String, Object?> state) part, Object? expected) async {
    final matcher = wrapMatcher(expected);
    for (var i = 0; i < 100; i++) {
      final now = await state();
      if (matcher.matches(part(now), {})) return now;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final now = await state();
    expect(part(now), matcher);
    return now;
  }

  /// Opens the editor of the shown variant and waits until it is there.
  Future<void> edit() async {
    await value(_press('Karte bearbeiten'));
    await until('!!document.querySelector("#moocp-editor-root[data-ready] #learningmap-editor-map svg")');
    await value('document.querySelector("#moocp-editor-root").scrollIntoView()');
    await until(
      'document.querySelector("#moocp-editor-root #learningmap-editor-map svg").getBoundingClientRect().height > 400',
    );
    await _tab.senden('Runtime.evaluate', {
      'expression':
          'new Promise(function (done) { requestAnimationFrame(function () { requestAnimationFrame(done); }); })',
      'awaitPromise': true,
    });
  }

  /// The place on the page where the editor shows the map point [x], [y].
  Future<(double, double)> point(num x, num y) async {
    final box = await value(
      '(function () { var r = document.querySelector("#moocp-editor-root #learningmap-editor-map svg").getBoundingClientRect();'
      ' return [r.left, r.top, r.width]; })()',
    ) as List;
    final scale = (box[2] as num) / 800;
    return ((box[0] as num) + x * scale, (box[1] as num) + y * scale);
  }

  /// The state of the first variant, as the copy button gives it.
  Future<Map<String, Object?>> state() async =>
      jsonDecode(await value('JSON.stringify(window.moocpPrototype.variants[0].state)') as String)
          as Map<String, Object?>;

  Future<Object?> value(String js) => _browser.value(js);

  Future<void> until(String js) => _browser.until(js);

  Future<void> stop() => _browser.close();
}

/// The places and paths of the shown variant, as one text: "p1 p2 / p1-p2".
const _shown =
    '(function () { var v = window.moocpPrototype.variants.filter(function (v) { return !v.element.hidden; })[0];'
    'var s = v.host.shadowRoot;'
    'return Array.prototype.map.call(s.querySelectorAll("[data-ort]"), function (e) {'
    'var locked = e.getAttribute("class") === "locked"; return e.getAttribute("data-ort") + (locked ? "?" : ""); }).join(" ")'
    '+ " / " + Array.prototype.map.call(s.querySelectorAll("[data-weg]"), function (e) { return e.getAttribute("data-weg"); }).join(" "); })()';

String _click(String place) =>
    'document.querySelectorAll("[data-moocp-variante]:not([hidden]) [data-moocp-karte]")[0]'
    '.shadowRoot.querySelector("[data-ort=$place] circle").dispatchEvent(new MouseEvent("click"))';

String _press(String label) =>
    'Array.prototype.filter.call(document.querySelector("[data-moocp-variante]:not([hidden])'
    ' [data-moocp-karte]").shadowRoot.querySelectorAll("button"), function (b) { return b.textContent === "$label"; })[0].click()';

const _root = 'document.querySelector("[data-moocp-variante]:not([hidden]) [data-moocp-karte]").shadowRoot';

void main() {
  final browser = Platform.environment['MOOCP_BROWSER_PIPE'];
  final skip = browser == null ? 'MOOCP_BROWSER_PIPE not set' : null;
  late MapPrototypeMoodle moodle;
  late SchreibPruefstand app;
  late _Page page;

  setUp(() async {
    moodle = MapPrototypeMoodle()
      ..aktivitaet(101, 'page', 'ZZ Eins', sichtbar: true)
      ..aktivitaet(102, 'page', 'ZZ Zwei', sichtbar: true)
      ..aktivitaet(103, 'page', 'ZZ Drei', sichtbar: true);
    app = await SchreibPruefstand.starten(moodle, mapPrototypeCode: mapPrototypeCode);
    page = _Page();
  });
  tearDown(() async {
    await page.stop();
    await app.stoppen();
  });

  Future<void> openBuilt(Map<String, Object?> variants) async {
    final file = writePrototype('${app.arbeitsordner}/karte', variants);
    final answer = await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': file, 'kurs': 12});
    expect(answer, contains('Kartenprototyp geschrieben'), reason: answer);
    await page.open('${app.arbeitsordner}/karte/entwurf.prototyp.html');
  }

  test('playing through reveals paths and places like the plugin, and variants switch', () async {
    await openBuilt({
      'a': chainMap(),
      'b': chainMap(
        look: {
          'anzeige': {'alles_zeigen': true, 'nebel': true},
        },
      ),
    });

    expect(await page.value(_shown), 'p1 / ');
    await page.value(_click('p1'));
    expect(await page.value(_shown), 'p1 p2 / p1-p2');
    await page.value(_click('p2'));
    expect(await page.value(_shown), 'p1 p2 p3 / p1-p2 p2-p3');
    await page.value(_press('Von vorn'));
    expect(await page.value(_shown), 'p1 / ');

    await page.value('document.querySelectorAll("[data-moocp-umschalter] button")[1].click()');
    expect(await page.value(_shown), 'p1 p2? p3? / p1-p2 p2-p3');
    expect(await page.value('$_root.querySelector(".fog") !== null'), true);
  }, skip: skip);

  test('the finished file cannot reach the network and still works', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((r) {
      requests.add(r.uri.path);
      unawaited(r.response.close());
    });
    final address = 'http://127.0.0.1:${server.port}';
    // Loads from a script, which no check of the text sees.
    final file = File(writePrototype('${app.arbeitsordner}/karte', {'a': chainMap()}));
    file.writeAsStringSync(
      file.readAsStringSync().replaceFirst(
        '</body>',
        '<script>fetch("$address/fetch", { mode: "no-cors" }).catch(function () { window.blocked = true; });'
            'new Image().src = "$address/image";</script></body>',
      ),
    );
    await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': file.path, 'kurs': 12});

    await page.open('${app.arbeitsordner}/karte/entwurf.prototyp.html');

    await page.until('window.blocked === true');
    await page.value(_click('p1'));
    expect(await page.value(_shown), 'p1 p2 / p1-p2');
    expect(requests, isEmpty);
  }, skip: skip);

  test('says which label runs over the edge of the map', () async {
    final map = chainMap(
      second: {
        'id': 'p2',
        'x': 790,
        'y': 200,
        'ziel': {'cmid': 102, 'name': 'ZZ Zwei'},
      },
      look: {
        'anzeige': {'alles_zeigen': true},
      },
    );
    await openBuilt({'a': map});

    final note = await page.value('$_root.querySelector("p").textContent');
    expect(note, allOf(contains('ZZ Zwei'), isNot(contains('ZZ Eins'))));
  }, skip: skip);

  /// Positions within a unit: real input arrives in whole pixels.
  Matcher near(num value) => closeTo(value, 2);
  Map<String, Object?> place(Map<String, Object?> state, int n) =>
      (state['orte'] as List)[n - 1] as Map<String, Object?>;
  Map<String, Object?> way(Map<String, Object?> state, int n) => (state['wege'] as List)[n - 1] as Map<String, Object?>;

  Object? ids(Map<String, Object?> state) => [for (final o in state['orte'] as List) (o as Map)['id']];

  test('dragging places, labels and paths changes the state like in the form of the plugin', () async {
    await openBuilt({'a': chainMap()});
    await page.edit();

    await page.drag(await page.point(350, 200), await page.point(350, 300));
    var state = await page.stateWhere((s) => place(s, 2)['y'], near(300));
    expect(place(state, 2)['beschriftung'], {'dx': 15, 'dy': 15});
    expect(place(state, 2)['ziel'], {'cmid': 102, 'name': 'ZZ Zwei'});
    expect(way(state, 1).containsKey('bogen'), isFalse);

    // The label alone: 15, 15 beside the place, then 40 further right. It is
    // grabbed in the middle of its text.
    await page.drag(await page.point(390, 310), await page.point(430, 310));
    state = await page.stateWhere((s) => place(s, 2)['beschriftung'], {'dx': near(55), 'dy': near(15)});
    expect(place(state, 2), containsPair('x', near(350)));

    // The middle of the straight path p1-p2 becomes the point the bow runs through.
    await page.drag(await page.point(225, 250), await page.point(225, 120));
    await page.stateWhere((s) => way(s, 1)['bogen'], {'x': near(225), 'y': near(120)});

    // Moving a place keeps the label offset; the bow follows the ends like in
    // the plugin, which keeps the control point (225, -10).
    await page.drag(await page.point(350, 300), await page.point(450, 300));
    state = await page.stateWhere((s) => way(s, 1)['bogen'], {'x': near(250), 'y': near(120)});
    expect(place(state, 2)['beschriftung'], {'dx': near(55), 'dy': near(15)});

    // The learners' view takes the changed map over, and the editor is gone.
    await page.value(_press('Als Lernende ansehen'));
    expect(await page.value('document.querySelector("#moocp-editor-root") === null'), true);
    await page.value(_click('p1'));
    expect(await page.value('$_root.querySelector("[data-ort=p2] circle").getAttribute("cx") > 440'), true);
    expect(await page.value('$_root.querySelector("[data-weg=p1-p2]").getAttribute("d").indexOf("Q") > 0'), true);

    // And the copied state is one the app creates.
    final file = writePrototype('${app.arbeitsordner}/kopie', {'a': await page.state()});
    expect(await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': file, 'kurs': 12}), contains('geschrieben'));
  }, skip: skip);

  test('places and paths can be added and removed; the others keep their ids', () async {
    await openBuilt({'a': chainMap()});
    await page.edit();

    await page.doubleClick(await page.point(600, 380));
    await page.stateWhere((s) => ids(s), ['p1', 'p2', 'p3', 'p4']);
    await page.type('ZZ Neu');
    var state = await page.stateWhere((s) => place(s, 4)['titel'], 'ZZ Neu');
    expect(place(state, 4), containsPair('x', near(600)));
    expect(place(state, 4).containsKey('ziel'), isFalse);

    await page.click(await page.point(600, 200));
    await page.click(await page.point(600, 380));
    await page.stateWhere((s) => s['wege'], contains(equals({'von': 'p3', 'nach': 'p4'})));

    // Removing p2 takes its paths along; the ids stay, with a gap.
    await page.doubleClick(await page.point(350, 200));
    state = await page.stateWhere((s) => ids(s), ['p1', 'p3', 'p4']);
    expect(state['wege'], [
      {'von': 'p3', 'nach': 'p4'},
    ]);
    expect(place(state, 1)['startort'], true);

    await page.doubleClick(await page.point(600, 290));
    await page.stateWhere((s) => s['wege'], isEmpty);

    final file = writePrototype('${app.arbeitsordner}/kopie', {'a': await page.state()});
    expect(await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': file, 'kurs': 12}), contains('geschrieben'));
  }, skip: skip);

  test('an editor that does not run leaves the learners view and says so', () async {
    moodle.editor = (module) =>
        module == 'learningmap' ? '${mapEditorSource(module)}\nthrow new Error("ZZ kaputt");' : mapEditorSource(module);
    await openBuilt({'a': chainMap()});

    await page.value(_press('Karte bearbeiten'));

    await page.until('$_root.textContent.indexOf("passt nicht zur Plugin-Version") >= 0');
    expect(await page.value('$_root.querySelector("[role=alert]").hidden'), false);
    expect(await page.value('document.querySelector("#moocp-editor-root") === null'), true);
    await page.value(_click('p1'));
    expect(await page.value(_shown), 'p1 p2 / p1-p2');
  }, skip: skip);

  test('editing multiple variants one at a time never collides on DOM ids', () async {
    await openBuilt({'a': chainMap(), 'b': chainMap()});

    await page.edit();
    expect(await page.value('document.querySelectorAll("#learningmap-editor-map").length'), 1);
    expect(await page.value('document.querySelectorAll("#p2").length'), 1);
    await page.drag(await page.point(350, 200), await page.point(350, 320));
    await page.stateWhere((s) => place(s, 2)['y'], near(320));

    // Switching to variant b cleanly unmounts variant a's editor.
    await page.value('document.querySelectorAll("[data-moocp-umschalter] button")[1].click()');
    expect(await page.value('document.querySelector("#moocp-editor-root") === null'), true);

    await page.edit();
    expect(await page.value('document.querySelectorAll("#learningmap-editor-map").length'), 1);
    expect(await page.value('document.querySelectorAll("#p2").length'), 1);
    await page.drag(await page.point(350, 200), await page.point(350, 120));
    await page.until('Math.abs(window.moocpPrototype.variants[1].state.orte[1].y - 120) < 3');
    await page.value(_press('Als Lernende ansehen'));

    expect(await page.value('document.querySelector("#moocp-editor-root") === null'), true);
    expect(await page.value('window.moocpPrototype.variants[0].state.orte[1].y'), near(320));
    expect(await page.value('window.moocpPrototype.variants[1].state.orte[1].y'), near(120));
  }, skip: skip);

  test('editor works inside a restricted outer sandboxed iframe without nested iframes', () async {
    final file = writePrototype('${app.arbeitsordner}/karte', {'a': chainMap()});
    final answer = await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': file, 'kurs': 12});
    expect(answer, contains('Kartenprototyp geschrieben'), reason: answer);
    final builtHtml = File('${app.arbeitsordner}/karte/entwurf.prototyp.html').readAsStringSync();
    final escaped = const HtmlEscape(HtmlEscapeMode.attribute).convert(builtHtml);
    final hostFile = File('${app.arbeitsordner}/karte/host.html')
      ..writeAsStringSync(
        '<!doctype html><meta charset="utf-8">'
        '<body style="margin:0">'
        '<iframe id="preview" sandbox="allow-scripts" style="width:960px;height:1200px;border:0" srcdoc="$escaped"></iframe>'
        '</body>',
      );

    final contexts = <int, Map<String, Object?>>{};
    await page._browser.start('moocp_map_embed_', arguments: ['--window-size=1000,1400']);
    final sub = page._tab.ereignisse.listen((event) {
      final method = event['method'];
      if (method == 'Runtime.executionContextCreated') {
        final ctx = ((event['params'] as Map)['context'] as Map).cast<String, Object?>();
        contexts[ctx['id'] as int] = ctx;
      } else if (method == 'Runtime.executionContextDestroyed') {
        contexts.remove((event['params'] as Map)['executionContextId']);
      } else if (method == 'Runtime.executionContextsCleared') {
        contexts.clear();
      }
    });
    addTearDown(sub.cancel);
    await page._tab.senden('Runtime.enable');
    await page._tab.senden('Page.navigate', {'url': Uri.file(hostFile.path).toString()});

    CdpSitzung? oopifSession;
    int? childContextId;
    for (var i = 0; i < 100 && oopifSession == null && childContextId == null; i++) {
      final targets = (await page._browser.pipe.senden('Target.getTargets'))['targetInfos'] as List;
      final iframeTarget = targets.cast<Map>().where((t) => t['type'] == 'iframe').firstOrNull;
      if (iframeTarget != null) {
        final attached = await page._browser.pipe.senden('Target.attachToTarget', {
          'targetId': iframeTarget['targetId'],
          'flatten': true,
        });
        final session = page._browser.pipe.sitzung('${attached['sessionId']}');
        final probe = await session.senden('Runtime.evaluate', {
          'expression': '!!window.moocpPrototype',
          'returnByValue': true,
        });
        if ((probe['result'] as Map)['value'] == true) {
          oopifSession = session;
          break;
        }
      }
      final tree = (await page._tab.senden('Page.getFrameTree'))['frameTree'] as Map;
      final children = (tree['childFrames'] as List?) ?? const [];
      final childFrameId = children.isEmpty ? null : ((children.first as Map)['frame'] as Map)['id'] as String?;
      if (childFrameId != null) {
        for (final ctx in List<Map<String, Object?>>.from(contexts.values)) {
          final aux = ctx['auxData'] as Map?;
          if (aux?['frameId'] == childFrameId && aux?['isDefault'] == true) {
            final id = ctx['id'] as int;
            try {
              final probe = await page._tab.senden('Runtime.evaluate', {
                'contextId': id,
                'expression': '!!window.moocpPrototype',
                'returnByValue': true,
              });
              if ((probe['result'] as Map)['value'] == true) {
                childContextId = id;
                break;
              }
            } catch (_) {}
          }
        }
      }
      if (oopifSession == null && childContextId == null) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    expect(
      oopifSession != null || childContextId != null,
      true,
      reason: 'prototype did not boot inside outer sandboxed iframe',
    );

    Future<Object?> evalInFrame(String expr) async {
      final res = oopifSession != null
          ? await oopifSession.senden('Runtime.evaluate', {'expression': expr, 'returnByValue': true})
          : await page._tab.senden('Runtime.evaluate', {
              'contextId': childContextId,
              'expression': expr,
              'returnByValue': true,
            });
      return (res['result'] as Map)['value'];
    }

    await evalInFrame(_press('Karte bearbeiten'));
    for (var i = 0; i < 100; i++) {
      if (await evalInFrame('!!document.querySelector("#moocp-editor-root[data-ready] #learningmap-editor-map svg")') ==
          true) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(
      await evalInFrame('!!document.querySelector("#moocp-editor-root[data-ready] #learningmap-editor-map svg")'),
      true,
    );
    expect(await evalInFrame('document.querySelectorAll("iframe").length'), 0);
    expect(
      (await evalInFrame('document.querySelector("#moocp-editor-root #learningmap-editor-map svg").getBoundingClientRect().height')
              as num) >
          400,
      true,
    );

    final box =
        await evalInFrame(
              '(function () { var r = document.querySelector("#moocp-editor-root #learningmap-editor-map svg").getBoundingClientRect();'
              ' return [r.left, r.top, r.width]; })()',
            )
            as List;
    final scale = (box[2] as num) / 800;
    (double, double) pt(num x, num y) => ((box[0] as num) + x * scale, (box[1] as num) + y * scale);
    await page.drag(pt(350, 200), pt(350, 310));
    for (var i = 0; i < 100; i++) {
      final y = await evalInFrame('window.moocpPrototype.variants[0].state.orte[1].y') as num;
      if ((y - 310).abs() < 3) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await evalInFrame('window.moocpPrototype.variants[0].state.orte[1].y'), near(310));
  }, skip: skip);

  test('without the editor the file has no button for it', () async {
    moodle.editor = (module) => 'gone';
    await openBuilt({'a': chainMap()});

    expect(await page.value(_shown), 'p1 / ');
    expect(
      await page.value(
        'Array.prototype.some.call($_root.querySelectorAll("button"),'
        ' function (b) { return !b.hidden && b.textContent === "Karte bearbeiten"; })',
      ),
      false,
    );
  }, skip: skip);

  test('copy gives the data block of the shown variant; without the clipboard in a text field', () async {
    final map = chainMap(second: {'id': 'p2', 'x': 350, 'y': 200, 'titel': 'ZZ Später'});
    await openBuilt({'a': map});
    await page.value('Object.defineProperty(navigator, "clipboard", { value: undefined, configurable: true })');

    await page.value(_press('Stand kopieren'));

    expect(
      await page.value('JSON.stringify(JSON.parse($_root.querySelector("textarea").value))'),
      await page.value('JSON.stringify(window.moocpPrototype.variants[0].state)'),
    );
    expect(await page.value('window.moocpPrototype.variants[0].state.orte.length'), 3);
    // The planned place is not there for learners, so the way is cut.
    await page.value(_click('p1'));
    expect(await page.value(_shown), 'p1 / ');
  }, skip: skip);
}
