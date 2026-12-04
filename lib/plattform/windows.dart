import 'dart:io';

import 'package:path/path.dart' as p;

import 'kindprozess.dart';
import 'plattform.dart';

/// Windows: Prozesse des Browsers über PowerShell.
class WindowsProzesse implements PlattformProzesse {
  @override
  Future<int> prozesseBeenden(Directory profil, String programm) async {
    final exe = p.basename(programm);
    String ps(String s) => s.replaceAll("'", "''");
    try {
      final r = await prozessAusfuehren('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "\$p = @(Get-CimInstance Win32_Process -Filter \"Name='${ps(exe)}'\" | Where-Object "
            "{ \$_.CommandLine -and \$_.CommandLine.Contains('${ps(profil.path)}') }); "
            r"$p | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; $p.Count",
      ]);
      return int.tryParse('${r.stdout}'.trim()) ?? -1;
    } on ProcessException {
      return -1;
    }
  }
}

/// Beendet den Prozess [pid] und alle, die er gestartet hat (`taskkill /T`).
/// Windows beendet die Kinder eines Prozesses nicht mit ihm; `/T` geht den
/// Baum über die Elternnummer ab und muss deshalb laufen, solange [pid] noch
/// lebt. Fehlt taskkill, bleibt es beim Prozess selbst (plattform.dart).
Future<void> prozessbaumBeendenWindows(int pid) async {
  try {
    await prozessAusfuehren('taskkill',['/PID', '$pid', '/T', '/F']);
  } on ProcessException {
    // Ohne taskkill beendet der Aufrufer nur den Prozess selbst.
  }
}
