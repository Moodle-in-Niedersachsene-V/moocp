// Die macOS-Zweige: Einstellungsordner (auf jedem Rechner prüfbar), die
// Einzelstart-Sperre über den Unix-Socket (Mac und Linux) und die Suche nach
// den KI-Werkzeugen unter macOS (nur auf dem Mac, dort gilt POSIX-Pfadrecht).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/einzelstart.dart';
import 'package:moocp/plattform/signatur_mac.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Einstellungsordner', () {
    test('auf dem Mac unter Application Support, mit HOME', () {
      expect(
        einstellungenOrdnerFuer({'HOME': '/Users/x'}, macos: true),
        p.join('/Users/x', 'Library', 'Application Support', 'moocp'),
      );
    });

    test('ohne APPDATA unter Windows ein klarer Fehler statt Temp-Ordner', () {
      expect(() => einstellungenOrdnerFuer({}, macos: false), throwsA(isA<StateError>()));
    });

    test('unter Windows unter APPDATA', () {
      expect(
        einstellungenOrdnerFuer({'APPDATA': r'C:\Users\x\AppData\Roaming'}, macos: false),
        p.join(r'C:\Users\x\AppData\Roaming', 'moocp'),
      );
    });
  });

  group('Einzelstart', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('einzel'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('zweiter Start bekommt keine Sperre, die erste meldet das Fokus-Signal', () async {
      final erster = await Einzelstart.sichern(tmp.path, unix: true);
      expect(erster, isNotNull);
      final fokus = expectLater(erster!.fokus.first, completes);

      final zweiter = await Einzelstart.sichern(tmp.path, unix: true);
      expect(zweiter, isNull);
      await fokus;
      await erster.schliessen();
    });

  }, skip: Platform.isWindows ? 'Unix-Socket-Sperre gibt es nur auf Mac und Linux' : null);

  group('KI-Werkzeuge unter macOS', () {
    late Directory tmp;
    EinrichtungsUmgebung env(
      Map<String, String> variablen, {
      List<String>? appOrdner,
      bool Function(String exe)? claudeSigniertMac,
    }) =>
        EinrichtungsUmgebung(
          variablen: variablen,
          // Nichts außerhalb des Testordners finden, auch kein Homebrew-claude des Rechners.
          programmOrdner: const [],
          appOrdner: appOrdner,
          claudeSigniertMac: claudeSigniertMac ?? vonAnthropicMac,
        );

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('kiwerk');
    });
    tearDown(() {
      tmp.deleteSync(recursive: true);
    });

    void programm(String pfad) {
      File(pfad)
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\n');
    }

    test('claude im PATH, Trennung mit Doppelpunkt, ohne .exe', () {
      programm(p.join(tmp.path, 'bin', 'claude'));
      final gefunden =
          claudeFinden(env({'HOME': p.join(tmp.path, 'heim'), 'PATH': '/gibtsnicht:${p.join(tmp.path, 'bin')}'}));
      expect(gefunden, p.join(tmp.path, 'bin', 'claude'));
    });

    group('Claude Code aus Claude Desktop', () {
      late String heim;
      late String exe;
      setUp(() {
        heim = p.join(tmp.path, 'heim');
        exe = p.join(heim, 'Library', 'Application Support', 'Claude', 'claude-code', '2.1.317', '91184d3d9ba3',
            'claude.app', 'Contents', 'MacOS', 'claude');
        programm(exe);
      });

      test('ohne Signatur von Anthropic nicht gefunden', () {
        expect(claudeFinden(env({'HOME': heim, 'PATH': ''}, claudeSigniertMac: (_) => false)), isNull);
      });

      test('echte Signaturprüfung: Anthropic ja, ein Programm von Apple nein', () {
        final echt = Directory(p.join(Platform.environment['HOME'] ?? '/nicht', 'Library', 'Application Support',
            'Claude', 'claude-code'));
        final exe = echt.existsSync()
            ? echt
                .listSync(recursive: true)
                .whereType<File>()
                .map((f) => f.path)
                .firstWhere((f) => f.endsWith('claude.app/Contents/MacOS/claude'), orElse: () => '')
            : '';
        if (exe.isNotEmpty) expect(vonAnthropicMac(exe), isTrue);
        expect(vonAnthropicMac('/bin/ls'), isFalse);
        expect(vonAnthropicMac(p.join(tmp.path, 'gibtsnicht')), isFalse);
      });
    });

    test('Antigravity findet agy im PATH und Antigravity.app in Applications', () {
      final heim = p.join(tmp.path, 'heim');
      programm(p.join(tmp.path, 'bin', 'agy'));
      final ag = Antigravity(env({'HOME': heim, 'PATH': p.join(tmp.path, 'bin')}));
      expect(ag.exe, p.join(tmp.path, 'bin', 'agy'));
      expect(ag.heim.path, p.join(heim, '.gemini', 'config'));

      Directory(p.join(tmp.path, 'Applications', 'Antigravity.app')).createSync(recursive: true);
      final app = Antigravity(env({'HOME': heim, 'PATH': ''}, appOrdner: [p.join(tmp.path, 'Applications')]));
      expect(app.desktopApp, p.join(tmp.path, 'Applications', 'Antigravity.app'));
      expect(app.gefunden, isTrue);
    });
  }, skip: Platform.isMacOS ? null : 'Suche nach Programmen unter macOS nur auf dem Mac');

  test('ohne Benutzerordner lösen sich die Orte der KI-Werkzeuge nicht relativ auf', () {
    // Ohne HOME (Windows: USERPROFILE) fiele `.codex` in den Arbeitsordner.
    final leer = EinrichtungsUmgebung(variablen: const {});
    expect(() => CodexCli(leer).heim, throwsStateError);
    expect(() => ClaudeCode(leer).konfiguration, throwsStateError);
    expect(() => LmStudio(leer).heim, throwsStateError);
    expect(() => Antigravity(leer).heim, throwsStateError);
    // Mit verlegtem Ordner braucht es den Benutzerordner nicht.
    expect(CodexCli(EinrichtungsUmgebung(variablen: {'CODEX_HOME': p.join('a', 'codex')})).heim.path,
        p.join('a', 'codex'));
    expect(ClaudeCode(EinrichtungsUmgebung(variablen: {'CLAUDE_CONFIG_DIR': p.join('a', 'claude')})).konfiguration.path,
        p.join('a', 'claude', '.claude.json'));
  });
}
