part of 'attendance.dart';

Future<String> writeAttendanceSession(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int? sessionId,
  int? templateSessionId,
  List<int>? groupIds,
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
  if (sessionId != null && groupIds != null) {
    throw MoodleFehler(
      'gruppen lässt sich nur beim Anlegen neuer Termine angeben; die Gruppe eines bestehenden Termins ist in Moodle fest.',
    );
  }
  final List<int>? normalizedGroups;
  if (groupIds != null) {
    if (groupIds.isEmpty) {
      throw MoodleFehler(
        'gruppen muss mindestens eine positive Gruppennummer enthalten (oder weglassen für einen gemeinsamen Termin).',
      );
    }
    final seenGroups = <int>{};
    for (final gid in groupIds) {
      if (gid < 1) {
        throw MoodleFehler('Jede Gruppennummer in gruppen muss positiv sein.');
      }
      if (!seenGroups.add(gid)) {
        throw MoodleFehler('Gruppe $gid darf in gruppen nur einmal stehen.');
      }
    }
    normalizedGroups = List.unmodifiable(groupIds);
  } else {
    normalizedGroups = null;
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
    if (sessionId == null) {
      if (groupMode == 0 && normalizedGroups != null) {
        throw MoodleFehler(
          'Die Anwesenheit steht auf „Keine Gruppen“. Gruppentermine sind nur im Modus „Getrennte Gruppen“ oder „Sichtbare Gruppen“ möglich.',
        );
      }
      if (groupMode == 1 && normalizedGroups == null) {
        throw MoodleFehler(
          'Die Anwesenheit steht auf „Getrennte Gruppen“. Bitte gruppen (Gruppennummern aus gruppierungen_lesen) angeben.',
        );
      }
    }
    final sessions = await client.listSessions();
    if (sessionId != null) {
      final summary = sessions[sessionId];
      if (summary == null) {
        throw MoodleFehler(
          'Termin $sessionId steht nicht in der Terminliste von cmid $cmid.',
        );
      }
      if (!summary.editable) {
        throw MoodleFehler(
          'Termin $sessionId ist in Moodle nicht bearbeitbar (z. B. Gruppe gelöscht).',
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
      if (!templateSummary.editable) {
        throw MoodleFehler(
          'Vorlagetermin $templateSessionId ist in Moodle nicht lesbar (z. B. Gruppe gelöscht).',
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
      // Single date (no series); common or group session(s).
      fields.removeWhere(
        (f) => const {
          'addmultiply',
          'groups[]',
          'sdays[Mon]',
          'sdays[Tue]',
          'sdays[Wed]',
          'sdays[Thu]',
          'sdays[Fri]',
          'sdays[Sat]',
          'sdays[Sun]',
        }.contains(f.key),
      );
      if (normalizedGroups != null) {
        for (final gid in normalizedGroups) {
          if (!editor.availableGroups.contains(gid)) {
            final offered = editor.availableGroups.isEmpty
                ? 'keine'
                : ([...editor.availableGroups]..sort()).join(', ');
            throw MoodleFehler(
              'Gruppe $gid steht im Terminformular nicht zur Auswahl (verfügbar: $offered).',
            );
          }
        }
        setze(fields, 'sessiontype', '1');
        for (final gid in normalizedGroups) {
          fields.add(MapEntry('groups[]', '$gid'));
        }
      } else {
        setze(fields, 'sessiontype', '0');
      }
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
    final currentSelfMark = editor.frozenSelfMark ?? current.studentsCanMark;
    final currentAllowUpdate =
        editor.frozenAllowUpdate ?? current.allowUpdateStatus;
    final startSelfMark = sessionId != null
        ? currentSelfMark
        : (state.templateEditor?.frozenSelfMark ??
              template?.studentsCanMark ??
              false);
    final startAllowUpdate = sessionId != null
        ? currentAllowUpdate
        : (state.templateEditor?.frozenAllowUpdate ??
              template?.allowUpdateStatus ??
              false);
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
    if (state.templateEditor != null &&
        state.templateEditor!.frozenFields.contains('automark') &&
        options.automark == null) {
      throw MoodleFehler(
        'Der Vorlagetermin hat eine abgeschlossene automatische Markierung; Moodle zeigt deren ursprünglichen Modus nicht mehr als Auswahlwert an. Bitte automatische_markierung beim neuen Termin ausdrücklich angeben (aus, ja, unmarkiert oder abschluss).',
      );
    }
    if (wantRotateQr &&
        ((options.studentPassword ?? '').isNotEmpty ||
            options.randomPassword == true ||
            options.includeQrCode == true)) {
      throw MoodleFehler(
        'Der Termin/Vorlagetermin nutzt qr_code_rotierend: true. Für ein festes Passwort, Zufallspasswort oder statischen QR-Code zusätzlich qr_code_rotierend: false angeben.',
      );
    }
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
    if (editor.frozenFields.contains('studentscanmark')) {
      if (options.studentsCanMark != null &&
          options.studentsCanMark != currentSelfMark) {
        throw MoodleFehler(
          'Selbsteintragung ist an diesem Termin nach automatischer Markierung eingefroren.',
        );
      }
    } else if (wantSelfMark && !editor.canSelfMark) {
      throw MoodleFehler(
        'Die Moodle-Instanz bietet keine Selbsteintragung durch Lernende an.',
      );
    }
    if (options.allowUpdateStatus != null &&
        options.allowUpdateStatus != currentAllowUpdate &&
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
    if (editor.frozenFields.contains('automark')) {
      if (automarkCode != null) {
        throw MoodleFehler(
          'automatische_markierung ist an diesem Termin nach automatischer Markierung eingefroren.',
        );
      }
    } else if (wantAutomark != 0 && !editor.canAutomark) {
      throw MoodleFehler(
        'automatische_markierung ist erst verfügbar, wenn im Statussatz ein Status für „Automatisch setzen, wenn nicht markiert“ gewählt ist.',
      );
    }
    if (editor.frozenFields.contains('automarkcmid') &&
        options.automarkCmid != null) {
      throw MoodleFehler(
        'automatische_markierung_aktivitaet ist an diesem Termin nach automatischer Markierung eingefroren.',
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
    if (editor.canSelfMark || editor.frozenFields.contains('studentscanmark')) {
      if (!editor.frozenFields.contains('studentscanmark')) {
        _setCheckbox(fields, 'studentscanmark', wantSelfMark);
      }
      if (!editor.frozenFields.contains('allowupdatestatus')) {
        _setCheckbox(fields, 'allowupdatestatus', wantAllowUpdate);
      }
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
    bool canAbsenteeReport = true,
    bool? frozenSelfMark,
    bool? frozenAllowUpdate,
    bool frozenAutomark = false,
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
      if (canAbsenteeReport) 'abwesenheitsbericht': '${d.absenteeReport}',
      'selbsteintragung': '${frozenSelfMark ?? d.studentsCanMark}',
      'status_aenderbar': '${frozenAllowUpdate ?? d.allowUpdateStatus}',
      'vorlauf_sekunden': '${d.earlyOpenSeconds}',
      'automatische_zuweisung': '${d.autoAssignStatus}',
      'passwort': generatedPassword
          ? (d.studentPassword.isNotEmpty ? '<erzeugt>' : '')
          : d.studentPassword,
      'qr_code': '${d.includeQrCode}',
      'qr_code_rotierend': '${d.rotateQrCode}',
      'automatische_markierung': frozenAutomark ? 'eingefroren' : '${d.automark}',
      'automatische_markierung_aktivitaet': frozenAutomark
          ? 'eingefroren'
          : '${d.automark == 3 ? d.automarkCmid : 0}',
      'subnet': effectiveSubnet,
      'ip_teilung': '${d.preventSharedIp}',
      'ip_teilung_minuten':
          '${d.preventSharedIp == 1 ? (d.preventSharedIpTime ?? '') : ''}',
    };
  }

  List<int> savedSessionIds = [?sessionId];
  final generatedPasswords = <int, String>{};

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
          ...stableSession(
            s.editor.fields,
            activitySubnet: actSub,
            canAbsenteeReport: s.editor.canAbsenteeReport,
            frozenSelfMark: s.editor.frozenSelfMark,
            frozenAllowUpdate: s.editor.frozenAllowUpdate,
            frozenAutomark: s.editor.frozenFields.contains('automark'),
          ),
          if (s.templateEditor != null)
            for (final e in stableSession(
              s.templateEditor!.fields,
              activitySubnet: actSub,
              canAbsenteeReport: s.templateEditor!.canAbsenteeReport,
              frozenSelfMark: s.templateEditor!.frozenSelfMark,
              frozenAllowUpdate: s.templateEditor!.frozenAllowUpdate,
              frozenAutomark: s.templateEditor!.frozenFields.contains(
                'automark',
              ),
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
          canAbsenteeReport: s.editor.canAbsenteeReport,
          frozenSelfMark: s.editor.frozenSelfMark,
          frozenAllowUpdate: s.editor.frozenAllowUpdate,
          frozenAutomark: s.editor.frozenFields.contains('automark'),
        );
      },
      anfrage: (s) async {
        final wantedFields = buildWantedFields(s);
        final wanted = _sessionDetailsFromFields(wantedFields);
        final extras = _detectActiveExtras(
          wantedFields,
          frozenSelfMark: s.editor.frozenSelfMark,
          frozenAllowUpdate: s.editor.frozenAllowUpdate,
          frozenAutomark: s.editor.frozenFields.contains('automark'),
        );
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
            if (normalizedGroups != null)
              'Gruppentermine für Gruppe(n): ${normalizedGroups.join(', ')} (${normalizedGroups.length} ${normalizedGroups.length == 1 ? 'Termin' : 'Termine'})',
            if (sessionId != null)
              s.sessions[sessionId]!.isGroupSession
                  ? 'Gruppentermin Nr. $sessionId${s.sessions[sessionId]!.groupId != null ? ' (Gruppe Nr. ${s.sessions[sessionId]!.groupId})' : ''}'
                  : 'Termin Nr. $sessionId',
            if (sessionId != null)
              () {
                final old = _sessionDetailsFromFields(s.editor.fields);
                final oldExtras = s.editor.activeExtras;
                final extraPart = oldExtras.isEmpty
                    ? ''
                    : ', Optionen: ${oldExtras.join(', ')}';
                return 'Bisher: ${old.datum}, ${old.beginn}–${old.ende}, '
                    'Beschreibung: ${(html.parseFragment(old.beschreibung).text ?? '').trim()}$extraPart';
              }(),
            'Datum: ${wanted.datum}, ${wanted.beginn}–${wanted.ende} (${wanted.dauerMinuten} Min.)',
            if (wanted.beschreibung.trim().isNotEmpty)
              'Beschreibung: ${(html.parseFragment(wanted.beschreibung).text ?? '').trim()}',
            if (extras.isEmpty)
              normalizedGroups != null
                  ? 'Gruppentermin ohne Selbsteintragung, Passwort, QR-Code, automatische Markierung und IP-Bereich.'
                  : 'Gemeinsamer Termin ohne Selbsteintragung, Passwort, QR-Code, automatische Markierung und IP-Bereich.'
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
        final List<int> targetIds;
        final deviations = <String>[];
        if (sessionId == null) {
          final expectedCount = normalizedGroups?.length ?? 1;
          final newIds = after.keys
              .where((id) => !s.sessions.containsKey(id))
              .toList()
            ..sort();
          if (newIds.length != expectedCount) {
            throw MoodleFehler(
              'Neue Termine nicht eindeutig gefunden (erwartet: $expectedCount, gefunden: ${newIds.length}).',
            );
          }
          if (normalizedGroups != null) {
            final actualGroups = {
              for (final id in newIds)
                if (after[id]?.groupId != null) after[id]!.groupId!,
            };
            if (actualGroups.length != normalizedGroups.length ||
                !normalizedGroups.every(actualGroups.contains)) {
              deviations.add(
                'Gruppenzuordnung weicht ab (erwartet: ${normalizedGroups.join(', ')})',
              );
            }
          }
          targetIds = newIds;
        } else {
          if (!after.containsKey(sessionId)) {
            return const Rueckprobe(
              abweichungen: [
                'Termin fehlt in der Liste (liegt er vor dem Kursbeginn, blendet Moodle ihn aus)',
              ],
            );
          }
          targetIds = [sessionId];
        }
        savedSessionIds = targetIds;
        final actSub = (wertIn(s.settings.felder, 'subnet') ?? '').trim();
        final wantedFields = buildWantedFields(s);
        final wantedDetails = _sessionDetailsFromFields(wantedFields);
        final genPw = wantedDetails.randomPassword || wantedDetails.rotateQrCode;
        for (final targetId in targetIds) {
          final afterEditor = await client.loadSessionForm(
            sessionId: targetId,
            knownSessions: after,
          );
          final afterDetails = _sessionDetailsFromFields(afterEditor.fields);
          if (genPw && afterDetails.studentPassword.isNotEmpty) {
            generatedPasswords[targetId] = afterDetails.studentPassword;
          }
          final expected = stableSession(
            wantedFields,
            activitySubnet: actSub,
            generatedPassword: genPw,
            canAbsenteeReport: afterEditor.canAbsenteeReport,
            frozenSelfMark: s.editor.frozenSelfMark,
            frozenAllowUpdate: s.editor.frozenAllowUpdate,
            frozenAutomark: s.editor.frozenFields.contains('automark'),
          );
          if (genPw) {
            expected['passwort'] = '<erzeugt>';
          }
          final actual = stableSession(
            afterEditor.fields,
            activitySubnet: actSub,
            generatedPassword: genPw,
            canAbsenteeReport: afterEditor.canAbsenteeReport,
            frozenSelfMark: afterEditor.frozenSelfMark,
            frozenAllowUpdate: afterEditor.frozenAllowUpdate,
            frozenAutomark: afterEditor.frozenFields.contains('automark'),
          );
          for (final entry in expected.entries) {
            if (actual[entry.key] != entry.value) {
              deviations.add('Termin $targetId: ${entry.key}');
            }
          }
        }
        return Rueckprobe(abweichungen: deviations);
      },
      meldung: (s, ok) {
        if (!ok) {
          return 'Terminänderung in „${s.settings.name}“ weicht vom Auftrag ab.';
        }
        if (savedSessionIds.length == 1) {
          final id = savedSessionIds.single;
          final pw = generatedPasswords[id];
          final pwNote = pw == null ? '' : ' Erzeugtes Passwort: $pw.';
          return 'Termin Nr. $id in „${s.settings.name}“ gespeichert.$pwNote';
        }
        final pwNote = generatedPasswords.isEmpty
            ? ''
            : ' Erzeugte Passwörter: ${generatedPasswords.entries.map((e) => 'Nr. ${e.key}=${e.value}').join(', ')}.';
        return '${savedSessionIds.length} Gruppentermine (Nr. ${savedSessionIds.join(', ')}) in „${s.settings.name}“ gespeichert.$pwNote';
      },
    ),
  );
  return result.text;
}

