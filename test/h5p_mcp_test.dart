// H5P activity (E50, #657) through MCP against a double that behaves like
// Moodle's form (mod_h5pactivity/mod_form.php): the settings and the one package
// file. No page under /mod/h5pactivity/ is ever loaded, so no attempt or report
// reaches the app (A1). Names and contents are invented.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;
const _options = ['export', 'embed', 'copyright'];

class _H5pDoppel extends MoodleDoppel {
  _H5pDoppel() {
    seiten['/course/modedit.php'] = (q) {
      // Every form gets its own draft area; an existing activity fills it
      // (data_preprocessing).
      final item = '${++_item}';
      drafts[item] = q.containsKey('add') ? {} : {...saved};
      return _form(item, neu: q.containsKey('add'));
    };
  }

  bool created = false;
  int visible = 0;
  String name = 'ZZ H5P';
  final values = {'enabletracking': '1', 'grademethod': '1', 'reviewmode': '1'};
  Set<String> options = {};
  Map<String, String> saved = {'ZZ-alt.h5p': 'alt'};
  final drafts = <String, Map<String, String>>{};
  int _item = 90;

  /// Moodle refuses the upload with this message.
  String? uploadError;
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
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created)
              {'id': _cmid, 'module': 'h5pactivity', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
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
      if (uploadError case final error?) {
        await json({'error': error});
        return true;
      }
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
    // An unticked checkbox is not sent.
    options = {for (final o in _options) if (f.containsKey('displayopt[$o]')) o};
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
        '<div class="fitem row"${id.isEmpty ? '' : ' id="fitem_id_$id"'}><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String select(String name, String label, Map<String, String> choices, String now) =>
        row(name, label, 'select', '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == now ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');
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
        '<input type="hidden" name="modulename" value="h5pactivity">'
        '<input type="hidden" name="_qf__mod_h5pactivity_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="h5pactivity">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${row('packagefile', 'Paketdatei', 'filemanager', '<input type="hidden" name="packagefile" value="$item">')}'
        '<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_packagefile', 'itemid': int.parse(item), 'client_id': 'c', 'list': list})});</script>'
        '${[for (final o in _options) row('', // Moodle gives these rows no id, so the field name is the key.
                 'Schaltfläche $o', 'checkbox', '<input type="checkbox" name="displayopt[$o]" value="1"${options.contains(o) ? ' checked' : ''}>')].join()}'
        '${select('enabletracking', 'Versuche aufzeichnen', const {'1': 'Ja', '0': 'Nein'}, values['enabletracking']!)}'
        '${select('grademethod', 'Bewertungsmethode', const {'1': 'Bester Versuch', '3': 'Letzter Versuch', '0': 'Keine Berechnung'}, values['grademethod']!)}'
        '${select('reviewmode', 'Überprüfung', const {'1': 'Nach Abschluss', '0': 'Gar nicht'}, values['reviewmode']!)}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _H5pDoppel _doppel;
late SchreibPruefstand _stand;

const _libraries = 'Bibliotheken daraus installieren';
const _notChecked = 'Ob Moodle den Inhalt abspielt, ist nicht geprüft';

/// A source folder in the working folder with [files] as the package area.
String _source(List<String> files) {
  final dir = Directory('${_stand.arbeitsordner}/neu/bereiche/packagefile')..createSync(recursive: true);
  for (final f in files) {
    File('${dir.path}/$f').writeAsStringSync('neu');
  }
  return 'neu';
}

Map<String, Object?> _create({List<String> files = const ['ZZ-neu.h5p'], bool visible = false}) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'h5pactivity',
      'name': 'ZZ Neues H5P',
      if (files.isNotEmpty) 'ordner': _source(files),
      if (visible) 'sichtbar': true,
    };

Future<String> _read() async {
  _doppel.created = true;
  final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
}

/// Replaces the package area of the read activity with [files].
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

