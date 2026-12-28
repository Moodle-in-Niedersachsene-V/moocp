part of '../laufende_plugins.dart';

/// Reads the live process table for plugin process-family discovery and exit
/// checks. When [targetPids] or [rootPid] is provided, implementations may
/// skip reading creation times for unrelated processes.
typedef ProcessTableReader = Future<Map<int, ProcessTableEntry>?> Function({Set<int>? targetPids, int? rootPid});

/// Reads ONLY parent relationships and start tokens (creation times), never
/// command lines or environments. Start tokens distinguish a process from a
/// later process with a reused PID, even across reboots.
///
/// On Windows, uses native Win32 FFI (`windowsProcessTable`) instead of
/// spawning PowerShell. On Linux/macOS, uses `ps` (plus `/proc/<pid>/stat` on
/// Linux).
Future<Map<int, ProcessTableEntry>?> defaultPluginProcessTable({Set<int>? targetPids, int? rootPid}) async {
  if (Platform.isWindows) {
    return windowsProcessTable(targetPids: targetPids, rootPid: rootPid);
  }
  try {
    final r = await prozessAusfuehren('ps', ['-axo', 'pid=,ppid=,lstart='], dazu: {'LC_ALL': 'C'});
    if (r.exitCode != 0) return null;
    final parsed = <int, ProcessTableEntry>{};
    for (final line in '${r.stdout}'.split('\n')) {
      final m = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.+?)\s*$').firstMatch(line);
      if (m == null) continue;
      final pid = int.parse(m.group(1)!);
      parsed[pid] = (parentPid: int.parse(m.group(2)!), startToken: m.group(3));
    }
    if (parsed.isEmpty) return null;
    if (!Platform.isLinux) return parsed;

    final boot = (await File('/proc/sys/kernel/random/boot_id').readAsString()).trim();
    final Iterable<int> pidsToInspect;
    if (targetPids != null) {
      pidsToInspect = targetPids.where(parsed.containsKey);
    } else if (rootPid != null) {
      final parentByPid = {for (final e in parsed.entries) e.key: e.value.parentPid};
      pidsToInspect = collectDescendantPids(parentByPid, rootPid).where(parsed.containsKey);
    } else {
      pidsToInspect = parsed.keys;
    }

    for (final pid in pidsToInspect) {
      final entry = parsed[pid]!;
      String? start;
      try {
        final stat = await File('/proc/$pid/stat').readAsString();
        final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
        start = fields.length > 19 ? '$boot:${fields[19]}' : null;
      } on FileSystemException {
        start = null;
      }
      parsed[pid] = (parentPid: entry.parentPid, startToken: start);
    }
    return parsed;
  } on ProcessException {
    return null;
  } on FileSystemException {
    return null;
  }
}

/// Checks whether all processes in [processes] (PID -> expected start token)
/// have exited according to [table].
bool isProcessFamilyExited(Map<int, String> processes, Map<int, ProcessTableEntry> table) {
  for (final e in processes.entries) {
    final current = table[e.key];
    if (current == null) continue;
    if (e.value == 'unbekannt' || current.startToken == null || current.startToken == e.value) {
      return false;
    }
  }
  return true;
}

Future<Map<int, String>?> _pluginProzessFamilie(int pid, {required ProcessTableReader reader}) async {
  final table = await reader(rootPid: pid);
  if (table == null) return null;
  final parentByPid = {for (final e in table.entries) e.key: e.value.parentPid};
  final family = collectDescendantPids(parentByPid, pid);
  return {for (final p in family) p: table[p]?.startToken ?? 'unbekannt'};
}

Future<bool> _pluginFamilieBeendet(Map<int, String> processes, {required ProcessTableReader reader}) async {
  if (processes.isEmpty) return true;
  final table = await reader(targetPids: processes.keys.toSet());
  if (table == null) return false;
  return isProcessFamilyExited(processes, table);
}
