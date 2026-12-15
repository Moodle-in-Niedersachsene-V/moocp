// Die Prüfsumme eines Plugin-Ordners (E35, E42): SHA-256 über jede Datei und
// jede gültige Verknüpfung darin.
//
// Eine Zustimmung gilt für genau den Stand, über den entschieden wurde. Eine
// Prüfsumme nur über das Programm ließe eine ausgetauschte Skill-Datei durch,
// eine nur über die Beschreibungsdatei ein ausgetauschtes Programm; deshalb
// zählt jede Datei mit ihrem Pfad (eine Umbenennung ändert die Summe) und jede
// Verknüpfung mit ihrem normalisierten relativen Ziel.
//
// Ein Plugin schreibt nichts in seinen Ordner (dafür gibt es den
// Arbeitsordner bzw. Datenordner): Sonst änderte es seine eigene Prüfsumme und
// fragte bei jedem Start neu.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../plattform/plattform.dart';
import '../plattform/verknuepfung_windows.dart';
import 'beschreibung.dart' show PluginFehler;

/// Höchstzahl an Verknüpfungssprüngen in einer Kette (wie POSIX SYMLOOP_MAX).
const _maxVerknuepfungsspruenge = 40;

/// Eine Verknüpfung im Plugin-Ordner verstößt gegen die Regeln (E42, #437):
/// Ziel außerhalb des Ordners, absolutes Ziel unter macOS/Linux, gebrochenes
/// Ziel, Zyklus oder symbolischer Link unter Windows.
class PluginVerknuepfungsFehler extends PluginFehler {
  const PluginVerknuepfungsFehler(super.grund);
}

/// Plattformabhängige Prüfung der Verknüpfungsart; austauschbar für Tests.
class VerknuepfungsUmgebung {
  const VerknuepfungsUmgebung({
    required this.istWindows,
    required this.art,
  });

  final bool istWindows;
  final VerknuepfungsArt Function(String pfad) art;

  static final aktuell = VerknuepfungsUmgebung(
    istWindows: Platform.isWindows,
    art: verknuepfungsArt,
  );
}

/// Die Prüfsumme über alle Dateien und Verknüpfungen in [ordner], als 64
/// Hexziffern. Berechnet wird sie bei der Zustimmung und vor jedem Start neu.
///
/// Je Datei ein Digest, je Verknüpfung ein Digest über das normalisierte
/// relative Ziel (getrennt markiert mit `\u0000link\u0000`), nach Pfad (immer
/// mit „/“) sortiert: So lassen sich Pfad, Dateiinhalt und Verknüpfungsziel
/// nicht gegeneinander verschieben, und die Dateien müssen nicht im Speicher
/// stehen.
///
/// Erlaubt sind Verknüpfungen mit Ziel innerhalb von [ordner]:
/// - macOS/Linux: relative symbolische Links (auch Ketten und Ordner-Links).
/// - Windows: NTFS-Junctions auf Ordner; symbolische Links werden abgelehnt.
///
/// Verknüpfungen nach außen, gebrochene Verknüpfungen, Zyklen, absolute Ziele
/// unter macOS/Linux und symbolische Links unter Windows werfen
/// [PluginVerknuepfungsFehler].
Future<String> pluginPruefsumme(Directory ordner, {VerknuepfungsUmgebung? umgebung}) async {
  final env = umgebung ?? VerknuepfungsUmgebung.aktuell;
  final wurzelReal = await ordner.resolveSymbolicLinks();
  final dateien = <String, File>{};
  final verknuepfungen = <String, String>{};

  await for (final e in ordner.list(recursive: true, followLinks: false)) {
    final relPfad = p.posix.joinAll(p.split(p.relative(e.path, from: ordner.path)));
    if (e is Link) {
      verknuepfungen[relPfad] = await _verknuepfungPruefen(
        wurzelReal: wurzelReal,
        relLinkPfad: relPfad,
        link: e,
        env: env,
      );
    } else if (e is File) {
      dateien[relPfad] = e;
    }
  }

  // Nach Code-Einheiten sortiert, unabhängig von Sprache und Rechner.
  final pfade = <String>[...dateien.keys, ...verknuepfungen.keys]..sort();
  final gesamt = StringBuffer();
  for (final pfad in pfade) {
    final datei = dateien[pfad];
    if (datei != null) {
      final digest = await sha256.bind(datei.openRead()).first;
      gesamt
        ..write(pfad)
        ..write('\u0000')
        ..write(digest)
        ..write('\n');
    } else {
      final zielDigest = sha256.convert(utf8.encode(verknuepfungen[pfad]!));
      gesamt
        ..write(pfad)
        ..write('\u0000link\u0000')
        ..write(zielDigest)
        ..write('\n');
    }
  }
  return sha256.convert(utf8.encode(gesamt.toString())).toString();
}

