import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 105;
const _edit = '/course/modedit.php';
const _view = '/mod/hotquestion/view.php';

String _select(String key, String selected) =>
    '<div class="row fitem" id="fitem_id_$key"><label class="col-form-label">$key</label>'
    '<div class="felement" data-fieldtype="select"><select name="$key">'
    '<option value="0"${selected == '0' ? ' selected' : ''}>Nein</option>'
    '<option value="1"${selected == '1' ? ' selected' : ''}>Ja</option>'
    '</select></div></div>';

void main() {
  test('configures Hot Question at the same course module without reading contributions', () async {
    final moodle = MoodleDoppel();
    const name = 'ZZ Offene Fragen';
    const initialPrompt = '<p>Welche Frage ist noch offen?</p>';
    const editedPrompt = '<p>Welche Frage klären wir zuerst?</p>';
    var intro = '';
    var anonymous = '1';
    var hideAuthor = '1';
    var afterClosing = '1';
    String configuration() =>
        '<textarea name="introeditor[text]">$intro</textarea>'
        '<input type="hidden" name="introeditor[format]" value="1">'
        '<input type="hidden" name="introeditor[itemid]" value="91">'
        '<input type="hidden" name="submitdirections" value="Frage eingeben">'
        '${_select('anonymouspost', anonymous)}'
        '${_select('authorhide', hideAuthor)}'
        '${_select('viewaftertimeclose', afterClosing)}';
    moodle.seiten[_edit] = (query) =>
        '<form class="mform" method="post" action="${moodle.basis}$_edit">'
        '${{
          'sesskey': MoodleDoppel.sesskey,
          'modulename': 'hotquestion',
          '_qf__mod_hotquestion_mod_form': '1',
          'course': '${MoodleDoppel.kurs}',
          'add': 'hotquestion',
          'section': query['section']!,
        }.entries.map((field) => '<input type="hidden" name="${field.key}" value="${field.value}">').join()}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${configuration()}</form>';
    moodle.modeditZusatz[_cmid] = configuration;
    moodle.formulare[_edit] = SeitenFormular((_, fields) {
      expect(fields['submitdirections'], ['Frage eingeben']);
      intro = fields['introeditor[text]']!.single;
      anonymous = fields['anonymouspost']!.single;
      hideAuthor = fields['authorhide']!.single;
      afterClosing = fields['viewaftertimeclose']!.single;
      if (fields.containsKey('add')) {
        moodle.aktivitaet(_cmid, 'hotquestion', fields['name']!.single,
            sichtbar: fields['visible']!.single == '1');
      } else {
        expect(fields['update'], ['$_cmid']);
      }
    }, ziel: (_) => '$_view?id=$_cmid');
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);

    final draft = Directory('${app.arbeitsordner}/offene-fragen')..createSync(recursive: true);
    File('${draft.path}/introeditor.html').writeAsStringSync(initialPrompt);
    final created = await app.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'hotquestion',
      'name': name,
      'ordner': 'offene-fragen',
    });
    expect(created, contains('verified: true'), reason: created);
    expect(moodle.aktivitaeten[_cmid]?.sichtbar, isFalse);
    expect(intro, initialPrompt);
    expect([anonymous, hideAuthor, afterClosing], ['0', '0', '0']);

    File('${app.arbeitsordner}/cm-$_cmid/introeditor.html').writeAsStringSync(editedPrompt);
    final edited = await app.ohneFreigabe('aendern', {
      'ordner': 'cm-$_cmid',
      'einstellungen': {'anonymouspost': '1', 'authorhide': '1'},
    });
    expect(edited, contains('verified: true'), reason: edited);
    expect(intro, editedPrompt);
    expect([anonymous, hideAuthor], ['1', '1']);
    expect(moodle.aktivitaeten.keys, [_cmid]);
    expect(moodle.schreibversuche, hasLength(2));
    expect(moodle.lesezugriffe.map((request) => request.was), isNot(contains(_view)));
  });
}
