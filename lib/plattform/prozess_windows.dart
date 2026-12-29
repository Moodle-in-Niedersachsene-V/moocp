// Native Windows process table lookup via kernel32.dll (dart:ffi).
//
// Reads ONLY PID, parent PID, and process creation time (FILETIME UTC) via
// CreateToolhelp32Snapshot + Process32FirstW/Process32NextW + OpenProcess
// (PROCESS_QUERY_LIMITED_INFORMATION) + GetExitCodeProcess + GetProcessTimes.
// Never reads executable names, command lines, or process environments.
//
// Avoids spawning PowerShell (`Get-CimInstance Win32_Process`), which takes
// several seconds per call on Windows and stalls live plugin updates (#828).
// On non-Windows platforms, kernel32.dll is never loaded.

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Process-table entry with parent PID and optional start token (creation time).
typedef ProcessTableEntry = ({int parentPid, String? startToken});

/// Result of a Windows process-table snapshot, including any requested target
/// PIDs where `OpenProcess` failed with `ERROR_ACCESS_DENIED`.
typedef WindowsProcessTableResult = ({Map<int, ProcessTableEntry> table, Set<int> deniedPids});

const _th32csSnapProcess = 0x00000002;
const _processQueryLimitedInformation = 0x1000;
const _stillActive = 259;
const _errorAccessDenied = 5;
const _errorInvalidParameter = 87;

final class _ProcessEntry32W extends Struct {
  @Uint32()
  external int dwSize;
  @Uint32()
  external int cntUsage;
  @Uint32()
  external int th32ProcessID;
  @IntPtr()
  external int th32DefaultHeapID;
  @Uint32()
  external int th32ModuleID;
  @Uint32()
  external int cntThreads;
  @Uint32()
  external int th32ParentProcessID;
  @Int32()
  external int pcPriClassBase;
  @Uint32()
  external int dwFlags;
  @Array(260)
  external Array<Uint16> szExeFile;
}

final class _FileTime extends Struct {
  @Uint32()
  external int dwLowDateTime;
  @Uint32()
  external int dwHighDateTime;
}

