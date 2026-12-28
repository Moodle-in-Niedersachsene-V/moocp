// Every field a writing tool sends has to be seen by its read back: Moodle
// stores one of them differently, and the answer must not say `verified: true`.
// What the helper does: hilfen/read_back_tampering.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/karten_doppel.dart';
import 'hilfen/map_skeleton.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/read_back_tampering.dart';

const _basePath = '/schule';
const _timeout = Timeout(Duration(minutes: 3));

/// What Moodle makes of the image and of the style block it writes itself.
final Map<String, void Function(KartenDoppel)> _storedMap = {
  'image bytes': (m) => m.image = {for (final name in m.image.keys) name: pngHeader(10, 10)},
  'image address of another draft': (m) =>
      m.svg = m.svg.replaceAll('@@PLUGINFILE@@/', '${m.basis}/draftfile.php/5/user/draft/9/'),
  for (final (selector, property) in const [
    ('.learningmap-place', 'fill'),
    ('.learningmap-place', 'stroke'),
    ('.learningmap-place', 'stroke-opacity'),
    ('.learningmap-place.learningmap-visited', 'fill'),
    ('.learningmap-path', 'stroke'),
    ('text', 'fill'),
  ])
    'style $selector $property': (m) {
      final rule = RegExp('(${RegExp.escape(' $selector ')}\\{[^}]*?\\b)$property:');
      expect(m.svg, contains(rule));
      m.svg = m.svg.replaceFirstMapped(rule, (found) => '${found[1]}zz-$property:');
    },
};

/// A text page whose form shows what was saved.
class _PageDouble extends MoodleDoppel {
  _PageDouble() : super(basispfad: _basePath) {
    aktivitaet(101, 'page', 'ZZ Seite');
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      for (final key in values.keys.toList()) {
        values[key] = f[key]!.last;
      }
      umbenennen(101, values['name']!);
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  final values = {
    'name': 'ZZ Seite',
    'introeditor[text]': '<p>ZZ alt</p>',
    'page[text]': '<p>ZZ alt</p>',
    'printintro': '0',
    'printlastmodified': '1',
  };

  /// Before the double's own form of the activity.
  @override
  Future<bool> sonderAnfrage(HttpRequest r, String path, Map<String, String> query) async {
    if (r.method != 'GET' || path != '/course/modedit.php') return false;
    r.response
      ..headers.contentType = ContentType.html
      ..write(
        '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":${MoodleDoppel.kurs},"contextid":"55"};</script>${_form()}',
      );
    await r.response.close();
    return true;
  }

  String _form() {
    const escape = HtmlEscape();
    String row(String key, String type, String control) =>
        '<div class="row fitem"><label class="col-form-label">ZZ $key</label>'
        '<div class="felement" data-fieldtype="$type">$control</div></div>';
    String editor(String key, String id) => row(
      key,
      'editor',
      '<textarea name="$key">${escape.convert(values[key]!)}</textarea><input type="hidden" name="$id" value="7">',
    );
    String yesNo(String key) => row(
      key,
      'select',
      '<select name="$key">'
          '${[
            for (final (v, l) in const [('0', 'Nein'), ('1', 'Ja')]) '<option value="$v"${v == values[key] ? ' selected' : ''}>$l</option>',
          ].join()}</select>',
    );
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="101">'
        '${row('name', 'text', '<input type="text" name="name" value="${escape.convert(values['name']!)}">')}'
        '${editor('introeditor[text]', 'introeditor[itemid]')}'
        '${editor('page[text]', 'page[itemid]')}'
        '${yesNo('printintro')}${yesNo('printlastmodified')}</form>';
  }
}

