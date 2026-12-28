// Opens a finished map prototype as a file in a real browser (Edge, Chrome or
// Chromium), like the teacher would. Only on request:
//   MOOCP_BROWSER_PIPE=/path/to/browser flutter test test/lernlandkarte_prototyp_browser_test.dart
// The file is built by the tool itself (no Moodle needed for planned places; the
// targets are checked against a constructed course).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_pipe.dart';
import 'package:moocp/plattform/browser_start.dart';
import 'package:moocp/plattform/plattform.dart';

import 'hilfen/map_prototype_pages.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

class _Moodle extends MoodleDoppel {
  @override
  Future<bool> sonderAnfrage(HttpRequest r, String path, Map<String, String> query) async {
    if (r.method != 'GET' || path != '/course/modedit.php') return false;
    r.response
      ..headers.contentType = ContentType.html
      ..write(
        '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":12};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="course" value="12">'
        '<div id="fitem_id_completion"><select name="completion"><option value="2" selected>x</option>'
        '</select></div></form>',
      );
    await r.response.close();
    return true;
  }
}

class _Page {
  late CdpSitzung _tab;
  BrowserProzess? _browser;
  Directory? _profile;

  Future<void> open(String file) async {
    final folder = _profile = Directory.systemTemp.createTempSync('moocp_map_');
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
    await _tab.senden('Page.enable');
    await _tab.senden('Page.navigate', {'url': Uri.file(file).toString()});
    await until('!!window.moocpPrototype');
  }

  Future<Object?> value(String js) async =>
      ((await _tab.senden('Runtime.evaluate', {'expression': js, 'returnByValue': true}))['result'] as Map)['value'];

  Future<void> until(String js) async {
    for (var i = 0; i < 100; i++) {
      if (await value(js) == true) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('never true: $js');
  }

  Future<void> stop() async {
    await _browser?.beenden();
    for (var i = 0; i < 40 && (_profile?.existsSync() ?? false); i++) {
      try {
        _profile!.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }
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
  late _Moodle moodle;
  late SchreibPruefstand app;
  late _Page page;

  setUp(() async {
    moodle = _Moodle()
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
      r.response.close();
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
