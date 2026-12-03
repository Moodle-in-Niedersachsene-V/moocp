// Die Werkzeugliste der eingebauten Werkzeuge, wie sie `--werkzeugliste` an die
// Brücke gibt (E21), Zeichen für Zeichen festgehalten: Namen, Beschreibungen,
// Eingabeschemata, Hinweise und Reihenfolge. So zeigt ein Umbau, der nichts an
// den Werkzeugen ändern soll, dass er es nicht tut.
//
// Wer die Liste mit Absicht ändert, schreibt die Datei neu und sieht sich ihren
// Unterschied an:
//   MOOCP_WERKZEUGLISTE_SCHREIBEN=1 flutter test test/werkzeugliste_golden_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';

const _datei = 'test/daten/werkzeugliste.json';

void main() {
  // Wie in der ausgelieferten App, nicht wie sonst in den Tests.
  setUp(() => testbetriebFuerTestsSetzen(false));
  tearDown(() => testbetriebFuerTestsSetzen(true));

  test('die Werkzeugliste der eingebauten Werkzeuge ist unverändert', () async {
    final protokoll = Protokoll();
    final profil = Profil.migriert('');
    final liste = await McpDienst(
      Einstellungen(),
      MoodleZugang(protokoll),
      protokoll,
      Freigaben(protokoll),
      '',
      profil: profil,
    ).werkzeugliste();
    // Eingerückt, damit ein Unterschied lesbar ist; die Reihenfolge aller
    // Schlüssel und Einträge bleibt die der Ausgabe.
    final jetzt = '${const JsonEncoder.withIndent('  ').convert(liste)}\n';

    if (Platform.environment['MOOCP_WERKZEUGLISTE_SCHREIBEN'] == '1') {
      File(_datei).writeAsStringSync(jetzt);
    }

    expect(jetzt, File(_datei).readAsStringSync(), reason: 'Werkzeugliste geändert, siehe Kopf dieser Datei.');
  });
}
