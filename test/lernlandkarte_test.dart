// Lernlandkarte-Verknüpfungen prüfbar machen oder die
// Prüflücke melden. Gelesen wird über den Weg des Werkzeugs aktivitaet_lesen
// (formularLesen); geändert über aendern. Die Moodle-Grenze ist ein lokales
// Test-Doppel auf 127.0.0.1, der Arbeitsordner ein Temp-Verzeichnis.
//
// Die Feldstruktur stammt aus mod_learningmap 0.9.16, Commit
// c8c61bba1266a1f4126b71adefc371612d379dd4 (mod_form.php und activityselector.mustache):
// https://github.com/bycs-lp/mod_learningmap/tree/c8c61bba1266a1f4126b71adefc371612d379dd4
// Eigenständig aufgebautes HTML mit Musterdaten, kein Plugin-Code und kein Live-Dump.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/lernlandkarte.dart';
import 'package:moocp/moodle/lernlandkarte_entwurf.dart';
import 'package:moocp/moodle/lernlandkarte_verteilen.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:xml/xml.dart';

import 'hilfen/map_skeleton.dart';

/// Ein Moodle-Doppel: Anmeldung, zwei Bearbeitungsformulare (ein nicht
/// schreibbarer Typ mit Verknüpfungen, eine Textseite) und 404 für alles
/// übrige. Jede POST-Anfrage an modedit.php wird gezählt.
class _Doppel {
  late HttpServer _server;
  final Set<String> _angemeldet = {};
  int _zaehler = 0;

  /// Anfragen, die Moodle als Speichern eines Formulars erhalten hat.
  final List<String> speichern = [];

  /// Moodle speichert `linkedActivity` je nach Weg als Zahl oder als Text.
  bool zielAlsText = false;

  static const benutzer = 'e.mustermann';
  static const passwort = 'test-geheim-23';
  static const sesskey = 'sk23';

  /// Die tatsächlichen Feldarten: editor-Beschreibung, rohe SVG-Textarea,
  /// verborgenes placestore-JSON und ein Auswahlfeld ohne Namen.
  /// Verweise sind absolut mit der Instanzadresse, so wie Moodle sie speichert.
  String get karte => _karte.replaceAll(
    '"linkedActivity":101',
    zielAlsText ? '"linkedActivity":"101"' : '"linkedActivity":101',
  );

  String get _karte =>
      '''<form class="mform" method="post" action="/course/modedit.php">
<input type="hidden" name="sesskey" value="$sesskey">
<input type="hidden" name="modulename" value="learningmap">
<input type="hidden" name="course" value="12">
<input type="hidden" name="update" value="31">
<div id="fitem_id_name" class="mb-3 row fitem"><div class="col-md-3 col-form-label"><label for="id_name">Name</label></div>
<div class="col-md-9 felement" data-fieldtype="text"><input type="text" name="name" id="id_name" value="ZZ Karte"></div></div>
<div id="fitem_id_intro" class="mb-3 row fitem"><div class="col-md-3 col-form-label"><p>Beschreibung</p></div>
<div class="col-md-9 felement" data-fieldtype="editor"><textarea name="introeditor[text]"><p>Start: <a href="$basis/mod/page/view.php?id=101">ZZ Seite</a> und <a href="$basis/mod/page/view.php?id=404">ZZ Fehlt</a></p></textarea></div></div>
<div id="fitem_id_svgcode" class="mb-3 row fitem"><div class="col-md-9 felement" data-fieldtype="textarea">
<textarea name="svgcode" id="id_svgcode">&lt;svg xmlns="http://www.w3.org/2000/svg"&gt;&lt;circle id="p1"/&gt;&lt;/svg&gt;</textarea></div></div>
<input type="hidden" name="placestore" value='{ "places": [{"id":"p1","linkId":"a1","linkedActivity":101,"placecolor":null,"visitedcolor":null}], "paths":[], "startingplaces":["p1"], "targetplaces":[] }'>
<select id="learningmap-activity-selector"><option value="0">(keine)</option><option value="101" selected>ZZ Seite</option></select>
</form>''';

