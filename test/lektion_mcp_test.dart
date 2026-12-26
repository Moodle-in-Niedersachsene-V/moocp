// Lesson activity (E50, #389) through MCP against a double that behaves like
// Moodle's form (mod_lesson/mod_form.php): creating it and changing its
// settings. Pages and jumps are not part of the form, and no page under
// /mod/lesson/ is ever loaded (A1). Names and contents are invented.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 41;
const _password = 'Zz-Lektion-7!';

const _yesNo = [
  'progressbar', 'ongoing', 'displayleft', 'slideshow', 'feedback', 'usepassword', 'modattempts', 'review', //
  'practice', 'custom', 'retake',
];

class _LessonDouble extends MoodleDoppel {
  _LessonDouble() {
    seiten['/course/modedit.php'] = (q) {
      // Every form gets its own draft area; an existing activity fills it
      // (data_preprocessing).
      final item = '${++_item}';
      drafts[item] = q.containsKey('add') ? {} : {...media};
      return _form(item, neu: q.containsKey('add'));
    };
  }

  bool created = false;
  int visible = 0;
  String name = 'ZZ Lektion';
  final values = <String, String>{
    for (final k in _yesNo) k: '0',
    'displayleftif': '0',
    'maxanswers': '5',
    'activitylink': '0',
    'usemaxgrade': '0',
    'maxattempts': '1',
    'nextpagedefault': '0',
    'maxpages': '1',
    'minquestions': '0',
    'grade': '100',
    'gradepass': '50',
  };
  String password = '';

