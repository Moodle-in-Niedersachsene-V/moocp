// Vorbereitete Archive bleiben außerhalb der installierten Plugins erhalten.
// Die Metadaten werden zuletzt veröffentlicht; unvollständige Kopien gelten
// nicht als Auftrag. Vor dem Einsetzen wird das Archiv erneut regulär geprüft.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'archiv.dart';
import 'beschreibung.dart';

class VorbereitetePluginInstallation {
  const VorbereitetePluginInstallation({
    required this.archiv,
    required this.ziel,
    required this.geprueft,
    this.vorher,
    this.herkunft,
    this.system,
    this.arch,
    this.automatisch = false,
    this.prozesse = const {},
  });
  final File archiv;
  final String ziel;
  final bool geprueft;
  final String? vorher;
  final String? herkunft;
  final String? system;
  final String? arch;
  final bool automatisch;
  final Map<int, String> prozesse;
}

class PluginInstallationsablage {
  PluginInstallationsablage(this.ordner);
  final Directory ordner;

  Future<VorbereitetePluginInstallation> vormerken(
    File quelle, {
    required String ziel,
    required bool geprueft,
    String? vorher,
    String? herkunft,
    String? system,
    String? arch,
    bool automatisch = false,
    Map<int, String> prozesse = const {},
  }) async {
    final erwartet = await archivPruefsummePruefen(quelle);
    final name = p.basename(quelle.path);
    if (PluginArchivName.ausDateiname(name) == null || !_zielGueltig(ziel)) {
      throw const PluginFehler(
        'Ungültiger Installationsauftrag für ein Plugin.',
      );
    }
    if (FileSystemEntity.typeSync(ordner.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const PluginFehler(
        'Die Ablage für vorbereitete Plugins darf keine Verknüpfung sein.',
      );
    }
    await ordner.create(recursive: true);
    final zwischen = await ordner.createTemp('auftrag-');
    try {
      final archiv = await quelle.copy(p.join(zwischen.path, name));
      final summe = (await sha256.bind(archiv.openRead()).first).toString();
      if (summe != erwartet) {
        throw const PluginFehler(
          'Das Plugin-Archiv wurde beim Vorbereiten verändert.',
        );
      }
      await File('${archiv.path}.sha256')
          .writeAsString('$summe  $name\n', flush: true);
      await File(p.join(zwischen.path, 'auftrag.tmp')).writeAsString(
        jsonEncode({
          'archiv': name,
          'ziel': ziel,
          'geprueft': geprueft,
          'vorher': vorher,
          'herkunft': herkunft,
          'system': system,
          'arch': arch,
          'automatisch': automatisch,
          'prozesse': {for (final e in prozesse.entries) '${e.key}': e.value},
        }),
        flush: true,
      );
      await File(p.join(zwischen.path, 'auftrag.tmp'))
          .rename(p.join(zwischen.path, 'auftrag.json'));
      return VorbereitetePluginInstallation(
        archiv: archiv,
        ziel: ziel,
        geprueft: geprueft,
        vorher: vorher,
        herkunft: herkunft,
        system: system,
        arch: arch,
        automatisch: automatisch,
        prozesse: Map.unmodifiable(prozesse),
      );
    } catch (_) {
      await zwischen.delete(recursive: true);
      rethrow;
    }
  }

  Future<List<VorbereitetePluginInstallation>> lesen({
    void Function(String)? beiFehler,
  }) async {
    if (!ordner.existsSync()) return const [];
    if (FileSystemEntity.typeSync(ordner.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const PluginFehler(
        'Die Ablage für vorbereitete Plugins ist kein regulärer Ordner.',
      );
    }
    final ergebnis = <VorbereitetePluginInstallation>[];
    await for (final d in ordner.list(followLinks: false)) {
      if (d is! Directory) continue;
      final datei = File(p.join(d.path, 'auftrag.json'));
      if (!datei.existsSync()) continue;
      try {
        final j = jsonDecode(await datei.readAsString());
        if (j is! Map ||
            j['archiv'] is! String ||
            j['ziel'] is! String ||
            PluginArchivName.ausDateiname(j['archiv'] as String) == null ||
            !_zielGueltig(j['ziel'] as String) ||
            j['geprueft'] is! bool ||
            j['automatisch'] is! bool ||
            (j['prozessIds'] != null &&
                (j['prozessIds'] is! List ||
                    (j['prozessIds'] as List).any(
                      (x) => x is! int || x <= 0,
                    ))) ||
            (j['prozesse'] != null &&
                (j['prozesse'] is! Map ||
                    (j['prozesse'] as Map).entries.any(
                      (e) =>
                          int.tryParse('${e.key}') == null ||
                          int.parse('${e.key}') <= 0 ||
                          e.value is! String ||
                          (e.value as String).isEmpty,
                    ))) ||
            [
              'vorher',
              'herkunft',
              'system',
              'arch',
            ].any((k) => j[k] != null && j[k] is! String)) {
          throw const PluginFehler(
            'Ein vorbereiteter Installationsauftrag ist beschädigt.',
          );
        }
        ergebnis.add(
          VorbereitetePluginInstallation(
            archiv: File(p.join(d.path, j['archiv'] as String)),
            ziel: j['ziel'] as String,
            geprueft: j['geprueft'] as bool,
            vorher: j['vorher'] as String?,
            herkunft: j['herkunft'] as String?,
            system: j['system'] as String?,
            arch: j['arch'] as String?,
            automatisch: j['automatisch'] as bool,
            prozesse: j['prozesse'] is Map
                ? {
                    for (final e in (j['prozesse'] as Map).entries)
                      int.parse('${e.key}'): e.value as String,
                  }
                : {
                    for (final id in j['prozessIds'] as List? ?? const [])
                      if (id is int && id > 0) id: 'unbekannt',
                  },
          ),
        );
      } on FormatException catch (x) {
        beiFehler?.call(
          'Ein vorbereiteter Installationsauftrag ist beschädigt (${x.runtimeType}).',
        );
      } on PluginFehler catch (x) {
        beiFehler?.call(x.grund);
      } on FileSystemException catch (x) {
        beiFehler?.call(
          'Ein vorbereiteter Installationsauftrag ist nicht lesbar (${x.runtimeType}).',
        );
      }
    }
    return ergebnis;
  }

  Future<void> entfernen(VorbereitetePluginInstallation auftrag) async {
    if (await auftrag.archiv.parent.exists()) {
      await auftrag.archiv.parent.delete(recursive: true);
    }
  }

  static bool _zielGueltig(String ziel) =>
      ziel.isNotEmpty &&
      ziel != '.' &&
      ziel != '..' &&
      !ziel.contains('/') &&
      !ziel.contains(r'\') &&
      !ziel.contains(':') &&
      !ziel.contains('\u0000');
}
