// Zweite Instanz neben der normalen App (MOOCP_INSTANZ, #612, Mac #665): eigene
// Ordner für Einstellungen, Laufzeit und Kanal, keine KI-Werkzeuge; unter Linux
// kein Schlüsselbund, auf dem Mac ein eigener Dienstname.
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/einzelstart.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/plattform/mac_schluesselbund.dart';
import 'package:moocp/plattform/privater_ordner.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/downloads.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _System implements PrivatSystem {
  @override
  int get uid => 1000;
  @override
  DateiAngabe? angabe(String pfad) => const DateiAngabe(ordner: true, uid: 1000, modus: 0x1c0, verknuepfung: false);
  @override
  void anlegen(String pfad) {}
}

void main() {
  const test_ = {'HOME': '/home/e', 'XDG_RUNTIME_DIR': '/run/x', instanzVariable: 'test'};

  group('Ordner', () {
    test('Einstellungen liegen unter Linux neben, nie in den normalen', () {
      expect(einstellungenOrdnerFuer(test_, macos: false, linux: true), p.join('/home/e', '.config', 'moocp-test'));
      expect(einstellungenOrdnerFuer({...test_, instanzVariable: ''}, macos: false, linux: true), p.join('/home/e', '.config', 'moocp'));
    });

    test('ein ungültiger Name fällt nie auf die normale App zurück', () {
      for (final name in ['../x', 'A', 'a/b', '-a', 'a' * 17]) {
        expect(() => instanzName({instanzVariable: name}), throwsStateError, reason: name);
      }
    });

    test('Laufzeitordner und Kanal sind eigene', () {
      expect(
        privatesBasisPfad(umgebung: test_, system: _System()),
        '/run/x/moocp-test',
      );
      final orte = kanalOrdnerKetten(test_, macos: false, system: _System()).map((k) => k.last).toList();
      expect(orte, contains('/run/x/moocp-test/kanal'));
      expect(orte, contains('/tmp/moocp-1000-test/kanal'));
      expect(orte.where((o) => o.contains('/moocp/') || o.contains('moocp-1000/')), isEmpty);
    }, skip: !Platform.isLinux);
  });

  test('under Windows settings lie next to those of the normal app', () {
    const normal = {'APPDATA': r'C:\Users\e\AppData\Roaming'};
    final second = einstellungenOrdnerFuer({...normal, instanzVariable: 'test'}, macos: false);
    expect(p.basename(second), endsWith('moocp-test'));
    expect(second, isNot(einstellungenOrdnerFuer(normal, macos: false)));
  });

  group('auf dem Mac', () {
    const normal = {'HOME': '/Users/e'};
    const zweite = {...normal, instanzVariable: 'test'};
    const basis = '/Users/e/Library/Application Support';

    test('Einstellungen, Protokoll und Plugins liegen neben, nie in den normalen', () {
      expect(einstellungenOrdnerFuer(normal, macos: true), '$basis/moocp');
      expect(einstellungenOrdnerFuer(zweite, macos: true), '$basis/moocp-test');
      expect(pluginsOrdnerFuer(zweite, macos: true), '$basis/moocp-test/plugins');
      expect(pluginDatenOrdnerFuer(zweite, macos: true), '$basis/moocp-test/plugin-daten');
      expect(sicherungenOrdnerFuer(zweite, macos: true), '$basis/moocp-test/sicherungen');
      expect(
        () => einstellungenOrdnerFuer({...normal, instanzVariable: '../x'}, macos: true),
        throwsStateError,
      );
    });

    test('der MCP-Kanal ist ein eigener, auch im kurzen Ort', () {
      List<String> kanaele(Map<String, String> umgebung) =>
          kanalOrdnerKetten(umgebung, macos: true, system: _System()).map((k) => k.last).toList();
      expect(kanaele(normal), ['$basis/moocp/kanal', '/tmp/moocp-1000/kanal']);
      expect(kanaele(zweite), ['$basis/moocp-test/kanal', '/tmp/moocp-1000-test/kanal']);
    });

    test('Arbeitsordner und Downloads leeren die der normalen App nicht', () async {
      final temp = await Directory.systemTemp.createTemp('moocp-instanz-');
      addTearDown(() => temp.delete(recursive: true));
      final (a, _) = Arbeitsordner.einrichten(temp: temp.path, linux: false, macos: true, umgebung: normal);
      final (d, _) = PluginDownloads.einrichten(basis: temp.path, linux: false, macos: true, umgebung: normal);
      final dateien = [File(p.join(a.pfad, 'a')), File(p.join(d.wurzel, 'd'))]..forEach((f) => f.createSync());

      final (b, _) = Arbeitsordner.einrichten(temp: temp.path, linux: false, macos: true, umgebung: zweite);
      final (e, _) = PluginDownloads.einrichten(basis: temp.path, linux: false, macos: true, umgebung: zweite);

      expect(b.pfad, isNot(a.pfad));
      expect(e.wurzel, isNot(d.wurzel));
      expect(dateien.every((f) => f.existsSync()), isTrue);
    });

    test('die Einzelstart-Sperre gilt je Instanz', () async {
      // Unter /tmp: Ein Socket-Pfad fasst nur gut 100 Zeichen.
      final heim = await Directory('/tmp').createTemp('mi');
      addTearDown(() => heim.delete(recursive: true));
      Future<Einzelstart?> starten(Map<String, String> umgebung) async {
        final sperre = await Einzelstart.sichern(
          einstellungenOrdnerFuer({...umgebung, 'HOME': heim.path}, macos: true),
          unix: true,
        );
        if (sperre != null) addTearDown(sperre.schliessen);
        return sperre;
      }

      expect(await starten(normal), isNotNull);
      expect(await starten(zweite), isNotNull);
      expect(await starten(zweite), isNull);
      expect(await starten(normal), isNull);
    }, skip: Platform.isWindows);

    test('der Schlüsselbund hat je Instanz einen eigenen Dienstnamen', () {
      final ohne = macSchluesselbundOptionen(normal);
      expect(ohne.accountName, AppleOptions.defaultAccountName);
      expect(ohne.usesDataProtectionKeychain, isFalse);
      final namen = [
        ohne.accountName,
        macSchluesselbundOptionen(zweite).accountName,
        macSchluesselbundOptionen({...normal, instanzVariable: 'probe'}).accountName,
      ];
      expect(namen.toSet(), hasLength(3));
    });
  }, skip: Platform.isWindows);

  group('in der Testinstanz', () {
    setUp(() => umgebungFuerOrte = {...umgebungFuerOrte!, instanzVariable: 'test'});
    tearDown(() => umgebungFuerOrte = {...umgebungFuerOrte!}..remove(instanzVariable));

    test('gibt es keine KI-Werkzeuge zum Einrichten oder Austragen', () {
      expect(alleWerkzeuge(EinrichtungsUmgebung(variablen: {'HOME': '/home/e', instanzVariable: 'test'})), isEmpty);
    });

    test('speichert die App keine Anmeldung', () async {
      SharedPreferences.setMockInitialValues({'anmeldung.merken': true, 'anmeldung.instanzbenutzer': 'e.mustermann'});
      await Anmeldedaten.speichern('neu', 'geheim', instanzadresse: 'https://moodle.schule.example');
      await Anmeldedaten.loeschen();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue);
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      expect((await Anmeldedaten.laden()).merken, isFalse);
    });

    test('bleibt der Schlüsselbund auch für Plugins unberührt', () async {
      final speicher = SystemGeheimnisSpeicher();
      expect(await speicher.lesen('x'), isNull);
      await speicher.loeschen('x');
      await expectLater(speicher.schreiben('x', 'y'), throwsA(isA<SchluesselbundFehler>()));
    });
  }, skip: Platform.isMacOS);
}
