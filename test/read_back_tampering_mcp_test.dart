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
import 'hilfen/schreib_pruefstand.dart';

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
      values.addAll(stores);
      umbenennen(101, values['name']!);
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  /// What Moodle keeps instead of what was sent.
  Map<String, String> stores = {};

  final values = {
    'name': 'ZZ Seite',
    'cmidnumber': 'ZZ-1',
    'gradepass': '3,00',
    'filetypes': '.docx',
    'limit_min': '1',
    'limit_max': '2',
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
    String text(String key) => '<input type="text" name="$key" value="${escape.convert(values[key]!)}">';
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="101">'
        '${row('name', 'text', text('name'))}'
        '${editor('introeditor[text]', 'introeditor[itemid]')}'
        '${editor('page[text]', 'page[itemid]')}'
        '${yesNo('printintro')}${yesNo('printlastmodified')}'
        '${row('cmidnumber', 'text', text('cmidnumber'))}'
        '${row('gradepass', 'float', text('gradepass'))}'
        // A field type the app lets the AI set on any activity.
        '${row('filetypes', 'duration', text('filetypes'))}'
        '${row('limits', 'duration', '<label>Min ${text('limit_min')}</label><label>Max ${text('limit_max')}</label>')}'
        '</form>';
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
    );
  }, timeout: _timeout);

  test('aendern: a text setting counts only when Moodle stores what was sent', () async {
    Future<void> expectVerified(
      bool verified,
      Map<String, Object> settings, [
      Map<String, String> stores = const {},
    ]) async {
      final moodle = _PageDouble()..stores = stores;
      final app = await SchreibPruefstand.starten(moodle);
      try {
        await app.ohneFreigabe('aktivitaet_lesen', {'cmid': 101});
        final answer = (await app.mitFreigabe('aendern', {
          'ordner': 'cm-101',
          'einstellungen': settings,
        }, ja: true)).antwort;
        expect(answer, contains('verified: $verified'), reason: '$settings, Moodle stores $stores');
      } finally {
        await app.stoppen();
      }
    }

    // Emptied: only an empty field counts.
    await expectVerified(true, {'cmidnumber': ''});
    await expectVerified(false, {'cmidnumber': ''}, {'cmidnumber': 'ZZ-1'});
    await expectVerified(
      false,
      {
        'limit_min': {'Max': ''},
      },
      {'limit_max': '2'},
    );
    // An ID number is text, also when it looks like a number.
    await expectVerified(false, {'cmidnumber': '1.0'}, {'cmidnumber': '1'});
    // Numbers as Moodle writes them back.
    await expectVerified(true, {'gradepass': '5'}, {'gradepass': '5,00'});
    await expectVerified(
      true,
      {
        'limit_min': {'Max': '5'},
      },
      {'limit_max': '5,00'},
    );
    await expectVerified(false, {'gradepass': '5'}, {'gradepass': '15,00'});
  // Moodle writes file types with a dot.
    await expectVerified(true, {'filetypes': 'pdf'}, {'filetypes': '.pdf'});
  }, timeout: _timeout);

  test('aendern of a quiz enabling completion with min attempts: read back succeeds when completion freezes', () async {
    await expectEveryWrittenFieldRead<_QuizCompletionDouble>(
      moodle: _QuizCompletionDouble.new,
      form: (_) => '/course/modedit.php?update=102',
      prepare: (app, _) => app.ohneFreigabe('aktivitaet_lesen', {'cmid': 102}),
      write: (app, _) async {
        final result = await app.mitFreigabe('aendern', {
          'ordner': 'cm-102',
          'einstellungen': {
            'completion': 'Bedingungen hinzufügen',
            'completionminattemptsgroup': {
              'Minimale Anzahl von Versuchen': 'ja',
              'completionminattempts': '1',
            },
          },
        }, ja: true);
        if (result.antwort.contains('verified: true')) {
          final settings = jsonDecode(
            File('${app.arbeitsordner}/cm-102/einstellungen.json').readAsStringSync(),
          ) as List;
          final completion = settings.whereType<Map>().where((e) => e['schluessel'] == 'completion').firstOrNull;
          expect(completion?['wert'], 'Bedingungen hinzufügen');
          expect(completion?['auswahlwert'], '2');
        }
        return result.antwort;
      },
    );
  }, timeout: _timeout);
}

