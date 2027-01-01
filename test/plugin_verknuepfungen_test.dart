// Verknüpfungen im Plugin-Ordner (E42, #437):
// - macOS/Linux: relative Symlinks mit Ziel innerhalb des Plugin-Ordners erlaubt.
// - Windows: Junctions mit Ziel innerhalb des Plugin-Ordners erlaubt; Symlinks abgelehnt.
// - Prüfsumme erfasst jede Verknüpfung über ihr normalisiertes relatives Ziel.
// - Prüfung bei der Zustimmung und vor jedem Start; nach außen, gebrochen, Zyklus
//   oder geändertes Ziel → kein Start, Zustand „Problem“ mit Grund.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plattform/verknuepfung_windows.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/pruefsumme.dart';
import 'package:moocp/plugin/zustand.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';

Map<String, Object?> _manifest({String version = '1.0.0', String kurzname = 'beispiel', String programm = 'beispiel.exe'}) => {
  'name': 'Beispiel',
  'shortName': kurzname,
  'version': version,
  'apiVersion': 3,
  'program': programm,
  'publisher': 'Beispiel-Projekt',
};

Directory _plugin(
  Directory wurzel,
  String ordner, {
  Map<String, Object?>? manifest,
  Map<String, String> dateien = const {'beispiel.exe': 'Programm'},
}) {
  final d = Directory(p.join(wurzel.path, ordner))..createSync(recursive: true);
  File(p.join(d.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest ?? _manifest()));
  dateien.forEach((name, inhalt) {
    final f = File(p.join(d.path, name))..parent.createSync(recursive: true);
    f.writeAsStringSync(inhalt);
  });
  return d;
}

