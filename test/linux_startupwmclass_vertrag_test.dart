// Unter Wayland ordnet GNOME ein Fenster seinem Menüeintrag über die app_id zu.
// Die App meldet sich mit APPLICATION_ID aus linux/CMakeLists.txt; jeder
// Menüeintrag, den moocp schreibt oder baut, muss denselben Wert als
// StartupWMClass tragen, sonst zeigt die Seitenleiste ein Ersatzsymbol.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/installer/installer_logik.dart';

String _anwendungsId() {
  final treffer = RegExp(r'^\s*set\(APPLICATION_ID "([^"]+)"\)', multiLine: true)
      .firstMatch(File('linux/CMakeLists.txt').readAsStringSync());
  expect(treffer, isNotNull, reason: 'APPLICATION_ID fehlt in linux/CMakeLists.txt');
  return treffer!.group(1)!;
}

List<String> _klassen(String inhalt) =>
    RegExp(r'^StartupWMClass=(.*)$', multiLine: true)
        .allMatches(inhalt)
        .map((m) => m.group(1)!.trim())
        .toList();

void main() {
  test('Installer-Menüeintrag trägt die APPLICATION_ID als StartupWMClass', () {
    final s = desktopInhalt(exe: '/x/moocp', deinstallieren: '/x/moocp-deinstallieren');
    expect(_klassen(s), [_anwendungsId()]);
  });

  for (final skript in ['tool/linux_deb.sh', 'tool/linux_appimage.sh']) {
    test('$skript trägt die APPLICATION_ID als StartupWMClass', () {
      expect(_klassen(File(skript).readAsStringSync()), [_anwendungsId()]);
    });
  }
}