/// A quiz whose completion fields freeze once automatic completion is enabled,
/// matching Moodle's core_form/element-radio and completionminattemptsgroup HTML.
class _QuizCompletionDouble extends MoodleDoppel {
  _QuizCompletionDouble() : super(basispfad: _basePath) {
    aktivitaet(102, 'quiz', 'ZZ Test');
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      completion = f['completion']?.last ?? completion;
      minAttemptsEnabled = f['completionminattemptsenabled']?.last == '1';
      minAttempts = f['completionminattempts']?.last ?? minAttempts;
      if (completion == '2' && minAttemptsEnabled) {
        completionLocked = true;
      }
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  String completion = '0';
  bool minAttemptsEnabled = false;
  String minAttempts = '1';
  bool completionLocked = false;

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

  String _radioRow(String value, String label) {
    final checked = completion == value;
    final hidden = completionLocked && checked ? '<input type="hidden" name="completion" value="$value">' : '';
    final nameAttr = completionLocked ? '' : ' name="completion"';
    final disabledAttr = completionLocked ? ' disabled' : '';
    final checkedAttr = checked ? ' checked' : '';
    return '<div class="mb-3 row fitem">'
        '<div class="col-md-3 col-form-label pb-0 pt-0"><label class="d-inline word-break" for="id_completion_$value"></label></div>'
        '<div class="col-md-9 checkbox"><div class="form-check d-flex left-indented">'
        '<label class="form-check-label">$hidden'
        '<input type="radio" class="form-check-input"$nameAttr id="id_completion_$value" value="$value"$checkedAttr$disabledAttr> $label'
        '</label></div></div></div>';
  }

  String _form() {
    const escape = HtmlEscape(HtmlEscapeMode.attribute);
    final hiddenCheckbox = completionLocked
        ? '<input type="hidden" name="completionminattemptsenabled" value="${minAttemptsEnabled ? '1' : '0'}">'
        : '';
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="quiz">'
        '<input type="hidden" name="_qf__mod_quiz_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="102">'
        '<div id="fitem_id_name" class="mb-3 row fitem"><div class="col-md-3 col-form-label"><label for="id_name">Name</label></div>'
        '<div class="col-md-9 felement" data-fieldtype="text"><input type="text" name="name" id="id_name" value="ZZ Test"></div></div>'
        '<fieldset><legend>Abschlussbedingungen</legend>'
        '${completionLocked ? '<input type="submit" name="unlockcompletion" value="Abschlussoptionen entsperren">' : ''}'
        '<input type="hidden" name="completionunlocked" value="${completionLocked ? '0' : '1'}">'
        '${_radioRow('0', 'Keine')}'
        '${_radioRow('1', 'Manuell markieren')}'
        '${_radioRow('2', 'Bedingungen hinzufügen')}'
        '<div id="fgroup_id_completionminattemptsgroup" class="mb-3 row fitem" data-groupname="completionminattemptsgroup">'
        '<div class="col-md-3 col-form-label"></div>'
        '<div class="col-md-9 felement" data-fieldtype="group">'
        '<label class="form-check fitem">$hiddenCheckbox'
        '<input type="checkbox" name="completionminattemptsenabled" id="id_completionminattemptsenabled" value="1"'
        '${minAttemptsEnabled ? ' checked' : ''}${completionLocked ? ' disabled' : ''}> Minimale Anzahl von Versuchen</label>'
        '<input type="text" name="completionminattempts" id="id_completionminattempts"'
        '${completionLocked ? ' readonly' : ''} value="${escape.convert(minAttempts)}">'
        '</div></div>'
        '</fieldset></form>';
  }
}
