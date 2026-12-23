// Linux: the installed app replaces itself after the click (E24, E39). One way
// per package; where there is none (Mac, .deb without pkexec), the update check
// only tells the teacher and opens the file in the browser.
//
//  - Per-user installer (.run): the installer refuses while the app is running
//    (E15). A helper script waits for its regular end, installs with --still
//    into the old folder and starts moocp again. If that fails, it puts the old
//    program files back.
//  - AppImage: replace the file under APPIMAGE atomically.
//  - .deb: apt through pkexec. The system asks for the password, never moocp (A2).
//
// Downloads go only into a private folder and only with a matching checksum
// (update.dart, Update.ablage).

import 'dart:io';

import 'package:path/path.dart' as p;

import '../installer/installer_logik.dart' show markeDatei, programmDateien, programmOrdner;
import '../plattform/kindprozess.dart';
import '../plattform/neustart.dart';
import '../plattform/privater_ordner.dart';
import 'update.dart';

/// What happens after [SelfUpdate.install].
enum SelfUpdateResult {
  /// The app quits regularly; the new version starts by itself.
  quit,

  /// The password prompt was dismissed: open the file in the browser.
  browser,
}

const _pkexec = ['/usr/bin/pkexec', '/bin/pkexec'];
const _debProgram = '/opt/moocp/moocp';

/// The name ($0) of the helper script; its process is recognised by it.
const _helperName = 'moocp-update';

/// Holds the number of the helper script while it works.
const _helperFile = 'helfer.pid';

/// The helper script of the .run package. $1 process number of the app, $2 the
/// downloaded package, $3 the target folder, $4 the program. If the app is still
/// running after 60 seconds, nothing happens. The backup (`$2.alt.…`) stays only
/// if the old files could not be put back.
final _helperScript = () {
  final names = [markeDatei, ...programmDateien, ...programmOrdner].join(' ');
  return '''
marker="\${2%/*}/$_helperFile"
echo \$\$ > "\$marker"
i=0
while kill -0 "\$1" 2>/dev/null; do
  [ "\$i" -ge 300 ] && { rm -f "\$marker"; exit 0; }
  sleep 0.2; i=\$((i+1))
done
saved=1
keep=0
old=\$(mktemp -d "\$2.alt.XXXXXX") || saved=0
for n in $names; do
  if [ -e "\$3/\$n" ]; then cp -a "\$3/\$n" "\$old/" || saved=0; fi
done
# Touch nothing without a complete backup.
if [ "\$saved" = 1 ] && ! sh "\$2" --still --ziel="\$3"; then
  for n in $names; do
    [ -e "\$old/\$n" ] || continue
    rm -rf "\$3/\$n" && cp -a "\$old/\$n" "\$3/" || keep=1
  done
fi
[ "\$keep" = 1 ] || rm -rf "\$old"
rm -f "\$2" "\$marker"
exec "\$4"
''';
}();

/// How a program is run whose end is awaited; tests put a double here so that
/// nothing is ever installed.
typedef RunProgram = Future<ProcessResult> Function(String program, List<String> arguments);

Future<ProcessResult> _run(String program, List<String> arguments) =>
    prozessAusfuehren(program, arguments, stdoutEncoding: null);

Future<Process> _start(
  String program,
  List<String> arguments, {
  ProcessStartMode modus = ProcessStartMode.detached,
  Map<String, String> dazu = const {},
}) => prozessStarten(program, arguments, modus: modus, dazu: dazu);

class SelfUpdate {
  SelfUpdate._(this.package, this._target, this._environment, this._starter, this._runWith, this._processId);

  final UpdatePaket package;

  /// .run: the program; AppImage: the file; .deb: the program under /opt.
  final String _target;
  final Map<String, String> _environment;
  final NeustartStarter _starter;
  final RunProgram _runWith;
  final int _processId;

  /// The way for [package] (update.dart, updatePaket), or null: then it stays
  /// with the notice and the download in the browser. The rest is for tests.
  static SelfUpdate? forPackage(
    UpdatePaket? package, {
    Map<String, String>? environment,
    String? program,
    bool? linux,
    bool Function(String path)? exists,
    bool Function(String folder)? writable,
    int? processId,
    NeustartStarter starter = _start,
    RunProgram run = _run,
  }) {
    if (!(linux ?? Platform.isLinux)) return null;
    final env = environment ?? Platform.environment;
    // Note it before replacing: afterwards /proc shows "… (deleted)".
    final exe = program ?? Platform.resolvedExecutable;
    final isThere = exists ?? (String path) => File(path).existsSync();
    final target = switch (package) {
      UpdatePaket.run => exe,
      UpdatePaket.appImage => _replaceable(eigenesAppImage(env, exe), writable ?? _writable),
      UpdatePaket.deb => exe == _debProgram && _pkexec.any(isThere) ? exe : null,
      UpdatePaket.dmg || null => null,
    };
    if (target == null) return null;
    return SelfUpdate._(package!, target, env, starter, run, processId ?? pid);
  }

