// Linux: the installed app replaces itself after the click (#138). No test here
// ever installs anything: processes are doubles, or shell scripts that only
// work inside a temporary folder.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/update/selbst_update.dart';
import 'package:moocp/update/update.dart';
import 'package:path/path.dart' as p;

class _Start {
  _Start(this.programm, this.argumente);
  final String programm;
  final List<String> argumente;
}

void main() {
  late Directory heim;
  setUp(() => heim = Directory.systemTemp.createTempSync('moocp_selbst_'));
  tearDown(() => heim.deleteSync(recursive: true));

  final gestartet = <_Start>[];
  setUp(gestartet.clear);

  Future<Process> starter(String programm, List<String> argumente,
      {ProcessStartMode modus = ProcessStartMode.normal, Map<String, String> dazu = const {}}) async {
    gestartet.add(_Start(programm, argumente));
    return Process.start('true', const []);
  }

  SelbstUpdate? weg(
    UpdatePaket? paket, {
    String programm = '/home/e/.local/opt/moocp/moocp',
    Map<String, String> umgebung = const {},
    Set<String> dateien = const {'/usr/bin/pkexec'},
    int pkexecCode = 0,
    List<List<String>>? aufrufe,
    bool linux = true,
  }) =>
      SelbstUpdate.fuer(
        paket,
        linux: linux,
        programm: programm,
        umgebung: umgebung,
        gibtEs: dateien.contains,
        starter: starter,
        ausfuehren: (programm, argumente) async {
          aufrufe?.add([programm, ...argumente]);
          return ProcessResult(1, pkexecCode, null, '');
        },
      );

  group('which way each package takes', () {
    test('per-user installer and AppImage replace themselves, .deb needs pkexec', () {
      expect(weg(UpdatePaket.run)?.paket, UpdatePaket.run);
      expect(
          weg(UpdatePaket.appImage,
              programm: '/tmp/.mount_x/usr/bin/moocp',
              umgebung: {'APPIMAGE': '/home/e/m.AppImage', 'APPDIR': '/tmp/.mount_x'})?.paket,
          UpdatePaket.appImage);
      expect(weg(UpdatePaket.deb, programm: '/opt/moocp/moocp')?.paket, UpdatePaket.deb);
    });

    test('otherwise the browser: Mac, no package, not Linux, no pkexec, a foreign APPIMAGE', () {
      expect(weg(UpdatePaket.dmg), isNull);
      expect(weg(null), isNull);
      expect(weg(UpdatePaket.run, linux: false), isNull);
      expect(weg(UpdatePaket.deb, programm: '/opt/moocp/moocp', dateien: const {}), isNull);
      // APPIMAGE inherited from another program: its file must never be replaced.
      expect(
          weg(UpdatePaket.appImage, umgebung: {'APPIMAGE': '/home/e/other.AppImage', 'APPDIR': '/tmp/.mount_other'}),
          isNull);
    });
  });

  test('AppImage: the file is replaced, executable, and moocp restarts it', () async {
    final ziel = File(p.join(heim.path, 'moocp.AppImage'))..writeAsStringSync('alt');
    final neu = File(p.join(heim.path, 'geladen'))..writeAsStringSync('neu');
    final s = weg(UpdatePaket.appImage,
        programm: '/tmp/.mount_x/usr/bin/moocp',
        umgebung: {'APPIMAGE': ziel.path, 'APPDIR': '/tmp/.mount_x'})!;
    expect(await s.installieren(neu), SelbstUpdateErgebnis.beenden);
    expect(ziel.readAsStringSync(), 'neu');
    expect(ziel.statSync().mode & 0x40, isNot(0));
    expect(heim.listSync().map((e) => p.basename(e.path)).toSet(), {'moocp.AppImage', 'geladen'});
    expect(gestartet.single.argumente.last, ziel.path);
  }, skip: Platform.isWindows);

  test('AppImage: when it cannot be replaced the old one stays and nothing restarts', () async {
    final ordner = Directory(p.join(heim.path, 'ziel'))..createSync();
    final ziel = File(p.join(ordner.path, 'moocp.AppImage'))..writeAsStringSync('alt');
    final s = weg(UpdatePaket.appImage,
        programm: '/tmp/.mount_x/usr/bin/moocp',
        umgebung: {'APPIMAGE': ziel.path, 'APPDIR': '/tmp/.mount_x'})!;
    await expectLater(s.installieren(File(p.join(heim.path, 'fehlt'))), throwsA(isA<UpdateFehler>()));
    expect(ziel.readAsStringSync(), 'alt');
    expect(ordner.listSync(), hasLength(1));
    expect(gestartet, isEmpty);
  });

  group('.deb', () {
    Future<(SelbstUpdateErgebnis, List<List<String>>)> lauf(int code) async {
      final aufrufe = <List<String>>[];
      final s = weg(UpdatePaket.deb, programm: '/opt/moocp/moocp', pkexecCode: code, aufrufe: aufrufe)!;
      return (await s.installieren(File('/x/moocp_1_amd64.deb')), aufrufe);
    }

    test('installs with apt through pkexec and restarts', () async {
      final (ergebnis, aufrufe) = await lauf(0);
      expect(ergebnis, SelbstUpdateErgebnis.beenden);
      expect(aufrufe.single,
          ['/usr/bin/pkexec', '/usr/bin/apt-get', 'install', '-y', '--allow-downgrades', '/x/moocp_1_amd64.deb']);
      expect(gestartet.single.argumente.last, '/opt/moocp/moocp');
    });

    test('a dismissed password prompt means the browser', () async {
      for (final code in [126, 127]) {
        expect((await lauf(code)).$1, SelbstUpdateErgebnis.browser);
      }
      expect(gestartet, isEmpty);
    });

    test('a failing apt is reported and nothing restarts', () async {
      await expectLater(lauf(100), throwsA(isA<UpdateFehler>()));
      expect(gestartet, isEmpty);
    });
  });

  // The helper of the per-user installer, really executed by /bin/sh: a
  // stand-in process is the running app, a stand-in package the installer.
  group('per-user installer: the waiting helper', () {
    Future<List<String>> lauf({required int code}) async {
      final ziel = Directory(p.join(heim.path, 'opt'))..createSync();
      File(p.join(ziel.path, '.moocp-installiert')).writeAsStringSync('alt\n');
      final log = p.join(heim.path, 'log');
      // The app that moocp restarts afterwards reports which version it is.
      final programm = File(p.join(ziel.path, 'moocp'))
        ..writeAsStringSync('#!/bin/sh\necho gestartet alt >> "$log"\n');
      Process.runSync('chmod', ['755', programm.path]);
      final paket = File(p.join(heim.path, 'moocp_setup_2.run'))
        ..writeAsStringSync('echo "installiert \$*" >> "$log"\n'
            'printf \'#!/bin/sh\\necho gestartet neu >> "$log"\\n\' > "${programm.path}"\n'
            'exit $code\n');
      final app = await Process.start('sleep', ['0.5']);
      final s = SelbstUpdate.fuer(UpdatePaket.run,
          linux: true,
          programm: programm.path,
          umgebung: const {},
          prozess: app.pid,
          starter: (befehl, argumente, {modus = ProcessStartMode.normal, dazu = const {}}) async {
        final h = await Process.start(befehl, argumente);
        expect(await h.exitCode, 0);
        return h;
      })!;
      await s.installieren(paket);
      expect(paket.existsSync(), isFalse);
      expect(Directory('${paket.path}.alt').existsSync(), isFalse);
      return File(log).readAsLinesSync();
    }

    test('waits, installs into the old folder, starts the new version', () async {
      expect(await lauf(code: 0), ['installiert --still --ziel=${heim.path}/opt', 'gestartet neu']);
    });

    test('a failing installer: the old files come back and the old version starts', () async {
      expect(await lauf(code: 1), ['installiert --still --ziel=${heim.path}/opt', 'gestartet alt']);
    });
  }, skip: Platform.isWindows);
}
