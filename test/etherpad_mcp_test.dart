import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 104;
const _edit = '/course/modedit.php';
const _view = '/mod/etherpadlite/view.php';

String _groupMode(String value) =>
    '<div class="row fitem" id="fitem_id_groupmode"><label class="col-form-label">Gruppenmodus</label>'
    '<div class="felement" data-fieldtype="select"><select name="groupmode">'
    '<option value="0"${value == '0' ? ' selected' : ''}>Keine Gruppen</option>'
    '<option value="1"${value == '1' ? ' selected' : ''}>Getrennte Gruppen</option>'
    '</select></div></div>';

void main() {
  test('creates a hidden Etherpad and requires approval before switching off its groups', () async {
    final moodle = MoodleDoppel();
    var groupMode = '0';
    const pad = 'ZZ Versuchsprotokoll';
    moodle.seiten[_edit] = (query) =>
        '<form class="mform" method="post" action="${moodle.basis}$_edit">'
        '${{
          'sesskey': MoodleDoppel.sesskey,
          'modulename': 'etherpadlite',
          '_qf__mod_etherpadlite_mod_form': '1',
          'course': '${MoodleDoppel.kurs}',
          'add': 'etherpadlite',
          'section': query['section']!,
        }.entries.map((field) => '<input type="hidden" name="${field.key}" value="${field.value}">').join()}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${_groupMode(groupMode)}</form>';
    moodle.modeditZusatz[_cmid] = () => _groupMode(groupMode);
    moodle.formulare[_edit] = SeitenFormular((_, fields) {
      groupMode = fields['groupmode']!.single;
      if (fields.containsKey('add')) {
        moodle.aktivitaet(_cmid, 'etherpadlite', fields['name']!.single,
            sichtbar: fields['visible']!.single == '1');
      }
    }, ziel: (_) => '$_view?id=$_cmid');
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);

    final created = await app.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'etherpadlite',
      'name': pad,
      'einstellungen': {'groupmode': 'Getrennte Gruppen'},
    });
    expect(created, contains('verified: true'), reason: created);
    expect(moodle.aktivitaeten[_cmid]?.sichtbar, isFalse);
    expect(groupMode, '1');

    final edit = {'ordner': 'cm-$_cmid', 'einstellungen': {'groupmode': 'Keine Gruppen'}};
    final denied = await app.mitFreigabe('aendern', edit, ja: false);
    expect(denied.anfrage.punkte.join('\n'), allOf(contains(pad), contains('Gruppen-Pads samt ihren Texten')));
    expect(denied.anfrage.punkte, isNot(contains('Alles andere bleibt, wie es ist.')));
    expect(moodle.schreibversuche, hasLength(1));
    expect(groupMode, '1');

    final accepted = await app.mitFreigabe('aendern', edit, ja: true);
    expect(accepted.antwort, allOf(contains('verified: true'), contains('nicht geprüft')), reason: accepted.antwort);
    expect(groupMode, '0');
    expect(moodle.schreibversuche, hasLength(2));
    expect(moodle.lesezugriffe.map((request) => request.was), isNot(contains(_view)));
  });
}
