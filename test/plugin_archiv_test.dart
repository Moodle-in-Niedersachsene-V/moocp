// Tests für Plugin-Archive, .sha256-Prüfung und sicheres Entpacken (E42, #438).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/datei_rechte.dart';
import 'package:moocp/plugin/archiv.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/program_path.dart';
import 'package:path/path.dart' as p;

Map<String, Object?> _manifest({
  String name = 'Beispiel',
  String kurzname = 'beispiel',
  String version = '2.0.0',
  int schnittstelle = 3,
  String programm = 'beispiel.sh',
}) => {
  'name': name,
  'shortName': kurzname,
  'version': version,
  'apiVersion': schnittstelle,
  'program': programm,
  'publisher': 'Beispiel-Projekt',
};

ArchiveFile _datei(String name, String inhalt, {int mode = 0x1a4}) {
  final bytes = utf8.encode(inhalt);
  return ArchiveFile.bytes(name, bytes)..mode = mode;
}

ArchiveFile _symlink(String name, String ziel) => ArchiveFile.symlink(name, ziel);

/// Erzeugt ein ZIP-Archiv unter [ordner]/[dateiname] und schreibt optional die
/// passende `.sha256`-Datei daneben.
File _zipSchreiben(
  Directory ordner,
  String dateiname,
  List<ArchiveFile> eintraege, {
  bool mitSha256 = true,
  String? sha256Inhalt,
}) {
  final archiv = Archive();
  for (final e in eintraege) {
    archiv.addFile(e);
  }
  final bytes = ZipEncoder().encode(archiv);
  final zipDatei = File(p.join(ordner.path, dateiname))..writeAsBytesSync(bytes);
  if (mitSha256 || sha256Inhalt != null) {
    final digest = sha256.convert(bytes).toString();
    File('${zipDatei.path}.sha256').writeAsStringSync(sha256Inhalt ?? '$digest  $dateiname\n');
  }
  return zipDatei;
}

