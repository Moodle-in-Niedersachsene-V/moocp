import 'package:window_manager/window_manager.dart';

/// Das Fenster der App. Null, wo es keines gibt oder der Zugriff scheitert;
/// die Aufrufer lassen das Fenster dann, wie es ist.
///
/// Die App hat genau ein Fenster; es wird einmal ermittelt und behalten, beim
/// Aufbau der Oberfläche, solange die App vorn ist. Jedes Mal neu zu fragen
/// geht nicht: `WindowManager.getCurrent()` liefert das gerade aktive Fenster,
/// also nichts, sobald die App im Hintergrund liegt -- genau dann, wenn ein
/// Dialog sie nach vorn holen soll. `getAll()` taugt auch nicht: Es zählt die
/// sichtbaren Fenster aller Programme auf, nicht nur die eigenen.
Window? appFenster() {
  final bekannt = hauptFenster;
  if (bekannt != null) return bekannt;
  try {
    return hauptFenster = WindowManager.instance.getCurrent();
  } catch (_) {
    return null;
  }
}

Window? hauptFenster;