typedef _CreateSnapshotC = IntPtr Function(Uint32, Uint32);
typedef _CreateSnapshotDart = int Function(int, int);
typedef _Process32WC = Int32 Function(IntPtr, Pointer<_ProcessEntry32W>);
typedef _Process32WDart = int Function(int, Pointer<_ProcessEntry32W>);
typedef _OpenProcessC = IntPtr Function(Uint32, Int32, Uint32);
typedef _OpenProcessDart = int Function(int, int, int);
typedef _GetExitCodeProcessC = Int32 Function(IntPtr, Pointer<Uint32>);
typedef _GetExitCodeProcessDart = int Function(int, Pointer<Uint32>);
typedef _GetProcessTimesC =
    Int32 Function(IntPtr, Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _GetProcessTimesDart =
    int Function(int, Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _CloseHandleC = Int32 Function(IntPtr);
typedef _CloseHandleDart = int Function(int);
typedef _GetLastErrorC = Uint32 Function();
typedef _GetLastErrorDart = int Function();

/// Lazy kernel32 bindings for process enumeration; never instantiated on
/// non-Windows platforms. `OpenProcess` and `GetLastError` use `isLeaf: true`
/// so Dart VM transitions cannot overwrite the thread-local Win32 error code
/// between the two calls.
class _Kernel32Process {
  _Kernel32Process() : _lib = DynamicLibrary.open('kernel32.dll');

  final DynamicLibrary _lib;

  late final createSnapshot = _lib.lookupFunction<_CreateSnapshotC, _CreateSnapshotDart>('CreateToolhelp32Snapshot');
  late final process32First = _lib.lookupFunction<_Process32WC, _Process32WDart>('Process32FirstW');
  late final process32Next = _lib.lookupFunction<_Process32WC, _Process32WDart>('Process32NextW');
  late final openProcess = _lib.lookupFunction<_OpenProcessC, _OpenProcessDart>('OpenProcess', isLeaf: true);
  late final getExitCodeProcess = _lib.lookupFunction<_GetExitCodeProcessC, _GetExitCodeProcessDart>(
    'GetExitCodeProcess',
    isLeaf: true,
  );
  late final getProcessTimes = _lib.lookupFunction<_GetProcessTimesC, _GetProcessTimesDart>(
    'GetProcessTimes',
    isLeaf: true,
  );
  late final closeHandle = _lib.lookupFunction<_CloseHandleC, _CloseHandleDart>('CloseHandle', isLeaf: true);
  late final getLastError = _lib.lookupFunction<_GetLastErrorC, _GetLastErrorDart>('GetLastError', isLeaf: true);
}

_Kernel32Process? _kernel32;

/// Byte size of the native `PROCESSENTRY32W` struct for layout verification.
int get windowsProcessEntry32WSize => sizeOf<_ProcessEntry32W>();

/// Formats a Win32 `FILETIME` pair ([lowDateTime], [highDateTime]) into the
/// unsigned 64-bit 100-nanosecond tick count truncated to microsecond
/// precision (`(ticks ~/ 10) * 10`).
///
/// Truncating to microseconds ensures compatibility with pending updates stored
/// by previous releases using PowerShell `Win32_Process.CreationDate.ToFileTimeUtc()`,
/// whose CIM datetime has microsecond resolution. Returns null when both parts
/// are zero.
String? formatWindowsFileTime(int lowDateTime, int highDateTime) {
  final low = lowDateTime & 0xFFFFFFFF;
  final high = highDateTime & 0xFFFFFFFF;
  if (low == 0 && high == 0) return null;
  final ticks = (high << 32) | low;
  return '${(ticks ~/ 10) * 10}';
}

/// Builds a WQL filter expression matching only [pids] for the narrow
/// `ERROR_ACCESS_DENIED` CIM fallback.
String windowsCimPidFilter(Iterable<int> pids) => pids.map((pid) => 'ProcessId=$pid').join(' OR ');

/// Parses `<pid> <filetime|unknown>` lines from the narrow CIM fallback output.
/// A present key with a null value means the process exists but its creation
/// time was unavailable (must not be treated as exited).
Map<int, String?> parseWindowsCimStartTimes(String stdout) {
  final result = <int, String?>{};
  for (final line in stdout.split('\n')) {
    final m = RegExp(r'^\s*(\d+)\s+(\S+)\s*$').firstMatch(line);
    if (m == null) continue;
    final pid = int.parse(m.group(1)!);
    final raw = m.group(2)!;
    final ticks = int.tryParse(raw);
    result[pid] = ticks != null && ticks > 0 ? '${(ticks ~/ 10) * 10}' : null;
  }
  return result;
}

/// Returns [rootPid] and all transitive descendant PIDs found in [parentByPid].
/// Guards against self-parenting (e.g. Windows PID 0) and cycles.
Set<int> collectDescendantPids(Map<int, int> parentByPid, int rootPid) {
  final childrenByParent = <int, List<int>>{};
  for (final MapEntry(key: pid, value: parentPid) in parentByPid.entries) {
    if (pid == parentPid) continue;
    (childrenByParent[parentPid] ??= []).add(pid);
  }
  final family = <int>{rootPid};
  final queue = <int>[rootPid];
  while (queue.isNotEmpty) {
    final current = queue.removeLast();
    final children = childrenByParent[current];
    if (children == null) continue;
    for (final child in children) {
      if (family.add(child)) queue.add(child);
    }
  }
  return family;
}

/// Reads the live Windows process table via `kernel32.dll`, also reporting any
/// requested [targetPids] where `OpenProcess` failed with `ERROR_ACCESS_DENIED`.
///
/// Only PID, parent PID, and creation time are read. When [targetPids] is
/// provided, `OpenProcess`/`GetExitCodeProcess`/`GetProcessTimes` are called
/// only for those PIDs; when [rootPid] is provided, only for [rootPid] and its
/// transitive descendants. Processes whose exit code is no longer
/// `STILL_ACTIVE` (zombie handles) or that disappeared before `OpenProcess`
/// (`ERROR_INVALID_PARAMETER`) are omitted from the returned table.
///
/// Returns null if the snapshot cannot be created or read.
WindowsProcessTableResult? windowsProcessTableWithDenied({Set<int>? targetPids, int? rootPid}) {
  try {
    final k = _kernel32 ??= _Kernel32Process();
    final openProcess = k.openProcess;
    final getLastError = k.getLastError;
    final getExitCodeProcess = k.getExitCodeProcess;
    final getProcessTimes = k.getProcessTimes;
    final closeHandle = k.closeHandle;

    final snapshot = k.createSnapshot(_th32csSnapProcess, 0);
    if (snapshot == -1) return null;
    try {
      return using((arena) {
        final entry = arena<_ProcessEntry32W>()..ref.dwSize = sizeOf<_ProcessEntry32W>();
        if (k.process32First(snapshot, entry) == 0) return null;

        final parentByPid = <int, int>{};
        do {
          parentByPid[entry.ref.th32ProcessID] = entry.ref.th32ParentProcessID;
        } while (k.process32Next(snapshot, entry) != 0);
        if (parentByPid.isEmpty) return null;

        final Iterable<int> pidsToInspect;
        if (targetPids != null) {
          pidsToInspect = targetPids.where(parentByPid.containsKey);
        } else if (rootPid != null) {
          pidsToInspect = collectDescendantPids(parentByPid, rootPid).where(parentByPid.containsKey);
        } else {
          pidsToInspect = parentByPid.keys;
        }

        final result = <int, ProcessTableEntry>{
          for (final MapEntry(key: pid, value: parentPid) in parentByPid.entries)
            pid: (parentPid: parentPid, startToken: null),
        };
        final deniedPids = <int>{};

        final creation = arena<_FileTime>();
        final exit = arena<_FileTime>();
        final kernel = arena<_FileTime>();
        final user = arena<_FileTime>();
        final exitCode = arena<Uint32>();

        for (final pid in pidsToInspect) {
          if (pid == 0) continue;
          final handle = openProcess(_processQueryLimitedInformation, 0, pid);
          if (handle == 0) {
            final err = getLastError();
            if (err == _errorInvalidParameter) {
              result.remove(pid);
            } else if (err == _errorAccessDenied && targetPids != null) {
              deniedPids.add(pid);
            }
            continue;
          }
          try {
            if (getExitCodeProcess(handle, exitCode) != 0 && exitCode.value != _stillActive) {
              result.remove(pid);
              continue;
            }
            if (getProcessTimes(handle, creation, exit, kernel, user) != 0) {
              final token = formatWindowsFileTime(creation.ref.dwLowDateTime, creation.ref.dwHighDateTime);
              if (token != null) {
                result[pid] = (parentPid: parentByPid[pid]!, startToken: token);
              }
            }
          } finally {
            closeHandle(handle);
          }
        }
        return (table: result, deniedPids: deniedPids);
      });
    } finally {
      closeHandle(snapshot);
    }
  } catch (_) {
    return null;
  }
}

/// Convenience wrapper returning only the process table map from
/// [windowsProcessTableWithDenied].
Map<int, ProcessTableEntry>? windowsProcessTable({Set<int>? targetPids, int? rootPid}) =>
    windowsProcessTableWithDenied(targetPids: targetPids, rootPid: rootPid)?.table;
