// Höchstens 1000 Zeilen je Quelldatei in lib/ (docs/agents/code.md).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Bestand über der Grenze; die Liste schrumpft, sie wächst nicht.
const _bestand = {
  'lib/moodle/moodle_zugang.dart',
  'lib/profil_sitzungen.dart',
  'lib/plugin/laufende_plugins.dart',
  'lib/moodle/fortschrittsliste.dart',
  'lib/plugin/app_adresse.dart',
  'lib/moodle/formular.dart',
};

/// Skriptvorlage mit eingebettetem Text, dauerhaft ausgenommen.
const _ausgenommen = {'lib/moodle/submission_block_script.dart'};

int _zeilen(File f) => f.readAsLinesSync().length;

void main() {
  final dateien = [
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart')) f,
  ];

  test('keine neue Datei in lib/ ist länger als 1000 Zeilen', () {
    final zuLang = [
      for (final f in dateien)
        if (_zeilen(f) > 1000 && !_bestand.contains(f.path) && !_ausgenommen.contains(f.path)) '${f.path} (${_zeilen(f)})',
    ];
    expect(zuLang, isEmpty, reason: 'Nach Aufgaben teilen (docs/agents/code.md)');
  });

  test('die Bestandsliste enthält nur Dateien, die noch über der Grenze liegen', () {
    final erledigt = [
      for (final pfad in _bestand)
        if (!File(pfad).existsSync() || _zeilen(File(pfad)) <= 1000) pfad,
    ];
    expect(erledigt, isEmpty, reason: 'Aus _bestand streichen');
  });
}
