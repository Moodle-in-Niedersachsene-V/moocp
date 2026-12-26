part of 'laufende_plugins.dart';

// Nur Prozessnummern und Elternbeziehungen lesen, nie Befehlszeilen oder
// Umgebungen. Bereits bekannte Kinder verhindern den Versionswechsel auch
// dann, wenn ihr Elternprozess inzwischen beendet ist.
Future<Map<int, int>?> _pluginProzessTabelle() async {
  try {
    final r = Platform.isWindows
        ? await prozessAusfuehren('powershell', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            'Get-CimInstance Win32_Process | ForEach-Object { "\$(\$_.ProcessId) \$(\$_.ParentProcessId)" }',
          ])
        : await prozessAusfuehren('ps', ['-axo', 'pid=,ppid=']);
    if (r.exitCode != 0) return null;
    final tabelle = <int, int>{};
    for (final z in '${r.stdout}'.split('\n')) {
      final m = RegExp(r'^\s*(\d+)\s+(\d+)\s*$').firstMatch(z);
      if (m != null) tabelle[int.parse(m.group(1)!)] = int.parse(m.group(2)!);
    }
    return tabelle.isEmpty ? null : tabelle;
  } on ProcessException {
    return null;
  }
}

Future<Set<int>?> _pluginProzessFamilie(int pid) async {
  final tabelle = await _pluginProzessTabelle();
  if (tabelle == null) return null;
  final familie = {pid};
  var mehr = true;
  while (mehr) {
    mehr = false;
    for (final e in tabelle.entries) {
      if (familie.contains(e.value) && familie.add(e.key)) mehr = true;
    }
  }
  return familie;
}
