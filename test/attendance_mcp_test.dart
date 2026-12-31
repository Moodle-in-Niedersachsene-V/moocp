import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/positivliste/attendance.dart';
import 'package:moocp/moodle/sperrliste.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 104;
const _name = 'ZZ Gesamtkonferenz';

String _hidden(String name, String value) =>
    '<input type="hidden" name="$name" value="$value">';

class _SessionRecord {
  _SessionRecord({
    required this.id,
    required this.year,
    required this.month,
    required this.day,
    required this.startHour,
    required this.startMinute,
    required this.endHour,
    required this.endMinute,
    this.description = '',
    this.groupId = 0,
    this.calendarEvent = true,
    this.studentsCanMark = false,
    this.allowUpdateStatus = false,
    this.autoAssignStatus = false,
    this.studentPassword = '',
    this.includeQrCode = false,
    this.rotateQrCode = false,
    this.automark = 0,
    this.subnet = '',
    this.useDefaultSubnet = false,
    this.preventSharedIp = 0,
  });

  int id;
  int year;
  int month;
  int day;
  int startHour;
  int startMinute;
  int endHour;
  int endMinute;
  String description;
  int groupId;
  bool calendarEvent;
  bool studentsCanMark;
  bool allowUpdateStatus;
  bool autoAssignStatus;
  String studentPassword;
  bool includeQrCode;
  bool rotateQrCode;
  int automark;
  String subnet;
  bool useDefaultSubnet;
  int preventSharedIp;
}

class _StatusRecord {
  _StatusRecord({
    required this.id,
    required this.acronym,
    required this.description,
    required this.grade,
    this.hasLogs = false,
    this.setUnmarked = false,
  });

  int id;
  String acronym;
  String description;
  String grade;
  bool visible = true;
  bool hasLogs;
  bool setUnmarked;
}

