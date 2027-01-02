import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/lernsituation_pruefung.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory wurzel;
  late String entwurf;
  final vorlagen = {
    for (final e in schucuVorlagenDateien.entries)
      e.key: File(p.join(schucuVorlagenOrdner, e.value)).readAsStringSync(),
  };

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('ls-regression-');
    entwurf = p.join(wurzel.path, 'entwurf');
    void kopieren(Directory quelle, String ziel) {
      Directory(ziel).createSync(recursive: true);
      for (final e in quelle.listSync()) {
        final name = p.join(ziel, p.basename(e.path));
        if (e is Directory) kopieren(e, name);
        if (e is File) e.copySync(name);
      }
    }
    kopieren(Directory('skills/bbs-niedersachsen/references/beispiel'), entwurf);
  });
  tearDown(() => wurzel.deleteSync(recursive: true));

  test('Erster Dateibefund folgt der Quelle statt dem reparierten HTML-Baum', () {
    final seite = File(p.join(entwurf, 'ab-01-auftrag/page.html'));
    seite.writeAsStringSync('${seite.readAsStringSync()}\n<a href="@@PLUGINFILE@@/zz-datei.html">Datei öffnen</a>');
    File(p.join(entwurf, 'ab-01-auftrag/dateien/zz-datei.html')).writeAsStringSync(
        '<table><tr><td><script>los()</script></td></tr>'
        '<div onclick="los()">Z</div></table>');
    final e = entwurfPruefen(entwurf, arbeitsordner: wurzel.path, vorlagen: vorlagen, anzeige: 'Entwurf');
    expect(e.code, 1);
    expect(e.ausgabe, contains('Datei zz-datei.html enthält Code (<script>)'));
  });
}
