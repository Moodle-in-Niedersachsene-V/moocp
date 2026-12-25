import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../plattform/signatur_mac.dart';
import '../plattform/signatur_windows.dart';
import 'claude_code.dart';
import 'bruecke.dart';

/// Die Skills, die die App mitbringt, liegen als Pakete von skills/build.py
/// unter diesem Asset-Pfad (pubspec.yaml).
const skillAssets = 'skills/dist/';

/// Der Name des MCP-Eintrags des Standardprofils in jedem KI-Werkzeug.
const mcpName = 'moodle';

/// Skills der App, die die Lehrkraft im Dialog „KI-Werkzeuge einrichten"
/// wählt, mit dem Satz, der dort dabeisteht. Alle anderen Skills der App sind
/// immer dabei. lernsituation ist für berufsbildende Schulen gebaut; anderswo
/// stünde er nur im Weg, denn seine Beschreibung zieht bei jedem
/// „Arbeitsblatt".
///
/// Die Einrichtung liest diese Liste nicht selbst, sondern bekommt die
/// wählbaren Skills als Daten (`wahlSkills`) von ihrem Aufrufer (main.dart);
/// so muss sie nicht wissen, woher ein Skill kommt.
const appWahlSkills = {
  'lernsituation': 'Für berufsbildende Schulen: Lernsituationen mit SchuCu-Tabelle, Ablaufplan, Arbeits- '
      'und Informationsblättern entwerfen.',
};

String? umgebungsWert(Map<String, String> umgebung, String name) {
  final w = umgebung[name];
  return w == null || w.trim().isEmpty ? null : w;
}

/// Die Verzeichnisse aus PATH, in der Reihenfolge, in der das Betriebssystem sucht.
List<String> suchpfad(Map<String, String> umgebung) => [
      for (final d in (umgebungsWert(umgebung, 'PATH') ?? '').split(Platform.isWindows ? ';' : ':'))
        if (d.trim().isNotEmpty) d.trim(),
    ];

/// Das Benutzerverzeichnis: USERPROFILE unter Windows, sonst HOME.
String? heimOrdner(Map<String, String> umgebung) => umgebungsWert(umgebung, Platform.isWindows ? 'USERPROFILE' : 'HOME');

/// Das Benutzerverzeichnis für Orte, die ohne es nicht bestimmbar sind (Konfiguration
/// der KI-Werkzeuge). Ohne es lösten sie sich relativ zum Arbeitsverzeichnis auf, und
/// die App schriebe Konfigurationsdateien in einen beliebigen Ordner (E29).
String heimPflicht(Map<String, String> umgebung) =>
    heimOrdner(umgebung) ??
    (throw StateError('Der Benutzerordner (${Platform.isWindows ? 'USERPROFILE' : 'HOME'}) ist nicht gesetzt; '
        'die KI-Werkzeuge lassen sich nicht einrichten.'));

/// Der Dateiname eines Programms: unter Windows mit .exe, auf dem Mac nackt.
String programmDatei(String name) => Platform.isWindows ? '$name.exe' : name;

/// Wo Homebrew und ein Installer unter macOS Programme ablegen, die nicht im
/// PATH einer App liegen (eine Finder-gestartete App erbt den PATH der Shell nicht).
const _macVerzeichnisse = ['/opt/homebrew/bin', '/usr/local/bin'];

/// Dasselbe unter Linux: Eine Sitzung über xrdp oder ein Starter im Menü erbt
/// den PATH der Shell ebenfalls nicht. Dazu die Orte, an die npm ohne
/// Administratorrechte installiert (`~/.npm-global`, `~/.local/bin`), und
/// Homebrew für Linux.
List<String> _linuxVerzeichnisse(String? heim) => [
  '/usr/local/bin',
  '/usr/bin',
  '/home/linuxbrew/.linuxbrew/bin',
  if (heim != null) ...[p.join(heim, '.local', 'bin'), p.join(heim, '.npm-global', 'bin'), p.join(heim, '.bun', 'bin')],
];

/// Umgebungs-Adapter für die KI-Werkzeug-Einrichtung: bündelt
/// Umgebungsvariablen, feste Plattformpfade, Brückenort, Prozessstart und
/// Signaturprüfung, sodass Tests ohne globale Variablen arbeiten können.
class EinrichtungsUmgebung {
  EinrichtungsUmgebung({
    Map<String, String>? variablen,
    this.programmOrdner,
    this.appOrdner,
    this.bruecke,
    this.claudeSigniert = vonAnthropic,
    this.claudeSigniertMac = vonAnthropicMac,
    this.prozessAusfuehren = programmAusfuehren,
  }) : variablen = variablen ?? Platform.environment;