void main() {
  group('Archiv-Namensschema', () {
    test('gültige Archivnamen werden zerlegt und erzeugt', () {
      final a = PluginArchivName.ausDateiname('beispiel_linux_x64_2.0.0.moocp');
      expect(a, isNotNull);
      expect(a!.kurzname, 'beispiel');
      expect(a.system, 'linux');
      expect(a.arch, 'x64');
      expect(a.version, '2.0.0');
      expect(pluginArchivName('beispiel', 'linux', 'x64', '2.0.0'), 'beispiel_linux_x64_2.0.0.moocp');

      final b = PluginArchivName.ausDateiname('p1_macos_arm64_0.15.0-nightly.20261215.1.moocp');
      expect(b, isNotNull);
      expect(b!.kurzname, 'p1');
      expect(b.system, 'macos');
      expect(b.arch, 'arm64');
      expect(b.version, '0.15.0-nightly.20261215.1');

      final c = PluginArchivName.ausDateiname('abc_windows_x64_1.0.moocp');
      expect(c, isNotNull);
      expect(c!.system, 'windows');
    });

    test('ungültige Archivnamen werden abgelehnt', () {
      for (final schlecht in [
        'beispiel.moocp',
        'beispiel_linux_x64_2.0.0.tar.gz',
        'Beispiel_linux_x64_2.0.0.moocp',
        '1plugin_linux_x64_2.0.0.moocp',
        'zuuuulangerkurzname_linux_x64_2.0.0.moocp',
        'beispiel_freebsd_x64_2.0.0.moocp',
        'beispiel_linux_x86_2.0.0.moocp',
        'beispiel_linux_x64_.moocp',
        'beispiel_.moocp',
        'beispiel_windows_2.0.0.moocp',
        'beispiel_alle_2.0.0.moocp',
        'beispiel_linux_x64_2.0 0.moocp',
        '../beispiel_linux_x64_2.0.0.moocp',
      ]) {
        expect(PluginArchivName.ausDateiname(schlecht), isNull, reason: schlecht);
      }
    });
  });

  group('.sha256-Prüfung', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('moocp_archiv_sha_'));
    tearDown(() => temp.deleteSync(recursive: true));

    test('gültige .sha256 wird akzeptiert (auch mit CRLF und Großbuchstaben)', () async {
      final zip = _zipSchreiben(temp, 'beispiel_linux_x64_2.0.0.moocp', [_datei('a.txt', 'hi')], mitSha256: false);
      final digest = sha256.convert(zip.readAsBytesSync()).toString().toUpperCase();
      File('${zip.path}.sha256').writeAsStringSync('$digest  beispiel_linux_x64_2.0.0.moocp\r\n');
      await expectLater(archivPruefsummePruefen(zip), completes);
    });

    test('fehlende .sha256 bricht ab', () async {
      final zip = _zipSchreiben(temp, 'beispiel_linux_x64_2.0.0.moocp', [_datei('a.txt', 'hi')], mitSha256: false);
      await expectLater(
        archivPruefsummePruefen(zip),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('.sha256'))),
      );
    });

    test('falsche Prüfsumme bricht ab', () async {
      final zip = _zipSchreiben(
        temp,
        'beispiel_linux_x64_2.0.0.moocp',
        [_datei('a.txt', 'hi')],
        sha256Inhalt: '${'0' * 64}  beispiel_linux_x64_2.0.0.moocp\n',
      );
      await expectLater(
        archivPruefsummePruefen(zip),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('Prüfsumme'))),
      );
    });

    test('falscher Dateiname oder falsches Trennzeichen in .sha256 bricht ab', () async {
      final zip = _zipSchreiben(temp, 'beispiel_linux_x64_2.0.0.moocp', [_datei('a.txt', 'hi')], mitSha256: false);
      final digest = sha256.convert(zip.readAsBytesSync()).toString();
      File('${zip.path}.sha256').writeAsStringSync('$digest  anderer_linux_x64_2.0.0.moocp\n');
      await expectLater(archivPruefsummePruefen(zip), throwsA(isA<PluginArchivFehler>()));

      // Nur ein Leerzeichen statt zwei
      File('${zip.path}.sha256').writeAsStringSync('$digest beispiel_linux_x64_2.0.0.moocp\n');
      await expectLater(archivPruefsummePruefen(zip), throwsA(isA<PluginArchivFehler>()));
    });
  });

  group('Entpacken und Installieren', () {
    late Directory wurzel;
    late Directory pluginsOrdner;
    late Directory downloadOrdner;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_archiv_install_');
      pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      downloadOrdner = Directory(p.join(wurzel.path, 'downloads'))..createSync();
    });

    tearDown(() => wurzel.deleteSync(recursive: true));

    bool keineStagingReste() {
      final staging = Directory(p.join(wurzel.path, '.plugin-installation'));
      return !staging.existsSync() || staging.listSync().isEmpty;
    }

    test('installiert gültiges Archiv mit Ausführungsrechten und relativem Symlink', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', '#!/bin/sh\necho ok\n', mode: 0x1ed), // 0755
        _datei('daten/ziel.txt', 'inhalt', mode: 0x1a4), // 0644
        _symlink('verweis.txt', 'daten/ziel.txt'),
      ]);

      final ergebnis = await pluginAusArchivInstallieren(
        zip,
        pluginsOrdner: pluginsOrdner,
        system: 'linux',
        arch: 'x64',
      );
      expect(ergebnis.ordner, 'beispiel');
      expect(ergebnis.beschreibung.kurzname, 'beispiel');
      expect(keineStagingReste(), isTrue);

      final zielOrdner = Directory(p.join(pluginsOrdner.path, 'beispiel'));
      expect(zielOrdner.existsSync(), isTrue);

      // Ausführungsrecht erhalten
      final stat = const UnixDateiRechte().eintrag(p.join(zielOrdner.path, 'beispiel.sh'));
      expect(stat, isNotNull);
      expect(stat!.modus & 0x49, isNonZero, reason: 'Ausführungsbit muss erhalten bleiben');

      final datenStat = const UnixDateiRechte().eintrag(p.join(zielOrdner.path, 'daten', 'ziel.txt'));
      expect(datenStat, isNotNull);
      expect(datenStat!.modus & 0x49, 0, reason: 'normale Datei bleibt nicht ausführbar');

      // Symlink bleibt echter relativer Symlink
      final linkPfad = p.join(zielOrdner.path, 'verweis.txt');
      expect(FileSystemEntity.typeSync(linkPfad, followLinks: false), FileSystemEntityType.link);
      expect(Link(linkPfad).targetSync(), 'daten/ziel.txt');

      // pluginsFinden lädt das installierte Plugin ohne Fehler
      final gefunden = await pluginsFinden(pluginsOrdner);
      expect(gefunden, hasLength(1));
      expect(gefunden.single.ladbar, isTrue);
      expect(gefunden.single.ordner, 'beispiel');
    }, skip: Platform.isWindows ? 'Linux-Installation mit Datei-Symlink; den Windows-Weg prüfen die Junction-Tests' : false);

    test('falsches System oder falsche Architektur bricht ab, nichts bleibt liegen', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_macos_arm64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok', mode: 0x1ed),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('macos/arm64'))),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('falsche Prüfsumme bricht ab, nichts bleibt liegen', () async {
      final zip = _zipSchreiben(
        downloadOrdner,
        'beispiel_linux_x64_2.0.0.moocp',
        [_datei('plugin.json', jsonEncode(_manifest())), _datei('beispiel.sh', 'ok')],
        sha256Inhalt: '${'a' * 64}  beispiel_linux_x64_2.0.0.moocp\n',
      );

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Zip-Slip mit ../ wird abgelehnt, nichts bleibt liegen', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _datei('../ausbruch.txt', 'boese'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(File(p.join(wurzel.path, 'ausbruch.txt')).existsSync(), isFalse);
      expect(File(p.join(pluginsOrdner.path, 'ausbruch.txt')).existsSync(), isFalse);
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Zip-Slip mit absolutem Pfad wird abgelehnt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _datei('/tmp/ausbruch.txt', 'boese'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Symlink mit absolutem Ziel oder Ziel außerhalb des Ordners wird abgelehnt', () async {
      for (final ziel in ['/etc/passwd', '../aussen.txt', 'daten/../../aussen.txt']) {
        final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
          _datei('plugin.json', jsonEncode(_manifest())),
          _datei('beispiel.sh', 'ok'),
          _symlink('boese', ziel),
        ]);

        await expectLater(
          pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
          throwsA(isA<PluginArchivFehler>()),
          reason: 'Ziel $ziel muss abgelehnt werden',
        );
        expect(pluginsOrdner.listSync(), isEmpty);
        expect(keineStagingReste(), isTrue);
      }
    });

    test('gebrochener Symlink im Archiv wird abgelehnt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _symlink('kaputt', 'fehlt.txt'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Schreiben durch einen Symlink-Ordner im Archiv wird abgelehnt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _datei('echt/a.txt', 'ok'),
        _symlink('linkdir', 'echt'),
        _datei('linkdir/eingeschleust.txt', 'boese'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Symlink auf Datei unter Windows wird beim Entpacken abgelehnt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_windows_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(programm: 'beispiel.exe'))),
        _datei('beispiel.exe', 'ok'),
        _symlink('verweis.txt', 'plugin.json'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'windows', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('Junctions'))),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Symlink auf Verzeichnis unter Windows wird erst am Zielort als Junction mit absolutem Ziel angelegt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_windows_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(programm: 'beispiel.exe'))),
        _datei('beispiel.exe', 'ok'),
        _datei('echt/inhalt.txt', 'hallo'),
        _symlink('verweis', 'echt'),
      ]);

      final angelegt = <(String link, String ziel)>[];
      final res = await pluginAusArchivInstallieren(
        zip,
        pluginsOrdner: pluginsOrdner,
        system: 'windows',
        arch: 'x64',
        junctionAnlegen: (link, ziel) => angelegt.add((link, ziel)),
      );
      expect(res.ordner, 'beispiel');
      expect(angelegt, hasLength(1));
      final zielReal = Directory(p.join(pluginsOrdner.path, 'beispiel')).resolveSymbolicLinksSync();
      expect(angelegt.single.$1, p.join(pluginsOrdner.path, 'beispiel', 'verweis'));
      expect(angelegt.single.$2, p.join(zielReal, 'echt'));
      expect(keineStagingReste(), isTrue);
    });

    test('windowsJunctionZielPruefen prüft Ziel plattformneutral (Ordner ok; Datei, fehlend, Zyklus, außen abgelehnt)', () {
      final dir = Directory(p.join(wurzel.path, 'jcheck'))..createSync();
      Directory(p.join(dir.path, 'echt', 'sub')).createSync(recursive: true);
      File(p.join(dir.path, 'datei.txt')).writeAsStringSync('x');

      expect(windowsJunctionZielPruefen(dir, 'link', 'echt'), 'echt');
      expect(windowsJunctionZielPruefen(dir, 'a/link', '../echt/sub'), 'echt/sub');
      expect(() => windowsJunctionZielPruefen(dir, 'link', 'datei.txt'), throwsA(isA<PluginArchivFehler>()));
      expect(() => windowsJunctionZielPruefen(dir, 'link', 'fehlt'), throwsA(isA<PluginArchivFehler>()));
      expect(() => windowsJunctionZielPruefen(dir, 'echt/sub/link', '..'), throwsA(isA<PluginArchivFehler>()));
      expect(() => windowsJunctionZielPruefen(dir, 'link', '.'), throwsA(isA<PluginArchivFehler>()));
      expect(() => windowsJunctionZielPruefen(dir, 'link', '../aussen'), throwsA(isA<PluginArchivFehler>()));
    });

    test('case-insensitiver Symlink-Ausbruch (A -> Link, a/datei) wird abgelehnt', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _datei('echt/a.txt', 'ok'),
        _symlink('A', 'echt'),
        _datei('a/eingeschleust.txt', 'boese'),
      ]);

      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('vorfahrenOhneLinkPruefen erkennt vorgelegten Symlink als Vorfahren im Zielordner', () {
      if (Platform.isWindows) return;
      final basis = Directory(p.join(wurzel.path, 'vorfahren'))..createSync();
      final aussen = Directory(p.join(wurzel.path, 'aussen'))..createSync();
      Link(p.join(basis.path, 'linkdir')).createSync(aussen.path);

      expect(
        () => vorfahrenOhneLinkPruefen(basis, 'linkdir/datei.txt'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(() => vorfahrenOhneLinkPruefen(basis, 'normal/datei.txt'), returnsNormally);
    });

    test('doppelte Einträge im Archiv (identisch und case-insensitiv) werden abgelehnt', () async {
      // 1. Case-insensitives Duplikat
      final zipCase = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok'),
        _datei('Daten.txt', 'eins'),
        _datei('daten.txt', 'zwei'),
      ]);
      await expectLater(
        pluginAusArchivInstallieren(zipCase, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('mehrfach'))),
      );

      // 2. Zwei Einträge mit exakt demselben Namen im Central Directory (headers.length != archiv.length)
      final rawOut = OutputMemoryStream();
      final enc = ZipEncoder()..startEncode(rawOut);
      enc.add(_datei('plugin.json', jsonEncode(_manifest())));
      enc.add(_datei('plugin.json', jsonEncode(_manifest())));
      enc.add(_datei('beispiel.sh', 'ok'));
      enc.endEncode();
      final dupBytes = rawOut.getBytes();
      final dupZip = File(p.join(downloadOrdner.path, 'beispiel_linux_x64_2.0.0.moocp'))..writeAsBytesSync(dupBytes);
      final dupDigest = sha256.convert(dupBytes).toString();
      File('${dupZip.path}.sha256').writeAsStringSync('$dupDigest  beispiel_linux_x64_2.0.0.moocp\n');

      await expectLater(
        pluginAusArchivInstallieren(dupZip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('doppelte'))),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('vorhandener Ordner mit anderem Kurznamen oder ohne plugin.json wird nicht überschrieben', () async {
      final fremd = Directory(p.join(pluginsOrdner.path, 'beispiel'))..createSync();
      File(p.join(fremd.path, 'plugin.json')).writeAsStringSync(jsonEncode(_manifest(kurzname: 'anderes')));
      File(p.join(fremd.path, 'marker.txt')).writeAsStringSync('bleibt');

      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(kurzname: 'beispiel'))),
        _datei('beispiel.sh', 'ok', mode: 0x1ed),
      ]);
      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('anderes Plugin'))),
      );
      expect(File(p.join(fremd.path, 'marker.txt')).existsSync(), isTrue);

      // Ohne plugin.json ebenfalls geschützt
      File(p.join(fremd.path, 'plugin.json')).deleteSync();
      await expectLater(
        pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('nicht überschrieben'))),
      );
      expect(File(p.join(fremd.path, 'marker.txt')).existsSync(), isTrue);
    });

    test('replaces a legacy interface 2 folder only if it names the same short name', () async {
      final zip = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest())),
        _datei('beispiel.sh', 'ok', mode: 0x1ed),
      ]);
      Future<PluginArchivInstallation> install() =>
          pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64');
      final folder = Directory(p.join(pluginsOrdner.path, 'beispiel'))..createSync();
      final marker = File(p.join(folder.path, 'marker.txt'))..writeAsStringSync('old');
      final manifest = File(p.join(folder.path, 'plugin.json'));
      final rejected = throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'reason', contains('nicht überschrieben')));

      // Foreign folder without a manifest, then one with another short name.
      await expectLater(install(), rejected);
      manifest.writeAsStringSync(jsonEncode({'kurzname': 'anderes', 'schnittstelle': 2}));
      await expectLater(install(), rejected);
      expect(marker.existsSync(), isTrue);

      manifest.writeAsStringSync(jsonEncode({'kurzname': 'beispiel', 'schnittstelle': 2}));
      await install();
      expect(marker.existsSync(), isFalse);
      expect((await pluginsFinden(pluginsOrdner)).single.ladbar, isTrue);
      expect(keineStagingReste(), isTrue);
    });

    test('plugin.json muss an der Wurzel liegen und zum Kurznamen passen', () async {
      final falschWurzel = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('beispiel/plugin.json', jsonEncode(_manifest())),
        _datei('beispiel/beispiel.sh', 'ok'),
      ]);
      await expectLater(
        pluginAusArchivInstallieren(falschWurzel, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('plugin.json'))),
      );

      final falschKurzname = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(kurzname: 'anderes'))),
        _datei('beispiel.sh', 'ok'),
      ]);
      await expectLater(
        pluginAusArchivInstallieren(falschKurzname, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('Kurzname'))),
      );
      expect(pluginsOrdner.listSync(), isEmpty);
      expect(keineStagingReste(), isTrue);
    });

    test('Update ersetzt bestehenden Plugin-Ordner atomar; bei Fehler bleibt alter Stand erhalten', () async {
      final v1 = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.0.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(version: '2.0.0'))),
        _datei('beispiel.sh', 'v1', mode: 0x1ed),
        _datei('alt.txt', 'nur in v1'),
      ]);
      await pluginAusArchivInstallieren(v1, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64');
      expect(File(p.join(pluginsOrdner.path, 'beispiel', 'alt.txt')).existsSync(), isTrue);

      // Fehlerhaftes Update lässt v1 unberührt
      final kaputt = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.1.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(version: '2.1.0'))),
        _datei('beispiel.sh', 'v2'),
        _datei('../ausbruch.txt', 'boese'),
      ]);
      await expectLater(
        pluginAusArchivInstallieren(kaputt, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64'),
        throwsA(isA<PluginArchivFehler>()),
      );
      expect(File(p.join(pluginsOrdner.path, 'beispiel', 'alt.txt')).existsSync(), isTrue);

      // Gültiges Update ersetzt v1 vollständig
      final v2 = _zipSchreiben(downloadOrdner, 'beispiel_linux_x64_2.1.0.moocp', [
        _datei('plugin.json', jsonEncode(_manifest(version: '2.1.0'))),
        _datei('beispiel.sh', 'v2', mode: 0x1ed),
        _datei('neu.txt', 'nur in v2'),
      ]);
      final res = await pluginAusArchivInstallieren(v2, pluginsOrdner: pluginsOrdner, system: 'linux', arch: 'x64');
      expect(res.beschreibung.version, '2.1.0');
      expect(File(p.join(pluginsOrdner.path, 'beispiel', 'alt.txt')).existsSync(), isFalse);
      expect(File(p.join(pluginsOrdner.path, 'beispiel', 'neu.txt')).existsSync(), isTrue);
      expect(keineStagingReste(), isTrue);
    });

    group('program named without .exe', () {
      File archive(String system, {required List<String> files}) =>
          _zipSchreiben(downloadOrdner, 'beispiel_${system}_x64_2.0.0.moocp', [
            _datei('plugin.json', jsonEncode(_manifest(programm: 'beispiel'))),
            for (final name in files) _datei(name, 'ok', mode: 0x1ed),
          ]);

      Future<PluginArchivInstallation> install(File zip, String system) =>
          pluginAusArchivInstallieren(zip, pluginsOrdner: pluginsOrdner, system: system, arch: 'x64');

      test('installs and loads the .exe on Windows', () async {
        await install(archive('windows', files: ['beispiel.exe']), 'windows');

        final entry = (await pluginsFinden(pluginsOrdner, windows: true)).single;
        expect(entry.fehler, isNull);
      });

      test('is refused on Linux and macOS when only the .exe is there', () async {
        for (final system in ['linux', 'macos']) {
          await expectLater(
            install(archive(system, files: ['beispiel.exe']), system),
            throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('fehlt im Archiv'))),
          );
        }
        expect(pluginsOrdner.listSync(), isEmpty);
      });

      test('is still refused on Windows when neither file is there', () async {
        await expectLater(
          install(archive('windows', files: ['anderes.exe']), 'windows'),
          throwsA(isA<PluginArchivFehler>().having((e) => e.grund, 'grund', contains('„.exe“'))),
        );
        expect(pluginsOrdner.listSync(), isEmpty);
      });

      test('means the named file before the .exe, and a folder is not that file', () {
        final folder = Directory(p.join(wurzel.path, 'resolve'))..createSync();
        File(p.join(folder.path, 'tool.exe')).writeAsStringSync('');
        String? resolved() => resolveProgram(folder.path, 'tool', windows: true);

        Directory(p.join(folder.path, 'tool')).createSync();
        expect(resolved(), p.join(folder.path, 'tool.exe'));

        Directory(p.join(folder.path, 'tool')).deleteSync();
        File(p.join(folder.path, 'tool')).writeAsStringSync('');
        expect(resolved(), p.join(folder.path, 'tool'));
      });
    });

    group('ohne Programm', () {
      Map<String, Object?> nurSkill() => {
        ..._manifest()..remove('program'),
        'skills': ['beispiel'],
      };

      test('ein Archiv für alle Systeme installiert sich auf jedem System, ohne Programm', () async {
        final zip = _zipSchreiben(downloadOrdner, 'beispiel_2.0.0.moocp', [
          _datei('plugin.json', jsonEncode(nurSkill())),
          _datei('skills/beispiel/SKILL.md', 'x'),
        ]);
        for (final (system, arch) in [('linux', 'x64'), ('windows', 'arm64'), ('macos', 'arm64')]) {
          final ziel = Directory(p.join(wurzel.path, system))..createSync();
          final r = await pluginAusArchivInstallieren(zip, pluginsOrdner: ziel, system: system, arch: arch);
          expect(r.beschreibung.programm, isNull);
        }
      });
    });
  });
}
