part of 'attendance.dart';

/// Only this caller may access the attendance setup pages, scoped to one
/// verified module and, for an existing session, a session ID found in its
/// own list.
class _AttendanceCaller extends EingebauterAufrufer {
  _AttendanceCaller(
    super.zugang,
    this.cmid, {
    this.sessionId,
    this.statusSet = 0,
    this.allowedStatusIds = const {},
  });

  final int cmid;
  final int? sessionId;
  final int statusSet;
  final Set<int> allowedStatusIds;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerAnwesenheit(
    uri,
    cmid: cmid,
    sessionId: sessionId,
    statusSet: statusSet,
  );

  @override
  bool erlaubt(
    String methode,
    Uri uri,
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ) =>
      rumpf == null &&
      anhang == null &&
      attendanceErlaubt(
        methode,
        uri,
        cmid: cmid,
        sessionId: sessionId,
        statusSet: statusSet,
        allowedStatusIds: allowedStatusIds,
        fields: formular,
      );
}

typedef _SessionSummary = ({
  int id,
  String dateLabel,
  String timeLabel,
  bool isGroupSession,
  int? groupId,
  bool editable,
  String descriptionHtml,
});

typedef _SessionEditor = ({
  Uri action,
  Felder fields,
  bool isGroupSession,
  List<String> activeExtras,
  bool canSelfMark,
  bool canCalendar,
  bool canAbsenteeReport,
  bool canAutomark,
  bool hasRandomPassword,
  Set<int> availableStatusSets,
  Set<int> availableAutomarkCmids,
  Set<int> availableGroups,
  Set<String> frozenFields,
  bool? frozenSelfMark,
  bool? frozenAllowUpdate,
});

typedef _StatusEntry = ({
  int id,
  String acronym,
  String description,
  String gradeRaw,
  double grade,
  String availability,
  String studentAvailability,
  bool availableBeforeSession,
  bool setUnmarked,
  bool visible,
  bool deletable,
});

typedef _StatusPage = ({
  Uri action,
  int statusSet,
  String sesskey,
  List<_StatusEntry> statuses,
  List<int> availableSets,
});

class _AttendanceClient {
  _AttendanceClient(this.moodle, this.cmid);

  final MoodleZugang moodle;
  final int cmid;

  Uri _uri(String path, Map<String, String> params) =>
      Uri(path: path, queryParameters: params);

  Uri manageUri() => _uri(attendanceManagePath, {
    'id': '$cmid',
    'view': '$attendanceViewAll',
  });

  Uri sessionFormUri({int? sessionId}) => _uri(attendanceSessionsPath, {
    'id': '$cmid',
    'action':
        '${sessionId == null ? attendanceSessionActionAdd : attendanceSessionActionUpdate}',
    if (sessionId != null) 'sessionid': '$sessionId',
  });

  Uri preferencesUri({int statusSet = 0}) => _uri(attendancePreferencesPath, {
    'id': '$cmid',
    if (statusSet > 0) 'statusset': '$statusSet',
  });

  Future<Formular> settings() async {
    if (cmid < 1) throw MoodleFehler('Die cmid muss positiv sein.');
    final form = await formularHolen(
      moodle,
      '/course/modedit.php?update=$cmid',
    );
    if (form.modul != 'attendance' ||
        wertIn(form.felder, 'update') != '$cmid' ||
        !istNummer(wertIn(form.felder, 'instance')) ||
        form.kurs == null) {
      throw MoodleFehler(
        'cmid $cmid ist keine eindeutig lesbare Anwesenheit.',
      );
    }
    return form;
  }

