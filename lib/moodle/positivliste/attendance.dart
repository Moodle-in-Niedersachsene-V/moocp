// E3: separate capability for attendance setup (sessions and status sets).
// General callers and plugins never receive these rules. Attendance taking,
// reports, exports and user views stay blocked in sperrliste.dart.
import 'erlaubt.dart';

const attendanceManagePath = '/mod/attendance/manage.php';
const attendanceSessionsPath = '/mod/attendance/sessions.php';
const attendancePreferencesPath = '/mod/attendance/preferences.php';

/// `ATT_VIEW_ALL` from mod_attendance/locallib.php.
const attendanceViewAll = 5;

/// Action constants from mod_attendance_sessions_page_params.
const attendanceSessionActionAdd = 1;
const attendanceSessionActionUpdate = 2;

/// Action constants from mod_attendance_preferences_page_params.
const attendanceStatusActionAdd = 1;
const attendanceStatusActionDelete = 2;
const attendanceStatusActionHide = 3;
const attendanceStatusActionShow = 4;
const attendanceStatusActionSave = 5;

enum AttendanceRoute {
  manage,
  sessionForm,
  sessionSave,
  preferences,
  preferencesSave,
}

AttendanceRoute? attendanceRoute(
  Uri uri,
  int cmid, {
  int? sessionId,
  int statusSet = 0,
}) {
  if (uri.hasFragment || cmid < 1 || statusSet < 0) return null;
  if (sessionId != null && sessionId < 1) return null;

  if (uri.path == attendanceManagePath) {
    if (!uri.hasQuery ||
        uri.queryParametersAll.values.any((v) => v.length != 1)) {
      return null;
    }
    final q = uri.queryParameters;
    if (q['id'] != '$cmid') return null;
    if (q.length == 1) return AttendanceRoute.manage;
    if (q.length == 2 && q['view'] == '$attendanceViewAll') {
      return AttendanceRoute.manage;
    }
    return null;
  }

  if (uri.path == attendanceSessionsPath) {
    // moodleform moves the query parameters of the form action into hidden
    // fields, so add/update posts to the bare sessions.php path.
    if (!uri.hasQuery) return AttendanceRoute.sessionSave;
    if (uri.queryParametersAll.values.any((v) => v.length != 1)) return null;
    final q = uri.queryParameters;
    if (q['id'] != '$cmid') return null;
    if (q.length == 2 &&
        q['action'] == '$attendanceSessionActionAdd' &&
        sessionId == null) {
      return AttendanceRoute.sessionForm;
    }
    if (q.length == 3 &&
        q['action'] == '$attendanceSessionActionUpdate' &&
        sessionId != null &&
        q['sessionid'] == '$sessionId') {
      return AttendanceRoute.sessionForm;
    }
    return null;
  }

  if (uri.path == attendancePreferencesPath) {
    // preferencesform posts to the bare preferences.php path with id,
    // statusset, sesskey and action in the body.
    if (!uri.hasQuery) return AttendanceRoute.preferencesSave;
    if (uri.queryParametersAll.values.any((v) => v.length != 1)) return null;
    final q = uri.queryParameters;
    if (q['id'] != '$cmid') return null;
    if (q.length == 1 && statusSet == 0) return AttendanceRoute.preferences;
    if (q.length == 2 && q['statusset'] == '$statusSet') {
      return AttendanceRoute.preferences;
    }
    return null;
  }

  return null;
}

const _sessionFormAllowedFields = {
  'id',
  'action',
  'sessionid',
  'sesskey',
  'submitbutton',
  '_qf__mod_attendance_form_addsession',
  '_qf__mod_attendance_form_updatesession',
  'sessiontype',
  'sessiondate[day]',
  'sessiondate[month]',
  'sessiondate[year]',
  'sestime[starthour]',
  'sestime[startminute]',
  'sestime[endhour]',
  'sestime[endminute]',
  'statusset',
  'sdescription[text]',
  'sdescription[format]',
  'sdescription[itemid]',
  'calendarevent',
  'absenteereport',
  'addmultiply',
  'sdays[Mon]',
  'sdays[Tue]',
  'sdays[Wed]',
  'sdays[Thu]',
  'sdays[Fri]',
  'sdays[Sat]',
  'sdays[Sun]',
  'period',
  'sessionenddate[day]',
  'sessionenddate[month]',
  'sessionenddate[year]',
  'coursestartdate',
  'previoussessiondate',
  'studentscanmark',
  'allowupdatestatus',
  'studentsearlyopentime',
  'studentsearlyopentime[number]',
  'studentsearlyopentime[timeunit]',
  'automark',
  'automarkcmid',
  'automarkcompleted',
  'studentpassword',
  'randompassword',
  'includeqrcode',
  'rotateqrcode',
  'autoassignstatus',
  'subnet',
  'usedefaultsubnet',
  'preventsharedip',
  'preventsharediptime',
};

/// Moodle's folding state of the form sections.
final _foldingKey = RegExp(r'^mform_(isexpanded|showmore)_id_\w+$');

final _customFieldKey = RegExp(r'^customfield_[a-zA-Z0-9_\[\]]+$');
final _statusArrayKey = RegExp(
  r'^(acronym|description|grade|availability|studentavailability|availablebeforesession)\[([1-9]\d*)\]$',
);

bool _isEmptyOrZero(String? value) =>
    value == null || value.isEmpty || value == '0';

