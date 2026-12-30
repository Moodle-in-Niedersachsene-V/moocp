import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/read_back_tampering.dart';
import 'hilfen/schreib_pruefstand.dart';

const _editPath = '/course/modedit.php';
const _fileField = 'initialfile_filemanager';
const _templateName = 'ZZ Vorlage.txt';
const _templateText = 'ZZ Mustertext';
const _cmid = 104;
const _creation = {
  'kurs': MoodleDoppel.kurs,
  'abschnitt_id': 1,
  'typ': 'collabora',
  'name': 'ZZ Gemeinsames Dokument',
  'ordner': 'entwurf',
};

class _CollaboraDouble extends MoodleDoppel {
  _CollaboraDouble() : super(basispfad: '/schule') {
    modeditKontext[_cmid] = '71';
    seiten[_editPath] = (query) =>
        '<script>var repos = [{"id":"16","type":"upload"}];M.cfg = {"contextid":5};</script>'
        '<form class="mform" method="post" action="$basis$_editPath">'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden('modulename', 'collabora')}'
        '${_hidden('_qf__mod_collabora_mod_form', '1')}${_hidden('course', '${MoodleDoppel.kurs}')}'
        '${_hidden('add', 'collabora')}${_hidden('section', query['section']!)}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '<select name="format"><optgroup label="Datei"><option value="wordprocessor" selected>Textdokument</option>'
        '<option value="upload">Hochladen</option></optgroup></select>'
        '${_hidden(_fileField, '91')}'
        '<script>M.form_filemanager.init(Y, {"target":"id_$_fileField","itemid":91,'
        '"accepted_types":[".txt",".odt"],"list":[]});</script>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
    modeditZusatz[_cmid] = () =>
        '${_select('groupmode', 'Gruppenmodus', {'0': 'Keine Gruppen', '1': 'Getrennte Gruppen'}, groupMode)}'
        '${_select('groupingid', 'Gruppierung', {'0': 'Keine'}, '0')}'
        '<div id="fitem_id_initialfile">'
        '${templateName == null ? 'Datei fehlt' : '<a href="$basis/pluginfile.php/71/mod_collabora/initial/0/'
            '${Uri.encodeComponent(templateName!)}?forcedownload=1">Vorlage</a>'}</div>';
    formulare[_editPath] = SeitenFormular((_, fields) {
      saveCount++;
      if (fields['update']?.last == '$_cmid') {
        expect(fields.keys, isNot(contains(anyOf('format', _fileField))));
        groupMode = fields['groupmode']!.last;
        return;
      }
      aktivitaet(_cmid, 'collabora', fields['name']!.last, sichtbar: fields['visible']!.last != '0');
      if (fields['format']?.last == 'upload' && fields[_fileField]?.last == '91') {
        templateName = uploadedName;
        templateText = uploadedText;
      }
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  String? uploadedName;
  String? uploadedText;
  String? templateName;
  String? templateText;
  String groupMode = '0';
  int saveCount = 0;
  final paths = <String>[];

  String _hidden(String name, String value) => '<input type="hidden" name="$name" value="$value">';

  String _select(String name, String label, Map<String, String> options, String value) =>
      '<div class="fitem row" id="fitem_id_$name"><label class="col-form-label">$label</label>'
      '<div class="felement" data-fieldtype="select"><select name="$name">'
      '${options.entries.map((entry) => '<option value="${entry.key}"'
          '${entry.key == value ? ' selected' : ''}>${entry.value}</option>').join()}'
      '</select></div></div>';

  @override
  Future<bool> sonderAnfrage(HttpRequest request, String path, Map<String, String> query) async {
    paths.add(path);
    if (path == '/repository/repository_ajax.php') {
      final body = await utf8.decoder.bind(request).join();
      expect(body, contains('name="repo_id"\r\n\r\n16'));
      expect(body, contains('name="itemid"\r\n\r\n91'));
      final file = RegExp(r'filename="([^"]+)"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--')
          .firstMatch(body)!;
      uploadedName = file[1];
      uploadedText = file[2];
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/91/${Uri.encodeComponent(uploadedName!)}'}));
      await request.response.close();
      return true;
    }
    if (path.startsWith('/pluginfile.php/71/mod_collabora/initial/0/')) {
      request.response
        ..headers.contentType = ContentType.binary
        ..write(templateText);
      await request.response.close();
      return true;
    }
    return false;
  }
}

