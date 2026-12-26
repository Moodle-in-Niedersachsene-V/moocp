// Plugin-Archive (E42, #438): Namensschema, .sha256-Prüfung und sicheres
// Entpacken in einen Zwischenordner mit anschließender Prüfung, bevor das
// Plugin nach `plugins/` verschoben wird.
//
// Namensschema (E46): `<kurzname>_<system>_<arch>_<version>.moocp` je System
// oder, wenn der Inhalt überall läuft (kein Programm oder ein überall
// lauffähiges), `<kurzname>_<version>.moocp` für alle. Innen ein Zip, daneben `<…>.moocp.sha256`
// (`<64 Hexziffern>  <Dateiname>`). `plugin.json` liegt an der Wurzel des
// Archivs.
//
// Sicherheitsregeln:
// - Keine Einträge außerhalb des Plugin-Ordners (Zip-Slip: `..`, absolute
//   Pfade, Laufwerksbuchstaben, NUL-Bytes).
// - Keine doppelten Einträge (auch nicht bei abweichender Groß-/Kleinschreibung).
// - Kein Schreiben durch symbolische Links beim Entpacken: Vorfahren werden vor
//   jedem Anlegen mit `followLinks: false` geprüft und der Elternordner nach
//   dem Anlegen mit `resolveSymbolicLinksSync` gegen den Staging-Ordner geprüft.
// - Unter macOS/Linux bleiben Ausführungsrechte (ohne SUID/SGID/Sticky) und
//   relative symbolische Links im Ordner erhalten.
// - Unter Windows werden relative Verknüpfungen im Archiv, deren Ziel ein
//   Verzeichnis innerhalb des Plugin-Ordners ist, nach dem Einsetzen als
//   NTFS-Junctions mit absolutem Ziel innerhalb des Plugin-Ordners angelegt
//   (Dart `Link.createSync` legt für Verzeichnisse unter Windows eine Junction
//   an). Verknüpfungen auf Dateien oder außerhalb des Ordners werden unter
//   Windows abgelehnt.
// - Bei jedem Fehler wird der Zwischenordner restlos entfernt; ein bestehendes
//   Plugin bleibt unverändert.
// - Ein vorhandener Ordner wird nur ersetzt, wenn seine `plugin.json` denselben
//   Kurznamen nennt, auch als `kurzname` der Schnittstelle 2 (#634).

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../plattform/datei_rechte.dart';
import '../plattform/verknuepfung_windows.dart';
import 'beschreibung.dart';
import 'plugins.dart';
import 'pruefsumme.dart';
import 'schnittstelle.dart';

/// Erlaubte Werte für `<system>` im Archivnamen.
const Set<String> erlaubteArchivSysteme = {'windows', 'macos', 'linux'};

/// Erlaubte Werte für `<arch>` im Archivnamen.
const Set<String> erlaubteArchivArchitekturen = {'x64', 'arm64'};

/// Höchstgrenze für die gesamte entpackte Größe eines Plugin-Archivs (500 MB),
/// als Schutz gegen ZIP-Bomben.
const int maxArchivEntpacktBytes = 500 * 1024 * 1024;

/// Fehler beim Prüfen oder Entpacken eines Plugin-Archivs.
class PluginArchivFehler extends PluginFehler {
  const PluginArchivFehler(super.grund);
}

/// System und Architektur eines Zielrechners nach dem Archiv-Schema.
class PluginSystemZiel {
  const PluginSystemZiel({required this.system, required this.arch});

  final String system;
  final String arch;

  String get anzeige => '$system/$arch';
}

/// Ermittelt System (`windows`, `macos`, `linux`) und Architektur (`x64`,
/// `arm64`) des laufenden Prozesses; null auf nicht unterstützten Systemen.
PluginSystemZiel? aktuellesPluginSystem({Abi? abi}) => switch (abi ?? Abi.current()) {
      Abi.windowsX64 => const PluginSystemZiel(system: 'windows', arch: 'x64'),
      Abi.windowsArm64 => const PluginSystemZiel(system: 'windows', arch: 'arm64'),
      Abi.macosX64 => const PluginSystemZiel(system: 'macos', arch: 'x64'),
      Abi.macosArm64 => const PluginSystemZiel(system: 'macos', arch: 'arm64'),
      Abi.linuxX64 => const PluginSystemZiel(system: 'linux', arch: 'x64'),
      Abi.linuxArm64 => const PluginSystemZiel(system: 'linux', arch: 'arm64'),
      _ => null,
    };

/// Die Endung der Plugin-Archive.
const pluginArchivEndung = '.moocp';

/// Erzeugt den Dateinamen eines Plugin-Archivs nach dem festen Schema:
/// `<kurzname>_<system>_<arch>_<version>.moocp`.
String pluginArchivName(String kurzname, String system, String arch, String version) =>
    '${kurzname}_${system}_${arch}_$version$pluginArchivEndung';

/// `<kurzname>_<version>.moocp`: ein Archiv für alle Systeme, wenn der Inhalt
/// überall läuft (E46).
String pluginArchivNameAlle(String kurzname, String version) => '${kurzname}_$version$pluginArchivEndung';