class _AttendanceDouble extends MoodleDoppel {
  _AttendanceDouble({this.groupMode = 0, this.instanceDefaultsOn = false})
    : super(basispfad: '/schule') {
    aktivitaet(_cmid, 'attendance', _name);
    modeditZusatz[_cmid] = () =>
        '${_hidden('instance', '9')}'
        '<select name="groupmode">'
        '<option value="0"${groupMode == 0 ? ' selected' : ''}>Keine Gruppen</option>'
        '<option value="1"${groupMode == 1 ? ' selected' : ''}>Getrennte Gruppen</option>'
        '<option value="2"${groupMode == 2 ? ' selected' : ''}>Sichtbare Gruppen</option>'
        '</select>'
        '<input type="text" name="subnet" value="">';

    seiten[attendanceManagePath] = (q) {
      expect(q['id'], '$_cmid');
      return '<div class="attsessions_manage_table"><div class="generalbox attwidth">'
          '<form method="post" action="$basis$attendanceSessionsPath?id=$_cmid">'
          '<table><tbody>'
          '${sessions.values.map(_sessionRow).join()}'
          '</tbody></table></form></div></div>';
    };

    seiten[attendanceSessionsPath] = (q) {
      expect(q['id'], '$_cmid');
      final action = q['action'];
      if (action == '$attendanceSessionActionAdd') {
        return _addSessionForm();
      }
      if (action == '$attendanceSessionActionUpdate') {
        final sid = int.parse(q['sessionid']!);
        return _updateSessionForm(sessions[sid]!);
      }
      fail('Unexpected GET action on sessions.php: $action');
    };

    formulare[attendanceSessionsPath] = SeitenFormular((q, fields) {
      // moodleform moves query params into hidden fields: action has no query.
      expect(q, isEmpty);
      expect(fields['id'], ['$_cmid']);
      lastSessionPost = fields.map((k, v) => MapEntry(k, v.single));
      final action = fields['action']!.single;
      if (action == '$attendanceSessionActionAdd') {
        final id = nextSessionId++;
        sessions[id] = _SessionRecord(
          id: id,
          year: int.parse(fields['sessiondate[year]']!.single),
          month: int.parse(fields['sessiondate[month]']!.single),
          day: int.parse(fields['sessiondate[day]']!.single),
          startHour: int.parse(fields['sestime[starthour]']!.single),
          startMinute: int.parse(fields['sestime[startminute]']!.single),
          endHour: int.parse(fields['sestime[endhour]']!.single),
          endMinute: int.parse(fields['sestime[endminute]']!.single),
          description: fields['sdescription[text]']!.single,
          calendarEvent: fields['calendarevent']?.single == '1',
          studentsCanMark: fields['studentscanmark']?.single == '1',
          allowUpdateStatus: fields['allowupdatestatus']?.single == '1',
          autoAssignStatus: fields['autoassignstatus']?.single == '1',
          studentPassword: fields['studentpassword']?.single ?? '',
          includeQrCode: fields['includeqrcode']?.single == '1',
          rotateQrCode: fields['rotateqrcode']?.single == '1',
          automark: int.tryParse(fields['automark']?.single ?? '0') ?? 0,
          subnet: fields['subnet']?.single ?? '',
          useDefaultSubnet: fields['usedefaultsubnet']?.single == '1',
          preventSharedIp:
              int.tryParse(fields['preventsharedip']?.single ?? '0') ?? 0,
        );
      } else if (action == '$attendanceSessionActionUpdate') {
        final sid = int.parse(fields['sessionid']!.single);
        final rec = sessions[sid]!;
        rec
          ..year = int.parse(fields['sessiondate[year]']!.single)
          ..month = int.parse(fields['sessiondate[month]']!.single)
          ..day = int.parse(fields['sessiondate[day]']!.single)
          ..startHour = int.parse(fields['sestime[starthour]']!.single)
          ..startMinute = int.parse(fields['sestime[startminute]']!.single)
          ..endHour = int.parse(fields['sestime[endhour]']!.single)
          ..endMinute = int.parse(fields['sestime[endminute]']!.single)
          ..description = fields['sdescription[text]']!.single
          ..calendarEvent = fields['calendarevent']?.single == '1'
          ..studentsCanMark = fields['studentscanmark']?.single == '1'
          ..allowUpdateStatus = fields['allowupdatestatus']?.single == '1'
          ..autoAssignStatus = fields['autoassignstatus']?.single == '1'
          ..studentPassword = fields['studentpassword']?.single ?? ''
          ..includeQrCode = fields['includeqrcode']?.single == '1'
          ..rotateQrCode = fields['rotateqrcode']?.single == '1'
          ..automark = int.tryParse(fields['automark']?.single ?? '0') ?? 0
          ..subnet = fields['subnet']?.single ?? ''
          ..useDefaultSubnet = fields['usedefaultsubnet']?.single == '1'
          ..preventSharedIp =
              int.tryParse(fields['preventsharedip']?.single ?? '0') ?? 0;
      } else {
        fail('Unexpected POST action on sessions.php: $action');
      }
    }, ziel: (_) => '$attendanceManagePath?id=$_cmid');

    seiten[attendancePreferencesPath] = (q) {
      expect(q['id'], '$_cmid');
      return _preferencesPage();
    };

    formulare[attendancePreferencesPath] = SeitenFormular((q, fields) {
      expect(q, isEmpty);
      expect(fields['id'], ['$_cmid']);
      final action = fields['action']!.single;
      if (action == '$attendanceStatusActionSave') {
        for (final st in statuses) {
          st
            ..acronym = fields['acronym[${st.id}]']!.single
            ..description = fields['description[${st.id}]']!.single
            ..grade = fields['grade[${st.id}]']!.single;
        }
      } else if (action == '$attendanceStatusActionAdd') {
        statuses.add(
          _StatusRecord(
            id: nextStatusId++,
            acronym: fields['newacronym']!.single,
            description: fields['newdescription']!.single,
            grade: fields['newgrade']?.single ?? '0',
          ),
        );
      } else {
        fail('Unexpected POST action on preferences.php: $action');
      }
    }, ziel: (_) => '$attendancePreferencesPath?id=$_cmid');
  }

