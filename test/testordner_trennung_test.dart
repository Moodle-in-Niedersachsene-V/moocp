// Die gemeinsame Testkonfiguration (flutter_test_config.dart) lenkt alle Orte,
// die die App aus dem System ableitet, in einen Temp-Ordner. Diese Tests
// scheitern, wenn jemand die Trennung aufhebt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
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

  test('Einstellungen speichern schreibt nicht in den echten Ort', () async {
    final e = await Einstellungen.laden();
    await e.speichern();
    expect(einstellungenDatei.existsSync(), isTrue);
    final echt =
        Platform.environment['XDG_CONFIG_HOME'] ??
        p.join(Platform.environment['HOME'] ?? '/nicht', '.config');
    expect(
      p.isWithin(
        p.canonicalize(Directory.systemTemp.path),
        p.canonicalize(einstellungenDatei.path),
      ),
      isTrue,
    );
    expect(einstellungenDatei.path.startsWith(p.join(echt, 'moocp')), isFalse);
  });

  test('ohne Ersatz scheitert der Zugriff auf den echten Ort laut', () {
    final gemerkt = umgebungFuerOrte;
    addTearDown(() => umgebungFuerOrte = gemerkt);
    umgebungFuerOrte = null;
    expect(
      () => einstellungenOrdner,
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'Meldung',
          contains('echten Einstellungsordner'),
        ),
      ),
    );
    expect(() => pluginsOrdner, throwsStateError);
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
