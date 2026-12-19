// Wie ein System nach einer Browserart sucht (browser_art.dart): wo das
// Programm liegt und ob die Verwaltung seine Fernsteuerung abgeschaltet hat.
// Welche Namen, Ordner und Richtlinien eine Art hat, steht bei der Art; hier
// steht nur, wie Windows, macOS und Linux das nachsehen. Welche Suche gilt,
// entscheidet plattform.dart.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'browser_art.dart';
import 'kindprozess.dart';

/// Was die Wahl eines Browsers vom System braucht.
abstract interface class BrowserSuche {
  /// Die Browserarten, die es auf diesem System gibt, nach Rang.
  List<BrowserArt> get arten;

  /// Pfad des Programms der Art, oder null, wenn sie hier fehlt.
  Future<String?> programm(BrowserArt art);

  /// Ob die Verwaltung des Rechners die Fernsteuerung der Art abgeschaltet
  /// hat ([BrowserArt.richtlinie]). Fehlt die Richtlinie, ist sie erlaubt.
  Future<bool> fernsteuerungVerboten(BrowserArt art);

  /// Der Name der ersten Richtlinie aus [proxyRichtlinien], die die Verwaltung
  /// für die Art gesetzt hat (mit jedem Wert), oder null.
  Future<String?> proxyRichtlinie(BrowserArt art);
}

/// Wie die Suche ein Systemprogramm (reg, defaults) aufruft; für Tests
/// austauschbar.
typedef Ausfuehren = Future<ProcessResult> Function(String programm, List<String> argumente);

/// Der erste Name aus [proxyRichtlinien], der in [text] als eigener Eintrag
/// vorkommt: [muster] baut den Ausdruck für einen Namen.
String? _ersterProxyName(String text, String Function(String name) muster) {
  for (final name in proxyRichtlinien) {
    if (RegExp(muster(name), multiLine: true, caseSensitive: false).hasMatch(text)) return name;
  }
  return null;
}

/// Windows: Browser über die Registrierung (App Paths) und die üblichen
/// Programmordner; Richtlinien in der Registry.
class WindowsBrowserSuche implements BrowserSuche {
  /// [ausfuehren] ist für Tests austauschbar.
  WindowsBrowserSuche({Ausfuehren? ausfuehren}) : _ausfuehren = ausfuehren ?? prozessAusfuehren;

  final Ausfuehren _ausfuehren;

  @override
  List<BrowserArt> get arten => [
    for (final a in BrowserArt.values)
      if (a.windows != null) a,
  ];

  @override
  Future<String?> programm(BrowserArt art) async {
    final ort = art.windows;
    return ort == null ? null : _finden(ort.exe, ort.ordner);
  }

  @override
  Future<bool> fernsteuerungVerboten(BrowserArt art) async {
    final ort = art.windows;
    if (ort == null) return false;
    for (final wurzel in ['HKLM', 'HKCU']) {
      final t = await _reg(['$wurzel\\${ort.richtlinien}', '/v', art.richtlinie]);
      if (RegExp('${art.richtlinie}\\s+REG_DWORD\\s+0x0+\\s*\$', multiLine: true).hasMatch(t)) {
        return true;
      }
    }
    return false;
  }

  /// Alle Werte des Richtlinienschlüssels in einer Abfrage, HKLM und HKCU.
  @override
  Future<String?> proxyRichtlinie(BrowserArt art) async {
    final ort = art.windows;
    if (ort == null) return null;
    for (final wurzel in ['HKLM', 'HKCU']) {
      final t = await _reg(['$wurzel\\${ort.richtlinien}'], _ausfuehren);
      final name = _ersterProxyName(t, (n) => '^\\s+$n\\s+REG_');
      if (name != null) return name;
    }
    return null;
  }
}

Future<String> _reg(List<String> argumente, [Ausfuehren ausfuehren = prozessAusfuehren]) async {
  try {
    return '${(await ausfuehren('reg', ['query', ...argumente])).stdout}';
  } on ProcessException {
    return '';
  }
}

/// Wo ein Browser liegt: zuerst laut Registrierung (App Paths), sonst an den
/// üblichen Orten.
Future<String?> _finden(String exe, List<String> ordner) async {
  for (final wurzel in ['HKLM', 'HKCU']) {
    final m = RegExp(r'REG_SZ\s+(.+)')
        .firstMatch(await _reg(['$wurzel\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths\\$exe', '/ve']));
    final pfad = m?.group(1)?.trim();
    if (pfad != null && File(pfad).existsSync()) return pfad;
  }
  for (final v in ['ProgramFiles(x86)', 'ProgramFiles', 'LOCALAPPDATA']) {
    final b = Platform.environment[v];
    if (b == null) continue;
    final pfad = p.joinAll([b, ...ordner, exe]);
    if (File(pfad).existsSync()) return pfad;
  }
  return null;
}

/// macOS: Browser im Programmbündel in /Applications oder im Benutzerordner;
/// Richtlinien über die verwalteten Einstellungen.
class MacBrowserSuche implements BrowserSuche {
  /// [ausfuehren] ist für Tests austauschbar.
  MacBrowserSuche({Ausfuehren? ausfuehren}) : _ausfuehren = ausfuehren ?? prozessAusfuehren;

  final Ausfuehren _ausfuehren;

  @override
  List<BrowserArt> get arten => [
    for (final a in BrowserArt.values)
      if (a.mac != null) a,
  ];