  /// Unix-free: null is switched off.
  final dates = <String, DateTime?>{'available': null, 'deadline': null};
  int timeLimit = 0;
  Map<String, String> media = {};
  final drafts = <String, Map<String, String>>{};
  int _item = 90;
  final posts = <Map<String, List<String>>>[];
  final paths = <String>[];

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created)
              {'id': _cmid, 'module': 'lesson', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    paths.add(pfad);
    Future<void> json(Object o) async {
      r.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(o));
      await r.response.close();
    }

    if (pfad == '/repository/draftfiles_ajax.php') {
      final f = Uri(query: await utf8.decoder.bind(r).join()).queryParameters;
      drafts[f['itemid']]!.remove(f['filename']);
      await json({});
      return true;
    }
    if (pfad == '/repository/repository_ajax.php') {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
      final m = RegExp(r'filename="([^"]+)"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--').firstMatch(body)!;
      final item = RegExp(r'name="itemid"\s+(?:[^\r\n]+\r\n)*?(\d+)').firstMatch(body)![1]!;
      drafts[item]![m[1]!] = m[2]!;
      await json({'url': '$basis/draftfile.php/5/user/draft/$item/${m[1]}'});
      return true;
    }
    if (pfad.startsWith('/draftfile.php/')) {
      final parts = pfad.split('/');
      r.response
        ..headers.contentType = ContentType.binary
        ..add(utf8.encode(drafts[parts[parts.length - 2]]![Uri.decodeComponent(parts.last)]!));
      await r.response.close();
      return true;
    }
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    posts.add(f);
    String? one(String k) => f[k]?.last;
    DateTime? date(String k) => one('$k[enabled]') == null
        ? null
        : DateTime(int.parse(one('$k[year]')!), int.parse(one('$k[month]')!), int.parse(one('$k[day]')!),
            int.parse(one('$k[hour]')!), int.parse(one('$k[minute]')!));
    // validation() of mod_form.php.
    final available = date('available'), deadline = date('deadline');
    final errors = {
      if (available != null && deadline != null && deadline.isBefore(available))
        'deadline': 'Die Abgabefrist liegt vor dem Beginn.',
      if (one('usepassword') == '1' && (one('password') ?? '').isEmpty) 'password': 'Kennwort fehlt.',
    };
    if (errors.isNotEmpty) {
      r.response
        ..headers.contentType = ContentType.html
        ..write([
          for (final e in errors.entries)
            '<div class="fitem has-danger" id="fitem_id_${e.key}"><label class="col-form-label">${e.key}</label>'
                '<div class="invalid-feedback" id="id_error_${e.key}">${e.value}</div></div>'
        ].join());
      await r.response.close();
      return true;
    }
    schreibversuche.add('Speichern');
    created = true;
    name = one('name')!;
    visible = int.parse(one('visible')!);
    for (final k in values.keys.toList()) {
      final sent = k == 'grade' ? one('grade[modgrade_point]') : one(k);
      if (sent != null) values[k] = sent;
    }
    // lesson_process_pre_save: an empty password keeps the old one.
    if ((one('password') ?? '').isNotEmpty) password = one('password')!;
    dates['available'] = available;
    dates['deadline'] = deadline;
    timeLimit = one('timelimit[enabled]') == null
        ? 0
        : int.parse(one('timelimit[number]')!) * int.parse(one('timelimit[timeunit]')!);
    media = {...drafts[one('mediafile')]!};
    r.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    await r.response.close();
    return true;
  }

  String _form(String item, {required bool neu}) {
    const attr = HtmlEscape(HtmlEscapeMode.attribute);
    String row(String id, String label, String type, String inner) =>
        '<div class="fitem row" id="fitem_id_$id"><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String select(String name, String label, Map<String, String> choices, String now, {String type = 'select'}) =>
        row(name, label, type, '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == now ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');
    Map<String, String> numbers(int max) => {for (var i = 0; i <= max; i++) '$i': '$i'};
    String yesNo(String name, String label) =>
        select(name, label, const {'0': 'Nein', '1': 'Ja'}, values[name]!, type: 'selectyesno');
    String date(String name, String label) {
      final d = dates[name];
      String part(String p, int now, int from, int to) => '<select name="$name[$p]">${[
            for (var i = from; i <= to; i++) '<option value="$i"${i == now ? ' selected' : ''}>$i</option>'
          ].join()}</select>';
      final shown = d ?? DateTime(2026, 1, 1);
      return row(name, label, 'date_time_selector',
          '${part('day', shown.day, 1, 31)}${part('month', shown.month, 1, 12)}${part('year', shown.year, 2025, 2030)}'
          '${part('hour', shown.hour, 0, 23)}${part('minute', shown.minute, 0, 59)}'
          '<label><input type="checkbox" name="$name[enabled]" value="1"${d != null ? ' checked' : ''}> Aktivieren</label>');
    }

    final list = [
      for (final e in drafts[item]!.entries)
        {
          'type': 'file',
          'filepath': '/',
          'filename': e.key,
          'size': e.value.length,
          'url': '$basis/draftfile.php/5/user/draft/$item/${e.key}',
        },
    ];
    final seconds = timeLimit;

    return '<script>var repos = [{"id":"4","type":"upload"}];M.cfg = {"contextid":5};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="lesson">'
        '<input type="hidden" name="_qf__mod_lesson_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="lesson">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${row('mediafile', 'Verlinkte Datei', 'filemanager', '<input type="hidden" name="mediafile" value="$item">')}'
        '<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_mediafile', 'itemid': int.parse(item), 'client_id': 'c', 'list': list})});</script>'
        '${yesNo('progressbar', 'Fortschrittsbalken')}${yesNo('ongoing', 'Laufende Bewertung')}'
        '${yesNo('displayleft', 'Menü anzeigen')}'
        '${select('displayleftif', 'Menü ab Bewertung', numbers(100), values['displayleftif']!)}'
        '${yesNo('slideshow', 'Diaschau')}'
        '${select('maxanswers', 'Anzahl der Antworten', numbers(20), values['maxanswers']!)}'
        '${yesNo('feedback', 'Standardfeedback')}'
        '${select('activitylink', 'Link zu Aktivität', const {'0': 'Keine', '77': 'Textseite - ZZ Weiter'}, values['activitylink']!)}'
        '${date('available', 'Verfügbar ab')}${date('deadline', 'Abgabe bis')}'
        '${row('timelimit', 'Zeitbegrenzung', 'duration', '<input type="text" name="timelimit[number]" value="${seconds ~/ 60}">'
            '<select name="timelimit[timeunit]"><option value="60" selected>Minuten</option></select>'
            '<label><input type="checkbox" name="timelimit[enabled]" value="1"${seconds > 0 ? ' checked' : ''}> Aktivieren</label>')}'
        '${yesNo('usepassword', 'Kennwortschutz')}'
        '${row('password', 'Kennwort', 'passwordunmask', '<input type="password" name="password" value="${attr.convert(password)}">')}'
        '<input type="hidden" name="dependency" value="0"><input type="hidden" name="timespent" value="0">'
        '<input type="hidden" name="completed" value="0"><input type="hidden" name="gradebetterthan" value="0">'
        '${yesNo('modattempts', 'Rückschau erlauben')}${yesNo('review', 'Frage wiederholen')}'
        '${select('maxattempts', 'Höchstzahl der Versuche', numbers(10), values['maxattempts']!)}'
        '${select('nextpagedefault', 'Nach richtiger Antwort', const {'0': 'Normal', '1': 'Ungesehene Seite'}, values['nextpagedefault']!)}'
        '${select('maxpages', 'Anzahl der Seiten', numbers(100), values['maxpages']!)}'
        '${row('grade', 'Bewertung', 'modgrade', '<input type="text" name="grade[modgrade_point]" value="${values['grade']}">')}'
        '${row('gradepass', 'Bestehensgrenze', 'text', '<input type="text" name="gradepass" value="${values['gradepass']}">')}'
        '${yesNo('practice', 'Übungslektion')}${yesNo('custom', 'Eigene Punktewertung')}${yesNo('retake', 'Wiederholen erlaubt')}'
        '${select('usemaxgrade', 'Wertung bei Wiederholung', const {'0': 'Mittelwert', '1': 'Bester Versuch'}, values['usemaxgrade']!)}'
        '${select('minquestions', 'Mindestzahl Fragen', numbers(100), values['minquestions']!)}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _LessonDouble _double;
