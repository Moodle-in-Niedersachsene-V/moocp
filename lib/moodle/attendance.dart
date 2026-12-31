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
          'Getrennte Gruppen aktiv: Neue Termine werden über moocp abgelehnt (nur gemeinsame Termine).',
    'termine': [
      for (final s in sessions.values)
        if (sessionId == null || s.id == sessionId)
          {
            'termin': s.id,
            'datum_anzeige': s.dateLabel,
            'zeit_anzeige': s.timeLabel,
            'gruppentermin': s.isGroupSession,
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
                  'abwesenheitsbericht': d.absenteeReport,
                  'selbsteintragung': d.studentsCanMark,
                  'status_aenderbar': d.allowUpdateStatus,
                  'vorlauf_minuten': d.earlyOpenSeconds ~/ 60,
                  if (d.earlyOpenSeconds % 60 != 0)
                    'vorlauf_sekunden': d.earlyOpenSeconds,
                  'automatische_zuweisung': d.autoAssignStatus,
                  'passwort': d.studentPassword,
                  'qr_code': d.includeQrCode,
                  'qr_code_rotierend': d.rotateQrCode,
                  'automatische_markierung':
                      _automarkNames[d.automark] ?? '${d.automark}',
                  if (d.automarkCmid > 0)
                    'automatische_markierung_aktivitaet': d.automarkCmid,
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
Future<String> writeAttendanceSession(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int? sessionId,
  int? templateSessionId,
  String? date,
  String? startTime,
  int? durationMinutes,
  String? description,
  AttendanceSessionOptions options = const AttendanceSessionOptions(),
}) async {
  if (sessionId != null && templateSessionId != null) {
    throw MoodleFehler(
      'vorlage_termin lässt sich nur beim Anlegen eines neuen Termins angeben (nicht zusammen mit termin).',
    );
  }
  if (sessionId == null && date == null) {
    throw MoodleFehler('Ein neuer Termin braucht datum (JJJJ-MM-TT).');
  }
  if (sessionId == null &&
      templateSessionId == null &&
      (startTime == null || durationMinutes == null)) {
    throw MoodleFehler(
      'Ein neuer Termin ohne vorlage_termin braucht datum (JJJJ-MM-TT), beginn (HH:MM) und dauer_minuten.',
    );
  }
  if (sessionId != null && sessionId < 1) {
    throw MoodleFehler('termin muss eine positive Nummer sein.');
  }
  if (templateSessionId != null && templateSessionId < 1) {
    throw MoodleFehler('vorlage_termin muss eine positive Nummer sein.');
  }
  if (sessionId != null &&
      date == null &&
      startTime == null &&
      durationMinutes == null &&
      description == null &&
      !options.hasAny) {
    throw MoodleFehler(
      'Mindestens eine Angabe zum Ändern (z. B. datum, beginn, dauer_minuten, beschreibung oder eine Terminoption) angeben.',
    );
  }
  if (sessionId != null && options.statusSet != null) {
    throw MoodleFehler(
      'statussatz lässt sich nur beim Anlegen eines Termins wählen.',
    );
  }
  if (sessionId != null && options.randomPassword == true) {
    throw MoodleFehler(
      'zufallspasswort ist nur beim Anlegen eines Termins verfügbar.',
    );
  }
  final parsedDate = date == null ? null : _parseIsoDate(date);
  final parsedStart = startTime == null ? null : _parseTime(startTime);
  if (durationMinutes != null && durationMinutes < 1) {
    throw MoodleFehler('dauer_minuten muss mindestens 1 sein.');
  }
  if (parsedStart != null && durationMinutes != null) {
    _computeEndTime(parsedStart, durationMinutes);
  }
  if (options.earlyOpenMinutes != null && options.earlyOpenMinutes! < 0) {
    throw MoodleFehler('vorlauf_minuten darf nicht negativ sein.');
  }
  if (options.statusSet != null && options.statusSet! < 0) {
    throw MoodleFehler('statussatz darf nicht negativ sein.');
  }
  final automarkCode = options.automark == null
      ? null
      : _automarkCodes[options.automark!.trim().toLowerCase()];
  if (options.automark != null && automarkCode == null) {
    throw MoodleFehler(
      'automatische_markierung muss aus, ja, unmarkiert oder abschluss sein.',
    );
  }
  final sharedIpCode = options.preventSharedIp == null
      ? null
      : _sharedIpCodes[options.preventSharedIp!.trim().toLowerCase()];
  if (options.preventSharedIp != null && sharedIpCode == null) {
    throw MoodleFehler(
      'ip_teilung muss aus, minuten oder dauerhaft sein.',
    );
  }
  if (options.preventSharedIpTime != null && options.preventSharedIpTime! < 1) {
    throw MoodleFehler('ip_teilung_minuten muss mindestens 1 sein.');
  }
  if (options.automarkCmid != null && options.automarkCmid! < 1) {
    throw MoodleFehler(
      'automatische_markierung_aktivitaet muss eine positive cmid sein.',
    );
  }
  if (options.studentPassword != null &&
      options.studentPassword!.runes.length > 50) {
    throw MoodleFehler('passwort darf höchstens 50 Zeichen lang sein.');
  }
  if (options.randomPassword == true &&
      (options.studentPassword ?? '').isNotEmpty) {
    throw MoodleFehler(
      'Entweder passwort oder zufallspasswort angeben, nicht beides.',
    );
  }
  if (options.rotateQrCode == true &&
      ((options.studentPassword ?? '').isNotEmpty ||
          options.randomPassword == true ||
          options.includeQrCode == true)) {
    throw MoodleFehler(
      'qr_code_rotierend erzeugt Passwort und QR-Code selbst und lässt sich nicht mit passwort, zufallspasswort oder qr_code kombinieren.',
    );
  }
  if (options.useDefaultSubnet == true && (options.subnet ?? '').isNotEmpty) {
    throw MoodleFehler(
      'Entweder standard_subnet: true oder ein eigenes subnet angeben, nicht beides.',
    );
  }
  if (description != null &&
      (codeImTextBefunde({'sdescription': description}).isNotEmpty ||
          html.parseFragment(description).querySelector('iframe') != null ||
          description.contains('@@PLUGINFILE@@') ||
          description.contains('@@ELEMENT@@'))) {
    throw MoodleFehler(
      'Die Terminbeschreibung muss HTML ohne ausführbaren Code, Rahmen oder Dateiplatzhalter sein.',
    );
  }

  final client = _AttendanceClient(moodle, cmid);

  Future<_SessionState> readState() async {
    final settings = await client.settings();
    final groupMode =
        int.tryParse(wertIn(settings.felder, 'groupmode') ?? '0') ?? 0;
    if (sessionId == null && groupMode == 1) {
      throw MoodleFehler(
        'Die Anwesenheit steht auf „Getrennte Gruppen“. moocp legt nur gemeinsame Termine an.',
      );
    }
    final sessions = await client.listSessions();
    if (sessionId != null) {
      final summary = sessions[sessionId];
      if (summary == null) {
        throw MoodleFehler(
          'Termin $sessionId steht nicht in der Terminliste von cmid $cmid.',
        );
      }
      if (summary.isGroupSession) {
        throw MoodleFehler(
          'Termin $sessionId ist ein Gruppentermin oder in Moodle nicht bearbeitbar. moocp ändert nur gemeinsame Termine.',
        );
      }
    }
    _SessionEditor? templateEditor;
    if (templateSessionId != null) {
      final templateSummary = sessions[templateSessionId];
      if (templateSummary == null) {
        throw MoodleFehler(
          'Vorlagetermin $templateSessionId steht nicht in der Terminliste von cmid $cmid.',
        );
      }
      templateEditor = await client.loadSessionForm(
        sessionId: templateSessionId,
        knownSessions: sessions,
      );
    }
    final editor = await client.loadSessionForm(
      sessionId: sessionId,
      knownSessions: sessions,
    );
    if (editor.isGroupSession) {
      throw MoodleFehler('moocp legt und ändert nur gemeinsame Termine.');
    }
    return (
      settings: settings,
      sessions: sessions,
      editor: editor,
      templateEditor: templateEditor,
    );
  }

  Felder buildWantedFields(_SessionState state) {
    final editor = state.editor;
    final fields = [...editor.fields];
    final current = _sessionDetailsFromFields(fields);
    final template = state.templateEditor == null
        ? null
        : _sessionDetailsFromFields(state.templateEditor!.fields);
    final base = template ?? current;

    final targetDate = parsedDate ?? _parseIsoDate(current.datum);
    final targetStart = parsedStart ?? _parseTime(base.beginn);
    final targetDuration = durationMinutes ?? base.dauerMinuten;
    final targetEnd = _computeEndTime(targetStart, targetDuration);

    setze(fields, 'sessiondate[year]', '${targetDate.year}');
    setze(fields, 'sessiondate[month]', '${targetDate.month}');
    setze(fields, 'sessiondate[day]', '${targetDate.day}');
    setze(fields, 'sestime[starthour]', '${targetStart.hour}');
    setze(fields, 'sestime[startminute]', '${targetStart.minute}');
    setze(fields, 'sestime[endhour]', '${targetEnd.endHour}');
    setze(fields, 'sestime[endminute]', '${targetEnd.endMinute}');
    if (description != null) {
      setze(fields, 'sdescription[text]', description);
    } else if (template != null) {
      setze(fields, 'sdescription[text]', template.beschreibung);
    }

    if (sessionId == null) {
      // Single common session; clear series controls.
      setze(fields, 'sessiontype', '0');
      fields.removeWhere(
        (f) => const {
          'addmultiply',
          'sdays[Mon]',
          'sdays[Tue]',
          'sdays[Wed]',
          'sdays[Thu]',
          'sdays[Fri]',
          'sdays[Sat]',
          'sdays[Sun]',
        }.contains(f.key),
      );
    }

    // Starting values for options:
    // - Update: keep current session values.
    // - Add with template: copy template session values.
    // - Add without template: safe defaults (extras OFF; calendar/absentee
    //   follow Moodle's form defaults).
    final startCalendar = template != null
        ? template.calendarEvent
        : current.calendarEvent;
    final startAbsentee = template != null
        ? template.absenteeReport
        : current.absenteeReport;
    final startStatusSet = template != null
        ? template.statusSet
        : current.statusSet;
    final startSelfMark = sessionId != null
        ? current.studentsCanMark
        : (template?.studentsCanMark ?? false);
    final startAllowUpdate = sessionId != null
        ? current.allowUpdateStatus
        : (template?.allowUpdateStatus ?? false);
    final startEarlySec = sessionId != null
        ? current.earlyOpenSeconds
        : (template?.earlyOpenSeconds ?? 0);
    final startAutoAssign = sessionId != null
        ? current.autoAssignStatus
        : (template?.autoAssignStatus ?? false);
    final startRotateQr = sessionId != null
        ? current.rotateQrCode
        : (template?.rotateQrCode ?? false);
    final startIncludeQr = sessionId != null
        ? current.includeQrCode
        : (template?.includeQrCode ?? false);
    final startPassword = sessionId != null
        ? current.studentPassword
        : (template != null && !template.rotateQrCode
              ? template.studentPassword
              : '');
    final startAutomark = sessionId != null
        ? current.automark
        : (template?.automark ?? 0);
    final startAutomarkCmid = sessionId != null
        ? current.automarkCmid
        : (template?.automarkCmid ?? 0);
    final startUseDefaultSubnet = sessionId != null
        ? current.useDefaultSubnet
        : (template?.useDefaultSubnet ?? false);
    final startSubnet = sessionId != null
        ? current.subnet
        : (template?.subnet ?? '');
    final startSharedIp = sessionId != null
        ? current.preventSharedIp
        : (template?.preventSharedIp ?? 0);
    final startSharedIpTime = sessionId != null
        ? current.preventSharedIpTime
        : template?.preventSharedIpTime;

    // Resolve target values.
    final wantStatusSet = options.statusSet ?? startStatusSet;
    final wantCalendar = options.calendarEvent ?? startCalendar;
    final wantAbsentee = options.absenteeReport ?? startAbsentee;
    final wantSelfMark = options.studentsCanMark ?? startSelfMark;
    final wantRotateQr = wantSelfMark
        ? (options.rotateQrCode ?? startRotateQr)
        : false;
    final wantRandomPw =
        wantSelfMark && !wantRotateQr && (options.randomPassword ?? false);
    final wantIncludeQr = wantSelfMark && !wantRotateQr
        ? (options.includeQrCode ?? startIncludeQr)
        : false;
    final wantPassword = wantSelfMark && !wantRotateQr && !wantRandomPw
        ? (options.studentPassword ?? startPassword)
        : '';
    final wantAllowUpdate = wantSelfMark
        ? (options.allowUpdateStatus ?? startAllowUpdate)
        : false;
    final wantAutoAssign = wantSelfMark
        ? (options.autoAssignStatus ?? startAutoAssign)
        : false;
    final wantEarlySec = wantSelfMark
        ? (options.earlyOpenMinutes != null
              ? options.earlyOpenMinutes! * 60
              : startEarlySec)
        : 0;
    final wantAutomark = automarkCode ?? startAutomark;
    final wantAutomarkCmid = wantAutomark == 3
        ? (options.automarkCmid ?? startAutomarkCmid)
        : 0;
    final bool wantUseDefaultSubnet;
    final String wantSubnet;
    if (options.useDefaultSubnet != null) {
      wantUseDefaultSubnet = options.useDefaultSubnet!;
      wantSubnet = wantUseDefaultSubnet ? '' : (options.subnet ?? startSubnet);
    } else if (options.subnet != null) {
      wantUseDefaultSubnet = false;
      wantSubnet = options.subnet!.trim();
    } else {
      wantUseDefaultSubnet = startUseDefaultSubnet;
      wantSubnet = startSubnet;
    }
    final wantSharedIp = sharedIpCode ?? startSharedIp;
    final wantSharedIpTime = wantSharedIp == 1
        ? (options.preventSharedIpTime ?? startSharedIpTime)
        : null;

    // Validate option consistency & instance support.
    if (!wantSelfMark &&
        (options.allowUpdateStatus == true ||
            options.autoAssignStatus == true ||
            (options.earlyOpenMinutes ?? 0) > 0 ||
            (options.studentPassword ?? '').isNotEmpty ||
            options.randomPassword == true ||
            options.includeQrCode == true ||
            options.rotateQrCode == true)) {
      throw MoodleFehler(
        'Selbsteintragungs-Optionen (Passwort, QR-Code, Statusänderung, Vorlauf, automatische Zuweisung) setzen selbsteintragung: true voraus.',
      );
    }
    if (wantSelfMark && !editor.canSelfMark) {
      throw MoodleFehler(
        editor.frozenFields.contains('studentscanmark')
            ? 'Selbsteintragung ist an diesem Termin nach automatischer Markierung eingefroren.'
            : 'Die Moodle-Instanz bietet keine Selbsteintragung durch Lernende an.',
      );
    }
    if (options.studentsCanMark != null &&
        options.studentsCanMark != current.studentsCanMark &&
        editor.frozenFields.contains('studentscanmark')) {
      throw MoodleFehler(
        'Selbsteintragung ist an diesem Termin nach automatischer Markierung eingefroren.',
      );
    }
    if (options.allowUpdateStatus != null &&
        options.allowUpdateStatus != current.allowUpdateStatus &&
        editor.frozenFields.contains('allowupdatestatus')) {
      throw MoodleFehler(
        'status_aenderbar ist an diesem Termin nach automatischer Markierung eingefroren.',
      );
    }
    if (options.calendarEvent != null && !editor.canCalendar) {
      throw MoodleFehler(
        'Die Moodle-Instanz bietet keine Kalender-Einträge für Anwesenheitstermine an.',
      );
    }
    if (options.absenteeReport != null && !editor.canAbsenteeReport) {
      throw MoodleFehler(
        'Die Moodle-Instanz bietet keine Option „Im Abwesenheitsbericht einschließen“ an.',
      );
    }
    if (sessionId == null &&
        !editor.availableStatusSets.contains(wantStatusSet)) {
      throw MoodleFehler(
        'Statussatz $wantStatusSet steht im Terminformular nicht zur Auswahl (verfügbar: ${editor.availableStatusSets.join(', ')}).',
      );
    }
    if (wantAutomark != 0 && !editor.canAutomark) {
      throw MoodleFehler(
        editor.frozenFields.contains('automark')
            ? 'automatische_markierung ist an diesem Termin nach automatischer Markierung eingefroren.'
            : 'automatische_markierung ist erst verfügbar, wenn im Statussatz ein Status für „Automatisch setzen, wenn nicht markiert“ gewählt ist.',
      );
    }
    if (automarkCode != null &&
        automarkCode != current.automark &&
        editor.frozenFields.contains('automark')) {
      throw MoodleFehler(
        'automatische_markierung ist an diesem Termin nach automatischer Markierung eingefroren.',
      );
    }
    if (wantAutomark == 3) {
      if (wantAutomarkCmid < 1) {
        throw MoodleFehler(
          'automatische_markierung „abschluss“ braucht automatische_markierung_aktivitaet (cmid).',
        );
      }
      if (editor.availableAutomarkCmids.isNotEmpty &&
          !editor.availableAutomarkCmids.contains(wantAutomarkCmid)) {
        throw MoodleFehler(
          'cmid $wantAutomarkCmid steht für automatische_markierung „abschluss“ nicht zur Auswahl.',
        );
      }
    }
    if (wantSharedIp == 1 && (wantSharedIpTime == null || wantSharedIpTime < 1)) {
      throw MoodleFehler(
        'ip_teilung „minuten“ braucht ip_teilung_minuten (ab 1).',
      );
    }
    if (wantRandomPw && !editor.hasRandomPassword) {
      throw MoodleFehler(
        'zufallspasswort steht in diesem Formular nicht zur Verfügung.',
      );
    }

    // Apply all resolved values to fields.
    if (sessionId == null) {
      setze(fields, 'statusset', '$wantStatusSet');
    }
    if (editor.canCalendar) {
      _setCheckbox(fields, 'calendarevent', wantCalendar);
    }
    if (editor.canAbsenteeReport) {
      _setCheckbox(fields, 'absenteereport', wantAbsentee);
    }
    if (editor.canSelfMark) {
      _setCheckbox(fields, 'studentscanmark', wantSelfMark);
      _setCheckbox(fields, 'allowupdatestatus', wantAllowUpdate);
      _setCheckbox(fields, 'autoassignstatus', wantAutoAssign);
      _setEarlyOpenSeconds(fields, wantEarlySec);
      if (editor.hasRandomPassword) {
        _setCheckbox(fields, 'randompassword', wantRandomPw);
      }
      _setCheckbox(fields, 'includeqrcode', wantIncludeQr);
      _setCheckbox(fields, 'rotateqrcode', wantRotateQr);
      if (wertIn(fields, 'studentpassword') != null ||
          wantPassword.isNotEmpty) {
        setze(fields, 'studentpassword', wantPassword);
      }
    }
    if (editor.canAutomark) {
      setze(fields, 'automark', '$wantAutomark');
      if (wertIn(fields, 'automarkcmid') != null) {
        setze(fields, 'automarkcmid', '$wantAutomarkCmid');
      }
    }
    _setCheckbox(fields, 'usedefaultsubnet', wantUseDefaultSubnet);
    if (wertIn(fields, 'subnet') != null || wantSubnet.isNotEmpty) {
      setze(fields, 'subnet', wantSubnet);
    }
    if (wertIn(fields, 'preventsharedip') != null) {
      setze(fields, 'preventsharedip', '$wantSharedIp');
    }
    if (wertIn(fields, 'preventsharediptime') != null) {
      setze(
        fields,
        'preventsharediptime',
        wantSharedIp == 1 ? '${wantSharedIpTime!}' : '',
      );
    }
    return fields;
  }

  Map<String, String> stableSession(
    Felder fields, {
    required String activitySubnet,
    bool generatedPassword = false,
  }) {
    final d = _sessionDetailsFromFields(fields);
    final effectiveSubnet = d.useDefaultSubnet ? activitySubnet : d.subnet;
    return {
      'datum': d.datum,
      'beginn': d.beginn,
      'ende': d.ende,
      'beschreibung': normalisiert(d.beschreibung),
      'statussatz': '${d.statusSet}',
      'kalender': '${d.calendarEvent}',
      'abwesenheitsbericht': '${d.absenteeReport}',
      'selbsteintragung': '${d.studentsCanMark}',
      'status_aenderbar': '${d.allowUpdateStatus}',
      'vorlauf_sekunden': '${d.earlyOpenSeconds}',
      'automatische_zuweisung': '${d.autoAssignStatus}',
      'passwort': generatedPassword
          ? (d.studentPassword.isNotEmpty ? '<erzeugt>' : '')
          : d.studentPassword,
      'qr_code': '${d.includeQrCode}',
      'qr_code_rotierend': '${d.rotateQrCode}',
      'automatische_markierung': '${d.automark}',
      'automatische_markierung_aktivitaet':
          '${d.automark == 3 ? d.automarkCmid : 0}',
      'subnet': effectiveSubnet,
      'ip_teilung': '${d.preventSharedIp}',
      'ip_teilung_minuten':
          '${d.preventSharedIp == 1 ? (d.preventSharedIpTime ?? '') : ''}',
    };
  }

  int? savedSessionId = sessionId;
  String? generatedPasswordValue;

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_SessionState>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(
        genannt: name,
        inMoodle: (s) => s.settings.name,
        was: 'Anwesenheit cmid $cmid',
      ),
      lesen: readState,
      stand: (s) {
        final actSub = (wertIn(s.settings.felder, 'subnet') ?? '').trim();
        return {
          'name': s.settings.name,
          'gruppenmodus': wertIn(s.settings.felder, 'groupmode') ?? '0',
          for (final entry in s.sessions.entries)
            'termin ${entry.key}': jsonEncode([
              entry.value.dateLabel,
              entry.value.timeLabel,
              entry.value.isGroupSession,
              vergleichbaresHtml(entry.value.descriptionHtml),
            ]),
          ...stableSession(s.editor.fields, activitySubnet: actSub),
          if (s.templateEditor != null)
            for (final e in stableSession(
              s.templateEditor!.fields,
              activitySubnet: actSub,
            ).entries)
              'vorlage.${e.key}': e.value,
        };
      },
      zielstand: (s) {
        final actSub = (wertIn(s.settings.felder, 'subnet') ?? '').trim();
        final wantedFields = buildWantedFields(s);
        final d = _sessionDetailsFromFields(wantedFields);
        return stableSession(
          wantedFields,
          activitySubnet: actSub,
          generatedPassword: d.randomPassword || d.rotateQrCode,
        );
      },
      anfrage: (s) async {
        final wantedFields = buildWantedFields(s);
        final wanted = _sessionDetailsFromFields(wantedFields);
        final extras = _detectActiveExtras(wantedFields);
        return FreigabeAnfrage(
          titel: sessionId == null
              ? 'Anwesenheitstermin anlegen?'
              : 'Anwesenheitstermin ändern?',
          testziel: Testziel(kurse: [s.settings.kurs]),
          punkte: [
            await kursBezeichnung(moodle, s.settings.kurs!),
            'Anwesenheit „${s.settings.name}“ (cmid $cmid)',
            if (templateSessionId != null)
              'Vorlage: Termin Nr. $templateSessionId',
            if (sessionId != null) 'Termin Nr. $sessionId',
            if (sessionId != null)
              () {
                final old = _sessionDetailsFromFields(s.editor.fields);
                return 'Bisher: ${old.datum}, ${old.beginn}–${old.ende}, '
                    'Beschreibung: ${(html.parseFragment(old.beschreibung).text ?? '').trim()}';
              }(),
            'Datum: ${wanted.datum}, ${wanted.beginn}–${wanted.ende} (${wanted.dauerMinuten} Min.)',
            if (wanted.beschreibung.trim().isNotEmpty)
              'Beschreibung: ${(html.parseFragment(wanted.beschreibung).text ?? '').trim()}',
            if (extras.isEmpty)
              'Gemeinsamer Termin ohne Selbsteintragung, Passwort, QR-Code, automatische Markierung und IP-Bereich.'
            else
              'Optionen: ${extras.join(', ')}.',
            if (wanted.studentPassword.isNotEmpty)
              'Termin-Kennwort (Wegwerfkennwort): ${wanted.studentPassword}',
            if (wanted.subnet.isNotEmpty) 'IP-Bereich: ${wanted.subnet}',
          ],
          vergleich: const [],
          ab: await fuellenAb(moodle, s.settings.kurs, [cmid]),
          knopf: 'Speichern',
          ohneEntscheidung: 'wird nichts geändert',
        );
      },
      aktionen: (s) => [
        Schreibaktion(
          sessionId == null ? 'Termin anlegen' : 'Termin ändern',
          () async {
            final caller = _AttendanceCaller(
              moodle,
              cmid,
              sessionId: sessionId,
            );
            final fields = buildWantedFields(s);
            return () async => client.checkSessionSaveAnswer(
              await moodle.sendenAls(caller, s.editor.action, fields),
              isAdd: sessionId == null,
            );
          },
        ),
      ],
      pruefen: (s) async {
        final after = await client.listSessions();
        final int targetId;
        if (sessionId == null) {
          final newIds = after.keys
              .where((id) => !s.sessions.containsKey(id))
              .toList();
          if (newIds.length != 1) {
            throw MoodleFehler(
              'Neuer Termin nicht eindeutig gefunden (${newIds.length} neue Nummern).',
            );
          }
          targetId = newIds.single;
        } else {
          targetId = sessionId;
          if (!after.containsKey(targetId)) {
            return const Rueckprobe(
              abweichungen: [
                'Termin fehlt in der Liste (liegt er vor dem Kursbeginn, blendet Moodle ihn aus)',
              ],
            );
          }
        }
        savedSessionId = targetId;
        final afterEditor = await client.loadSessionForm(
          sessionId: targetId,
          knownSessions: after,
        );
        final actSub = (wertIn(s.settings.felder, 'subnet') ?? '').trim();
        final wantedFields = buildWantedFields(s);
        final wantedDetails = _sessionDetailsFromFields(wantedFields);
        final genPw = wantedDetails.randomPassword || wantedDetails.rotateQrCode;
        final afterDetails = _sessionDetailsFromFields(afterEditor.fields);
        if (genPw && afterDetails.studentPassword.isNotEmpty) {
          generatedPasswordValue = afterDetails.studentPassword;
        }
        final expected = stableSession(
          wantedFields,
          activitySubnet: actSub,
          generatedPassword: genPw,
        );
        // When Moodle generates a password, expected['passwort'] is '<erzeugt>'.
        if (genPw) {
          expected['passwort'] = '<erzeugt>';
        }
        final actual = stableSession(
          afterEditor.fields,
          activitySubnet: actSub,
          generatedPassword: genPw,
        );
        return Rueckprobe(
          abweichungen: [
            for (final entry in expected.entries)
              if (actual[entry.key] != entry.value)
                'Termin $targetId: ${entry.key}',
          ],
        );
      },
      meldung: (s, ok) {
        if (!ok) {
          return 'Terminänderung in „${s.settings.name}“ weicht vom Auftrag ab.';
        }
        final pwNote = generatedPasswordValue == null
            ? ''
            : ' Erzeugtes Passwort: $generatedPasswordValue.';
        return 'Termin Nr. $savedSessionId in „${s.settings.name}“ gespeichert.$pwNote';
      },
    ),
  );
  return result.text;
}