bool attendanceErlaubt(
  String method,
  Uri uri, {
  required int cmid,
  int? sessionId,
  int statusSet = 0,
  Set<int> allowedStatusIds = const {},
  Felder? fields,
}) {
  final route = attendanceRoute(
    uri,
    cmid,
    sessionId: sessionId,
    statusSet: statusSet,
  );
  if (route == null) return false;
  if (route == AttendanceRoute.manage ||
      route == AttendanceRoute.sessionForm ||
      route == AttendanceRoute.preferences) {
    return method == 'GET' && fields == null;
  }
  if (method != 'POST' || fields == null) return false;

  if (route == AttendanceRoute.sessionSave) {
    return _sessionPostAllowed(fields, cmid: cmid, sessionId: sessionId);
  }
  if (route == AttendanceRoute.preferencesSave) {
    return _preferencesPostAllowed(
      fields,
      cmid: cmid,
      statusSet: statusSet,
      allowedStatusIds: allowedStatusIds,
    );
  }
  return false;
}

bool _sessionPostAllowed(
  Felder fields, {
  required int cmid,
  required int? sessionId,
}) {
  final seen = <String>{};
  final groupIds = <String>{};
  for (final entry in fields) {
    final key = entry.key;
    if (key == 'groups[]') {
      if (!istNummer(entry.value) || !groupIds.add(entry.value)) return false;
      continue;
    }
    // Moodle's hidden placeholder for an empty group multi-select.
    final noGroups =
        key == 'groups' && entry.value == '_qf__force_multiselect_submission';
    if (!noGroups &&
        !_foldingKey.hasMatch(key) &&
        !_sessionFormAllowedFields.contains(key) &&
        !_customFieldKey.hasMatch(key)) {
      return false;
    }
    if (!seen.add(key)) return false;
  }
  if (wertIn(fields, 'id') != '$cmid' ||
      !istGesetzt(wertIn(fields, 'sesskey')) ||
      wertIn(fields, 'submitbutton') == null) {
    return false;
  }
  if (sessionId == null) {
    // Common session (sessiontype=0, no groups[]) or group session
    // (sessiontype=1, at least one numeric groups[]); no series (#887).
    final type = wertIn(fields, 'sessiontype');
    final validType =
        (type == '0' && groupIds.isEmpty) ||
        (type == '1' && groupIds.isNotEmpty);
    return wertIn(fields, 'action') == '$attendanceSessionActionAdd' &&
        wertIn(fields, '_qf__mod_attendance_form_addsession') == '1' &&
        validType &&
        _isEmptyOrZero(wertIn(fields, 'addmultiply'));
  }
  return groupIds.isEmpty &&
      wertIn(fields, 'action') == '$attendanceSessionActionUpdate' &&
      wertIn(fields, 'sessionid') == '$sessionId' &&
      wertIn(fields, '_qf__mod_attendance_form_updatesession') == '1';
}

bool _preferencesPostAllowed(
  Felder fields, {
  required int cmid,
  required int statusSet,
  required Set<int> allowedStatusIds,
}) {
  final seen = <String>{};
  for (final entry in fields) {
    if (!seen.add(entry.key)) return false;
  }
  if (wertIn(fields, 'id') != '$cmid' ||
      wertIn(fields, 'statusset') != '$statusSet' ||
      !istGesetzt(wertIn(fields, 'sesskey'))) {
    return false;
  }
  final action = wertIn(fields, 'action');
  if (action == '$attendanceStatusActionAdd') {
    const allowedAdd = {
      'id',
      'statusset',
      'sesskey',
      'action',
      'newacronym',
      'newdescription',
      'newgrade',
    };
    return seen.every(allowedAdd.contains) &&
        istGesetzt(wertIn(fields, 'newacronym')) &&
        istGesetzt(wertIn(fields, 'newdescription'));
  }
  if (action == '$attendanceStatusActionSave') {
    if (allowedStatusIds.isEmpty) return false;
    const fixed = {'id', 'statusset', 'sesskey', 'action', 'setunmarked'};
    for (final key in seen) {
      if (fixed.contains(key)) continue;
      final match = _statusArrayKey.firstMatch(key);
      if (match == null) return false;
      final statusId = int.tryParse(match.group(2)!);
      if (statusId == null || !allowedStatusIds.contains(statusId)) {
        return false;
      }
    }
    final unmarked = wertIn(fields, 'setunmarked');
    if (unmarked != null &&
        unmarked.isNotEmpty &&
        !allowedStatusIds.contains(int.tryParse(unmarked))) {
      return false;
    }
    return allowedStatusIds.every(
      (id) =>
          seen.contains('acronym[$id]') &&
          seen.contains('description[$id]') &&
          seen.contains('grade[$id]'),
    );
  }
  if (action == '$attendanceStatusActionDelete') {
    if (allowedStatusIds.isEmpty) return false;
    const allowedDelete = {
      'id',
      'statusset',
      'sesskey',
      'action',
      'statusid',
      'confirm',
    };
    final statusId = int.tryParse(wertIn(fields, 'statusid') ?? '');
    return seen.every(allowedDelete.contains) &&
        statusId != null &&
        allowedStatusIds.contains(statusId) &&
        wertIn(fields, 'confirm') == '1';
  }
  if (action == '$attendanceStatusActionHide' ||
      action == '$attendanceStatusActionShow') {
    if (allowedStatusIds.isEmpty) return false;
    const allowedVis = {'id', 'statusset', 'sesskey', 'action', 'statusid'};
    final statusId = int.tryParse(wertIn(fields, 'statusid') ?? '');
    return seen.every(allowedVis.contains) &&
        statusId != null &&
        allowedStatusIds.contains(statusId);
  }
  return false;
}
