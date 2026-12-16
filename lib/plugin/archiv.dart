// Plugin-Archive (E42, #438): Namensschema, .sha256-Prüfung und sicheres
// Entpacken in einen Zwischenordner mit anschließender Prüfung, bevor das
// Plugin nach `plugins/` verschoben wird.
//
// Namensschema: `<kurzname>_<system>_<arch>_<version>.zip` mit
// `<…>.zip.sha256` (`<64 Hexziffern>  <Dateiname>`). `plugin.json` liegt an der
// Wurzel des Archivs.
//
// Sicherheitsregeln:
// - Keine Einträge außerhalb des Plugin-Ordners (Zip-Slip: `..`, absolute
//   Pfade, Laufwerksbuchstaben, NUL-Bytes).
// - Kein Schreiben durch symbolische Links beim Entpacken.
// - Unter macOS/Linux bleiben Ausführungsrechte (ohne SUID/SGID/Sticky) und
//   relative symbolische Links im Ordner erhalten.
// - Unter Windows sind symbolische Links nicht erlaubt (E42, #437); sie werden
//   beim Entpacken abgelehnt. Junctions entstehen beim Entpacken von ZIP-Archiven
//   nicht (ihre Ziele wären unter Windows ohnehin absolut und beim Verschieben
//   aus einem Zwischenordner ungültig).
// - Bei jedem Fehler wird der Zwischenordner restlos entfernt; ein bestehendes
//   Plugin bleibt unverändert.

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

/// Erzeugt den Dateinamen eines Plugin-Archivs nach dem festen Schema:
/// `<kurzname>_<system>_<arch>_<version>.zip`.
String pluginArchivName(String kurzname, String system, String arch, String version) =>
    '${kurzname}_${system}_${arch}_$version.zip';

final _archivNameMuster = RegExp(
  r'^([a-z][a-z0-9]{0,11})_(windows|macos|linux)_(x64|arm64)_([A-Za-z0-9._-]{1,30})\.zip$',
);

/// Zerlegter Dateiname eines Plugin-Archivs nach dem Schema
/// `<kurzname>_<system>_<arch>_<version>.zip`.
class PluginArchivName {
  const PluginArchivName({
    required this.kurzname,
    required this.system,
    required this.arch,
    required this.version,
    required this.dateiname,
  });

  final String kurzname;
  final String system;
  final String arch;
  final String version;
  final String dateiname;

