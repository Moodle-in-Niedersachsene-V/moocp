// Rauchtest eines entpackten Plugin-Ordners, ohne Quelltext daneben: Er
// startet das Programm, wie moocp es startet, prüft die Skills und die
// Werkzeugliste und beendet es. Der Release-Bau (.github/workflows/release.yml)
// ruft ihn auf jedem System mit dem ausgepackten Archiv auf.
//
//   dart run tool/smoke.dart <Plugin-Ordner>
//
// Alles, was er erwartet, liest er aus plugin.json; ein aus diesem Beispiel
// kopiertes Plugin besteht ihn ohne Änderung. Die moocp-App wird nicht
// nachgestellt: Wer beim Start ihre Adresse braucht, findet dort niemanden.
// Nur dart:io, damit kein Paket hinzukommt.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _key = 'smoke-schluessel-0123456789';

/// So lange darf der ganze Lauf dauern.
const _overall = Duration(minutes: 2);

/// Das laufende Plugin, damit auch ein Abbruch es beendet.
Process? _plugin;

class _Failed implements Exception {
  _Failed(this.reason);
  final String reason;

  @override
  String toString() => reason;
}

Never _fail(String reason) => throw _Failed(reason);

void _check(bool condition, String reason) {
  if (!condition) _fail(reason);
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Aufruf: dart run tool/smoke.dart <Plugin-Ordner>');
    exit(2);
  }
  Timer(_overall, () => _abort('nicht fertig nach $_overall'));
  try {
    await _smoke(Directory(arguments.single).absolute.path);
  } catch (error) {
    _abort('$error');
  }
  stdout.writeln('Rauchtest bestanden.');
  exit(0);
}

Never _abort(String reason) {
  _plugin?.kill();
  stderr.writeln('Rauchtest gescheitert: $reason');
  exit(1);
}

/// Ein Aufruf eines eigenen Werkzeugs gehört hierher, und nur hierher muss
/// angepasst werden, wer mehr prüfen will, etwa:
///
///     final answer = await mcp.request('tools/call', {
///       'name': 'kurzname_werkzeug',
///       'arguments': <String, Object?>{},
///     });
///     _check(answer['isError'] != true, 'Werkzeug gescheitert: $answer');
///
/// moocp ist dabei nicht da: Nur ein Werkzeug, das ohne die App auskommt,
/// gelingt hier.
Future<void> _ownCall(_Mcp mcp) async {}

Future<void> _smoke(String folder) async {
  final description = File('$folder/plugin.json');
  _check(description.existsSync(), 'plugin.json fehlt in $folder');
  final plugin =
      jsonDecode(description.readAsStringSync()) as Map<String, dynamic>;
  final shortName = plugin['shortName'] as String;

  final skills = [
    ...?(plugin['skills'] as List?)?.cast<String>(),
    ...?(plugin['optionalSkills'] as Map?)?.keys.cast<String>(),
  ];
  for (final skill in skills) {
    _check(
      File('$folder/skills/$skill/SKILL.md').existsSync(),
      'Skill $skill fehlt',
    );
  }

  final program = '$folder/${plugin['program']}';
  _check(File(program).existsSync(), 'Programm $program fehlt');

  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  final process = _plugin = await Process.start(
    program,
    [...?(plugin['arguments'] as List?)?.cast<String>(), '--port', '$port'],
    environment: {'MOOCP_PLUGIN_SCHLUESSEL': _key},
    workingDirectory: folder,
  );
  var ended = false;
  unawaited(process.exitCode.then((_) => ended = true));
  unawaited(process.stdout.drain<void>());
  unawaited(process.stderr.forEach(stderr.add));

  final mcp = _Mcp(port, () => ended);
  final capabilities = await mcp.start();

  final tools = <String>[];
  if (capabilities.containsKey('tools')) {
    String? cursor;
    do {
      final page = await mcp.request('tools/list', {'cursor': ?cursor});
      tools.addAll([
        for (final tool in page['tools'] as List)
          (tool as Map)['name'] as String,
      ]);
      cursor = page['nextCursor'] as String?;
    } while (cursor != null);
  }
  if (plugin['tools'] == true) {
    _check(tools.isNotEmpty, 'plugin.json sagt tools: true, keines gemeldet');
    for (final name in tools) {
      _check(
        name.startsWith('${shortName}_'),
        'Werkzeug $name beginnt nicht mit ${shortName}_',
      );
    }
  } else {
    _check(tools.isEmpty, 'Werkzeuge ohne tools: true in plugin.json: $tools');
  }
  await _ownCall(mcp);

  // So beendet moocp ein Plugin: Nachricht, dann Ende der Standardeingabe.
  await mcp.request('notifications/moocp/ende', null);
  await process.stdin.close();
  await process.exitCode.timeout(
    const Duration(seconds: 3),
    onTimeout: () =>
        _fail('das Programm endet nicht binnen 3 Sekunden (moocp bricht ab)'),
  );
  stdout.writeln(
    'Start, ${skills.length} Skills, ${tools.length} Werkzeuge und Ende: gut.',
  );
}