  Future<Map<int, _SessionSummary>> listSessions() async {
    final caller = _AttendanceCaller(moodle, cmid);
    final response = await moodle.lesenAls(caller, manageUri());
    if (response.status != 200 ||
        attendanceRoute(Uri.parse(response.pfad), cmid) !=
            AttendanceRoute.manage) {
      throw MoodleFehler(
        'Moodle liefert die Terminliste von cmid $cmid nicht.',
      );
    }
    final doc = html.parse(response.text);
    final container = doc.querySelector('.attsessions_manage_table');
    if (container == null) {
      throw MoodleFehler(
        'Terminliste fehlt. Darf das angemeldete Konto Termine verwalten?',
      );
    }
    final sessions = <int, _SessionSummary>{};
    for (final row in container.querySelectorAll('table tbody tr')) {
      final checkbox = row.querySelector('input[name="sessid[]"][value]');
      if (checkbox == null) continue;
      final id = int.tryParse(checkbox.attributes['value'] ?? '');
      if (id == null || id < 1 || sessions.containsKey(id)) {
        throw MoodleFehler(
          'Ein Termin lässt sich seiner Nummer nicht eindeutig zuordnen.',
        );
      }
      final cells = row.querySelectorAll('td');
      if (cells.length < 6) {
        throw MoodleFehler('Moodle liefert eine unerwartete Terminzeile.');
      }
      var isGroupSession = false;
      int? groupId;
      var hasEditLink = false;
      var sawTakeLink = false;
      for (final link in cells.last.querySelectorAll('a[href]')) {
        final target = Uri.tryParse(
          response.moodlePfadVon(link.attributes['href']!) ?? '',
        );
        if (target == null) continue;
        if (target.path == attendanceSessionsPath &&
            target.queryParameters['id'] == '$cmid' &&
            target.queryParameters['action'] ==
                '$attendanceSessionActionUpdate' &&
            target.queryParameters['sessionid'] == '$id') {
          hasEditLink = true;
        }
        if (target.path == '/mod/attendance/take.php' &&
            target.queryParameters['id'] == '$cmid' &&
            target.queryParameters['sessionid'] == '$id') {
          sawTakeLink = true;
          final groupType = int.tryParse(
            target.queryParameters['grouptype'] ?? '',
          );
          if (groupType != null) {
            groupId = groupType;
            if (groupType > 0) isGroupSession = true;
          }
        }
      }
      if (!sawTakeLink) {
        // Fallback when the account has no take capability or the group was
        // deleted: group sessions carry a colon after the group label ("Gruppe: …").
        final typeText = cells[3].text.trim();
        if (typeText.contains(':')) isGroupSession = true;
      }
      sessions[id] = (
        id: id,
        dateLabel: cells[1].text.trim(),
        timeLabel: cells[2].text.trim(),
        isGroupSession: isGroupSession,
        groupId: groupId,
        editable: hasEditLink,
        descriptionHtml: cells[4].innerHtml,
      );
    }
    return sessions;
  }

