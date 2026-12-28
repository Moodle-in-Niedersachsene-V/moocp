// A hand-built Lernlandkarte on the MoodleDoppel: places with gaps in their
// ids (as the plugin's editor leaves them), an SVG part and a placestore entry
// the app does not know, a background image in the draft area, saving like
// Moodle (it rewrites the style block and hands out a new draft on every load).
import 'dart:convert';
import 'dart:io';

import 'map_skeleton.dart';
import 'moodle_doppel.dart';

const mapCmid = 101;

/// The map `aktivitaet_anlegen` creates on this double.
const newMapCmid = 105;
const mapName = 'ZZ Karte';

class KartenDoppel extends MoodleDoppel {
  KartenDoppel({super.basispfad}) {
    aktivitaet(mapCmid, 'learningmap', mapName);
    aktivitaet(102, 'page', 'ZZ Seite');
    aktivitaet(103, 'page', 'ZZ Zweite Seite');
    aktivitaet(104, 'learningmap', 'ZZ Andere Karte');
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      if (f.containsKey('add')) {
        aktivitaet(newMapCmid, 'learningmap', f['name']!.single, sichtbar: f['visible']!.single == '1');
      }
      intro = f['introeditor[text]']?.single ?? intro;
      showOnCoursePage = f['showmaponcoursepage']?.single ?? showOnCoursePage;
      final next = jsonDecode(f['placestore']!.single) as Map<String, dynamic>;
      store = next;
      image = {..._drafts[f['backgroundfile']!.single]!};
      svg = restyleLikeMoodle(
        f['svgcode']!.single.replaceAll(RegExp(r'[^"]*/user/draft/\d+/'), '@@PLUGINFILE@@/'),
        next,
      );
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    svg = restyleLikeMoodle(svg, store);
  }

  Map<String, dynamic> store = {
    'mapid': 'm1',
    'editmode': true,
    'id': 4,
    'places': [
      for (final (id, cmid) in const [('p0', 102), ('p2', null), ('p3', null)])
        {'id': id, 'linkId': 'a${id.substring(1)}', 'linkedActivity': cmid},
    ],
    'paths': [
      {'id': 'p0_2', 'fid': 'p0', 'sid': 'p2'},
      {'id': 'p2_3', 'fid': 'p2', 'sid': 'p3'},
    ],
    'startingplaces': ['p0'],
    'targetplaces': ['p3'],
    'placecolor': '#c01c28',
    'visitedcolor': '#26a269',
    'strokecolor': '#ffffff',
    'textcolor': '#ffffff',
    'strokeopacity': 1,
    'showtext': true,
    'hidepaths': false,
    'usecheckmark': false,
    'height': 600,
    'width': 800,
    'zzEigenes': 'bleibt',
  };

  var svg = mapSkeleton('m1')
      .replaceFirst('<svg ', '<svg viewBox="0 0 800 600" ')
      .replaceFirst('height="600" class', 'height="600" data-zz="1" class')
      .replaceFirst('xlink:href=""', 'xlink:href="@@PLUGINFILE@@/karte.png"')
      .replaceFirst(
        '<g id="pathsGroup">\n',
        '<rect id="zzDeko" x="1" y="1"/>\n<g id="pathsGroup">\n'
            '<path class="learningmap-path" id="p0_2" d="M 100 100 Q 200 50, 300 100"/>'
            '<path class="learningmap-path" id="p2_3" d="M 300 100 L 500 100"/>',
      )
      .replaceFirst(
        '<g id="placesGroup">\n',
        '<g id="placesGroup">\n'
            '${_place('0', 100, 'ZZ Seite', '')}${_place('2', 300, 'ZZ Geplant', ' learningmap-emptyplace')}'
            '${_place('3', 500, '', ' learningmap-emptyplace learningmap-targetplace')}',
      );

  static String _place(String n, int x, String label, String classes) =>
      '<a id="a$n" xlink:href="" tabindex="0"><circle class="learningmap-place learningmap-draggable$classes" '
      'id="p$n" cx="$x" cy="100" r="10"/><title id="titlep$n">$label</title>'
      '<text id="textp$n" x="$x" y="100" dx="15" dy="15">$label</text></a>';

  /// Moodle's completion tracking: 2 is automatic.
  var completion = '2';

  var intro = '';
  var showOnCoursePage = '0';

  /// Runs while the app uploads the new background image.
  void Function()? onUpload;

  Map<String, List<int>> image = {'karte.png': pngHeader(1600, 1200)};
  final _drafts = <String, Map<String, List<int>>>{};
  var _draft = 100;