  /// Zerlegt einen reinen Dateinamen (ohne Pfad). Gibt null zurück, wenn der
  /// Name nicht zum Schema passt.
  static PluginArchivName? ausDateiname(String dateiname) {
    if (dateiname.contains('/') || dateiname.contains(r'\')) return null;
    final m = _archivNameMuster.firstMatch(dateiname);
    if (m == null) return null;
    final version = m.group(4)!;
    if (version == '.' || version == '..') return null;
    return PluginArchivName(
      kurzname: m.group(1)!,
      system: m.group(2)!,
      arch: m.group(3)!,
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
/// 1. Archivname nach `<kurzname>_<system>_<arch>_<version>.zip` und passendes
///    System/Architektur prüfen.
/// 2. `.sha256` daneben (oder [pruefsummeDatei]) prüfen.
/// 3. ZIP dekodieren und alle Einträge vor dem Schreiben prüfen (Zip-Slip,
///    Verknüpfungen, Ausführungsrechte, Größe).
/// 4. In einen Zwischenordner neben `plugins/` entpacken (Ausführungsrechte
///    und relative Symlinks erhalten).
/// 5. `plugin.json` an der Wurzel, Kurzname, Schnittstelle, Programmdatei und
///    Prüfsumme/Verknüpfungen (wie in #437) prüfen.
/// 6. Atomar nach `<pluginsOrdner>/<zielOrdnerName ?? kurzname>` verschieben.
///
/// Bei jedem Fehler wird der Zwischenordner entfernt; nichts bleibt liegen.
Future<PluginArchivInstallation> pluginAusArchivInstallieren(
  File archivDatei, {
  required Directory pluginsOrdner,
  File? pruefsummeDatei,
  String? system,
  String? arch,
  String? zielOrdnerName,
  Set<int> angeboten = angeboteneSchnittstellen,
  DateiRechte rechte = const UnixDateiRechte(),
  int maxEntpacktBytes = maxArchivEntpacktBytes,
}) async {
  if (!archivDatei.existsSync()) {
    throw const PluginArchivFehler('Die ausgewählte Archivdatei existiert nicht.');
  }
  final dateiname = p.basename(archivDatei.path);
  final archivName = PluginArchivName.ausDateiname(dateiname);
  if (archivName == null) {
    throw PluginArchivFehler(
      'Der Dateiname „$dateiname“ entspricht nicht dem Schema '
      '„<kurzname>_<system>_<arch>_<version>.zip“.',
    );
  }

  final zielSystem = system != null && arch != null
      ? PluginSystemZiel(system: system, arch: arch)
      : aktuellesPluginSystem();
  if (zielSystem == null) {
    throw const PluginArchivFehler('Dieses System oder diese Architektur wird für Plugin-Archive nicht unterstützt.');
  }
  if (archivName.system != zielSystem.system || archivName.arch != zielSystem.arch) {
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
    istWindows: zielIstWindows,
    maxEntpacktBytes: maxEntpacktBytes,
  );
  if (eintraege.isEmpty) {
    throw const PluginArchivFehler('Das Archiv ist leer.');
  }

  // Zwischenordner im Elternordner von `plugins/` anlegen: gleiches Dateisystem
  // für atomares Verschieben, und bei einem Absturz bleibt nichts in `plugins/`.
  final stagingWurzel = Directory(p.join(pluginsOrdner.parent.path, '.plugin-installation'));
  final zufall = _zufallsSuffix();
  final zwischen = Directory(p.join(stagingWurzel.path, '${archivName.kurzname}_$zufall'));
  final zielName = zielOrdnerName ?? archivName.kurzname;

  try {
    await zwischen.create(recursive: true);
    _inOrdnerEntpacken(
      eintraege,
      zwischen,
      zielIstWindows: zielIstWindows,
      rechte: rechte,
    );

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
    final programmPfad = p.join(zwischen.path, beschreibung.programm);
    if (FileSystemEntity.typeSync(programmPfad, followLinks: false) == FileSystemEntityType.notFound) {
      throw const PluginArchivFehler('Das Programm, das „programm“ nennt, fehlt im Archiv.');
    }

    // Vollständige Verknüpfungs- und Prüfsummenprüfung wie bei pluginsFinden (#437).
    final ({String summe, Map<String, String> verknuepfungen}) geprueft;
    try {
      final umgebung = VerknuepfungsUmgebung(
        istWindows: zielIstWindows,
        art: zielIstWindows ? (_) => VerknuepfungsArt.symlink : (_) => VerknuepfungsArt.symlink,
      );
      geprueft = await pluginPruefsummeUndVerknuepfungen(zwischen, umgebung: umgebung);
    } on PluginFehler catch (e) {
      throw PluginArchivFehler(e.grund);
    }
    if (!File(programmPfad).existsSync()) {
      throw const PluginArchivFehler('Das Programm, das „programm“ nennt, fehlt im Archiv.');
    }

    // Prüfen, ob schon ein anderer Ordner in `plugins/` denselben Kurznamen belegt.
    await pluginsOrdner.create(recursive: true);
    final bestehend = await pluginsFinden(pluginsOrdner, angeboten: angeboten);
    for (final b in bestehend) {
      if (b.ordner != zielName && b.beschreibung?.kurzname == beschreibung.kurzname) {
        throw PluginArchivFehler(
          'Ein Plugin mit dem Kurznamen „${beschreibung.kurzname}“ liegt bereits im Ordner „${b.ordner}“.',
        );
      }
    }

    // Atomares Einsetzen nach `<pluginsOrdner>/<zielName>`.
    final zielPfad = p.join(pluginsOrdner.path, zielName);
    final zielTyp = FileSystemEntity.typeSync(zielPfad, followLinks: false);
    if (zielTyp == FileSystemEntityType.file || zielTyp == FileSystemEntityType.link) {
      throw PluginArchivFehler('Im Plugin-Ordner blockiert ein Eintrag namens „$zielName“ die Installation.');
    }

    Directory? sicherung;
    if (zielTyp == FileSystemEntityType.directory) {
      sicherung = Directory(p.join(stagingWurzel.path, 'alt_${zielName}_$zufall'));
      Directory(zielPfad).renameSync(sicherung.path);
    }
    try {
      zwischen.renameSync(zielPfad);
    } catch (e) {
      // Zurückrollen, falls das Verschieben scheiterte.
      if (sicherung != null && sicherung.existsSync() && !Directory(zielPfad).existsSync()) {
        try {
          sicherung.renameSync(zielPfad);
        } catch (_) {
          // Best-effort Rückrollen.
        }
      }
      throw PluginArchivFehler('Der Plugin-Ordner ließ sich nicht einsetzen (${e.runtimeType}).');
    }
    if (sicherung != null && sicherung.existsSync()) {
      try {
        sicherung.deleteSync(recursive: true);
      } catch (_) {
        // Alter Stand bleibt im Staging-Ordner und wird beim nächsten Mal aufgeräumt.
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
  } finally {
    _leiseLoeschen(zwischen);
    _leeresVerzeichnisLoeschen(stagingWurzel);
  }
}

List<_GepruefterEintrag> _eintraegePruefen(
  Archive archiv,
  ZipDecoder decoder, {
  required bool istWindows,
  required int maxEntpacktBytes,
}) {
  final ergebnis = <_GepruefterEintrag>[];
  final symlinkPfade = <String>{};
  final allePfade = <String>{};
  var gesamtBytes = 0;

  final headers = decoder.directory.fileHeaders;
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

    // Unix-Dateityp aus externalFileAttributes (auch für Darwin/macOS versionMadeBy == 19).
    var modus = entry.mode;
    var istSymlink = entry.isSymbolicLink;
    String? symlinkZiel = entry.symbolicLink;
    if (i < headers.length) {
      final hdr = headers[i];
      final hostOs = hdr.versionMadeBy >> 8;
      final extModus = hdr.externalFileAttributes >> 16;
      if (extModus != 0) modus = extModus;
      if ((hostOs == 3 || hostOs == 19) && (modus & 0xf000) == 0xa000) {
        istSymlink = true;
        if (symlinkZiel == null || symlinkZiel.isEmpty) {
          final bytes = entry.readBytes();
          if (bytes != null) {
            symlinkZiel = utf8.decode(bytes, allowMalformed: false);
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
      if (istWindows) {
        throw const PluginArchivFehler(
          'Das Archiv enthält einen symbolischen Link; unter Windows sind symbolische Links nicht erlaubt.',
        );
      }
      final ziel = symlinkZiel ?? '';
      _symlinkZielVorabPruefen(relPfad, ziel);
      symlinkPfade.add(relPfad);
      if (!allePfade.add(relPfad)) {
        throw PluginArchivFehler('Das Archiv enthält den Eintrag „$relPfad“ mehrfach.');
      }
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
      if (!allePfade.add(relPfad)) continue;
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

    if (!allePfade.add(relPfad)) {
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

  // Sicherstellen, dass kein Eintrag durch einen Symlink als Elternordner schreibt.
  if (symlinkPfade.isNotEmpty) {
    for (final e in ergebnis) {
      var eltern = p.posix.dirname(e.relPfad);
      while (eltern != '.' && eltern.isNotEmpty) {
        if (symlinkPfade.contains(eltern)) {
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

void _symlinkZielVorabPruefen(String relLinkPfad, String ziel) {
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
}

void _inOrdnerEntpacken(
  List<_GepruefterEintrag> eintraege,
  Directory zwischen, {
  required bool zielIstWindows,
  required DateiRechte rechte,
}) {
  final wurzelAbs = p.canonicalize(zwischen.path);

  // 1. Verzeichnisse und reguläre Dateien anlegen.
  for (final e in eintraege) {
    if (e.istSymlink) continue;
    final zielPfad = p.joinAll([zwischen.path, ...e.relPfad.split('/')]);
    if (!p.isWithin(wurzelAbs, p.canonicalize(zielPfad))) {
      throw PluginArchivFehler('Ein Eintrag im Archiv führt aus dem Zielordner hinaus („${e.relPfad}“).');
    }
    if (e.istVerzeichnis) {
      Directory(zielPfad).createSync(recursive: true);
    } else {
      final datei = File(zielPfad);
      datei.parent.createSync(recursive: true);
      final bytes = e.datei!.readBytes() ?? const <int>[];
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

  // 2. Symbolische Links (nur unter macOS/Linux) anlegen.
  for (final e in eintraege) {
    if (!e.istSymlink) continue;
    final linkPfad = p.joinAll([zwischen.path, ...e.relPfad.split('/')]);
    if (!p.isWithin(wurzelAbs, p.canonicalize(linkPfad))) {
      throw PluginArchivFehler('Eine Verknüpfung im Archiv führt aus dem Zielordner hinaus („${e.relPfad}“).');
    }
    Directory(p.dirname(linkPfad)).createSync(recursive: true);
    Link(linkPfad).createSync(e.symlinkZiel!);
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