// Die Version ohne System beginnt mit einer Ziffer: So ist ein Name mit
// unvollständigem Systemteil (`x_windows_1.0.0`) kein Archiv für alle.
final _archivNameMuster = RegExp(
  r'^([a-z][a-z0-9]{0,11})_(?:(windows|macos|linux)_(x64|arm64)_([A-Za-z0-9._-]{1,30})|([0-9][A-Za-z0-9._-]{0,29}))\.moocp$',
);

/// Zerlegter Dateiname eines Plugin-Archivs nach den beiden Schemata oben.
class PluginArchivName {
  const PluginArchivName({
    required this.kurzname,
    required this.system,
    required this.arch,
    required this.version,
    required this.dateiname,
  });

  final String kurzname;

  /// `windows`, `macos` oder `linux`; null bei einem Archiv für alle Systeme.
  final String? system;

  /// `x64` oder `arm64`; null bei einem Archiv für alle Systeme.
  final String? arch;
  final String version;
  final String dateiname;

  bool get fuerAlleSysteme => system == null;

  /// Zerlegt einen reinen Dateinamen (ohne Pfad). Gibt null zurück, wenn der
  /// Name nicht zum Schema passt.
  static PluginArchivName? ausDateiname(String dateiname) {
    if (dateiname.contains('/') || dateiname.contains(r'\')) return null;
    final m = _archivNameMuster.firstMatch(dateiname);
    if (m == null) return null;
    final version = (m.group(4) ?? m.group(5))!;
    if (version == '.' || version == '..') return null;
    return PluginArchivName(
      kurzname: m.group(1)!,
      system: m.group(2),
      arch: m.group(3),
      version: version,
      dateiname: dateiname,
    );
  }
}

final _sha256ZeileMuster = RegExp(r'^([0-9a-fA-F]{64})  ([^\r\n]+)$');

/// Liest eine `.sha256`-Datei der Form `<64 Hexziffern>  <Dateiname>` und gibt
/// die erwartete Prüfsumme (kleingeschrieben) zurück. Wirft [PluginArchivFehler],
/// wenn Format oder Dateiname nicht passen.
String archivPruefsummeLesen(String inhalt, String erwarteterDateiname) {
  final zeile = inhalt.replaceFirst(RegExp(r'\r?\n$'), '');
  final m = _sha256ZeileMuster.firstMatch(zeile);
  if (m == null) {
    throw const PluginArchivFehler(
      'Die Prüfsummendatei (.sha256) hat nicht das erwartete Format „<64 Hexziffern>  <Dateiname>“.',
    );
  }
  final nameInDatei = m.group(2)!;
  if (nameInDatei != erwarteterDateiname) {
    throw PluginArchivFehler(
      'Die Prüfsummendatei (.sha256) gehört zu „$nameInDatei“, nicht zu „$erwarteterDateiname“.',
    );
  }
  return m.group(1)!.toLowerCase();
}

/// Prüft [archivDatei] gegen die zugehörige `.sha256`-Datei (Standard:
/// `<archivDatei>.sha256` direkt daneben). Wirft [PluginArchivFehler] bei
/// fehlender, ungültiger oder abweichender Prüfsumme.
Future<String> archivPruefsummePruefen(File archivDatei, {File? pruefsummeDatei}) async {
  final shaDatei = pruefsummeDatei ?? File('${archivDatei.path}.sha256');
  if (!shaDatei.existsSync()) {
    throw PluginArchivFehler(
      'Neben dem Archiv fehlt die Prüfsummendatei „${p.basename(shaDatei.path)}“.',
    );
  }
  final String inhalt;
  try {
    inhalt = await shaDatei.readAsString();
  } on FormatException {
    throw const PluginArchivFehler('Die Prüfsummendatei (.sha256) ist kein gültiger Text.');
  } on FileSystemException catch (e) {
    throw PluginArchivFehler('Die Prüfsummendatei (.sha256) lässt sich nicht lesen (${e.runtimeType}).');
  }
  final erwartet = archivPruefsummeLesen(inhalt, p.basename(archivDatei.path));
  final Digest ist;
  try {
    ist = await sha256.bind(archivDatei.openRead()).first;
  } on FileSystemException catch (e) {
    throw PluginArchivFehler('Das Archiv lässt sich nicht lesen (${e.runtimeType}).');
  }
  final aktuell = ist.toString().toLowerCase();
  if (aktuell != erwartet) {
    throw const PluginArchivFehler('Die Prüfsumme (.sha256) des Archivs stimmt nicht.');
  }
  return aktuell;
}

/// Prüft für eine Verknüpfung [relLinkPfad] mit relativem Ziel [rohZiel] unter
/// Windows, dass das aufgelöste Ziel innerhalb von [ordner] liegt, ein
/// Verzeichnis ist und keinen Zyklus (übergeordneter Ordner / Wurzel) bildet.
/// Liefert den normalisierten relativen POSIX-Zielpfad.
String windowsJunctionZielPruefen(Directory ordner, String relLinkPfad, String rohZiel) {
  final normZiel = _symlinkZielVorabPruefen(relLinkPfad, rohZiel);
  if (normZiel == '.' || normZiel.isEmpty) {
    throw const PluginArchivFehler(
      'Eine Verknüpfung im Archiv zeigt auf den Plugin-Ordner selbst (Zyklus).',
    );
  }
  final linkElternRel = p.posix.dirname(relLinkPfad);
  if (linkElternRel != '.' && (normZiel == linkElternRel || linkElternRel.startsWith('$normZiel/'))) {
    throw const PluginArchivFehler(
      'Eine Verknüpfung im Archiv zeigt auf einen übergeordneten Ordner (Zyklus).',
    );
  }
  final zielVoll = p.joinAll([ordner.path, ...normZiel.split('/')]);
  final typ = FileSystemEntity.typeSync(zielVoll, followLinks: false);
  if (typ == FileSystemEntityType.notFound) {
    throw const PluginArchivFehler(
      'Das Ziel einer Verknüpfung im Archiv fehlt (gebrochene Verknüpfung).',
    );
  }
  if (typ != FileSystemEntityType.directory) {
    throw const PluginArchivFehler(
      'Das Archiv enthält eine Verknüpfung auf eine Datei; unter Windows sind nur Verknüpfungen auf Ordner (Junctions) erlaubt.',
    );
  }
  return normZiel;
}

/// Prüft unmittelbar vor einem Dateisystem-Schreibzugriff, dass kein vorhandener
/// Vorfahre von [relPfad] unterhalb von [wurzel] (und nicht [relPfad] selbst)
/// eine Verknüpfung ist. Schützt insbesondere auf Dateisystemen ohne
/// Groß-/Kleinschreibung (macOS/Windows) vor Symlink-Ausbrüchen.
void vorfahrenOhneLinkPruefen(Directory wurzel, String relPfad) {
  final segmente = relPfad.split('/').where((s) => s.isNotEmpty && s != '.').toList();
  var aktuell = wurzel.path;
  for (final s in segmente) {
    aktuell = p.join(aktuell, s);
    final typ = FileSystemEntity.typeSync(aktuell, followLinks: false);
    if (typ == FileSystemEntityType.link) {
      throw PluginArchivFehler(
        'Ein Pfad im Archiv führt über eine vorhandene Verknüpfung („$relPfad“); das ist nicht erlaubt.',
      );
    }
  }
}

/// Räumt liegen gebliebene `alt_*`-Ordner aus früheren Archiv-Installationen
/// im Staging-Ordner neben [pluginsOrdner] auf.
void archivResteAufraeumen(Directory pluginsOrdner) {
  final stagingWurzel = Directory(p.join(pluginsOrdner.parent.path, '.plugin-installation'));
  if (!stagingWurzel.existsSync()) return;
  try {
    for (final e in stagingWurzel.listSync(followLinks: false)) {
      if (e is Directory && p.basename(e.path).startsWith('alt_')) {
        _leiseLoeschen(e);
      }
    }
    _leeresVerzeichnisLoeschen(stagingWurzel);
  } catch (_) {
    // Best-effort Aufräumen.
  }
}

/// Ergebnis einer erfolgreichen Archiv-Installation.
class PluginArchivInstallation {
  const PluginArchivInstallation({
    required this.ordner,
    required this.pfad,
    required this.beschreibung,
    required this.pruefsumme,
    required this.verknuepfungen,
    required this.archivName,
  });

  /// Name des Zielordners unter `plugins/`.
  final String ordner;

  /// Vollständiger Pfad des installierten Plugin-Ordners.
  final String pfad;
  final PluginBeschreibung beschreibung;
  final String pruefsumme;
  final Map<String, String> verknuepfungen;
  final PluginArchivName archivName;
}

class _GepruefterEintrag {
  const _GepruefterEintrag({
    required this.relPfad,
    required this.istVerzeichnis,
    required this.istSymlink,
    required this.modus,
    this.symlinkZiel,
    this.datei,
  });

  final String relPfad;
  final bool istVerzeichnis;
  final bool istSymlink;
  final int modus;
  final String? symlinkZiel;
  final ArchiveFile? datei;
}

/// Prüft und installiert ein Plugin-Archiv nach `<pluginsOrdner>/<ordner>`:
///
/// 1. Archivname nach den Schemata oben und passendes System/Architektur
///    prüfen (ein Archiv für alle Systeme passt überall).
/// 2. `.sha256` daneben (oder [pruefsummeDatei]) prüfen.
/// 3. ZIP dekodieren und alle Einträge vor dem Schreiben prüfen (Zip-Slip,
///    Doppelte, Verknüpfungen, Ausführungsrechte, Größe).
/// 4. In einen Zwischenordner neben `plugins/` entpacken (Ausführungsrechte
///    und unter macOS/Linux relative Symlinks erhalten; Vorfahren- und
///    Realpfad-Prüfung vor jedem Schreiben).
/// 5. `plugin.json` an der Wurzel, Kurzname, Schnittstelle, Programmdatei,
///    Verknüpfungen und Konflikte in `plugins/` prüfen.
/// 6. Erst jetzt [vorEinsetzen] aufrufen (z. B. um ein laufendes Plugin zu
///    beenden) und atomar nach `<pluginsOrdner>/<zielOrdnerName ?? kurzname>`
///    verschieben; unter Windows danach geprüfte Ordner-Verknüpfungen als
///    Junctions anlegen und abschließend prüfen.
///
/// Bei jedem Fehler wird der Zwischenordner entfernt; nichts bleibt liegen.
Future<PluginArchivInstallation> pluginAusArchivInstallieren(
  File archivDatei, {
  required Directory pluginsOrdner,
  File? pruefsummeDatei,
  String? system,
  String? arch,
  String? zielOrdnerName,
  Future<void> Function(String zielOrdnerName)? vorEinsetzen,
  void Function(PluginBeschreibung beschreibung)? pruefen,
  Set<int> angeboten = angeboteneSchnittstellen,
  DateiRechte rechte = const UnixDateiRechte(),
  int maxEntpacktBytes = maxArchivEntpacktBytes,
  void Function(String linkPfad, String zielPfad)? junctionAnlegen,
  VerknuepfungsUmgebung? verknuepfungsUmgebung,
}) async {
  if (!archivDatei.existsSync()) {
    throw const PluginArchivFehler('Die ausgewählte Archivdatei existiert nicht.');
  }
  final dateiname = p.basename(archivDatei.path);
  final archivName = PluginArchivName.ausDateiname(dateiname);
  if (archivName == null) {
    throw PluginArchivFehler(
      'Der Dateiname „$dateiname“ entspricht nicht dem Schema '
      '„<kurzname>_<system>_<arch>_<version>.moocp“ oder, für alle Systeme, „<kurzname>_<version>.moocp“.',
    );
  }

  final zielSystem = system != null && arch != null
      ? PluginSystemZiel(system: system, arch: arch)
      : aktuellesPluginSystem();
  if (zielSystem == null) {
    throw const PluginArchivFehler('Dieses System oder diese Architektur wird für Plugin-Archive nicht unterstützt.');
  }
  if (!archivName.fuerAlleSysteme && (archivName.system != zielSystem.system || archivName.arch != zielSystem.arch)) {
    throw PluginArchivFehler(
      'Das Archiv ist für ${archivName.system}/${archivName.arch}, '
      'dieses System ist jedoch ${zielSystem.anzeige}.',
    );
  }

  await archivPruefsummePruefen(archivDatei, pruefsummeDatei: pruefsummeDatei);

  final List<int> zipBytes;
  try {
    zipBytes = await archivDatei.readAsBytes();
  } on FileSystemException catch (e) {
    throw PluginArchivFehler('Das Archiv lässt sich nicht lesen (${e.runtimeType}).');
  }

  final decoder = ZipDecoder();
  final Archive archiv;
  try {
    archiv = decoder.decodeBytes(zipBytes, verify: true, throwOnError: true);
  } catch (e) {
    throw PluginArchivFehler('Das Archiv ist beschädigt oder kein gültiges ZIP-Archiv (${e.runtimeType}).');
  }

  final zielIstWindows = zielSystem.system == 'windows';
  final eintraege = _eintraegePruefen(
    archiv,
    decoder,
    maxEntpacktBytes: maxEntpacktBytes,
  );
  if (eintraege.isEmpty) {
    throw const PluginArchivFehler('Das Archiv ist leer.');
  }

  // Liegen gebliebene Sicherungsordner früherer Installationen aufräumen.
  archivResteAufraeumen(pluginsOrdner);

  // Zwischenordner im Elternordner von `plugins/` anlegen: gleiches Dateisystem
  // für atomares Verschieben, und bei einem Absturz bleibt nichts in `plugins/`.
  final stagingWurzel = Directory(p.join(pluginsOrdner.parent.path, '.plugin-installation'));
  final zufall = _zufallsSuffix();
  final zwischen = Directory(p.join(stagingWurzel.path, '${archivName.kurzname}_$zufall'));
  final zielName = zielOrdnerName ?? archivName.kurzname;

  try {
    try {
      await zwischen.create(recursive: true);
    } on FileSystemException catch (e) {
      throw PluginArchivFehler('Der Zwischenordner ließ sich nicht anlegen (${e.runtimeType}).');
    }

    _inOrdnerEntpacken(
      eintraege,
      zwischen,
      zielIstWindows: zielIstWindows,
      rechte: rechte,
    );

    // Unter Windows: alle Symlink-Einträge vorab gegen den entpackten
    // Zwischenordner prüfen (nur Verzeichnisse im Ordner, kein Zyklus). Die
    // Junctions selbst werden erst nach dem Einsetzen unter `zielPfad` mit
    // endgültigem absolutem Ziel angelegt.
    final windowsJunctions = <(String relLinkPfad, String normZiel)>[];
    if (zielIstWindows) {
      for (final e in eintraege) {
        if (!e.istSymlink) continue;
        final normZiel = windowsJunctionZielPruefen(zwischen, e.relPfad, e.symlinkZiel!);
        windowsJunctions.add((e.relPfad, normZiel));
      }
    }

    // Beschreibungsdatei an der Wurzel prüfen.
    final PluginBeschreibung beschreibung;
    try {
      beschreibung = beschreibungLesen(zwischen.path);
    } on PluginFehler catch (e) {
      throw PluginArchivFehler('Ungültiges Plugin im Archiv: ${e.grund}');
    }
    if (beschreibung.kurzname != archivName.kurzname) {
      throw PluginArchivFehler(
        'Der Kurzname in plugin.json („${beschreibung.kurzname}“) passt nicht zum Archivnamen '
        '(„${archivName.kurzname}“).',
      );
    }
    final urteil = schnittstelleUrteil(beschreibung.schnittstelle, angeboten: angeboten);
    if (urteil != SchnittstellenUrteil.passt) {
      throw PluginArchivFehler(schnittstelleGrund(urteil, beschreibung.schnittstelle, angeboten: angeboten));
    }
    // Der Aufrufer bricht hier ab, bevor sich am Plugin-Ordner etwas ändert.
    pruefen?.call(beschreibung);
    final programm = beschreibung.programm;
    final programmPfad = programm == null ? null : p.join(zwischen.path, programm);
    if (programmPfad != null &&
        FileSystemEntity.typeSync(programmPfad, followLinks: false) == FileSystemEntityType.notFound) {
      throw const PluginArchivFehler('Das Programm, das „program“ nennt, fehlt im Archiv.');
    }

    final pruefUmgebung = verknuepfungsUmgebung ??
        VerknuepfungsUmgebung(
          istWindows: zielIstWindows,
          art: zielIstWindows
              ? (Platform.isWindows ? verknuepfungsArtWindows : (_) => VerknuepfungsArt.junction)
              : (_) => VerknuepfungsArt.symlink,
        );

    // Vollständige Verknüpfungs- und Prüfsummenprüfung im Zwischenordner (#437).
    ({String summe, Map<String, String> verknuepfungen}) geprueft;
    try {
      geprueft = await pluginPruefsummeUndVerknuepfungen(zwischen, umgebung: pruefUmgebung);
    } on PluginFehler catch (e) {
      throw PluginArchivFehler(e.grund);
    } on FileSystemException catch (e) {
      throw PluginArchivFehler('Die entpackten Dateien lassen sich nicht prüfen (${e.runtimeType}).');
    }
    if (programmPfad != null && !File(programmPfad).existsSync()) {
      throw const PluginArchivFehler('Das Programm, das „program“ nennt, fehlt im Archiv.');
    }

    // Zielordner `plugins/` prüfen: kein anderer Ordner mit demselben Kurznamen,
    // und ein vorhandener Ordner `zielName` wird nur ersetzt, wenn seine
    // `plugin.json` denselben Kurznamen trägt, auch eine, die nicht mehr gilt.
    try {
      await pluginsOrdner.create(recursive: true);
    } on FileSystemException catch (e) {
      throw PluginArchivFehler('Der Plugin-Ordner ließ sich nicht anlegen (${e.runtimeType}).');
    }
    final bestehend = await pluginsFinden(pluginsOrdner, angeboten: angeboten);
    for (final b in bestehend) {
      if (b.ordner != zielName && b.beschreibung?.kurzname == beschreibung.kurzname) {
        throw PluginArchivFehler(
          'Ein Plugin mit dem Kurznamen „${beschreibung.kurzname}“ liegt bereits im Ordner „${b.ordner}“.',
        );
      }
    }

    final zielPfad = p.join(pluginsOrdner.path, zielName);
    final zielTyp = FileSystemEntity.typeSync(zielPfad, followLinks: false);
    if (zielTyp == FileSystemEntityType.file || zielTyp == FileSystemEntityType.link) {
      throw PluginArchivFehler('Im Plugin-Ordner blockiert ein Eintrag namens „$zielName“ die Installation.');
    }
    if (zielTyp == FileSystemEntityType.directory) {
      PluginBeschreibung? vorhanden;
      try {
        vorhanden = beschreibungLesen(zielPfad);
      } on PluginFehler {
        if (_rawShortName(zielPfad) != beschreibung.kurzname) {
          throw PluginArchivFehler(
            'Im Ordner „$zielName“ liegt bereits ein Ordner ohne gültige Beschreibungsdatei; er wird nicht überschrieben.',
          );
        }
      }
      if (vorhanden != null && vorhanden.kurzname != beschreibung.kurzname) {
        throw PluginArchivFehler(
          'Im Ordner „$zielName“ liegt bereits ein anderes Plugin („${vorhanden.kurzname}“); er wird nicht überschrieben.',
        );
      }
    }

    // Erst jetzt, nachdem alle Prüfungen bestanden sind, das laufende Plugin
    // beenden lassen.
    if (vorEinsetzen != null) {
      await vorEinsetzen(zielName);
    }

    // Atomares Einsetzen nach `<pluginsOrdner>/<zielName>`.
    Directory? sicherung;
    if (zielTyp == FileSystemEntityType.directory) {
      sicherung = Directory(p.join(stagingWurzel.path, 'alt_${zielName}_$zufall'));
      try {
        Directory(zielPfad).renameSync(sicherung.path);
      } on FileSystemException catch (e) {
        throw PluginArchivFehler(
          'Der Plugin-Ordner ist in Benutzung oder lässt sich nicht ersetzen (${e.runtimeType}).',
        );
      }
    }
    void zurueckrollen() {
      _leiseLoeschen(Directory(zielPfad));
      if (sicherung != null && sicherung.existsSync() && !Directory(zielPfad).existsSync()) {
        try {
          sicherung.renameSync(zielPfad);
        } catch (_) {
          // Best-effort Rückrollen.
        }
      }
    }

    try {
      zwischen.renameSync(zielPfad);
    } on FileSystemException catch (e) {
      zurueckrollen();
      throw PluginArchivFehler(
        'Der Plugin-Ordner ist in Benutzung oder lässt sich nicht einsetzen (${e.runtimeType}).',
      );
    }

    // Unter Windows: geprüfte Ordner-Verknüpfungen jetzt am endgültigen Ort als
    // Junctions mit absolutem Ziel anlegen und abschließend prüfen.
    if (zielIstWindows && windowsJunctions.isNotEmpty) {
      try {
        final zielDir = Directory(zielPfad);
        final zielReal = zielDir.resolveSymbolicLinksSync();
        for (final (relLinkPfad, normZiel) in windowsJunctions) {
          vorfahrenOhneLinkPruefen(zielDir, relLinkPfad);
          final linkPfad = p.joinAll([zielPfad, ...relLinkPfad.split('/')]);
          final eltern = Directory(p.dirname(linkPfad));
          eltern.createSync(recursive: true);
          _elternInnerhalbWurzelPruefen(zielReal, eltern);
          final absolutesZiel = p.joinAll([zielReal, ...normZiel.split('/')]);
          if (junctionAnlegen != null) {
            junctionAnlegen(linkPfad, absolutesZiel);
          } else {
            Link(linkPfad).createSync(absolutesZiel);
          }
        }
        if (Platform.isWindows || verknuepfungsUmgebung != null) {
          geprueft = await pluginPruefsummeUndVerknuepfungen(zielDir, umgebung: pruefUmgebung);
        }
      } on PluginFehler {
        zurueckrollen();
        rethrow;
      } on FileSystemException catch (e) {
        zurueckrollen();
        throw PluginArchivFehler('Eine Verknüpfung (Junction) ließ sich nicht anlegen (${e.runtimeType}).');
      }
    }

    if (sicherung != null && sicherung.existsSync()) {
      try {
        sicherung.deleteSync(recursive: true);
      } catch (_) {
        // Alter Stand bleibt im Staging-Ordner und wird beim nächsten
        // Aufruf von archivResteAufraeumen beseitigt.
      }
    }

    return PluginArchivInstallation(
      ordner: zielName,
      pfad: zielPfad,
      beschreibung: beschreibung,
      pruefsumme: geprueft.summe,
      verknuepfungen: geprueft.verknuepfungen,
      archivName: archivName,
    );
  } on PluginFehler {
    rethrow;
  } on ArchiveException catch (e) {
    throw PluginArchivFehler('Das Archiv ließ sich nicht entpacken (${e.runtimeType}).');
  } on FileSystemException catch (e) {
    throw PluginArchivFehler('Dateisystemfehler beim Installieren des Plugins (${e.runtimeType}).');
  } finally {
    _leiseLoeschen(zwischen);
    _leeresVerzeichnisLoeschen(stagingWurzel);
  }
}

/// The short name from a `plugin.json` that [beschreibungLesen] no longer
/// accepts, such as one with the German field names of interface 2
/// (`kurzname`); null if none can be read.
String? _rawShortName(String folder) {
  try {
    final text = File(p.join(folder, 'plugin.json')).readAsStringSync();
    final json = jsonDecode(text.startsWith(String.fromCharCode(0xFEFF)) ? text.substring(1) : text);
    if (json is! Map) return null;
    final name = json['shortName'] ?? json['kurzname'];
    return name is String ? name : null;
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

List<_GepruefterEintrag> _eintraegePruefen(
  Archive archiv,
  ZipDecoder decoder, {
  required int maxEntpacktBytes,
}) {
  final headers = decoder.directory.fileHeaders;
  if (headers.length != archiv.length) {
    throw const PluginArchivFehler('Das Archiv enthält doppelte Einträge.');
  }

  final ergebnis = <_GepruefterEintrag>[];
  // Case-insensitive Schlüssel schützen auf macOS/Windows vor Kollisionen und
  // Symlink-Ausbrüchen wie `A` (Symlink) + `a/evil.txt`.
  final symlinkSchluessel = <String>{};
  final alleSchluessel = <String>{};
  var gesamtBytes = 0;

  for (var i = 0; i < archiv.length; i++) {
    final entry = archiv[i];
    final rohName = entry.name;
    if (rohName.isEmpty || rohName.contains('\u0000')) {
      throw const PluginArchivFehler('Das Archiv enthält einen ungültigen Pfad.');
    }
    final relPfad = _archivPfadNormalisieren(rohName);
    if (relPfad == null) {
      // Reines Wurzelverzeichnis `.` oder `/` überspringen.
      continue;
    }
    final schluessel = relPfad.toLowerCase();

    // Unix-Dateityp aus externalFileAttributes (auch für Darwin/macOS versionMadeBy == 19).
    var modus = entry.mode;
    var istSymlink = entry.isSymbolicLink;
    String? symlinkZiel = entry.symbolicLink;
    final hdr = headers[i];
    final hostOs = hdr.versionMadeBy >> 8;
    final extModus = hdr.externalFileAttributes >> 16;
    if (extModus != 0) modus = extModus;
    if ((hostOs == 3 || hostOs == 19) && (modus & 0xf000) == 0xa000) {
      istSymlink = true;
      if (symlinkZiel == null || symlinkZiel.isEmpty) {
        final List<int>? bytes;
        try {
          bytes = entry.readBytes();
        } on ArchiveException catch (e) {
          throw PluginArchivFehler('Ein Verknüpfungseintrag im Archiv ist beschädigt (${e.runtimeType}).');
        }
        if (bytes != null) {
          try {
            symlinkZiel = utf8.decode(bytes, allowMalformed: false);
          } on FormatException {
            throw const PluginArchivFehler('Eine Verknüpfung im Archiv hat ein ungültiges UTF-8-Ziel.');
          }
        }
      }
    }

    // Unzulässige POSIX-Sondertypen (FIFO, Block-/Char-Device, Socket) ablehnen.
    final typBits = modus & 0xf000;
    if (typBits != 0 && typBits != 0x8000 && typBits != 0x4000 && typBits != 0xa000) {
      throw PluginArchivFehler('Das Archiv enthält einen nicht unterstützten Dateityp („$relPfad“).');
    }

    if (istSymlink) {
      final ziel = symlinkZiel ?? '';
      _symlinkZielVorabPruefen(relPfad, ziel);
      if (!alleSchluessel.add(schluessel)) {
        throw PluginArchivFehler('Das Archiv enthält den Eintrag „$relPfad“ mehrfach.');
      }
      symlinkSchluessel.add(schluessel);
      ergebnis.add(
        _GepruefterEintrag(
          relPfad: relPfad,
          istVerzeichnis: false,
          istSymlink: true,
          modus: modus,
          symlinkZiel: ziel,
        ),
      );
      continue;
    }

    final istVerzeichnis = entry.isDirectory || rohName.endsWith('/') || rohName.endsWith(r'\');
    if (istVerzeichnis) {
      if (!alleSchluessel.add(schluessel)) {
        throw PluginArchivFehler('Das Archiv enthält den Eintrag „$relPfad“ mehrfach.');
      }
      ergebnis.add(
        _GepruefterEintrag(
          relPfad: relPfad,
          istVerzeichnis: true,
          istSymlink: false,
          modus: modus,
        ),
      );
      continue;
    }

    if (!alleSchluessel.add(schluessel)) {
      throw PluginArchivFehler('Das Archiv enthält den Eintrag „$relPfad“ mehrfach.');
    }
    gesamtBytes += entry.size;
    if (gesamtBytes > maxEntpacktBytes) {
      throw const PluginArchivFehler('Das Archiv überschreitet die zulässige entpackte Größe.');
    }
    ergebnis.add(
      _GepruefterEintrag(
        relPfad: relPfad,
        istVerzeichnis: false,
        istSymlink: false,
        modus: modus,
        datei: entry,
      ),
    );
  }

  // Sicherstellen, dass kein Eintrag (auch bei abweichender Groß-/Kleinschreibung)
  // durch einen Symlink als Elternordner schreibt.
  if (symlinkSchluessel.isNotEmpty) {
    for (final e in ergebnis) {
      var eltern = p.posix.dirname(e.relPfad);
      while (eltern != '.' && eltern.isNotEmpty) {
        if (symlinkSchluessel.contains(eltern.toLowerCase())) {
          throw PluginArchivFehler(
            'Das Archiv versucht, über eine Verknüpfung („$eltern“) zu schreiben; das ist nicht erlaubt.',
          );
        }
        eltern = p.posix.dirname(eltern);
      }
    }
  }

  return ergebnis;
}

/// Normalisiert einen ZIP-Pfad und lehnt jeden Ausbruchsversuch (Zip-Slip) ab.
/// Gibt `null` zurück für das leere Wurzelverzeichnis (`.` oder `/`).
String? _archivPfadNormalisieren(String roh) {
  if (roh.startsWith('/') || roh.startsWith(r'\')) {
    throw PluginArchivFehler('Das Archiv enthält einen absoluten Pfad („$roh“).');
  }
  if (RegExp(r'^[A-Za-z]:').hasMatch(roh)) {
    throw PluginArchivFehler('Das Archiv enthält einen Laufwerkspfad („$roh“).');
  }
  final vereinheitlicht = roh.replaceAll(r'\', '/');
  final segmente = <String>[];
  for (final s in vereinheitlicht.split('/')) {
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      throw PluginArchivFehler('Das Archiv enthält einen unzulässigen Pfad aus dem Ordner hinaus („$roh“).');
    }
    segmente.add(s);
  }
  if (segmente.isEmpty) return null;
  return segmente.join('/');
}

/// Prüft ein relatives Verknüpfungsziel vorab und liefert den normalisierten
/// Zielpfad relativ zur Archivwurzel.
String _symlinkZielVorabPruefen(String relLinkPfad, String ziel) {
  if (ziel.isEmpty) {
    throw const PluginArchivFehler('Eine Verknüpfung im Archiv hat ein leeres Ziel.');
  }
  if (ziel.contains('\u0000')) {
    throw const PluginArchivFehler('Eine Verknüpfung im Archiv hat ein ungültiges Ziel.');
  }
  if (ziel.startsWith('/') || ziel.startsWith(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(ziel)) {
    throw const PluginArchivFehler(
      'Eine Verknüpfung im Archiv hat ein absolutes Ziel; symbolische Links müssen relativ sein.',
    );
  }
  var pfadAbschnittGesehen = false;
  for (final s in ziel.split('/')) {
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      if (pfadAbschnittGesehen) {
        throw const PluginArchivFehler(
          'Eine Verknüpfung im Archiv enthält „..“ nach einem Pfadabschnitt; das ist nicht erlaubt.',
        );
      }
    } else {
      pfadAbschnittGesehen = true;
    }
  }
  final elternRel = p.posix.dirname(relLinkPfad);
  final norm = p.posix.normalize(elternRel == '.' ? ziel : '$elternRel/$ziel');
  if (norm == '..' || norm.startsWith('../') || norm.startsWith('/')) {
    throw const PluginArchivFehler('Eine Verknüpfung im Archiv zeigt aus dem Plugin-Ordner hinaus.');
  }
  return norm;
}

void _elternInnerhalbWurzelPruefen(String wurzelReal, Directory eltern) {
  final elternReal = p.canonicalize(eltern.resolveSymbolicLinksSync());
  final wurzelKanonisch = p.canonicalize(wurzelReal);
  if (!p.equals(wurzelKanonisch, elternReal) && !p.isWithin(wurzelKanonisch, elternReal)) {
    throw const PluginArchivFehler('Ein Zielpfad beim Entpacken führt aus dem Zwischenordner hinaus.');
  }
}

void _inOrdnerEntpacken(
  List<_GepruefterEintrag> eintraege,
  Directory zwischen, {
  required bool zielIstWindows,
  required DateiRechte rechte,
}) {
  final wurzelReal = zwischen.resolveSymbolicLinksSync();
  final wurzelAbs = p.canonicalize(zwischen.path);

  // 1. Verzeichnisse und reguläre Dateien anlegen.
  for (final e in eintraege) {
    if (e.istSymlink) continue;
    final zielPfad = p.joinAll([zwischen.path, ...e.relPfad.split('/')]);
    if (!p.isWithin(wurzelAbs, p.canonicalize(zielPfad))) {
      throw PluginArchivFehler('Ein Eintrag im Archiv führt aus dem Zielordner hinaus („${e.relPfad}“).');
    }
    vorfahrenOhneLinkPruefen(zwischen, e.relPfad);
    if (e.istVerzeichnis) {
      final dir = Directory(zielPfad);
      dir.createSync(recursive: true);
      _elternInnerhalbWurzelPruefen(wurzelReal, dir);
    } else {
      final datei = File(zielPfad);
      datei.parent.createSync(recursive: true);
      _elternInnerhalbWurzelPruefen(wurzelReal, datei.parent);
      final List<int> bytes;
      try {
        bytes = e.datei!.readBytes() ?? const <int>[];
      } on ArchiveException catch (x) {
        throw PluginArchivFehler('Die Datei „${e.relPfad}“ im Archiv ist beschädigt (${x.runtimeType}).');
      }
      datei.writeAsBytesSync(bytes, flush: true);
      if (!zielIstWindows && !Platform.isWindows) {
        final perms = e.modus & 0x1ff;
        if (perms != 0) {
          // Owner-Lese-/Schreibrecht sicherstellen, Ausführungsbits erhalten,
          // keine SUID/SGID/Sticky-Bits übernehmen.
          rechte.chmod(zielPfad, (perms | 0x180) & 0x1ff);
        }
      }
    }
  }

  // 2. Symbolische Links unter macOS/Linux anlegen (unter Windows werden
  // Ordner-Verknüpfungen erst nach dem Einsetzen am endgültigen Ort als
  // Junctions mit absolutem Ziel angelegt).
  if (!zielIstWindows) {
    for (final e in eintraege) {
      if (!e.istSymlink) continue;
      final linkPfad = p.joinAll([zwischen.path, ...e.relPfad.split('/')]);
      if (!p.isWithin(wurzelAbs, p.canonicalize(linkPfad))) {
        throw PluginArchivFehler('Eine Verknüpfung im Archiv führt aus dem Zielordner hinaus („${e.relPfad}“).');
      }
      vorfahrenOhneLinkPruefen(zwischen, e.relPfad);
      final eltern = Directory(p.dirname(linkPfad));
      eltern.createSync(recursive: true);
      _elternInnerhalbWurzelPruefen(wurzelReal, eltern);
      Link(linkPfad).createSync(e.symlinkZiel!);
    }
  }
}

String _zufallsSuffix() {
  final r = Random.secure();
  return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

void _leiseLoeschen(Directory d) {
  try {
    if (d.existsSync()) d.deleteSync(recursive: true);
  } catch (_) {
    // Best-effort Aufräumen.
  }
}

void _leeresVerzeichnisLoeschen(Directory d) {
  try {
    if (d.existsSync() && d.listSync().isEmpty) d.deleteSync();
  } catch (_) {
    // Best-effort Aufräumen.
  }
}
