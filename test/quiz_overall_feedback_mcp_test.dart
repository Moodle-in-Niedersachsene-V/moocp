// Overall feedback of a quiz (#213) through MCP against a double that behaves
// like Moodle's form: further ranges only appear after the "add fields" button,
// which saves nothing; boundaries come back as percentages.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 30;
const _maxGrade = 10.0;

typedef _Range = ({String boundary, String text});

/// [ranges]: descending, the last one without boundary (bottom 0 %).
class _QuizDoppel extends MoodleDoppel {
  _QuizDoppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) {
      if (q.containsKey('add')) return _form(neu: true);
      return _form(neu: false);
    };
  }

  /// Saved ranges: boundary (percent, empty for the lowest) and text.
  List<_Range> ranges = [(boundary: '', text: '<p>ZZ Start</p>')];
  bool created = false;
  String name = 'ZZ Test';

  /// Files uploaded into draft areas, as (itemid, name).
  final uploads = <(String, String)>[];

  /// Every submit of the form, with its fields.
  final posts = <Map<String, List<String>>>[];

  /// Does Moodle save on the "add fields" button (redirect instead of form)?
  bool buttonSaves = false;

  /// Answers the "add fields" button with HTTP 500.
  bool buttonFails = false;
  int get saves => posts.where((p) => !p.containsKey('boundary_add_fields')).length;

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created) {'id': _cmid, 'module': 'quiz', 'name': name, 'visible': 0, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad == '/repository/repository_ajax.php') {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
      String part(String name) => RegExp('name="$name"\r\n\r\n([^\r]*)').firstMatch(body)![1]!;
      final file = part('title');
      uploads.add((part('itemid'), file));
      r.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/${part('itemid')}/$file'}));
      await r.response.close();
      return true;
    }
    if (pfad.startsWith('/draftfile.php/')) {
      r.response
        ..headers.contentType = ContentType('image', 'png')
        ..add([1, 2, 3]);
      await r.response.close();
      return true;
    }
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    posts.add(f);
    final button = f.containsKey('boundary_add_fields');
    schreibversuche.add(button ? 'Knopf' : 'Speichern');
    if (button && buttonFails) {
      r.response.statusCode = HttpStatus.internalServerError;
    } else if (button && !buttonSaves) {
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(_form(neu: f.containsKey('add'), sent: f));
    } else {
      _save(f);
      r.response
        ..statusCode = HttpStatus.seeOther
        ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    }
    await r.response.close();
    return true;
  }

  void _save(Map<String, List<String>> f) {
    String one(String k) => f[k]?.last ?? '';
    created = true;
    name = one('name');
    final next = <_Range>[];
    var i = 0;
    final slots = int.parse(one('boundary_repeats'));
    while (i < slots && one('feedbackboundaries[$i]').isNotEmpty) {
      final raw = one('feedbackboundaries[$i]');
      final percent = raw.endsWith('%')
          ? double.parse(raw.substring(0, raw.length - 1))
          : 100 * double.parse(raw) / _maxGrade;
      final text = (percent * 1000000).round() / 1000000;
      next.add((boundary: '${text == text.roundToDouble() ? text.round() : text}%', text: one('feedbacktext[$i][text]')));
      i++;
    }
    next.add((boundary: '', text: one('feedbacktext[$i][text]')));
    ranges = next;
  }

  String _form({required bool neu, Map<String, List<String>>? sent}) {
    const esc = HtmlEscape();
    const attr = HtmlEscape(HtmlEscapeMode.attribute);
    String value(String k, String fallback) => sent == null ? fallback : (sent[k]?.last ?? fallback);
    final stored = neu ? <_Range>[] : ranges;
    var slots = stored.isEmpty ? 1 : stored.length - 1;
    if (sent != null) slots = int.parse(sent['boundary_repeats']!.last) + 3;
    String editor(int i) {
      final text = value('feedbacktext[$i][text]', i < stored.length ? stored[i].text : '');
      return '<div class="fitem row"><label class="col-form-label">Feedback</label>'
          '<div class="felement" data-fieldtype="editor">'
          '<textarea name="feedbacktext[$i][text]">${esc.convert(text)}</textarea>'
          '<input type="hidden" name="feedbacktext[$i][format]" value="1">'
          '<input type="hidden" name="feedbacktext[$i][itemid]" value="${500 + i}">'
          '</div></div>';
    }

    String boundary(int i) {
      final w = value('feedbackboundaries[$i]', i < stored.length ? stored[i].boundary : '');
      return '<div class="fitem row" id="fitem_id_feedbackboundaries_$i"><label class="col-form-label">Grenze</label>'
          '<div class="felement" data-fieldtype="text"><input type="text" name="feedbackboundaries[$i]" value="${attr.convert(w)}"></div></div>';
    }

    return '<script>M.cfg = {"contextid":5}; var repos = [{"id":"4","type":"upload"}];</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="quiz">'
        '<input type="hidden" name="_qf__mod_quiz_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="quiz">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '<input type="hidden" name="grade" value="10">'
        '<div class="fitem row"><label class="col-form-label">Name</label><div class="felement" data-fieldtype="text">'
        '<input type="text" name="name" value="${attr.convert(value('name', neu ? '' : name))}"></div></div>'
        '<div class="fitem row"><label class="col-form-label">Sichtbarkeit</label><div class="felement" data-fieldtype="select">'
        '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select></div></div>'
        '<input type="hidden" name="boundary_repeats" value="$slots">'
        '${[for (var i = 0; i < slots; i++) '${editor(i)}${boundary(i)}'].join()}${editor(slots)}'
        '<input type="submit" name="boundary_add_fields" value="3 weitere Felder">'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _QuizDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _read() async {
  _doppel.created = true;
  return _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
}

String _folderFrom(String answer) => RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(answer)![1]!;

Object? _boundariesIn(String folder) =>
    [for (final e in jsonDecode(File('$folder/einstellungen.json').readAsStringSync()) as List)
      if (e['schluessel'] == 'gesamtfeedback_grenzen') e['wert']].single;

String _text(String folder, int i) => File('$folder/feedbacktext[$i].html').readAsStringSync();

void _write(String folder, int i, String text) =>
    File('$folder/feedbacktext[$i].html').writeAsStringSync(text);

Future<String> _draft(Map<String, String> dateien) async {
  final arbeit = Directory(_folderFrom(await _read())).parent.path;
  _doppel.created = false;
  final folder = Directory('$arbeit/zz-test')..createSync(recursive: true);
  for (final e in dateien.entries) {
    File('${folder.path}/${e.key}').writeAsStringSync(e.value);
  }
  return 'zz-test';
}

Map<String, Object?> _createArgs(String folder, Object grenzen) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'quiz',
      'name': 'ZZ Neuer Test',
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': grenzen},
    };

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _QuizDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());
      group('overall feedback', _cases);
    });
  }
}

