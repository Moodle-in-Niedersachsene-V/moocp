// Workshop activity (E50, #659) through MCP against a double that behaves like
// Moodle's form (mod_workshop/mod_form.php): creating it and changing settings,
// instructions and dates. The phase and the assessment form are not part of it,
// and no page under /mod/workshop/ is ever loaded (A1). Names are invented.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 41;
const _editors = ['introeditor', 'instructauthorseditor', 'instructreviewerseditor', 'conclusioneditor'];
/// One draft area per editor of a form: its number.
String _draft(int form, String editor) => '$form${_editors.indexOf(editor)}';
const _dates = ['submissionstart', 'submissionend', 'assessmentstart', 'assessmentend'];

/// Plain checkboxes (no hidden 0): unticked, the browser sends nothing.
const _checkboxes = ['latesubmissions', 'useselfassessment', 'useexamples', 'phaseswitchassessment'];
const _types = {
  'submissiontypetextavailable': 'Online-Texteingabe verfügbar',
  'submissiontypetextrequired': 'Online-Texteingabe Erforderlich',
  'submissiontypefileavailable': 'Dateianhang verfügbar',
  'submissiontypefilerequired': 'Dateianhang Erforderlich',
};

class _WorkshopDouble extends MoodleDoppel {
  _WorkshopDouble() {
    seiten['/course/modedit.php'] = (q) {
      final item = '${++_item}';
      // data_preprocessing: a draft area per editor, filled with its files.
      for (final e in _editors) {
        drafts[_draft(int.parse(item), e)] = {...?files[e]};
      }
      return _form(item, neu: q.containsKey('add'));
    };
  }

