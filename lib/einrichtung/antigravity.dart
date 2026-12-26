import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'umgebung.dart';
import 'werkzeug.dart';
import 'lm_studio.dart';

/// Google Antigravity als Desktop-App (2.0), IDE oder CLI (`agy`). Alle drei
/// teilen sich `~/.gemini/config` für MCP-Server (`mcp_config.json`) und
/// globale Skills (`skills/`). Weil `agy` keinen nicht-interaktiven Unterbefehl
/// zum Eintragen von MCP-Servern bietet, schreibt die App `mcp_config.json`
/// direkt über eine Zwischendatei und atomares Umbenennen (wie [LmStudio]):
/// Angefasst wird nur `mcpServers.<Profilname>`, fremde Server und übrige
/// Felder bleiben stehen, und eine unlesbare Datei wird nie überschrieben.
///
/// Antigravity bricht Werkzeugaufrufe ohne Angabe nach 180 Sekunden ab --
/// kürzer als die 30-Minuten-Frist einer Freigabe (E4) und kürzer als die
/// höchste Zeitgrenze eines Plugins (60 min, E42). Darum trägt die App
/// `timeoutSeconds` mit [clientZeitlimit] (3900 s) ein.
class Antigravity extends KiWerkzeug {
  Antigravity(super.umgebung, {super.bruecke});

  @override
  String get id => 'antigravity';
  @override
  String get name => 'Antigravity (Desktop-App, IDE oder CLI)';
  @override
  String get datenziel => 'Inhalte gehen an das eingestellte Modell, in der Regel bei Google';
  @override
  String get wirkt => 'Wirkt in Antigravity (Desktop-App, IDE und CLI agy).';

  /// Globaler Konfigurationsordner (`~/.gemini/config`), den Desktop-App, IDE
  /// und CLI `agy` auf allen drei Betriebssystemen teilen.
  Directory get heim => Directory(p.join(heimPflicht(variablen), '.gemini', 'config'));

  /// Globale MCP-Konfiguration (`~/.gemini/config/mcp_config.json`).
  File get konfiguration => File(p.join(heim.path, 'mcp_config.json'));

  @override
  Directory get skillOrdner => Directory(p.join(heim.path, 'skills'));

  /// Die Antigravity-CLI `agy` im Suchpfad oder an bekannten Installationsorten.
  String? get exe {
    final h = heimOrdner(variablen);
    if (Platform.isWindows) {
      final lokal = umgebungsWert(variablen, 'LOCALAPPDATA');
      final roaming = umgebungsWert(variablen, 'APPDATA');
      final dirs = [
        ...suchpfad(variablen),
        if (lokal != null) p.join(lokal, 'agy', 'bin'),
        if (lokal != null) p.join(lokal, 'Programs', 'Antigravity', 'bin'),
        if (roaming != null) p.join(roaming, 'npm'),
      ];
      const namen = ['agy.exe', 'agy.cmd', 'agy.bat'];
      for (final d in dirs) {
        for (final n in namen) {
          final f = p.join(d, n);
          if (File(f).existsSync()) return f;
        }
      }
      return null;
    }
    final dirs = [
      ...suchpfad(variablen),
      if (h != null) p.join(h, '.local', 'bin'),
      ...unixVerzeichnisse(umgebung, h),
    ];
    for (final d in dirs) {
      final f = p.join(d, 'agy');
      if (File(f).existsSync()) return f;
    }
    return null;
  }

  /// Antigravity Desktop-App oder IDE auf macOS, Windows und Linux. Erkannt
  /// wird nur der Installationsort, das Programm wird nie gestartet.
  String? get desktopApp {
    final h = heimOrdner(variablen);
    final appOrte = umgebung.appOrdner ??
        (Platform.isMacOS ? ['/Applications', if (h != null) p.join(h, 'Applications')] : const <String>[]);
    for (final o in appOrte) {
      final d = p.join(o, 'Antigravity.app');
      if (Directory(d).existsSync()) return d;
    }
    if (Platform.isWindows) {
      final lokal = umgebungsWert(variablen, 'LOCALAPPDATA');
      final prog = umgebungsWert(variablen, 'ProgramFiles') ?? umgebungsWert(variablen, 'PROGRAMFILES');
      final kandidaten = [
        if (lokal != null) p.join(lokal, 'Programs', 'Antigravity', 'Antigravity.exe'),
        if (lokal != null) p.join(lokal, 'Antigravity', 'Antigravity.exe'),
        if (prog != null) p.join(prog, 'Antigravity', 'Antigravity.exe'),
      ];
      for (final f in kandidaten) {
        if (File(f).existsSync()) return f;
      }
    }
    if (Platform.isLinux) {
      final dirs = [
        ...suchpfad(variablen),
        ...unixVerzeichnisse(umgebung, h),
        if (umgebung.programmOrdner == null) ...const ['/opt/antigravity', '/usr/share/antigravity'],
      ];
      for (final d in dirs) {
        final f = p.join(d, 'antigravity');
        if (File(f).existsSync()) return f;
      }
    }
    return null;
  }

