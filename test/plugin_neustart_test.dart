// Neustart anbieten, wenn ein Plugin erst mit dem nächsten Start läuft (#539):
// die Frage nach der Zustimmung, beide Knöpfe, der Knopf auf der Karte und
// das Hilfsprogramm, das moocp nach dem Beenden wieder startet.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/plattform/neustart.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/zustand.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/echte_ein_ausgabe.dart';

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei() : super();

  @override
  Future<void> speichern() async {}
}

class _LaufendeFake extends Fake implements LaufendePlugins {
  bool laeuftJetzt = false;
  final _aenderungen = ChangeNotifier();

  void laufenLassen() {
    laeuftJetzt = true;
    _aenderungen.notifyListeners();
  }

  @override
  Listenable get aenderungen => _aenderungen;

  @override
  bool laeuft(PluginEintrag e) => laeuftJetzt;

  @override
  bool startetNeu(PluginEintrag e) => false;

  @override
  String? startfehler(PluginEintrag e) => null;

  @override
  bool ausgefallen(PluginEintrag e) => false;

  @override
  PluginZustandsmeldung? zustand(PluginEintrag e) => null;

  @override
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) => const [];
}

File _archiv(Directory ordner) {
  final manifest = {
    'name': 'Neustart-Plugin',
    'shortName': 'neustartplg',
    'version': '1.0.0',
    'apiVersion': 3,
    'program': 'start.sh',
    'publisher': 'Test-Autor',
  };
  final archiv = Archive()
    ..addFile(ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))))
    ..addFile(ArchiveFile.bytes('start.sh', utf8.encode('#!/bin/sh\n'))..mode = 0x1ed);
  final bytes = ZipEncoder().encode(archiv);
  const name = 'neustartplg_linux_x64_1.0.0.moocp';
  final zip = File(p.join(ordner.path, name))..writeAsBytesSync(bytes);
  File('${zip.path}.sha256').writeAsStringSync('${sha256.convert(bytes)}  $name\n');
  return zip;
}

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');

  group('PluginsBereich: Neustart anbieten', () {
    late Directory wurzel;
    late Directory pluginsDir;
    late _LaufendeFake laufende;
    late Plugins plugins;
    var neustarts = 0;

    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_plugin_neustart_');
      pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
      laufende = _LaufendeFake();
      neustarts = 0;
    });

    tearDown(() => ordnerLoeschen(wurzel));

    /// Installiert das Plugin aus der Datei und stimmt zu; danach steht die
    /// Frage da.
    Future<void> installierenUndZustimmen(WidgetTester tester) async {
      final zip = _archiv(wurzel);
      final protokoll = Protokoll();
      plugins = Plugins(_EinstellungenOhneDatei(), protokoll, []);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              laufende: laufende,
              protokoll: protokoll,
              pluginsOrdner: pluginsDir,
              dateiWaehlen: () async => zip,
              archivSystem: 'linux',
              archivArch: 'x64',
              appNeustarten: () async => neustarts++,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('plugins-menue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin-aus-datei-installieren')));
      await bisErfuellt(
        tester,
        () => find.text('Plugin zulassen').evaluate().isNotEmpty,
        was: 'Zustimmung nach der Installation',
        diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
      );
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await bisErfuellt(
        tester,
        () => find.text('moocp neu starten?').evaluate().isNotEmpty,
        was: 'Frage nach dem Neustart',
        vorstellen: const Duration(milliseconds: 20),
        diagnose: () => '${protokoll.eintraege.map((e) => e.text).toList()}',
      );
    }

    testWidgets('„Jetzt neu starten“ startet moocp neu', (tester) async {
      await installierenUndZustimmen(tester);
      expect(
        find.text('Das Plugin wird erst nach einem Neustart von moocp aktiv. Jetzt neu starten?'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('plugin-neustart-jetzt')));
      await tester.pumpAndSettle();
      expect(neustarts, 1);
      expect(find.text('moocp neu starten?'), findsNothing);
    });

    testWidgets('„Später“ ändert nichts; der Knopf auf der Karte bleibt und verschwindet, wenn das Plugin läuft', (
      tester,
    ) async {
      await installierenUndZustimmen(tester);
      await tester.tap(find.byKey(const Key('plugin-neustart-spaeter')));
      await tester.pumpAndSettle();
      expect(neustarts, 0);
      expect(find.text('Zugestimmt'), findsOneWidget);

      final knopf = find.byKey(const Key('plugin-app-neustarten-neustartplg'));
      expect(find.text('Das Plugin läuft ab dem nächsten Start von moocp.'), findsOneWidget);
      expect(knopf, findsOneWidget);
      expect(find.text('moocp neu starten'), findsOneWidget);

      await tester.tap(knopf);
      await tester.pumpAndSettle();
      expect(neustarts, 1);

      laufende.laufenLassen();
      await tester.pumpAndSettle();
      expect(knopf, findsNothing);
      expect(find.textContaining('nächsten Start'), findsNothing);
    });
  });

  group('Neustart-Hilfsprogramm', () {
    test('Mac und Linux: wartet auf die Prozessnummer und startet die Datei', () async {
      String? programm;
      List<String>? args;
      ProcessStartMode? gesehen;
      await appNeustartVorbereiten(
        prozess: 4242,
        programm: '/opt/moocp/moocp',
        windows: false,
        starter: (pr, a, {modus = ProcessStartMode.detached, dazu = const {}}) async {
          programm = pr;
          args = a;
          gesehen = modus;
          expect(dazu, isEmpty);
          throw _Gestartet();
        },
      ).catchError((Object _) {});
      expect(programm, '/bin/sh');
      expect(args!.sublist(args!.length - 2), ['4242', '/opt/moocp/moocp']);
      expect(args!.join(' '), contains('kill -0'));
      expect(gesehen, ProcessStartMode.detached);
    });

    test('Windows: Pfad und Prozessnummer gehen über die Umgebung, nicht über die Befehlszeile', () async {
      Map<String, String>? umgebung;
      List<String>? args;
      await appNeustartVorbereiten(
        prozess: 77,
        programm: r'C:\Programme\moocp\moocp.exe',
        windows: true,
        starter: (pr, a, {modus = ProcessStartMode.detached, dazu = const {}}) async {
          expect(pr, 'powershell.exe');
          args = a;
          umgebung = dazu;
          throw _Gestartet();
        },
      ).catchError((Object _) {});
      expect(umgebung, {'MOOCP_NEUSTART_PID': '77', 'MOOCP_NEUSTART_EXE': r'C:\Programme\moocp\moocp.exe'});
      expect(args!.join(' '), isNot(contains('Programme')));
    });

    test('Das Hilfsprogramm startet die Datei erst, nachdem der Prozess zu Ende ist', () async {
      if (Platform.isWindows) return;
      final ordner = Directory.systemTemp.createTempSync('moocp_neustart_hilfe_');
      addTearDown(() => ordner.deleteSync(recursive: true));
      final marke = File(p.join(ordner.path, 'gestartet'));
      final skript = File(p.join(ordner.path, 'start.sh'))
        ..writeAsStringSync('#!/bin/sh\ndate +%s%N > "${marke.path}"\n')
        ..createSync();
      Process.runSync('chmod', ['+x', skript.path]);
      final alt = await Process.start('sleep', ['1']);
      await appNeustartVorbereiten(prozess: alt.pid, programm: skript.path, windows: false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(marke.existsSync(), isFalse, reason: 'der alte Prozess läuft noch');
      await alt.exitCode;
      for (var i = 0; i < 50 && !marke.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(marke.existsSync(), isTrue, reason: 'nach dem Ende startet die Datei');
    });

    test('Das AppImage startet sich über seinen eigenen Pfad, sonst die laufende Datei', () {
      expect(
        neustartProgramm(
            umgebung: {'APPIMAGE': '/home/x/moocp.AppImage', 'APPDIR': '/tmp/.mount_x'}, laufend: '/tmp/.mount_x/moocp', linux: true),
        '/home/x/moocp.AppImage',
      );
      expect(neustartProgramm(umgebung: {}, laufend: '/opt/moocp/moocp', linux: true), '/opt/moocp/moocp');
      expect(
        neustartProgramm(umgebung: {'APPIMAGE': '/x.AppImage'}, laufend: r'C:\moocp.exe', linux: false),
        r'C:\moocp.exe',
      );
    });
  });
}

/// Das Double startet nichts; der Wurf bricht den Aufruf nach dem Festhalten ab.
class _Gestartet implements Exception {}
