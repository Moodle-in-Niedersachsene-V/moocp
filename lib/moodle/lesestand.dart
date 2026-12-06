// Anzeigeinhalt bleibt von einem bearbeitbaren Formularstand getrennt (E42).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'formular_lesen.dart';
import 'moodle_zugang.dart';

const _lesehinweis = 'Nur-Lese-Stand aus der Anzeige, kein gespeicherter Bearbeitungsquelltext. '
    'Dieser Stand kann nicht zurückgeschrieben werden. Zum Bearbeiten das '
    'Bearbeitungsformular mit einem berechtigten Konto neu lesen.';

/// Inhalt einer geprüften Anzeigequelle, ohne Formular oder Schreibziel.
/// [quelle] benennt die Quelle, nicht ihre ungefilterte Antwort.
class NurLeseStand {
  NurLeseStand({
    required this.ziel,
    required this.quelle,
    required Map<String, String> felder,
    this.name,
    this.modul,
    this.kurs,
    List<String> dateien = const [],
    List<String> hinweise = const [],
  }) : felder = Map.unmodifiable(felder),
       dateien = List.unmodifiable(dateien),
       hinweise = List.unmodifiable(hinweise);

  final Formularziel ziel;
  final String quelle;
  final Map<String, String> felder;
  final String? name;
  final String? modul;
  final int? kurs;
  final List<String> dateien;
  final List<String> hinweise;

  /// Ersetzt einen vorherigen Stand erst nach vollständigem Schreiben.
  Future<String> speichern(String arbeitsordner) => ordnerSperre(
    ordnerSchluessel(ziel, arbeitsordner),
    () => speichernOhneSperre(arbeitsordner),
  );

  /// Nur innerhalb der [ordnerSperre] dieses Ziels verwenden, wenn bereits
  /// das Lesen von Moodle unter derselben Sperre läuft.
  Future<String> speichernOhneSperre(String arbeitsordner) async {
    for (final feld in felder.keys) {
      if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(feld)) {
        throw MoodleFehler('Ungültiger Feldname im Nur-Lese-Stand. Nichts ersetzt.');
      }
    }
    final endgueltig = Directory(ordnerSchluessel(ziel, arbeitsordner));
    final flach = ziel.ordnerName.replaceAll(RegExp(r'[\\/]'), '_');
    final wurzel = await Directory(arbeitsordner).create(recursive: true);
    final stand = await wurzel.createTemp('.lesen-nurlese-$flach-');
    final alt = Directory('${stand.path}-alt');
    var hatAlten = false;
    try {
      final metadaten = {
        'modus': 'nur_lesen',
        'ziel': ziel.toJson(),
        'quelle': quelle,
        if (name != null) 'name': name,
        if (modul != null) 'modul': modul,
        if (kurs != null) 'kurs': kurs,
        if (dateien.isNotEmpty) 'dateien': dateien,
        'gelesen': DateTime.now().toIso8601String(),
        'felder': [
          for (final f in felder.entries)
            {'feld': f.key, 'datei': '${f.key}.html', 'zeichen': f.value.length},
        ],
        'hinweise': hinweise,
      };
      final json = const JsonEncoder.withIndent('  ').convert(metadaten);
      await File(p.join(stand.path, '.nur-lesen.json')).writeAsString(json);
      await File(p.join(stand.path, 'uebersicht.json')).writeAsString(json);
      await File(p.join(stand.path, 'lesehinweis.txt')).writeAsString('$_lesehinweis\n');
      for (final f in felder.entries) {
        await File(p.join(stand.path, '${f.key}.html')).writeAsString(f.value);
      }
      await endgueltig.parent.create(recursive: true);
      hatAlten = await endgueltig.exists();
      if (hatAlten) await endgueltig.rename(alt.path);
      try {
        await stand.rename(endgueltig.path);
      } catch (_) {
        if (hatAlten) await alt.rename(endgueltig.path);
        rethrow;
      }
    } finally {
      if (await stand.exists()) await stand.delete(recursive: true);
    }
    if (hatAlten) {
      try {
        await alt.delete(recursive: true);
      } on FileSystemException {
        // Ein offener Dateihandle darf den neuen vollständigen Stand nicht
        // als gescheitert melden. Der Arbeitsordner wird beim Beenden geleert.
      }
    }
    return [
      _lesehinweis,
      'Gelesen: ${name ?? ziel.bezeichnung}${modul == null ? '' : ' ($modul)'}${kurs == null ? '' : ', Kurs $kurs'}',
      'Quelle: $quelle',
      'Ordner: ${endgueltig.path}',
      for (final f in felder.entries) '${f.key}.html: ${f.value.length} Zeichen',
      if (dateien.isNotEmpty) 'Dateien (${dateien.length}, nicht heruntergeladen): ${dateien.join(', ')}',
      for (final h in hinweise) 'Hinweis: $h',
    ].join('\n');
  }
}