Future<String> _verknuepfungPruefen({
  required String wurzelReal,
  required String relLinkPfad,
  required Link link,
  required VerknuepfungsUmgebung env,
}) async {
  _plattformArtPruefen(link.path, env);

  final direktRoh = await _linkZielLesen(link);
  final direktesZielRel = _direktesZielRelativ(
    wurzelReal: wurzelReal,
    relLinkPfad: relLinkPfad,
    rohZiel: direktRoh,
    istWindows: env.istWindows,
  );

  // Kette vollständig auflösen: kein Schritt nach außen, kein Zyklus, Ziel muss
  // existieren (und unter Windows ein Ordner sein).
  final besucht = <String>{relLinkPfad};
  var aktuellRel = direktesZielRel;
  var spruenge = 0;

  while (true) {
    if (aktuellRel == '.') {
      throw const PluginVerknuepfungsFehler(
        'Eine Verknüpfung im Plugin-Ordner zeigt auf einen übergeordneten Ordner (Zyklus).',
      );
    }
    final segmente = [
      for (final s in aktuellRel.split('/'))
        if (s.isNotEmpty && s != '.') s,
    ];
    if (segmente.isEmpty) {
      throw const PluginVerknuepfungsFehler(
        'Eine Verknüpfung im Plugin-Ordner zeigt auf einen übergeordneten Ordner (Zyklus).',
      );
    }

    final aufgeloest = <String>[];
    var neuStarten = false;
    for (var i = 0; i < segmente.length; i++) {
      aufgeloest.add(segmente[i]);
      final teilRel = aufgeloest.join('/');
      final teilVoll = p.joinAll([wurzelReal, ...aufgeloest]);
      final typ = FileSystemEntity.typeSync(teilVoll, followLinks: false);
      if (typ == FileSystemEntityType.notFound) {
        throw const PluginVerknuepfungsFehler(
          'Das Ziel einer Verknüpfung im Plugin-Ordner fehlt (gebrochene Verknüpfung).',
        );
      }
      if (typ == FileSystemEntityType.link) {
        _plattformArtPruefen(teilVoll, env);
        spruenge++;
        if (spruenge > _maxVerknuepfungsspruenge || !besucht.add(teilRel)) {
          throw const PluginVerknuepfungsFehler('Verknüpfungen im Plugin-Ordner bilden einen Zyklus.');
        }
        final zwischenRoh = await _linkZielLesen(Link(teilVoll));
        final zwischenRel = _direktesZielRelativ(
          wurzelReal: wurzelReal,
          relLinkPfad: teilRel,
          rohZiel: zwischenRoh,
          istWindows: env.istWindows,
        );
        final rest = segmente.sublist(i + 1);
        final kombiniert = rest.isEmpty
            ? zwischenRel
            : p.posix.normalize(zwischenRel == '.' ? rest.join('/') : '$zwischenRel/${rest.join('/')}');
        if (kombiniert == '..' || kombiniert.startsWith('../') || kombiniert.startsWith('/')) {
          throw const PluginVerknuepfungsFehler('Eine Verknüpfung im Plugin-Ordner zeigt aus dem Ordner hinaus.');
        }
        aktuellRel = kombiniert;
        neuStarten = true;
        break;
      }
    }

    if (!neuStarten) {
      final endRel = aufgeloest.join('/');
      final endVoll = p.joinAll([wurzelReal, ...aufgeloest]);
      final endTyp = FileSystemEntity.typeSync(endVoll, followLinks: false);
      if (endTyp == FileSystemEntityType.notFound) {
        throw const PluginVerknuepfungsFehler(
          'Das Ziel einer Verknüpfung im Plugin-Ordner fehlt (gebrochene Verknüpfung).',
        );
      }
      if (env.istWindows && endTyp != FileSystemEntityType.directory) {
        throw const PluginVerknuepfungsFehler(
          'Eine Junction unter Windows muss auf einen Ordner im Plugin-Ordner zeigen.',
        );
      }
      if (endTyp == FileSystemEntityType.directory) {
        final linkElternRel = p.posix.dirname(relLinkPfad);
        if (linkElternRel != '.' && (endRel == linkElternRel || linkElternRel.startsWith('$endRel/'))) {
          throw const PluginVerknuepfungsFehler(
            'Eine Verknüpfung im Plugin-Ordner zeigt auf einen übergeordneten Ordner (Zyklus).',
          );
        }
      }
      return direktesZielRel;
    }
  }
}

