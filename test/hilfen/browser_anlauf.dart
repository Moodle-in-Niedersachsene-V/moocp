// Anlauf eines echten Browsers in Tests (#557): Auf ausgelasteten Rechnern
// antwortet er beim Start manchmal nicht rechtzeitig auf die Pipe. Nur dieser
// Fall wird einmal wiederholt. Alles andere (Netzsperre, Abriegeln, Fehler
// nach dem Verbinden, Erwartungen des Tests) geht sofort durch, sonst könnte
// ein neuer Start einen Weg am Abfangen vorbei verdecken.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/cdp_adapter.dart' show BrowserAnlaufFrist;

/// Die Anlaufgrenze der Tests, großzügiger als die der App.
const testAnlaufgrenze = Duration(seconds: 60);

/// Führt [starten] aus und nach einem [BrowserAnlaufFrist] genau einmal
/// erneut; der gescheiterte Start hat seinen Browser dann schon beendet
/// (GesteuerterBrowser.starten). [melden] bekommt Programm, Anlaufzeit und ob
/// wiederholt wurde.
Future<T> mitAnlaufWiederholung<T>(
  String programm,
  Future<T> Function() starten, {
  void Function(String) melden = printOnFailure,
}) async {
  for (var wiederholt = false; ; wiederholt = true) {
    final uhr = Stopwatch()..start();
    try {
      return await starten();
    } on BrowserAnlaufFrist catch (x) {
      melden(
        'Anlauf von $programm nach ${uhr.elapsedMilliseconds} ms ohne Antwort, '
        '${wiederholt ? 'auch nach der Wiederholung: $x' : 'ein neuer Start folgt.'}',
      );
      if (wiederholt) rethrow;
    }
  }
}