  int groupMode;
  final bool instanceDefaultsOn;
  int nextSessionId = 20;
  int nextStatusId = 5;
  Map<String, String> lastSessionPost = {};

  final sessions = <int, _SessionRecord>{
    10: _SessionRecord(
      id: 10,
      year: 2027,
      month: 2,
      day: 12,
      startHour: 14,
      startMinute: 0,
      endHour: 16,
      endMinute: 0,
      description: '<p>Konferenz</p>',
    ),
  };

  final statuses = <_StatusRecord>[
    _StatusRecord(
      id: 1,
      acronym: 'A',
      description: 'Anwesend',
      grade: '2',
      hasLogs: true,
    ),
    _StatusRecord(
      id: 2,
      acronym: 'V',
      description: 'Verspätet',
      grade: '1',
    ),
    _StatusRecord(
      id: 3,
      acronym: 'E',
      description: 'Entschuldigt',
      grade: '1',
    ),
    _StatusRecord(
      id: 4,
      acronym: 'U',
      description: 'Unentschuldigt',
      grade: '0',
      setUnmarked: true,
    ),
  ];

  String _two(int n) => n.toString().padLeft(2, '0');

  String _sessionRow(_SessionRecord s) =>
      '<tr>'
      '<td><input type="checkbox" name="sessid[]" value="${s.id}" class="attendancesesscheckbox"></td>'
      '<td>${_two(s.day)}.${_two(s.month)}.${s.year}</td>'
      '<td>${_two(s.startHour)}:${_two(s.startMinute)} - ${_two(s.endHour)}:${_two(s.endMinute)}</td>'
      '<td>${s.groupId == 0 ? 'Alle Teilnehmenden' : 'Gruppe: Geheimer Gruppenname'}</td>'
      '<td>${s.description}</td>'
      '<td>'
      '<a href="$basis/mod/attendance/take.php?id=$_cmid&amp;sessionid=${s.id}&amp;grouptype=${s.groupId}">Take</a>'
      '<a href="$basis$attendanceSessionsPath?id=$_cmid&amp;action=2&amp;sessionid=${s.id}">Edit</a>'
      '<a href="$basis$attendanceSessionsPath?id=$_cmid&amp;action=3&amp;sessionid=${s.id}">Delete</a>'
      '</td></tr>';

  String _selectNum(String name, int selected, int min, int max) =>
      '<select name="$name">'
      '${[for (var i = min; i <= max; i++) '<option value="$i"${i == selected ? ' selected' : ''}>$i</option>'].join()}'
      '</select>';

  String _addSessionForm() {
    final on = instanceDefaultsOn;
    return '<form action="$basis$attendanceSessionsPath" method="post" class="mform">'
        '${_hidden('id', '$_cmid')}'
        '${_hidden('action', '$attendanceSessionActionAdd')}'
        '${_hidden('_qf__mod_attendance_form_addsession', '1')}'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${_hidden('sessiontype', groupMode == 1 ? '1' : '0')}'
        '${_hidden('mform_isexpanded_id_headerstudentmarking', '0')}'
        '${_hidden('mform_showmore_id_headerstudentmarking', '0')}'
        '${groupMode == 2 ? _hidden('groups', '_qf__force_multiselect_submission') : ''}'
        '${_hidden('statusset', '0')}'
        '${_selectNum('sessiondate[day]', 1, 1, 31)}'
        '${_selectNum('sessiondate[month]', 1, 1, 12)}'
        '${_selectNum('sessiondate[year]', 2027, 2026, 2028)}'
        '${_selectNum('sestime[starthour]', 8, 0, 23)}'
        '${_selectNum('sestime[startminute]', 0, 0, 59)}'
        '${_selectNum('sestime[endhour]', 9, 0, 23)}'
        '${_selectNum('sestime[endminute]', 0, 0, 59)}'
        '<textarea name="sdescription[text]"></textarea>'
        '${_hidden('sdescription[format]', '1')}'
        '${_hidden('sdescription[itemid]', '555')}'
        '<input type="checkbox" name="calendarevent" value="1" checked>'
        '<input type="checkbox" name="addmultiply" value="1">'
        '<input type="checkbox" name="studentscanmark" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="allowupdatestatus" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="autoassignstatus" value="1"${on ? ' checked' : ''}>'
        '<input type="text" name="studentpassword" value="${on ? 'instanzpw' : ''}">'
        '<input type="checkbox" name="randompassword" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="includeqrcode" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="rotateqrcode" value="1"${on ? ' checked' : ''}>'
        '<select name="automark">'
        '<option value="0"${!on ? ' selected' : ''}>Deaktiviert</option>'
        '<option value="1"${on ? ' selected' : ''}>Ja</option>'
        '</select>'
        '<input type="text" name="subnet" value="${on ? '10.0.0.0/8' : ''}">'
        '<input type="checkbox" name="usedefaultsubnet" value="1" checked>'
        '<select name="preventsharedip">'
        '<option value="0"${!on ? ' selected' : ''}>Frei</option>'
        '<option value="1"${on ? ' selected' : ''}>Verhindern</option>'
        '</select>'
        '<input type="submit" name="submitbutton" value="Hinzufügen">'
        '</form>';
  }

