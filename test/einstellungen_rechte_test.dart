// Die Rechte der Einstellungsdatei (0600, Ordner 0700, E6): Gelingt das Setzen
// nicht, steht es im Protokoll, statt still zu bleiben.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plattform/datei_rechte.dart';
import 'package:path/path.dart' as p;

/// Ein Dateisystem, das keine Rechte ändern lässt (etwa eine fremde Einbindung).
class _KeinChmod implements DateiRechte {
  final versucht = <String>[];

  @override
  DateiEintrag? eintrag(String pfad) => null;

  @override
  void chmod(String pfad, int modus) {
    versucht.add(pfad);
    throw const FileSystemException('Operation not permitted');
  }
}

void main() {
  late Directory wurzel;
  setUp(() => wurzel = Directory.systemTemp.createTempSync('moocp_rechte_'));
  tearDown(() {
    Einstellungen.rechteMelder = null;
    wurzel.deleteSync(recursive: true);
  });

  test('dateiRechteSetzen: Datei und Ordner melden je ihren Fehler, an den Melder', () {
    final datei = File(p.join(wurzel.path, 'e.json'))..writeAsStringSync('{}');
    final gemeldet = <String>[];
    Einstellungen.rechteMelder = gemeldet.add;
    final r = Einstellungen.dateiRechteSetzen(datei, rechte: _KeinChmod());
    expect(r, hasLength(2));
    expect(gemeldet, r);
    expect(gemeldet[1], contains('Ordner'));
  }, skip: Platform.isWindows);

}
