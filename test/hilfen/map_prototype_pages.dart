// A constructed map prototype: the free HTML around the data blocks as an AI
// would write it, with a background image next to it.
import 'dart:convert';
import 'dart:io';

import 'package:moocp/moodle/lernlandkarte_prototyp.dart' show mapPrototypeAssets;

import 'map_editor_stand_in.dart';
import 'moodle_doppel.dart';

/// The code the app builds into a prototype, read like the bundled asset.
Future<String> mapPrototypeCode() async =>
    (await Future.wait([for (final a in mapPrototypeAssets) File(a).readAsString()])).join('\n');

/// Moodle as far as the prototype reads it: the activities' forms with their
/// completion tracking and the editor's modules.
class MapPrototypeMoodle extends MoodleDoppel {
  MapPrototypeMoodle({super.basispfad});

  /// cmid -> completion tracking of its form ('0' none, '2' automatic).
  final completion = <int, String>{101: '2', 102: '2', 103: '2'};

  /// Activities whose form Moodle does not deliver.
  final unreadable = <int>{};

  /// Activities whose form a protection service holds back.
  final challenged = <int>{};

  /// The activities whose forms were asked for, in order.
  final forms = <int>[];

  /// The editor's modules; a test changes it to another plugin version.
  String Function(String module) editor = mapEditorSource;

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String path, Map<String, String> query) async {
    if (await serveMapEditor(r, path, editor)) return true;
    final cmid = int.tryParse(query['update'] ?? '');
    if (r.method != 'GET' || path != '/course/modedit.php' || cmid == null) return false;
    forms.add(cmid);
    if (challenged.contains(cmid)) {
      r.response
        ..statusCode = HttpStatus.forbidden
        ..headers.set('cf-mitigated', 'challenge');
      await r.response.close();
      return true;
    }
    if (unreadable.contains(cmid)) {
      r.response.statusCode = HttpStatus.notFound;
      await r.response.close();
      return true;
    }
    r.response
      ..headers.contentType = ContentType.html
      ..write(
        '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":${MoodleDoppel.kurs}};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$cmid">'
        '<input type="text" name="name" value="${aktivitaeten[cmid]!.name}">'
        '<div id="fitem_id_completion"><select name="completion">'
        '<option value="${completion[cmid]}" selected>x</option></select></div></form>',
      );
    await r.response.close();
    return true;
  }
}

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
