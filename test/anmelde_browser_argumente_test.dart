// Der Anmelde-Browser (E41, E18/E28): Wahl des Programms und Zusatzschalter
// gibt es nur im Testbetrieb, und ein Port für die Fernsteuerung nie.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/anmelde_browser_gesteuert.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';

void main() {
  GesteuerterAnmeldeStarter bauen({BrowserWahl? wahl, List<String> zusatz = const []}) =>
      GesteuerterAnmeldeStarter(
        arbeitsordner: '/nirgends',
        protokoll: Protokoll(),
        browserWahl: wahl,
        zusatzArgumente: zusatz,
      );

  tearDown(() => testbetriebFuerTestsSetzen(true));

  test('im Testbetrieb sind Browserwahl und Zusatzschalter möglich', () {
    expect(() => bauen(wahl: BrowserWahl(BrowserArt.chrome, '/x/chrome'), zusatz: const ['--no-sandbox']), returnsNormally);
  });

  test('außerhalb des Testbetriebs werfen Browserwahl und Zusatzschalter', () {
    testbetriebFuerTestsSetzen(false);
    expect(() => bauen(wahl: BrowserWahl(BrowserArt.chrome, '/x/chrome')), throwsStateError);
    expect(() => bauen(zusatz: const ['--no-sandbox']), throwsStateError);
    expect(() => bauen(), returnsNormally);
  });

  test('ein Port für die Fernsteuerung wird immer abgewiesen, auch im Testbetrieb', () {
    for (final a in ['--remote-debugging-port=9222', '--remote-debugging-port', '--remote-debugging-address=0.0.0.0']) {
      expect(() => bauen(zusatz: [a]), throwsStateError, reason: a);
      testbetriebFuerTestsSetzen(false);
      expect(() => bauen(zusatz: [a]), throwsStateError, reason: '$a ohne Testbetrieb');
      testbetriebFuerTestsSetzen(true);
    }
  });
}