  String _settings() =>
      '<div class="row fitem"><label class="col-form-label">ZZ Auf der Kursseite zeigen</label>'
      '<div class="felement" data-fieldtype="select"><select name="showmaponcoursepage">'
      '${[for (final (v, l) in const [('0', 'Nein'), ('1', 'Ja')]) '<option value="$v"${v == showOnCoursePage ? ' selected' : ''}>$l</option>'].join()}'
      '</select></div></div>';

  String _form(int cmid) {
    final draft = '${++_draft}';
    _drafts[draft] = {...image};
    const escape = HtmlEscape(HtmlEscapeMode.attribute);
    final files = [
      for (final e in image.entries)
        {
          'type': 'file',
          'filepath': '/',
          'filename': e.key,
          'size': e.value.length,
          'datemodified': 1,
          'url': '$basis/draftfile.php/5/user/draft/$draft/${e.key}',
        },
    ];
    return '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":${MoodleDoppel.kurs},"contextid":"55"};'
        'var repo={"id":4,"type":"upload"};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="learningmap">'
        '<input type="hidden" name="_qf__mod_learningmap_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$cmid">'
        '<input type="text" name="name" value="${escape.convert(aktivitaeten[cmid]!.name)}">'
        '<textarea name="introeditor[text]">${const HtmlEscape().convert(intro)}</textarea>'
        '<input type="hidden" name="introeditor[itemid]" value="$draft">'
        '${_settings()}'
        '<input type="hidden" name="completion" value="$completion">'
        '<input type="hidden" name="completiontype" value="1">'
        '<input type="hidden" name="backgroundfile" value="$draft">'
        '<textarea name="svgcode">'
        '${const HtmlEscape().convert(svg.replaceAll('@@PLUGINFILE@@/', '$basis/draftfile.php/5/user/draft/$draft/'))}'
        '</textarea>'
        '<input type="hidden" name="placestore" value="${escape.convert(jsonEncode(store))}">'
        '<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_backgroundfile', 'itemid': int.parse(draft), 'client_id': 'c', 'list': files})});</script></form>';
  }

  /// The form of a new map, with the plugin's skeleton.
  String _newForm(String section) {
    final draft = '${++_draft}';
    _drafts[draft] = {};
    return '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":${MoodleDoppel.kurs},"contextid":"55"};'
        'var repo={"id":4,"type":"upload"};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="learningmap">'
        '<input type="hidden" name="_qf__mod_learningmap_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="section" value="$section">'
        '<input type="hidden" name="add" value="learningmap">'
        '<input type="text" name="name" value="">'
        '<textarea name="introeditor[text]"></textarea>'
        '<input type="hidden" name="introeditor[itemid]" value="$draft">'
        '<input type="hidden" name="visible" value="0">'
        '${_settings()}'
        '<input type="hidden" name="backgroundfile" value="$draft">'
        '<textarea name="svgcode">${const HtmlEscape().convert(mapSkeleton('neu'))}</textarea>'
        '<input type="hidden" name="placestore" value="{&quot;mapid&quot;:&quot;neu&quot;,&quot;editmode&quot;:true}">'
        '<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_backgroundfile', 'itemid': int.parse(draft), 'client_id': 'c', 'list': <Object>[]})});</script></form>';
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String path, Map<String, String> query) async {
    if (r.method == 'GET' && path == '/course/modedit.php' && query['add'] == 'learningmap') {
      r.response
        ..headers.contentType = ContentType.html
        ..write(_newForm(query['section'] ?? '1'));
    } else if (r.method == 'GET' && path == '/course/modedit.php' &&
        const {'$mapCmid', '$newMapCmid'}.contains(query['update'])) {
      r.response
        ..headers.contentType = ContentType.html
        ..write(_form(int.parse(query['update']!)));
    } else if (path.startsWith('/draftfile.php/')) {
      final parts = r.uri.pathSegments;
      r.response.headers.contentType = ContentType('image', 'png');
      r.response.add(_drafts[parts[parts.length - 2]]![parts.last]!);
    } else if (path == '/repository/draftfiles_ajax.php') {
      final fields = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      _drafts[fields['itemid']]!.remove(fields['filename']);
      r.response.write('{}');
    } else if (path == '/repository/repository_ajax.php') {
      final body = latin1.decode(await r.fold<List<int>>([], (all, chunk) => all..addAll(chunk)));
      final draft = RegExp(r'name="itemid"\r\n(?:[^\r\n]+\r\n)*\r\n(\d+)').firstMatch(body)![1]!;
      final file = RegExp(r'filename="([^"]+)"\r\n(?:[^\r\n]+\r\n)*\r\n').firstMatch(body)!;
      final end = body.indexOf('\r\n--', file.end);
      onUpload?.call();
      _drafts[draft]![file[1]!] = latin1.encode(body.substring(file.end, end));
      r.response.write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/$draft/${file[1]}'}));
    } else {
      return false;
    }
    await r.response.close();
    return true;
  }
}
