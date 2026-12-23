// Die `argumente` eines Programms (E46), mit denen ein Plugin seine Laufzeit
// mitbringt. Ohne Testbinding: Der Python-Test spricht über echtes HTTP mit
// seinem Server. Alles in Temp-Ordnern, mit erfundenen Angaben.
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
      'kurzname': 'laufzeit',
      'version': '1.0.0',
      'schnittstelle': 2,
      'werkzeuge': true,
      'herkunft': 'Beispiel-Projekt',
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

/// Ein MCP-Server in Python (nur Standardbibliothek) mit einem Werkzeug, das
/// nennt, mit welchen Argumenten er gestartet wurde.
const _pythonServer = r'''
import json, os, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port = int(sys.argv[sys.argv.index('--port') + 1])
key = os.environ['MOOCP_PLUGIN_SCHLUESSEL']

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, status, body=None):
        data = b'' if body is None else json.dumps(body).encode()
        self.send_response(status)
        if body is not None:
            self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.answer(405)

    do_DELETE = do_GET

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.headers['Authorization'] != 'Bearer ' + key:
            return self.answer(401)
        if 'id' not in request:
            return self.answer(202)
        method = request['method']
        if method == 'initialize':
            result = {'protocolVersion': request['params']['protocolVersion'],
                      'capabilities': {'tools': {}},
                      'serverInfo': {'name': 'argumente', 'version': '1'}}
        elif method == 'tools/list':
            result = {'tools': [{'name': 'laufzeit_argumente',
                                 'description': ' '.join(sys.argv[:-2]),
                                 'inputSchema': {'type': 'object'}}]}
        else:
            return self.answer(200, {'jsonrpc': '2.0', 'id': request['id'],
                                     'error': {'code': -32601, 'message': 'unknown'}})
        self.answer(200, {'jsonrpc': '2.0', 'id': request['id'], 'result': result})

server = ThreadingHTTPServer(('127.0.0.1', port), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
sys.stdin.read()
''';

String? _python() {
  for (final name in ['python3', 'python']) {
    try {
      if (Process.runSync(name, ['-c', 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)']).exitCode ==
          0) {
        return name;
      }
    } on ProcessException {
      // Nicht installiert.
    }
  }
  return null;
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
        'programm': 'laufzeit',
        'argumente': ['app/server.js', '--leise'],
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

    // Ein Plugin mit eigener Laufzeit, echt gestartet: `programm` ist hier ein
    // Verweis-Skript auf das Python des Rechners, das Skript liegt im
    // Plugin-Ordner und kommt aus `argumente`. Unter Windows gäbe es dafür
    // kein Verweis-Skript; dort ist dieser Weg nicht geprüft.
    final python = Platform.isWindows ? null : _python();
    test(
      'ein Plugin in Python startet über argumente und antwortet',
      () async {
        final ordner = _pluginOrdner(pluginsDir, {
          'programm': 'python',
          'argumente': ['server.py', '--gruss', 'hallo welt'],
        });
        File(p.join(ordner.path, 'python')).writeAsStringSync('#!/bin/sh\nexec $python "\$@"\n');
        Process.runSync('chmod', ['+x', p.join(ordner.path, 'python')]);
        File(p.join(ordner.path, 'server.py')).writeAsStringSync(_pythonServer);
        final (plugins, e) = await zugestimmt();

        final laufende = LaufendePlugins(protokoll);
        addTearDown(laufende.beenden);
        await laufende.starten(plugins, eingebaut: {});

        expect(laufende.startfehler(e), isNull);
        expect(laufende.werkzeuge(profil).single.beschreibung, 'server.py --gruss hallo welt');
      },
      skip: python == null ? 'braucht Python 3 und eine Unix-Shell' : false,
    );
  });
}
