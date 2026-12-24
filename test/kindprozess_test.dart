// Der Schlüssel eines Entwicklungs-Plugins vererbt sich an kein Programm, das
// moocp startet (plattform/kindprozess.dart): die Umgebung eines Kindes, ein
// echtes Kind mit Enkel, und der Quelltext, der keinen anderen Weg zum Starten
// eines Programms kennt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/kindprozess.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Umgebung eines Kindprozesses', () {
    test('ohne den Schlüssel, alles andere bleibt', () {
      final u = kindUmgebung(von: const {schluesselVariable: 'geheim', 'PATH': '/bin', 'HOME': '/home/erika'});
      expect(u.containsKey(schluesselVariable), isFalse);
      expect(u, {'PATH': '/bin', 'HOME': '/home/erika'});
    });

    test('unter Windows in jeder Schreibweise', () {
      final u = kindUmgebung(von: const {'moocp_plugin_schluessel': 'geheim', 'Path': 'C:\\'}, windows: true);
      expect(u, {'Path': 'C:\\'});
    });

    test('ein gestartetes Plugin bekommt seinen eigenen Schlüssel', () {
      final u = kindUmgebung(von: const {schluesselVariable: 'alt'}, dazu: const {schluesselVariable: 'frisch'});
      expect(u[schluesselVariable], 'frisch');
    });
  });

  test('kein Process.start oder Process.run in lib/ an kindprozess.dart vorbei', () {
    // Ohne die Kommentare: Die nennen die Aufrufe gerade, um zu sagen, wo sie
    // stehen dürfen.
    //
    // Der Test sieht nur den Quelltext unter lib/, nicht die Pakete von
    // Dritten. Unter denen in pubspec.yaml starten nur Teile Programme, die die
    // App nicht benutzt: der stdio-Client von mcp_dart (die App spricht MCP
    // nur über HTTP) und die Linux-Teile von package_info_plus und
    // xdg_directories (die App läuft unter Windows und macOS, E24). Wer ein
    // Paket aufnimmt, sieht nach, ob es selbst Programme startet: Ein solches
    // Programm erbte den Schlüssel eines Entwicklungs-Plugins.
    final aufruf = RegExp(r'\bProcess\s*\.\s*(start|run|runSync)\b');
    final vorbei = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final pfad = p.posix.joinAll(p.split(f.path));
      if (pfad == 'lib/plattform/kindprozess.dart') continue;
      final code = f.readAsLinesSync().where((z) => !z.trimLeft().startsWith('//')).join('\n');
      if (aufruf.hasMatch(code)) vorbei.add(pfad);
    }
    expect(vorbei, isEmpty, reason: 'Programme startet nur plattform/kindprozess.dart');
  });

  test('kindprozess.dart gibt jedem Aufruf die Umgebung ohne Schlüssel', () {
    final code = File('lib/plattform/kindprozess.dart')
        .readAsLinesSync()
        .where((z) => !z.trimLeft().startsWith('//'))
        .join('\n');
    final aufrufe = RegExp(r'\bProcess\s*\.\s*(start|run|runSync)\s*\(').allMatches(code).length;
    expect(aufrufe, 3);
    expect(RegExp(r'includeParentEnvironment:\s*false').allMatches(code).length, aufrufe);
    expect(RegExp(r'environment:\s*kindUmgebung\(').allMatches(code).length, aufrufe);
  });
}
