// A constructed map prototype: the free HTML around the data blocks as an AI
// would write it, with a background image next to it.
import 'dart:convert';
import 'dart:io';

import 'package:moocp/moodle/lernlandkarte_prototyp.dart' show mapPrototypeAssets;

/// The code the app builds into a prototype, read like the bundled asset.
Future<String> mapPrototypeCode() async =>
    (await Future.wait([for (final a in mapPrototypeAssets) File(a).readAsString()])).join('\n');

/// Serves the editor's modules like requirejs.php, the sources by [source].
Future<bool> serveMapEditor(HttpRequest r, String path, String Function(String module) source) async {
  final match = RegExp(r'^/lib/requirejs\.php/-1/mod_learningmap/(\w+)\.js$').firstMatch(path);
  if (match == null) return false;
  r.response
    ..headers.contentType = ContentType('application', 'javascript', charset: 'utf-8')
    ..write(source(match[1]!));
  await r.response.close();
  return true;
}

const backgroundSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="800" height="450">'
    '<rect width="800" height="450" fill="#335577"/></svg>';

/// p1 (start) - p2 - p3, without a way past p2.
Map<String, Object?> chainMap({
  Map<String, Object?>? second,
  Map<String, Object?> look = const {},
  List<(int, int)> paths = const [(1, 2), (2, 3)],
}) => {
  'breite': 800,
  'orte': [
    {
      'id': 'p1',
      'x': 100,
      'y': 200,
      'ziel': {'cmid': 101, 'name': 'ZZ Eins'},
    },
    second ??
        {
          'id': 'p2',
          'x': 350,
          'y': 200,
          'ziel': {'cmid': 102, 'name': 'ZZ Zwei'},
        },
    {
      'id': 'p3',
      'x': 600,
      'y': 200,
      'ziel': {'cmid': 103, 'name': 'ZZ Drei'},
    },
  ],
  'wege': [
    for (final (a, b) in paths) {'von': 'p$a', 'nach': 'p$b'},
  ],
  ...look,
};

String prototypeHtml(Map<String, Object?> variants) =>
    '<!doctype html><html lang="de"><head><meta charset="utf-8"><title>ZZ</title>'
    '<style>h2 { color: green }</style></head><body><h1>ZZ Entwurf</h1>'
    '${[for (final MapEntry(:key, :value) in variants.entries) '<section data-moocp-variante="$key" data-moocp-titel="Variante $key"><h2>Variante $key</h2>'
          '<div data-moocp-karte></div>'
          '<script type="application/json" data-moocp-bild="karte.svg">${value is String ? value : jsonEncode(value)}</script>'
          '</section>'].join()}</body></html>';

/// Writes the prototype and its image into [folder] and returns the HTML path.
String writePrototype(String folder, Map<String, Object?> variants) {
  Directory(folder).createSync(recursive: true);
  File('$folder/karte.svg').writeAsStringSync(backgroundSvg);
  return (File('$folder/entwurf.html')..writeAsStringSync(prototypeHtml(variants))).path;
}