void main() {
  test('creating a Lernlandkarte: every written part is read back', () async {
    await expectEveryWrittenFieldRead(
      moodle: () => KartenDoppel(basispfad: _basePath),
      form: (_) => '/course/modedit.php?add=learningmap&type=&course=${MoodleDoppel.kurs}&section=1&return=0&sr=0',
      write: (app, moodle) async {
        final folder = '${app.arbeitsordner}/neu';
        File('$folder/bereiche/backgroundfile/bild.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(pngHeader(1600, 1200));
        File('$folder/introeditor.html').writeAsStringSync('<p>ZZ Karte</p>');
        File('$folder/lernlandkarte.json').writeAsStringSync(
          jsonEncode({
            'breite': 800,
            'orte': [
              {
                'id': 'p1',
                'x': 100,
                'y': 100,
                'ziel': {'cmid': 102, 'name': 'ZZ Seite'},
              },
              {'id': 'p2', 'x': 500, 'y': 300, 'titel': 'ZZ Geplant', 'zielort': true},
            ],
            'wege': [
              {
                'von': 'p1',
                'nach': 'p2',
                'bogen': {'x': 300, 'y': 50},
              },
            ],
            'farben': {'ort': '#111111', 'besucht': '#222222', 'linie': '#333333', 'text': '#444444'},
            'anzeige': {'nebel': true, 'pulsieren': true},
            'alternativtext': {'titel': 'ZZ Titel', 'beschreibung': 'ZZ Beschreibung'},
          }),
        );
        final result = await app.mitFreigabe('aktivitaet_anlegen', {
          'kurs': MoodleDoppel.kurs,
          'abschnitt_id': 1,
          'typ': 'learningmap',
          'name': 'ZZ Neue Karte',
          'ordner': 'neu',
          'sichtbar': true,
          'einstellungen': {'showmaponcoursepage': 'Ja'},
        }, ja: true);
        return result.antwort;
      },
      stored: _storedMap,
    );
  }, timeout: _timeout);

  test('changing a Lernlandkarte: every written part is read back', () async {
    await expectEveryWrittenFieldRead(
      moodle: () => KartenDoppel(basispfad: _basePath),
      form: (_) => '/course/modedit.php?update=$mapCmid',
      prepare: (app, _) => app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid}),
      write: (app, _) async {
        final folder = '${app.arbeitsordner}/cm-$mapCmid';
        final file = File('$folder/lernlandkarte.json');
        final state = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final places = state['orte'] as List;
        (places[1] as Map)['x'] = 320;
        places.removeAt(2);
        places.add({
          'id': 'p4',
          'x': 700,
          'y': 400,
          'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
        });
        (state['wege'] as List)
          ..removeAt(1)
          ..add({'von': 'p2', 'nach': 'p4'});
        state['farben'] = {'ort': '#111111', 'besucht': '#222222', 'linie': '#333333', 'text': '#444444'};
        (state['anzeige'] as Map)['nebel'] = true;
        state['alternativtext'] = {'titel': 'ZZ Titel', 'beschreibung': 'ZZ Beschreibung'};
        file.writeAsStringSync(jsonEncode(state));
        File('$folder/bereiche/backgroundfile/karte.png').writeAsBytesSync(pngHeader(800, 450));
        final result = await app.mitFreigabe('lernlandkarte_aendern', {
          'cmid': mapCmid,
          'name': mapName,
          'ordner': folder,
          'vollstaendig': true,
        }, ja: true);
        return result.antwort;
      },
      stored: _storedMap,
    );
  }, timeout: _timeout);

  test('aendern of a text page: every written field is read back', () async {
    await expectEveryWrittenFieldRead<_PageDouble>(
      moodle: _PageDouble.new,
      form: (_) => '/course/modedit.php?update=101',
      prepare: (app, _) => app.ohneFreigabe('aktivitaet_lesen', {'cmid': 101}),
      write: (app, _) async {
        for (final file in ['introeditor.html', 'page.html']) {
          File('${app.arbeitsordner}/cm-101/$file').writeAsStringSync('<p>ZZ neu</p>');
        }
        final result = await app.mitFreigabe('aendern', {
          'ordner': 'cm-101',
          'einstellungen': {'name': 'ZZ Neue Seite', 'printintro': 'Ja', 'printlastmodified': 'Nein'},
        }, ja: true);
        return result.antwort;
      },
      stored: {
        'name replaced': (m) {
          m.values['name'] = 'ZZ Anders';
          m.umbenennen(101, 'ZZ Anders');
        },
      },
      exceptions: {
        // Gap in the app: a text setting counts as read when the stored value only
        // contains the sent one (formular_transport/probe_und_fuellen.dart,
        // zuruecklesen), so that "5" matches Moodle's "5,00".
        'name': 'appended text is not noticed',
      },
    );
  }, timeout: _timeout);
}