void _cases() {
  test('reads all ranges with boundaries and texts', () async {
    _doppel.ranges = [
      (boundary: '80%', text: '<p>ZZ sehr gut</p>'),
      (boundary: '50%', text: '<p>ZZ mittel</p>'),
      (boundary: '', text: '<p>ZZ üben</p>'),
    ];
    final folder = _folderFrom(await _read());
    expect(_boundariesIn(folder), '80% · 50%');
    expect([_text(folder, 0), _text(folder, 1), _text(folder, 2)], ['<p>ZZ sehr gut</p>', '<p>ZZ mittel</p>', '<p>ZZ üben</p>']);
    expect(File('$folder/einstellungen.json').readAsStringSync(), isNot(contains('feedbackboundaries')));
  });

  test('reads a single range as having no boundary', () async {
    expect(_boundariesIn(_folderFrom(await _read())), 'keine');
  });

  test('creates six ranges, requesting fields without saving', () async {
    final folder = await _draft({for (var i = 0; i < 6; i++) 'feedbacktext[$i].html': '<p>ZZ Stufe $i</p>'});
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _createArgs(folder, ['90%', '75%', '60%', '45%', '3']));
    expect(answer, contains('verified: true'));
    expect(_doppel.ranges.map((s) => s.boundary), ['90%', '75%', '60%', '45%', '30%', '']);
    expect(_doppel.ranges.map((s) => s.text), [for (var i = 0; i < 6; i++) '<p>ZZ Stufe $i</p>']);
    expect(_doppel.saves, 1);
    final button = _doppel.posts.where((p) => p.containsKey('boundary_add_fields')).toList();
    expect(button, hasLength(2));
    for (final p in button) {
      expect(p.keys, isNot(anyElement(anyOf('submitbutton', 'submitbutton2', 'cancel'))));
    }
  });

  test('creating: text for a range without boundary is reported before writing', () async {
    final folder = await _draft({'feedbacktext[2].html': '<p>ZZ zu viel</p>'});
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _createArgs(folder, ['50%']));
    expect(answer, contains('Stufe 3'));
    expect(_doppel.posts, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('changing: adds ranges with boundaries in points after approval', () async {
    final folder = _folderFrom(await _read());
    for (var i = 0; i < 3; i++) {
      _write(folder, i, '<p>ZZ neu $i</p>');
    }
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': [8, '4,5']},
    }, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('keine → 8 Punkte (80%) · 4.5 Punkte (45%)'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.ranges.map((s) => s.boundary), ['80%', '45%', '']);
    expect(_doppel.ranges.map((s) => s.text), ['<p>ZZ neu 0</p>', '<p>ZZ neu 1</p>', '<p>ZZ neu 2</p>']);
    expect(_doppel.saves, 1);
    expect(_stand.sperren, isEmpty);
    expect(_boundariesIn(folder), '80% · 45%');
  });

  test('changing: a new range takes an image into its own draft area', () async {
    final folder = _folderFrom(await _read());
    File('$folder/dateien/zz.png').writeAsBytesSync([1, 2, 3]);
    _write(folder, 1, '<p><img src="@@PLUGINFILE@@/zz.png" alt="ZZ" class="img-fluid"></p>');
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': ['50%']},
    }, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.uploads, [('501', 'zz.png')]);
    expect(_doppel.ranges.last.text, contains('/draftfile.php/5/user/draft/501/zz.png'));
  });

  test('changing: removes a range and clears leftovers', () async {
    _doppel.ranges = [
      (boundary: '80%', text: '<p>ZZ a</p>'),
      (boundary: '50%', text: '<p>ZZ b</p>'),
      (boundary: '', text: '<p>ZZ c</p>'),
    ];
    final folder = _folderFrom(await _read());
    _write(folder, 1, '<p>ZZ unten</p>');
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': ['60%']},
    }, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('entfällt'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.ranges.map((s) => '${s.boundary}|${s.text}'), ['60%|<p>ZZ a</p>', '|<p>ZZ unten</p>']);
    final letzte = _doppel.posts.last;
    expect(letzte['feedbackboundaries[1]'], anyOf(isNull, ['']));
    expect(letzte['feedbacktext[2][text]'], anyOf(isNull, ['']));
  });

  test('changing: removes a range with an image whose file stays in the folder', () async {
    _doppel.ranges = [
      (boundary: '80%', text: '<p>ZZ a</p>'),
      (boundary: '50%', text: '<p>ZZ b</p>'),
      (boundary: '', text: '<p><img src="${_doppel.basis}/draftfile.php/5/user/draft/502/zz.png" alt="ZZ"></p>'),
    ];
    final folder = _folderFrom(await _read());
    expect(File('$folder/dateien/zz.png').existsSync(), isTrue);
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': ['60%']},
    }, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.uploads, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('changing: edits one text without touching boundaries', () async {
    _doppel.ranges = [(boundary: '50%', text: '<p>ZZ a</p>'), (boundary: '', text: '<p>ZZ b</p>')];
    final folder = _folderFrom(await _read());
    _write(folder, 1, '<p>ZZ <a href="https://moodle.schule.example/x">weiter</a></p>');
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder}, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.posts.where((p) => p.containsKey('boundary_add_fields')), isEmpty);
    expect(_doppel.ranges.first.boundary, '50%');
  });

  for (final (boundaries, message) in [
    (['50%', '80%'], 'kleiner'),
    (['50%', '5'], 'kleiner'),
    (['100%'], 'zwischen'),
    (['0'], 'zwischen'),
    (['10'], 'zwischen'),
    (['gut'], 'Zahl'),
  ]) {
    test('invalid boundaries $boundaries are reported before writing', () async {
      final folder = _folderFrom(await _read());
      final answer = await _stand.ohneFreigabe('aendern', {
        'ordner': folder,
        'einstellungen': {'gesamtfeedback_grenzen': boundaries},
      });
      expect(answer, contains(message));
      expect(_doppel.posts, isEmpty);
      expect(_stand.sperren, isEmpty);
    });
  }

  test('changing: text beyond the boundaries is reported', () async {
    _doppel.ranges = [(boundary: '50%', text: '<p>ZZ a</p>'), (boundary: '', text: '<p>ZZ b</p>')];
    final folder = _folderFrom(await _read());
    _write(folder, 1, '<p>ZZ geändert</p>');
    final answer = await _stand.ohneFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': []},
    });
    expect(answer, contains('Stufe 2'));
    expect(_doppel.posts, isEmpty);
  });

  test('button saves after all (redirect): unclear, locked, not repeated (E37)', () async {
    final folder = _folderFrom(await _read());
    _doppel.buttonSaves = true;
    final args = {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': ['80%', '60%', '40%']},
    };
    final a = await _stand.mitFreigabe('aendern', args, ja: true);
    expect(a.antwort, allOf(contains('gespeichert'), contains('aendern_status'), isNot(contains('verified: true'))));
    expect(_doppel.posts, hasLength(1));
    expect(_stand.sperren, hasLength(1));
    expect(await _stand.ohneFreigabe('aendern', args), contains('aendern_status'));
    expect(_doppel.posts, hasLength(1));
  });

  test('button answers HTTP 500: unclear, locked, not repeated (E37)', () async {
    final folder = _folderFrom(await _read());
    _doppel.buttonFails = true;
    final args = {
      'ordner': folder,
      'einstellungen': {'gesamtfeedback_grenzen': ['80%', '60%']},
    };
    final a = await _stand.mitFreigabe('aendern', args, ja: true);
    expect(a.antwort, allOf(contains('HTTP 500'), contains('aendern_status'), isNot(contains('verified: true'))));
    expect(_stand.sperren, hasLength(1));
    expect(await _stand.ohneFreigabe('aendern', args), contains('aendern_status'));
    expect(_doppel.posts, hasLength(1));
  });

  test('creating, button saves after all: unclear, locked', () async {
    final folder = await _draft({});
    _doppel.buttonSaves = true;
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _createArgs(folder, ['80%', '60%']));
    expect(answer, allOf(contains('gespeichert'), isNot(contains('verified: true'))));
    expect(_doppel.posts, hasLength(1));
    expect(_stand.sperren, hasLength(1));
  });

  for (final button in ['submitbutton', 'submitbutton2', 'cancel']) {
    test('requesting fields refuses the save button $button', () async {
      final f = await formularHolen(_stand.zugang, '/course/modedit.php?update=$_cmid');
      await expectLater(
        requestMoreFields(_stand.zugang, f, button: button, counter: 'boundary_repeats', atLeast: 5, onUnclear: () => ''),
        throwsA(isA<MoodleFehler>()),
      );
      expect(_doppel.posts, isEmpty);
    });
  }
}