  String _updateSessionForm(_SessionRecord s) =>
      '<form action="$basis$attendanceSessionsPath" method="post" class="mform">'
      '${_hidden('id', '$_cmid')}'
      '${_hidden('action', '$attendanceSessionActionUpdate')}'
      '${_hidden('sessionid', '${s.id}')}'
      '${_hidden('_qf__mod_attendance_form_updatesession', '1')}'
      '${_hidden('sesskey', MoodleDoppel.sesskey)}'
      '${_hidden('statusset', '0')}'
      '${_selectNum('sessiondate[day]', s.day, 1, 31)}'
      '${_selectNum('sessiondate[month]', s.month, 1, 12)}'
      '${_selectNum('sessiondate[year]', s.year, 2026, 2028)}'
      '${_selectNum('sestime[starthour]', s.startHour, 0, 23)}'
      '${_selectNum('sestime[startminute]', s.startMinute, 0, 59)}'
      '${_selectNum('sestime[endhour]', s.endHour, 0, 23)}'
      '${_selectNum('sestime[endminute]', s.endMinute, 0, 59)}'
      '<textarea name="sdescription[text]">${s.description}</textarea>'
      '${_hidden('sdescription[format]', '1')}'
      '${_hidden('sdescription[itemid]', '556')}'
      '<input type="checkbox" name="calendarevent" value="1"${s.calendarEvent ? ' checked' : ''}>'
      '<input type="checkbox" name="studentscanmark" value="1"${s.studentsCanMark ? ' checked' : ''}>'
      '<input type="checkbox" name="allowupdatestatus" value="1"${s.allowUpdateStatus ? ' checked' : ''}>'
      '<input type="checkbox" name="autoassignstatus" value="1"${s.autoAssignStatus ? ' checked' : ''}>'
      '<input type="text" name="studentpassword" value="${s.studentPassword}">'
      '<input type="checkbox" name="includeqrcode" value="1"${s.includeQrCode ? ' checked' : ''}>'
      '<input type="checkbox" name="rotateqrcode" value="1"${s.rotateQrCode ? ' checked' : ''}>'
      '<select name="automark">'
      '<option value="0"${s.automark == 0 ? ' selected' : ''}>Deaktiviert</option>'
      '<option value="1"${s.automark == 1 ? ' selected' : ''}>Ja</option>'
      '</select>'
      '<input type="text" name="subnet" value="${s.subnet}">'
      '<input type="checkbox" name="usedefaultsubnet" value="1"${s.useDefaultSubnet ? ' checked' : ''}>'
      '<select name="preventsharedip">'
      '<option value="0"${s.preventSharedIp == 0 ? ' selected' : ''}>Frei</option>'
      '<option value="1"${s.preventSharedIp == 1 ? ' selected' : ''}>Verhindern</option>'
      '</select>'
      '<input type="submit" name="submitbutton" value="Änderungen speichern">'
      '</form>';

