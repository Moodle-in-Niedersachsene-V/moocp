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
});

typedef _StatusState = ({
  Formular settings,
  _StatusPage page,
  bool untouched,
});

typedef _ParsedDate = ({int year, int month, int day});
typedef _ParsedTime = ({int hour, int minute});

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
  if (durationMinutes < 0) {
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

({
  String datum,
  String beginn,
  String ende,
  int dauerMinuten,
  String beschreibung,
})
_sessionDetailsFromFields(Felder fields) {
  final year = int.parse(wertIn(fields, 'sessiondate[year]')!);
  final month = int.parse(wertIn(fields, 'sessiondate[month]')!);
  final day = int.parse(wertIn(fields, 'sessiondate[day]')!);
  final sh = int.parse(wertIn(fields, 'sestime[starthour]')!);
  final sm = int.parse(wertIn(fields, 'sestime[startminute]')!);
  final eh = int.parse(wertIn(fields, 'sestime[endhour]')!);
  final em = int.parse(wertIn(fields, 'sestime[endminute]')!);
  final duration = (eh * 60 + em) - (sh * 60 + sm);
  return (
    datum: '$year-${_two(month)}-${_two(day)}',
    beginn: '${_two(sh)}:${_two(sm)}',
    ende: '${_two(eh)}:${_two(em)}',
    dauerMinuten: duration,
    beschreibung: wertIn(fields, 'sdescription[text]') ?? '',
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

void _validateStatusText(String value, {required String name, required int maxLen}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.runes.length > maxLen) {
    throw MoodleFehler('$name muss zwischen 1 und $maxLen Zeichen lang sein.');
  }
  if (RegExp(r'[<>]').hasMatch(trimmed)) {
    throw MoodleFehler('$name darf nur reinen Text enthalten.');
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
  final groupMode = int.tryParse(wertIn(settings.felder, 'groupmode') ?? '0') ?? 0;

  return jsonEncode({
    'cmid': cmid,
    'name': settings.name,
    'gruppenmodus': groupMode,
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
              'beschreibung_text': (html.parseFragment(s.descriptionHtml).text ?? '').trim()
            else
              'beschreibung': _sessionDetailsFromFields(editor.fields).beschreibung,
            if (editor != null) ...() {
              final details = _sessionDetailsFromFields(editor.fields);
              return {
                'datum': details.datum,
                'beginn': details.beginn,
                'ende': details.ende,
                'dauer_minuten': details.dauerMinuten,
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
        },
    ],
  });
}

/// Creates one common attendance session or updates an existing common session.
Future<String> writeAttendanceSession(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int? sessionId,
  String? date,
  String? startTime,
  int? durationMinutes,
  String? description,
}) async {
  if (sessionId == null &&
      (date == null || startTime == null || durationMinutes == null)) {
    throw MoodleFehler(
      'Ein neuer Termin braucht datum (JJJJ-MM-TT), beginn (HH:MM) und dauer_minuten.',
    );
  }
  if (sessionId != null && sessionId < 1) {
    throw MoodleFehler('termin muss eine positive Nummer sein.');
  }
  if (sessionId != null &&
      date == null &&
      startTime == null &&
      durationMinutes == null &&
      description == null) {
    throw MoodleFehler(
      'Mindestens eines von datum, beginn, dauer_minuten oder beschreibung angeben.',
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
    final editor = await client.loadSessionForm(
      sessionId: sessionId,
      knownSessions: sessions,
    );
    if (editor.isGroupSession) {
      throw MoodleFehler('moocp legt und ändert nur gemeinsame Termine.');
    }
    return (settings: settings, sessions: sessions, editor: editor);
  }

  Felder buildWantedFields(_SessionEditor editor) {
    final fields = [...editor.fields];
    final current = _sessionDetailsFromFields(fields);

    final targetDate = parsedDate ?? _parseIsoDate(current.datum);
    final targetStart = parsedStart ?? _parseTime(current.beginn);
    final targetDuration = durationMinutes ?? current.dauerMinuten;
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
    }

    if (sessionId == null) {
      // Single common session; force all self-marking, password, QR, automark
      // and subnet options off regardless of instance defaults.
      setze(fields, 'sessiontype', '0');
      fields.removeWhere(
        (f) => const {
          'addmultiply',
          'studentscanmark',
          'allowupdatestatus',
          'autoassignstatus',
          'randompassword',
          'includeqrcode',
          'rotateqrcode',
          'usedefaultsubnet',
          'sdays[Mon]',
          'sdays[Tue]',
          'sdays[Wed]',
          'sdays[Thu]',
          'sdays[Fri]',
          'sdays[Sat]',
          'sdays[Sun]',
        }.contains(f.key),
      );
      if (wertIn(fields, 'studentpassword') != null) {
        setze(fields, 'studentpassword', '');
      }
      if (wertIn(fields, 'automark') != null) {
        setze(fields, 'automark', '0');
      }
      if (wertIn(fields, 'automarkcmid') != null) {
        setze(fields, 'automarkcmid', '0');
      }
      if (wertIn(fields, 'subnet') != null) {
        setze(fields, 'subnet', '');
      }
      if (wertIn(fields, 'preventsharedip') != null) {
        setze(fields, 'preventsharedip', '0');
      }
      if (wertIn(fields, 'preventsharediptime') != null) {
        setze(fields, 'preventsharediptime', '');
      }
    }
    return fields;
  }

  Map<String, String> stableSession(Felder fields) {
    final details = _sessionDetailsFromFields(fields);
    return {
      'datum': details.datum,
      'beginn': details.beginn,
      'ende': details.ende,
      'beschreibung': normalisiert(details.beschreibung),
      'zusatzoptionen': _detectActiveExtras(fields).join(','),
    };
  }

  int? savedSessionId = sessionId;
  List<String> preservedExtras = const [];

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
      stand: (s) => {
        'name': s.settings.name,
        'gruppenmodus': wertIn(s.settings.felder, 'groupmode') ?? '0',
        for (final entry in s.sessions.entries)
          'termin ${entry.key}': jsonEncode([
            entry.value.dateLabel,
            entry.value.timeLabel,
            entry.value.isGroupSession,
            vergleichbaresHtml(entry.value.descriptionHtml),
          ]),
        ...stableSession(s.editor.fields),
      },
      zielstand: (s) => stableSession(buildWantedFields(s.editor)),
      anfrage: (s) async {
        final wanted = _sessionDetailsFromFields(buildWantedFields(s.editor));
        preservedExtras = s.editor.activeExtras;
        return FreigabeAnfrage(
          titel: sessionId == null
              ? 'Anwesenheitstermin anlegen?'
              : 'Anwesenheitstermin ändern?',
          testziel: Testziel(kurse: [s.settings.kurs]),
          punkte: [
            await kursBezeichnung(moodle, s.settings.kurs!),
            'Anwesenheit „${s.settings.name}“ (cmid $cmid)',
            if (sessionId != null) 'Termin Nr. $sessionId',
            if (sessionId != null)
              () {
                final old = _sessionDetailsFromFields(s.editor.fields);
                return 'Bisher: ${old.datum}, ${old.beginn}–${old.ende}, '
                    'Beschreibung: ${(html.parseFragment(old.beschreibung).text ?? '').trim()}';
              }(),
            'Datum: ${wanted.datum}, ${wanted.beginn}–${wanted.ende} (${wanted.dauerMinuten} Min.)',
            if (description != null)
              'Beschreibung: ${(html.parseFragment(description).text ?? '').trim()}',
            if (sessionId == null)
              'Gemeinsamer Termin ohne Selbsteintragung, Passwort, QR-Code, automatische Markierung und IP-Bereich.',
            if (sessionId != null && s.editor.activeExtras.isNotEmpty)
              'Vorhandene Zusatzoptionen bleiben unverändert: ${s.editor.activeExtras.join(', ')}.',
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
            final fields = buildWantedFields(s.editor);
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
        preservedExtras = afterEditor.activeExtras;
        final expected = stableSession(buildWantedFields(s.editor));
        final actual = stableSession(afterEditor.fields);
        return Rueckprobe(
          abweichungen: [
            for (final entry in expected.entries)
              if (actual[entry.key] != entry.value) 'Termin $targetId: ${entry.key}',
          ],
          nichtGeprueft: [
            if (preservedExtras.isNotEmpty) 'Einzelwerte der vorhandenen Zusatzoptionen',
          ],
        );
      },
      meldung: (s, ok) {
        if (!ok) {
          return 'Terminänderung in „${s.settings.name}“ weicht vom Auftrag ab.';
        }
        final extraNote = preservedExtras.isEmpty
            ? ''
            : ' Beibehaltene Zusatzoptionen: ${preservedExtras.join(', ')}.';
        return 'Termin Nr. $savedSessionId in „${s.settings.name}“ gespeichert.$extraNote';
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
});

typedef AttendanceStatusAdd = ({
  String acronym,
  String description,
  double grade,
});

/// Updates existing statuses (acronym/description/grade) and/or adds a new
/// status in an attendance status set. Never deletes or hides statuses.
Future<String> writeAttendanceStatuses(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int statusSet = 0,
  List<AttendanceStatusUpdate> updates = const [],
  AttendanceStatusAdd? add,
}) async {
  if (statusSet < 0) {
    throw MoodleFehler('statussatz darf nicht negativ sein.');
  }
  if (updates.isEmpty && add == null) {
    throw MoodleFehler(
      'Mindestens aendern oder hinzufuegen muss angegeben werden.',
    );
  }
  final updateMap = <int, AttendanceStatusUpdate>{};
  for (final u in updates) {
    if (u.id < 1) throw MoodleFehler('Statusnummer muss positiv sein.');
    if (updateMap.containsKey(u.id)) {
      throw MoodleFehler('Status ${u.id} darf nur einmal in aendern stehen.');
    }
    if (u.acronym == null && u.description == null && u.grade == null) {
      throw MoodleFehler(
        'Status ${u.id} braucht mindestens kuerzel, beschreibung oder punkte.',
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

  Future<_StatusState> readState() async {
    final settings = await client.settings();
    final page = await client.loadStatuses(statusSet: statusSet);
    final ids = page.statuses.map((s) => s.id).toSet();
    for (final id in updateMap.keys) {
      if (!ids.contains(id)) {
        throw MoodleFehler(
          'Status $id steht nicht im Statussatz $statusSet von cmid $cmid.',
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
      'status ${st.id}': () {
        final u = updateMap[st.id];
        return jsonEncode([
          (u?.acronym ?? st.acronym).trim(),
          (u?.description ?? st.description).trim(),
          _formatGrade(u?.grade ?? st.grade),
          st.visible,
          st.availability,
          st.studentAvailability,
          st.availableBeforeSession,
          st.setUnmarked,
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
      fields.add(MapEntry('availability[${st.id}]', st.availability));
      fields.add(
        MapEntry('studentavailability[${st.id}]', st.studentAvailability),
      );
      if (st.availableBeforeSession) {
        fields.add(MapEntry('availablebeforesession[${st.id}]', 'on'));
      }
      if (st.setUnmarked) {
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
        final highest = s.page.statuses
            .where((st) => st.visible)
            .fold(0.0, (max, st) => st.grade > max ? st.grade : max);
        final raisesMaximum = add != null && add.grade > highest;
        final requiresAlways = (updateMap.isNotEmpty || raisesMaximum) && !s.untouched;
        final byId = {for (final st in s.page.statuses) st.id: st};
        return FreigabeAnfrage(
          titel: updateMap.isNotEmpty
              ? 'Anwesenheitsstatus ändern?'
              : 'Anwesenheitsstatus hinzufügen?',
          testziel: Testziel(kurse: [s.settings.kurs]),
          punkte: [
            await kursBezeichnung(moodle, s.settings.kurs!),
            'Anwesenheit „${s.settings.name}“ (cmid $cmid), Statussatz ${s.page.statusSet}',
            if (updateMap.isNotEmpty)
              'Warnung: Änderungen an bestehenden Status (Kürzel, Beschreibung, Punkte) wirken rückwirkend auf bereits erfasste Einträge.',
            for (final u in updates)
              () {
                final old = byId[u.id]!;
                return 'Ändern Nr. ${u.id}: '
                    '${old.acronym} (${old.description}, ${_formatGrade(old.grade)} Pkt.) → '
                    '${(u.acronym ?? old.acronym).trim()} '
                    '(${(u.description ?? old.description).trim()}, '
                    '${_formatGrade(u.grade ?? old.grade)} Pkt.)';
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
          knopf: 'Speichern',
          ohneEntscheidung: 'wird nichts geändert',
        );
      },
      aktionen: (s) => [
        if (updateMap.isNotEmpty)
          Schreibaktion('Status aktualisieren', () async {
            final caller = _AttendanceCaller(
              moodle,
              cmid,
              statusSet: s.page.statusSet,
              allowedStatusIds: s.page.statuses.map((st) => st.id).toSet(),
            );
            final fields = buildSaveFields(s.page);
            return () async => client.checkPreferencesSaveAnswer(
              await moodle.sendenAls(caller, s.page.action, fields),
            );
          }),
        if (add != null)
          Schreibaktion('Status hinzufügen', () async {
            final pageForAdd = updateMap.isEmpty
                ? s.page
                : await client.loadStatuses(statusSet: s.page.statusSet);
            final caller = _AttendanceCaller(
              moodle,
              cmid,
              statusSet: pageForAdd.statusSet,
            );
            final fields = buildAddFields(pageForAdd);
            return () async => client.checkPreferencesSaveAnswer(
              await moodle.sendenAls(caller, pageForAdd.action, fields),
            );
          }),
      ],
      pruefen: (s) async {
        final after = await client.loadStatuses(statusSet: s.page.statusSet);
        final beforeIds = s.page.statuses.map((st) => st.id).toSet();
        final afterById = {for (final st in after.statuses) st.id: st};
        final deviations = <String>[];

        for (final before in s.page.statuses) {
          final actual = afterById[before.id];
          if (actual == null) {
            deviations.add('Status ${before.id} fehlt nach dem Speichern');
            continue;
          }
          final u = updateMap[before.id];
          final expAcronym = (u?.acronym ?? before.acronym).trim();
          final expDesc = (u?.description ?? before.description).trim();
          final expGrade = _formatGrade(u?.grade ?? before.grade);
          if (actual.acronym.trim() != expAcronym) {
            deviations.add('Status ${before.id}: kuerzel');
          }
          if (actual.description.trim() != expDesc) {
            deviations.add('Status ${before.id}: beschreibung');
          }
          if (_formatGrade(actual.grade) != expGrade) {
            deviations.add('Status ${before.id}: punkte');
          }
          if (actual.visible != before.visible) {
            deviations.add('Status ${before.id}: sichtbar');
          }
          if (actual.availability != before.availability ||
              actual.studentAvailability != before.studentAvailability ||
              actual.availableBeforeSession != before.availableBeforeSession ||
              actual.setUnmarked != before.setUnmarked) {
            deviations.add('Status ${before.id}: Verfügbarkeit oder Nichtmarkierung');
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
        ];
        return 'Statussatz ${s.page.statusSet} in „${s.settings.name}“ gespeichert (${parts.join(', ')}).';
      },
    ),
  );
  return result.text;
}
