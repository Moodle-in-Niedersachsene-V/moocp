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
    this.absenteeReport = true,
    this.studentsCanMark = false,
    this.allowUpdateStatus = false,
    this.earlyOpenSeconds = 0,
    this.autoAssignStatus = false,
    this.studentPassword = '',
    this.includeQrCode = false,
    this.rotateQrCode = false,
    this.automark = 0,
    this.automarkCmid = 0,
    this.subnet = '',
    this.useDefaultSubnet = false,
    this.preventSharedIp = 0,
    this.preventSharedIpTime,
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
  bool absenteeReport;
  bool studentsCanMark;
  bool allowUpdateStatus;
  int earlyOpenSeconds;
  bool autoAssignStatus;
  String studentPassword;
  bool includeQrCode;
  bool rotateQrCode;
  int automark;
  int automarkCmid;
  String subnet;
  bool useDefaultSubnet;
  int preventSharedIp;
  int? preventSharedIpTime;
  bool automarkCompleted = false;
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
  String availability = '';
  String studentAvailability = '';
  bool availableBeforeSession = false;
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
      lastSessionPost = fields.map((k, v) => MapEntry(k, v.join(',')));
      final action = fields['action']!.single;
      if (action == '$attendanceSessionActionAdd') {
        final selfMark = fields['studentscanmark']?.single == '1';
        final rotateQr = selfMark && fields['rotateqrcode']?.single == '1';
        final randomPw =
            selfMark && !rotateQr && fields['randompassword']?.single == '1';
        final earlyNum =
            int.tryParse(fields['studentsearlyopentime[number]']?.single ?? '0') ??
            0;
        final earlyUnit =
            int.tryParse(
              fields['studentsearlyopentime[timeunit]']?.single ?? '1',
            ) ??
            1;
        final useDefSub = fields['usedefaultsubnet']?.single == '1';
        final sharedIp =
            int.tryParse(fields['preventsharedip']?.single ?? '0') ?? 0;
        final sharedTime = int.tryParse(
          fields['preventsharediptime']?.single ?? '',
        );
        final sessionType = fields['sessiontype']?.single ?? '0';
        final targetGroups = sessionType == '1'
            ? (fields['groups[]'] ?? const <String>[])
                  .map(int.parse)
                  .toList()
            : [0];
        for (final gid in targetGroups) {
          final id = nextSessionId++;
          final pw = rotateQr
              ? 'rotpw$id'
              : randomPw
              ? 'randpw$id'
              : (selfMark ? (fields['studentpassword']?.single ?? '') : '');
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
            groupId: gid,
            calendarEvent: fields['calendarevent']?.single == '1',
            absenteeReport: fields['absenteereport']?.single == '1',
            studentsCanMark: selfMark,
            allowUpdateStatus:
                selfMark && fields['allowupdatestatus']?.single == '1',
            earlyOpenSeconds: selfMark ? earlyNum * earlyUnit : 0,
            autoAssignStatus:
                selfMark && fields['autoassignstatus']?.single == '1',
            studentPassword: pw,
            includeQrCode:
                selfMark && !rotateQr && fields['includeqrcode']?.single == '1',
            rotateQrCode: rotateQr,
            automark: int.tryParse(fields['automark']?.single ?? '0') ?? 0,
            automarkCmid:
                int.tryParse(fields['automarkcmid']?.single ?? '0') ?? 0,
            subnet: useDefSub ? '' : (fields['subnet']?.single ?? ''),
            useDefaultSubnet: useDefSub,
            preventSharedIp: sharedIp,
            preventSharedIpTime: sharedIp == 1 ? sharedTime : null,
          );
        }
      } else if (action == '$attendanceSessionActionUpdate') {
        final sid = int.parse(fields['sessionid']!.single);
        final rec = sessions[sid]!;
        // Frozen fields keep their existing values in Moodle's moodleform.
        final selfMark = rec.automarkCompleted
            ? rec.studentsCanMark
            : fields['studentscanmark']?.single == '1';
        final allowUpd = rec.automarkCompleted
            ? rec.allowUpdateStatus
            : (selfMark && fields['allowupdatestatus']?.single == '1');
        final rotateQr = selfMark && fields['rotateqrcode']?.single == '1';
        final earlyNum =
            int.tryParse(fields['studentsearlyopentime[number]']?.single ?? '0') ??
            0;
        final earlyUnit =
            int.tryParse(
              fields['studentsearlyopentime[timeunit]']?.single ?? '1',
            ) ??
            1;
        final useDefSub = fields['usedefaultsubnet']?.single == '1';
        final sharedIp =
            int.tryParse(fields['preventsharedip']?.single ?? '0') ?? 0;
        final sharedTime = int.tryParse(
          fields['preventsharediptime']?.single ?? '',
        );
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
          ..absenteeReport = fields['absenteereport']?.single == '1'
          ..studentsCanMark = selfMark
          ..allowUpdateStatus = allowUpd
          ..earlyOpenSeconds = earlyNum * earlyUnit
          ..autoAssignStatus = fields['autoassignstatus']?.single == '1'
          ..studentPassword = rotateQr
              ? 'rotpw$sid'
              : (selfMark ? (fields['studentpassword']?.single ?? '') : '')
          ..includeQrCode =
              selfMark && !rotateQr && fields['includeqrcode']?.single == '1'
          ..rotateQrCode = rotateQr
          ..automark = rec.automarkCompleted
              ? rec.automark
              : (int.tryParse(fields['automark']?.single ?? '0') ?? 0)
          ..automarkCmid = rec.automarkCompleted
              ? rec.automarkCmid
              : (int.tryParse(fields['automarkcmid']?.single ?? '0') ?? 0)
          ..subnet = useDefSub ? '' : (fields['subnet']?.single ?? '')
          ..useDefaultSubnet = useDefSub
          ..preventSharedIp = sharedIp
          ..preventSharedIpTime = sharedIp == 1 ? sharedTime : null;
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
        final unmarked = int.tryParse(fields['setunmarked']?.single ?? '');
        for (final st in statuses) {
          final avail = fields['availability[${st.id}]']?.single ?? '';
          final stuAvail =
              fields['studentavailability[${st.id}]']?.single ?? '';
          st
            ..acronym = fields['acronym[${st.id}]']!.single
            ..description = fields['description[${st.id}]']!.single
            ..grade = fields['grade[${st.id}]']!.single
            ..availability = avail
            ..studentAvailability = avail == '0'
                ? '0'
                : (avail.isEmpty ? '' : stuAvail)
            ..availableBeforeSession =
                fields['availablebeforesession[${st.id}]']?.single == 'on'
            ..setUnmarked = unmarked == st.id;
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
      } else if (action == '$attendanceStatusActionDelete') {
        expect(fields['confirm']?.single, '1');
        final sid = int.parse(fields['statusid']!.single);
        statuses.removeWhere((st) => st.id == sid);
      } else if (action == '$attendanceStatusActionHide') {
        final sid = int.parse(fields['statusid']!.single);
        statuses.firstWhere((st) => st.id == sid)
          ..visible = false
          // Mirror mod_attendance/locallib.php:559-565 (hide resets both).
          ..availableBeforeSession = false
          ..setUnmarked = false;
      } else if (action == '$attendanceStatusActionShow') {
        final sid = int.parse(fields['statusid']!.single);
        statuses.firstWhere((st) => st.id == sid)
          ..visible = true
          ..availableBeforeSession = false
          ..setUnmarked = false;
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
        '${groupMode == 1 || groupMode == 2 ? '${_hidden('groups', '_qf__force_multiselect_submission')}<select name="groups[]" multiple><option value="7">Geheimer Gruppenname A</option><option value="8">Geheimer Gruppenname B</option></select>' : ''}'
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
        '<input type="checkbox" name="absenteereport" value="1" checked>'
        '<input type="checkbox" name="addmultiply" value="1">'
        '<input type="checkbox" name="studentscanmark" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="allowupdatestatus" value="1"${on ? ' checked' : ''}>'
        '<input type="text" name="studentsearlyopentime[number]" value="0">'
        '<select name="studentsearlyopentime[timeunit]"><option value="60" selected>Minuten</option><option value="1">Sekunden</option></select>'
        '<input type="checkbox" name="autoassignstatus" value="1"${on ? ' checked' : ''}>'
        '<input type="text" name="studentpassword" value="${on ? 'instanzpw' : ''}">'
        '<input type="checkbox" name="randompassword" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="includeqrcode" value="1"${on ? ' checked' : ''}>'
        '<input type="checkbox" name="rotateqrcode" value="1"${on ? ' checked' : ''}>'
        '<select name="automark">'
        '<option value="0"${!on ? ' selected' : ''}>Deaktiviert</option>'
        '<option value="1"${on ? ' selected' : ''}>Ja</option>'
        '<option value="2">Unmarkiert</option>'
        '<option value="3">Abschluss</option>'
        '</select>'
        '<select name="automarkcmid"><option value="0" selected>Keine</option><option value="55">Test</option></select>'
        '<input type="text" name="subnet" value="${on ? '10.0.0.0/8' : ''}">'
        '<input type="checkbox" name="usedefaultsubnet" value="1" checked>'
        '<select name="preventsharedip">'
        '<option value="0"${!on ? ' selected' : ''}>Frei</option>'
        '<option value="1"${on ? ' selected' : ''}>Minuten</option>'
        '<option value="2">Dauerhaft</option>'
        '</select>'
        '<input type="text" name="preventsharediptime" value="">'
        '<input type="submit" name="submitbutton" value="Hinzufügen">'
        '</form>';
  }

  String _updateSessionForm(_SessionRecord s) {
    final earlyMins = s.earlyOpenSeconds ~/ 60;
    final useDefSub = s.subnet.isEmpty;
    return '<form action="$basis$attendanceSessionsPath" method="post" class="mform">'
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
        '<input type="checkbox" name="absenteereport" value="1"${s.absenteeReport ? ' checked' : ''}>'
        '<input type="checkbox" name="studentscanmark" value="1"${s.automarkCompleted ? ' disabled' : ''}${s.studentsCanMark ? ' checked' : ''}>'
        '<input type="checkbox" name="allowupdatestatus" value="1"${s.automarkCompleted ? ' disabled' : ''}${s.allowUpdateStatus ? ' checked' : ''}>'
        '<input type="text" name="studentsearlyopentime[number]" value="$earlyMins">'
        '<select name="studentsearlyopentime[timeunit]"><option value="60" selected>Minuten</option><option value="1">Sekunden</option></select>'
        '<input type="checkbox" name="autoassignstatus" value="1"${s.autoAssignStatus ? ' checked' : ''}>'
        '<input type="text" name="studentpassword" value="${s.studentPassword}">'
        '<input type="checkbox" name="includeqrcode" value="1"${s.includeQrCode ? ' checked' : ''}>'
        '<input type="checkbox" name="rotateqrcode" value="1"${s.rotateQrCode ? ' checked' : ''}>'
        '${s.automarkCompleted ? '<div id="fitem_id_automark">Ja</div>' : '<select name="automark"><option value="0"${s.automark == 0 ? ' selected' : ''}>Deaktiviert</option><option value="1"${s.automark == 1 ? ' selected' : ''}>Ja</option><option value="2"${s.automark == 2 ? ' selected' : ''}>Unmarkiert</option><option value="3"${s.automark == 3 ? ' selected' : ''}>Abschluss</option></select><select name="automarkcmid"><option value="0"${s.automarkCmid == 0 ? ' selected' : ''}>Keine</option><option value="55"${s.automarkCmid == 55 ? ' selected' : ''}>Test</option></select>'}'
        '<input type="text" name="subnet" value="${s.subnet}">'
        '<input type="checkbox" name="usedefaultsubnet" value="1"${useDefSub ? ' checked' : ''}>'
        '<select name="preventsharedip">'
        '<option value="0"${s.preventSharedIp == 0 ? ' selected' : ''}>Frei</option>'
        '<option value="1"${s.preventSharedIp == 1 ? ' selected' : ''}>Minuten</option>'
        '<option value="2"${s.preventSharedIp == 2 ? ' selected' : ''}>Dauerhaft</option>'
        '</select>'
        '<input type="text" name="preventsharediptime" value="${s.preventSharedIpTime ?? ''}">'
        '<input type="submit" name="submitbutton" value="Änderungen speichern">'
        '</form>';
  }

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
            '<td><select name="availability[${st.id}]">'
            '<option value=""${st.availability == '' ? ' selected' : ''}>Immer</option>'
            '<option value="0"${st.availability == '0' ? ' selected' : ''}>Nie</option>'
            '<option value="1"${st.availability == '1' ? ' selected' : ''}>Minuten</option>'
            '</select>'
            '<input type="text" name="studentavailability[${st.id}]" value="${st.studentAvailability}"></td>'
            '<td><input type="checkbox" name="availablebeforesession[${st.id}]"${st.availableBeforeSession ? ' checked' : ''}></td>'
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
  });

  test('anwesenheit_termin_setzen sets all session options (QR, password, automark, subnet, shared IP) and verifies readback', () async {
    final moodle = _AttendanceDouble();
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final res = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-04-10',
      'beginn': '13:00',
      'dauer_minuten': 90,
      'kalender': false,
      'abwesenheitsbericht': false,
      'selbsteintragung': true,
      'status_aenderbar': true,
      'vorlauf_minuten': 15,
      'automatische_zuweisung': true,
      'passwort': 'konf2027',
      'qr_code': true,
      'automatische_markierung': 'unmarkiert',
      'subnet': '192.168.10.0/24',
      'ip_teilung': 'minuten',
      'ip_teilung_minuten': 30,
    }, ja: true);

    expect(res.antwort, contains('verified: true'));
    final created = moodle.sessions[20]!;
    expect(created.calendarEvent, isFalse);
    expect(created.absenteeReport, isFalse);
    expect(created.studentsCanMark, isTrue);
    expect(created.allowUpdateStatus, isTrue);
    expect(created.earlyOpenSeconds, 900);
    expect(created.autoAssignStatus, isTrue);
    expect(created.studentPassword, 'konf2027');
    expect(created.includeQrCode, isTrue);
    expect(created.automark, 2);
    expect(created.subnet, '192.168.10.0/24');
    expect(created.preventSharedIp, 1);
    expect(created.preventSharedIpTime, 30);

    final detailRaw = await stand.ohneFreigabe('anwesenheit_lesen', {
      'cmid': _cmid,
      'termin': 20,
    });
    final single =
        ((jsonDecode(detailRaw) as Map)['termine'] as List).single as Map;
    expect(single['passwort'], 'konf2027');
    expect(single['qr_code'], isTrue);
    expect(single['vorlauf_minuten'], 15);
    expect(single['automatische_markierung'], 'unmarkiert');
    expect(single['subnet'], '192.168.10.0/24');
    expect(single['ip_teilung'], 'minuten');
    expect(single['ip_teilung_minuten'], 30);
  });

  test('anwesenheit_termin_setzen supports rotating QR code and template session (vorlage_termin)', () async {
    final moodle = _AttendanceDouble();
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    // 1. Create conference session with rotating QR code.
    final qrRes = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-05-05',
      'beginn': '14:00',
      'dauer_minuten': 120,
      'beschreibung': '<p>Gesamtkonferenz</p>',
      'selbsteintragung': true,
      'qr_code_rotierend': true,
    }, ja: true);
    expect(qrRes.antwort, contains('verified: true'));
    expect(qrRes.antwort, contains('Erzeugtes Passwort: rotpw20'));
    expect(moodle.sessions[20]!.rotateQrCode, isTrue);

    // 2. Create next session using session 20 as template (only datum needed).
    final tplRes = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'vorlage_termin': 20,
      'datum': '2027-06-02',
    }, ja: true);
    expect(tplRes.antwort, contains('verified: true'));
    expect(tplRes.anfrage.punkte.join('\n'), contains('Vorlage: Termin Nr. 20'));
    final copied = moodle.sessions[21]!;
    expect(copied.year, 2027);
    expect(copied.month, 6);
    expect(copied.day, 2);
    expect(copied.startHour, 14);
    expect(copied.endHour, 16);
    expect(copied.description, '<p>Gesamtkonferenz</p>');
    expect(copied.studentsCanMark, isTrue);
    expect(copied.rotateQrCode, isTrue);
    expect(copied.studentPassword, 'rotpw21');
  });

  test('anwesenheit_termin_setzen rejects inconsistent session options', () async {
    final stand = await SchreibPruefstand.starten(_AttendanceDouble());
    addTearDown(stand.stoppen);

    final noSelf = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-05-05',
      'beginn': '14:00',
      'dauer_minuten': 60,
      'qr_code': true,
    });
    expect(noSelf, contains('selbsteintragung: true'));

    final rotConflict = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-05-05',
      'beginn': '14:00',
      'dauer_minuten': 60,
      'selbsteintragung': true,
      'qr_code_rotierend': true,
      'passwort': 'abc',
    });
    expect(rotConflict, contains('qr_code_rotierend'));
  });

  test('anwesenheit_termin_setzen rejects implicit password override when existing session has rotateqrcode', () async {
    final moodle = _AttendanceDouble();
    moodle.sessions[10]!
      ..studentsCanMark = true
      ..rotateQrCode = true
      ..studentPassword = 'rotpw10';
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    final err = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 10,
      'passwort': 'festes-pw',
    });
    expect(err, contains('qr_code_rotierend: false'));
  });

  test('anwesenheit_termin_setzen preserves self-marking options when Moodle hardFreezes fields after automark', () async {
    final moodle = _AttendanceDouble();
    moodle.sessions[10]!
      ..studentsCanMark = true
      ..allowUpdateStatus = true
      ..earlyOpenSeconds = 600
      ..autoAssignStatus = true
      ..studentPassword = 'konf2027'
      ..includeQrCode = true
      ..automark = 1
      ..automarkCompleted = true;
    final stand = await SchreibPruefstand.starten(moodle);
    addTearDown(stand.stoppen);

    // Updating description must preserve password, QR, early open and autoassign.
    final res = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 10,
      'beschreibung': '<p>Korrigiert</p>',
    }, ja: true);
    expect(res.antwort, contains('verified: true'));
    expect(moodle.sessions[10]!.description, '<p>Korrigiert</p>');
    expect(moodle.sessions[10]!.studentPassword, 'konf2027');
    expect(moodle.sessions[10]!.includeQrCode, isTrue);
    expect(moodle.sessions[10]!.earlyOpenSeconds, 600);
    expect(moodle.sessions[10]!.autoAssignStatus, isTrue);

    // Trying to change a frozen field is refused cleanly.
    final frozenErr = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 10,
      'selbsteintragung': false,
    });
    expect(frozenErr, contains('eingefroren'));

    // Reading a frozen session reports effective self-marking and frozen automark.
    final frozenRead = jsonDecode(
      await stand.ohneFreigabe('anwesenheit_lesen', {
        'cmid': _cmid,
        'termin': 10,
      }),
    ) as Map;
    final frozenSession = (frozenRead['termine'] as List).single as Map;
    expect(frozenSession['selbsteintragung'], isTrue);
    expect(frozenSession['automatische_markierung'], 'eingefroren');

    // Using a frozen session as template requires explicit automatische_markierung.
    final tplMissing = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'vorlage_termin': 10,
      'datum': '2027-07-01',
    });
    expect(tplMissing, contains('automatische_markierung'));

    final tplOk = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'vorlage_termin': 10,
      'datum': '2027-07-01',
      'automatische_markierung': 'ja',
    }, ja: true);
    expect(tplOk.antwort, contains('verified: true'));
    expect(moodle.sessions[20]!.studentsCanMark, isTrue);
    expect(moodle.sessions[20]!.automark, 1);
  });

  test('anwesenheit_status_setzen updates availability, setunmarked, visibility, and deletes unused status (always asks)', () async {
    final moodle = _AttendanceDouble();
    final stand = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(stand.stoppen);

    // Update availability, availableBeforeSession, setUnmarked and hide status 2.
    final upd = await stand.mitFreigabe('anwesenheit_status_setzen', {
      'cmid': _cmid,
      'name': _name,
      'aendern': [
        {
          'status': 2,
          'verfuegbarkeit': 'minuten',
          'verfuegbar_minuten': 15,
          'vor_termin_verfuegbar': true,
          'automatisch_unmarkiert': true,
          'sichtbar': false,
        },
      ],
    }, ja: true);
    expect(upd.antwort, contains('verified: true'));
    final st2 = moodle.statuses.firstWhere((s) => s.id == 2);
    expect(st2.availability, '1');
    expect(st2.studentAvailability, '15');
    expect(st2.availableBeforeSession, isTrue);
    expect(st2.setUnmarked, isTrue);
    expect(st2.visible, isFalse);

    // Deleting a status with logs is refused before asking.
    final delLogs = await stand.ohneFreigabe('anwesenheit_status_setzen', {
      'cmid': _cmid,
      'name': _name,
      'loeschen': 1,
    });
    expect(delLogs, contains('erfasste Einträge'));

    // Deleting an unused status asks at Bestaetigungen.keine and verifies removal.
    final delOk = await stand.mitFreigabe('anwesenheit_status_setzen', {
      'cmid': _cmid,
      'name': _name,
      'loeschen': 3,
    }, ja: true);
    expect(delOk.anfrage.ab, Bestaetigungen.keine);
    expect(delOk.antwort, contains('verified: true'));
    expect(moodle.statuses.any((s) => s.id == 3), isFalse);
  });

  test('anwesenheit_termin_setzen supports group sessions (add & update) and validates groupmode (#887)', () async {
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

    // Separate groups requires gruppen.
    final missingGroups = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'datum': '2027-03-04',
      'beginn': '15:00',
      'dauer_minuten': 60,
    });
    expect(missingGroups, contains('Getrennte Gruppen'));
    expect(missingGroups, contains('gruppen'));

    // Adding group sessions for groups 7 and 8 creates two verified sessions.
    final addGroups = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'gruppen': [7, 8],
      'datum': '2027-03-04',
      'beginn': '15:00',
      'dauer_minuten': 60,
      'selbsteintragung': true,
      'qr_code': true,
    }, ja: true);
    expect(addGroups.antwort, contains('verified: true'));
    expect(addGroups.antwort, contains('2 Gruppentermine'));
    expect(moodle.sessions[20]!.groupId, 7);
    expect(moodle.sessions[21]!.groupId, 8);
    expect(moodle.sessions[20]!.includeQrCode, isTrue);
    expect(moodle.sessions[21]!.includeQrCode, isTrue);

    // Reading back shows group IDs without leaking group names.
    final readRaw = await stand.ohneFreigabe('anwesenheit_lesen', {'cmid': _cmid});
    expect(readRaw, isNot(contains('Geheimer Gruppenname')));
    final readList = (jsonDecode(readRaw) as Map)['termine'] as List;
    final s20 = readList.cast<Map>().firstWhere((t) => t['termin'] == 20);
    expect(s20['gruppentermin'], isTrue);
    expect(s20['gruppe'], 7);

    // Updating an existing group session works and verifies readback.
    final updGroup = await stand.mitFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'termin': 11,
      'dauer_minuten': 90,
    }, ja: true);
    expect(updGroup.antwort, contains('verified: true'));
    expect(moodle.sessions[11]!.endHour, 11);
    expect(moodle.sessions[11]!.endMinute, 30);

    // Passing gruppen in groupmode 0 (no groups) is refused.
    moodle.groupMode = 0;
    final noGroupsErr = await stand.ohneFreigabe('anwesenheit_termin_setzen', {
      'cmid': _cmid,
      'name': _name,
      'gruppen': [7],
      'datum': '2027-03-11',
      'beginn': '15:00',
      'dauer_minuten': 60,
    });
    expect(noGroupsErr, contains('Keine Gruppen'));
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
