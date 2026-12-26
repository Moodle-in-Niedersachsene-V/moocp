import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../plattform/kindprozess.dart';
import 'umgebung.dart';
import 'werkzeug.dart';

// Welche claude.exe die App startet (und ihr damit den Zugangsschlüssel gibt),
// entscheidet unter Windows die Signatur, nicht der Ort: Nur eine Datei mit
// gültiger Authenticode-Signatur von Anthropic zählt (vonAnthropic,
// lib/plattform/signatur_windows.dart). Der Ort beschleunigt nur die Suche;
// Claude Desktop hat seine Ablage schon geändert und wird es wieder tun.
//
// Bekannte Ablagen von Claude Desktop (MSIX, Paketfamilie aus Anthropics
// Herausgebernamen, bei Verteilung über die Webseite):
// - %LOCALAPPDATA%\Claude-Data\claude_pzs8sxrjxfjjc\claude-code\<Version>\
//   <Prüfsumme>\claude.exe, außerhalb der MSIX-Umleitung; neben der exe
//   liegen .payload und .verified (undokumentiert, vermutlich nach geprüftem
//   Download gesetzt);
// - früher %LOCALAPPDATA%\Packages\Claude_pzs8sxrjxfjjc\LocalCache\Roaming\
//   Claude\claude-code\<Version>\claude.exe (das umgeleitete %APPDATA%).
// Claude Desktop lädt Claude Code nach und behält ältere Versionen. Findet
// sich an keinem bekannten Ort eine signierte exe, sucht die App breiter
// (_breiteSuche), auch für eine andere Verteilung, etwa ein Store-Paket mit
// anderem Namen.
//
// macOS: Claude Desktop legt Claude Code unter
// ~/Library/Application Support/Claude/claude-code/<Version>/<Prüfsumme>/
// claude.app/Contents/MacOS/claude ab. Dort zählt nur eine Datei mit gültiger
// Signatur von Anthropic (vonAnthropicMac, lib/plattform/signatur_mac.dart).
// Die übrigen Orte (Suchpfad, ~/.local/bin, Homebrew) bleiben ohne Prüfung, wie
// bisher; Linux prüft nichts.
const _claudeDesktopPaket = 'Claude_pzs8sxrjxfjjc';

/// Sucht die claude.exe: Claude Desktop (neue, dann alte Ablage, dann
/// klassischer Installer), der Suchpfad, der eigenständige Installer, die
/// VS-Code-Erweiterung -- in dieser Reihenfolge, je Ort die höchste Version;
/// unter Windows zuletzt die breite Suche. null, wenn nichts da ist. In
/// [bericht] landen dann die durchsuchten Orte und die verworfenen Dateien
/// (nur Pfade, E11) für das Protokoll.
String? claudeFinden(EinrichtungsUmgebung umgebung, {List<String>? bericht}) {
  final variablen = umgebung.variablen;
  final lokal = umgebungsWert(variablen, 'LOCALAPPDATA');
  final roaming = umgebungsWert(variablen, 'APPDATA');
  final heim = heimOrdner(variablen);
  final verworfen = <String>[];
  bool gut(String exe) {
    if (!File(exe).existsSync()) return false;
    if (!Platform.isWindows || umgebung.claudeSigniert(exe)) return true;
    verworfen.add(exe);
    return false;
  }

  bool gutMac(String exe) {
    if (!File(exe).existsSync()) return false;
    if (umgebung.claudeSigniertMac(exe)) return true;
    verworfen.add(exe);
    return false;
  }

  final macDesktop =
      Platform.isMacOS && heim != null ? p.join(heim, 'Library', 'Application Support', 'Claude', 'claude-code') : null;
  final orte = [
    if (Platform.isWindows && lokal != null)
      p.join(lokal, 'Claude-Data', _claudeDesktopPaket.toLowerCase(), 'claude-code'),
    if (Platform.isWindows && lokal != null)
      p.join(lokal, 'Packages', _claudeDesktopPaket, 'LocalCache', 'Roaming', 'Claude', 'claude-code'),
    if (Platform.isWindows && roaming != null) p.join(roaming, 'Claude', 'claude-code'),
  ];
  final kandidaten = <String? Function()>[
    for (final o in orte) () => _neuesteVersion(o, gut),
    if (macDesktop != null) () => _neuesteVersion(macDesktop, gutMac, datei: _claudeMacProgramm),
    for (final d in suchpfad(variablen)) () => _einzeln(p.join(d, programmDatei('claude')), gut),
    if (heim != null) () => _einzeln(p.join(heim, '.local', 'bin', programmDatei('claude')), gut),
    if (!Platform.isWindows) for (final d in unixVerzeichnisse(umgebung, heim)) () => _einzeln(p.join(d, 'claude'), gut),
    if (Platform.isWindows && heim != null) () => _vsCode(p.join(heim, '.vscode', 'extensions'), gut),
  ];
  for (final k in kandidaten) {
    final exe = k();
    if (exe != null) return exe;
  }
  final wurzeln = [
    if (Platform.isWindows && lokal != null) ..._unterordner(p.join(lokal, 'Claude-Data')),
    if (Platform.isWindows && lokal != null)
      ..._unterordner(p.join(lokal, 'Packages')).where((d) => p.basename(d).toLowerCase().contains('claude')),
    if (Platform.isWindows && roaming != null) p.join(roaming, 'Claude'),
  ];
  final breit = _besteVersion(_breiteSuche(wurzeln), gut);
  if (breit != null) return breit;
  bericht?.addAll([
    // Nur Linux (E24): die tatsächlich durchsuchten Programmordner nennen.
    if (Platform.isLinux)
      'durchsucht: ${{...suchpfad(variablen), if (heim != null) p.join(heim, '.local', 'bin'), ...unixVerzeichnisse(umgebung, heim)}.join('; ')}'
    else
      'durchsucht: ${{...orte, ...wurzeln, ?macDesktop}.join('; ')}${orte.isEmpty && macDesktop == null ? '' : '; dazu Suchpfad, .local/bin und VS Code'}',
    if (verworfen.isNotEmpty) 'verworfen, keine Signatur von Anthropic: ${verworfen.join('; ')}',
  ]);
  return null;
}

