// Unit tests for process-family discovery, exit checks, Windows FFI layout/time
// helpers, and live plugin replacement backoff & call counts (#828).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/plattform/prozess_windows.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';

class _FakeProcess implements Process {
  _FakeProcess(this.pid) {
    _stdinController.stream.listen(
      (_) {},
      onDone: () {
        if (!_exit.isCompleted) _exit.complete(0);
      },
    );
  }

  @override
  final int pid;

  // Closed by the code under test via `stdin.close()`.
  // ignore: close_sinks
  final _stdinController = StreamController<List<int>>();
  // ignore: close_sinks
  late final IOSink _stdinSink = IOSink(_stdinController.sink);
  final _exit = Completer<int>();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(-1);
    return true;
  }

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  IOSink get stdin => _stdinSink;

  @override
  Stream<List<int>> get stdout => const Stream.empty();
}

Map<String, Object?> _manifest(String version) => {
  'name': 'LiveTest',
  'shortName': 'livetest',
  'version': version,
  'apiVersion': 3,
  'tools': false,
  'program': 'prog.bin',
  'publisher': 'Test',
};

File _archiveFor(Directory dir, String version) {
  final zip = Archive()
    ..addFile(ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(_manifest(version)))))
    ..addFile(ArchiveFile.bytes('prog.bin', utf8.encode('v$version'))..mode = 0x1ed);
  final bytes = ZipEncoder().encode(zip);
  final file = File(p.join(dir.path, 'livetest_$version.moocp'))..writeAsBytesSync(bytes);
  File('${file.path}.sha256').writeAsStringSync('${sha256.convert(bytes)}  livetest_$version.moocp\n');
  return file;
}

