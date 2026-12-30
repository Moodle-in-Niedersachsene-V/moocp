import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/positivliste/ratingallocate.dart';
import 'package:moocp/moodle/ratingallocate_settings.dart';
import 'package:moocp/moodle/sperrliste.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 103;
const _name = 'ZZ Themenwahl';
const _title = 'ZZ Solarenergie';
const _path = ratingallocatePath;
const _list = '$_path?id=$_cmid&action=show_choices';
const _target = {
  'cmid': _cmid,
  'name': _name,
  'thema': 51,
  'bisheriger_titel': _title,
};
const _writeTool = 'verteilung_thema_setzen';

String _input(String name, String value) =>
    '<input type="hidden" name="$name" value="$value">';

class _RatingDouble extends MoodleDoppel {
  _RatingDouble() : super(basispfad: '/schule') {
    aktivitaet(_cmid, 'ratingallocate', _name);
    modeditZusatz[_cmid] = () => _input('instance', '8');
    seiten[_path] = (q) {
      switch (q['action']) {
        case 'show_choices':
          return '<form method="get" action="$basis$_path">'
              '${_input('id', '$_cmid')}${_input('action', 'edit_choice')}</form>'
              '${topics.isEmpty ? '' : '<table id="mod_ratingallocateshowoptions"><tbody>'
                        '${topics.entries.map((entry) => row(entry.key, entry.value)).join()}<tr class="emptyrow"><td></td><td></td><td></td><td></td><td></td><td></td></tr></tbody></table>'}';
        case 'edit_choice':
          return editor(int.tryParse(q['choiceid'] ?? ''));
        default:
          fail('Unexpected GET action: ${q['action']}');
      }
    };
    formulare[_path] = SeitenFormular((q, fields) {
      expect(q, isEmpty);
      expect(fields['id'], ['$_cmid']);
      expect(fields['ratingallocateid'], ['8']);
      expect(fields['action'], ['edit_choice']);
      final number = int.tryParse(fields['choiceid']!.single) ?? 52;
      topics[number] = (
        title: fields['title']!.single,
        places: int.parse(fields['maxsize']!.single),
        active: fields['active']!.single == '1',
      );
    }, ziel: (_) => _list);
    schreibseiten[_path] = SchreibSeite(
      (q) => topics.remove(int.parse(q['choiceid']!)),
      wenn: (q) => q['action'] == 'delete_choice',
      ziel: (_) => _list,
    );
  }

  final topics = <int, ({String title, int places, bool active})>{
    51: (title: _title, places: 4, active: true),
  };

  String row(int id, ({String title, int places, bool active}) data) =>
      '<tr><td>${data.title}</td><td></td><td>${data.places}</td><td></td><td></td><td>'
      '<a href="$basis$_path?id=$_cmid&amp;action=edit_choice&amp;choiceid=$id">Edit</a>'
      '<a href="$basis$_path?id=$_cmid&amp;action=${data.active ? 'disable_choice' : 'enable_choice'}'
      '&amp;choiceid=$id">Toggle</a></td></tr>';

  String editor(int? id) {
    final topic = id == null ? null : topics[id]!;
    return '<form action="$basis$_path" method="post">'
        '${_input('id', '$_cmid')}${_input('ratingallocateid', '8')}${_input('action', 'edit_choice')}'
        '${_input('_qf__modify_choice_form', '1')}${_input('sesskey', MoodleDoppel.sesskey)}'
        '${_input('choiceid', id?.toString() ?? '')}${_input('title', topic?.title ?? '')}'
        '${_input('maxsize', topic?.places.toString() ?? '')}<textarea name="explanation[text]"></textarea>'
        '${_input('explanation[format]', '1')}${_input('attachments_filemanager', '211')}'
        '${_input('active', '0')}<input type="checkbox" name="active" value="1"'
        '${topic?.active == false ? '' : ' checked'}>${_input('usegroups', '0')}'
        '${_input('groupselector', '_qf__force_multiselect_submission')}'
        '<input type="submit" name="submitbutton" value="Speichern"></form>';
  }
}

