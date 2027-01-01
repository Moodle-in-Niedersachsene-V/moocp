// Which file `program` of plugin.json means. The one place that answers it, for
// installing (archiv.dart), loading and starting (plugins.dart), so that all of
// them agree (E46).
//
// The named file wins on every system. Only Windows also looks for the name
// with `.exe`, so that one plugin.json serves all systems: a program on Linux
// and macOS carries no ending, and Wine may claim one that ends in `.exe`.

import 'dart:io';

import 'package:path/path.dart' as p;

/// The path of [program] (relative, already checked to stay inside [folder]),
/// or null if there is no such file. A link counts as a file here; whether it
/// may be followed is checked with the plugin's other links (pruefsumme.dart).
String? resolveProgram(String folder, String program, {required bool windows}) {
  for (final name in [program, if (windows) '$program.exe']) {
    final path = p.join(folder, name);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.file || type == FileSystemEntityType.link) return path;
  }
  return null;
}

/// The message for a missing program, [where] it was looked for. It names what
/// was tried, never the text of `program` (messages carry no file content).
String missingProgramMessage(String where, {required bool windows}) =>
    'Das Programm, das „program“ nennt, fehlt $where'
    '${windows ? ' (gesucht mit diesem Namen und mit angehängtem „.exe“)' : ''}.';