  bool created = false;
  int visible = 0;
  String name = 'ZZ Workshop';
  final values = <String, String>{
    'strategy': 'accumulative',
    'grade': '80',
    'gradinggrade': '20',
    'gradecategory': '1',
    'gradinggradecategory': '1',
    'submissiongradepass': '0,00',
    'gradinggradepass': '0,00',
    'gradedecimals': '0',
    'submissiontypetextavailable': '1',
    'submissiontypetextrequired': '0',
    'submissiontypefileavailable': '1',
    'submissiontypefilerequired': '0',
    'nattachments': '3',
    'submissionfiletypes': '',
    'maxbytes': '1048576',
    'overallfeedbackmode': '1',
    'overallfeedbackfiles': '2',
    'overallfeedbackfiletypes': '',
    'overallfeedbackmaxbytes': '0',
    'examplesmode': '0',
    for (final k in _checkboxes) k: '0',
  };
  final texts = <String, String>{for (final e in _editors) e: ''};
  final dates = <String, DateTime?>{for (final d in _dates) d: null};
  final files = <String, Map<String, String>>{};
  final drafts = <String, Map<String, String>>{};
  int _item = 90;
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
              {'id': _cmid, 'module': 'workshop', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    paths.add(pfad);
    if (pfad == '/repository/draftfiles_ajax.php') {
      await utf8.decoder.bind(r).join();
      r.response
        ..headers.contentType = ContentType.json
        ..write('{}');
      await r.response.close();
      return true;
    }
    if (pfad == '/repository/repository_ajax.php') {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
      final m = RegExp(r'filename="([^"]+)"').firstMatch(body)!;
      final item = RegExp(r'name="itemid"\s+(?:[^\r\n]+\r\n)*?(\d+)').firstMatch(body)![1]!;
      final content = RegExp(r'filename="[^"]+"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--').firstMatch(body)!;
      drafts[item]![m[1]!] = content[1]!;
      r.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/$item/${m[1]}'}));
      await r.response.close();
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
    String? one(String k) => f[k]?.last;
    DateTime? date(String k) => one('$k[enabled]') == null
        ? null
        : DateTime(int.parse(one('$k[year]')!), int.parse(one('$k[month]')!), int.parse(one('$k[day]')!),
            int.parse(one('$k[hour]')!), int.parse(one('$k[minute]')!));
    // validation() of mod_form.php.
    final d = {for (final k in _dates) k: date(k)};
    bool notAfter(String a, String b) => d[a] != null && d[b] != null && !d[b]!.isAfter(d[a]!);
    final errors = {
      if (notAfter('submissionstart', 'submissionend')) 'submissionend': 'Das Abgabeende liegt vor dem Beginn.',
      if (notAfter('assessmentstart', 'assessmentend'))
        'assessmentend': 'Das Beurteilungsende liegt vor dem Beginn.',
      if (d['submissionend'] != null &&
          d['assessmentstart'] != null &&
          d['assessmentstart']!.isBefore(d['submissionend']!))
        'submissionend': 'Die Phasen überschneiden sich.',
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
      if (_checkboxes.contains(k)) {
        values[k] = one(k) == null ? '0' : '1';
      } else if (one(k) != null) {
        values[k] = one(k)!;
      }
    }
    for (final e in _editors) {
      texts[e] = (one('$e[text]') ?? '').replaceAll(RegExp('$basis/draftfile.php/5/user/draft/\\d+/'), '@@PLUGINFILE@@/');
      files[e] = {...?drafts[one('$e[itemid]')]};
    }
    dates.addAll(d);
    r.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    await r.response.close();
    return true;
  }

  String _form(String item, {required bool neu}) {
    const attr = HtmlEscape(HtmlEscapeMode.attribute);
    String row(String id, String label, String type, String inner, {bool group = false}) =>
        '<div class="fitem row" id="fitem_${group ? 'fgroup_' : ''}id_$id"${group ? ' data-groupname="$id"' : ''}>'
        '<label class="col-form-label">$label</label><div class="felement" data-fieldtype="$type">$inner</div></div>';
    String tag(String name, Map<String, String> choices) => '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == values[name] ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>';
    String select(String name, String label, Map<String, String> choices) =>
        row(name, label, 'select', tag(name, choices));
    Map<String, String> numbers(int max) => {for (var i = 0; i <= max; i++) '$i': '$i'};
    const sizes = {'0': 'Kursgrenze', '1048576': '1 MB', '512000': '500 KB', '2097152': '2 MB'};
    String checkbox(String name, String label) => row(name, label, 'checkbox',
        '<label><input type="checkbox" name="$name" value="1"${values[name] == '1' ? ' checked' : ''}> $label</label>');
    String text(String name, String label, String type) =>
        row(name, label, type, '<input type="text" name="$name" value="${attr.convert(values[name]!)}">');
    String editor(String name, String label) => row(
        name,
        label,
        'editor',
        '<textarea name="$name[text]">${attr.convert(neu ? '' : texts[name]!.replaceAll('@@PLUGINFILE@@/', '$basis/draftfile.php/5/user/draft/${_draft(int.parse(item), name)}/'))}</textarea>'
            '<input type="hidden" name="$name[format]" value="1">'
            '<input type="hidden" name="$name[itemid]" value="${_draft(int.parse(item), name)}">');
    String grades(String group, String label, String grade, String category) => row(group, label, 'group',
        '${tag(grade, numbers(100))}${tag(category, const {'1': 'Ohne Kategorie', '2': 'ZZ Kategorie'})}',
        group: true);
    String date(String name, String label) {
      final d = dates[name];
      final shown = d ?? DateTime(2026, 1, 1);
      String part(String p, int now, int from, int to) => '<select name="$name[$p]">${[
            for (var i = from; i <= to; i++) '<option value="$i"${i == now ? ' selected' : ''}>$i</option>'
          ].join()}</select>';
      return row(name, label, 'date_time_selector',
          '${part('day', shown.day, 1, 31)}${part('month', shown.month, 1, 12)}${part('year', shown.year, 2025, 2030)}'
          '${part('hour', shown.hour, 0, 23)}${part('minute', shown.minute, 0, 59)}'
          '<label><input type="checkbox" name="$name[enabled]" value="1"${d != null ? ' checked' : ''}> Aktivieren</label>');
    }