  Future<_SessionEditor> loadSessionForm({
    int? sessionId,
    Map<int, _SessionSummary>? knownSessions,
  }) async {
    if (sessionId != null &&
        knownSessions != null &&
        !knownSessions.containsKey(sessionId)) {
      throw MoodleFehler(
        'Termin $sessionId steht nicht in der Terminliste von cmid $cmid.',
      );
    }
    final caller = _AttendanceCaller(moodle, cmid, sessionId: sessionId);
    final response = await moodle.lesenAls(
      caller,
      sessionFormUri(sessionId: sessionId),
    );
    final marker = sessionId == null
        ? '_qf__mod_attendance_form_addsession'
        : '_qf__mod_attendance_form_updatesession';
    final form = response.status == 200
        ? html
              .parse(response.text)
              .querySelectorAll('form')
              .where((f) => f.querySelector('input[name="$marker"]') != null)
              .firstOrNull
        : null;
    final actionPath = form == null
        ? null
        : response.moodlePfadVon(form.attributes['action'] ?? '');
    final actualAction = actionPath == null ? null : Uri.parse(actionPath);
    final submit = form?.querySelector('[name="submitbutton"]');
    if (form != null && submit == null && sessionId == null) {
      throw MoodleFehler(
        'Moodle bietet im Terminformular keine Schaltfläche zum Anlegen an '
        '(im Modus „Getrennte Gruppen“ fehlen möglicherweise Kursgruppen in der gewählten Gruppierung).',
      );
    }
    if (form == null ||
        submit == null ||
        actualAction == null ||
        attendanceRoute(actualAction, cmid, sessionId: sessionId) !=
            AttendanceRoute.sessionSave) {
      throw MoodleFehler('Moodle liefert kein passendes Terminformular.');
    }
    final fields = formularFelder(form);
    if (wertIn(fields, 'id') != '$cmid') {
      throw MoodleFehler('Das Terminformular gehört zu einem anderen Modul.');
    }
    if (sessionId != null && wertIn(fields, 'sessionid') != '$sessionId') {
      throw MoodleFehler('Das Terminformular gehört zu einer anderen Nummer.');
    }
    for (final requiredField in const [
      'sessiondate[day]',
      'sessiondate[month]',
      'sessiondate[year]',
      'sestime[starthour]',
      'sestime[startminute]',
      'sestime[endhour]',
      'sestime[endminute]',
      'sdescription[text]',
    ]) {
      if (wertIn(fields, requiredField) == null) {
        throw MoodleFehler(
          'Das Terminformular ist unvollständig ($requiredField fehlt).',
        );
      }
    }
    if (wertIn(fields, 'submitbutton') == null) {
      fields.add(MapEntry('submitbutton', submit.attributes['value'] ?? ''));
    }
    final isGroup = sessionId == null
        ? wertIn(fields, 'sessiontype') == '1'
        : (knownSessions?[sessionId]?.isGroupSession ?? false);
    final selfMarkBox = form.querySelector(
      'input[type="checkbox"][name="studentscanmark"]',
    );
    final allowUpdateBox = form.querySelector(
      'input[type="checkbox"][name="allowupdatestatus"]',
    );
    final frozenFields = <String>{};
    bool? frozenSelfMark;
    bool? frozenAllowUpdate;
    if (sessionId != null) {
      // Moodle's hardFreeze('automarkcmid,automark,studentscanmark,allowupdatestatus')
      // renders frozen checkboxes as <input type="checkbox" disabled> (skipped by
      // formularFelder) and frozen selects as plain static text (no <select>).
      if (selfMarkBox != null && selfMarkBox.attributes.containsKey('disabled')) {
        frozenFields.addAll(const [
          'studentscanmark',
          'allowupdatestatus',
          'automark',
          'automarkcmid',
        ]);
        frozenSelfMark = selfMarkBox.attributes.containsKey('checked');
        frozenAllowUpdate =
            allowUpdateBox?.attributes.containsKey('checked') ?? false;
      } else if (allowUpdateBox != null &&
          allowUpdateBox.attributes.containsKey('disabled')) {
        frozenFields.add('allowupdatestatus');
        frozenAllowUpdate = allowUpdateBox.attributes.containsKey('checked');
      }
      if (form.querySelector('select[name="automark"]') == null &&
          (form.querySelector('#fitem_id_automark') != null ||
              form.querySelector('input[type="hidden"][name="automark"]') !=
                  null)) {
        frozenFields.addAll(const ['automark', 'automarkcmid']);
      }
    }
    final canSelfMark =
        selfMarkBox != null && !selfMarkBox.attributes.containsKey('disabled');
    final canCalendar =
        form.querySelector('input[type="checkbox"][name="calendarevent"]') !=
        null;
    final canAbsenteeReport =
        form.querySelector('input[type="checkbox"][name="absenteereport"]') !=
        null;
    final automarkSelect = form.querySelector('select[name="automark"]');
    final canAutomark = automarkSelect != null;
    final hasRandomPassword =
        form.querySelector('input[type="checkbox"][name="randompassword"]') !=
        null;
    final availableStatusSets = <int>{};
    final statusSetSelect = form.querySelector('select[name="statusset"]');
    if (statusSetSelect != null) {
      for (final opt in statusSetSelect.querySelectorAll('option[value]')) {
        final v = int.tryParse(opt.attributes['value'] ?? '');
        if (v != null && v >= 0) availableStatusSets.add(v);
      }
    } else {
      final current = int.tryParse(wertIn(fields, 'statusset') ?? '0') ?? 0;
      availableStatusSets.add(current);
    }
    final availableAutomarkCmids = <int>{};
    final automarkCmidSelect = form.querySelector('select[name="automarkcmid"]');
    if (automarkCmidSelect != null) {
      for (final opt in automarkCmidSelect.querySelectorAll('option[value]')) {
        final v = int.tryParse(opt.attributes['value'] ?? '');
        if (v != null && v > 0) availableAutomarkCmids.add(v);
      }
    }
    final availableGroups = <int>{};
    final groupsSelect = form.querySelector('select[name="groups[]"]');
    if (groupsSelect != null) {
      for (final opt in groupsSelect.querySelectorAll('option[value]')) {
        final v = int.tryParse(opt.attributes['value'] ?? '');
        if (v != null && v > 0) availableGroups.add(v);
      }
    }
    return (
      action: actualAction,
      fields: fields,
      isGroupSession: isGroup,
      activeExtras: _detectActiveExtras(
        fields,
        frozenSelfMark: frozenSelfMark,
        frozenAllowUpdate: frozenAllowUpdate,
        frozenAutomark: frozenFields.contains('automark'),
      ),
      canSelfMark: canSelfMark,
      canCalendar: canCalendar,
      canAbsenteeReport: canAbsenteeReport,
      canAutomark: canAutomark,
      hasRandomPassword: hasRandomPassword,
      availableStatusSets: availableStatusSets,
      availableAutomarkCmids: availableAutomarkCmids,
      availableGroups: availableGroups,
      frozenFields: frozenFields,
      frozenSelfMark: frozenSelfMark,
      frozenAllowUpdate: frozenAllowUpdate,
    );
  }