late SchreibPruefstand _stand;

Future<String> _read() async {
  _double.created = true;
  final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
}

String _log() => [for (final art in Art.values) ..._stand.zeilen(art)].join('\n');

Map<String, String> _settings(String folder) => {
      for (final e in jsonDecode(File('$folder/einstellungen.json').readAsStringSync()) as List)
        '${e['schluessel']}': '${e['wert']}',
    };

void main() {
  setUp(() async {
    _double = _LessonDouble();
    _stand = await SchreibPruefstand.starten(_double);
  });
  tearDown(() {
    expect(_double.paths.where((p) => p.startsWith('/mod/lesson/')), isEmpty, reason: 'weder Seiten noch Berichte');
    return _stand.stoppen();
  });

  test('Anlegen: verborgen, mit Rückleseprobe', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'lesson',
      'name': 'ZZ Neue Lektion',
    });
    expect(answer, allOf(contains('verified: true'), contains('verborgen')), reason: answer);
    expect(_double.name, 'ZZ Neue Lektion');
    expect(_double.visible, 0);
  });

  test('Lesen: Kennwort als Wegwerfkennwort, keine Auswahl als ungeprüft, das Protokoll nennt es nicht', () async {
    _double
      ..password = _password
      ..media = {'ZZ-blatt.txt': 'Text'};
    final folder = await _read();
    expect(_settings(folder), containsPair('password', _password));
    expect(File('$folder/einstellungen.json').readAsStringSync(), isNot(contains('ungeprueft')));
    expect(File('$folder/bereiche/mediafile/ZZ-blatt.txt').readAsStringSync(), 'Text');
    expect(_log(), isNot(contains(_password)));
  });

  test('Kennwort einschalten und setzen: die Freigabe nennt den Zugang, das Protokoll nie das Kennwort', () async {
    final folder = await _read();
    final a = await _stand.mitFreigabe(
        'aendern', {'ordner': folder, 'einstellungen': {'usepassword': 'Ja', 'password': _password}},
        ja: true);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('wer die Lektion'), isNot(contains('nicht geprüft'))));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.password, _password);
    expect(_log(), isNot(contains(_password)));
  });

  test('Kennwortschutz ohne Kennwort: Moodle lehnt ab, nichts gespeichert', () async {
    final folder = await _read();
    final a = await _stand
        .mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {'usepassword': 'Ja'}}, ja: true);
    expect(a.antwort, allOf(contains('Kennwort fehlt.'), isNot(contains('verified: true'))), reason: a.antwort);
    expect(_double.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Verfügbarkeit: Abgabe vor dem Beginn lehnt Moodle ab', () async {
    final folder = await _read();
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'available': '2027-03-02 08:00', 'deadline': '2027-03-01 08:00'}
    }, ja: true);
    expect(a.antwort, contains('Die Abgabefrist liegt vor dem Beginn.'), reason: a.antwort);
    expect(_double.schreibversuche, isEmpty);
  });

  for (final (key, Object value, sentence) in [
    ('practice', 'Ja', 'Bewertungsübersicht'),
    ('grade', {'grade[modgrade_point]': '20'}, 'Höchstpunktzahl'),
    ('retake', 'Ja', 'mehr als einmal'),
    ('usemaxgrade', 'Bester Versuch', 'rechnet die Bewertungen'),
    ('custom', 'Ja', 'Punkte'),
    ('minquestions', '3', 'Punkte'),
    ('ongoing', 'Ja', 'während der Lektion'),
    ('maxattempts', '3', 'eine Frage beantworten'),
    ('review', 'Ja', 'eine Frage beantworten'),
    ('modattempts', 'Ja', 'neue Antworten zählen nicht'),
    ('nextpagedefault', 'Ungesehene Seite', 'welche Seiten'),
    ('maxpages', '5', 'welche Seiten'),
    ('displayleft', 'Ja', 'zwischen den Seiten'),
    ('displayleftif', '50', 'zwischen den Seiten'),
    ('feedback', 'Ja', 'Rückmeldung'),
    ('timelimit', {'timelimit[number]': '20', 'Aktivieren': 'ja'}, 'wann und wie lange'),
    ('available', '2027-03-01 08:00', 'wann und wie lange'),
    ('deadline', '2027-03-01 08:00', 'wann und wie lange'),
  ]) {
    test('Ändern $key: die Freigabe sagt die Wirkung', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(sentence), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  for (final (key, value) in [
    ('progressbar', 'Ja'),
    ('slideshow', 'Ja'),
    ('maxanswers', '8'),
    ('activitylink', 'Textseite - ZZ Weiter'),
  ]) {
    test('Ändern $key: ohne Wirkungssatz', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), isNot(contains('Wirkung')));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  test('changing the pass grade: the approval says who counts as passed', () async {
    final folder = await _read();
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {'gradepass': '60'}}, ja: true);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('bestanden'), isNot(contains('nicht geprüft'))));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.values['gradepass'], '60');
  });

  test('replacing the linked file', () async {
    _double.media = {'ZZ-alt.txt': 'alt'};
    final folder = await _read();
    File('$folder/bereiche/mediafile/ZZ-alt.txt').deleteSync();
    File('$folder/bereiche/mediafile/ZZ-neu.txt').writeAsStringSync('neu');
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.media, {'ZZ-neu.txt': 'neu'});
  });

  test('Verlinkte Datei einlegen', () async {
    final folder = await _read();
    Directory('$folder/bereiche/mediafile').createSync(recursive: true);
    File('$folder/bereiche/mediafile/ZZ-neu.txt').writeAsStringSync('neu');
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.media, {'ZZ-neu.txt': 'neu'});
  });

  test('Verlinkte Datei mit Code: abgelehnt, nichts gesendet (E22)', () async {
    final folder = await _read();
    Directory('$folder/bereiche/mediafile').createSync(recursive: true);
    File('$folder/bereiche/mediafile/ZZ-code.html').writeAsStringSync('<script>alert(1)</script>');
    final answer = await _stand.ohneFreigabe('aendern', {'ordner': folder});
    expect(answer, contains('Code'), reason: answer);
    expect(_double.posts, isEmpty, reason: answer);
  });
}