void main() {
  late Directory wurzel;

  setUp(() => wurzel = Directory.systemTemp.createTempSync('moocp_verknuepfungen_'));
  tearDown(() => ordnerLoeschen(wurzel));

  group(
    'Prüfsumme mit Symlinks (Linux/macOS)',
    skip: Platform.isWindows ? 'Symlink-Tests für POSIX laufen unter Linux/macOS.' : null,
    () {
      test('erlaubt relativen Datei-Symlink im Ordner und bleibt an anderem Ort stabil', () async {
        final a = _plugin(wurzel, 'a', dateien: {'beispiel.exe': 'P', 'lib/echt.txt': 'Inhalt'});
        Link(p.join(a.path, 'verweis.txt')).createSync('lib/echt.txt');

        final b = _plugin(wurzel, 'b', dateien: {'beispiel.exe': 'P', 'lib/echt.txt': 'Inhalt'});
        Link(p.join(b.path, 'verweis.txt')).createSync('lib/echt.txt');

        final summeA = await pluginPruefsumme(a);
        expect(summeA, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(await pluginPruefsumme(b), summeA);
      });

      test('Änderung des Symlink-Ziels ändert die Prüfsumme auch bei gleichem Dateiinhalt', () async {
        final d = _plugin(
          wurzel,
          'a',
          dateien: {'beispiel.exe': 'P', 'lib/eins.txt': 'gleich', 'lib/zwei.txt': 'gleich'},
        );
        final link = Link(p.join(d.path, 'verweis.txt'))..createSync('lib/eins.txt');
        final vorher = await pluginPruefsumme(d);

        link.deleteSync();
        link.createSync('lib/zwei.txt');
        expect(await pluginPruefsumme(d), isNot(vorher));
      });

      test('erlaubt Ordner-Symlinks und macOS-Framework-artige Verschachtelung', () async {
        final d = _plugin(
          wurzel,
          'a',
          dateien: {
            'beispiel.exe': 'P',
            'Foo.framework/Versions/A/Foo': 'bin',
            'Foo.framework/Versions/A/Resources/info.plist': 'plist',
          },
        );
        Link(p.join(d.path, 'Foo.framework', 'Versions', 'Current')).createSync('A');
        Link(p.join(d.path, 'Foo.framework', 'Foo')).createSync('Versions/Current/Foo');
        Link(p.join(d.path, 'Foo.framework', 'Resources')).createSync('Versions/Current/Resources');

        final summe = await pluginPruefsumme(d);
        expect(summe, matches(RegExp(r'^[0-9a-f]{64}$')));
      });

      test('lehnt absolutes Symlink-Ziel ab, auch wenn es in denselben Ordner zeigt', () async {
        final d = _plugin(wurzel, 'a', dateien: {'beispiel.exe': 'P', 'ziel.txt': 'X'});
        final absolut = p.join(d.resolveSymbolicLinksSync(), 'ziel.txt');
        Link(p.join(d.path, 'verweis')).createSync(absolut);

        await expectLater(
          pluginPruefsumme(d),
          throwsA(
            isA<PluginVerknuepfungsFehler>().having(
              (f) => f.grund,
              'grund',
              allOf(contains('absolut'), contains('relativ')),
            ),
          ),
        );
      });

      test('verhindert Symlink-Ausbruch über link/.. (Kernel- vs. lexikalische Auflösung)', () async {
        // top/ im Plugin-Ordner, a/b/s -> ../../top, a/b/evil -> s/../../x,
        // Köder a/x im Plugin-Ordner und x außerhalb: lexikalisches Kürzen von
        // s/.. sähe a/x, der Kernel löst aber erst s -> top auf und landet bei x
        // außerhalb des Plugin-Ordners.
        File(p.join(wurzel.path, 'x')).writeAsStringSync('aussen');
        final d = _plugin(
          wurzel,
          'plugin',
          dateien: {'beispiel.exe': 'P', 'a/x': 'koeder', 'top/leer.txt': 'ok'},
        );
        Directory(p.join(d.path, 'a', 'b')).createSync(recursive: true);
        Link(p.join(d.path, 'a', 'b', 's')).createSync('../../top');
        Link(p.join(d.path, 'a', 'b', 'evil')).createSync('s/../../x');

        await expectLater(pluginPruefsumme(d), throwsA(isA<PluginVerknuepfungsFehler>()));
      });

      test('lehnt relatives Symlink-Ziel außerhalb des Ordners ab', () async {
        final aussen = File(p.join(wurzel.path, 'aussen.txt'))..writeAsStringSync('geheim');
        final d = _plugin(wurzel, 'a');
        Link(p.join(d.path, 'raus')).createSync(p.relative(aussen.path, from: d.path));

        await expectLater(pluginPruefsumme(d), throwsA(isA<PluginVerknuepfungsFehler>()));
      });

      test('lehnt gebrochenen Symlink (verschwundenes Ziel) ab', () async {
        final d = _plugin(wurzel, 'a', dateien: {'beispiel.exe': 'P', 'ziel.txt': 'X'});
        Link(p.join(d.path, 'verweis')).createSync('ziel.txt');
        File(p.join(d.path, 'ziel.txt')).deleteSync();

        await expectLater(pluginPruefsumme(d), throwsA(isA<PluginVerknuepfungsFehler>()));
      });

      test('erkennt Symlink-Zyklen ohne Endlosschleife (Selbst-, Zweier- und Ordner-Vorfahren-Zyklus)', () async {
        // Selbst-Zyklus
        final selbst = _plugin(wurzel, 'selbst');
        Link(p.join(selbst.path, 'a')).createSync('a');
        await expectLater(pluginPruefsumme(selbst), throwsA(isA<PluginVerknuepfungsFehler>()));

        // Zweier-Zyklus
        final paar = _plugin(wurzel, 'paar');
        Link(p.join(paar.path, 'a')).createSync('b');
        Link(p.join(paar.path, 'b')).createSync('a');
        await expectLater(pluginPruefsumme(paar), throwsA(isA<PluginVerknuepfungsFehler>()));

        // Ordner-Vorfahren-Zyklus (sub/hoch -> ..)
        final hoch = _plugin(wurzel, 'hoch', dateien: {'beispiel.exe': 'P', 'sub/x.txt': 'X'});
        Link(p.join(hoch.path, 'sub', 'hoch')).createSync('..');
        await expectLater(pluginPruefsumme(hoch), throwsA(isA<PluginVerknuepfungsFehler>()));

        // Ordner-Vorfahren-Zyklus (sub/selbst -> .)
        final punkt = _plugin(wurzel, 'punkt', dateien: {'beispiel.exe': 'P', 'sub/x.txt': 'X'});
        Link(p.join(punkt.path, 'sub', 'selbst')).createSync('.');
        await expectLater(pluginPruefsumme(punkt), throwsA(isA<PluginVerknuepfungsFehler>()));
      });
    },
  );

  group('Windows-Junction-Logik (plattformunabhängig)', () {
    test('verknuepfungsArtAusWin32 erkennt Junction, Symlink und Unbekannt', () {
      expect(
        verknuepfungsArtAusWin32(win32AttributReparsePoint, win32ReparseTagMountPoint),
        VerknuepfungsArt.junction,
      );
      expect(
        verknuepfungsArtAusWin32(win32AttributReparsePoint | 0x10, win32ReparseTagSymlink),
        VerknuepfungsArt.symlink,
      );
      expect(
        verknuepfungsArtAusWin32(win32AttributReparsePoint, 0x80000017),
        VerknuepfungsArt.unbekannt,
      );
      expect(
        verknuepfungsArtAusWin32(0x10, win32ReparseTagMountPoint),
        VerknuepfungsArt.unbekannt,
      );
    });

    test('windowsJunctionZielRelativ normalisiert Ziele im Ordner und lehnt fremde Ziele ab', () {
      expect(
        windowsJunctionZielRelativ(r'C:\Users\Lehrkraft\moocp\plugins\meinplugin', r'\??\C:\Users\Lehrkraft\moocp\plugins\meinplugin\lib\sub'),
        'lib/sub',
      );
      expect(
        windowsJunctionZielRelativ(r'C:\Plugins\MeinPlugin', r'\\?\c:\plugins\meinplugin\Daten\V1\'),
        'Daten/V1',
      );
      // Prefix-Falle: meinplugin2 liegt NICHT in meinplugin.
      expect(
        windowsJunctionZielRelativ(r'C:\Plugins\meinplugin', r'C:\Plugins\meinplugin2\sub'),
        isNull,
      );
      // Außerhalb des Ordners, Volume-GUID und UNC-Pfad.
      expect(windowsJunctionZielRelativ(r'C:\Plugins\meinplugin', r'C:\Windows\System32'), isNull);
      expect(windowsJunctionZielRelativ(r'C:\Plugins\meinplugin', r'\??\Volume{12345678-1234-1234-1234-1234567890ab}\'), isNull);
      expect(windowsJunctionZielRelativ(r'C:\Plugins\meinplugin', r'\\server\freigabe\ordner'), isNull);
      // Wurzel selbst (Verzeichnis-Zyklus) wird abgelehnt.
      expect(windowsJunctionZielRelativ(r'C:\Plugins\meinplugin', r'C:\Plugins\meinplugin'), isNull);
      // 8.3-Kurzname (z. B. RUNNER~1) gegen langen Pfad über weitereWurzeln / zielKanonisch.
      expect(
        windowsJunctionZielRelativ(
          r'C:\Users\RUNNER~1\AppData\Local\Temp\plugin',
          r'\??\C:\Users\runneradmin\AppData\Local\Temp\plugin\lib\sub',
          weitereWurzeln: [r'C:\Users\runneradmin\AppData\Local\Temp\plugin'],
        ),
        'lib/sub',
      );
      expect(
        windowsJunctionZielRelativ(
          r'C:\Users\runneradmin\AppData\Local\Temp\plugin',
          r'\??\C:\Users\RUNNER~1\AppData\Local\Temp\plugin\lib\sub',
          zielKanonisch: r'C:\Users\runneradmin\AppData\Local\Temp\plugin\lib\sub',
        ),
        'lib/sub',
      );
    });

    test('Windows-Umgebung lehnt Symlinks im Plugin-Ordner strikt ab', () async {
        final d = _plugin(wurzel, 'win', dateien: {'beispiel.exe': 'P', 'echt/a.txt': 'X'});
        try {
          Link(p.join(d.path, 'verweis')).createSync('echt');
        } on FileSystemException {
          markTestSkipped('Verknüpfungen lassen sich hier nicht anlegen.');
          return;
        }
        final winSymlinkUmgebung = VerknuepfungsUmgebung(
          istWindows: true,
          art: (_) => VerknuepfungsArt.symlink,
        );
        await expectLater(
          pluginPruefsumme(d, umgebung: winSymlinkUmgebung),
          throwsA(
            isA<PluginVerknuepfungsFehler>().having(
              (f) => f.grund,
              'grund',
              contains('symbolischen Link'),
            ),
          ),
        );
      },
    );
  });

  group(
    'Zustimmung, Start und Zustand „Problem“ (Linux/macOS)',
    skip: Platform.isWindows ? 'Echte Symlink-Starttests laufen unter Linux/macOS.' : null,
    () {
      late Directory vorlage;
      late Set<String> eingebaut;
      final laufendeListe = <LaufendePlugins>[];

      setUpAll(() async {
        vorlage = Directory.systemTemp.createTempSync('moocp_verkn_beispiel_');
        await beispielUebersetzen(p.join(vorlage.path, beispielProgramm));
        File(p.join(beispielOrdner, 'plugin.json')).copySync(p.join(vorlage.path, 'plugin.json'));
        eingebaut = await eingebauteWerkzeuge();
      });

      tearDownAll(() => ordnerLoeschen(vorlage));

      tearDown(() async {
        for (final l in laufendeListe) {
          await l.beenden();
        }
        laufendeListe.clear();
      });

      Directory beispielKopieren(Directory pluginsWurzel) {
        final ordner = Directory(p.join(pluginsWurzel.path, 'beispiel'))..createSync(recursive: true);
        for (final f in vorlage.listSync().whereType<File>()) {
          f.copySync(p.join(ordner.path, p.basename(f.path)));
        }
        return ordner;
      }

      test('Plugin mit gültigem Symlink im Ordner (inkl. Symlink auf Programm) startet ohne Problem', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = beispielKopieren(pluginsOrdner);
        // Programm in Unterordner verschieben und per Symlink verknüpfen (wie macOS-Bundle).
        final bin = Directory(p.join(ordner.path, 'bin'))..createSync();
        File(p.join(ordner.path, beispielProgramm)).renameSync(p.join(bin.path, beispielProgramm));
        Link(p.join(ordner.path, beispielProgramm)).createSync('bin/$beispielProgramm');

        final protokoll = Protokoll();
        final profil = beispielProfil('standard', 'moodle', await freierPort());
        final einstellungen = EinstellungenOhneDatei(profile: [profil]);
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        expect(eintrag.ladbar, isTrue, reason: eintrag.fehler);

        await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'});
        final laufende = LaufendePlugins(protokoll);
        laufendeListe.add(laufende);
        await laufende.starten(plugins, eingebaut: eingebaut);

        expect(laufende.laeuft(eintrag), isTrue, reason: laufende.startfehler(eintrag));
        expect(laufende.zustand(eintrag), isNull);
      });

      test('Prüfung bei der Zustimmung lehnt inzwischen nach außen gebogene Verknüpfung ab', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = _plugin(pluginsOrdner, 'beispiel', dateien: {'beispiel.exe': 'P', 'lib/a.txt': 'X'});
        final link = Link(p.join(ordner.path, 'verweis.txt'))..createSync('lib/a.txt');

        final protokoll = Protokoll();
        final einstellungen = EinstellungenOhneDatei();
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        expect(eintrag.ladbar, isTrue);

        // Zwischen Laden und Zustimmung wird der Link nach außen umgebogen.
        final aussen = File(p.join(wurzel.path, 'aussen.txt'))..writeAsStringSync('fremd');
        link.deleteSync();
        link.createSync(p.relative(aussen.path, from: ordner.path));

        await expectLater(
          plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'}),
          throwsA(isA<PluginVerknuepfungsFehler>()),
        );
        expect(plugins.stand(eintrag).zustand, PluginZustand.offen);
        expect(einstellungen.plugins, isEmpty);
      });

      test('Verknüpfung nach außen nach Zustimmung: kein Start, Zustand „Problem“ mit Grund', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = beispielKopieren(pluginsOrdner);
        File(p.join(ordner.path, 'daten.txt')).writeAsStringSync('ok');
        final link = Link(p.join(ordner.path, 'verweis.txt'))..createSync('daten.txt');

        final protokoll = Protokoll();
        final einstellungen = EinstellungenOhneDatei();
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'});

        final aussen = File(p.join(wurzel.path, 'aussen.txt'))..writeAsStringSync('fremd');
        link.deleteSync();
        link.createSync(p.relative(aussen.path, from: ordner.path));

        final laufende = LaufendePlugins(protokoll);
        laufendeListe.add(laufende);
        await laufende.starten(plugins, eingebaut: eingebaut);

        expect(laufende.laeuft(eintrag), isFalse);
        final z = laufende.zustand(eintrag);
        expect(z, isNotNull);
        expect(z!.art, PluginZustandsart.problem);
        expect(z.text, contains('Verknüpfung'));
      });

      test('geändertes Ziel nach Zustimmung: kein Start, Zustand „Problem“ mit Grund', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = beispielKopieren(pluginsOrdner);
        File(p.join(ordner.path, 'eins.txt')).writeAsStringSync('gleich');
        File(p.join(ordner.path, 'zwei.txt')).writeAsStringSync('gleich');
        final link = Link(p.join(ordner.path, 'verweis.txt'))..createSync('eins.txt');

        final protokoll = Protokoll();
        final einstellungen = EinstellungenOhneDatei();
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'});

        link.deleteSync();
        link.createSync('zwei.txt');

        final laufende = LaufendePlugins(protokoll);
        laufendeListe.add(laufende);
        await laufende.starten(plugins, eingebaut: eingebaut);

        expect(laufende.laeuft(eintrag), isFalse);
        final z = laufende.zustand(eintrag);
        expect(z, isNotNull);
        expect(z!.art, PluginZustandsart.problem);
        expect(z.text, isNotEmpty);
      });

      test('schon beim Laden ungültige Verknüpfung: kein Start, Zustand „Problem“ mit Grund', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = _plugin(pluginsOrdner, 'beispiel');
        Link(p.join(ordner.path, 'kaputt')).createSync('fehlt.txt');

        final protokoll = Protokoll();
        final einstellungen = EinstellungenOhneDatei();
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        expect(eintrag.ladbar, isFalse);

        final laufende = LaufendePlugins(protokoll);
        laufendeListe.add(laufende);
        await laufende.starten(plugins, eingebaut: eingebaut);

        expect(laufende.laeuft(eintrag), isFalse);
        final z = laufende.zustand(eintrag);
        expect(z, isNotNull);
        expect(z!.art, PluginZustandsart.problem);
        expect(z.text, contains('Verknüpfung'));
      });

      test('nach Behebung des Verknüpfungsproblems und erfolgreichem Neustart verschwindet der Zustand „Problem“', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = beispielKopieren(pluginsOrdner);
        final ziel = File(p.join(ordner.path, 'daten.txt'))..writeAsStringSync('ok');
        Link(p.join(ordner.path, 'verweis.txt')).createSync('daten.txt');

        final protokoll = Protokoll();
        final einstellungen = EinstellungenOhneDatei();
        final plugins = await Plugins.laden(einstellungen, protokoll, pluginsOrdner);
        final eintrag = plugins.eintraege.single;
        await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'});

        // Ziel verschwindet → Start scheitert mit Zustand „Problem“.
        ziel.deleteSync();
        final laufende = LaufendePlugins(protokoll);
        laufendeListe.add(laufende);
        await laufende.starten(plugins, eingebaut: eingebaut);
        expect(laufende.laeuft(eintrag), isFalse);
        expect(laufende.zustand(eintrag)?.art, PluginZustandsart.problem);

        // Ziel wiederhergestellt → manueller Neustart klappt und entfernt den Zustand.
        ziel.writeAsStringSync('ok');
        expect(await laufende.neustarten(eintrag), isTrue);
        expect(laufende.laeuft(eintrag), isTrue);
        expect(laufende.zustand(eintrag), isNull);
      });

      test('geändertes Linkziel bei geschlossener App (erneutes Plugins.laden): kein Start, Zustand „Problem“', () async {
        final pluginsOrdner = Directory(p.join(wurzel.path, 'plugins'))..createSync();
        final ordner = beispielKopieren(pluginsOrdner);
        File(p.join(ordner.path, 'eins.txt')).writeAsStringSync('gleich');
        File(p.join(ordner.path, 'zwei.txt')).writeAsStringSync('gleich');
        final link = Link(p.join(ordner.path, 'verweis.txt'))..createSync('eins.txt');

        // Erster Lauf: laden und zustimmen, Einstellungen wie auf Platte serialisieren.
        final einstellungen1 = EinstellungenOhneDatei();
        final plugins1 = await Plugins.laden(einstellungen1, Protokoll(), pluginsOrdner);
        await plugins1.entscheiden(plugins1.eintraege.single, zugestimmt: true, profile: {'standard'});
        final json = jsonDecode(jsonEncode(einstellungen1.zuJson())) as Map<String, dynamic>;

        // App ist geschlossen; jemand ändert das Ziel der Verknüpfung auf ein anderes Ziel im Ordner.
        link.deleteSync();
        link.createSync('zwei.txt');

        // Neuer App-Start: Einstellungen und Plugins frisch laden.
        final einstellungen2 = Einstellungen.aus(json, Einstellungen());
        final protokoll2 = Protokoll();
        final plugins2 = await Plugins.laden(einstellungen2, protokoll2, pluginsOrdner);
        final eintrag2 = plugins2.eintraege.single;
        expect(plugins2.stand(eintrag2).zustand, PluginZustand.offen);

        final laufende = LaufendePlugins(protokoll2);
        laufendeListe.add(laufende);
        await laufende.starten(plugins2, eingebaut: eingebaut);

        expect(laufende.laeuft(eintrag2), isFalse);
        final z = laufende.zustand(eintrag2);
        expect(z, isNotNull);
        expect(z!.art, PluginZustandsart.problem);
        expect(z.text, contains('Verknüpfung'));
      });
    },
  );
}