  bool get _datenOrdnerDa {
    final h = heimPflicht(variablen);
    return heim.existsSync() ||
        Directory(p.join(h, '.gemini', 'antigravity-cli')).existsSync() ||
        Directory(p.join(h, '.gemini', 'antigravity')).existsSync();
  }

  @override
  bool get gefunden => _datenOrdnerDa || exe != null || desktopApp != null;

  @override
  String? get hinweis => !heim.existsSync() && (exe != null || desktopApp != null)
      ? 'Antigravity hat seinen Ordner ${heim.path} noch nicht angelegt. Starten Sie Antigravity '
          'einmal, bevor Sie installieren; sonst legt moocp den Ordner selbst an.'
      : null;

  @override
  bool get bedienbar => true;
  @override
  String? get hindernis => null;

  @override
  String verbindungText(Verbindung v, {bool kanalUmstellen = false}) => switch (v) {
        Verbindung.aktuell => 'aktuell',
        Verbindung.fehlt => 'nicht eingetragen',
        Verbindung.veraltet => 'der Eintrag weicht ab, wird ersetzt',
        Verbindung.unlesbar => 'MCP-Konfiguration von Antigravity nicht lesbar',
      };

  /// Liest `mcp_config.json`. Fehlt sie oder ist sie leer, liefert es ein
  /// leeres Objekt; bei ungültigem JSON oder unerwarteten Typen wirft es,
  /// damit nichts überschrieben wird.
  Map<String, dynamic> _lesen() {
    if (!konfiguration.existsSync()) return {'mcpServers': <String, dynamic>{}};
    final text = konfiguration.readAsStringSync().trim();
    if (text.isEmpty) return {'mcpServers': <String, dynamic>{}};
    final d = jsonDecode(text);
    if (d is! Map) throw const FormatException('mcp_config.json ist kein JSON-Objekt');
    if (d.containsKey('mcpServers') && d['mcpServers'] is! Map) {
      throw const FormatException('mcp_config.json: mcpServers ist kein Objekt');
    }
    return Map<String, dynamic>.from(d);
  }

  @override
  Verbindung verbindung({String name = mcpName}) {
    if (!konfiguration.existsSync()) return Verbindung.fehlt;
    try {
      final d = _lesen();
      final server = d['mcpServers'];
      if (server is! Map || !server.containsKey(name)) return Verbindung.fehlt;
      final e = server[name];
      if (e is! Map) return Verbindung.veraltet;
      final passt = brueckePasst(e['command']) &&
          gleichListe(e['args'], brueckenArgumente(name)) &&
          e['timeoutSeconds'] == clientZeitlimit.inSeconds &&
          !e.containsKey('url') &&
          !e.containsKey('serverUrl');
      return passt ? Verbindung.aktuell : Verbindung.veraltet;
    } catch (_) {
      return Verbindung.unlesbar;
    }
  }

  @override
  Future<String?> eintragen({String name = mcpName}) async {
    final bereit = brueckeBereit();
    if (bereit != null) return bereit;
    try {
      final d = _lesen();
      final server = Map<String, dynamic>.from(d['mcpServers'] as Map? ?? const {});
      server[name] = {
        'command': bruecke,
        'args': brueckenArgumente(name),
        'timeoutSeconds': clientZeitlimit.inSeconds,
      };
      d['mcpServers'] = server;
      jsonAtomarSchreiben(konfiguration, d);
      return null;
    } on FormatException {
      return 'Die MCP-Konfiguration von Antigravity ist nicht lesbar und wurde nicht angefasst.';
    } catch (x) {
      return 'mcp_config.json nicht geschrieben (${x.runtimeType})';
    }
  }

  @override
  Future<String?> austragen({String name = mcpName}) async {
    if (!konfiguration.existsSync()) return null;
    try {
      final d = _lesen();
      final server = d['mcpServers'];
      if (server is! Map || !server.containsKey(name)) return null;
      final neu = Map<String, dynamic>.from(server)..remove(name);
      d['mcpServers'] = neu;
      jsonAtomarSchreiben(konfiguration, d);
      return null;
    } on FormatException {
      return 'Die MCP-Konfiguration von Antigravity ist nicht lesbar und wurde nicht angefasst.';
    } catch (x) {
      return 'mcp_config.json nicht geschrieben (${x.runtimeType})';
    }
  }
}
