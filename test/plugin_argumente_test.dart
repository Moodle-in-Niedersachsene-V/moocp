// Die `argumente` eines Programms (E46), mit denen ein Plugin seine Laufzeit
// mitbringt. Alles in Temp-Ordnern, mit erfundenen Angaben.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart' show EinstellungenOhneDatei, ordnerLoeschen;

/// Legt das Plugin [manifest] im Ordner `laufzeit` unter [plugins] an.
Directory _pluginOrdner(Directory plugins, Map<String, Object?> manifest) {
  final ordner = Directory(p.join(plugins.path, 'laufzeit'))..createSync(recursive: true);
  File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(
    jsonEncode({
      'name': 'Laufzeit',
      'shortName': 'laufzeit',
      'version': '1.0.0',
      'apiVersion': 3,
      'tools': true,
      'publisher': 'Beispiel-Projekt',
      ...manifest,
    }),
  );
  return ordner;
}

/// Ein Starter, der festhält, was er starten sollte, und nichts startet.
class _Starter {
  final aufrufe = <(String, List<String>)>[];

  Future<Process> call(
    String programm,
    List<String> argumente, {
    required Map<String, String> umgebung,
    required String arbeitsordner,
  }) async {
    aufrufe.add((programm, argumente));
    throw ProcessException(programm, argumente);
  }
}

void main() {
  final profil = Profil.migriert('https://moodle.schule.example');
  late Directory wurzel;
  late Directory pluginsDir;
  late Protokoll protokoll;
  late EinstellungenOhneDatei einstellungen;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('moocp_ohne_programm_');
    pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync();
    protokoll = Protokoll();
    einstellungen = EinstellungenOhneDatei();
  });
  tearDown(() => ordnerLoeschen(wurzel));

  Future<(Plugins, PluginEintrag)> zugestimmt() async {
    final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
    final e = plugins.eintraege.single;
    await plugins.entscheiden(e, zugestimmt: true, profile: {profil.kennung});
    return (plugins, e);
  }

  group('argumente', () {
    test('stehen in ihrer Reihenfolge vor --port <Port>', () async {
      final ordner = _pluginOrdner(pluginsDir, {
        'program': 'laufzeit',
        'arguments': ['app/server.js', '--leise'],
      });
      File(p.join(ordner.path, 'laufzeit')).writeAsStringSync('x');
      final (plugins, _) = await zugestimmt();

      final starter = _Starter();
      final laufende = LaufendePlugins(protokoll, starter: starter.call);
      addTearDown(laufende.beenden);
      await laufende.starten(plugins, eingebaut: {});

      final (programm, argumente) = starter.aufrufe.first;
      expect(programm, p.join(ordner.path, 'laufzeit'));
      expect(argumente, ['app/server.js', '--leise', '--port', matches(RegExp(r'^\d+$'))]);
    });
  });
}