  /// Eine Textseite im selben Kurs, zum Gegenbeweis: kein Prüflücke-Hinweis.
  static const seite =
      '''<form class="mform" method="post" action="/course/modedit.php">
<input type="hidden" name="sesskey" value="$sesskey">
<input type="hidden" name="modulename" value="page">
<input type="hidden" name="course" value="12">
<input type="hidden" name="update" value="101">
<div id="fitem_id_name" class="mb-3 row fitem"><div class="col-md-9 felement" data-fieldtype="text"><input type="text" name="name" id="id_name" value="ZZ Seite"></div></div>
<div id="fitem_id_intro" class="mb-3 row fitem"><div class="col-md-9 felement" data-fieldtype="editor"><textarea name="page[text]"><p>ZZ Text</p></textarea></div></div>
</form>''';

  Uri get basis => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> starten() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_antworte);
  }

  Future<void> stoppen() => _server.close(force: true);

  String _seite(String body) =>
      '<html><body><script>M.cfg = {"sesskey":"$sesskey","courseId":12,"contextid":"55"};</script>$body</body></html>';

  Future<void> _antworte(HttpRequest r) async {
    final sitzung = r.cookies.where((c) => c.name == 'MoodleSession');
    final id = sitzung.isEmpty ? null : sitzung.first.value;
    final eingeloggt = id != null && _angemeldet.contains(id);
    final pfad = r.uri.path;

    if (pfad == '/login/index.php' && r.method == 'GET') {
      if (r.uri.queryParameters.containsKey('testsession')) {
        return _umleiten(r, eingeloggt ? '/my/' : '/login/index.php');
      }
      r.response.cookies.add(Cookie('MoodleSession', 's${_zaehler++}'));
      return _text(r, '<form><input name="logintoken" value="tok"></form>');
    }
    if (pfad == '/login/index.php' && r.method == 'POST') {
      final f = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      if (id != null &&
          f['username'] == benutzer &&
          f['password'] == passwort &&
          f['logintoken'] == 'tok') {
        _angemeldet.add(id);
        return _umleiten(r, '/login/index.php?testsession=1');
      }
      return _umleiten(r, '/login/index.php');
    }
    if (!eingeloggt) return _umleiten(r, '/login/index.php');
    if (pfad == '/course/modedit.php' && r.method == 'POST') {
      speichern.add(r.uri.query);
      return _text(r, _seite('<p>gespeichert</p>'));
    }
    if (pfad == '/course/modedit.php' && r.method == 'GET') {
      final ziel = r.uri.queryParameters['update'];
      if (ziel == '31') return _text(r, _seite(karte));
      if (ziel == '101') return _text(r, _seite(seite));
      return _text(r, 'nicht gefunden', status: HttpStatus.notFound);
    }
    return _text(r, 'nicht gefunden', status: HttpStatus.notFound);
  }

  Future<void> _umleiten(HttpRequest r, String ziel) async {
    unawaited(r.response.redirect(Uri.parse(ziel), status: HttpStatus.seeOther));
    await r.response.close();
  }

  Future<void> _text(
    HttpRequest r,
    String body, {
    int status = HttpStatus.ok,
  }) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(body);
    await r.response.close();
  }
}

