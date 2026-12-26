// Database activity (E50, #658, part 1) through MCP against a double that
// behaves like Moodle's form (mod_data/mod_form.php): creating it and changing
// its settings. Fields, templates and entries are not part of the form, and no
// page under /mod/data/ is ever loaded (A1). Names and contents are invented.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moocp/moodle/formular.dart' show einstellungenLesen;

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 41;
const _dates = ['timeavailablefrom', 'timeavailableto', 'timeviewfrom', 'timeviewto'];

class _DataDouble extends MoodleDoppel {
  _DataDouble() {
    seiten['/course/modedit.php'] = (q) => _form(neu: q.containsKey('add'));
  }

  bool created = false;
  int visible = 0;
  String name = 'ZZ Datenbank';
  final values = <String, String>{
    'approval': '0',
    'manageapproved': '1',
    'comments': '0',
    'requiredentries': '2',
    'requiredentriestoview': '0',
    'maxentries': '0',
    'rssarticles': '0',
    'assessed': '0',
    'scale': '100',
  };

  /// Null is switched off.
  final dates = <String, DateTime?>{for (final k in _dates) k: null};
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
              {'id': _cmid, 'module': 'data', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    paths.add(pfad);
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    String? one(String k) => f[k]?.last;
    DateTime? date(String k) => one('$k[enabled]') == null
        ? null
        : DateTime(int.parse(one('$k[year]')!), int.parse(one('$k[month]')!), int.parse(one('$k[day]')!),
            int.parse(one('$k[hour]')!), int.parse(one('$k[minute]')!));
    final sent = {for (final k in _dates) k: date(k)};
    // validation() of mod_form.php.
    final errors = {
      for (final (from, to) in const [('timeavailablefrom', 'timeavailableto'), ('timeviewfrom', 'timeviewto')])
        if (sent[from] != null && sent[to] != null && sent[to]!.isBefore(sent[from]!))
          to: 'Das Ende liegt vor dem Beginn ($to).',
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
      final value = k == 'scale' ? one('scale[modgrade_point]') : one(k);
      if (value != null) values[k] = value;
    }
    dates.addAll(sent);
    // data_update_instance: without ratings the pass grade is gone.
    if (values.containsKey('gradepass') && values['assessed'] == '0') values['gradepass'] = '';
    r.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    await r.response.close();
    return true;
  }