String? _einzeln(String exe, bool Function(String) gut) => gut(exe) ? exe : null;

List<String> _unterordner(String ordner) {
  try {
    return [for (final e in Directory(ordner).listSync().whereType<Directory>()) e.path];
  } on FileSystemException {
    return const [];
  }
}

/// Vergleicht Versionsnummern Stelle für Stelle als Zahlen: 2.10 kommt nach
/// 2.9, anders als beim Textvergleich.
int versionVergleichen(List<int> a, List<int> b) {
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

List<int>? _version(String text) {
  final teile = text.split('.');
  final zahlen = teile.map(int.tryParse).toList();
  return zahlen.any((z) => z == null) ? null : zahlen.cast<int>();
}

/// Ein Fund: Version (leer, wenn keine bekannt), ob `.verified` daneben
/// liegt, Änderungszeit, Pfad.
typedef _Fund = (List<int>, bool, DateTime, String);

_Fund _fund(List<int> version, String exe) => (
      version,
      FileSystemEntity.typeSync(p.join(p.dirname(exe), '.verified')) != FileSystemEntityType.notFound,
      File(exe).lastModifiedSync(),
      exe,
    );

/// Die erste Datei, die [gut] besteht: höchste Version zuerst, bei gleicher
/// Version die mit `.verified`, dann die neueste.
String? _besteVersion(Iterable<_Fund> funde, bool Function(String) gut) {
  final liste = funde.toList()
    ..sort((a, b) {
      final v = versionVergleichen(b.$1, a.$1);
      if (v != 0) return v;
      if (a.$2 != b.$2) return a.$2 ? -1 : 1;
      return b.$3.compareTo(a.$3);
    });
  for (final f in liste) {
    if (gut(f.$4)) return f.$4;
  }
  return null;
}

// Je Version ein Ordner; die exe liegt darin oder eine Ebene tiefer in einem
// Ordner mit einer Prüfsumme (<Version>\<Prüfsumme>\claude.exe).
const _claudeMacProgramm = 'claude.app/Contents/MacOS/claude';

String? _neuesteVersion(String ordner, bool Function(String) gut, {String datei = 'claude.exe'}) {
  final funde = <_Fund>[];
  for (final d in _unterordner(ordner)) {
    final ver = _version(p.basename(d));
    if (ver == null) continue;
    for (final o in [d, ..._unterordner(d)]) {
      final exe = p.joinAll([o, ...datei.split('/')]);
      if (File(exe).existsSync()) funde.add(_fund(ver, exe));
    }
  }
  return _besteVersion(funde, gut);
}

// Ordner, in denen Claude Desktop Sitzungen, Zwischenspeicher und Protokolle
// ablegt: groß und ohne Programme, darum nicht durchlaufen.
const _nichtDurchsuchen = {
  'claude-code-sessions', 'cache', 'code cache', 'gpucache', 'dawncache', 'logs', 'indexeddb',
  'local storage', 'session storage', 'service worker', 'blob_storage', 'crashpad', 'node_modules',
};

/// Jede claude.exe unter [wurzeln] bis Tiefe 6, unabhängig vom Ordneraufbau.
/// Die Version kommt aus dem nächsten Vorfahren mit einer Versionsnummer als
/// Namen; sonst bleibt sie leer, und die Änderungszeit entscheidet.
Iterable<_Fund> _breiteSuche(List<String> wurzeln) sync* {
  for (final w in wurzeln) {
    yield* _durchlaufen(w, const [], 0);
  }
}

Iterable<_Fund> _durchlaufen(String ordner, List<int> version, int tiefe) sync* {
  final exe = p.join(ordner, 'claude.exe');
  if (File(exe).existsSync()) yield _fund(version, exe);
  if (tiefe >= 6) return;
  for (final d in _unterordner(ordner)) {
    final name = p.basename(d).toLowerCase();
    if (_nichtDurchsuchen.contains(name) || name.endsWith('-sessions')) continue;
    yield* _durchlaufen(d, _version(p.basename(d)) ?? version, tiefe + 1);
  }
}

// Die Erweiterung legt je Version einen Ordner
// anthropic.claude-code-<Version>-win32-x64 an, die claude.exe darin unter
// resources\native-binary.
String? _vsCode(String erweiterungen, bool Function(String) gut) {
  final muster = RegExp(r'^anthropic\.claude-code-([0-9.]+)-win32-');
  final funde = <_Fund>[];
  for (final d in _unterordner(erweiterungen)) {
    final m = muster.firstMatch(p.basename(d));
    final ver = m == null ? null : _version(m.group(1)!);
    final exe = p.join(d, 'resources', 'native-binary', 'claude.exe');
    if (ver != null && File(exe).existsSync()) funde.add(_fund(ver, exe));
  }
  return _besteVersion(funde, gut);
}

/// Claude Code. Eingetragen wird nur über die eigene Kommandozeile, nie durch
/// Schreiben in `.claude.json`: Die Datei gehört Claude Code und wird dort
/// ständig neu geschrieben. CLAUDE_CONFIG_DIR verlegt Konfiguration und
/// Skills; sonst liegen sie im Benutzerverzeichnis. MSIX leitet diese Orte
/// nicht um -- Claude Desktop und VS Code lesen dieselben.
class ClaudeCode extends KiWerkzeug {
  ClaudeCode(super.umgebung, {super.bruecke})
      : _eigen = umgebung.variablen['CLAUDE_CONFIG_DIR'];

  final String? _eigen;

  @override
  String get id => 'claude';
  @override
  String get name => 'Claude Code';
  @override
  String get datenziel => 'Inhalte gehen an das eingestellte Modell, in der Regel bei Anthropic';
  // Claude Desktop bringt Claude Code im Reiter „Code“ mit und teilt dessen
  // Konfiguration; der normale Chat sieht die Einträge nicht.
  @override
  String get wirkt => 'Wirkt in Claude Code und im Reiter „Code“ von Claude Desktop, nicht im normalen Chat.';

  /// Pfad der claude-Programmdatei (unter Windows claude.exe); null, wenn sie nicht gefunden wurde.
  String? get exe {
    if (!_gesucht) {
      _exe = claudeFinden(umgebung, bericht: suchbericht);
      _gesucht = true;
    }
    return _exe;
  }

  String? _exe;
  bool _gesucht = false;

  /// Wo gesucht und was verworfen wurde, wenn [exe] null ist; für das
  /// Protokoll.
  final List<String> suchbericht = [];

  File get konfiguration => File(p.join(_eigen ?? heimPflicht(variablen), '.claude.json'));

  @override
  Directory get skillOrdner => Directory(p.join(_eigen ?? p.join(heimPflicht(variablen), '.claude'), 'skills'));

  // Auch ohne claude.exe gefunden: Wer `.claude.json` hat, benutzt Claude
  // Code -- dann soll der Dialog es zeigen und sagen, was fehlt, statt es
  // stillschweigend auszulassen.
  @override
  bool get gefunden => exe != null || konfiguration.existsSync() || skillOrdner.existsSync();

  @override
  bool get bedienbar => exe != null;

  @override
  String? get hindernis => bedienbar
      ? null
      // Nur Linux (E24): hier wird die CLI statt Claude Desktop installiert.
      : Platform.isLinux
      ? 'Claude Code nicht gefunden. Gesucht wurde im PATH und unter ~/.local/bin, ~/.npm-global/bin, '
          '~/.bun/bin sowie in den Systemordnern. Claude Code CLI installieren und danach „Nochmal prüfen“.'
      : 'Claude Code nicht gefunden. Claude Desktop installieren und dort einmal den Bereich '
          '„Code" öffnen, danach „Nochmal prüfen".';

  @override
  bool kanalVeraltet({String name = mcpName}) {
    if (!konfiguration.existsSync()) return false;
    try {
      final d = jsonDecode(konfiguration.readAsStringSync());
      final server = (d is Map) ? d['mcpServers'] : null;
      final e = (server is Map) ? server[name] : null;
      if (e is! Map) return false;
      return e['type'] != 'stdio' || e.containsKey('url') || e.containsKey('headers');
    } catch (_) {
      return false;
    }
  }

  @override
  Verbindung verbindung({String name = mcpName}) {
    if (!konfiguration.existsSync()) return Verbindung.fehlt;
    try {
      final d = jsonDecode(konfiguration.readAsStringSync());
      final server = (d is Map) ? d['mcpServers'] : null;
      final e = (server is Map) ? server[name] : null;
      if (e is! Map) return Verbindung.fehlt;
      final passt = e['type'] == 'stdio' &&
          brueckePasst(e['command']) &&
          gleichListe(e['args'], brueckenArgumente(name)) &&
          e['timeout'] == clientZeitlimit.inMilliseconds &&
          !e.containsKey('url') &&
          !e.containsKey('headers');
      return passt ? Verbindung.aktuell : Verbindung.veraltet;
    } catch (_) {
      // Auch ein halb geschriebener Stand, wenn Claude Code gerade speichert.
      return Verbindung.unlesbar;
    }
  }

  /// Die Argumente für `claude mcp add-json`: die Brücke als lokaler Befehl.
  /// Kein Schlüssel und keine Adresse, nichts, was ein anderes Konto erbeuten
  /// könnte.
  ///
  /// add-json statt add, weil nur der JSON-Eintrag `timeout` kennt: Ohne
  /// bricht Claude Code jede Anfrage nach 60 Sekunden ab, und die App
  /// antwortet erst, wenn das Werkzeug fertig ist. `timeout` gilt für den
  /// ganzen Werkzeugaufruf, Fortschrittsmeldungen verlängern ihn nicht
  /// ([clientZeitlimit]).
  List<String> addArgumente([String name = mcpName]) => [
        'mcp', 'add-json', '--scope', 'user', name, //
        jsonEncode({
          'type': 'stdio',
          'command': bruecke,
          'args': brueckenArgumente(name),
          'env': <String, String>{},
          'timeout': clientZeitlimit.inMilliseconds,
        }),
      ];

  @override
  Future<String?> eintragen({String name = mcpName}) async {
    if (exe == null) return '${programmDatei('claude')} nicht gefunden';
    final bereit = brueckeBereit();
    if (bereit != null) return bereit;
    // Fehlt der Eintrag, endet remove mit Fehler; das ist hier der Normalfall.
    await umgebung.prozessAusfuehren(exe!, ['mcp', 'remove', name, '--scope', 'user']);
    final code = await umgebung.prozessAusfuehren(exe!, addArgumente(name));
    return code == 0 ? null : 'claude mcp add endete mit Code $code';
  }

  @override
  Future<String?> austragen({String name = mcpName}) async {
    if (verbindung(name: name) == Verbindung.fehlt) return null;
    if (exe == null) return '${programmDatei('claude')} nicht gefunden';
    final code = await umgebung.prozessAusfuehren(exe!, ['mcp', 'remove', name, '--scope', 'user']);
    return code == 0 ? null : 'claude mcp remove endete mit Code $code';
  }
}

/// Startet ein Programm ohne Konsole und wartet höchstens eine Minute. Die
/// Ausgabe wird gelesen (sonst kann ein voller Puffer den Prozess anhalten)
/// und verworfen.
Future<int> programmAusfuehren(String programm, List<String> argumente) async {
  final pr = await prozessStarten(programm, argumente);
  unawaited(pr.stdout.drain<void>());
  unawaited(pr.stderr.drain<void>());
  return pr.exitCode.timeout(const Duration(minutes: 1), onTimeout: () {
    pr.kill();
    return -1;
  });
}
