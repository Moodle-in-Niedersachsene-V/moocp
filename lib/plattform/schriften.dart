// Die Schriften, die auf diesem Rechner installiert sind, als Vorschläge für
// die Schriftwahl der Druckaufbereitung (E44). Naht am Rand (E29): die Fragen
// ans Betriebssystem stehen hier, das Lesen ihrer Ausgabe in reinen Funktionen,
// die der Test mit festen Beispielausgaben prüft.
//
// - Windows: `reg query` auf die Schriftenschlüssel von HKLM und HKCU; die
//   Wertnamen („Arial Bold (TrueType)“) werden auf die Familie gekürzt.
// - macOS: `system_profiler SPFontsDataType -json`.
// - Linux: `fc-list : family`.
// Scheitert die Frage (Programm fehlt, Ausgabe unbrauchbar), ist die Liste
// leer: Die App bietet dann nur die feste Liste und freies Tippen.

import 'dart:convert';
import 'dart:io';

import 'kindprozess.dart';

/// Führt [programm] mit [argumente] aus und gibt seine Ausgabe zurück; null,
/// wenn es nicht lief oder mit einem Fehler endete.
typedef AusgabeLesen = Future<String?> Function(
  String programm,
  List<String> argumente,
);

Future<String?> _ausgabeLesen(String programm, List<String> argumente) async {
  try {
    final r = await prozessAusfuehren(
      programm,
      argumente,
    ).timeout(const Duration(seconds: 20));
    return r.exitCode == 0 ? '${r.stdout}' : null;
  } on Object {
    return null;
  }
}

/// Die Familien der Schriften dieses Rechners, sortiert und ohne Doppelte.
/// Im Test mit eigener [lesen] und [betriebssystem] gebaut.
Future<List<String>> installierteSchriften({
  AusgabeLesen lesen = _ausgabeLesen,
  String? betriebssystem,
}) async {
  final os = betriebssystem ?? Platform.operatingSystem;
  try {
    final Iterable<String> familien;
    switch (os) {
      case 'windows':
        const schluessel =
            r'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts';
        final ausgaben = [
          await lesen('reg', ['query', 'HKLM\\$schluessel']),
          await lesen('reg', ['query', 'HKCU\\$schluessel']),
        ];
        familien = ausgaben.expand(
          (a) => a == null ? const <String>[] : familienAusRegistry(a),
        );
      case 'macos':
        final a = await lesen('system_profiler', ['SPFontsDataType', '-json']);
        familien = a == null ? const [] : familienAusSystemProfiler(a);
      case 'linux':
        final a = await lesen('fc-list', [':', 'family']);
        familien = a == null ? const [] : familienAusFcList(a);
      default:
        familien = const [];
    }
    return _sortiert(familien);
  } on Object {
    return const [];
  }
}

List<String> _sortiert(Iterable<String> familien) {
  final nach = <String, String>{};
  for (final f in familien) {
    final name = f.trim();
    if (name.isEmpty) continue;
    nach.putIfAbsent(name.toLowerCase(), () => name);
  }
  return nach.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Wörter am Ende eines Schriftnamens, die Schnitt oder Stärke nennen und
/// nicht zur Familie gehören.
final RegExp _schnitt = RegExp(
  r'(?:\s+|-)(?:Bold|Italic|BoldItalic|Oblique|Regular|Light|Thin|Medium|Black|Heavy|Semibold|Semilight|Demi|Condensed|'
  r'Extrabold|Extralight|Ultralight|Book|Roman|Narrow|Semicondensed|Fett|Kursiv|Halbfett|Standard|Normal)\s*$',
  caseSensitive: false,
);

/// Die Familie aus einem Wertnamen der Windows-Registry: ohne Klammerzusatz
/// („(TrueType)“, „(OpenType)“) und ohne Schnittwörter am Ende.
String familieAusWertname(String wert) {
  var name = wert.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();
  var vorher = '';
  while (vorher != name) {
    vorher = name;
    name = name.replaceFirst(_schnitt, '');
  }
  return name.trim();
}

/// Die Familien aus der Ausgabe von `reg query …\Fonts`. Eine Zeile sieht aus
/// wie `    Arial Bold (TrueType)    REG_SZ    arialbd.ttf`; ein Wert kann
/// mehrere Schriften einer Sammlung nennen („Cambria & Cambria Math“).
List<String> familienAusRegistry(String ausgabe) {
  final familien = <String>[];
  for (final zeile in const LineSplitter().convert(ausgabe)) {
    final m = RegExp(r'^\s+(.+?)\s+REG_\w+\s').firstMatch('$zeile ');
    if (m == null) continue;
    for (final teil in m.group(1)!.split(' & ')) {
      final familie = familieAusWertname(teil);
      if (familie.isNotEmpty) familien.add(familie);
    }
  }
  return _sortiert(familien);
}

/// Die Familien aus `system_profiler SPFontsDataType -json`; kein JSON oder
/// ein anderer Aufbau gibt eine leere Liste.
List<String> familienAusSystemProfiler(String ausgabe) {
  try {
    final wurzel = jsonDecode(ausgabe);
    final dateien = wurzel is Map ? wurzel['SPFontsDataType'] : null;
    if (dateien is! List) return const [];
    final familien = <String>[];
    for (final datei in dateien) {
      final schriften = datei is Map ? datei['typefaces'] : null;
      if (schriften is! List) continue;
      for (final s in schriften) {
        final familie = s is Map ? s['family'] : null;
        if (familie is String) familien.add(familie);
      }
    }
    return _sortiert(familien);
  } on FormatException {
    return const [];
  }
}

/// Die Familien aus `fc-list : family`: eine Zeile je Schrift, mehrere Namen
/// (Sprachen) mit Komma getrennt; Schriftschnitte stehen nicht darin.
List<String> familienAusFcList(String ausgabe) {
  final familien = <String>[];
  for (final zeile in const LineSplitter().convert(ausgabe)) {
    for (final teil in zeile.split(',')) {
      familien.add(teil.replaceAll(r'\-', '-'));
    }
  }
  return _sortiert(familien);
}