  String _form({required bool neu}) {
    String row(String id, String label, String type, String inner) =>
        '<div class="fitem row" id="fitem_id_$id"><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String select(String name, String label, Map<String, String> choices, {String type = 'select'}) =>
        row(name, label, type, '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == values[name] ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');
    Map<String, String> count() => {'0': 'Keine', for (var i = 1; i <= 50; i++) '$i': '$i'};
    String yesNo(String name, String label) => select(name, label, const {'0': 'Nein', '1': 'Ja'}, type: 'selectyesno');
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

    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="data">'
        '<input type="hidden" name="_qf__mod_data_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="data">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${neu ? '' : name}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${yesNo('approval', 'Freigabe erforderlich')}${yesNo('manageapproved', 'Freigegebene bearbeiten')}'
        '${yesNo('comments', 'Kommentare erlauben')}'
        // Only shown while a value from before "completionentries" exists.
        '${!neu && values['requiredentries'] != '0' ? select('requiredentries', 'Erforderliche Einträge', count()) : ''}'
        '${select('requiredentriestoview', 'Einträge vor dem Ansehen', count())}'
        '${select('maxentries', 'Höchstzahl der Einträge', count())}'
        '${date('timeavailablefrom', 'Verfügbar ab')}${date('timeavailableto', 'Verfügbar bis')}'
        '${date('timeviewfrom', 'Nur lesen ab')}${date('timeviewto', 'Nur lesen bis')}'
        '${select('rssarticles', 'RSS-Einträge', count())}'
        '${select('assessed', 'Aggregationstyp', const {'0': 'Keine Bewertungen', '1': 'Durchschnitt'})}'
        '${row('scale', 'Skala', 'modgrade', '<input type="text" name="scale[modgrade_point]" value="${values['scale']}">')}'
        '${values.containsKey('gradepass') ? row('gradepass', 'Bestehensgrenze', 'text', '<input type="text" name="gradepass" value="${values['gradepass']}">') : ''}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _DataDouble _double;
late SchreibPruefstand _stand;

Future<String> _read() async {
  _double.created = true;
  final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
}

void main() {
  setUp(() async {
    _double = _DataDouble();
    _stand = await SchreibPruefstand.starten(_double);
  });
  tearDown(() {
    expect(_double.paths.where((p) => p.startsWith('/mod/data/') || p.contains('mod_data')), isEmpty,
        reason: 'weder Einträge noch Felder noch Vorlagen');
    return _stand.stoppen();
  });

  test('Anlegen: verborgen, mit Rückleseprobe', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'data',
      'name': 'ZZ Neue Datenbank',
    });
    expect(answer, allOf(contains('verified: true'), contains('verborgen')), reason: answer);
    expect(_double.name, 'ZZ Neue Datenbank');
    expect(_double.visible, 0);
  });

  test('a row without label is named after the completion conditions or its key', () {
    String zeile(String id) => '<div class="fitem row" id="fitem_fgroup_id_$id"><div class="felement">'
        '<input type="checkbox" name="${id}enabled" value="1"><input type="text" name="${id}count" value="1">'
        '</div></div>';
    final form = html_parser.parse('<form>${zeile('completionentries')}${zeile('zzfeld')}</form>')
        .querySelector('form')!;
    expect([for (final e in einstellungenLesen(form)) e.label], ['Abschlussbedingungen', 'zzfeld']);
  });

  test('turning ratings off: what Moodle changes along is no deviation', () async {
    _double.values.addAll({'assessed': '1', 'gradepass': '5'});
    final folder = await _read();
    final a = await _stand
        .mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {'assessed': 'Keine Bewertungen'}}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_double.values['gradepass'], '');
  });

  test('Lesen: keine Auswahl als ungeprüft', () async {
    final folder = await _read();
    expect(File('$folder/einstellungen.json').readAsStringSync(), isNot(contains('ungeprueft')));
  });

  for (final (from, to) in const [('timeavailablefrom', 'timeavailableto'), ('timeviewfrom', 'timeviewto')]) {
    test('Zeitraum $to vor $from lehnt Moodle ab', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {
        'ordner': folder,
        'einstellungen': {from: '2027-03-02 08:00', to: '2027-03-01 08:00'}
      }, ja: true);
      expect(a.antwort, contains('Das Ende liegt vor dem Beginn ($to).'), reason: a.antwort);
      expect(_double.schreibversuche, isEmpty);
      expect(_stand.sperren, isEmpty);
    });
  }

  for (final (key, value, sentence) in const [
    ('approval', 'Ja', 'noch nie freigegeben'),
    ('manageapproved', 'Nein', 'freigegebene Einträge'),
    ('comments', 'Ja', 'kommentieren'),
    ('requiredentries', '5', 'Hinweis'),
    ('requiredentriestoview', '3', 'Einträge anderer'),
    ('maxentries', '4', 'vorhandene bleiben'),
    ('timeavailablefrom', '2027-03-01 08:00', 'auch vorhandene Einträge nicht'),
    ('timeavailableto', '2027-03-01 08:00', 'auch vorhandene Einträge nicht'),
    ('timeviewfrom', '2027-03-01 08:00', 'nur ansehen'),
    ('timeviewto', '2027-03-01 08:00', 'nur ansehen'),
    ('assessed', 'Durchschnitt', 'Bewertungsübersicht'),
    ('rssarticles', '5', 'RSS'),
  ]) {
    test('Ändern $key: die Freigabe sagt die Wirkung', () async {
      final folder = await _read();
      final a = await _stand.mitFreigabe('aendern', {'ordner': folder, 'einstellungen': {key: value}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(sentence), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  test('Skala ändern: Wirkungssatz der Bewertung', () async {
    _double.values['assessed'] = '1';
    final folder = await _read();
    final a = await _stand.mitFreigabe('aendern', {
      'ordner': folder,
      'einstellungen': {'scale': {'scale[modgrade_point]': '20'}}
    }, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Bewertungsübersicht'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });
}