    return '<script>var repos = [{"id":"4","type":"upload"}];M.cfg = {"contextid":5};</script>'
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="workshop">'
        '<input type="hidden" name="_qf__mod_workshop_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="workshop">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${editor('introeditor', 'Beschreibung')}'
        '${select('strategy', 'Bewertungsstrategie', const {'accumulative': 'Akkumulative Bewertung', 'rubric': 'Rubrik'})}'
        '${grades('submissiongradegroup', 'Bewertung für die Einreichung', 'grade', 'gradecategory')}'
        '${text('submissiongradepass', 'Bestehensgrenze Einreichung', 'float')}'
        '${grades('gradinggradegroup', 'Bewertung für die Beurteilung', 'gradinggrade', 'gradinggradecategory')}'
        '${text('gradinggradepass', 'Bestehensgrenze Beurteilung', 'float')}'
        '${select('gradedecimals', 'Dezimalstellen', numbers(5))}'
        '${editor('instructauthorseditor', 'Anweisungen für die Einreichung')}'
        '${row('submissiontypes', 'Einreichungsarten', 'group', [
          for (final t in _types.entries)
            '<input type="hidden" name="${t.key}" value="0"><label><input type="checkbox" name="${t.key}" value="1"'
                '${values[t.key] == '1' ? ' checked' : ''}> ${t.value}</label>'
        ].join(), group: true)}'
        '${select('nattachments', 'Höchstzahl der Anhänge', numbers(7))}'
        '${text('submissionfiletypes', 'Erlaubte Dateitypen', 'filetypes')}'
        '${select('maxbytes', 'Höchstgröße je Anhang', sizes)}'
        '${checkbox('latesubmissions', 'Verspätete Einreichungen')}'
        '${editor('instructreviewerseditor', 'Anweisungen zur Beurteilung')}'
        '${checkbox('useselfassessment', 'Selbstbeurteilung')}'
        '${select('overallfeedbackmode', 'Gesamtrückmeldung', const {'0': 'Aus', '1': 'Optional', '2': 'Pflicht'})}'
        '${select('overallfeedbackfiles', 'Anhänge der Rückmeldung', numbers(7))}'
        '${text('overallfeedbackfiletypes', 'Dateitypen der Rückmeldung', 'filetypes')}'
        '${select('overallfeedbackmaxbytes', 'Höchstgröße der Rückmeldung', sizes)}'
        '${editor('conclusioneditor', 'Abschluss')}'
        '${checkbox('useexamples', 'Beispiele verwenden')}'
        '${select('examplesmode', 'Beispielmodus', const {'0': 'Freiwillig', '1': 'Vor der Einreichung', '2': 'Vor der Beurteilung'})}'
        '${date('submissionstart', 'Einreichungen ab')}${date('submissionend', 'Einreichungen bis')}'
        '${checkbox('phaseswitchassessment', 'Nach dem Ende zur Beurteilung wechseln')}'
        '${date('assessmentstart', 'Beurteilungen ab')}${date('assessmentend', 'Beurteilungen bis')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _WorkshopDouble _double;
late SchreibPruefstand _stand;

Future<String> _read() async {
  _double.created = true;
  final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
}