  String _preferencesPage() =>
      '<select name="jump">'
      '<option value="$attendancePreferencesPath?id=$_cmid&amp;statusset=0" selected>Statussatz 1</option>'
      '<option value="$attendancePreferencesPath?id=$_cmid&amp;statusset=1">Neuer Statussatz</option>'
      '</select>'
      '<form id="preferencesform" method="post" action="$basis$attendancePreferencesPath">'
      '<table><tbody>'
      '${statuses.asMap().entries.map((e) {
        final i = e.key + 1;
        final st = e.value;
        return '<tr id="statusrow$i">'
            '<td>$i</td>'
            '<td><input type="text" name="acronym[${st.id}]" value="${st.acronym}"></td>'
            '<td><input type="text" name="description[${st.id}]" value="${st.description}"></td>'
            '<td><input type="text" name="grade[${st.id}]" value="${st.grade}"></td>'
            '<td><select name="availability[${st.id}]"><option value="" selected>Immer</option></select>'
            '<input type="text" name="studentavailability[${st.id}]" value=""></td>'
            '<td><input type="checkbox" name="availablebeforesession[${st.id}]"></td>'
            '<td><input type="radio" name="setunmarked" value="${st.id}"${st.setUnmarked ? ' checked' : ''}></td>'
            '<td>'
            '<a href="$basis$attendancePreferencesPath?id=$_cmid&amp;statusid=${st.id}&amp;action=${st.visible ? 3 : 4}&amp;sesskey=${MoodleDoppel.sesskey}">Vis</a>'
            '${st.hasLogs ? '' : '<a href="$basis$attendancePreferencesPath?id=$_cmid&amp;statusid=${st.id}&amp;action=2&amp;sesskey=${MoodleDoppel.sesskey}">Del</a>'}'
            '</td></tr>';
      }).join()}'
      '<tr id="statuslastrow"><td>*</td>'
      '<td><input type="text" name="newacronym" value=""></td>'
      '<td><input type="text" name="newdescription" value=""></td>'
      '<td><input type="text" name="newgrade" value=""></td></tr>'
      '</tbody></table>'
      '${_hidden('id', '$_cmid')}'
      '${_hidden('statusset', '0')}'
      '${_hidden('sesskey', MoodleDoppel.sesskey)}'
      '</form>';
}

