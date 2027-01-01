import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/read_back_tampering.dart';
import 'hilfen/schreib_pruefstand.dart';

const _editPath = '/course/modedit.php';
const _cmid = 104;
const _description = '<p>Welche Frage ist noch offen?</p>';
const _creation = {
  'kurs': MoodleDoppel.kurs,
  'abschnitt_id': 1,
  'typ': 'stickynotes',
  'name': 'ZZ Offene Fragen',
  'ordner': 'entwurf',
  'einstellungen': {'limitstickynotes': '1', 'maxstickynotes': '3'},
};

// mod_stickynotes 0.7.0 mod_form.php: only configuration lives in modedit.
// Notes and votes are served by separate plugin pages and AJAX services.
class _StickyNotesDouble extends MoodleDoppel {
  _StickyNotesDouble({bool existing = false}) : super(basispfad: '/schule') {
    if (existing) aktivitaet(_cmid, 'stickynotes', 'ZZ Offene Fragen');
    seiten[_editPath] = (query) =>
        '<form class="mform" method="post" action="$basis$_editPath">'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${_hidden('modulename', 'stickynotes')}'
        '${_hidden('_qf__mod_stickynotes_mod_form', '1')}'
        '${_hidden('course', '${MoodleDoppel.kurs}')}'
        '${_hidden('add', 'stickynotes')}${_hidden('section', query['section']!)}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${_configuration()}</form>';
    modeditZusatz[_cmid] = _configuration;
    formulare[_editPath] = SeitenFormular((_, fields) {
      saved = fields.map((name, values) => MapEntry(name, values.last));
      aktivitaet(_cmid, 'stickynotes', saved['name']!, sichtbar: saved['visible'] == '1');
    }, ziel: (_) => '/mod/stickynotes/view.php?id=$_cmid');
  }

  Map<String, String> saved = {};

  String _hidden(String name, String value) => '<input type="hidden" name="$name" value="$value">';

  String _checkbox(String name, String fallback) =>
      '<div class="fitem row" id="fitem_id_$name"><label>$name</label>'
      '<div class="felement" data-fieldtype="advcheckbox">${_hidden(name, '0')}'
      '<input type="checkbox" name="$name" value="1"'
      '${(saved[name] ?? fallback) == '1' ? ' checked' : ''}></div></div>';

  String _text(String name, String fallback) =>
      '<div class="fitem row" id="fitem_id_$name"><label>$name</label>'
      '<div class="felement" data-fieldtype="text"><input type="text" name="$name" '
      'value="${const HtmlEscape().convert(saved[name] ?? fallback)}"></div></div>';

  String _select(String name, Map<String, String> options, String fallback) =>
      '<div class="fitem row" id="fitem_id_$name"><label>$name</label>'
      '<div class="felement" data-fieldtype="select"><select name="$name">'
      '${options.entries.map((e) => '<option value="${e.key}"'
          '${(saved[name] ?? fallback) == e.key ? ' selected' : ''}>${e.value}</option>').join()}'
      '</select></div></div>';

  String _configuration() =>
      '<textarea name="introeditor[text]">${const HtmlEscape().convert(saved['introeditor[text]'] ?? '')}</textarea>'
      '${_hidden('introeditor[format]', '1')}${_hidden('introeditor[itemid]', '9')}'
      '${_checkbox('limitstickynotes', '0')}${_text('maxstickynotes', '')}'
      '${_checkbox('viewauthor', '0')}${_checkbox('moveallnotes', '0')}'
      '${_checkbox('seeallnotes', '1')}${_checkbox('rotate', '1')}'
      '${_select('votes', {'0': 'Keine Bewertung', '1': '"Gefällt mir" Bewertung'}, '0')}'
      '${_checkbox('limitvotes', '0')}'
      '${_select('maxlimitvotes', {for (var i = 1; i <= 10; i++) '$i': '$i'}, '1')}'
      '${_checkbox('colors', '1')}${_checkbox('displaystickycaption', '0')}'
      '${[for (var i = 1; i <= 6; i++) '${_checkbox('color$i', '1')}${_text('color${i}_meaning', '')}'].join()}';
}

void _writeDescription(SchreibPruefstand app, String folder, String description) {
  File('${app.arbeitsordner}/$folder/introeditor.html')
    ..createSync(recursive: true)
    ..writeAsStringSync(description);
}

void main() {
  test('creates hidden Sticky Notes with Moodle defaults and verifies every written field', () async {
    await expectEveryWrittenFieldRead(
      moodle: _StickyNotesDouble.new,
      form: (_) => '$_editPath?add=stickynotes&type=&course=${MoodleDoppel.kurs}&section=1&return=0&sr=0',
      prepare: (app, _) async => _writeDescription(app, 'entwurf', _description),
      write: (app, moodle) async {
        final answer = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
        if (answer.contains('verified: true')) {
          expect(moodle.saved, containsPair('visible', '0'));
          expect(moodle.saved, containsPair('introeditor[text]', _description));
          expect(moodle.saved, containsPair('maxstickynotes', '3'));
          expect(moodle.saved, containsPair('viewauthor', '0'));
          expect(moodle.saved, containsPair('seeallnotes', '1'));
          expect(moodle.saved, containsPair('votes', '0'));
          expect(moodle.saved, containsPair('colors', '1'));
        }
        expect(moodle.lesezugriffe.where((r) => r.was.startsWith('/mod/stickynotes/')), isEmpty);
        return answer;
      },
    );
  });

  test('updates static settings at the same module and detects every read-back deviation', () async {
    await expectEveryWrittenFieldRead(
      moodle: () => _StickyNotesDouble(existing: true),
      form: (_) => '$_editPath?update=$_cmid',
      prepare: (app, _) async {
        final read = await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
        expect(read, contains('stickynotes'));
        _writeDescription(app, 'cm-$_cmid', _description);
      },
      write: (app, moodle) async {
        final result = await app.mitFreigabe('aendern', {
          'ordner': 'cm-$_cmid',
          'einstellungen': {
            'limitstickynotes': '1',
            'maxstickynotes': '3',
            'viewauthor': '1',
            'moveallnotes': '1',
            'seeallnotes': '0',
            'rotate': '0',
            'votes': '1',
            'limitvotes': '1',
            'maxlimitvotes': '3',
            'colors': '0',
            'displaystickycaption': '1',
            for (var i = 1; i <= 6; i++) 'color$i': '0',
            for (var i = 1; i <= 6; i++) 'color${i}_meaning': 'Frage $i',
          },
        }, ja: true);
        if (result.antwort.contains('verified: true')) {
          final settings = jsonDecode(File('${app.arbeitsordner}/cm-$_cmid/einstellungen.json').readAsStringSync());
          expect(settings.toString(), contains('Frage 6'));
          expect(moodle.aktivitaeten.keys, [_cmid]);
          expect(moodle.saved, containsPair('introeditor[text]', _description));
          expect(moodle.saved, containsPair('viewauthor', '1'));
          expect(moodle.saved, containsPair('votes', '1'));
          expect(result.anfrage.punkte.join('\n'), contains('Autorennamen'));
        }
        expect(moodle.lesezugriffe.where((r) => r.was.startsWith('/mod/stickynotes/')), isEmpty);
        return result.antwort;
      },
    );
  });
}
