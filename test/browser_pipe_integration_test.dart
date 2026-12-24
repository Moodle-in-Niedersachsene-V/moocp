// Prüft die Pipe gegen einen echten Browser (Chrome, Chromium oder Edge). Nur
// auf Anforderung: MOOCP_BROWSER_PIPE=/pfad/zum/browser flutter test …
// Lädt nie eine Seite von Moodle, nur about:blank und Skript in der Seite.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_pipe.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/browser_unix.dart';
import 'package:path/path.dart' as p;

void main() {
  final browser = Platform.environment['MOOCP_BROWSER_PIPE'];
  test('echter Browser spricht CDP über die Pipe, ohne Port', () async {
    final ordner = Directory.systemTemp.createTempSync('moocp_echt_');
    final st = UnixBrowserStarter();
    final profil = await st.profilAnlegen(ordner.path);
    final proz = await st.starten(browser!, [
      ...BrowserArt.chrome.schalter(BrowserZweck.aufnahme, profil: profil.path, proxy: 'http://127.0.0.1:1'),
      '--no-sandbox', // Der Test läuft eventuell als Container-Benutzer.
    ], profil);
    try {
      final pipe = CdpPipe(proz.eingang, proz.senden);
      final v = await pipe.senden('Browser.getVersion').timeout(const Duration(seconds: 30));
      expect('${v['product']}', isNotEmpty);
      Map<String, dynamic> r;
      do {
        r = await pipe.senden('Target.getTargets');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } while (((r['targetInfos'] as List).where((t) => (t as Map)['type'] == 'page')).isEmpty);
      final seite = (r['targetInfos'] as List).cast<Map>().firstWhere((t) => t['type'] == 'page');
      final a = await pipe.senden('Target.attachToTarget', {'targetId': seite['targetId'], 'flatten': true});
      final s = pipe.sitzung('${a['sessionId']}');
      final e = await s.senden('Runtime.evaluate', {'expression': '6*7', 'returnByValue': true});
      expect((e['result'] as Map)['value'], 42);
      // Kein DevTools-Port: weder Datei noch hörender Socket des Browsers.
      expect(File(p.join(profil.path, 'DevToolsActivePort')).existsSync(), isFalse);
      // Kommandozeile des Browsers: unter Linux aus /proc (NUL-getrennt), auf
      // dem Mac gibt es kein /proc, dort liefert `ps` sie. Unter Windows
      // läuft dieser Test nicht (UnixBrowserStarter).
      final cmd = Platform.isMacOS
          ? '${Process.runSync('ps', ['-o', 'command=', '-p', '${proz.pid}']).stdout}'
          : File('/proc/${proz.pid}/cmdline').readAsStringSync();
      expect(cmd, contains('--remote-debugging-pipe'));
      expect(cmd, isNot(contains('remote-debugging-port')));
      await pipe.senden('Browser.close').timeout(const Duration(seconds: 10)).catchError((_) => <String, dynamic>{});
    } finally {
      await proz.beenden();
      await Process.run('chmod', ['-R', 'u+rwx', ordner.path]);
      for (var i = 0; i < 20 && ordner.existsSync(); i++) {
        try {
          ordner.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    }
  }, skip: browser == null
      ? 'MOOCP_BROWSER_PIPE nicht gesetzt'
      : (Platform.isWindows ? 'POSIX: UnixBrowserStarter (unter Windows prüft der zweite Test den WindowsBrowserStarter)' : false),
      timeout: const Timeout(Duration(minutes: 2)));
}
