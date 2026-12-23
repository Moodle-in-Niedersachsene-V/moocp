// Linux: the installed app replaces itself after the click (#138). No test here
// ever installs anything: processes are doubles, or shell scripts that only
// work inside a temporary folder.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/neustart.dart';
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
    bool beschreibbar = true,
  }) =>
      SelbstUpdate.fuer(
        paket,
        linux: linux,
        programm: programm,
        umgebung: umgebung,
        gibtEs: dateien.contains,
        beschreibbar: (_) => beschreibbar,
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

    test('an AppImage in a folder moocp may not write to: the browser', () {
      expect(
          weg(UpdatePaket.appImage,
              programm: '/tmp/.mount_x/usr/bin/moocp',
              umgebung: {'APPIMAGE': '/opt/m.AppImage', 'APPDIR': '/tmp/.mount_x'},
              beschreibbar: false),
          isNull);
    });

    test('a restart never runs a foreign APPIMAGE', () {
      expect(
          neustartProgramm(
              umgebung: {'APPIMAGE': '/home/e/other.AppImage', 'APPDIR': '/tmp/.mount_other'},
              laufend: '/opt/moocp/moocp',
              linux: true),
          '/opt/moocp/moocp');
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
          ['/usr/bin/pkexec', '/usr/bin/apt-get', 'install', '-y', '--no-remove', '--allow-downgrades', '/x/moocp_1_amd64.deb']);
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
    late String log, ziel;
    late SelbstUpdate s;
    late File paket;
    late Process helfer;
    late Map<String, String> umgebung;

    Future<void> starten(String installer) async {
      ziel = p.join(heim.path, 'opt');
      Directory(ziel).createSync();
      File(p.join(ziel, '.moocp-installiert')).writeAsStringSync('alt\n');
      log = p.join(heim.path, 'log');
      umgebung = {'XDG_RUNTIME_DIR': heim.path};
      // The app that moocp restarts afterwards reports which version it is and
      // whether the helper still claims to be running.
      final programm = File(p.join(ziel, 'moocp'))
        ..writeAsStringSync('#!/bin/sh\n'
            '[ -e "${heim.path}/moocp/moocp_update/helfer.pid" ] && echo Marke >> "$log"\n'
            'echo gestartet alt >> "$log"\n');
      Process.runSync('chmod', ['755', programm.path]);
      final app = await Process.start('sleep', ['0.3']);
      s = SelbstUpdate.fuer(UpdatePaket.run,
          linux: true,
          programm: programm.path,
          umgebung: umgebung,
          prozess: app.pid,
          starter: (befehl, argumente, {modus = ProcessStartMode.normal, dazu = const {}}) async =>
              helfer = await Process.start(befehl, argumente))!;
      paket = File(p.join(s.ablage().path, 'moocp_setup_2.run'))..writeAsStringSync(installer);
      await s.installieren(paket);
    }

    String installer(int code, [String vorher = '']) => 'echo "installiert \$*" >> "$log"\n'
        '$vorher\n'
        'printf \'#!/bin/sh\\necho gestartet neu >> "$log"\\n\' > "${p.join(heim.path, 'opt', 'moocp')}"\n'
        'exit $code\n';

    Future<List<String>> ende() async {
      expect(await helfer.exitCode, 0);
      return File(log).readAsLinesSync();
    }

    List<FileSystemEntity> reste() => Directory(p.join(heim.path, 'moocp', 'moocp_update')).listSync();

    test('waits, installs into the old folder, starts the new version', () async {
      log = p.join(heim.path, 'log');
      await starten(installer(0));
      expect(await ende(), ['installiert --still --ziel=$ziel', 'gestartet neu']);
      expect(reste(), isEmpty);
    });

    test('a failing installer: the old files come back and the old version starts', () async {
      log = p.join(heim.path, 'log');
      await starten(installer(1));
      expect(await ende(), ['installiert --still --ziel=$ziel', 'gestartet alt']);
      expect(reste(), isEmpty);
      expect(s.sicherung(), isNull);
      expect(Directory(ziel).statSync().mode & 0x3f, isNot(0), reason: 'the folder keeps its rights');
    });

    test('while it installs, a newly started app knows it has to leave', () async {
      log = p.join(heim.path, 'log');
      final weiter = p.join(heim.path, 'weiter');
      await starten(installer(0, 'while [ ! -e "$weiter" ]; do sleep 0.1; done'));
      while (!File(log).existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(SelbstUpdate.helferLaeuft(umgebung: umgebung), isTrue);
      File(weiter).createSync();
      await ende();
      expect(SelbstUpdate.helferLaeuft(umgebung: umgebung), isFalse);
    });

    test('a number that now belongs to another process is not the helper', () {
      final env = {'XDG_RUNTIME_DIR': heim.path};
      final ordner = weg(UpdatePaket.run, umgebung: env)!.ablage();
      File(p.join(ordner.path, 'helfer.pid')).writeAsStringSync('$pid\n');
      expect(SelbstUpdate.helferLaeuft(umgebung: env), isFalse);
    });

    test('if the old files cannot be put back, the copy is kept and named', () async {
      log = p.join(heim.path, 'log');
      // Nothing in the folder can be removed or created any more.
      await starten(installer(1, 'chmod 555 "${p.join(heim.path, 'opt')}"'));
      try {
        await ende();
        final sicherung = s.sicherung()!;
        expect(File(p.join(sicherung, '.moocp-installiert')).readAsStringSync(), 'alt\n');
        s.aufraeumen();
        expect(Directory(sicherung).existsSync(), isTrue);
      } finally {
        Process.runSync('chmod', ['755', ziel]);
      }
    });
  }, skip: Platform.isWindows);
}