  /// Without write access to the folder the file could not be replaced; then do
  /// not offer it at all.
  static String? _replaceable(String? file, bool Function(String folder) writable) =>
      file != null && writable(p.dirname(file)) ? file : null;

  static bool _writable(String folder) => prozessAusfuehrenSync('test', ['-w', folder]).exitCode == 0;

  /// Whether the helper script of a .run update is working right now. Then a
  /// newly started app must end at once: it would otherwise clear away the
  /// package, report the update as failed and hold up the installer. Only the
  /// own private folder is believed, and only if the number still belongs to
  /// the script (/proc).
  static bool helperRunning({Map<String, String>? environment, String proc = '/proc'}) {
    try {
      final folder = p.join(privatesBasisPfad(umgebung: environment), 'moocp_update');
      privaterOrdnerPruefen(folder);
      final number = int.parse(File(p.join(folder, _helperFile)).readAsStringSync().trim());
      return File(p.join(proc, '$number', 'cmdline')).readAsStringSync().split('\x00').contains(_helperName);
    } catch (_) {
      return false; // No folder, no number or no process.
    }
  }

  /// The private folder for the downloaded file; creates and checks it.
  Directory downloadFolder() => Directory(
        privaterOrdnerAnlegen(
          p.join(privatesBasisverzeichnis(umgebung: _environment), 'moocp_update'),
          bezeichnung: 'Der Ordner für das Update',
        ),
      );

  /// Clears away what earlier updates left. Only at startup and never by a
  /// second instance.
  void cleanUp() {
    try {
      for (final e in downloadFolder().listSync(followLinks: false)) {
        // A kept backup may be the only intact version.
        if (!_isBackup(e)) e.deleteSync(recursive: true);
      }
    } catch (_) {
      // Then it stays.
    }
  }

  static bool _isBackup(FileSystemEntity e) => e is Directory && p.basename(e.path).contains('.run.alt.');

  /// The backup of an update whose old program files could not be put back;
  /// null if there is none.
  String? backup() {
    try {
      return downloadFolder().listSync(followLinks: false).where(_isBackup).firstOrNull?.path;
    } catch (_) {
      return null;
    }
  }

  /// Installs the downloaded and checked [file]. Throws [UpdateFehler] if the
  /// old version stays and the app keeps running. With the .run package the
  /// outcome is only known after the restart (updateStandMelden).
  Future<SelfUpdateResult> install(File file) async {
    switch (package) {
      case UpdatePaket.run:
        await _starter(
          '/bin/sh',
          ['-c', _helperScript, _helperName, '$_processId', file.path, p.dirname(_target), _target],
          modus: ProcessStartMode.detached,
        );
        return SelfUpdateResult.quit;
      case UpdatePaket.appImage:
        _replaceAppImage(file);
      case UpdatePaket.deb:
        final r = await _runWith(_pkexec.first, [
          '/usr/bin/apt-get',
          'install',
          '-y',
          '--no-remove', // Never remove other packages.
          '--allow-downgrades', // Going back to the stable version (E39).
          file.path,
        ]);
        // pkexec: 126 prompt dismissed, 127 no authorisation possible.
        if (r.exitCode == 126 || r.exitCode == 127) return SelfUpdateResult.browser;
        if (r.exitCode != 0) {
          throw UpdateFehler('Das Paket ließ sich nicht installieren (apt, Code ${r.exitCode}). '
              'Vielleicht läuft gerade eine andere Installation.');
        }
      case UpdatePaket.dmg:
        throw StateError('Für den Mac gibt es keinen Selbst-Update.');
    }
    await appNeustartVorbereiten(prozess: _processId, programm: _target, windows: false, starter: _starter);
    return SelfUpdateResult.quit;
  }

  /// Write a neighbouring file, make it executable, rename it: the old file
  /// stays intact until the last step, and the running app keeps it open.
  void _replaceAppImage(File file) {
    final next = File('$_target.moocp-neu');
    try {
      file.copySync(next.path);
      if (prozessAusfuehrenSync('chmod', ['755', next.path]).exitCode != 0) {
        throw FileSystemException('chmod', next.path);
      }
      next.renameSync(_target);
    } on FileSystemException {
      if (next.existsSync()) next.deleteSync();
      throw UpdateFehler('Die AppImage-Datei ließ sich nicht ersetzen. Die bisherige Version bleibt. '
          'Liegt sie in einem Ordner, in den Sie schreiben dürfen?');
    }
  }
}