  Future<void> checkSessionSaveAnswer(Antwort response, {required bool isAdd}) async {
    verbotenAblehnen(response);
    final target = response.ort == null
        ? null
        : response.moodlePfadVon(response.ort!);
    if (response.status >= 300 &&
        response.status < 400 &&
        target != null &&
        attendanceRoute(Uri.parse(target), cmid) == AttendanceRoute.manage) {
      return;
    }
    final marker = isAdd
        ? '_qf__mod_attendance_form_addsession'
        : '_qf__mod_attendance_form_updatesession';
    if (response.status == 200 &&
        html.parse(response.text).querySelector('form [name="$marker"]') !=
            null) {
      throw FormularAbgelehnt(
        'Moodle hat das Terminformular erneut angezeigt. Angaben (z. B. Datum vor Kursbeginn) in Moodle prüfen.',
      );
    }
    throw MoodleFehler(
      'Moodle hat die Terminänderung nicht eindeutig beantwortet (HTTP ${response.status}).',
    );
  }

  Future<_StatusPage> loadStatuses({int statusSet = 0}) async {
    if (statusSet < 0) {
      throw MoodleFehler('statussatz darf nicht negativ sein.');
    }
    final caller = _AttendanceCaller(moodle, cmid, statusSet: statusSet);
    final response = await moodle.lesenAls(
      caller,
      preferencesUri(statusSet: statusSet),
    );
    if (response.status != 200 ||
        attendanceRoute(
              Uri.parse(response.pfad),
              cmid,
              statusSet: statusSet,
            ) !=
            AttendanceRoute.preferences) {
      throw MoodleFehler(
        'Moodle liefert die Statussätze von cmid $cmid nicht.',
      );
    }
    final doc = html.parse(response.text);
    final form = doc.querySelector('form#preferencesform');
    if (form == null) {
      throw MoodleFehler(
        'Statusformular fehlt. Darf das angemeldete Konto Statussätze ändern?',
      );
    }
    return _parseStatusForm(doc, form, response, expectedStatusSet: statusSet);
  }