void _writeTemplate(SchreibPruefstand app, [String name = _templateName]) {
  File('${app.arbeitsordner}/entwurf/bereiche/$_fileField/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(_templateText);
}

void main() {
  test('creating a hidden Collabora activity verifies the uploaded template by name and bytes', () async {
    await expectEveryWrittenFieldRead<_CollaboraDouble>(
      moodle: _CollaboraDouble.new,
      form: (_) => '$_editPath?add=collabora&type=&course=${MoodleDoppel.kurs}&section=1&return=0&sr=0',
      prepare: (app, _) async => _writeTemplate(app),
      exceptions: {'submitbutton2': 'Moodle uses the save button to choose the redirect; it does not store it.'},
      stored: {
        'missing template': (moodle) => moodle.templateName = null,
        'changed template name': (moodle) => moodle.templateName = 'ZZ Andere.txt',
        'changed template bytes': (moodle) => moodle.templateText = 'ZZ Abweichung',
      },
      write: (app, moodle) async {
        final answer = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
        expect(moodle.saveCount, 1, reason: answer);
        expect(moodle.paths.where((path) => path.startsWith('/mod/collabora/')), isEmpty);
        if (answer.contains('verified: true')) {
          expect(moodle.templateName, _templateName);
          expect(moodle.templateText, _templateText);
          expect(moodle.aktivitaeten[_cmid]?.sichtbar, isFalse);
        }
        return answer;
      },
    );
  });

  test('approval identifies the template before uploading', () async {
    final moodle = _CollaboraDouble();
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.alle);
    addTearDown(app.stoppen);
    _writeTemplate(app);

    final result = await app.mitFreigabe('aktivitaet_anlegen', _creation, ja: false);

    expect(result.anfrage.punkte, contains('Vorlagendatei: $_templateName'));
    expect(moodle.uploadedName, isNull);
    expect(moodle.saveCount, 0);
  });

  test('refuses missing, unsupported and multiple templates before any upload', () async {
    final moodle = _CollaboraDouble();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);
    final missing = await app.ohneFreigabe('aktivitaet_anlegen', {..._creation}..remove('ordner'));
    expect(missing, contains('genau eine Vorlagendatei'));

    _writeTemplate(app, 'ZZ Vorlage.pdf');
    final unsupported = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
    expect(unsupported, contains('erlaubt den Dateityp'));

    _writeTemplate(app);
    final multiple = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
    expect(multiple, contains('genau eine Vorlagendatei'));
    expect(moodle.uploadedName, isNull);
    expect(moodle.saveCount, 0);
  });

  test('refuses a template that resolves outside the working folder', () async {
    final outside = Directory.systemTemp.createTempSync('zz-collabora-');
    addTearDown(() => outside.deleteSync(recursive: true));
    final file = File('${outside.path}/$_templateName')..writeAsStringSync(_templateText);
    final moodle = _CollaboraDouble();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);
    final area = Directory('${app.arbeitsordner}/entwurf/bereiche/$_fileField')..createSync(recursive: true);
    Link('${area.path}/$_templateName').createSync(file.path);

    final result = await app.ohneFreigabe('aktivitaet_anlegen', _creation);

    expect(result, contains('muss im Arbeitsordner liegen'));
    expect(moodle.uploadedName, isNull);
    expect(moodle.saveCount, 0);
  }, skip: Platform.isWindows ? 'Creating symbolic links on Windows needs extra privileges.' : false);

  test('changing the group mode of an existing document sends no template or format', () async {
    final moodle = _CollaboraDouble()
      ..aktivitaet(_cmid, 'collabora', 'ZZ Vorhandenes Dokument', sichtbar: false)
      ..templateName = _templateName
      ..templateText = _templateText;
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);

    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    final result = await app.mitFreigabe('aendern', {
      'ordner': 'cm-$_cmid',
      'einstellungen': {'groupmode': '1'},
    }, ja: true);

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect(moodle.groupMode, '1');
    expect(moodle.templateName, _templateName);
    expect(moodle.templateText, _templateText);
    expect(moodle.uploadedName, isNull);
    expect(moodle.paths.where((path) => path.startsWith('/mod/collabora/') || path.startsWith('/pluginfile.php/')), isEmpty);
  });
}