  @override
  Future<String?> programm(BrowserArt art) async {
    final ort = art.mac;
    if (ort == null) return null;
    final home = Platform.environment['HOME'] ?? '';
    for (final ordner in ['/Applications', p.join(home, 'Applications')]) {
      final pfad = p.join(ordner, '${ort.app}.app', 'Contents', 'MacOS', ort.app);
      if (File(pfad).existsSync()) return pfad;
    }
    return null;
  }

  /// Die Richtlinie kommt als verwaltete Einstellung der Domäne des Browsers
  /// (Profil oder MDM), in /Library/Managed Preferences. Fehlt sie, ist die
  /// Fernsteuerung erlaubt, wie unter Windows ohne Schlüssel.
  @override
  Future<bool> fernsteuerungVerboten(BrowserArt art) async {
    for (final ort in _verwaltet(art)) {
      try {
        final r = await _ausfuehren('defaults', ['read', ort, art.richtlinie]);
        if (r.exitCode == 0 && '${r.stdout}'.trim() == '0') return true;
      } on ProcessException {
        // Ohne defaults gibt es keine Richtlinie zu lesen.
      }
    }
    return false;
  }

  /// Die verwalteten Einstellungen der Art, für alle und für den Benutzer, als
  /// Liste der Einträge (`defaults read` ohne Schlüssel).
  @override
  Future<String?> proxyRichtlinie(BrowserArt art) async {
    for (final ort in _verwaltet(art)) {
      try {
        final r = await _ausfuehren('defaults', ['read', ort]);
        if (r.exitCode != 0) continue;
        final name = _ersterProxyName('${r.stdout}', (n) => '^\\s*"?$n"?\\s*=');
        if (name != null) return name;
      } on ProcessException {
        // Ohne defaults gibt es keine Richtlinie zu lesen.
      }
    }
    return null;
  }

  /// Die Orte der verwalteten Einstellungen der Art (Profil oder MDM).
  List<String> _verwaltet(BrowserArt art) {
    final domaene = art.mac?.domaene;
    if (domaene == null) return const [];
    final benutzer = Platform.environment['USER'];
    return [
      p.join('/Library/Managed Preferences', domaene),
      if (benutzer != null && benutzer.isNotEmpty) p.join('/Library/Managed Preferences', benutzer, domaene),
    ];
  }
}

/// Linux: Browser im Suchpfad und in den üblichen Programmordnern;
/// Richtlinien als JSON-Dateien unter /etc.
///
/// Gebaut für Debian und Ubuntu. Ein Chromium aus Snap oder Flatpak ist
/// absichtlich nicht dabei: Er läuft in einer Sandbox, die das Profil im
/// Temp-Ordner der App nicht lesen darf und die Fernsteuerung verweigert.
class LinuxBrowserSuche implements BrowserSuche {
  /// [pfad] und [richtlinien] sind für Tests austauschbar.
  LinuxBrowserSuche({List<String>? pfad, this._richtlinien}) : _pfad = pfad ?? _suchpfad();

  final List<String> _pfad;
  final List<String>? _richtlinien;

  static List<String> _suchpfad() => [
    for (final d in (Platform.environment['PATH'] ?? '').split(':'))
      if (d.trim().isNotEmpty) d.trim(),
    '/usr/local/bin',
    '/usr/bin',
    '/opt/google/chrome',
    '/opt/microsoft/msedge',
  ];

  @override
  List<BrowserArt> get arten => [
    for (final a in BrowserArt.values)
      if (a.linux != null) a,
  ];

  /// Die Namen sind die, unter denen die Pakete der Distributionen das
  /// Programm ablegen; `microsoft-edge` und `google-chrome` sind Verweise auf
  /// die `-stable`-Namen.
  @override
  Future<String?> programm(BrowserArt art) async {
    for (final d in _pfad) {
      for (final n in art.linux?.namen ?? const <String>[]) {
        final pfad = p.join(d, n);
        if (File(pfad).existsSync()) return pfad;
      }
    }
    return null;
  }

  /// Die Richtlinien liegen als JSON im Ordner `managed` des Browsers; jede
  /// Datei darin gilt. `false` verbietet die Fernsteuerung. Fehlt der Ordner,
  /// ist sie erlaubt, wie unter Windows ohne Schlüssel.
  @override
  Future<bool> fernsteuerungVerboten(BrowserArt art) async {
    await for (final inhalt in _richtlinienDateien(art)) {
      if (inhalt[art.richtlinie] == false) return true;
    }
    return false;
  }

  /// Gilt jeder Schlüssel aus [proxyRichtlinien], mit jedem Wert.
  @override
  Future<String?> proxyRichtlinie(BrowserArt art) async {
    await for (final inhalt in _richtlinienDateien(art)) {
      for (final name in proxyRichtlinien) {
        if (inhalt.containsKey(name)) return name;
      }
    }
    return null;
  }

  /// Der Inhalt jeder lesbaren JSON-Datei in den Richtlinienordnern der Art.
  Stream<Map<dynamic, dynamic>> _richtlinienDateien(BrowserArt art) async* {
    for (final o in _richtlinien ?? art.linux?.richtlinien ?? const <String>[]) {
      final d = Directory(o);
      if (!d.existsSync()) continue;
      try {
        for (final datei in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
          try {
            final inhalt = jsonDecode(await datei.readAsString());
            if (inhalt is Map) yield inhalt;
          } on FormatException {
            // Kein gültiges JSON: Der Browser liest sie auch nicht.
          }
        }
      } on FileSystemException {
        // Nicht lesbar: dann gibt es für uns keine Richtlinie zu sehen.
      }
    }
  }
}
