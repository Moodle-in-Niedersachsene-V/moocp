// Learning package (SCORM, #405) through MCP against a double that behaves like
// Moodle's form (mod_scorm/mod_form.php). The package brings code that runs on
// Moodle's origin (E22/E43), and Moodle drops attempt data of parts that are
// gone from an exchanged package (scorm_parse_scorm). No page under /mod/scorm/
// is ever loaded, so no attempt or report reaches the app (A1). Names and
// contents are invented.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;
const _window = ['scrollbars', 'directories', 'location', 'menubar', 'toolbar', 'status'];

class _ScormDoppel extends MoodleDoppel {
  _ScormDoppel() {
    seiten['/course/modedit.php'] = (q) {
      final item = '${++_item}';
      drafts[item] = q.containsKey('add') ? {} : {...saved};
      return _form(item, neu: q.containsKey('add'));
    };
  }

  bool created = false;
  int visible = 0;
  int sectionVisible = 1;
  String name = 'ZZ Lernpaket';
  final values = <String, String>{
    'popup': '0', 'skipview': '0', 'hidebrowse': '0', 'hidetoc': '0', 'displayattemptstatus': '1',
    'grademethod': '1', 'maxgrade': '100', 'maxattempt': '0', 'whatgrade': '0', 'forcenewattempt': '0',
    'lastattemptlock': '0', 'forcecompleted': '0', 'auto': '0', 'autocommit': '0', 'masteryoverride': '1',
    'updatefreq': '0',
  };
  String type = 'local';
  /// Completion data exists: Moodle freezes the rules and offers to unlock them.
  bool completionLocked = false;
  Map<String, String> saved = {'ZZ-alt.zip': 'alt'};
  final drafts = <String, Map<String, String>>{};
  int _item = 90;
  /// Moodle refuses the save with this error at the package field.
  String? formError;
  final posts = <Map<String, List<String>>>[];
  final paths = <String>[];

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': sectionVisible, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created)
              {'id': _cmid, 'module': 'scorm', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
          ],
        });
    lesedienste['core_courseformat_update_course'] = (args) {
      final action = '${args['action']}';
      if (action == 'cm_show') visible = 1;
      if (action == 'cm_hide') visible = 0;
      if (action == 'section_show') sectionVisible = 1;
      if (action == 'section_hide') sectionVisible = 0;
      return jsonEncode([]);
    };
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
    if (formError case final error?) {
      r.response
        ..headers.contentType = ContentType.html
        ..write('<div class="fitem has-danger" id="fitem_id_packagefile"><label class="col-form-label">Paketdatei</label>'
            '<div class="invalid-feedback" id="id_error_packagefile">$error</div></div>');
      await r.response.close();
      return true;
    }
    schreibversuche.add('Speichern');
    created = true;
    name = f['name']!.last;
    visible = int.parse(f['visible']!.last);
    for (final k in values.keys.toList()) {
      if (f.containsKey(k)) values[k] = f[k]!.last;
    }
    saved = {...drafts[f['packagefile']!.last]!};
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
    String select(String name, Map<String, String> choices) => row(name, name, 'select', '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == values[name] ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');
    const yesNo = {'0': 'Nein', '1': 'Ja'};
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

    return '<script>var repos = [{"id":"4","type":"upload"}];M.cfg = {"contextid":5};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="scorm">'
        '<input type="hidden" name="_qf__mod_scorm_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="scorm">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '<input type="hidden" name="scormtype" value="$type">'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1"${!neu && visible == 1 ? ' selected' : ''}>Anzeigen</option><option value="0"${neu || visible == 0 ? ' selected' : ''}>Verbergen</option></select>')}'
        '${row('packagefile', 'Paketdatei', 'filemanager', '<input type="hidden" name="packagefile" value="$item">')}'
        '<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_packagefile', 'itemid': int.parse(item), 'client_id': 'c', 'list': list})});</script>'
        '${select('updatefreq', const {'0': 'Nie', '3': 'Bei jedem Öffnen'})}'
        '${select('popup', const {'0': 'Aktuelles Fenster', '1': 'Neues Fenster'})}'
        '<div class="fitem row" id="fitem_id_winoptgrp" data-groupname="winoptgrp"><label class="col-form-label">Optionen</label>'
        '<div class="felement" data-fieldtype="group">'
        '${[for (final o in _window) '<label><input type="checkbox" name="$o" value="1">$o</label>'].join()}</div></div>'
        '${select('skipview', const {'0': 'Nie', '1': 'Beim ersten Zugriff', '2': 'Immer'})}'
        '${select('hidebrowse', yesNo)}'
        '${select('hidetoc', const {'0': 'Seitlich', '3': 'Deaktiviert'})}'
        '${select('displayattemptstatus', const {'0': 'Nein', '1': 'Übersicht und Startseite'})}'
        '${select('grademethod', const {'0': 'Lernobjekte', '1': 'Höchste Bewertung', '2': 'Durchschnitt'})}'
        '${select('maxgrade', const {'100': '100', '50': '50'})}'
        '${select('maxattempt', const {'0': 'Unbegrenzt', '1': '1 Versuch'})}'
        '${select('whatgrade', const {'0': 'Höchster Versuch', '3': 'Letzter Versuch'})}'
        '${select('forcenewattempt', const {'0': 'Nein', '2': 'Immer'})}'
        '${select('lastattemptlock', yesNo)}'
        '${select('forcecompleted', yesNo)}'
        '${select('auto', yesNo)}'
        '${select('autocommit', yesNo)}'
        '${select('masteryoverride', yesNo)}'
        '${completionLocked ? '<input type="submit" name="unlockcompletion" value="Abschlussoptionen entsperren">' : ''}'
        '<textarea name="availabilityconditionsjson"></textarea>'
        '<script>Y.use("moodle-core_availability-form",function() {M.core_availability.form.init(${jsonEncode({'date': ['availability_date', true, ['<span></span>', 1700000000], '0']})});});</script>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _ScormDoppel _doppel;