void _plattformArtPruefen(String pfad, VerknuepfungsUmgebung env) {
  if (!env.istWindows) return;
  switch (env.art(pfad)) {
    case VerknuepfungsArt.junction:
      return;
    case VerknuepfungsArt.symlink:
      throw const PluginVerknuepfungsFehler(
        'Der Plugin-Ordner enthält einen symbolischen Link; unter Windows sind nur Verknüpfungen auf Ordner (Junctions) erlaubt.',
      );
    case VerknuepfungsArt.unbekannt:
      throw const PluginVerknuepfungsFehler('Der Plugin-Ordner enthält eine nicht unterstützte Verknüpfung.');
  }
}

Future<String> _linkZielLesen(Link link) async {
  try {
    return await link.target();
  } on FileSystemException {
    throw const PluginVerknuepfungsFehler('Eine Verknüpfung im Plugin-Ordner lässt sich nicht lesen.');
  }
}

String _direktesZielRelativ({
  required String wurzelReal,
  required String relLinkPfad,
  required String rohZiel,
  required bool istWindows,
}) {
  if (istWindows) {
    final rel = windowsJunctionZielRelativ(wurzelReal, rohZiel);
    if (rel == null) {
      throw const PluginVerknuepfungsFehler(
        'Eine Verknüpfung im Plugin-Ordner zeigt aus dem Ordner hinaus oder hat ein ungültiges Ziel.',
      );
    }
    return rel;
  }
  if (rohZiel.isEmpty) {
    throw const PluginVerknuepfungsFehler('Eine Verknüpfung im Plugin-Ordner hat ein leeres Ziel.');
  }
  if (p.isAbsolute(rohZiel) || rohZiel.startsWith('/')) {
    throw const PluginVerknuepfungsFehler(
      'Eine Verknüpfung im Plugin-Ordner hat ein absolutes Ziel; erlaubt sind nur relative Ziele innerhalb des Ordners.',
    );
  }
  final elternRel = p.posix.dirname(relLinkPfad);
  final norm = p.posix.normalize(elternRel == '.' ? rohZiel : '$elternRel/$rohZiel');
  if (norm == '..' || norm.startsWith('../') || norm.startsWith('/')) {
    throw const PluginVerknuepfungsFehler('Eine Verknüpfung im Plugin-Ordner zeigt aus dem Ordner hinaus.');
  }
  return norm;
}