typedef AttendanceStatusUpdate = ({
  int id,
  String? acronym,
  String? description,
  double? grade,
  String? availability,
  int? studentAvailabilityMinutes,
  bool? availableBeforeSession,
  bool? setUnmarked,
  bool? visible,
});

typedef AttendanceStatusAdd = ({
  String acronym,
  String description,
  double grade,
});

/// Updates existing statuses (including availability, setunmarked and
/// visibility), adds a new status, and/or deletes a status without logs.
Future<String> writeAttendanceStatuses(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int statusSet = 0,
  List<AttendanceStatusUpdate> updates = const [],
  AttendanceStatusAdd? add,
  int? deleteStatusId,
}) async {
  if (statusSet < 0) {
    throw MoodleFehler('statussatz darf nicht negativ sein.');
  }
  if (updates.isEmpty && add == null && deleteStatusId == null) {
    throw MoodleFehler(
      'Mindestens aendern, hinzufuegen oder loeschen muss angegeben werden.',
    );
  }
  if (deleteStatusId != null && deleteStatusId < 1) {
    throw MoodleFehler('loeschen muss eine positive Statusnummer sein.');
  }
  final updateMap = <int, AttendanceStatusUpdate>{};
  int? requestedUnmarkedId;
  for (final u in updates) {
    if (u.id < 1) throw MoodleFehler('Statusnummer muss positiv sein.');
    if (u.id == deleteStatusId) {
      throw MoodleFehler(
        'Status ${u.id} kann nicht gleichzeitig geändert und gelöscht werden.',
      );
    }
    if (updateMap.containsKey(u.id)) {
      throw MoodleFehler('Status ${u.id} darf nur einmal in aendern stehen.');
    }
    if (u.acronym == null &&
        u.description == null &&
        u.grade == null &&
        u.availability == null &&
        u.studentAvailabilityMinutes == null &&
        u.availableBeforeSession == null &&
        u.setUnmarked == null &&
        u.visible == null) {
      throw MoodleFehler(
        'Status ${u.id} braucht mindestens ein zu änderndes Feld.',
      );
    }
    if (u.acronym != null) {
      _validateStatusText(u.acronym!, name: 'kuerzel', maxLen: 2);
    }
    if (u.description != null) {
      _validateStatusText(u.description!, name: 'beschreibung', maxLen: 30);
    }
    if (u.grade != null) {
      _validateGrade(u.grade!, 'punkte');
    }
    if (u.availability != null) {
      final key = u.availability!.trim().toLowerCase();
      if (!_availabilityCodes.containsKey(key)) {
        throw MoodleFehler(
          'verfuegbarkeit muss immer, nie oder minuten sein.',
        );
      }
      if (key == 'minuten' &&
          (u.studentAvailabilityMinutes == null ||
              u.studentAvailabilityMinutes! < 1)) {
        throw MoodleFehler(
          'verfuegbarkeit „minuten“ braucht verfuegbar_minuten (ab 1).',
        );
      }
    }
    if (u.studentAvailabilityMinutes != null &&
        u.studentAvailabilityMinutes! < 1) {
      throw MoodleFehler('verfuegbar_minuten muss mindestens 1 sein.');
    }
    if (u.setUnmarked == true) {
      if (requestedUnmarkedId != null) {
        throw MoodleFehler(
          'Höchstens ein Status pro Statussatz darf automatisch_unmarkiert: true haben.',
        );
      }
      requestedUnmarkedId = u.id;
    }
    updateMap[u.id] = u;
  }
  if (add != null) {
    _validateStatusText(add.acronym, name: 'hinzufuegen.kuerzel', maxLen: 2);
    _validateStatusText(
      add.description,
      name: 'hinzufuegen.beschreibung',
      maxLen: 30,
    );
    _validateGrade(add.grade, 'hinzufuegen.punkte');
  }

  final client = _AttendanceClient(moodle, cmid);

  ({String availability, String studentAvailability}) resolveAvailability(
    _StatusEntry st,
    AttendanceStatusUpdate? u,
  ) {
    if (u == null ||
        (u.availability == null && u.studentAvailabilityMinutes == null)) {
      return (
        availability: st.availability,
        studentAvailability: st.studentAvailability,
      );
    }
    final mode = u.availability != null
        ? _availabilityCodes[u.availability!.trim().toLowerCase()]!
        : (u.studentAvailabilityMinutes != null ? '1' : st.availability);
    if (mode == '') {
      return (availability: '', studentAvailability: '');
    }
    if (mode == '0') {
      return (availability: '0', studentAvailability: '0');
    }
    final mins =
        u.studentAvailabilityMinutes ?? int.tryParse(st.studentAvailability);
    if (mins == null || mins < 1) {
      throw MoodleFehler(
        'Status ${st.id}: verfuegbarkeit „minuten“ braucht verfuegbar_minuten (ab 1).',
      );
    }
    return (availability: '1', studentAvailability: '$mins');
  }

  bool resolveSetUnmarked(_StatusEntry st, List<_StatusEntry> all) {
    if (requestedUnmarkedId != null) {
      return st.id == requestedUnmarkedId;
    }
    final u = updateMap[st.id];
    if (u?.setUnmarked == false) return false;
    return st.setUnmarked;
  }

  bool needsFormSave(_StatusPage page) => updates.any(
    (u) =>
        u.acronym != null ||
        u.description != null ||
        u.grade != null ||
        u.availability != null ||
        u.studentAvailabilityMinutes != null ||
        u.availableBeforeSession != null ||
        u.setUnmarked != null,
  );

  List<({int id, bool show})> visibilityChanges(_StatusPage page) {
    final byId = {for (final st in page.statuses) st.id: st};
    return [
      for (final u in updates)
        if (u.visible != null && u.visible != byId[u.id]!.visible)
          (id: u.id, show: u.visible!),
    ];
  }

  Future<_StatusState> readState() async {
    final settings = await client.settings();
    final page = await client.loadStatuses(statusSet: statusSet);
    final byId = {for (final st in page.statuses) st.id: st};
    for (final u in updates) {
      final st = byId[u.id];
      if (st == null) {
        throw MoodleFehler(
          'Status ${u.id} steht nicht im Statussatz $statusSet von cmid $cmid.',
        );
      }
      if (u.visible == false && st.visible && !st.deletable) {
        throw MoodleFehler(
          'Status ${u.id} (${st.acronym}) hat bereits erfasste Einträge und lässt sich in Moodle nicht ausblenden.',
        );
      }
    }
    if (deleteStatusId != null) {
      final target = byId[deleteStatusId];
      if (target == null) {
        throw MoodleFehler(
          'Status $deleteStatusId steht nicht im Statussatz $statusSet von cmid $cmid.',
        );
      }
      if (!target.deletable) {
        throw MoodleFehler(
          'Status $deleteStatusId (${target.acronym}) hat bereits erfasste Einträge und lässt sich in Moodle nicht löschen.',
        );
      }
      if (page.statuses.length <= 1 && add == null) {
        throw MoodleFehler(
          'Der letzte verbleibende Status eines Statussatzes lässt sich nicht löschen.',
        );
      }
    }
    final untouched = await untouchedSinceCreated(moodle, cmid, settings.kurs);
    return (settings: settings, page: page, untouched: untouched);
  }

  Map<String, String> stableStatuses(List<_StatusEntry> statuses) => {
    for (final st in statuses)
      'status ${st.id}': jsonEncode([
        st.acronym.trim(),
        st.description.trim(),
        _formatGrade(st.grade),
        st.visible,
        st.availability,
        st.studentAvailability,
        st.availableBeforeSession,
        st.setUnmarked,
      ]),
  };

  Map<String, String> expectedUpdatedMap(List<_StatusEntry> before) => {
    for (final st in before)
      if (st.id != deleteStatusId)
        'status ${st.id}': () {
          final u = updateMap[st.id];
          final avail = resolveAvailability(st, u);
          return jsonEncode([
            (u?.acronym ?? st.acronym).trim(),
            (u?.description ?? st.description).trim(),
            _formatGrade(u?.grade ?? st.grade),
            u?.visible ?? st.visible,
            avail.availability,
            avail.studentAvailability,
            u?.availableBeforeSession ?? st.availableBeforeSession,
            resolveSetUnmarked(st, before),
          ]);
        }(),
    if (add != null)
      'neu': jsonEncode([
        add.acronym.trim(),
        add.description.trim(),
        _formatGrade(add.grade),
        true,
      ]),
  };

  Felder buildSaveFields(_StatusPage page) {
    final fields = <MapEntry<String, String>>[
      MapEntry('id', '$cmid'),
      MapEntry('statusset', '${page.statusSet}'),
      MapEntry('sesskey', page.sesskey),
      const MapEntry('action', '$attendanceStatusActionSave'),
    ];
    for (final st in page.statuses) {
      final u = updateMap[st.id];
      final avail = resolveAvailability(st, u);
      final beforeSess = u?.availableBeforeSession ?? st.availableBeforeSession;
      final unmarked = resolveSetUnmarked(st, page.statuses);
      fields.add(
        MapEntry('acronym[${st.id}]', (u?.acronym ?? st.acronym).trim()),
      );
      fields.add(
        MapEntry(
          'description[${st.id}]',
          (u?.description ?? st.description).trim(),
        ),
      );
      fields.add(
        MapEntry(
          'grade[${st.id}]',
          u?.grade != null ? _formatGrade(u!.grade!) : st.gradeRaw,
        ),
      );
      fields.add(MapEntry('availability[${st.id}]', avail.availability));
      fields.add(
        MapEntry('studentavailability[${st.id}]', avail.studentAvailability),
      );
      if (beforeSess) {
        fields.add(MapEntry('availablebeforesession[${st.id}]', 'on'));
      }
      if (unmarked) {
        fields.add(MapEntry('setunmarked', '${st.id}'));
      }
    }
    return fields;
  }

  Felder buildAddFields(_StatusPage page) => [
    MapEntry('id', '$cmid'),
    MapEntry('statusset', '${page.statusSet}'),
    MapEntry('sesskey', page.sesskey),
    const MapEntry('action', '$attendanceStatusActionAdd'),
    MapEntry('newacronym', add!.acronym.trim()),
    MapEntry('newdescription', add.description.trim()),
    MapEntry('newgrade', _formatGrade(add.grade)),
  ];

  Felder buildDeleteFields(_StatusPage page, int statusId) => [
    MapEntry('id', '$cmid'),
    MapEntry('statusset', '${page.statusSet}'),
    MapEntry('sesskey', page.sesskey),
    const MapEntry('action', '$attendanceStatusActionDelete'),
    MapEntry('statusid', '$statusId'),
    const MapEntry('confirm', '1'),
  ];

  Felder buildVisibilityFields(
    _StatusPage page,
    int statusId, {
    required bool show,
  }) => [
    MapEntry('id', '$cmid'),
    MapEntry('statusset', '${page.statusSet}'),
    MapEntry('sesskey', page.sesskey),
    MapEntry(
      'action',
      '${show ? attendanceStatusActionShow : attendanceStatusActionHide}',
    ),
    MapEntry('statusid', '$statusId'),
  ];

  int? addedStatusId;

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_StatusState>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(
        genannt: name,
        inMoodle: (s) => s.settings.name,
        was: 'Anwesenheit cmid $cmid',
      ),
      lesen: readState,
      stand: (s) => {
        'name': s.settings.name,
        'statussatz': '${s.page.statusSet}',
        ...stableStatuses(s.page.statuses),
      },
      zielstand: (s) => expectedUpdatedMap(s.page.statuses),
      anfrage: (s) async {
        final byId = {for (final st in s.page.statuses) st.id: st};
        final deleteTarget = deleteStatusId == null
            ? null
            : byId[deleteStatusId];
        final highest = s.page.statuses
            .where((st) => st.visible)
            .fold(0.0, (max, st) => st.grade > max ? st.grade : max);
        final raisesMaximum = add != null && add.grade > highest;
        // Deleting a status ALWAYS asks on every confirmation level (#886, E20).
        final requiresAlways =
            deleteStatusId != null ||
            ((updateMap.isNotEmpty || raisesMaximum) && !s.untouched);
        return FreigabeAnfrage(
          titel: deleteStatusId != null
              ? 'Anwesenheitsstatus unwiederbringlich löschen?'
              : updateMap.isNotEmpty
              ? 'Anwesenheitsstatus ändern?'
              : 'Anwesenheitsstatus hinzufügen?',
          testziel: Testziel(
            kurse: [s.settings.kurs],
            loescht: [if (deleteTarget != null) deleteTarget.description],
          ),
          punkte: [
            await kursBezeichnung(moodle, s.settings.kurs!),
            'Anwesenheit „${s.settings.name}“ (cmid $cmid), Statussatz ${s.page.statusSet}',
            if (deleteTarget != null)
              'Löschen Nr. ${deleteTarget.id}: ${deleteTarget.acronym} (${deleteTarget.description}, ${_formatGrade(deleteTarget.grade)} Pkt.) — unwiederbringlich.',
            if (updateMap.isNotEmpty)
              'Warnung: Änderungen an bestehenden Status wirken rückwirkend auf bereits erfasste Einträge.',
            for (final u in updates)
              () {
                final old = byId[u.id]!;
                final visNote = u.visible == null || u.visible == old.visible
                    ? ''
                    : (u.visible! ? ', einblenden' : ', ausblenden');
                return 'Ändern Nr. ${u.id}: '
                    '${old.acronym} (${old.description}, ${_formatGrade(old.grade)} Pkt.) → '
                    '${(u.acronym ?? old.acronym).trim()} '
                    '(${(u.description ?? old.description).trim()}, '
                    '${_formatGrade(u.grade ?? old.grade)} Pkt.$visNote)';
              }(),
            if (raisesMaximum)
              'Warnung: Der neue Status hat mehr Punkte als alle bisherigen. Das verändert rückwirkend die Prozentwerte bereits erfasster Termine.',
            if (add != null)
              'Hinzufügen: ${add.acronym.trim()} (${add.description.trim()}, ${_formatGrade(add.grade)} Pkt.)',
          ],
          vergleich: const [],
          ab: requiresAlways
              ? Bestaetigungen.keine
              : await fuellenAb(moodle, s.settings.kurs, [cmid]),
          knopf: deleteStatusId != null ? 'Löschen und speichern' : 'Speichern',
          ohneEntscheidung: 'wird nichts geändert',
        );
      },
      aktionen: (s) {
        final visChanges = visibilityChanges(s.page);
        final hasFormSave = needsFormSave(s.page);
        var needReload = false;
        Future<_StatusPage> currentPage() async => needReload
            ? client.loadStatuses(statusSet: s.page.statusSet)
            : s.page;

        return [
          if (hasFormSave)
            Schreibaktion('Status aktualisieren', () async {
              final page = await currentPage();
              final caller = _AttendanceCaller(
                moodle,
                cmid,
                statusSet: page.statusSet,
                allowedStatusIds: page.statuses.map((st) => st.id).toSet(),
              );
              final fields = buildSaveFields(page);
              needReload = true;
              return () async => client.checkPreferencesSaveAnswer(
                await moodle.sendenAls(caller, page.action, fields),
              );
            }),
          for (final v in visChanges)
            Schreibaktion(
              v.show ? 'Status ${v.id} einblenden' : 'Status ${v.id} ausblenden',
              () async {
                final page = await currentPage();
                final caller = _AttendanceCaller(
                  moodle,
                  cmid,
                  statusSet: page.statusSet,
                  allowedStatusIds: {v.id},
                );
                final fields = buildVisibilityFields(page, v.id, show: v.show);
                needReload = true;
                return () async => client.checkPreferencesSaveAnswer(
                  await moodle.sendenAls(caller, page.action, fields),
                );
              },
            ),
          if (add != null)
            Schreibaktion('Status hinzufügen', () async {
              final page = await currentPage();
              final caller = _AttendanceCaller(
                moodle,
                cmid,
                statusSet: page.statusSet,
              );
              final fields = buildAddFields(page);
              needReload = true;
              return () async => client.checkPreferencesSaveAnswer(
                await moodle.sendenAls(caller, page.action, fields),
              );
            }),
          if (deleteStatusId != null)
            Schreibaktion('Status $deleteStatusId löschen', () async {
              final page = await currentPage();
              final caller = _AttendanceCaller(
                moodle,
                cmid,
                statusSet: page.statusSet,
                allowedStatusIds: {deleteStatusId},
              );
              final fields = buildDeleteFields(page, deleteStatusId);
              needReload = true;
              return () async => client.checkPreferencesSaveAnswer(
                await moodle.sendenAls(caller, page.action, fields),
              );
            }),
        ];
      },
      pruefen: (s) async {
        final after = await client.loadStatuses(statusSet: s.page.statusSet);
        final beforeIds = s.page.statuses.map((st) => st.id).toSet();
        final afterById = {for (final st in after.statuses) st.id: st};
        final deviations = <String>[];

        if (deleteStatusId != null && afterById.containsKey(deleteStatusId)) {
          deviations.add('Status $deleteStatusId ist nach dem Löschen noch vorhanden');
        }

        for (final before in s.page.statuses) {
          if (before.id == deleteStatusId) continue;
          final actual = afterById[before.id];
          if (actual == null) {
            deviations.add('Status ${before.id} fehlt nach dem Speichern');
            continue;
          }
          final u = updateMap[before.id];
          final expAcronym = (u?.acronym ?? before.acronym).trim();
          final expDesc = (u?.description ?? before.description).trim();
          final expGrade = _formatGrade(u?.grade ?? before.grade);
          final expVisible = u?.visible ?? before.visible;
          final expAvail = resolveAvailability(before, u);
          final expBeforeSess =
              u?.availableBeforeSession ?? before.availableBeforeSession;
          final expUnmarked = resolveSetUnmarked(before, s.page.statuses);

          if (actual.acronym.trim() != expAcronym) {
            deviations.add('Status ${before.id}: kuerzel');
          }
          if (actual.description.trim() != expDesc) {
            deviations.add('Status ${before.id}: beschreibung');
          }
          if (_formatGrade(actual.grade) != expGrade) {
            deviations.add('Status ${before.id}: punkte');
          }
          if (actual.visible != expVisible) {
            deviations.add('Status ${before.id}: sichtbar');
          }
          if (actual.availability != expAvail.availability ||
              actual.studentAvailability != expAvail.studentAvailability ||
              actual.availableBeforeSession != expBeforeSess ||
              actual.setUnmarked != expUnmarked) {
            deviations.add(
              'Status ${before.id}: Verfügbarkeit oder Nichtmarkierung',
            );
          }
        }

        final newStatuses = after.statuses
            .where((st) => !beforeIds.contains(st.id))
            .toList();
        if (add != null) {
          if (newStatuses.length != 1) {
            deviations.add(
              'Neuer Status nicht eindeutig gefunden (${newStatuses.length} neue Einträge)',
            );
          } else {
            final added = newStatuses.single;
            addedStatusId = added.id;
            if (added.acronym.trim() != add.acronym.trim()) {
              deviations.add('Neuer Status ${added.id}: kuerzel');
            }
            if (added.description.trim() != add.description.trim()) {
              deviations.add('Neuer Status ${added.id}: beschreibung');
            }
            if (_formatGrade(added.grade) != _formatGrade(add.grade)) {
              deviations.add('Neuer Status ${added.id}: punkte');
            }
          }
        } else if (newStatuses.isNotEmpty) {
          deviations.add('Unerwartete neue Status: ${newStatuses.length}');
        }

        return Rueckprobe(abweichungen: deviations);
      },
      meldung: (s, ok) {
        if (!ok) {
          return 'Statusänderung in „${s.settings.name}“ weicht vom Auftrag ab.';
        }
        final parts = <String>[
          if (updateMap.isNotEmpty) '${updateMap.length} Status aktualisiert',
          if (add != null) 'Status Nr. $addedStatusId hinzugefügt',
          if (deleteStatusId != null) 'Status Nr. $deleteStatusId gelöscht',
        ];
        return 'Statussatz ${s.page.statusSet} in „${s.settings.name}“ gespeichert (${parts.join(', ')}).';
      },
    ),
  );
  return result.text;
}