void main() {
  setUp(() async {
    _double = _WorkshopDouble();
    _stand = await SchreibPruefstand.starten(_double);
  });
  tearDown(() {
    expect(_double.paths.where((p) => p.startsWith('/mod/workshop/')), isEmpty,
        reason: 'weder Einreichungen noch Beurteilungen');
    return _stand.stoppen();
  });

  test('Anlegen: verborgen, mit Anweisungen samt Bild und Rückleseprobe', () async {
    final folder = Directory('${_stand.arbeitsordner}/neu')..createSync(recursive: true);
    Directory('${folder.path}/dateien').createSync();
    File('${folder.path}/dateien/ZZ-bild.png').writeAsBytesSync([1, 2, 3]);
    File('${folder.path}/instructauthorseditor.html')
        .writeAsStringSync('<p>Reiche einen Plan ein.</p><p><img src="@@PLUGINFILE@@/ZZ-bild.png" alt="Plan" class="img-fluid"></p>');
    File('${folder.path}/instructreviewerseditor.html').writeAsStringSync('<p>Lies den Plan.</p>');
    File('${folder.path}/conclusioneditor.html').writeAsStringSync('<p>Danke.</p>');
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'workshop',
      'name': 'ZZ Neuer Workshop',
      'ordner': folder.path,
      'einstellungen': {'submissionstart': '2027-03-01 08:00', 'submissionend': '2027-03-08 08:00'},
    });
    expect(answer, allOf(contains('verified: true'), contains('verborgen')), reason: answer);
    expect(_double.visible, 0);
    expect(_double.texts['instructauthorseditor'], contains('ZZ-bild.png'));
    expect(_double.texts['instructreviewerseditor'], '<p>Lies den Plan.</p>');
    expect(_double.texts['conclusioneditor'], '<p>Danke.</p>');
    expect(_double.dates['submissionend'], DateTime(2027, 3, 8, 8));
  });

  test('Lesen und Ändern der Anweisungen', () async {
    _double.texts['instructauthorseditor'] = '<p>Alt</p>';
    final folder = await _read();
    expect(File('$folder/instructauthorseditor.html').readAsStringSync(), '<p>Alt</p>');
    final settings = File('$folder/einstellungen.json').readAsStringSync();
    expect(settings, isNot(contains('ungeprueft')), reason: settings);
    File('$folder/instructauthorseditor.html').writeAsStringSync('<p>Neu</p>');
    final a = await _stand.mitFreigabe('aendern', {'ordner': folder}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.texts['instructauthorseditor'], '<p>Neu</p>');
  });

  for (final (settings, message) in [
    ({'submissionstart': '2027-03-02 08:00', 'submissionend': '2027-03-01 08:00'}, 'vor dem Beginn'),
    ({'assessmentstart': '2027-03-02 08:00', 'assessmentend': '2027-03-01 08:00'}, 'vor dem Beginn'),
    ({'submissionend': '2027-03-05 08:00', 'assessmentstart': '2027-03-01 08:00'}, 'überschneiden'),
  ]) {
    test('Zeiträume ${settings.keys.join(', ')}: Moodle lehnt ab', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': settings}, ja: true);
      expect(a.antwort, allOf(contains(message), isNot(contains('verified: true'))), reason: a.antwort);
      expect(_double.schreibversuche, isEmpty);
      expect(_stand.sperren, isEmpty);
    });
  }

  for (final (key, Object value, sentence) in [
    ('strategy', 'Rubrik', 'Beurteilungsbogen'),
    ('submissiongradegroup', {'grade': '40'}, 'Schließen'),
    ('gradinggradegroup', {'gradinggrade': '10'}, 'Schließen'),
    ('submissiongradepass', '5', 'bestanden'),
    ('gradinggradepass', '5', 'bestanden'),
    ('submissiontypes', {'Dateianhang verfügbar': 'nein'}, 'einreichen können'),
    ('submissiontypes', {'Online-Texteingabe Erforderlich': 'ja'}, 'einreichen können'),
    ('nattachments', '5', 'anhängen'),
    ('submissionfiletypes', '.pdf', 'anhängen'),
    ('maxbytes', '2 MB', 'anhängen'),
    ('latesubmissions', 'ja', 'nach dem Ende'),
    ('useselfassessment', 'ja', 'eigene Einreichung'),
    ('overallfeedbackmode', 'Pflicht', 'Gesamtrückmeldung'),
    ('overallfeedbackfiles', '3', 'Gesamtrückmeldung'),
    ('overallfeedbackfiles', '0', 'Gesamtrückmeldung'),
    ('useexamples', 'ja', 'Beispiele'),
    ('examplesmode', 'Vor der Beurteilung', 'Beispiele'),
    ('submissionstart', '2027-03-01 08:00', 'wann eingereicht'),
    ('submissionend', '2027-03-01 08:00', 'schaltet Moodle'),
    ('assessmentend', '2027-03-01 08:00', 'wann eingereicht'),
    ('phaseswitchassessment', 'ja', 'schaltet Moodle'),
  ]) {
    test('Ändern $key $value: die Freigabe sagt die Wirkung', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(sentence), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  // A learner who saves again afterwards loses what the form no longer allows
  // (edit_submission, file_save_draft_area_files). Saving the settings deletes
  // nothing, so the app warns and does not refuse (E50).
  for (final (key, Object value) in [
    ('submissiontypes', {'Online-Texteingabe verfügbar': 'nein'}),
    ('nattachments', '2'),
    ('maxbytes', '500 KB'),
    ('overallfeedbackfiles', '1'),
    ('overallfeedbackmaxbytes', '1 MB'),
  ]) {
    test('Ändern $key $value: die Freigabe warnt vor dem Verlust', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), allOf(contains('erneut'), contains('verloren')));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  test('Anlegen mit weniger Anhängen und ohne Online-Text geht', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'workshop',
      'name': 'ZZ Neuer Workshop',
      'einstellungen': {'nattachments': '1', 'submissiontypes': {'Online-Texteingabe verfügbar': 'nein'}},
    });
    expect(answer, contains('verified: true'), reason: answer);
    expect(_double.values['nattachments'], '1');
    expect(_double.values['submissiontypetextavailable'], '0');
  });
}