  /// Umgebungsvariablen (Vorgabe: [Platform.environment]).
  final Map<String, String> variablen;

  /// Feste Programmordner außerhalb von PATH; null nutzt die der Plattform.
  final List<String>? programmOrdner;

  /// Ordner für macOS-Apps (ChatGPT.app, Antigravity.app); null nutzt die der Plattform.
  final List<String>? appOrdner;

  /// Fester Pfad zur Brücke; null ermittelt den regulären [brueckenOrt].
  final String? bruecke;

  /// Prüft unter Windows die Authenticode-Signatur von `claude.exe`.
  final bool Function(String exe) claudeSigniert;

  /// Prüft unter macOS die Signatur von Claude Code aus Claude Desktop.
  final bool Function(String exe) claudeSigniertMac;

  /// Startet ein Programm ohne Konsole und liefert den Exit-Code.
  final Future<int> Function(String programm, List<String> argumente) prozessAusfuehren;

  /// Erzeugt eine Kopie mit einzelnen geänderten Feldern.
  EinrichtungsUmgebung mit({
    Map<String, String>? variablen,
    List<String>? programmOrdner,
    List<String>? appOrdner,
    String? bruecke,
    bool brueckeLeeren = false,
    bool Function(String exe)? claudeSigniert,
    bool Function(String exe)? claudeSigniertMac,
    Future<int> Function(String programm, List<String> argumente)? prozessAusfuehren,
  }) =>
      EinrichtungsUmgebung(
        variablen: variablen ?? this.variablen,
        programmOrdner: programmOrdner ?? this.programmOrdner,
        appOrdner: appOrdner ?? this.appOrdner,
        bruecke: brueckeLeeren ? null : (bruecke ?? this.bruecke),
        claudeSigniert: claudeSigniert ?? this.claudeSigniert,
        claudeSigniertMac: claudeSigniertMac ?? this.claudeSigniertMac,
        prozessAusfuehren: prozessAusfuehren ?? this.prozessAusfuehren,
      );
}

/// Die festen Programmordner dieser Plattform außerhalb von PATH.
List<String> unixVerzeichnisse(EinrichtungsUmgebung umgebung, String? heim) =>
    umgebung.programmOrdner ?? (Platform.isLinux ? _linuxVerzeichnisse(heim) : _macVerzeichnisse);

/// Schreibt [daten] über eine Zwischendatei und atomares Umbenennen nach
/// [ziel], damit laufende KI-Werkzeuge (Bionic, Antigravity) niemals eine
/// halb geschriebene Datei lesen.
void jsonAtomarSchreiben(File ziel, Map<String, dynamic> daten) {
  ziel.parent.createSync(recursive: true);
  final zwischen = File('${ziel.path}.moocp');
  zwischen.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(daten), flush: true);
  zwischen.renameSync(ziel.path);
}

// ---------------------------------------------------------------------------
// Die Verbindung: der MCP-Eintrag „moodle"
// ---------------------------------------------------------------------------

enum Verbindung { aktuell, fehlt, veraltet, unlesbar }

/// Das Zeitlimit je Werkzeugaufruf, das die App in jedes KI-Werkzeug
/// einträgt. Jedes hat ein eigenes, ab dem Aufruf gemessenes, und bricht
/// danach ab, auch während eine Freigabe offen ist: Claude Code und Codex
/// nach 60 Sekunden, Bionic ebenso, Antigravity nach 180 Sekunden
/// (Einzelheiten je Werkzeug unten). Lesen und Schreiben eines größeren
/// Abschnitts brauchen schon je fast so lange, und ein Plugin (E42) darf eine
/// Zeitgrenze bis zu 60 Minuten (3600 s) nennen. 65 Minuten (3900 s) liegen
/// über der höchsten Plugin-Zeitgrenze (3600 s) und der Frist einer Freigabe
/// (`Freigaben.fristVorgabe`, 30 min) plus Puffer, damit die App oder die
/// Freigabe zuerst abbrechen und sauber melden können.
const clientZeitlimit = Duration(minutes: 65);

/// Ob [a] eine Liste ist, die genau die Zeichenfolgen [b] enthält.
bool gleichListe(Object? a, List<String> b) =>
    a is List && a.length == b.length && [for (var i = 0; i < b.length; i++) a[i] == b[i]].every((x) => x);