/// Nur so viel MCP über Streamable HTTP, wie der Test braucht.
class _Mcp {
  _Mcp(this.port, this.ended);

  final int port;
  final bool Function() ended;
  final _client = HttpClient();
  String? _session;
  int _id = 0;

  /// `initialize`, wie moocp es schickt; liefert die Fähigkeiten des Servers.
  Future<Map<String, dynamic>> start() async {
    final result = await request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': {
        'experimental': {
          // Ein Port, auf dem niemand antwortet: moocp ist nicht da.
          'moocp': {'schnittstelle': 3, 'adresse': 'http://127.0.0.1:9'},
        },
      },
      'clientInfo': {'name': 'smoke', 'version': '1.0.0'},
    });
    await request('notifications/initialized', null);
    return (result['capabilities'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> request(
    String method,
    Map<String, Object?>? params,
  ) async {
    final id = method.startsWith('notifications/') ? null : ++_id;
    final body = {
      'jsonrpc': '2.0',
      'id': ?id,
      'method': method,
      'params': ?params,
    };
    while (true) {
      final HttpClientRequest post;
      try {
        post = await _client.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
      } on SocketException {
        // Beim ersten Aufruf lauscht das Programm vielleicht noch nicht.
        if (ended()) _fail('das Programm hat sich beendet');
        if (_session != null) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        continue;
      }
      post.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream')
        ..set(HttpHeaders.authorizationHeader, 'Bearer $_key');
      if (_session != null) post.headers.set('mcp-session-id', _session!);
      post.add(utf8.encode(jsonEncode(body)));
      final response = await post.close();
      _session = response.headers.value('mcp-session-id') ?? _session;
      _check(
        response.statusCode == 200 || response.statusCode == 202,
        '$method: HTTP ${response.statusCode}',
      );
      if (id == null) {
        await response.drain<void>();
        return {};
      }
      final answer = await _answer(response, id);
      _check(answer['error'] == null, '$method: ${answer['error']}');
      return (answer['result'] as Map).cast<String, dynamic>();
    }
  }

  /// Ein Server antwortet mit JSON oder mit Server-Sent Events.
  Future<Map<String, dynamic>> _answer(
    HttpClientResponse response,
    int id,
  ) async {
    if (response.headers.contentType?.mimeType != 'text/event-stream') {
      return jsonDecode(await utf8.decoder.bind(response).join())
          as Map<String, dynamic>;
    }
    await for (final line
        in utf8.decoder.bind(response).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty) continue;
      final message = jsonDecode(data) as Map<String, dynamic>;
      if (message['id'] == id) return message;
    }
    _fail('keine Antwort im Ereignisstrom');
  }
}
