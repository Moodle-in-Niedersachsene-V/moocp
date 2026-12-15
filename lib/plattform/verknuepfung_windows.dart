// Verknüpfungsart unter Windows (E42, #437): Unterscheidet NTFS-Junctions
// (IO_REPARSE_TAG_MOUNT_POINT) von symbolischen Links (IO_REPARSE_TAG_SYMLINK)
// direkt über kernel32.dll (FindFirstFileW), ohne PowerShell und ohne
// Adminrechte. Auf anderen Plattformen wird die DLL nie geladen.

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Art einer Dateisystem-Verknüpfung im Plugin-Ordner.
enum VerknuepfungsArt {
  /// Symbolischer Link (erlaubt unter macOS/Linux, abgelehnt unter Windows).
  symlink,

  /// NTFS-Junction auf einen Ordner (erlaubt unter Windows).
  junction,

  /// Nicht unterstützte oder nicht prüfbare Verknüpfung (wird abgelehnt).
  unbekannt,
}

/// Win32 `FILE_ATTRIBUTE_REPARSE_POINT`.
const int win32AttributReparsePoint = 0x0400;

/// Win32 `IO_REPARSE_TAG_MOUNT_POINT` (NTFS-Junction / Mount Point).
const int win32ReparseTagMountPoint = 0xA0000003;

/// Win32 `IO_REPARSE_TAG_SYMLINK` (NTFS symbolischer Link).
const int win32ReparseTagSymlink = 0xA000000C;

final class _Win32FindDataW extends Struct {
  @Uint32()
  external int dwFileAttributes;
  @Uint32()
  external int ftCreationTimeLow;
  @Uint32()
  external int ftCreationTimeHigh;
  @Uint32()
  external int ftLastAccessTimeLow;
  @Uint32()
  external int ftLastAccessTimeHigh;
  @Uint32()
  external int ftLastWriteTimeLow;
  @Uint32()
  external int ftLastWriteTimeHigh;
  @Uint32()
  external int nFileSizeHigh;
  @Uint32()
  external int nFileSizeLow;
  @Uint32()
  external int dwReserved0;
  @Uint32()
  external int dwReserved1;
  @Array(260)
  external Array<Uint16> cFileName;
  @Array(14)
  external Array<Uint16> cAlternateFileName;
}

typedef _FindFirstFileWC = IntPtr Function(Pointer<Utf16>, Pointer<_Win32FindDataW>);
typedef _FindFirstFileWDart = int Function(Pointer<Utf16>, Pointer<_Win32FindDataW>);
typedef _FindCloseC = Int32 Function(IntPtr);
typedef _FindCloseDart = int Function(int);

/// Bestimmt die [VerknuepfungsArt] aus `dwFileAttributes` und `dwReserved0`
/// (Reparse-Tag) einer `WIN32_FIND_DATAW`-Struktur.
VerknuepfungsArt verknuepfungsArtAusWin32(int attribute, int reparseTag) {
  if ((attribute & win32AttributReparsePoint) == 0) return VerknuepfungsArt.unbekannt;
  if (reparseTag == win32ReparseTagMountPoint) return VerknuepfungsArt.junction;
  if (reparseTag == win32ReparseTagSymlink) return VerknuepfungsArt.symlink;
  return VerknuepfungsArt.unbekannt;
}

/// Ermittelt unter Windows über `FindFirstFileW`, ob [pfad] eine NTFS-Junction
/// oder ein symbolischer Link ist. Jeder Fehler gilt als [VerknuepfungsArt.unbekannt]
/// (kein stiller Ausweichweg).
VerknuepfungsArt verknuepfungsArtWindows(String pfad) {
  var bereinigt = pfad;
  while (bereinigt.length > 3 && (bereinigt.endsWith(r'\') || bereinigt.endsWith('/'))) {
    bereinigt = bereinigt.substring(0, bereinigt.length - 1);
  }
  try {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final findFirst = kernel32.lookupFunction<_FindFirstFileWC, _FindFirstFileWDart>('FindFirstFileW');
    final findClose = kernel32.lookupFunction<_FindCloseC, _FindCloseDart>('FindClose');
    return using((arena) {
      final daten = arena<_Win32FindDataW>();
      final handle = findFirst(bereinigt.toNativeUtf16(allocator: arena), daten);
      if (handle == -1) return VerknuepfungsArt.unbekannt;
      try {
        return verknuepfungsArtAusWin32(daten.ref.dwFileAttributes, daten.ref.dwReserved0);
      } finally {
        findClose(handle);
      }
    });
  } catch (_) {
    return VerknuepfungsArt.unbekannt;
  }
}

final _laufwerkPfad = RegExp(r'^[A-Za-z]:[\\/]');

/// Bereinigt einen Windows-Pfad (`\??\`, `\\?\` entfernen, normalisieren);
/// liefert `null` bei UNC-Pfaden, Volume-GUIDs oder relativen Pfaden.
String? windowsLaufwerkPfadBereinigen(String pfad) {
  var s = pfad.trim();
  if (s.startsWith(r'\??\') || s.startsWith(r'\\?\')) {
    s = s.substring(4);
  }
  if (s.toLowerCase().startsWith(r'unc\')) return null;
  if (!_laufwerkPfad.hasMatch(s)) return null;
  var norm = p.windows.normalize(s);
  while (norm.length > 3 && norm.endsWith(r'\')) {
    norm = norm.substring(0, norm.length - 1);
  }
  return norm;
}

/// Prüft ein Windows-Junction-Ziel [ziel] gegen den Plugin-Ordner [wurzel]
/// (und optionale alternative Pfadformen wie 8.3-Kurznamen in [weitereWurzeln]
/// oder ein kanonisiertes [zielKanonisch]) und liefert den normalisierten
/// POSIX-Pfad relativ zum Plugin-Ordner.
///
/// Gibt `null` zurück, wenn [ziel] außerhalb von [wurzel] liegt, auf [wurzel]
/// selbst zeigt (Zyklus), ein Volume-GUID-Pfad oder ein UNC-Pfad ist.
String? windowsJunctionZielRelativ(
  String wurzel,
  String ziel, {
  Iterable<String> weitereWurzeln = const [],
  String? zielKanonisch,
}) {
  final wurzeln = <String>[
    for (final w in [wurzel, ...weitereWurzeln]) ?windowsLaufwerkPfadBereinigen(w),
  ];
  final ziele = <String>[
    for (final z in [ziel, ?zielKanonisch]) ?windowsLaufwerkPfadBereinigen(z),
  ];
  if (wurzeln.isEmpty || ziele.isEmpty) return null;

  for (final zielNorm in ziele) {
    final zielKlein = zielNorm.toLowerCase();
    for (final wurzelNorm in wurzeln) {
      final wurzelKlein = wurzelNorm.toLowerCase();
      if (zielKlein == wurzelKlein) return null;
      final praefix = wurzelKlein.endsWith(r'\') ? wurzelKlein : '$wurzelKlein\\';
      if (!zielKlein.startsWith(praefix)) continue;

      final rest = zielNorm.substring(praefix.length);
      final segmente = [
        for (final s in rest.split(r'\'))
          if (s.isNotEmpty && s != '.') s,
      ];
      if (segmente.isEmpty || segmente.contains('..')) return null;
      return segmente.join('/');
    }
  }
  return null;
}
