// Startet moocp nach dem Beenden noch einmal. Der Aufrufer beendet die App
// danach regulär (_beenden in main.dart: Plugins zu, Arbeitsordner leeren,
// Fenster schließen); hier läuft nur das Hilfsprogramm, das auf das Ende
// dieses Prozesses wartet und dann die App startet. Es muss warten: Unter
// Windows hält der erste Prozess den Mutex, auf dem Mac und unter Linux den
// Socket des Einzelstarts (einzelstart.dart); eine zu früh gestartete zweite
// App würde sich dort nur melden und enden.
//
// Der Pfad und die Prozessnummer gehen nicht in die Kommandozeile eines
// Skripts, sondern als Argument (Mac, Linux) oder Umgebungsvariable
// (Windows), damit kein Zeichen im Pfad als Befehl gelesen wird.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'kindprozess.dart';

/// Wie das Hilfsprogramm gestartet wird; Tests setzen ein Double ein, damit nie
/// ein echtes startet.
typedef NeustartStarter = Future<Process> Function(
  String programm,
  List<String> argumente, {
  ProcessStartMode modus,
  Map<String, String> dazu,
});

Future<Process> _starten(
  String programm,
  List<String> argumente, {
  ProcessStartMode modus = ProcessStartMode.detached,
  Map<String, String> dazu = const {},
}) => prozessStarten(programm, argumente, modus: modus, dazu: dazu);

/// Das AppImage, aus dem [programm] läuft, sonst null. APPIMAGE allein genügt
/// nicht: Es erbt auch, was aus einem fremden AppImage gestartet wird; die App
/// selbst läuft dann nicht aus dessen Einhängeort (APPDIR).
String? eigenesAppImage(Map<String, String> umgebung, String programm) {
  final datei = umgebung['APPIMAGE'], ordner = umgebung['APPDIR'];
  if (datei == null || datei.isEmpty || ordner == null || ordner.isEmpty) return null;
  return p.posix.isWithin(ordner, programm) ? datei : null;
}

/// Die Datei, die moocp neu startet: beim AppImage dessen eigener Pfad (die
/// laufende Datei liegt in einem Einhängeort, der mit dem Ende verschwindet),
/// sonst die laufende ausführbare Datei.
String neustartProgramm({
  Map<String, String>? umgebung,
  String? laufend,
  bool? linux,
}) {
  final env = umgebung ?? Platform.environment;
  final exe = laufend ?? Platform.resolvedExecutable;
  return (linux ?? Platform.isLinux) ? eigenesAppImage(env, exe) ?? exe : exe;
}

/// Startet das Hilfsprogramm, das auf das Ende von Prozess [prozess] (Vorgabe: dieser) wartet (höchstens
/// 20 Sekunden) und dann moocp startet. Wirft, wenn es sich nicht starten lässt;
/// dann darf die App nicht beenden.
Future<void> appNeustartVorbereiten({
  int? prozess,
  String? programm,
  bool? windows,
  NeustartStarter starter = _starten,
}) async {
  final nummer = prozess ?? pid;
  final exe = programm ?? neustartProgramm();
  if (windows ?? Platform.isWindows) {
    await starter(
      'powershell.exe',
      const [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        r'Wait-Process -Id ([int]$env:MOOCP_NEUSTART_PID) -Timeout 20 -ErrorAction SilentlyContinue; '
            r'Start-Process -FilePath $env:MOOCP_NEUSTART_EXE',
      ],
      modus: ProcessStartMode.detached,
      dazu: {'MOOCP_NEUSTART_PID': '$nummer', 'MOOCP_NEUSTART_EXE': exe},
    );
    return;
  }
  await starter('/bin/sh', [
    '-c',
    r'i=0; while kill -0 "$1" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i+1)); done; exec "$2"',
    'moocp-neustart',
    '$nummer',
    exe,
  ], modus: ProcessStartMode.detached);
}
