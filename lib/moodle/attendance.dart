import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../freigabe.dart';
import 'elemente.dart' show codeImTextBefunde;
import 'formular.dart';
import 'formular_transport.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'positivliste/attendance.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'sperrliste.dart';

part 'attendance_client.dart';
part 'attendance_session.dart';
part 'attendance_status.dart';

typedef _SessionState = ({
  Formular settings,
  Map<int, _SessionSummary> sessions,
  _SessionEditor editor,
  _SessionEditor? templateEditor,
});

typedef _StatusState = ({
  Formular settings,
  _StatusPage page,
  bool untouched,
});

typedef _ParsedDate = ({int year, int month, int day});
typedef _ParsedTime = ({int hour, int minute});

const _automarkNames = {
  0: 'aus',
  1: 'ja',
  2: 'unmarkiert',
  3: 'abschluss',
};

const _automarkCodes = {
  'aus': 0,
  'ja': 1,
  'unmarkiert': 2,
  'abschluss': 3,
};

const _sharedIpNames = {
  0: 'aus',
  1: 'minuten',
  2: 'dauerhaft',
};

const _sharedIpCodes = {
  'aus': 0,
  'minuten': 1,
  'dauerhaft': 2,
};

const _availabilityNames = {
  '': 'immer',
  '0': 'nie',
  '1': 'minuten',
};

const _availabilityCodes = {
  'immer': '',
  'nie': '0',
  'minuten': '1',
};

String _two(int n) => n.toString().padLeft(2, '0');

_ParsedDate _parseIsoDate(String raw) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (match == null) {
    throw MoodleFehler('datum muss das Format JJJJ-MM-TT haben.');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final check = DateTime.utc(year, month, day);
  if (check.year != year || check.month != month || check.day != day) {
    throw MoodleFehler('datum „$raw“ ist kein gültiges Kalenderdatum.');
  }
  return (year: year, month: month, day: day);
}

_ParsedTime _parseTime(String raw) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
  if (match == null) {
    throw MoodleFehler('beginn muss das Format HH:MM haben.');
  }
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    throw MoodleFehler('beginn „$raw“ ist keine gültige Uhrzeit.');
  }
  return (hour: hour, minute: minute);
}

({int endHour, int endMinute}) _computeEndTime(
  _ParsedTime start,
  int durationMinutes,
) {
  if (durationMinutes < 1) {
    throw MoodleFehler('dauer_minuten muss mindestens 1 sein.');
  }
  final total = start.hour * 60 + start.minute + durationMinutes;
  if (total >= 24 * 60) {
    throw MoodleFehler(
      'Der Termin darf nicht über 23:59 Uhr desselben Tages hinausgehen.',
    );
  }
  return (endHour: total ~/ 60, endMinute: total % 60);
}

typedef _SessionDetails = ({
  String datum,
  String beginn,
  String ende,
  int dauerMinuten,
  String beschreibung,
  int statusSet,
  bool calendarEvent,
  bool absenteeReport,
  bool studentsCanMark,
  bool allowUpdateStatus,
  int earlyOpenSeconds,
  bool autoAssignStatus,
  String studentPassword,
  bool randomPassword,
  bool includeQrCode,
  bool rotateQrCode,
  int automark,
  int automarkCmid,
  bool useDefaultSubnet,
  String subnet,
  int preventSharedIp,
  int? preventSharedIpTime,
});

_SessionDetails _sessionDetailsFromFields(Felder fields) {
  final year = int.parse(wertIn(fields, 'sessiondate[year]')!);
  final month = int.parse(wertIn(fields, 'sessiondate[month]')!);
  final day = int.parse(wertIn(fields, 'sessiondate[day]')!);
  final sh = int.parse(wertIn(fields, 'sestime[starthour]')!);
  final sm = int.parse(wertIn(fields, 'sestime[startminute]')!);
  final eh = int.parse(wertIn(fields, 'sestime[endhour]')!);
  final em = int.parse(wertIn(fields, 'sestime[endminute]')!);
  final duration = (eh * 60 + em) - (sh * 60 + sm);
  final earlyNum = wertIn(fields, 'studentsearlyopentime[number]');
  final earlyUnit = wertIn(fields, 'studentsearlyopentime[timeunit]');
  final earlySeconds = earlyNum != null
      ? (int.tryParse(earlyNum.trim()) ?? 0) *
            (int.tryParse((earlyUnit ?? '1').trim()) ?? 1)
      : (int.tryParse((wertIn(fields, 'studentsearlyopentime') ?? '0').trim()) ??
            0);
  final sharedTimeRaw = (wertIn(fields, 'preventsharediptime') ?? '').trim();
  return (
    datum: '$year-${_two(month)}-${_two(day)}',
    beginn: '${_two(sh)}:${_two(sm)}',
    ende: '${_two(eh)}:${_two(em)}',
    dauerMinuten: duration,
    beschreibung: wertIn(fields, 'sdescription[text]') ?? '',
    statusSet: int.tryParse(wertIn(fields, 'statusset') ?? '0') ?? 0,
    calendarEvent: wertIn(fields, 'calendarevent') == '1',
    absenteeReport: wertIn(fields, 'absenteereport') == '1',
    studentsCanMark: wertIn(fields, 'studentscanmark') == '1',
    allowUpdateStatus: wertIn(fields, 'allowupdatestatus') == '1',
    earlyOpenSeconds: earlySeconds,
    autoAssignStatus: wertIn(fields, 'autoassignstatus') == '1',
    studentPassword: wertIn(fields, 'studentpassword') ?? '',
    randomPassword: wertIn(fields, 'randompassword') == '1',
    includeQrCode: wertIn(fields, 'includeqrcode') == '1',
    rotateQrCode: wertIn(fields, 'rotateqrcode') == '1',
    automark: int.tryParse(wertIn(fields, 'automark') ?? '0') ?? 0,
    automarkCmid: int.tryParse(wertIn(fields, 'automarkcmid') ?? '0') ?? 0,
    useDefaultSubnet: wertIn(fields, 'usedefaultsubnet') == '1',
    subnet: (wertIn(fields, 'subnet') ?? '').trim(),
    preventSharedIp: int.tryParse(wertIn(fields, 'preventsharedip') ?? '0') ?? 0,
    preventSharedIpTime: sharedTimeRaw.isEmpty
        ? null
        : int.tryParse(sharedTimeRaw),
  );
}

