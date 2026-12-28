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

const _th32csSnapProcess = 0x00000002;
const _processQueryLimitedInformation = 0x1000;
const _stillActive = 259;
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
/// non-Windows platforms.
class _Kernel32Process {
  _Kernel32Process() : _lib = DynamicLibrary.open('kernel32.dll');

  final DynamicLibrary _lib;

  late final createSnapshot = _lib.lookupFunction<_CreateSnapshotC, _CreateSnapshotDart>('CreateToolhelp32Snapshot');
  late final process32First = _lib.lookupFunction<_Process32WC, _Process32WDart>('Process32FirstW');
  late final process32Next = _lib.lookupFunction<_Process32WC, _Process32WDart>('Process32NextW');
  late final openProcess = _lib.lookupFunction<_OpenProcessC, _OpenProcessDart>('OpenProcess');
  late final getExitCodeProcess = _lib.lookupFunction<_GetExitCodeProcessC, _GetExitCodeProcessDart>(
    'GetExitCodeProcess',
  );
  late final getProcessTimes = _lib.lookupFunction<_GetProcessTimesC, _GetProcessTimesDart>('GetProcessTimes');
  late final closeHandle = _lib.lookupFunction<_CloseHandleC, _CloseHandleDart>('CloseHandle');
  late final getLastError = _lib.lookupFunction<_GetLastErrorC, _GetLastErrorDart>('GetLastError');
}

_Kernel32Process? _kernel32;

/// Byte size of the native `PROCESSENTRY32W` struct for layout verification.
int get windowsProcessEntry32WSize => sizeOf<_ProcessEntry32W>();

/// Formats a Win32 `FILETIME` pair ([lowDateTime], [highDateTime]) into the
/// unsigned 64-bit 100-nanosecond tick count string matching PowerShell's
/// `CreationDate.ToFileTimeUtc()`. Returns null when both parts are zero.
String? formatWindowsFileTime(int lowDateTime, int highDateTime) {
  final low = lowDateTime & 0xFFFFFFFF;
  final high = highDateTime & 0xFFFFFFFF;
  if (low == 0 && high == 0) return null;
  return '${(high << 32) | low}';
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

/// Reads the live Windows process table via `kernel32.dll`.
///
/// Only PID, parent PID, and creation time are read. When [targetPids] is
/// provided, `OpenProcess`/`GetExitCodeProcess`/`GetProcessTimes` are called
/// only for those PIDs; when [rootPid] is provided, only for [rootPid] and its
/// transitive descendants. Processes whose exit code is no longer
/// `STILL_ACTIVE` (zombie handles) or that disappeared before `OpenProcess`
/// (`ERROR_INVALID_PARAMETER`) are omitted from the returned table.
///
/// Returns null if the snapshot cannot be created or read.
Map<int, ProcessTableEntry>? windowsProcessTable({Set<int>? targetPids, int? rootPid}) {
  try {
    final k = _kernel32 ??= _Kernel32Process();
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

        final creation = arena<_FileTime>();
        final exit = arena<_FileTime>();
        final kernel = arena<_FileTime>();
        final user = arena<_FileTime>();
        final exitCode = arena<Uint32>();

        for (final pid in pidsToInspect) {
          if (pid == 0) continue;
          final handle = k.openProcess(_processQueryLimitedInformation, 0, pid);
          if (handle == 0) {
            if (k.getLastError() == _errorInvalidParameter) {
              result.remove(pid);
            }
            continue;
          }
          try {
            if (k.getExitCodeProcess(handle, exitCode) != 0 && exitCode.value != _stillActive) {
              result.remove(pid);
              continue;
            }
            if (k.getProcessTimes(handle, creation, exit, kernel, user) != 0) {
              final token = formatWindowsFileTime(creation.ref.dwLowDateTime, creation.ref.dwHighDateTime);
              if (token != null) {
                result[pid] = (parentPid: parentByPid[pid]!, startToken: token);
              }
            }
          } finally {
            k.closeHandle(handle);
          }
        }
        return result;
      });
    } finally {
      k.closeHandle(snapshot);
    }
  } catch (_) {
    return null;
  }
}
