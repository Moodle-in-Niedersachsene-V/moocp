import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'browser_start.dart';
import 'browser_suche.dart';
import 'browser_unix.dart';
import 'browser_windows.dart';
import 'kindprozess.dart';
import 'linux.dart';
import 'macos.dart';
import 'stammzertifikate_windows.dart';
import 'verknuepfung_windows.dart';
import 'windows.dart';

export 'verknuepfung_windows.dart' show VerknuepfungsArt;

/// Was der gesteuerte Browser (lib/moodle/gesteuerter_browser.dart) beim
/// Aufräumen vom Betriebssystem braucht. Die Umsetzungen stehen in
/// [windows.dart], [macos.dart] und [linux.dart]; der Kern kennt nur diese
/// Schnittstelle (E29).
abstract interface class PlattformProzesse {
  /// Beendet hart alle Prozesse von [programm], die mit [profil] laufen, und
  /// liefert ihre Zahl (-1, wenn sie sich nicht ermitteln ließ). Andere
  /// Browserprozesse bleiben unberührt.
  Future<int> prozesseBeenden(Directory profil, String programm);
}

/// Beendet hart (`kill -9`) alle Prozesse, deren Aufruf [profil] enthält, und
/// liefert ihre Zahl (-1, wenn sie sich nicht ermitteln ließ). Gemeinsam für
/// Mac und Linux: `ps -axww -o pid=,command=` versteht beider `ps`. Fremde
/// Browserprozesse haben ein anderes Profil und bleiben unberührt.
Future<int> unixProzesseBeenden(Directory profil) async {
  try {
    final r = await prozessAusfuehren('ps', ['-axww', '-o', 'pid=,command=']);
    final pids = <String>[];
    for (final zeile in '${r.stdout}'.split('\n')) {
      final m = RegExp(r'^\s*(\d+)\s(.*)$').firstMatch(zeile);
      if (m == null || !m.group(2)!.contains(profil.path)) continue;
      pids.add(m.group(1)!);
    }
    for (final pid in pids) {
      await prozessAusfuehren('kill', ['-9', pid]);
    }
    return pids.length;
  } on ProcessException {
    return -1;
  }
}

/// Die einzige Stelle, die nach dem Betriebssystem fragt.
final PlattformProzesse plattformProzesse = Platform.isMacOS
    ? MacProzesse()
    : Platform.isLinux
    ? LinuxProzesse()
    : WindowsProzesse();

/// Wie hier nach einem Browser gesucht wird (browser_suche.dart).
final BrowserSuche browserSuche = Platform.isMacOS
    ? MacBrowserSuche()
    : Platform.isLinux
    ? LinuxBrowserSuche()
    : WindowsBrowserSuche();

/// Startet einen Browser mit seiner Pipe (browser_start.dart).
final BrowserStarter browserStarter = Platform.isWindows ? WindowsBrowserStarter() : UnixBrowserStarter();

/// Ob die Zwischenablage hier HTML neben dem Text trägt (zwischenablage.dart):
/// unter Windows und macOS ja, sonst liegt nur der Quelltext als Text darin.
/// Hier statt dort, damit der Kern (lib/moodle/) danach fragen kann, ohne
/// Flutter und die native Bibliothek einzubinden.
bool get zwischenablageMitHtml => Platform.isWindows || Platform.isMacOS;

/// Whether the app can learn and set where its window is
/// (window_placement_keeper.dart). Not on Wayland: there a client is never
/// told its position (nativeapi reports 0,0) and the compositor places it.
bool get windowPositionKnown => !(Platform.isLinux && waylandSession(Platform.environment));

/// Whether GTK opens its windows on Wayland in an [environment]: GDK_BACKEND
/// names the backends to try in order, and without it GTK prefers Wayland
/// whenever WAYLAND_DISPLAY is set; otherwise it uses X11.
bool waylandSession(Map<String, String> environment) {
  final first = (environment['GDK_BACKEND'] ?? '').split(',').first.trim();
  if (first == 'x11') return false;
  if (first == 'wayland') return true;
  return (environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty;
}

/// Lässt das System die Kette zum Zertifikat [der] prüfen, was unter Windows
/// ein fehlendes Stammzertifikat nachlädt. Ja: ein neuer Versuch lohnt (#777).
/// Sonst lädt kein System etwas nach.
Future<bool> stammzertifikatNachladen(Uint8List der) async =>
    Platform.isWindows && await Isolate.run(() => windowsVertrautKette(der));

/// Beendet [prozess] hart, unter Windows samt den Prozessen, die er selbst
/// gestartet hat (windows.dart, prozessbaumBeendenWindows). Auf dem Mac nur
/// den Prozess selbst: Dart startet ihn nicht in einer eigenen
/// Prozessgruppe, ein Signal an die Gruppe träfe die App mit.
Future<void> prozessbaumBeenden(Process prozess) async {
  if (Platform.isWindows) await prozessbaumBeendenWindows(prozess.pid);
  prozess.kill(ProcessSignal.sigkill);
}

/// Der Benutzerordner aus [umgebung]: USERPROFILE unter Windows, sonst HOME;
/// null, wenn er nicht gesetzt ist. Dort beginnt die Wahl eines Ordners oder
/// einer Datei für ein Plugin, wenn es keinen Startordner nennt.
String? benutzerordner(Map<String, String> umgebung) {
  final o = umgebung[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  return o == null || o.isEmpty ? null : o;
}

/// Art einer Dateisystem-Verknüpfung (E42, #437): unter Windows wird zwischen
/// NTFS-Junction und symbolischem Link unterschieden; unter macOS und Linux
/// sind Verknüpfungen symbolische Links.
VerknuepfungsArt verknuepfungsArt(String pfad) =>
    Platform.isWindows ? verknuepfungsArtWindows(pfad) : VerknuepfungsArt.symlink;