  _StatusPage _parseStatusForm(
    dom.Document doc,
    dom.Element form,
    Antwort response, {
    required int expectedStatusSet,
  }) {
    final actionPath = response.moodlePfadVon(form.attributes['action'] ?? '');
    final actualAction = actionPath == null ? null : Uri.parse(actionPath);
    if (actualAction == null ||
        attendanceRoute(actualAction, cmid, statusSet: expectedStatusSet) !=
            AttendanceRoute.preferencesSave) {
      throw MoodleFehler('Moodle liefert ein unerwartetes Statusformular.');
    }
    final sesskey = form
        .querySelector('input[name="sesskey"]')
        ?.attributes['value'];
    if (sesskey == null || sesskey.isEmpty) {
      throw MoodleFehler('Moodle liefert keinen Sitzungsschlüssel im Statusformular.');
    }
    final actualSet =
        int.tryParse(
          form.querySelector('input[name="statusset"]')?.attributes['value'] ??
              '',
        ) ??
        expectedStatusSet;
    final offeredSets = <int>{};
    for (final option in doc.querySelectorAll('select option[value]')) {
      // url_select values are local to wwwroot, also below a subfolder.
      final value = option.attributes['value'] ?? '';
      final path = value.startsWith(attendancePreferencesPath)
          ? value
          : response.moodlePfadVon(value);
      if (path == null) continue;
      final uri = Uri.tryParse(path);
      if (uri?.path == attendancePreferencesPath &&
          uri?.queryParameters['id'] == '$cmid') {
        final setNum = int.tryParse(uri!.queryParameters['statusset'] ?? '0');
        if (setNum != null && setNum >= 0) offeredSets.add(setNum);
      }
    }
    // Moodle's selector ends with "new status set" (highest number + 1).
    final sorted = offeredSets.toList()..sort();
    final availableSets = sorted.length > 1
        ? sorted.sublist(0, sorted.length - 1)
        : [0];
    if (!availableSets.contains(expectedStatusSet) ||
        actualSet != expectedStatusSet) {
      throw MoodleFehler(
        'Statussatz $expectedStatusSet gibt es in cmid $cmid nicht. Vorhanden: '
        '${availableSets.join(', ')}. Neue Statussätze legt die App nicht an.',
      );
    }
    final statuses = <_StatusEntry>[];
    final seenIds = <int>{};
    for (final row in form.querySelectorAll('table tbody tr')) {
      if (row.id == 'statuslastrow') continue;
      final acronymInput = row.querySelector('input[name^="acronym["]');
      if (acronymInput == null) continue;
      final match = RegExp(
        r'^acronym\[([1-9]\d*)\]$',
      ).firstMatch(acronymInput.attributes['name'] ?? '');
      if (match == null) continue;
      final id = int.parse(match.group(1)!);
      if (!seenIds.add(id)) {
        throw MoodleFehler('Doppelte Statusnummer $id im Statusformular.');
      }
      final descriptionInput = row.querySelector(
        'input[name="description[$id]"]',
      );
      final gradeInput = row.querySelector('input[name="grade[$id]"]');
      if (descriptionInput == null || gradeInput == null) {
        throw MoodleFehler('Statuszeile $id ist unvollständig.');
      }
      final gradeRaw = (gradeInput.attributes['value'] ?? '').trim();
      final grade = _parseGrade(gradeRaw);
      final availabilitySelect = row.querySelector(
        'select[name="availability[$id]"]',
      );
      final availability =
          availabilitySelect
              ?.querySelector('option[selected]')
              ?.attributes['value'] ??
          '';
      final studentAvailability =
          row
              .querySelector('input[name="studentavailability[$id]"]')
              ?.attributes['value'] ??
          '';
      final availableBefore =
          row
              .querySelector('input[name="availablebeforesession[$id]"]')
              ?.attributes
              .containsKey('checked') ??
          false;
      final setUnmarked =
          row
              .querySelector('input[name="setunmarked"][value="$id"]')
              ?.attributes
              .containsKey('checked') ??
          false;

      var visible = true;
      var deletable = false;
      for (final link in row.querySelectorAll('a[href]')) {
        final path = response.moodlePfadVon(link.attributes['href'] ?? '');
        if (path == null) continue;
        final uri = Uri.tryParse(path);
        if (uri?.path != attendancePreferencesPath ||
            uri?.queryParameters['statusid'] != '$id') {
          continue;
        }
        final action = uri!.queryParameters['action'];
        if (action == '$attendanceStatusActionDelete') deletable = true;
        if (action == '$attendanceStatusActionShow') visible = false;
        if (action == '$attendanceStatusActionHide') visible = true;
      }

      statuses.add((
        id: id,
        acronym: acronymInput.attributes['value'] ?? '',
        description: descriptionInput.attributes['value'] ?? '',
        gradeRaw: gradeRaw,
        grade: grade,
        availability: availability,
        studentAvailability: studentAvailability,
        availableBeforeSession: availableBefore,
        setUnmarked: setUnmarked,
        visible: visible,
        deletable: deletable,
      ));
    }
    return (
      action: actualAction,
      statusSet: actualSet,
      sesskey: sesskey,
      statuses: statuses,
      availableSets: availableSets,
    );
  }

