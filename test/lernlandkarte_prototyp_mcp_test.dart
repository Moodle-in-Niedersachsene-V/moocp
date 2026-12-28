// The map prototype (#807): `lernlandkarte_prototyp` checks the data blocks of
// the AI's HTML like the creation of a map and builds the code and the images
// into one file. It only reads from Moodle. How the file behaves in a browser is
// tested in lernlandkarte_prototyp_browser_test.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/map_editor_stand_in.dart';
import 'hilfen/map_prototype_pages.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

class _Moodle extends MoodleDoppel {
  _Moodle() : super(basispfad: '/schule');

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

void main() {
  late _Moodle moodle;
  late SchreibPruefstand app;

  setUp(() async {
    moodle = _Moodle()
      ..aktivitaet(101, 'page', 'ZZ Eins', sichtbar: true)
      ..aktivitaet(102, 'page', 'ZZ Zwei', sichtbar: true)
      ..aktivitaet(103, 'page', 'ZZ Drei', sichtbar: true);
    app = await SchreibPruefstand.starten(moodle, mapPrototypeCode: mapPrototypeCode);
  });
  tearDown(() => app.stoppen());

  Future<String> build(Map<String, Object?> variants, {int? course = MoodleDoppel.kurs}) => app.ohneFreigabe(
    'lernlandkarte_prototyp',
    {'datei': writePrototype('${app.arbeitsordner}/karte', variants), 'kurs': ?course},
  );

  File built() => File('${app.arbeitsordner}/karte/entwurf.prototyp.html');

  test('builds one standalone file with code and image, and answers briefly', () async {
    final answer = await build({'a': chainMap(), 'b': chainMap()});

    final html = built().readAsStringSync();
    expect(html, allOf(contains('<h2>Variante a</h2>'), contains('moocpPrototype'), contains('data:image/svg+xml')));
    expect(answer, allOf(contains(built().path), contains('Nicht geprüft'), contains('a, b')), reason: answer);
    expect(answer, isNot(contains('moocpPrototype')));
    expect(answer.length, lessThan(600), reason: answer);
    expect(moodle.schreibversuche, isEmpty);
  });

  test('builds the editor of the instance into the file, without its address', () async {
    final answer = await build({'a': chainMap()});

    final html = built().readAsStringSync();
    // The module's definition, as text in the data block.
    expect(html, contains(r'define(\"mod_learningmap/learningmap\"'));
    expect(html, isNot(contains('sourceMappingURL=')));
    expect(answer, isNot(contains('Ohne eingebauten Karteneditor')));
  });

  test('an editor that does not fit leaves it out and tells the AI what to do', () async {
    moodle.editor = (module) => module == 'placestore'
        ? mapEditorSource(module)
        : mapEditorSource(module)
              .replaceFirst('"mod_learningmap/placestore"', '"mod_learningmap/placestore","core/modal"');

    final answer = await build({'a': chainMap()});

    expect(built().readAsStringSync(), allOf(contains('"editor":null'), isNot(contains(r'define(\"mod_learningmap'))));
    expect(
      answer,
      allOf([
        contains('Kartenprototyp geschrieben'),
        contains('Ohne eingebauten Karteneditor'),
        contains('core/modal'),
        contains('window.moocpPrototype.variants'),
        contains('Befundblock'),
      ]),
      reason: answer,
    );
    expect(answer, isNot(contains(moodle.basis)), reason: answer);
  });

  test('a target that is gone is a hint, and its place is missing for learners', () async {
    final answer = await build({
      'a': chainMap(
        second: {
          'id': 'p2',
          'x': 350,
          'y': 200,
          'ziel': {'cmid': 999, 'name': '(nicht im Kurs)'},
        },
      ),
    });

    expect(answer, allOf(contains('Kartenprototyp geschrieben'), contains('999 ist keine Aktivität')), reason: answer);
    final html = built().readAsStringSync();
    expect(html, allOf(contains('"hidden":[999]'), contains('"cmid":999,"name":"(nicht im Kurs)"')));
  });

  test('a target whose form cannot be read is a hint only', () async {
    moodle.unreadable.add(102);

    final answer = await build({'a': chainMap()});

    expect(
      answer,
      allOf(contains('Kartenprototyp geschrieben'), contains('Abschlussverfolgung nicht geprüft: „ZZ Zwei“')),
      reason: answer,
    );
  });

  test('when Moodle does not answer, the other targets are not asked for', () async {
    moodle.challenged.add(101);

    final answer = await build({'a': chainMap()});

    expect(
      answer,
      allOf(
        contains('Kartenprototyp geschrieben'),
        contains('Abschlussverfolgung nicht geprüft: „ZZ Eins“, „ZZ Zwei“, „ZZ Drei“'),
      ),
      reason: answer,
    );
    expect(moodle.forms, [101]);
  });

  test('a long title of an existing map is a hint only', () async {
    final answer = await build({
      'a': chainMap(second: {'id': 'p2', 'x': 350, 'y': 200, 'titel': 'ZZ ${'lang ' * 20}'}),
    });

    expect(answer, allOf(contains('Kartenprototyp geschrieben'), contains('p2: Titel länger als 80')), reason: answer);
  });

  test('errors of any variant keep the file from being written', () async {
    final answer = await build({
      'a': chainMap(),
      'b': chainMap(second: {'id': 'p2', 'x': 900, 'y': 200}),
      'c': chainMap(
        second: {
          'id': 'p2',
          'x': 1,
          'y': 2,
          'ziel': {'cmid': 102, 'name': 'ZZ Anders'},
        },
      ),
    });

    expect(
      answer,
      allOf(contains('Kein Prototyp'), contains('Variante b'), contains('Variante c'), contains('ZZ Zwei')),
      reason: answer,
    );
    expect(built().existsSync(), isFalse);
  });

  test('a file that needs the network is an error', () async {
    final path = writePrototype('${app.arbeitsordner}/karte', {'a': chainMap()});
    final file = File(path);
    file.writeAsStringSync(file.readAsStringSync().replaceFirst('<h1>', '<img src="https://bild.example/x.png"><h1>'));

    final answer = await app.ohneFreigabe('lernlandkarte_prototyp', {'datei': path, 'kurs': MoodleDoppel.kurs});

    expect(answer, allOf(contains('Kein Prototyp'), contains('ohne Netz')), reason: answer);
  });

  test('a local file that is not built in is an error, pictures are built in', () async {
    final path = writePrototype('${app.arbeitsordner}/karte', {'a': chainMap()});
    final file = File(path);
    final plain = file.readAsStringSync();
    file.writeAsStringSync(
      plain.replaceFirst('<h1>', '<link rel="stylesheet" href="stil.css"><script src=spiel.js></script><h1>'),
    );
    Future<String> run() => app.ohneFreigabe('lernlandkarte_prototyp', {'datei': path, 'kurs': MoodleDoppel.kurs});

    expect(await run(), allOf(contains('stil.css'), contains('spiel.js'), contains('nicht eingebaut')));
    expect(built().existsSync(), isFalse);

    file.writeAsStringSync(plain.replaceFirst('<h1>', '<p>Ä 🗺</p>\r\n<img alt="ZZ" src=karte.svg><h1>'));
    expect(await run(), contains('Kartenprototyp geschrieben'));
    final html = built().readAsStringSync();
    expect(html, allOf(contains('<p>Ä 🗺</p>\n<img alt="ZZ" src="data:image/svg+xml;base64,'), contains('<h1>ZZ')));
    expect(html.indexOf('Content-Security-Policy'), lessThan(html.indexOf('<html')));
  });

  test('hints name what works but is unfavourable, and do not stop the file', () async {
    moodle.completion[103] = '0';
    moodle.umbenennen(102, 'ZZ Zwei');
    moodle.aktivitaet(102, 'page', 'ZZ Zwei', sichtbar: false);
    final answer = await build({
      // p2 hidden, p3 behind it; the label of p3 runs over the right edge.
      'a': chainMap(
        look: {
          'orte': [
            {
              'id': 'p1',
              'x': 100,
              'y': 200,
              'ziel': {'cmid': 101, 'name': 'ZZ Eins'},
            },
            {
              'id': 'p2',
              'x': 350,
              'y': 200,
              'ziel': {'cmid': 102, 'name': 'ZZ Zwei'},
            },
            {
              'id': 'p3',
              'x': 780,
              'y': 200,
              'ziel': {'cmid': 103, 'name': 'ZZ Drei'},
            },
            {'id': 'p4', 'x': 100, 'y': 300, 'titel': 'ZZ Später'},
          ],
        },
      ),
      'b': chainMap(
        second: {
          'id': 'p2',
          'x': 350,
          'y': 100,
          'ziel': {'cmid': 101, 'name': 'ZZ Eins'},
        },
        paths: const [(1, 2), (1, 3), (2, 3)],
      ),
    });

    expect(built().existsSync(), isTrue, reason: answer);
    expect(
      answer,
      allOf([
        contains('a: p3: Beschriftung'),
        contains('ohne Ziel (geplant): p4'),
        contains('p4 ist von keinem Startort aus erreichbar'),
        contains('p2: Ziel ist verborgen'),
        contains('p3 erst hinter p2'),
        contains('b: p1–p3: mögliche Umgehung von p2'),
        contains('ZZ Drei'),
        contains('Abschlussverfolgung'),
      ]),
      reason: answer,
    );
  });
}