String _formatGrade(double value) {
  if (value == value.roundToDouble()) return '${value.round()}';
  final two = value.toStringAsFixed(2);
  return two.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

double _validateGrade(double value, String fieldName) {
  if (value.isNaN || value.isInfinite || value < 0 || value > 999) {
    throw MoodleFehler('$fieldName muss zwischen 0 und 999 liegen.');
  }
  final formatted = _formatGrade(value);
  if (formatted.length > 4) {
    throw MoodleFehler(
      '$fieldName passt nicht in Moodles 4-Zeichen-Punktefeld („$formatted“).',
    );
  }
  return double.parse(formatted);
}

void _validateStatusText(
  String value, {
  required String name,
  required int maxLen,
}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.runes.length > maxLen) {
    throw MoodleFehler('$name muss zwischen 1 und $maxLen Zeichen lang sein.');
  }
  if (RegExp(r'[<>]').hasMatch(trimmed)) {
    throw MoodleFehler('$name darf nur reinen Text enthalten.');
  }
}

void _setCheckbox(Felder fields, String key, bool value) {
  if (value) {
    setze(fields, key, '1');
  } else {
    fields.removeWhere((f) => f.key == key);
  }
}

void _setEarlyOpenSeconds(Felder fields, int seconds) {
  final hasDuration = wertIn(fields, 'studentsearlyopentime[number]') != null;
  if (hasDuration) {
    if (seconds == 0) {
      setze(fields, 'studentsearlyopentime[number]', '0');
      setze(fields, 'studentsearlyopentime[timeunit]', '60');
    } else if (seconds % 60 == 0) {
      setze(fields, 'studentsearlyopentime[number]', '${seconds ~/ 60}');
      setze(fields, 'studentsearlyopentime[timeunit]', '60');
    } else {
      setze(fields, 'studentsearlyopentime[number]', '$seconds');
      setze(fields, 'studentsearlyopentime[timeunit]', '1');
    }
  } else if (wertIn(fields, 'studentsearlyopentime') != null) {
    setze(fields, 'studentsearlyopentime', '$seconds');
  }
}

