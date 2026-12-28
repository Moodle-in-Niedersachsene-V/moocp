// Name, description and completion rule of an existing Lernlandkarte through
// `aendern` (#804). Image, drawing and map data go back to Moodle as they were.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _map = 101;
const _target = 102;

const _placestore = '{"mapid":"m1","editmode":false,"places":[{"id":"p1","linkedActivity":102}],'
    '"paths":[],"startingplaces":["p1"],"targetplaces":["p1"]}';

class _MapMoodle extends MoodleDoppel {
  var name = 'ZZ Karte', intro = '<p>ZZ alt</p>', rule = '0';
  var locked = false, hasImage = true, losesImage = false;
  var _draft = 100;
  Map<String, List<String>>? sent;

  String _row(String id, String type, String content) =>
      '<div class="row fitem" id="fitem_id_$id"><label class="col-form-label">ZZ Feld $id</label>'
      '<div class="felement" data-fieldtype="$type">$content</div></div>';

  String _choice(String id, String value, Map<String, String> options) => locked
      ? _row(id, 'static', '<div class="form-control-static">${options[value]}</div>')
      : _row(id, 'select', '<select name="$id">'
          '${[for (final o in options.entries) '<option value="${o.key}"${o.key == value ? ' selected' : ''}>${o.value}</option>'].join()}</select>');

  String get _svg => '<svg><image href="$basis/draftfile.php/5/user/draft/$_draft/karte.svg"/>'
      '<circle id="p1" cx="120"/></svg>';

  String _form() {
    _draft++;
    const escape = HtmlEscape();
    final files = [
      if (hasImage)
        {
          'type': 'file',
          'filepath': '/',
          'filename': 'karte.svg',
          'size': 6,
          'datemodified': 1,
          'url': '$basis/draftfile.php/5/user/draft/$_draft/karte.svg',
        },
    ];
    return '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":${MoodleDoppel.kurs},"contextid":"55"};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="learningmap">'
        '<input type="hidden" name="_qf__mod_learningmap_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$_map">'
        '${_row('name', 'text', '<input type="text" name="name" value="${escape.convert(name)}">')}'
        '<textarea name="introeditor[text]">${escape.convert(intro)}</textarea>'
        '<input type="hidden" name="introeditor[format]" value="1">'
        '<input type="hidden" name="introeditor[itemid]" value="$_draft">'
        '${_choice('completion', '2', const {'0': 'Keine', '2': 'Automatisch'})}'
        '${_choice('completiontype', rule, const {'0': 'Keine', '1': 'Ein Zielort', '2': 'Alle Zielorte', '3': 'Alle Orte'})}'
        '${locked ? '<input type="submit" name="unlockcompletion" value="Entsperren">' : ''}'
        '<input type="hidden" name="backgroundfile" value="$_draft">'
        '<textarea name="svgcode">${escape.convert(_svg)}</textarea>'
        "<input type=\"hidden\" name=\"placestore\" value='$_placestore'>"
        '<script>M.form_filemanager.init(Y, ${jsonEncode({
              'target': 'id_backgroundfile',
              'itemid': _draft,
              'client_id': 'c',
              'list': files,
            })});</script></form>';
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String path, Map<String, String> query) async {
    if (r.method != 'GET') return false;
    if (path == '/course/modedit.php' && query['update'] == '$_map') {
      r.response
        ..headers.contentType = ContentType.html
        ..write(_form());
    } else if (path.startsWith('/draftfile.php/')) {
      r.response.write('<svg/>');
    } else {
      return false;
    }
    await r.response.close();
    return true;
  }
}

void main() {
  late _MapMoodle moodle;
  late SchreibPruefstand app;

  setUp(() async {
    moodle = _MapMoodle()
      ..aktivitaet(_map, 'learningmap', 'ZZ Karte')
      ..aktivitaet(_target, 'page', 'ZZ Seite');
    moodle.formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      moodle.sent = f;
      moodle.name = f['name']!.last;
      moodle.umbenennen(_map, moodle.name);
      moodle.intro = f['introeditor[text]']!.last;
      moodle.rule = f['completiontype']?.last ?? moodle.rule;
      if (moodle.losesImage) moodle.hasImage = false;
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    app = await SchreibPruefstand.starten(moodle);
    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _map});
  });
  tearDown(() => app.stoppen());

  Map<String, Object?> call([Map<String, Object?> settings = const {}]) =>
      {'ordner': 'cm-$_map', 'einstellungen': settings};

  File file(String path) => File('${app.arbeitsordner}/cm-$_map/$path');

  test('name, description and completion rule change; image, SVG and map data stay', () async {
    file('introeditor.html').writeAsStringSync('<p>ZZ neu</p>');

    final result =
        await app.mitFreigabe('aendern', call({'name': 'ZZ Neue Karte', 'completiontype': 'Alle Orte'}), ja: true);

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect([moodle.name, moodle.intro, moodle.rule], ['ZZ Neue Karte', '<p>ZZ neu</p>', '3']);
    final sent = moodle.sent!;
    expect(sent['placestore'], [_placestore]);
    final draft = sent['backgroundfile']!.single;
    expect(sent['svgcode'], [
      '<svg><image href="${moodle.basis}/draftfile.php/5/user/draft/$draft/karte.svg"/><circle id="p1" cx="120"/></svg>',
    ]);
    expect(moodle.hasImage, isTrue);
  });

  test('a background image lost on saving shows up in the read back', () async {
    moodle.losesImage = true;

    final result = await app.mitFreigabe('aendern', call({'name': 'ZZ Neue Karte'}), ja: true);

    expect(result.antwort, allOf(contains('verified: false'), contains('Hintergrundbild')), reason: result.antwort);
  });

  test('locked completion fields: nothing is unlocked and the message says so', () async {
    moodle.locked = true;
    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _map});

    final answer = await app.ohneFreigabe('aendern', call({'completiontype': 'Alle Orte'}));

    expect(answer, allOf(contains('eingefroren'), contains('ZZ Feld completiontype')));
    expect(moodle.sent, isNull);
  });

  test('image, SVG and map data cannot be changed through aendern', () async {
    for (final k in const ['svgcode', 'placestore']) {
      expect(await app.ohneFreigabe('aendern', call({k: 'x'})), contains('Nichts gespeichert'), reason: k);
    }
    file('bereiche/backgroundfile/karte.svg').writeAsStringSync('<svg>neu</svg>');
    expect(await app.ohneFreigabe('aendern', call()), contains('Bilder und Dateien'));
    expect(moodle.sent, isNull);
  });
}