late SchreibPruefstand _stand;

const _reason = 'Die Lehrkraft will genau dieses Lernpaket einbinden.';

/// Calls [tool] and answers every dialog with yes.
Future<({String answer, List<FreigabeAnfrage> asked})> _yes(String tool, Map<String, Object?> args) async {
  final asked = <FreigabeAnfrage>[];
  void listen() {
    final a = _stand.freigaben.aktuell;
    if (a == null || asked.contains(a)) return;
    asked.add(a);
    scheduleMicrotask(() => _stand.freigaben.entscheiden(true));
  }

  _stand.freigaben.addListener(listen);
  try {
    return (answer: await _stand.client.tool(tool, args), asked: asked);
  } finally {
    _stand.freigaben.removeListener(listen);
  }
}

String _source(List<String> files) {
  final dir = Directory('${_stand.arbeitsordner}/neu/bereiche/packagefile')..createSync(recursive: true);
  for (final f in files) {
    File('${dir.path}/$f').writeAsStringSync('neu');
  }
  return 'neu';
}

Map<String, Object?> _create({
  List<String> files = const ['ZZ-neu.zip'],
  String? reason = _reason,
  Map<String, Object?> settings = const {},
  bool visible = false,
}) =>
    {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'scorm',
      'name': 'ZZ Neues Paket',
      if (files.isNotEmpty) 'ordner': _source(files),
      if (settings.isNotEmpty) 'einstellungen': settings,
      if (visible) 'sichtbar': true,
      'code_ausnahme': ?reason,
    };

Future<String> _read() async {
  _doppel.created = true;
  final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
}

Future<String> _withFiles(List<String> files) async {
  final folder = await _read();
  final area = Directory('$folder/bereiche/packagefile');
  for (final f in area.listSync()) {
    f.deleteSync();
  }
  for (final f in files) {
    File('${area.path}/$f').writeAsStringSync('neu');
  }
  return folder;
}