void main() {
  late _Doppel doppel;
  late Directory arbeitsordner;
  late MoodleZugang zugang;

  setUp(() async {
    doppel = _Doppel();
    await doppel.starten();
    arbeitsordner = Directory.systemTemp.createTempSync('ticket23-');
    zugang = await MoodleZugang.fuerTest(
      Protokoll(),
      doppel.basis,
      benutzer: _Doppel.benutzer,
      passwort: _Doppel.passwort,
    );
  });

  tearDown(() async {
    await doppel.stoppen();
    if (arbeitsordner.existsSync()) arbeitsordner.deleteSync(recursive: true);
  });

  test('Lernlandkarte: Orte, Wege und vorhandene Verknüpfungen werden lesbar ausgewertet', () async {
    final g = await formularLesen(
      zugang,
      Formularziel.aktivitaet(31),
      arbeitsordner.path,
    );
    final text = g.zusammenfassung();

    // Erhaltenes Ziel im Kurs: mit Titel geprüft.
    expect(text, contains('cm 101'));
    expect(text, contains('ZZ Seite'));
    // Nicht abrufbares Ziel: ausdrücklich nicht geprüft, kein stiller Erfolg.
    expect(text, contains('Titel nicht geprüft für Verweise auf cm 404'));
    expect(text, contains('Lernlandkarte'));
    expect(text, contains('Ort p1'));
    // Das Fixture hat keine Kursstruktur: der Status ist nicht prüfbar, nicht verknüpft.
    expect(text, contains('Verknüpfung: nicht prüfbar'));
    expect(text, isNot(contains('Verknüpfung: verknüpft')));
    expect(text, contains('Aktivität 101'));
    expect(text, contains('Startort'));
    expect(text, contains('Titel nicht geprüft für Verweise auf cm 404'));
    final karte = jsonDecode(
      File(p.join(arbeitsordner.path, 'cm-31', 'lernlandkarte.json'))
          .readAsStringSync(),
    ) as Map;
    // The file holds the map format; a circle without a position has no entry.
    expect(karte['breite'], 800);
    expect(karte['orte'], isEmpty);
  });

  test('Lernlandkarte: die Übersicht nennt den Verknüpfungsstatus je Ort', () {
    final arbeitsordner = Directory.systemTemp.createTempSync('ticket13-');
    addTearDown(() => arbeitsordner.deleteSync(recursive: true));
    Map<String, Object?> ort(String id, Object? ziel) => {'id': id, 'linkedActivity': ziel};
    final orte = [
      ort('p1', 101),
      ort('p2', 202),
      ort('p3', null),
      ort('p4', 0),
      ort('p5', 'abc'),
    ];
    final g = FormularGelesen(
      Formularziel.aktivitaet(31),
      12,
      'ZZ Karte',
      'learningmap',
      arbeitsordner.path,
      const [],
      const [],
      const [],
      const [],
      const {},
      const [],
      lernlandkarte: {
        'svgcode': '<svg/>',
        'orte': orte,
        'wege': <Object?>[],
        'startorte': ['p1'],
        'zielorte': <Object?>[],
        'placestore': {
          'places': orte,
          'paths': <Object?>[],
          'startingplaces': ['p1'],
          'targetplaces': <Object?>[],
        },
      },
      lernlandkarteTitel: {101: ('ZZ Seite', 'page')},
      lernlandkarteZielstatus: {101: OrtVerknuepfung.verknuepft, 202: OrtVerknuepfung.fremd},
    );
    final text = g.zusammenfassung();
    expect(text, contains('Ort p1 · Startort · Verknüpfung: verknüpft · Aktivität 101 „ZZ Seite" (page)'));
    expect(text, contains('Ort p2 · Verknüpfung: fremd · Ziel nicht im Kurs'));
    expect(text, contains('Ort p3 · Verknüpfung: fehlend'));
    expect(text, contains('Ort p4 · Verknüpfung: fehlend'));
    expect(text, contains('Ort p5 · Verknüpfung: nicht prüfbar'));
    expect(text, isNot(contains('ohne Verknüpfung')));
  });

  test('unbekanntes placestore-Format meldet nur seine Struktur', () {
    final form = html_parser.parse('''<form>
      <textarea name="svgcode">svg</textarea>
      <input name="placestore" value='{"map":{"places":[]},"version":2}'>
    </form>''').querySelector('form')!;

    expect(
      () => lernlandkarteLesen(form),
      throwsA(
        isA<MoodleFehler>()
            .having(
              (e) => e.meldung,
              'Meldung',
              contains('map:Objekt, version:int'),
            )
            .having((e) => e.meldung, 'Meldung', isNot(contains('[]'))),
      ),
    );
  });

  test('native neue Karte ohne Orte und Wege ist lesbar', () {
    final form = html_parser.parse('''<form>
      <textarea name="svgcode">&lt;svg/&gt;</textarea>
      <input name="placestore" value='{"editmode":true,"mapid":"native-id"}'>
    </form>''').querySelector('form')!;

    final karte = lernlandkarteLesen(form)!;

    expect(karte['orte'], isEmpty);
    expect(karte['wege'], isEmpty);
    expect(karte['startorte'], isEmpty);
    expect(karte['zielorte'], isEmpty);
    expect((karte['placestore'] as Map)['places'], isEmpty);
    expect((karte['placestore'] as Map)['paths'], isEmpty);
    expect(karte['svgcode'], '<svg/>');
  });

  const template = {
    'breite': 800,
    'orte': [
      {'id': 'p1', 'x': 120, 'y': 280, 'titel': 'Start <eins>'},
      {'id': 'p2', 'x': 680, 'y': 280, 'titel': 'Ziel & Rückblick'},
    ],
    'wege': [
      {'von': 'p1', 'nach': 'p2'},
    ],
  };
  const native = '{"editmode":true,"mapid":"native-id"}';
  const uploadUrl = 'https://moodle.schule.example/draftfile.php/5/user/draft/9/karte.png';

  ({String svgcode, String placestore}) build({String skeleton = '', String mapid = 'native-id'}) =>
      lernlandkarteEntwurfErzeugen(
        readMapDraft(template, height: 450),
        skeleton: skeleton.isEmpty ? mapSkeleton(mapid) : skeleton,
        nativesPlacestore: native.replaceAll('native-id', mapid),
        imageUrl: uploadUrl,
        height: 450,
      );

  test('create: the image becomes the background of the skeleton, width 800', () {
    final svg = XmlDocument.parse(build().svgcode);
    final image = svg.rootElement.findAllElements('image').single;
    expect(image.getAttribute('xlink:href'), uploadUrl);
    expect(image.getAttribute('width'), '800');
    expect(image.getAttribute('height'), '450');
    expect(svg.rootElement.getAttribute('viewBox'), '0 0 800 450');
    expect(svg.rootElement.findAllElements('rect'), isEmpty);
    expect(svg.rootElement.findAllElements('title').map((t) => t.innerText), contains('Start <eins>'));
  });

  test('create: paths are stored with fid and sid', () {
    final k = build();
    final store = jsonDecode(k.placestore) as Map<String, dynamic>;
    expect((store['paths'] as List).single, containsPair('fid', 'p1'));
    expect((store['paths'] as List).single, containsPair('sid', 'p2'));
    expect((store['paths'] as List).single, isNot(contains('from')));
    expect(store['startingplaces'], ['p1']);
    expect(k.svgcode, contains('d="M 120 280 L 680 280"'));
  });

  test('create: the style block stays and every display switch is set', () {
    final k = build();
    final store = jsonDecode(k.placestore) as Map<String, dynamic>;
    expect(k.svgcode, contains('id="learningmap-svgstyle"'));
    for (final flag in [
      'hidepaths', 'usecheckmark', 'pulse', 'hover', 'showall', 'showtext', 'slicemode', 'showwaygone', //
    ]) {
      expect(store[flag], isA<bool>(), reason: flag);
    }
    for (final colour in ['placecolor', 'strokecolor', 'textcolor', 'visitedcolor']) {
      expect(store[colour], startsWith('#'), reason: colour);
    }
    expect(store['showtext'], true);
    expect(store['height'], 450);
    expect(store['width'], 800);
    expect(store['mapid'], 'native-id');
  });

  test('create: an unknown skeleton is rejected with the reason', () {
    expect(
      () => build(skeleton: mapSkeleton().replaceAll('pathsGroup', 'wege')),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Meldung', contains('pathsGroup'))),
    );
    expect(
      () => build(skeleton: mapSkeleton('fremd')),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Meldung', contains('nichts angelegt'))),
    );
  });

  test('the former 1000 × 560 format is rejected with an explanation', () {
    expect(
      () => readMapDraft({'orte': template['orte'], 'wege': template['wege']}),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Meldung', allOf(contains('1000'), contains('800')))),
    );
  });

  test('the map file rejects unknown fields, invalid paths and places below the image', () {
    for (final wrong in [
      {...template, 'wege': [{'von': 'p1', 'nach': 'other'}]},
      {...template, 'orte': [{'id': 'p1', 'x': 100, 'y': 100, 'linkedActivity': 99}], 'wege': <Object?>[]},
      {...template, 'orte': [{'id': 'p1', 'x': 100, 'y': 500}], 'wege': <Object?>[]},
      {...template, 'orte': [{'id': 'p1', 'x': 100, 'y': 100, 'ziel': 99}], 'wege': <Object?>[]},
    ]) {
      expect(() => readMapDraft(wrong, height: 450), throwsA(isA<MoodleFehler>()));
    }
  });

  const styled = {
    'breite': 800,
    'farben': {'ort': '#112233', 'besucht': '#445566', 'linie': '#000000'},
    'anzeige': {'nebel': true, 'beschriftung': false, 'umrandung_verbergen': true},
    'alternativtext': {'titel': 'Weg & Ziel', 'beschreibung': 'Eine Insel'},
    'orte': [
      {
        'id': 'p1',
        'x': 100,
        'y': 200,
        'titel': 'Los',
        'startort': true,
        'beschriftung': {'dx': -40, 'dy': 30},
      },
      {'id': 'p2', 'x': 300, 'y': 200, 'titel': 'Auch los', 'startort': true},
      {'id': 'p3', 'x': 500, 'y': 200, 'titel': 'Ende', 'zielort': true},
    ],
    'wege': [
      {
        'von': 'p1',
        'nach': 'p3',
        'bogen': {'x': 300, 'y': 90},
      },
      {'von': 'p2', 'nach': 'p3'},
    ],
  };

  ({String svgcode, String placestore}) buildStyled() => lernlandkarteEntwurfErzeugen(
    readMapDraft(styled, height: 450),
    skeleton: mapSkeleton(),
    nativesPlacestore: native,
    imageUrl: uploadUrl,
    height: 450,
  );

  test('create: colours, switches, roles, bow, label offset and alternative text are written', () {
    final k = buildStyled();
    final store = jsonDecode(k.placestore) as Map<String, dynamic>;
    expect(store, containsPair('placecolor', '#112233'));
    expect(store, containsPair('visitedcolor', '#445566'));
    expect(store, containsPair('strokecolor', '#000000'));
    // Without its own value the text follows the line, like in the plugin.
    expect(store, containsPair('textcolor', '#000000'));
    expect(store, containsPair('slicemode', true));
    expect(store, containsPair('showtext', false));
    expect(store, containsPair('strokeopacity', 0));
    expect(store['startingplaces'], ['p1', 'p2']);
    expect(store['targetplaces'], ['p3']);
    // The bow runs through (300, 90); the editor stores the control point, comma included.
    expect(k.svgcode, contains('d="M 100 200 Q 300 -20, 500 200"'));
    final svg = XmlDocument.parse(k.svgcode).rootElement;
    XmlElement byId(String id) => svg.descendants.whereType<XmlElement>().firstWhere((e) => e.getAttribute('id') == id);
    expect(byId('textp1').getAttribute('dx'), '-40');
    expect(byId('textp1').getAttribute('dy'), '30');
    expect(byId('textp2').getAttribute('dx'), '15');
    expect(byId('p3').getAttribute('class'), contains('learningmap-targetplace'));
    expect(byId('title-native-id').innerText, 'Weg & Ziel');
    expect(byId('desc-native-id').innerText, 'Eine Insel');
  });

  test('create: p1 is the start only if no place says anything about starting', () {
    final k = lernlandkarteEntwurfErzeugen(
      readMapDraft({
        ...template,
        'orte': [for (final o in template['orte'] as List) {...o as Map, 'startort': false}],
      }, height: 450),
      skeleton: mapSkeleton(),
      nativesPlacestore: native,
      imageUrl: uploadUrl,
      height: 450,
    );
    expect((jsonDecode(k.placestore) as Map)['startingplaces'], isEmpty);
  });

  test('titles are a single line', () {
    final place = (styled['orte'] as List).first as Map;
    for (final wrong in [
      {...styled, 'orte': [{...place, 'titel': 'zwei\nZeilen'}], 'wege': <Object>[]},
      {...styled, 'alternativtext': {'titel': 'mit\tTab'}},
    ]) {
      expect(() => readMapDraft(wrong, height: 450), throwsA(isA<MoodleFehler>()));
    }
  });

  test('the map file names the limit for what the plugin cannot do', () {
    final place = (styled['orte'] as List).first as Map;
    final path = (styled['wege'] as List).first as Map;
    Object withPlace(Map<String, Object> extra) => {
      ...styled,
      'orte': [
        {...place, ...extra},
      ],
      'wege': <Object>[],
    };
    Object withPath(Map<String, Object> extra) => {
      ...styled,
      'wege': [
        {...path, ...extra},
      ],
    };
    for (final (wrong, limit) in [
      (withPlace({'form': 'stern'}), 'Kreise'),
      (withPlace({'farbe': '#ff0000'}), 'ganze Karte'),
      (withPath({'farbe': '#ff0000'}), 'ganze Karte'),
      (
        withPath({
          'bogen': [
            {'x': 1, 'y': 1},
            {'x': 2, 'y': 2},
          ],
        }),
        'höchstens einen Bogen',
      ),
      ({...styled, 'schrift': 'Arial'}, 'Schrift'),
      (withPlace({'wackeln': true}), 'wackeln'),
      (
        {
          ...styled,
          'farben': {'ort': 'rot'},
        },
        '#rrggbb',
      ),
      (
        {
          ...styled,
          'anzeige': {'nebel': 'ja'},
        },
        'true oder false',
      ),
    ]) {
      expect(
        () => readMapDraft(wrong, height: 450),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Meldung', contains(limit))),
        reason: limit,
      );
    }
  });

  test('create: a place with a target is written as the editor leaves it', () {
    final k = lernlandkarteEntwurfErzeugen(
      readMapDraft({
        'breite': 800,
        'orte': [
          {
            'id': 'p1',
            'x': 120,
            'y': 280,
            'titel': 'Entwurf',
            'zielort': true,
            'ziel': {'cmid': 70, 'name': 'ZZ Ziel'},
          },
          {'id': 'p2', 'x': 680, 'y': 280, 'titel': 'Später'},
        ],
        'wege': <Object?>[],
      }, height: 450),
      skeleton: mapSkeleton(),
      nativesPlacestore: '{"editmode":true,"mapid":"native-id"}',
      imageUrl: 'http://moodle.invalid/draftfile.php/5/user/draft/9/karte.png',
      height: 450,
    );
    final store = jsonDecode(k.placestore) as Map<String, dynamic>;
    expect([for (final o in store['places'] as List) (o as Map)['linkedActivity']], [70, null]);
    XmlElement byId(String id) =>
        XmlDocument.parse(k.svgcode).descendants.whereType<XmlElement>().firstWhere((e) => e.getAttribute('id') == id);
    expect(byId('p1').getAttribute('class'), isNot(contains('learningmap-emptyplace')));
    expect(byId('p2').getAttribute('class'), contains('learningmap-emptyplace'));
    expect([byId('titlep1').innerText, byId('textp1').innerText], ['ZZ Ziel', 'ZZ Ziel']);

    Map<String, bool> check(String svg, [Map<String, dynamic>? read]) =>
        checkMapReadback(k, svg, read ?? store, draft: '4711');
    // On reload the plugin appends its suffix to the title of a target place.
    final moodle = restyleLikeMoodle(k.svgcode, store)
        .replaceAll('/user/draft/9/', '/user/draft/4711/')
        .replaceAll('>ZZ Ziel</title>', '>ZZ Ziel (Zielort)</title>');
    expect(check(moodle).values, everyElement(isTrue));
    expect(check(moodle.replaceAll('ZZ Ziel (Zielort)', 'ZZ Anderes'))['Orte der Karte'], false);
    final lost = jsonDecode(k.placestore) as Map<String, dynamic>;
    (lost['places'] as List).first['linkedActivity'] = null;
    expect(check(moodle, lost)['Orte der Karte'], false);
  });

  test('reading names a place with a name but no target as planned', () {
    final k = buildStyled();
    final g = FormularGelesen(
      Formularziel.aktivitaet(31),
      12,
      'ZZ Karte',
      'learningmap',
      arbeitsordner.path,
      const [],
      const [],
      const [],
      const [],
      const {},
      const [],
      lernlandkarte: {
        'svgcode': k.svgcode,
        'orte': (jsonDecode(k.placestore) as Map)['places'],
        'wege': <Object?>[],
        'placestore': jsonDecode(k.placestore),
      },
    );
    expect(g.zusammenfassung(), contains('Ort p2 · Startort · Verknüpfung: geplant „Auch los"'));
  });

  group('read-back check', () {
    // What Moodle reshapes on save and reload: style block, image address, indentation.
    String fromMoodle(({String svgcode, String placestore}) k) => restyleLikeMoodle(
      k.svgcode,
      jsonDecode(k.placestore) as Map<String, dynamic>,
    ).replaceAll('/user/draft/9/', '/user/draft/4711/').replaceAll('><', '>\n  <');

    Map<String, bool> check(String svg, [void Function(Map<String, dynamic>)? change]) {
      final k = build();
      final store = jsonDecode(k.placestore) as Map<String, dynamic>;
      change?.call(store);
      return checkMapReadback(k, svg, store, draft: '4711');
    }

    test('reshaping by Moodle does not count', () {
      expect(check(fromMoodle(build())).values, everyElement(isTrue));
      final k = buildStyled();
      final store = jsonDecode(k.placestore) as Map<String, dynamic>;
      expect(checkMapReadback(k, fromMoodle(k), store, draft: '4711').values, everyElement(isTrue));
    });

    test('a lost look or alternative text is noticed', () {
      final k = buildStyled();
      final store = jsonDecode(k.placestore) as Map<String, dynamic>;
      Map<String, bool> styledCheck(String svg, Map<String, dynamic> s) => checkMapReadback(k, svg, s, draft: '4711');
      final svg = fromMoodle(k);
      expect(styledCheck(svg.replaceAll('Eine Insel', ''), store)['Aussehen der Karte'], false);
      // The hidden outline is in the style block, too: wrong or missing opacity.
      for (final opacity in ['stroke-opacity: 1;', '']) {
        final wrong = svg.replaceAll('stroke-opacity: 0;', opacity);
        expect(wrong, isNot(svg));
        expect(styledCheck(wrong, store)['Aussehen der Karte'], false);
      }
      expect(styledCheck(svg, {...store, 'slicemode': false})['Aussehen der Karte'], false);
      expect(
        styledCheck(svg, {
          ...store,
          'startingplaces': ['p1'],
        })['Orte der Karte'],
        false,
      );
      expect(styledCheck(svg.replaceAll('dx="-40"', 'dx="15"'), store)['Orte der Karte'], false);
      expect(styledCheck(svg.replaceAll('Q 300 -20', 'Q 300 -21'), store)['Wege der Karte'], false);
    });

    test('a changed image, place, path or look is noticed', () {
      final svg = fromMoodle(build());
      expect(check(svg.replaceAll('karte.png', 'anders.png'))['Hintergrundbild der Karte'], false);
      // Same file name, but a left-over address of another draft area.
      expect(check(svg.replaceAll('/user/draft/4711/', '/user/draft/9/'))['Hintergrundbild der Karte'], false);
      final noPathColour = svg.replaceAll(RegExp(r'\.learningmap-path \{[^}]*\}'), '.learningmap-path { fill: none; }');
      expect(check(noPathColour)['Aussehen der Karte'], false);
      expect(check(svg.replaceAll('cx="120"', 'cx="121"'))['Orte der Karte'], false);
      expect(check(svg.replaceAll('L 680 280', 'L 680 281'))['Wege der Karte'], false);
      expect(check(svg, (s) => (s['paths'] as List).clear())['Wege der Karte'], false);
      expect(check(svg.replaceAll('fill: #26a269', 'fill: '))['Aussehen der Karte'], false);
      expect(check(svg, (s) => s['showtext'] = false)['Aussehen der Karte'], false);
    });
  });

  test('a title may carry an added suffix only on a target place', () {
    expect(titleNamesPlace('A (Zielort)', 'A', target: true), isTrue);
    expect(titleNamesPlace('A (Zielort)', 'A', target: false), isFalse);
    expect(titleNamesPlace('A B', 'A', target: true), isFalse);
  });

  test('image size of PNG, rotated JPEG and SVG', () {
    expect(mapHeight('a.png', pngHeader(1600, 900)), 450);
    // Portrait photo: EXIF orientation 6 swaps the dimensions.
    final jpeg = jpegHeader(1600, 1200, orientation: 6);
    expect(mapHeight('a.jpg', jpeg), 1066);
    expect(mapHeight('a.svg', utf8.encode('<svg viewBox="0 0 1000 560"/>')), 448);
    expect(mapHeight('a.svg', utf8.encode('<svg width="400px" height="300px"/>')), 600);
    expect(() => mapHeight('a.png', [1, 2, 3]), throwsA(isA<MoodleFehler>()));
    // A frame segment too short to carry a size.
    expect(() => mapHeight('a.jpg', [0xff, 0xd8, 0xff, 0xc0, 0, 2]), throwsA(isA<MoodleFehler>()));
  });

  group('Kartenkopie: nur Neubeschriftung verknüpfter Orte wird toleriert', () {
    Map<String, Object?> karte(
      String svg, {
      Object? ziel1 = 5,
      Object? ziel2,
    }) => {
      'svgcode': svg,
      'placestore': {
        'places': [
          {'id': 'p1', 'linkedActivity': ziel1},
          {'id': 'p2', 'linkedActivity': ziel2},
        ],
      },
    };
    String svg({
      String name1 = 'Quelle',
      String name2 = 'Unverknüpft',
      String cx = '200',
      String form = 'circle',
    }) =>
        '<svg><$form id="p1" cx="$cx"/>'
        '<title id="titlep1">$name1</title>'
        '<text id="textp1">$name1</text>'
        '<circle id="p2"/>'
        '<title id="titlep2">$name2</title>'
        '<text id="textp2">$name2</text></svg>';

    test('Neubeschriftung eines verknüpften Orts ändert nichts', () {
      expect(
        gleicherKartenInhaltFuerTest(
          karte(svg()),
          karte(svg(name1: 'Ziel in anderem Kurs')),
        ),
        isTrue,
      );
    });

    test('a new map id and draft area of the copy change nothing', () {
      Map<String, Object?> asRead(({String svgcode, String placestore}) k) {
        final store = jsonDecode(k.placestore) as Map<String, dynamic>;
        return {'svgcode': k.svgcode, 'orte': store['places'], 'placestore': store};
      }

      final source = asRead(build());
      final copy = asRead(build(mapid: '67abc12def345'));
      copy['svgcode'] = (copy['svgcode'] as String).replaceAll('/user/draft/9/', '/user/draft/12/');
      expect(gleicherKartenInhaltFuerTest(source, copy), isTrue);
    });

    test('verschobener Ort oder geänderte Form werden erkannt', () {
      expect(
        gleicherKartenInhaltFuerTest(karte(svg()), karte(svg(cx: '300'))),
        isFalse,
      );
      expect(
        gleicherKartenInhaltFuerTest(karte(svg()), karte(svg(form: 'rect'))),
        isFalse,
      );
    });
  });

  test('ungültiges placestore meldet nur Parserposition und Zeichensignatur', () {
    final form = html_parser.parse('''<form>
      <textarea name="svgcode">svg</textarea>
      <input name="placestore" value="private-course-content">
    </form>''').querySelector('form')!;

    expect(
      () => lernlandkarteLesen(form),
      throwsA(
        isA<MoodleFehler>()
            .having((e) => e.meldung, 'Meldung', contains('Parserposition'))
            .having(
              (e) => e.meldung,
              'Meldung',
              isNot(contains('private-course-content')),
            ),
      ),
    );
  });
}
