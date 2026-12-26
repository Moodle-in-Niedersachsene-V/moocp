part of 'laufende_plugins.dart';

// Nur Elternbeziehungen und Startkennungen lesen, nie Befehlszeilen oder
// Umgebungen. Die Startkennung unterscheidet einen Prozess von einem späteren
// Prozess mit wiederverwendeter Nummer, auch nach einem Rechnerneustart.
Future<Map<int, ({int eltern, String? start})>?> _pluginProzessTabelle() async {
  try {
    final r = Platform.isWindows
        ? await prozessAusfuehren('powershell', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            'Get-CimInstance Win32_Process | ForEach-Object { if (\$_.CreationDate) { "\$(\$_.ProcessId) \$(\$_.ParentProcessId) \$(\$_.CreationDate.ToFileTimeUtc())" } }',
          ])
        : await prozessAusfuehren(
            'ps',
            ['-axo', 'pid=,ppid=,lstart='],
            dazu: {'LC_ALL': 'C'},
          );
    if (r.exitCode != 0) return null;
    final tabelle = <int, ({int eltern, String? start})>{};
    final boot = Platform.isLinux
        ? await File('/proc/sys/kernel/random/boot_id').readAsString()
        : '';
    for (final z in '${r.stdout}'.split('\n')) {
      final m = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.+?)\s*$').firstMatch(z);
      if (m == null) continue;
      final pid = int.parse(m.group(1)!);
      String? start = m.group(3);
      if (Platform.isLinux) {
        try {
          final stat = await File('/proc/$pid/stat').readAsString();
          final felder = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
          start = felder.length > 19 ? '${boot.trim()}:${felder[19]}' : null;
        } on FileSystemException {
          start = null;
        }
      }
      tabelle[pid] = (eltern: int.parse(m.group(2)!), start: start);
    }
    return tabelle.isEmpty ? null : tabelle;
  } on ProcessException {
    return null;
  } on FileSystemException {
    return null;
  }
}

Future<Map<int, String>?> _pluginProzessFamilie(int pid) async {
  final tabelle = await _pluginProzessTabelle();
  if (tabelle == null) return null;
  final familie = {pid};
  var mehr = true;
  while (mehr) {
    mehr = false;
    for (final e in tabelle.entries) {
      if (familie.contains(e.value.eltern) && familie.add(e.key)) mehr = true;
    }
  }
  return {for (final p in familie) p: tabelle[p]?.start ?? 'unbekannt'};
}

Future<bool> _pluginFamilieBeendet(Map<int, String> prozesse) async {
  if (prozesse.isEmpty) return true;
  final tabelle = await _pluginProzessTabelle();
  if (tabelle == null) return false;
  for (final e in prozesse.entries) {
    final jetzt = tabelle[e.key];
    if (jetzt == null) continue;
    if (e.value == 'unbekannt' ||
        jetzt.start == null ||
        jetzt.start == e.value) {
      return false;
    }
  }
  return true;
}
