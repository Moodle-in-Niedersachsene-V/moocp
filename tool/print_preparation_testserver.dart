// Local test server for the print preparation test pages.
//
//   dart run tool/print_preparation_testserver.dart [port]
//
// Then open http://127.0.0.1:8732/hochkant.html (or quer.html, umbruch.html).
//
// Why a server at all: from file:// a preview pane shows only a static
// snapshot without script. Over http the real script runs. Besides the files
// of test/druckaufbereitung/ the server delivers two stand-ins:
//   /mod/book/tool/print/index.php  ->  buchdruck.html, so the intercepted
//       "Buch drucken" link has something to fetch
//   test-bild.svg?g=BREITExHOEHE   ->  a generated image. The time stamp
//       __STEMPEL__ in the stand-in keeps the images out of the cache, so the
//       wait for images really runs.
// Only the test server's own directory is served, nothing else.

import 'dart:io';

const _defaultPort = 8732;

String _image(int w, int h) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="$w" height="$h">'
    '<rect x="2" y="2" width="${w - 4}" height="${h - 4}" fill="#fff" '
    'stroke="#000" stroke-width="3"/>'
    '<text x="${w / 2}" y="40" text-anchor="middle" font-family="sans-serif" '
    'font-size="28">OBEN $w x $h</text>'
    '<text x="${w / 2}" y="${h - 20}" text-anchor="middle" '
    'font-family="sans-serif" font-size="28">UNTEN - muss sichtbar sein</text>'
    '</svg>';

String _contentType(String name) {
  if (name.endsWith('.css')) return 'text/css; charset=utf-8';
  if (name.endsWith('.js')) return 'text/javascript; charset=utf-8';
  if (name.endsWith('.svg')) return 'image/svg+xml';
  return 'text/html; charset=utf-8';
}

Future<void> _serve(HttpRequest req, Directory dir) async {
  final res = req.response;
  res.headers.set('Cache-Control', 'no-store');
  var name = req.uri.pathSegments.isEmpty ? '' : req.uri.pathSegments.last;
  if (name.isEmpty) name = 'hochkant.html';
  if (req.uri.path.contains('/mod/book/tool/print/')) name = 'buchdruck.html';

  if (name == 'test-bild.svg') {
    final g = RegExp(r'g=(\d+)x(\d+)').firstMatch(req.uri.query);
    final w = int.tryParse(g?.group(1) ?? '') ?? 700;
    final h = int.tryParse(g?.group(2) ?? '') ?? 400;
    res.headers.contentType = ContentType.parse('image/svg+xml');
    res.write(_image(w, h));
    await res.close();
    return;
  }

  // Only plain file names of the directory: no separators, no dots first.
  final safe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(name);
  final file = File('${dir.path}/$name');
  if (!safe || !file.existsSync()) {
    res.statusCode = HttpStatus.notFound;
    res.write('nicht gefunden: $name');
    await res.close();
    return;
  }
  var body = file.readAsStringSync();
  if (name == 'buchdruck.html') {
    body = body.replaceAll(
      '__STEMPEL__',
      '${DateTime.now().millisecondsSinceEpoch}',
    );
  }
  res.headers.set('Content-Type', _contentType(name));
  res.write(body);
  await res.close();
}

Future<void> main(List<String> args) async {
  final port = args.isEmpty ? _defaultPort : int.parse(args.first);
  final root = File.fromUri(Platform.script).parent.parent;
  final dir = Directory('${root.path}/test/druckaufbereitung');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('Testserver: http://127.0.0.1:$port/hochkant.html');
  await for (final req in server) {
    try {
      await _serve(req, dir);
    } catch (e) {
      stderr.writeln('Fehler: ${e.runtimeType}');
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }
}
