// E15: Installieren ersetzt Programmdateien unabhängig von der Versionsrichtung.
// Der echte Windows-Lauf bleibt zusätzlich nötig; hier wird nichts installiert.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows-Installation ersetzt Programmdateien ohne Deinstallation oder Versionssperre', () {
    final code = File('installer/moocp.nsi').readAsLinesSync()
        .where((zeile) => !zeile.trimLeft().startsWith(';')).join('\n');
    final installieren = code.substring(0, code.indexOf('Section "Uninstall"'));
    expect(installieren, contains('!insertmacro ProgrammEntfernen'));
    expect(installieren, contains('File /r /x *.alt'));
    expect(installieren, contains(r'Delete "$INSTDIR\${EXE}"'));
    expect(installieren, isNot(contains(r'RMDir /r "$APPDATA')));
    expect(installieren, isNot(contains('ExecWait')));
    expect(installieren, isNot(contains('VersionCompare')));
    expect(installieren, isNot(contains('GetDLLVersion')));
    expect(installieren, isNot(contains('ReadRegStr')));
  });
}