class _CreationDouble extends MoodleDoppel {
  _CreationDouble() {
    seiten['/course/modedit.php'] = (query) =>
        '<form method="post" class="mform" action="$basis/course/modedit.php">'
        '${_input('add', 'ratingallocate')}${_input('course', '${MoodleDoppel.kurs}')}'
        '${_input('modulename', 'ratingallocate')}${_input('_qf__mod_ratingallocate_mod_form', '1')}'
        '${_input('section', query['section']!)}${_input('sesskey', MoodleDoppel.sesskey)}'
        '<input type="text" name="name">${_fields()}</form>';
    modeditZusatz[_cmid] = _fields;
    formulare['/course/modedit.php'] = SeitenFormular((_, fields) {
      saved = fields.map((key, values) => MapEntry(key, values.last));
      aktivitaet(
        _cmid,
        'ratingallocate',
        saved['name']!,
        sichtbar: saved['visible'] == '1',
      );
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  Map<String, String> saved = {};

  String _select(String key, List<String> options) =>
      '<select name="$key">${options.map((value) => '<option value="$value"${saved[key] == value ? ' selected' : ''}>$value</option>').join()}</select>';

  String _row(String key, String type, String control) =>
      '<div class="fitem row" id="fitem_id_$key"><label>$key</label>'
      '<div class="felement" data-fieldtype="$type">$control</div></div>';

  String _date(String key, {bool optional = false}) => _row(
    key,
    'date_time_selector',
    (optional
            ? '<input type="checkbox" name="$key[enabled]" value="1"'
                  '${saved.isEmpty || saved['$key[enabled]'] == '1' ? ' checked' : ''}>'
            : '') +
        _select('$key[year]', ['2027']) +
        _select('$key[month]', ['1']) +
        _select('$key[day]', ['1', '3', '9']) +
        _select('$key[hour]', ['0', '8', '16']) +
        _select('$key[minute]', ['0']),
  );

  String _fields() =>
      '${_row('strategy', 'select', _select('strategy', ['strategy_yesno', 'strategy_order']))}'
      '${_row('strategyopt[strategy_yesno][maxcrossout]', 'text', '<input type="text" name="strategyopt[strategy_yesno][maxcrossout]" value="${saved['strategyopt[strategy_yesno][maxcrossout]'] ?? '0'}">')}'
      '${_select('visible', ['1', '0'])}'
      '${_date('accesstimestart')}${_date('accesstimestop')}${_date('publishdate', optional: true)}'
      '${_row('runalgorithmbycron', 'advcheckbox', _cron())}';

  String _cron() =>
      '${_input('runalgorithmbycron', '0')}<input type="checkbox" name="runalgorithmbycron" value="1"'
      '${saved['runalgorithmbycron'] != '0' ? ' checked' : ''}>';
}

void main() {
  test('native creation overrides the Moodle defaults and verifies strategy and deadlines', () async {
    final moodle = _CreationDouble();
    final app = await SchreibPruefstand.starten(
      moodle,
      stufe: Bestaetigungen.keine,
    );
    addTearDown(app.stoppen);
    final answer = await app.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'ratingallocate',
      'name': _name,
      'einstellungen': {
        'strategy': 'strategy_order',
        'strategyopt[strategy_yesno][maxcrossout]': '2',
        'accesstimestart': '2027-01-03 08:00',
        'accesstimestop': '2027-01-09 16:00',
      },
    });
    expect(answer, contains('verified: true'));
    expect(moodle.saved, containsPair('runalgorithmbycron', '0'));
    expect(moodle.saved, containsPair('visible', '0'));
    expect(moodle.saved, containsPair('strategy', 'strategy_order'));
    expect(moodle.saved, containsPair('strategyopt[strategy_yesno][maxcrossout]', '2'));
    expect(moodle.saved, containsPair('accesstimestart[day]', '3'));
    expect(moodle.saved, containsPair('accesstimestop[day]', '9'));
    expect(moodle.saved, isNot(contains('publishdate[enabled]')));
  });

  test('topic routes stay private and cannot cross a module or issue other actions', () {
    final list = Uri.parse(_list);
    expect(gesperrt(list), isTrue);
    expect(sperrregelFuerVerteilung(list, cmid: _cmid + 1), isNotNull);
    expect(sperrregelFuerVerteilung(list, cmid: _cmid), isNull);

    for (final suffix in [
      '',
      '&action=show_ratings_and_alloc_table',
      '&action=show_allocation_table',
      '&action=show_statistics',
      '&action=manual_allocation',
      '&action=allocation_to_grouping',
      '&action=start_distribution',
      '&action=publish_allocations',
      '&action=disable_choice&choiceid=51',
      '&action=edit_choice&choiceid=52',
      '&action=show_choices&action=manual_allocation',
    ]) {
      final uri = Uri.parse('$_path?id=$_cmid$suffix');
      expect(
        sperrregelFuerVerteilung(uri, cmid: _cmid, choice: 51),
        isNotNull,
        reason: suffix,
      );
    }
    // The bare page only takes the topic form, never a read or another action.
    final bare = Uri.parse(_path);
    expect(ratingallocateErlaubt('GET', bare, cmid: _cmid, deleting: false), isFalse);
    for (final action in ['edit_choice', 'publish_allocations']) {
      expect(
        ratingallocateErlaubt('POST', bare, cmid: _cmid, instance: 8, deleting: false, fields: [
          const MapEntry('id', '$_cmid'),
          const MapEntry('ratingallocateid', '8'),
          MapEntry('action', action),
          const MapEntry('sesskey', 's'),
          const MapEntry('_qf__modify_choice_form', '1'),
          const MapEntry('submitbutton', 'Speichern'),
          const MapEntry('attachments_filemanager', '1'),
        ]),
        action == 'edit_choice',
        reason: action,
      );
    }
    // Module, instance and topic are bound by the fields, not by the address.
    for (final (key, value) in [('id', '999'), ('ratingallocateid', '9'), ('choiceid', '52'), ('next', '1')]) {
      final fields = <String, String>{
        'id': '$_cmid',
        'ratingallocateid': '8',
        'action': 'edit_choice',
        'sesskey': 's',
        '_qf__modify_choice_form': '1',
        'submitbutton': 'Speichern',
        'attachments_filemanager': '1',
        key: value,
      };
      expect(
        ratingallocateErlaubt('POST', bare, cmid: _cmid, instance: 8, deleting: false, fields: fields.entries.toList()),
        isFalse,
        reason: key,
      );
    }
    final delete = Uri.parse(
      '$_path?id=$_cmid&action=delete_choice&choiceid=51&sesskey=session',
    );
    expect(
      ratingallocateErlaubt(
        'GET',
        delete,
        cmid: _cmid,
        choice: 51,
        deleting: false,
      ),
      isFalse,
    );
    expect(
      ratingallocateErlaubt(
        'GET',
        delete,
        cmid: _cmid,
        choice: 52,
        deleting: true,
      ),
      isFalse,
    );
    expect(
      ratingallocateErlaubt(
        'GET',
        delete,
        cmid: _cmid,
        choice: 51,
        deleting: true,
      ),
      isTrue,
    );
  });

  test('creating an activity needs explicit strategy and valid deadlines and defaults cron off', () {
    const settings = {
      'strategy': 'strategy_order',
      'accesstimestart': '2027-01-03 08:00',
      'accesstimestop': '2027-01-09 16:00',
    };
    expect(
      ratingallocateCreationSettings(settings)['runalgorithmbycron'],
      false,
    );
    expect(
      ratingallocateCreationSettings({
        ...settings,
        'runalgorithmbycron': true,
      })['runalgorithmbycron'],
      true,
    );
    for (final field in settings.keys) {
      expect(
        () => ratingallocateCreationSettings({...settings}..remove(field)),
        throwsException,
      );
    }
    expect(
      () => ratingallocateCreationSettings({
        ...settings,
        'accesstimestop': '2027-02-31 16:00',
      }),
      throwsException,
    );
  });

  test(
    'a topic can be added and deactivated and both changes are read back',
    () async {
      final moodle = _RatingDouble();
      final app = await SchreibPruefstand.starten(
        moodle,
        stufe: Bestaetigungen.keine,
      );
      addTearDown(app.stoppen);
      expect(
        await app.ohneFreigabe(_writeTool, {
          'cmid': _cmid,
          'name': _name,
          'titel': 'ZZ Wind',
          'plaetze': 9,
        }),
        contains('verified: true'),
      );
      expect(
        await app.ohneFreigabe(_writeTool, {
          ..._target,
          'aktiv': false,
          'plaetze': 6,
        }),
        contains('verified: true'),
      );
      final topics = await app.ohneFreigabe('verteilung_themen_lesen', {
        'cmid': _cmid,
      });
      expect(topics, contains('"thema":52,"titel":"ZZ Wind"'));
      expect(moodle.topics[51], (title: _title, places: 6, active: false));
    },
  );

  test('a topic from a different module is rejected before a write', () async {
    final moodle = _RatingDouble();
    final app = await SchreibPruefstand.starten(
      moodle,
      stufe: Bestaetigungen.keine,
    );
    addTearDown(app.stoppen);
    expect(
      await app.ohneFreigabe(_writeTool, {
        ..._target,
        'thema': 81,
        'plaetze': 6,
      }),
      contains('gehört nicht zur Themenliste'),
    );
    expect(moodle.schreibversuche, isEmpty);
  });

  test(
    'Moodle accepting a form without saving its new capacity is not verified',
    () async {
      final moodle = _RatingDouble()..schreibenOhneWirkung = true;
      final app = await SchreibPruefstand.starten(
        moodle,
        stufe: Bestaetigungen.keine,
      );
      addTearDown(app.stoppen);
      final answer = await app.ohneFreigabe(_writeTool, {
        ..._target,
        'plaetze': 6,
      });
      expect(answer, contains('verified: false'));
      expect(answer, contains('maxsize'));
    },
  );

  test('deletion asks at every level and refuses stale consent', () async {
    final moodle = _RatingDouble();
    final app = await SchreibPruefstand.starten(
      moodle,
      stufe: Bestaetigungen.keine,
    );
    addTearDown(app.stoppen);
    final result = await app.mitFreigabe(
      _writeTool,
      {..._target, 'loeschen': true},
      ja: true,
      waehrenddessen: () =>
          moodle.topics[51] = (title: _title, places: 5, active: true),
    );
    expect(result.anfrage.abhaken, isNotEmpty);
    expect(result.antwort, contains('Seit der Freigabe'));
    expect(moodle.schreibversuche, isEmpty);

    final deleted = await app.mitFreigabe(_writeTool, {
      ..._target,
      'loeschen': true,
    }, ja: true);
    expect(deleted.antwort, contains('verified: true'));
    expect(moodle.topics, isEmpty);
  });
  test('a provably future opening needs the delete dialog without the extra checkbox', () async {
    final moodle = _RatingDouble();
    moodle.modeditZusatz[_cmid] = () =>
        '${_input('instance', '8')}${_input('accesstimestart[year]', '${DateTime.now().year + 1}')}'
        '${_input('accesstimestart[month]', '1')}${_input('accesstimestart[day]', '1')}'
        '${_input('accesstimestart[hour]', '12')}${_input('accesstimestart[minute]', '0')}'
        '<select name="strategy"><option value="strategy_order">Reihenfolge</option></select>';
    final app = await SchreibPruefstand.starten(
      moodle,
      stufe: Bestaetigungen.keine,
    );
    addTearDown(app.stoppen);
    final result = await app.mitFreigabe(_writeTool, {
      ..._target,
      'loeschen': true,
    }, ja: false);
    expect(result.anfrage.abhaken, isEmpty);
    expect(moodle.schreibversuche, isEmpty);
  });
}
