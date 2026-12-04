// Welche Cookies der Anmelde-Browser der App gibt (E41): nur die, die der
// Browser an den Rechner der Instanz sendet, nie die eines Anbieters.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/browser_adapter.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';

void main() {
  BrowserCookie cookie(String name, String domain) => (name: name, wert: 'w-$name', domain: domain);

  test(
    'Cookie des Rechners, Cookie der Elternzone, Cookie eines anderen Rechners',
    () {
      final r = cookiesFuerRechner([
        cookie('hostonly', 'moodle.schule.example'),
        cookie('eltern', '.schule.example'),
        cookie('punkt', '.moodle.schule.example'),
        cookie('anbieter', 'idp.schule.example'),
        cookie('anbieterPunkt', '.idp.schule.example'),
        cookie('aehnlich', 'xmoodle.schule.example'),
        cookie('kind', 'sub.moodle.schule.example'),
      ], 'moodle.schule.example');
      expect(r.keys, unorderedEquals(['hostonly', 'eltern', 'punkt']));
      expect(r['hostonly'], 'w-hostonly');
    },
  );

  test(
    'Schreibweise des Rechners ist egal; ohne Treffer bleibt die Liste leer',
    () {
      expect(
        cookiesFuerRechner([
          cookie('a', 'MOODLE.schule.example'),
        ], 'moodle.Schule.example').keys,
        ['a'],
      );
      expect(
        cookiesFuerRechner([cookie('a', 'localhost')], '127.0.0.1'),
        isEmpty,
      );
    },
  );
}
