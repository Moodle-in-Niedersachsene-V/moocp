// Smoke test of an unpacked plugin folder, without source next to it: starts
// the program as moocp starts it, checks the skills and the tool list, and ends
// it. The release build (.github/workflows/release.yml) runs it on every system
// against the unpacked archive.
//
//   dart run tool/smoke.dart <plugin folder>
//
// Everything it expects comes from plugin.json; a plugin copied from this
// example passes without changes. The moocp app is not played: a program that
// needs its address at start finds nobody there. Only dart:io, so that no
// package is added.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _key = 'smoke-schluessel-0123456789';

/// How long the whole run may take.
const _overall = Duration(minutes: 2);

/// The running plugin, so that an abort ends it too.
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

/// A call of a tool of your own belongs here, and this is the only place to
/// adapt if you want to check more, for example:
///
///     final answer = await mcp.request('tools/call', {
///       'name': 'shortname_tool',
///       'arguments': <String, Object?>{},
///     });
///     _check(answer['isError'] != true, 'Werkzeug gescheitert: $answer');
///
/// moocp is not there: only a tool that works without the app succeeds here.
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

  // How moocp ends a plugin: the message, then the end of standard input. A
  // plugin may exit inside its handler, so the reply may be missing; like
  // moocp, wait at most a second and ignore errors.
  try {
    await mcp
        .request('notifications/moocp/ende', null)
        .timeout(const Duration(seconds: 1));
  } catch (_) {
    // Gone or no longer answering; the exit check below decides.
  }
  try {
    await process.stdin.close();
  } catch (_) {
    // The pipe is broken once the program has exited.
  }
  await process.exitCode.timeout(
    const Duration(seconds: 3),
    onTimeout: () =>
        _fail('das Programm endet nicht binnen 3 Sekunden (moocp bricht ab)'),
  );
  stdout.writeln(
    'Start, ${skills.length} Skills, ${tools.length} Werkzeuge und Ende: gut.',
  );
}

/// Only as much MCP over Streamable HTTP as the test needs.
class _Mcp {
  _Mcp(this.port, this.ended);

  final int port;
  final bool Function() ended;
  final _client = HttpClient();
  String? _session;
  int _id = 0;

  /// `initialize` as moocp sends it; returns the server's capabilities.
  Future<Map<String, dynamic>> start() async {
    final result = await request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': {
        'experimental': {
          // A port nobody answers on: moocp is not there.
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
        // On the first call the program may not be listening yet.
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

  /// A server answers with JSON or with server-sent events.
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
