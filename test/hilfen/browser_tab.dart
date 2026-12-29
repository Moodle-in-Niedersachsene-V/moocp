// One tab of a headless browser (Edge, Chrome or Chromium) over the pipe, for
// the tests that run a page for real. MOOCP_BROWSER_PIPE names the program.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_pipe.dart';
import 'package:moocp/plattform/browser_start.dart';
import 'package:moocp/plattform/plattform.dart';

class BrowserTab {
  /// The browser's CDP pipe, there after [start].
  late CdpPipe pipe;

  /// The page's session, there after [start].
  late CdpSitzung session;
  BrowserProzess? _browser;
  Directory? _profile;

  /// Starts a browser with a fresh profile and attaches to its empty page.
  /// [prefix] names the profile folder.
  Future<void> start(String prefix, {List<String> arguments = const []}) async {
    final folder = _profile = Directory.systemTemp.createTempSync(prefix);
    final profile = await browserStarter.profilAnlegen(folder.path);
    final browser = _browser = await browserStarter.starten(Platform.environment['MOOCP_BROWSER_PIPE']!, [
      '--headless=new', '--remote-debugging-pipe', '--user-data-dir=${profile.path}', '--disable-gpu', //
      ...arguments,
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-extensions',
      '--no-sandbox',
      'about:blank',
    ], profile);
    pipe = CdpPipe(browser.eingang, browser.senden);
    Map? target;
    while (target == null) {
      final all = (await pipe.senden('Target.getTargets'))['targetInfos'] as List;
      target = all.cast<Map>().where((t) => t['type'] == 'page').firstOrNull;
      if (target == null) await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final attached = await pipe.senden('Target.attachToTarget', {'targetId': target['targetId'], 'flatten': true});
    session = pipe.sitzung('${attached['sessionId']}');
    await session.senden('Page.enable');
  }

  /// The value of [js] in the page.
  Future<Object?> value(String js) async =>
      ((await session.senden('Runtime.evaluate', {'expression': js, 'returnByValue': true}))['result'] as Map)['value'];

  /// Waits until [js] is true in the page; [details] adds to the failure.
  Future<void> until(String js, {String Function()? details}) async {
    for (var i = 0; i < 100; i++) {
      if (await value(js) == true) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('never true: $js${details == null ? '' : '; ${details()}'}');
  }

  /// Ends the browser and removes its profile.
  Future<void> close() async {
    await _browser?.beenden();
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