void main() {
  setUp(() async {
    _doppel = _H5pDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() {
    expect(_doppel.paths.where((p) => p.startsWith('/mod/h5pactivity/')), isEmpty,
        reason: 'weder Versuche noch Berichte');
    return _stand.stoppen();
  });

  test('Lesen: die Paketdatei liegt in bereiche/packagefile', () async {
    final folder = await _read();
    expect(File('$folder/bereiche/packagefile/ZZ-alt.h5p').readAsStringSync(), 'alt');
  });

  test('Anlegen: verborgen, mit Rückleseprobe; das Abspielen ist nicht geprüft', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create());
    expect(answer, allOf(contains('verified: true'), contains('verborgen'), contains(_notChecked)), reason: answer);
    expect(_doppel.saved, {'ZZ-neu.h5p': 'neu'});
  });

  test('Anlegen sichtbar: die Freigabe nennt den interaktiven Inhalt und die Bibliotheken', () async {
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _create(visible: true), ja: true);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('interaktiven Inhalt'), contains(_libraries)));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  for (final (what, files) in [
    ('ohne Datei', <String>[]),
    ('mit zwei Dateien', ['ZZ-eins.h5p', 'ZZ-zwei.h5p']),
    ('mit einer anderen Datei', ['ZZ-blatt.pdf']),
  ]) {
    test('Anlegen $what: abgelehnt, nichts gesendet', () async {
      final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(files: files));
      expect(answer, contains('genau eine .h5p-Datei'), reason: answer);
      expect(_doppel.posts, isEmpty);
    });

    if (files.isEmpty) continue;
    test('Austauschen $what: abgelehnt, nichts gesendet', () async {
      final folder = await _withFiles(files);
      final answer = await _stand.ohneFreigabe('aendern', {'ordner': folder});
      expect(answer, contains('genau eine .h5p-Datei'), reason: answer);
      expect(_doppel.posts, isEmpty);
    });
  }

  test('Austauschen: Freigabe zu Versuchen und Bibliotheken, Rückleseprobe', () async {
    final folder = await _withFiles(['ZZ-neu.h5p']);
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder}, ja: true);
    expect(a.anfrage.ab, Bestaetigungen.keine, reason: 'Zwischenstände können verloren gehen');
    expect(a.anfrage.punkte.join('\n'),
        allOf(contains(_libraries), contains('Versuche und Bewertungen bleiben'), contains('Zwischenstände')));
    expect(a.antwort, allOf(contains('verified: true'), contains(_notChecked)), reason: a.antwort);
    expect(_doppel.saved, {'ZZ-neu.h5p': 'neu'});
  });

  test('Nur den Namen ändern: kein Satz zum Paket', () async {
    final folder = await _read();
    final a = await _stand.mitFreigabe(
        'aendern', {'ordner': folder, 'einstellungen': {'name': 'ZZ Anders'}}, ja: true);
    expect(a.anfrage.punkte.join('\n'), isNot(contains(_libraries)));
    expect(a.antwort, allOf(contains('verified: true'), isNot(contains(_notChecked))), reason: a.antwort);
    expect(_doppel.saved, {'ZZ-alt.h5p': 'alt'});
  });

  for (final (key, value, sentence) in [
    ('grademethod', 'Letzter Versuch', 'rechnet Moodle die Bewertungen neu'),
    ('enabletracking', 'Nein', 'gehen Ergebnisse ab jetzt verloren'),
    ('reviewmode', 'Gar nicht', 'eigene Versuche ansehen'),
    ('displayopt[export]', 'ja', 'herunterladen'),
  ]) {
    test('Ändern $key: die Freigabe sagt die Wirkung', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(sentence), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  test('Lehnt Moodle die Datei beim Hochladen ab, nennt die Antwort den Grund', () async {
    _doppel.uploadError = 'Dieser Dateityp ist nicht erlaubt.';
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create());
    expect(answer, contains('Dieser Dateityp ist nicht erlaubt.'), reason: answer);
    expect(_doppel.posts, isEmpty);
  });

  test('Meldet das Formular einen Fehler am Dateifeld, nennt die Antwort ihn', () async {
    _doppel.formError = 'Die Bibliothek H5P.Beispiel 1.0 fehlt.';
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create());
    expect(answer, contains('Die Bibliothek H5P.Beispiel 1.0 fehlt.'), reason: answer);
    expect(answer, isNot(contains('verified: true')));
  });
}