  void checkPreferencesSaveAnswer(Antwort response) {
    verbotenAblehnen(response);
    if (response.status >= 300 && response.status < 400) {
      final target = response.ort == null
          ? null
          : response.moodlePfadVon(response.ort!);
      if (target != null &&
          attendanceRoute(Uri.parse(target), cmid) ==
              AttendanceRoute.preferences) {
        return;
      }
    }
    if (response.status == 200) {
      final doc = html.parse(response.text);
      final main = doc.querySelector('[role="main"]') ?? doc.body;
      if (main?.querySelector('.notifyproblem, .alert-danger') != null) {
        throw FormularAbgelehnt(
          'Moodle hat die Statusänderung abgelehnt. Angaben (Kürzel, Beschreibung, Punkte) prüfen.',
        );
      }
      if (doc.querySelector('form#preferencesform') != null) {
        return;
      }
    }
    throw MoodleFehler(
      'Moodle hat die Statusänderung nicht eindeutig beantwortet (HTTP ${response.status}).',
    );
  }
}

double _parseGrade(String raw) {
  final normalized = raw.replaceAll(',', '.').trim();
  if (normalized.isEmpty) return 0;
  return double.tryParse(normalized) ??
      (throw MoodleFehler('Ungültiger Punktewert im Statusformular: „$raw“.'));
}

List<String> _detectActiveExtras(
  Felder fields, {
  bool? frozenSelfMark,
  bool? frozenAllowUpdate,
  bool frozenAutomark = false,
}) {
  final extras = <String>[];
  bool isOn(String key) => wertIn(fields, key) == '1';
  if (frozenSelfMark ?? isOn('studentscanmark')) {
    extras.add('Selbsteintragung der Lernenden');
  }
  if (frozenAllowUpdate ?? isOn('allowupdatestatus')) {
    extras.add('Nachträgliche Änderung durch Lernende');
  }
  if (isOn('autoassignstatus')) extras.add('Automatische Statuszuweisung');
  if ((wertIn(fields, 'studentpassword') ?? '').trim().isNotEmpty) {
    extras.add('Passwort');
  }
  if (isOn('randompassword')) extras.add('Zufallspasswort');
  if (isOn('includeqrcode')) extras.add('QR-Code');
  if (isOn('rotateqrcode')) extras.add('Rotierender QR-Code');
  final automark = wertIn(fields, 'automark');
  if (frozenAutomark) {
    extras.add('Automatische Markierung (eingefroren)');
  } else if (automark != null && automark.isNotEmpty && automark != '0') {
    extras.add('Automatische Markierung');
  }
  if ((wertIn(fields, 'subnet') ?? '').trim().isNotEmpty) {
    extras.add('IP-Bereich');
  }
  final sharedIp = wertIn(fields, 'preventsharedip');
  if (sharedIp != null && sharedIp.isNotEmpty && sharedIp != '0') {
    extras.add('IP-Teilungssperre');
  }
  return extras;
}
