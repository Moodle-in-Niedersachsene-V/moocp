import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/read_back_tampering.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 104;
const _name = 'ZZ Gruppenwahl';
const _editPath = '/course/modedit.php';

class _GroupChoiceDouble extends MoodleDoppel {
  _GroupChoiceDouble() : super(basispfad: '/schule') {
    seiten[_editPath] = (query) =>
        '<form class="mform" method="post" action="$basis$_editPath">'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden('modulename', 'choicegroup')}'
        '${_hidden('_qf__mod_choicegroup_mod_form', '1')}${_hidden('course', '${MoodleDoppel.kurs}')}'
        '${_hidden('add', 'choicegroup')}${_hidden('section', query['section']!)}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${_choiceFields()}</form>';
    modeditZusatz[_cmid] = () {
      final visible = aktivitaeten[_cmid]?.sichtbar == true;
      return '<select name="visible">'
          '<option value="1"${visible ? ' selected' : ''}>Anzeigen</option>'
          '<option value="0"${visible ? '' : ' selected'}>Verbergen</option></select>'
          '${_choiceFields()}';
    };
    formulare[_editPath] = SeitenFormular((_, fields) {
      selection = fields['serializedselectedgroups']!.single;
      redLimit = fields['group_41_limit']!.single;
      blueLimit = fields['group_42_limit']!.single;
      limited = fields['limitanswers']!.single;
      if (fields.containsKey('add')) {
        aktivitaet(_cmid, 'choicegroup', fields['name']!.single,
            sichtbar: fields['visible']!.single != '0');
      }
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  String selection = '';
  String redLimit = '';
  String blueLimit = '';
  String limited = '0';
  bool duplicateName = false;

  String _hidden(String name, String value) => '<input type="hidden" name="$name" value="$value">';

  String _choiceFields() =>
      '${_hidden('serializedselectedgroups', selection)}'
      '${_hidden('group_41_limit', redLimit)}${_hidden('group_42_limit', blueLimit)}'
      '<select name="availableGroups" multiple>'
      '<option value="41">ZZ Rot</option><option value="42">ZZ Blau</option>'
      '${duplicateName ? '<option value="43">ZZ Rot</option>' : ''}</select>'
      '<div class="fitem row" id="fitem_id_limitanswers"><label>Obergrenzen</label>'
      '<div class="felement" data-fieldtype="select"><select name="limitanswers">'
      '<option value="0">Aus</option><option value="1"${limited == '1' ? ' selected' : ''}>An</option>'
      '</select></div></div>';
}

Map<String, Object?> _create(Map<String, Object?> settings) => {
  'kurs': MoodleDoppel.kurs,
  'abschnitt_id': 1,
  'typ': 'choicegroup',
  'name': _name,
  'einstellungen': settings,
};

void main() {
  test('creating a group choice: every written field is read back', () async {
    await expectEveryWrittenFieldRead(
      moodle: _GroupChoiceDouble.new,
      form: (_) => '$_editPath?add=choicegroup&type=&course=${MoodleDoppel.kurs}&section=1&return=0&sr=0',
      write: (app, _) => app.ohneFreigabe('aktivitaet_anlegen', _create({
        'gruppenauswahl': ['ZZ Rot', 'ZZ Blau'],
        'gruppenlimits': {'ZZ Rot': 5, 'ZZ Blau': 7},
        'limitanswers': 'An',
      })),
    );
  });

  group('creating and editing a group choice', () {
    late _GroupChoiceDouble moodle;
    late SchreibPruefstand app;

    setUp(() async {
      moodle = _GroupChoiceDouble();
      app = await SchreibPruefstand.starten(moodle);
    });
    tearDown(() => app.stoppen());

    test('creates a hidden activity with existing groups and a requested limit', () async {
      final answer = await app.ohneFreigabe('aktivitaet_anlegen', _create({
        'gruppenauswahl': ['ZZ Blau', 'ZZ Rot'],
        'gruppenlimits': {'ZZ Rot': 5},
      }));

      expect(answer, allOf(contains('verified: true'), contains('verborgen')), reason: answer);
      final readBack = await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
      expect(readBack, allOf(contains('ZZ Rot · ZZ Blau'), contains('ZZ Rot: 5 · ZZ Blau: 0')));
      expect(moodle.schreibversuche, hasLength(1));
    });

    test('approval lists the groups and their limits', () async {
      app.freigaben.stufe = Bestaetigungen.alle;
      final result = await app.mitFreigabe('aktivitaet_anlegen', _create({
        'gruppenauswahl': ['ZZ Rot'],
        'gruppenlimits': 5,
        'limitanswers': 'An',
      }), ja: true);

      expect(result.anfrage.punkte.join('\n'),
          allOf(contains('Gruppenauswahl: ZZ Rot'), contains('Gruppenlimits: ZZ Rot: 5')));
      expect(result.antwort, contains('verified: true'));
      expect(moodle.schreibversuche, hasLength(1));
    });

    for (final (caseName, name, duplicate, message) in [
      ('a missing group', 'ZZ Fehlt', false, 'gibt es im Kurs nicht'),
      ('an ambiguous group name', 'ZZ Rot', true, 'ist mehrfach vorhanden'),
    ]) {
      test('reports $caseName before approval', () async {
        moodle.duplicateName = duplicate;
        app.freigaben.stufe = Bestaetigungen.alle;
        final answer = await app.ohneFreigabe(
            'aktivitaet_anlegen', _create({'gruppenauswahl': [name]}));
        expect(answer, allOf(contains(name), contains(message)), reason: answer);
        expect(moodle.schreibversuche, isEmpty);
      });
    }

    test('adds a group and updates a limit on the same course module', () async {
      moodle.selection = ';41';
      moodle.redLimit = '5';
      moodle.aktivitaet(_cmid, 'choicegroup', _name, sichtbar: true);
      app.freigaben.stufe = Bestaetigungen.keine;
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
      final answer = await app.ohneFreigabe('aendern', {
        'ordner': 'cm-$_cmid',
        'einstellungen': {
          'gruppenauswahl': ['ZZ Rot', 'ZZ Blau'],
          'gruppenlimits': {'ZZ Rot': 7},
        },
      });
      expect(answer, allOf(contains('verified: true'), contains('cmid $_cmid')), reason: answer);
      final readBack = await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
      expect(readBack, contains('ZZ Rot: 7 · ZZ Blau: 0'));
      expect(moodle.schreibversuche, hasLength(1));
    });

    test('allows removing a choice option while untouched since hidden creation (S8)', () async {
      moodle.selection = ';41;42';
      moodle.redLimit = moodle.blueLimit = '5';
      moodle.aktivitaet(_cmid, 'choicegroup', _name, sichtbar: false);
      app.zugang.selbstAngelegt.add(_cmid);
      app.freigaben.stufe = Bestaetigungen.keine;
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
      final answer = await app.ohneFreigabe('aendern', {
        'ordner': 'cm-$_cmid',
        'einstellungen': {'gruppenauswahl': ['ZZ Rot']},
      });
      expect(answer, allOf(contains('verified: true'), contains('cmid $_cmid')), reason: answer);
      expect(moodle.selection, ';41');
    });

    test('refuses to remove an existing choice option and names the Moodle form', () async {
      moodle.selection = ';41;42;43';
      moodle.redLimit = moodle.blueLimit = '5';
      moodle.aktivitaet(_cmid, 'choicegroup', _name, sichtbar: true);
      app.freigaben.stufe = Bestaetigungen.keine;
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
      final answer = await app.ohneFreigabe('aendern', {
        'ordner': 'cm-$_cmid',
        'einstellungen': {'gruppenauswahl': ['ZZ Rot']},
      });
      expect(answer, allOf(contains('ZZ Blau'), contains('Gruppe Nr. 43'),
          contains('im Bearbeitungsformular in Moodle'), contains('Nichts gespeichert')), reason: answer);
      expect(moodle.schreibversuche, isEmpty);
    });
  });
}