/// Creates the activity through moocp, hidden, so it belongs to this session.
Future<void> _createdHere() async {
  final r = await _yes('aktivitaet_anlegen', _create(files: ['ZZ-alt.zip']));
  expect(r.answer, contains('verified: true'), reason: r.answer);
  _doppel.posts.clear();
  _doppel.schreibversuche.clear();
}

Future<Map<String, Object?>> _exchange({bool withReason = true}) async => {
      'ordner': await _withFiles(['ZZ-neu.zip']),
      if (withReason) 'code_ausnahme': _reason,
    };

void main() {
  setUp(() async {
    _doppel = _ScormDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() {
    expect(_doppel.paths.where((p) => p.startsWith('/mod/scorm/')), isEmpty, reason: 'weder Versuche noch Berichte');
    return _stand.stoppen();
  });

  test('Lesen: die Paketdatei liegt in bereiche/packagefile', () async {
    final folder = await _read();
    expect(File('$folder/bereiche/packagefile/ZZ-alt.zip').readAsStringSync(), 'alt');
  });

  test('Anlegen ohne code_ausnahme: abgelehnt, die Antwort nennt den Weg', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(reason: null));
    expect(answer, allOf(contains('Lernpaket'), contains('code_ausnahme')), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Anlegen mit code_ausnahme: Codewarnung, verborgen, geprüft', () async {
    final r = await _yes('aktivitaet_anlegen', _create());
    expect(r.asked.single.codewarnung!.befunde.single.zeile, contains('ZZ-neu.zip'));
    expect(r.asked.single.ab, Bestaetigungen.keine);
    expect(r.answer, allOf(contains('verified: true'), contains('verborgen'), contains('ist nicht geprüft')),
        reason: r.answer);
    expect(_doppel.saved, {'ZZ-neu.zip': 'neu'});
  });

  for (final (what, files) in [
    ('ohne Datei', <String>[]),
    ('mit zwei Dateien', ['ZZ-eins.zip', 'ZZ-zwei.zip']),
    ('mit einem Manifest statt Paket', ['imsmanifest.xml']),
  ]) {
    test('Anlegen $what: abgelehnt, keine Codewarnung', () async {
      final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(files: files));
      expect(answer, contains('genau eine .zip-Datei'), reason: answer);
      expect(_doppel.posts, isEmpty);
    });
  }

  for (final (key, value) in [('scormtype', 'external'), ('packageurl', 'https://example.org/imsmanifest.xml'), ('updatefreq', '3')]) {
    test('Anlegen mit $key: nur hochgeladene Pakete', () async {
      final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(settings: {key: value}));
      expect(answer, contains('hochgeladene'), reason: answer);
      expect(_doppel.posts, isEmpty);
    });
  }

  test('Meldet Moodle ein fehlendes imsmanifest.xml, nennt die Antwort es', () async {
    _doppel.formError = 'Die Datei imsmanifest.xml fehlt im Paket.';
    final r = await _yes('aktivitaet_anlegen', _create());
    expect(r.answer, contains('Die Datei imsmanifest.xml fehlt im Paket.'), reason: r.answer);
    expect(r.answer, isNot(contains('verified: true')));
  });

  test('Austauschen an einer fremden Aktivität: abgelehnt, neue Aktivität genannt', () async {
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, allOf(contains('Versuche'), contains('neue Aktivität')), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen an einer hier verborgen angelegten: Codewarnung und Freigabe', () async {
    await _createdHere();
    final r = await _yes('aendern', await _exchange());
    expect(r.asked.first.codewarnung, isNotNull);
    expect(r.asked.last.ab, Bestaetigungen.keine);
    expect(r.asked.last.punkte.join('\n'), contains('Versuchsdaten'));
    expect(r.answer, contains('verified: true'), reason: r.answer);
    expect(_doppel.saved, {'ZZ-neu.zip': 'neu'});
  });

  test('Austauschen ohne code_ausnahme: abgelehnt', () async {
    await _createdHere();
    final answer = await _stand.ohneFreigabe('aendern', await _exchange(withReason: false));
    expect(answer, contains('code_ausnahme'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen, wenn die Aktivität sichtbar ist: abgelehnt', () async {
    await _createdHere();
    _doppel.visible = 1;
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen, nachdem moocp sie sichtbar geschaltet hatte: abgelehnt', () async {
    await _createdHere();
    for (final show in [true, false]) {
      final r = await _yes('sichtbarkeit_setzen', {'kurs': MoodleDoppel.kurs, 'cmid': _cmid, 'sichtbar': show, 'name': 'ZZ Neues Paket'});
      expect(_doppel.visible, show ? 1 : 0, reason: r.answer);
    }
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen, nachdem aendern sie sichtbar geschaltet hatte: abgelehnt', () async {
    await _createdHere();
    for (final v in ['Anzeigen', 'Verbergen']) {
      final folder = await _read();
      final r = await _yes('aendern', {'ordner': folder, 'einstellungen': {'visible': v}});
      expect(_doppel.visible, v == 'Anzeigen' ? 1 : 0, reason: r.answer);
    }
    _doppel.posts.clear();
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen, nachdem sie sichtbar angelegt und dann verborgen wurde: abgelehnt', () async {
    final r = await _yes('aktivitaet_anlegen', _create(files: ['ZZ-alt.zip'], visible: true));
    expect(_doppel.visible, 1, reason: r.answer);
    _doppel
      ..visible = 0
      ..posts.clear();
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen, nachdem moocp ihren Abschnitt gezeigt hatte: abgelehnt', () async {
    await _createdHere();
    _doppel.sectionVisible = 0;
    final r = await _yes('sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'sichtbar': true, 'name': 'ZZ Abschnitt'});
    expect(_doppel.sectionVisible, 1, reason: r.answer);
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Austauschen mit eingefrorenen Abschlussregeln: abgelehnt', () async {
    await _createdHere();
    _doppel.completionLocked = true;
    final answer = await _stand.ohneFreigabe('aendern', await _exchange());
    expect(answer, contains('neue Aktivität'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Ein Paket von außen: kein Speichern, denn Moodle läse es neu ein', () async {
    _doppel.type = 'external';
    final folder = await _read();
    final answer = await _stand.ohneFreigabe('aendern', {'ordner': folder, 'einstellungen': {'name': 'ZZ Anders'}});
    expect(answer, contains('neu ein'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Voraussetzungen an einem Paket von außen: abgelehnt ohne Sperre', () async {
    _doppel
      ..type = 'external'
      ..created = true;
    final r = await _yes('voraussetzungen_setzen', {
      'cmid': _cmid,
      'name': 'ZZ Lernpaket',
      'kurs': MoodleDoppel.kurs,
      'operationen': [
        {
          'aktion': 'hinzufuegen',
          'bedingung': {'art': 'datum', 'richtung': 'ab', 'zeit': '2027-03-01T08:00:00+01:00'},
        },
      ],
    });
    expect(r.answer, allOf(contains('neu ein'), isNot(contains('unklar'))), reason: r.answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Nur den Namen ändern: keine Codewarnung, Paket bleibt', () async {
    final folder = await _read();
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {'name': 'ZZ Anders'}}, ja: true);
    expect(a.anfrage.codewarnung, isNull);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.saved, {'ZZ-alt.zip': 'alt'});
  });

  for (final (key, value, sentence) in [
    ('grademethod', 'Durchschnitt', 'rechnet die Bewertungen'),
    ('maxgrade', '50', 'rechnet die Bewertungen'),
    ('whatgrade', 'Letzter Versuch', 'rechnet die Bewertungen'),
    ('maxattempt', '1 Versuch', 'über der Höchstzahl'),
    ('forcenewattempt', 'Immer', 'neuen Versuch'),
    ('lastattemptlock', 'Ja', 'letzten erlaubten Versuch'),
    ('forcecompleted', 'Ja', 'abgeschlossen'),
    ('masteryoverride', 'Nein', 'Bestehensgrenze'),
    ('hidebrowse', 'Ja', 'vorab ansehen'),
    ('popup', 'Neues Fenster', ''),
  ]) {
    test('Ändern $key: die Freigabe sagt die Wirkung', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(sentence), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }
}
