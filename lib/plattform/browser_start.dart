// Wie ein Browser der App gestartet wird und wie die App mit ihm spricht: über
// eine Pipe, die nur der Browser und die App kennen (--remote-debugging-pipe),
// nie über einen Port. Ein Port auf 127.0.0.1 erreicht jedes Konto des
// Rechners; eine Pipe gehört den beiden Prozessen, die sie erben (E18, E28).
//
// Der gesteuerte Browser (lib/moodle/gesteuerter_browser.dart) kennt nur diese
// Schnittstelle; die Umsetzungen stehen in browser_unix.dart (Linux, Mac) und
// browser_windows.dart. Tests setzen einen nachgebauten Browser ein.

import 'dart:async';
import 'dart:io';

/// Ein gestarteter Browser mit seinem Kanal: [eingang] liefert, was der
/// Browser schreibt (fd 4), [senden] gibt ihm Bytes (fd 3).
abstract interface class BrowserProzess {
  int get pid;

  /// Bytes des Browsers; endet, wenn der Browser den Kanal schließt.
  Stream<List<int>> get eingang;

  /// Bytes an den Browser. Wirft nie; ist der Kanal zu, gehen sie verloren
  /// (die Antwort scheitert dann an der beendeten Verbindung).
  void senden(List<int> bytes);

  /// Erfüllt sich mit dem Ende des gestarteten Prozesses. Edge startet sich
  /// bisweilen neu und läuft in einem anderen weiter; das Ende heißt dann
  /// nicht, dass der Browser weg ist (gesteuerter_browser.dart, schliessen).
  Future<int> get beendet;

  /// Beendet den gestarteten Prozess hart, unter Windows samt seinen Kindern,
  /// und schließt den Kanal.
  Future<void> beenden();
}

/// Startet den Browser mit seiner Pipe.
abstract interface class BrowserStarter {
  /// Legt das Wegwerf-Profil des Browsers in [arbeitsordner] an. Unter Linux
  /// und auf dem Mac privat (Rechte 700, dem aktuellen Benutzer gehörig, keine
  /// Verknüpfung): Dort liegt auch die Pipe.
  Future<Directory> profilAnlegen(String arbeitsordner);

  /// Startet [programm] mit [argumente] (den Pipe-Schalter setzt die
  /// Umsetzung nicht, er steht schon in [argumente], browser_art.dart) und dem Profil [profil]
  /// aus [profilAnlegen]. Scheitert mit [BrowserStartFehler], wenn der
  /// Browser nicht startet oder den Kanal nicht öffnet.
  Future<BrowserProzess> starten(
    String programm,
    List<String> argumente,
    Directory profil,
  );
}

/// Der Browser ließ sich nicht starten oder bekam seinen Kanal nicht.
class BrowserStartFehler implements Exception {
  BrowserStartFehler(this.meldung);
  final String meldung;
  @override
  String toString() => meldung;
}

/// Führt [aufbau] aus; scheitert es, läuft [aufraeumen] (beendet, was schon
/// läuft, und schließt Handles), und der Fehler geht weiter. Für den Aufbau
/// nach dem Start des Browsers: Ohne das bliebe er ohne Besitzer zurück.
Future<T> beiFehlerAufraeumen<T>(
  Future<T> Function() aufbau,
  FutureOr<void> Function() aufraeumen,
) async {
  try {
    return await aufbau();
  } catch (_) {
    try {
      await aufraeumen();
    } catch (_) {
      // Der ursprüngliche Fehler zählt, nicht der des Aufräumens.
    }
    rethrow;
  }
}
