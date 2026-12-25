import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'umgebung.dart';
import 'werkzeug.dart';
import 'toml.dart';

/// Codex von OpenAI, als CLI oder in der ChatGPT-App. Der Eintrag wird in
/// `~/.codex/config.toml` geschrieben, nicht über `codex mcp add`: Dessen
/// Kommandozeile kennt kein Zeitlimit je Werkzeugaufruf (`tool_timeout_sec`).
/// Angefasst wird ausschließlich der Block `[mcp_servers.<Profilname>]`; alles
/// andere darin bleibt Zeichen für Zeichen stehen.
class CodexCli extends KiWerkzeug {
  CodexCli(super.umgebung, {super.bruecke});

  @override
  String get id => 'codex';
  @override
  String get name => 'Codex (ChatGPT-App oder CLI)';
  @override
  String get datenziel => 'Inhalte gehen an das eingestellte Modell, in der Regel bei OpenAI';

  // Codex-Sitzungen der ChatGPT-App teilen ~/.codex mit der Kommandozeile und
  // sehen die Einträge; der normale Chat der App ist kein Client.
  @override
  String get wirkt => 'Wirkt in Codex und in Codex-Sitzungen der ChatGPT-App, nicht im normalen Chat der App.';

  /// CODEX_HOME verlegt Konfiguration und Skills; sonst `~/.codex`.
  Directory get heim => Directory(umgebungsWert(variablen, 'CODEX_HOME') ?? p.join(heimPflicht(variablen), '.codex'));

  File get konfiguration => File(p.join(heim.path, 'config.toml'));

  @override
  Directory get skillOrdner => Directory(p.join(heim.path, 'skills'));

  /// Die codex.exe braucht die App nicht (sie schreibt die Konfiguration
  /// selbst), wohl aber einen Hinweis darauf, dass Codex benutzt wird. Über
  /// npm installiert, liegt nur ein .cmd im Suchpfad.
  String? get exe {
    final dirs = [
      ...suchpfad(variablen),
      if (Platform.isWindows && umgebungsWert(variablen, 'APPDATA') != null) p.join(variablen['APPDATA']!, 'npm'),
      if (!Platform.isWindows) ...unixVerzeichnisse(umgebung, heimOrdner(variablen)),
    ];
    final namen = Platform.isWindows ? const ['codex.exe', 'codex.cmd', 'codex.bat'] : const ['codex'];
    for (final d in dirs) {
      for (final n in namen) {
        if (File(p.join(d, n)).existsSync()) return p.join(d, n);
      }
    }
    return null;
  }

  /// Das mitgelieferte Codex der ChatGPT-App unter macOS
  /// (`ChatGPT.app/Contents/Resources/codex-cli/bin/codex`); „ChatGPT Classic"
  /// hat es nicht. App und CLI teilen sich `~/.codex` (Konfiguration und
  /// Skills). Erkannt wird nur der Ort, das Programm wird nie gestartet. Nur
  /// macOS (E24): Unter Windows ist es nicht gemessen, unter Linux gibt es die App nicht.
  String? get chatgptApp {
    final h = heimOrdner(variablen);
    final orte = umgebung.appOrdner ??
        (Platform.isMacOS ? ['/Applications', if (h != null) p.join(h, 'Applications')] : const <String>[]);
    for (final o in orte) {
      final f = p.join(o, 'ChatGPT.app', 'Contents', 'Resources', 'codex-cli', 'bin', 'codex');
      if (File(f).existsSync()) return f;
    }
    return null;
  }

  @override
  bool get gefunden => heim.existsSync() || exe != null || chatgptApp != null;

  @override
  String? get hinweis => !heim.existsSync() && exe == null && chatgptApp != null
      ? 'Codex aus der ChatGPT-App hat seinen Ordner ${heim.path} noch nicht angelegt. Öffnen Sie Codex in der '
          'ChatGPT-App einmal, bevor Sie installieren; sonst legt moocp den Ordner selbst an.'
      : null;

  @override
  bool get bedienbar => true;
  @override
  String? get hindernis => null;

  @override
  bool kanalVeraltet({String name = mcpName}) {
    if (!konfiguration.existsSync()) return false;
    try {
      final block = tomlBlock(konfiguration.readAsStringSync(), name);
      if (block == null) return false;
      return tomlWert(block, 'url') != null || RegExp(r'(?<![\w-])http_headers\b').hasMatch(block);
    } catch (_) {
      return false;
    }
  }

  @override
  Verbindung verbindung({String name = mcpName}) {
    if (!konfiguration.existsSync()) return Verbindung.fehlt;
    final String text;
    try {
      text = konfiguration.readAsStringSync();
    } catch (_) {
      return Verbindung.unlesbar;
    }
    final block = tomlBlock(text, name);
    if (block == null) return Verbindung.fehlt;
    // Ein Eintrag mit Adresse oder Kopf (url, http_headers) ist einer von
    // früher: Er schickt an eine Adresse, hinter der jedes Konto lauschen kann.
    final alt = tomlWert(block, 'url') != null || RegExp(r'(?<![\w-])http_headers\b').hasMatch(block);
    return !alt &&
            brueckePasst(tomlText(block, 'command')) &&
            gleichListe(tomlListe(block, 'args'), brueckenArgumente(name)) &&
            tomlZahl(block, 'tool_timeout_sec') == clientZeitlimit.inSeconds
        ? Verbindung.aktuell
        : Verbindung.veraltet;
  }

  @override
  Future<String?> eintragen({String name = mcpName}) async {
    final bereit = brueckeBereit();
    if (bereit != null) return bereit;
    try {
      final alt = konfiguration.existsSync() ? konfiguration.readAsStringSync() : '';
      final neu = tomlBlockSetzen(alt, name, bruecke, brueckenArgumente(name));
      konfiguration.parent.createSync(recursive: true);
      konfiguration.writeAsStringSync(neu, flush: true);
      return null;
    } catch (x) {
      return 'config.toml nicht geschrieben (${x.runtimeType})';
    }
  }

  @override
  Future<String?> austragen({String name = mcpName}) async {
    if (!konfiguration.existsSync()) return null;
    try {
      final alt = konfiguration.readAsStringSync();
      if (tomlBlock(alt, name) == null) return null;
      konfiguration.writeAsStringSync(tomlBlockEntfernen(alt, name), flush: true);
      return null;
    } catch (x) {
      return 'config.toml nicht geschrieben (${x.runtimeType})';
    }
  }
}