class _AttendanceCreationDouble extends MoodleDoppel {
  _AttendanceCreationDouble() {
    seiten['/course/modedit.php'] = (query) =>
        '<form method="post" class="mform" action="$basis/course/modedit.php">'
        '${_hidden('add', 'attendance')}'
        '${_hidden('course', '${MoodleDoppel.kurs}')}'
        '${_hidden('modulename', 'attendance')}'
        '${_hidden('_qf__mod_attendance_mod_form', '1')}'
        '${_hidden('section', query['section']!)}'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '<input type="text" name="name" value="">'
        '<textarea name="introeditor[text]"></textarea>'
        '${_hidden('introeditor[format]', '1')}'
        '${_hidden('introeditor[itemid]', '901')}'
        '<select name="visible">'
        '<option value="0" selected>Verbergen</option>'
        '<option value="1">Anzeigen</option>'
        '</select>'
        '<input type="text" name="subnet" value="">'
        '<input type="submit" name="submitbutton" value="Speichern">'
        '</form>';
    modeditZusatz[_cmid] = () => '<input type="text" name="subnet" value="">';
    formulare['/course/modedit.php'] = SeitenFormular((_, fields) {
      saved = fields.map((k, v) => MapEntry(k, v.last));
      aktivitaet(
        _cmid,
        'attendance',
        saved['name']!,
        sichtbar: saved['visible'] == '1',
      );
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  Map<String, String> saved = {};
}

void main() {
  test('aktivitaet_anlegen creates attendance hidden with Moodle defaults', () async {
    final moodle = _AttendanceCreationDouble();
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final result = await stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'attendance',
      'name': _name,
    });

    expect(result, contains('verified: true'));
    expect(moodle.saved['name'], _name);
    expect(moodle.saved['visible'], '0');
  });

  test('anwesenheit_lesen returns sessions, status set, and hides group names', () async {
    final moodle = _AttendanceDouble();
    moodle.sessions[11] = _SessionRecord(
      id: 11,
      year: 2027,
      month: 2,
      day: 19,
      startHour: 10,
      startMinute: 0,
      endHour: 11,
      endMinute: 30,
      groupId: 7,
      description: '<p>Gruppentermin</p>',
    );
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final raw = await stand.ohneFreigabe('anwesenheit_lesen', {'cmid': _cmid});
    final res = jsonDecode(raw) as Map<String, Object?>;
    final termine = res['termine'] as List;
    expect(termine, hasLength(2));
    expect((termine[0] as Map)['termin'], 10);
    expect((termine[0] as Map)['gruppentermin'], isFalse);
    expect((termine[1] as Map)['termin'], 11);
    expect((termine[1] as Map)['gruppentermin'], isTrue);
    expect(raw, isNot(contains('Geheimer Gruppenname')));

    final status = res['status'] as List;
    expect(status, hasLength(4));
    expect((status[0] as Map)['kuerzel'], 'A');
    expect((status[0] as Map)['punkte'], 2);

    final detailRaw = await stand.ohneFreigabe('anwesenheit_lesen', {
      'cmid': _cmid,
      'termin': 10,
    });
    final detail = jsonDecode(detailRaw) as Map<String, Object?>;
    final single = (detail['termine'] as List).single as Map;
    expect(single['datum'], '2027-02-12');
    expect(single['beginn'], '14:00');
    expect(single['ende'], '16:00');
    expect(single['dauer_minuten'], 120);
    expect(single['aktive_zusatzoptionen'], isEmpty);
  });

  // Visible groups add Moodle's empty group multi-select to the form.
  for (final groups in [0, 2]) {
  test('anwesenheit_termin_setzen adds common session and forces extras off (groupmode $groups)', () async {
    final moodle = _AttendanceDouble(instanceDefaultsOn: true, groupMode: groups);
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final res = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-03-04',
      'beginn': '15:30',
      'dauer_minuten': 90,
      'beschreibung': '<p>Gesamtkonferenz Frühjahr</p>',
    }, ja: true);

    expect(res.antwort, contains('verified: true'));
    final created = moodle.sessions[20]!;
    expect(created.year, 2027);
    expect(created.month, 3);
    expect(created.day, 4);
    expect(created.startHour, 15);
    expect(created.startMinute, 30);
    expect(created.endHour, 17);
    expect(created.endMinute, 0);
    expect(created.calendarEvent, isTrue, reason: 'keeps Moodle default');
    expect(created.studentsCanMark, isFalse);
    expect(created.allowUpdateStatus, isFalse);
    expect(created.autoAssignStatus, isFalse);
    expect(created.studentPassword, isEmpty);
    expect(created.includeQrCode, isFalse);
    expect(created.rotateQrCode, isFalse);
    expect(created.automark, 0);
    expect(created.subnet, isEmpty);
    expect(created.useDefaultSubnet, isFalse);
    expect(created.preventSharedIp, 0);
    expect(moodle.lastSessionPost['sessiontype'], '0');
  });
  }

  test('anwesenheit_termin_setzen updates existing session, preserves active extras, and reports them', () async {
    final moodle = _AttendanceDouble();
    moodle.sessions[10]!
      ..studentsCanMark = true
      ..includeQrCode = true
      ..subnet = '10.0.0.0/8';
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final res = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 10,
      'beginn': '14:30',
      'dauer_minuten': 60,
    }, ja: true);

    expect(res.antwort, contains('verified: true'));
    expect(moodle.sessions[10]!.startHour, 14);
    expect(moodle.sessions[10]!.startMinute, 30);
    expect(moodle.sessions[10]!.endHour, 15);
    expect(moodle.sessions[10]!.endMinute, 30);
    expect(moodle.sessions[10]!.studentsCanMark, isTrue);
    expect(moodle.sessions[10]!.includeQrCode, isTrue);
    expect(moodle.sessions[10]!.subnet, '10.0.0.0/8');
    expect(res.anfrage.punkte.join('\n'), contains('Selbsteintragung'));
    expect(res.anfrage.punkte.join('\n'), contains('QR-Code'));
    expect(res.anfrage.punkte.join('\n'), contains('IP-Bereich'));
    expect(res.antwort, contains('Beibehaltene Zusatzoptionen'));
  });

  test('anwesenheit_termin_setzen rejects separate groups and group sessions', () async {
    final moodle = _AttendanceDouble(groupMode: 1);
    moodle.sessions[11] = _SessionRecord(
      id: 11,
      year: 2027,
      month: 2,
      day: 19,
      startHour: 10,
      startMinute: 0,
      endHour: 11,
      endMinute: 0,
      groupId: 7,
    );
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final addErr = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-03-04',
      'beginn': '15:00',
      'dauer_minuten': 60,
    });
    expect(addErr, contains('Getrennte Gruppen'));

    moodle.groupMode = 2;
    final updErr = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 11,
      'dauer_minuten': 90,
    });
    expect(updErr, contains('Gruppentermin'));
  });

  test('anwesenheit_status_setzen warns and asks at Bestaetigungen.keine when updating existing statuses, and can add a new status', () async {
    final moodle = _AttendanceDouble();
    final stand = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(stand.stoppen);

    final res = await stand.mitFreigabe('anwesenheit_status_setzen', {
      'cmid': _cmid,
      'name': _name,
      'aendern': [
        {'status': 1, 'beschreibung': 'Teilgenommen', 'punkte': 1},
      ],
      'hinzufuegen': {
        'kuerzel': 'D',
        'beschreibung': 'Dienstbefreiung',
        'punkte': 1,
      },
    }, ja: true);

    expect(res.antwort, contains('verified: true'));
    expect(res.anfrage.ab, Bestaetigungen.keine);
    expect(
      res.anfrage.punkte.join('\n'),
      contains('rückwirkend auf bereits erfasste Einträge'),
    );
    expect(moodle.statuses.firstWhere((s) => s.id == 1).description, 'Teilgenommen');
    expect(moodle.statuses.firstWhere((s) => s.id == 1).grade, '1');
    final added = moodle.statuses.firstWhere((s) => s.acronym == 'D');
    expect(added.description, 'Dienstbefreiung');
    expect(added.grade, '1');
  });

  test('a new status above the highest value asks even at Bestaetigungen.keine', () async {
    final stand = await SchreibPruefstand.starten(_AttendanceDouble(), stufe: Bestaetigungen.keine);
    addTearDown(stand.stoppen);

    final res = await stand.mitFreigabe('anwesenheit_status_setzen', {
      'cmid': _cmid,
      'name': _name,
      'hinzufuegen': {'kuerzel': 'X', 'beschreibung': 'Extra', 'punkte': 3},
    }, ja: true);

    expect(res.anfrage.ab, Bestaetigungen.keine);
    expect(res.anfrage.punkte.join('\n'), contains('mehr Punkte als alle bisherigen'));
  });

  test('a status set Moodle only offers as new is refused', () async {
    final stand = await SchreibPruefstand.starten(_AttendanceDouble());
    addTearDown(stand.stoppen);

    final res = await stand.ohneFreigabe('anwesenheit_lesen', {
      'cmid': _cmid,
      'statussatz': 1,
    });

    expect(res, contains('Statussatz 1 gibt es'));
  });

  test('blocked attendance paths stay unreachable', () {
    for (final path in const [
      '/mod/attendance/take.php?id=104&sessionid=10&grouptype=0',
      '/mod/attendance/report.php?id=104',
      '/mod/attendance/export.php?id=104',
    ]) {
      expect(gesperrt(Uri.parse('https://m.example$path')), isTrue, reason: path);
    }
  });
}
