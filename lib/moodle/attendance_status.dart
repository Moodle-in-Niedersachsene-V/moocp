part of 'attendance.dart';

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
                String fmtAvail(String av, String mins) => switch (av) {
                  '0' => 'nie',
                  '1' => '$mins Min.',
                  _ => 'immer',
                };
                final newAvail = resolveAvailability(old, u);
                final newBefore =
                    u.availableBeforeSession ?? old.availableBeforeSession;
                final newUnmarked = resolveSetUnmarked(old, s.page.statuses);
                final extras = <String>[];
                if (newAvail.availability != old.availability ||
                    newAvail.studentAvailability != old.studentAvailability) {
                  extras.add(
                    'Verfügbarkeit: ${fmtAvail(old.availability, old.studentAvailability)} → ${fmtAvail(newAvail.availability, newAvail.studentAvailability)}',
                  );
                }
                if (newBefore != old.availableBeforeSession) {
                  extras.add(
                    'vor Termin: ${old.availableBeforeSession ? 'ja' : 'nein'} → ${newBefore ? 'ja' : 'nein'}',
                  );
                }
                if (newUnmarked != old.setUnmarked) {
                  extras.add(
                    'automatisch unmarkiert: ${old.setUnmarked ? 'ja' : 'nein'} → ${newUnmarked ? 'ja' : 'nein'}',
                  );
                }
                if (u.visible != null && u.visible != old.visible) {
                  extras.add(u.visible! ? 'einblenden' : 'ausblenden');
                }
                final extraText = extras.isEmpty ? '' : '; ${extras.join(', ')}';
                return 'Ändern Nr. ${u.id}: '
                    '${old.acronym} (${old.description}, ${_formatGrade(old.grade)} Pkt.) → '
                    '${(u.acronym ?? old.acronym).trim()} '
                    '(${(u.description ?? old.description).trim()}, '
                    '${_formatGrade(u.grade ?? old.grade)} Pkt.)$extraText';
              }(),
            if (requestedUnmarkedId != null)
              for (final prev in s.page.statuses)
                if (prev.setUnmarked &&
                    prev.id != requestedUnmarkedId &&
                    !updateMap.containsKey(prev.id))
                  'Hinweis: „automatisch unmarkiert“ wechselt von Nr. ${prev.id} (${prev.acronym}) auf Nr. $requestedUnmarkedId.',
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
        final byId = {for (final st in s.page.statuses) st.id: st};
        // Moodle's ACTION_HIDE/ACTION_SHOW calls attendance_update_status with
        // default availablebeforesession=false and setunmarked=false, resetting
        // both fields. Run visibility toggles BEFORE ACTION_SAVE, and also run
        // ACTION_SAVE whenever a toggled status had either flag set.
        final visResetsFlags = visChanges.any((v) {
          final st = byId[v.id]!;
          return st.availableBeforeSession || st.setUnmarked;
        });
        final hasFormSave = needsFormSave(s.page) || visResetsFlags;
        var needReload = false;
        Future<_StatusPage> currentPage() async => needReload
            ? client.loadStatuses(statusSet: s.page.statusSet)
            : s.page;

        return [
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
          if (hasFormSave)
            Schreibaktion('Status aktualisieren', () async {
              final page = await currentPage();
              final caller = _AttendanceCaller(
                moodle,
                cmid,
                statusSet: page.statusSet,
                allowedStatusIds: page.statuses.map((st) => st.id).toSet(),
              );
              // Use s.page as base for unchanged flags so ACTION_HIDE/SHOW
              // resets do not wipe existing availableBeforeSession/setUnmarked.
              final fields = buildSaveFields(s.page);
              needReload = true;
              return () async => client.checkPreferencesSaveAnswer(
                await moodle.sendenAls(caller, page.action, fields),
              );
            }),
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
