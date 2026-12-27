// A folder instead of GitHub, only for the marketplace and plugin updates and
// only for testing (docs/agents/testing.md): updates, recalls and
// "discontinued" can be walked through without touching the real marketplace.
//
// It takes effect only if everything comes together: a debug build with test
// mode (testschalter.dart), a second instance (MOOCP_INSTANZ, so never on
// Windows) and [testSourceVariable]. The second instance has its own settings,
// so an invented recall never ends up in those of the normal app.
//
// The allow list (updateliste.dart) checks the addresses first, as always. The
// folder holds `<owner>/<name>/<file>` per repository, exactly the files of its
// latest release.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../einstellungen_ort.dart';
import '../testschalter.dart';

const testSourceVariable = 'MOOCP_TEST_GITHUB';

/// The answer to [uri] from the test folder; null if GitHub is to be asked.
///
/// Asynchronous like a request: the caller writes to the protocol afterwards,
/// which must not happen while the window that asked is still being built.
Future<HttpClientResponse?> testSourceResponse(Uri uri) async {
  if (!testbetriebAktiv) return null;
  final root = locationEnvironment[testSourceVariable];
  if (root == null || root.isEmpty || !zweiteInstanz) return null;
  // api.github.com/repos/<o>/<r>/releases/latest
  // github.com/<o>/<r>/releases/latest/download/<file>
  // github.com/<o>/<r>/releases/download/<tag>/<file>
  final parts = uri.pathSegments;
  final bytes = uri.host == 'api.github.com'
      ? _release(Directory(p.join(root, parts[1], parts[2])), '${parts[1]}/${parts[2]}')
      : _content(File(p.join(root, parts[0], parts[1], parts.last)));
  return _Response(bytes);
}

List<int>? _content(File file) => file.existsSync() ? file.readAsBytesSync() : null;

/// What GitHub says about the latest release, built from the files in the
/// folder; the version is the one in its `plugin.json`.
List<int>? _release(Directory folder, String repository) {
  final description = _content(File(p.join(folder.path, 'plugin.json')));
  if (description == null) return null;
  final tag = 'v${(jsonDecode(utf8.decode(description)) as Map)['version']}';
  return utf8.encode(jsonEncode({
    'tag_name': tag,
    'assets': [
      for (final file in folder.listSync().whereType<File>())
        {
          'name': p.basename(file.path),
          'size': file.lengthSync(),
          'browser_download_url': 'https://github.com/$repository/releases/download/$tag/${p.basename(file.path)}',
        },
    ],
  }));
}

/// As much of a response as update.dart reads.
class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this._bytes);

  final List<int>? _bytes;

  @override
  int get statusCode => _bytes == null ? HttpStatus.notFound : HttpStatus.ok;

  @override
  int get contentLength => _bytes?.length ?? 0;

  @override
  HttpHeaders get headers => _Headers();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(_bytes ?? const [])
      .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
