// Die gemeinsame Testkonfiguration (flutter_test_config.dart) lenkt alle Orte,
// die die App aus dem System ableitet, in einen Temp-Ordner. Diese Tests
// scheitern, wenn jemand die Trennung aufhebt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/plattform/kindprozess.dart';
import 'package:path/path.dart' as p;

void main() {
  test('die Orte der App liegen unter dem Temp-Ordner des Tests', () {
    final temp = p.canonicalize(Directory.systemTemp.path);
    for (final ort in [
      einstellungenOrdner,
      sicherungenOrdner,
      pluginsOrdner,
      pluginDatenOrdner,
      pluginEinstellungenOrdner,
    ]) {
      expect(p.isWithin(temp, p.canonicalize(ort)), isTrue, reason: ort);
    }
  });

  test('Kindprozesse erben die umgeleiteten Orte, nicht den Schlüssel', () {
    final u = kindUmgebung(dazu: const {'ANDERES': 'x'});
    final ersatz = umgebungFuerOrte!;
    for (final name in ['HOME', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_CACHE_HOME', 'APPDATA']) {
      expect(u[name], ersatz[name], reason: name);
    }
    expect(u['ANDERES'], 'x');
    expect(u.containsKey(schluesselVariable), isFalse);
  });
}
