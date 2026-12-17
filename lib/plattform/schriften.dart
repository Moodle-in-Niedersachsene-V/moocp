// The fonts installed on this computer, as suggestions for the font choice of
// the print preparation (E44). A seam at the edge (E29): the questions to the
// operating system are asked here, and reading their output is done by pure
// functions that the test checks with fixed sample outputs.
//
// - Windows: `reg query` on the font keys of HKLM and HKCU, run through
//   PowerShell with UTF-8 output. A pipe gets the OEM code page of the
//   console, not UTF-8: a family with an umlaut ("Bü Sans") would arrive
//   garbled. The value names ("Arial Bold (TrueType)") are cut down to the
//   family.
// - macOS: `system_profiler SPFontsDataType -json`.
// - Linux: `fc-list : family`.
// If the question fails (program missing, unusable output) the list is empty:
// the settings then offer only the fixed list and free typing.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'kindprozess.dart';

/// Runs [program] with [arguments] and returns its output; null if it did not
/// run, ended with an error or took too long.
typedef ReadOutput = Future<String?> Function(
  String program,
  List<String> arguments,
);

/// How long a program may take before it is stopped.
const Duration _programTimeout = Duration(seconds: 10);

Future<String?> _readOutput(String program, List<String> arguments) async {
  Process? process;
  try {
    process = await prozessStarten(program, arguments);
    final out = process.stdout.transform(utf8.decoder).join();
    // Drain stderr, or a program with much of it would block.
    unawaited(process.stderr.drain<void>());
    final code = await process.exitCode.timeout(_programTimeout);
    return code == 0 ? await out : null;
  } on Object {
    process?.kill();
    return null;
  }
}

/// The PowerShell command for Windows: both font keys, UTF-8 output, and an
/// exit code 0 even if one of the keys does not exist.
const String _windowsCommand =
    r"[Console]::OutputEncoding=[Text.Encoding]::UTF8; "
    r"reg query 'HKCU\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'; "
    r"reg query 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'; "
    r"exit 0";

/// The families of the fonts of this computer, sorted and without duplicates.
/// In the test built with its own [read] and [operatingSystem].
Future<List<String>> installedFonts({
  ReadOutput read = _readOutput,
  String? operatingSystem,
}) async {
  final os = operatingSystem ?? Platform.operatingSystem;
  try {
    final Iterable<String> families;
    switch (os) {
      case 'windows':
        final output = await read('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          _windowsCommand,
        ]);
        families = output == null ? const [] : familiesFromRegistry(output);
      case 'macos':
        final output = await read('system_profiler', ['SPFontsDataType', '-json']);
        families = output == null ? const [] : familiesFromSystemProfiler(output);
      case 'linux':
        final output = await read('fc-list', [':', 'family']);
        families = output == null ? const [] : familiesFromFcList(output);
      default:
        families = const [];
    }
    return _sorted(families);
  } on Object {
    return const [];
  }
}

List<String> _sorted(Iterable<String> families) {
  final byName = <String, String>{};
  for (final f in families) {
    final name = f.trim();
    if (name.isEmpty) continue;
    byName.putIfAbsent(name.toLowerCase(), () => name);
  }
  return byName.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Words at the end of a font name that name only a style, never part of a
/// family: bold and italic (also German) and a plain "Regular". Deliberately
/// not weights and widths such as Black, Narrow, Medium, Light, Condensed or
/// Book: on Windows those are families of their own ("Arial Black", "Segoe UI
/// Light", "Franklin Gothic Medium"), and cutting them would give a name that
/// does not exist. A style too many in the list is harmless; a wrong name is
/// not.
final RegExp _style = RegExp(
  r'(?:\s+|-)(?:Bold\s*Italic|Bold|Italic|Oblique|Regular|Fett|Kursiv|Halbfett)\s*$',
  caseSensitive: false,
);

/// The family from a value name of the Windows registry: without the note in
/// brackets ("(TrueType)", "(OpenType)") and without style words at the end.
String familyFromValueName(String value) {
  var name = value.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();
  var before = '';
  while (before != name) {
    before = name;
    name = name.replaceFirst(_style, '');
  }
  return name.trim();
}

/// The families from the output of `reg query …\Fonts`. A line looks like
/// `    Arial Bold (TrueType)    REG_SZ    arialbd.ttf`; one value can name
/// several fonts of a collection ("Cambria & Cambria Math").
List<String> familiesFromRegistry(String output) {
  final families = <String>[];
  for (final line in const LineSplitter().convert(output)) {
    final m = RegExp(r'^\s+(.+?)\s+REG_\w+\s').firstMatch('$line ');
    if (m == null) continue;
    for (final part in m.group(1)!.split(' & ')) {
      final family = familyFromValueName(part);
      if (family.isNotEmpty) families.add(family);
    }
  }
  return _sorted(families);
}

/// The families from `system_profiler SPFontsDataType -json`; no JSON or
/// another structure gives an empty list.
List<String> familiesFromSystemProfiler(String output) {
  try {
    final root = jsonDecode(output);
    final files = root is Map ? root['SPFontsDataType'] : null;
    if (files is! List) return const [];
    final families = <String>[];
    for (final file in files) {
      final typefaces = file is Map ? file['typefaces'] : null;
      if (typefaces is! List) continue;
      for (final typeface in typefaces) {
        final family = typeface is Map ? typeface['family'] : null;
        if (family is String) families.add(family);
      }
    }
    return _sorted(families);
  } on FormatException {
    return const [];
  }
}

/// The families from `fc-list : family`: one line per font, several names
/// (languages) separated by commas; styles are not in it.
List<String> familiesFromFcList(String output) {
  final families = <String>[];
  for (final line in const LineSplitter().convert(output)) {
    for (final part in line.split(',')) {
      families.add(part.replaceAll(r'\-', '-'));
    }
  }
  return _sorted(families);
}