/// Reads sessions and status definitions of an attendance activity without
/// touching learner logs, attendance lists, reports or exports (A1).
Future<String> readAttendance(
  MoodleZugang moodle,
  int cmid, {
  int? sessionId,
  int statusSet = 0,
}) async {
  final client = _AttendanceClient(moodle, cmid);
  final settings = await client.settings();
  final sessions = await client.listSessions();
  final editor = sessionId == null
      ? null
      : await client.loadSessionForm(
          sessionId: sessionId,
          knownSessions: sessions,
        );
  final statusPage = await client.loadStatuses(statusSet: statusSet);
  final groupMode =
      int.tryParse(wertIn(settings.felder, 'groupmode') ?? '0') ?? 0;
  final activitySubnet = (wertIn(settings.felder, 'subnet') ?? '').trim();

  return jsonEncode({
    'cmid': cmid,
    'name': settings.name,
    'gruppenmodus': groupMode,
    if (activitySubnet.isNotEmpty) 'subnet': activitySubnet,
    if (groupMode == 1)
      'hinweis':
          'Getrennte Gruppen aktiv: Neue Termine brauchen gruppen (Gruppennummern aus gruppierungen_lesen).',
    'termine': [
      for (final s in sessions.values)
        if (sessionId == null || s.id == sessionId)
          {
            'termin': s.id,
            'datum_anzeige': s.dateLabel,
            'zeit_anzeige': s.timeLabel,
            'gruppentermin': s.isGroupSession,
            if (s.groupId != null && s.groupId! > 0) 'gruppe': s.groupId,
            if (!s.editable) 'bearbeitbar': false,
            if (editor == null)
              'beschreibung_text':
                  (html.parseFragment(s.descriptionHtml).text ?? '').trim()
            else
              ...() {
                final d = _sessionDetailsFromFields(editor.fields);
                final effectiveSubnet = d.useDefaultSubnet
                    ? activitySubnet
                    : d.subnet;
                return {
                  'datum': d.datum,
                  'beginn': d.beginn,
                  'ende': d.ende,
                  'dauer_minuten': d.dauerMinuten,
                  'beschreibung': d.beschreibung,
                  'statussatz': d.statusSet,
                  'kalender': d.calendarEvent,
                  if (editor.canAbsenteeReport)
                    'abwesenheitsbericht': d.absenteeReport,
                  'selbsteintragung': editor.frozenSelfMark ?? d.studentsCanMark,
                  'status_aenderbar':
                      editor.frozenAllowUpdate ?? d.allowUpdateStatus,
                  'vorlauf_minuten': d.earlyOpenSeconds ~/ 60,
                  if (d.earlyOpenSeconds % 60 != 0)
                    'vorlauf_sekunden': d.earlyOpenSeconds,
                  'automatische_zuweisung': d.autoAssignStatus,
                  'passwort': d.studentPassword,
                  'qr_code': d.includeQrCode,
                  'qr_code_rotierend': d.rotateQrCode,
                  'automatische_markierung':
                      editor.frozenFields.contains('automark')
                      ? 'eingefroren'
                      : (_automarkNames[d.automark] ?? '${d.automark}'),
                  if (!editor.frozenFields.contains('automark') &&
                      d.automarkCmid > 0)
                    'automatische_markierung_aktivitaet': d.automarkCmid,
                  if (editor.frozenFields.isNotEmpty)
                    'eingefrorene_felder': [...editor.frozenFields]..sort(),
                  'standard_subnet': d.useDefaultSubnet,
                  'subnet': effectiveSubnet,
                  'ip_teilung':
                      _sharedIpNames[d.preventSharedIp] ??
                      '${d.preventSharedIp}',
                  if (d.preventSharedIpTime != null && d.preventSharedIp == 1)
                    'ip_teilung_minuten': d.preventSharedIpTime,
                  'aktive_zusatzoptionen': editor.activeExtras,
                };
              }(),
          },
    ],
    'statussatz': statusPage.statusSet,
    'verfuegbare_statussaetze': statusPage.availableSets,
    'status': [
      for (final st in statusPage.statuses)
        {
          'status': st.id,
          'kuerzel': st.acronym,
          'beschreibung': st.description,
          'punkte': st.grade,
          'sichtbar': st.visible,
          'loeschbar': st.deletable,
          'verfuegbarkeit': _availabilityNames[st.availability] ?? 'immer',
          if (st.availability == '1' &&
              int.tryParse(st.studentAvailability) != null)
            'verfuegbar_minuten': int.parse(st.studentAvailability),
          'vor_termin_verfuegbar': st.availableBeforeSession,
          'automatisch_unmarkiert': st.setUnmarked,
        },
    ],
  });
}

/// Optional session settings beyond date, time and description.
class AttendanceSessionOptions {
  const AttendanceSessionOptions({
    this.statusSet,
    this.calendarEvent,
    this.absenteeReport,
    this.studentsCanMark,
    this.allowUpdateStatus,
    this.earlyOpenMinutes,
    this.autoAssignStatus,
    this.studentPassword,
    this.randomPassword,
    this.includeQrCode,
    this.rotateQrCode,
    this.automark,
    this.automarkCmid,
    this.useDefaultSubnet,
    this.subnet,
    this.preventSharedIp,
    this.preventSharedIpTime,
  });

  final int? statusSet;
  final bool? calendarEvent;
  final bool? absenteeReport;
  final bool? studentsCanMark;
  final bool? allowUpdateStatus;
  final int? earlyOpenMinutes;
  final bool? autoAssignStatus;
  final String? studentPassword;
  final bool? randomPassword;
  final bool? includeQrCode;
  final bool? rotateQrCode;
  final String? automark;
  final int? automarkCmid;
  final bool? useDefaultSubnet;
  final String? subnet;
  final String? preventSharedIp;
  final int? preventSharedIpTime;

  bool get hasAny =>
      statusSet != null ||
      calendarEvent != null ||
      absenteeReport != null ||
      studentsCanMark != null ||
      allowUpdateStatus != null ||
      earlyOpenMinutes != null ||
      autoAssignStatus != null ||
      studentPassword != null ||
      randomPassword != null ||
      includeQrCode != null ||
      rotateQrCode != null ||
      automark != null ||
      automarkCmid != null ||
      useDefaultSubnet != null ||
      subnet != null ||
      preventSharedIp != null ||
      preventSharedIpTime != null;
}

/// Creates one common attendance session (optionally from a template session)
/// or updates an existing common session, with all Moodle session settings.