void main() {
  group('Windows process-table helpers', () {
    test('PROCESSENTRY32W struct size matches 64-bit Windows layout', () {
      expect(windowsProcessEntry32WSize, 568);
    });

    test('formatWindowsFileTime truncates 100 ns FILETIME to microsecond precision for PowerShell compatibility', () {
      // 0x01DC7AC7_97BE0000 = 134117086577164288 (bit 31 set in lowDateTime);
      // truncated to microsecond resolution (multiple of 10) = 134117086577164280,
      // matching PowerShell Win32_Process.CreationDate.ToFileTimeUtc().
      expect(formatWindowsFileTime(0x97BE0000, 0x01DC7AC7), '134117086577164280');
      // Two 100 ns timestamps within the same microsecond produce the exact same token.
      expect(
        formatWindowsFileTime(0x97BE0000 - 8, 0x01DC7AC7),
        formatWindowsFileTime(0x97BE0000, 0x01DC7AC7),
      );
      expect(formatWindowsFileTime(10, 0), '10');
      expect(formatWindowsFileTime(0, 1), '4294967290');
      expect(formatWindowsFileTime(0, 0), isNull);
    });

    test('windowsCimPidFilter and parseWindowsCimStartTimes handle denied-PID fallback output', () {
      expect(windowsCimPidFilter([42, 108]), 'ProcessId=42 OR ProcessId=108');
      final parsed = parseWindowsCimStartTimes('42 134117086577164288\n108 unknown\n');
      expect(parsed.containsKey(42), isTrue);
      expect(parsed[42], '134117086577164280');
      expect(parsed.containsKey(108), isTrue);
      expect(parsed[108], isNull);
      expect(parsed.containsKey(999), isFalse);
    });

    test(
      'windowsProcessTable reads current process and spawned child on Windows',
      () async {
        final selfTable = windowsProcessTable(targetPids: {pid});
        expect(selfTable, isNotNull);
        expect(selfTable![pid]?.startToken, isNotNull);

        final child = await Process.start('cmd', ['/c', 'ping -n 30 127.0.0.1 >NUL']);
        try {
          final familyTable = windowsProcessTable(rootPid: pid);
          expect(familyTable, isNotNull);
          final childEntry = familyTable![child.pid];
          expect(childEntry, isNotNull);
          expect(childEntry!.parentPid, pid);
          expect(childEntry.startToken, isNotNull);

          final childToken = childEntry.startToken!;
          child.kill(ProcessSignal.sigkill);
          await child.exitCode;

          final afterTable = windowsProcessTable(targetPids: {child.pid});
          expect(afterTable, isNotNull);
          expect(isProcessFamilyExited({child.pid: childToken}, afterTable!), isTrue);
        } finally {
          child.kill(ProcessSignal.sigkill);
        }
      },
      skip: Platform.isWindows ? false : 'tests native Win32 FFI process table on Windows',
    );

    test('collectDescendantPids finds transitive children and guards against self-parenting and cycles', () {
      final parentByPid = <int, int>{
        0: 0, // Windows System Idle Process self-parent
        4: 0,
        100: 4,
        200: 100,
        201: 100,
        300: 200,
        400: 401, // cycle unrelated to root
        401: 400,
        999: 4,
      };
      expect(collectDescendantPids(parentByPid, 100), {100, 200, 201, 300});
      expect(collectDescendantPids(parentByPid, 999), {999});
      expect(collectDescendantPids(parentByPid, 777), {777});
      expect(collectDescendantPids(parentByPid, 400), {400, 401});
    });
  });

  group('isProcessFamilyExited', () {
    test('returns true when empty, absent, or PID was reused with a different start token', () {
      expect(isProcessFamilyExited(const {}, const {}), isTrue);
      expect(
        isProcessFamilyExited(const {100: 't1', 200: 't2'}, const {
          300: (parentPid: 1, startToken: 't3'),
        }),
        isTrue,
      );
      expect(
        isProcessFamilyExited(const {100: 't1'}, const {
          100: (parentPid: 1, startToken: 't1-reused'),
        }),
        isTrue,
      );
    });

    test('returns false when any process still matches or has an unknown start token', () {
      expect(
        isProcessFamilyExited(const {100: 't1', 200: 't2'}, const {
          200: (parentPid: 100, startToken: 't2'),
        }),
        isFalse,
      );
      expect(
        isProcessFamilyExited(const {100: 'unbekannt'}, const {
          100: (parentPid: 1, startToken: 't1'),
        }),
        isFalse,
      );
      expect(
        isProcessFamilyExited(const {100: 't1'}, const {
          100: (parentPid: 1, startToken: null),
        }),
        isFalse,
      );
    });
  });

  group('Live plugin replacement polling and call counts', () {
    late Directory tmp;
    late Directory pluginsDir;
    late Protokoll protocol;
    late Plugins plugins;
    late StreamableMcpServer? mcpServer;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('moocp_live_replace_');
      pluginsDir = Directory(p.join(tmp.path, 'plugins'))..createSync(recursive: true);
      final pluginDir = Directory(p.join(pluginsDir.path, 'livetest'))..createSync(recursive: true);
      File(p.join(pluginDir.path, 'plugin.json')).writeAsStringSync(jsonEncode(_manifest('1.0.0')));
      File(p.join(pluginDir.path, 'prog.bin')).writeAsStringSync('v1.0.0');
      protocol = Protokoll();
      final profil = beispielProfil('p1', 'moodle', await freierPort());
      final settings = EinstellungenOhneDatei(profile: [profil]);
      plugins = await Plugins.laden(settings, protocol, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profil.kennung});
      mcpServer = null;
    });

    tearDown(() async {
      await mcpServer?.stop();
      await ordnerLoeschen(tmp);
    });

    Future<LaufendePlugins> startFakeRunning({
      required int pid,
      required ProcessTableReader processTable,
      required Future<void> Function(Duration) replaceDelay,
    }) async {
      final running = LaufendePlugins(
        protocol,
        processTable: processTable,
        replaceDelay: replaceDelay,
        starter: (program, args, {required umgebung, required arbeitsordner}) async {
          final port = int.parse(args[args.indexOf('--port') + 1]);
          final key = umgebung[schluesselVariable]!;
          final server = StreamableMcpServer(
            serverFactory: (_) => McpServer(const Implementation(name: 'livetest', version: '1.0.0')),
            host: '127.0.0.1',
            port: port,
            path: '/mcp',
            enableJsonResponse: true,
            allowedHosts: const {'127.0.0.1', 'localhost'},
            authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $key',
          );
          await server.start();
          mcpServer = server;
          return _FakeProcess(pid);
        },
      );
      await running.starten(plugins, eingebaut: const {});
      expect(running.laeuft(plugins.eintraege.single), isTrue);
      return running;
    }

    test('completes immediately with 2 process-table calls and 0 backoff waits when plugin exits cleanly', () async {
      final calls = <({Set<int>? targetPids, int? rootPid})>[];
      final delays = <Duration>[];
      final running = await startFakeRunning(
        pid: 4200,
        replaceDelay: (d) async => delays.add(d),
        processTable: ({targetPids, rootPid}) async {
          calls.add((targetPids: targetPids, rootPid: rootPid));
          if (rootPid != null) {
            return {
              4200: (parentPid: 1, startToken: '134116992000000000'),
              4201: (parentPid: 4200, startToken: '134116992000000001'),
            };
          }
          // Both plugin and child exited before the first exit check.
          return {1: (parentPid: 0, startToken: '1')};
        },
      );
      addTearDown(running.beenden);

      final installed = await running.archivInstallieren(
        _archiveFor(tmp, '1.1.0'),
        plugins: plugins,
        pluginsOrdner: pluginsDir,
        herkunft: PluginInstallationsherkunft.datei,
        update: plugins.eintraege.single,
      );

      expect(installed, isTrue);
      expect(delays, isEmpty);
      expect(calls, hasLength(2));
      expect(calls[0].rootPid, 4200);
      expect(calls[1].targetPids, {4200, 4201});
      expect(plugins.eintraege.single.beschreibung?.version, '1.1.0');
    });

    test('uses progressive backoff while child process exits and succeeds as soon as child is gone', () async {
      var exitChecks = 0;
      final delays = <Duration>[];
      final running = await startFakeRunning(
        pid: 5100,
        replaceDelay: (d) async => delays.add(d),
        processTable: ({targetPids, rootPid}) async {
          if (rootPid != null) {
            return {
              5100: (parentPid: 1, startToken: 's-root'),
              5101: (parentPid: 5100, startToken: 's-child'),
            };
          }
          exitChecks++;
          if (exitChecks < 4) {
            // Child 5101 is still shutting down during the first 3 polls.
            return {5101: (parentPid: 5100, startToken: 's-child')};
          }
          // On the 4th poll, PID 5101 was reused by an unrelated process.
          return {5101: (parentPid: 1, startToken: 's-reused')};
        },
      );
      addTearDown(running.beenden);

      final installed = await running.archivInstallieren(
        _archiveFor(tmp, '1.1.0'),
        plugins: plugins,
        pluginsOrdner: pluginsDir,
        herkunft: PluginInstallationsherkunft.datei,
        update: plugins.eintraege.single,
      );

      expect(installed, isTrue);
      expect(exitChecks, 4);
      expect(delays, const [
        Duration(milliseconds: 25),
        Duration(milliseconds: 50),
        Duration(milliseconds: 100),
      ]);
      expect(plugins.eintraege.single.beschreibung?.version, '1.1.0');
    });

    test('stops after 20 attempts with 19 progressive waits and leaves update pending when child stays open', () async {
      var exitChecks = 0;
      final delays = <Duration>[];
      final running = await startFakeRunning(
        pid: 6100,
        replaceDelay: (d) async => delays.add(d),
        processTable: ({targetPids, rootPid}) async {
          if (rootPid != null) {
            return {
              6100: (parentPid: 1, startToken: 's-root'),
              6101: (parentPid: 6100, startToken: 's-child'),
            };
          }
          exitChecks++;
          return {6101: (parentPid: 6100, startToken: 's-child')};
        },
      );
      addTearDown(running.beenden);

      final installed = await running.archivInstallieren(
        _archiveFor(tmp, '1.1.0'),
        plugins: plugins,
        pluginsOrdner: pluginsDir,
        herkunft: PluginInstallationsherkunft.datei,
        update: plugins.eintraege.single,
      );

      expect(installed, isFalse);
      expect(exitChecks, 20);
      expect(delays, [
        const Duration(milliseconds: 25),
        const Duration(milliseconds: 50),
        const Duration(milliseconds: 100),
        const Duration(milliseconds: 200),
        ...List.filled(15, const Duration(milliseconds: 300)),
      ]);
      expect(running.installationWartet(plugins.eintraege.single), isTrue);
      expect(running.installationFailed('livetest'), isFalse);
      expect(plugins.eintraege.single.beschreibung?.version, '1.0.0');
    });

    test('aborts preparation cleanly when process table cannot be read', () async {
      final running = await startFakeRunning(
        pid: 7100,
        replaceDelay: (_) async {},
        processTable: ({targetPids, rootPid}) async => null,
      );
      addTearDown(running.beenden);

      await expectLater(
        running.archivInstallieren(
          _archiveFor(tmp, '1.1.0'),
          plugins: plugins,
          pluginsOrdner: pluginsDir,
          herkunft: PluginInstallationsherkunft.datei,
          update: plugins.eintraege.single,
        ),
        throwsA(isA<PluginFehler>().having((e) => e.grund, 'grund', contains('nicht sicher ermittelt'))),
      );
      expect(running.laeuft(plugins.eintraege.single), isTrue);
    });
  });
}
