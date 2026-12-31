import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/attendance.dart';
import '../../moodle/moodle_antwort.dart';
import '../werkzeug_bereich.dart';

bool? _boolOder(Map<String, dynamic> a, String n) {
  final v = a[n];
  if (v == null) return null;
  if (v is bool) return v;
  throw MoodleFehler('$n muss true oder false sein.');
}

void attendanceRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final terminSchema = JsonSchema.integer(
    description: 'Terminnummer (sessionid) aus anwesenheit_lesen',
  );
  final statussatzSchema = JsonSchema.integer(
    description: 'Nummer eines vorhandenen Statussatzes (0-basiert, Standard 0)',
  );

  aufrufe.registrieren(
    server,
    'anwesenheit_lesen',
    titel: 'Anwesenheit lesen',
    beschreibung:
        'Liest Termine (Nummer, Anzeige von Datum/Zeit, gemeinsamer oder Gruppentermin, Beschreibung) '
        'und den Statussatz (Nummer, Kürzel, Beschreibung, Punkte, Sichtbarkeit, Löschbarkeit, Verfügbarkeit, Nichtmarkierung) einer Anwesenheit (mod_attendance). '
        'Mit termin liest es zusätzlich alle Einstellungen dieses Termins (Datum, Beginn, Ende, Dauer, Statussatz, Kalender, Abwesenheitsbericht, '
        'Selbsteintragung, Passwort als Wegwerfkennwort, QR-Code, automatische Markierung, IP-Bereich und IP-Teilung), auch zur Nutzung als Vorlage. '
        'Anwesenheitslisten, personenbezogene Einträge und deren Auswertung bleiben gesperrt.',
    parameter: {
      'cmid': cmidSchema,
      'termin': terminSchema,
      'statussatz': statussatzSchema,
    },
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readAttendance(
      moodle,
      zahl(a, 'cmid'),
      sessionId: zahlOder(a, 'termin'),
      statusSet: zahlOder(a, 'statussatz') ?? 0,
    ),
  );

  aufrufe.registrieren(
    server,
    'anwesenheit_termin_setzen',
    titel: 'Anwesenheitstermin anlegen oder ändern',
    beschreibung:
        'Legt einen gemeinsamen Termin oder Gruppentermine an (wenn termin fehlt; braucht datum, sowie beginn und dauer_minuten oder vorlage_termin; '
        'bei getrennten Gruppen zusätzlich gruppen mit Gruppennummern aus gruppierungen_lesen) '
        'oder ändert einen vorhandenen gemeinsamen oder Gruppentermin (wenn termin angegeben ist). '
        'Mit vorlage_termin übernimmt ein neuer Termin Uhrzeit, Dauer, Beschreibung und alle Optionen eines vorhandenen Termins derselben Aktivität; '
        'zusätzlich angegebene Parameter überschreiben die Vorlage. '
        'Alle Moodle-Terminoptionen sind setzbar (Kalender, Abwesenheitsbericht, Statussatz, Selbsteintragung, Statusänderung, Vorlauf, automatische Zuweisung, '
        'Passwort als Wegwerfkennwort, Zufallspasswort, QR-Code, rotierender QR-Code, automatische Markierung, IP-Bereich, IP-Teilung). '
        'Ohne Angabe bleiben Zusatzoptionen bei neuen Terminen aus (Kalender/Abwesenheitsbericht auf Moodle-Vorgabe) und bei bestehenden Terminen unverändert. '
        'Keine Terminserien (Moodle bietet danach keine gemeinsame Serienbearbeitung) und kein Termin-Löschen. verified stammt aus der Rückleseprobe.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'termin': terminSchema,
      'vorlage_termin': JsonSchema.integer(
        description:
            'Vorhandene Terminnummer derselben Anwesenheit als Vorlage für einen neuen Termin (nicht mit termin kombinierbar)',
      ),
      'gruppen': JsonSchema.array(
        items: JsonSchema.integer(
          description: 'Gruppennummer (groupid) aus gruppierungen_lesen',
        ),
        description:
            'Gruppennummern für Gruppentermine (nur beim Anlegen im Modus „Getrennte Gruppen“ oder „Sichtbare Gruppen“; erzeugt je Gruppe einen Termin)',
      ),
      'datum': JsonSchema.string(description: 'Datum im Format JJJJ-MM-TT'),
      'beginn': JsonSchema.string(
        description: 'Startzeit im Format HH:MM (Moodle-Zeitzone)',
      ),
      'dauer_minuten': JsonSchema.integer(
        description: 'Dauer in Minuten (ab 1, Ende am selben Tag bis 23:59)',
      ),
      'beschreibung': JsonSchema.string(
        description: 'HTML-Beschreibung des Termins (leer entfernt die Beschreibung)',
      ),
      'statussatz': statussatzSchema,
      'kalender': JsonSchema.boolean(
        description: 'Kalendereintrag für den Termin anlegen',
      ),
      'abwesenheitsbericht': JsonSchema.boolean(
        description: 'Termin im Abwesenheitsbericht einschließen',
      ),
      'selbsteintragung': JsonSchema.boolean(
        description: 'Teilnehmende dürfen ihre Anwesenheit selbst eintragen',
      ),
      'status_aenderbar': JsonSchema.boolean(
        description: 'Teilnehmende dürfen den eigenen Status nachträglich ändern (braucht selbsteintragung)',
      ),
      'vorlauf_minuten': JsonSchema.integer(
        description: 'Minuten vor Terminbeginn, ab denen die Selbsteintragung öffnet (ab 0)',
      ),
      'automatische_zuweisung': JsonSchema.boolean(
        description: 'Höchstmöglichen verfügbaren Status automatisch zuweisen (braucht selbsteintragung)',
      ),
      'passwort': JsonSchema.string(
        description: 'Termin-Kennwort für die Selbsteintragung (Wegwerfkennwort, leer entfernt es)',
      ),
      'zufallspasswort': JsonSchema.boolean(
        description: 'Zufälliges Termin-Kennwort erzeugen (nur beim Anlegen, nicht mit passwort oder qr_code_rotierend)',
      ),
      'qr_code': JsonSchema.boolean(
        description: 'QR-Code für die Selbsteintragung anzeigen (braucht selbsteintragung)',
      ),
      'qr_code_rotierend': JsonSchema.boolean(
        description: 'Rotierenden QR-Code verwenden (erzeugt Passwort selbst; nicht mit passwort/zufallspasswort/qr_code)',
      ),
      'automatische_markierung': JsonSchema.string(
        description: 'Automatische Markierung: aus, ja, unmarkiert oder abschluss',
      ),
      'automatische_markierung_aktivitaet': JsonSchema.integer(
        description: 'cmid der Kursaktivität für automatische_markierung „abschluss“',
      ),
      'standard_subnet': JsonSchema.boolean(
        description: 'Standard-IP-Bereich der Aktivität/Instanz verwenden',
      ),
      'subnet': JsonSchema.string(
        description: 'Eigener IP-Bereich für den Termin (leer hebt Einschränkung auf; setzt standard_subnet aus)',
      ),
      'ip_teilung': JsonSchema.string(
        description: 'Gemeinsame IP-Adresse verhindern: aus, minuten oder dauerhaft',
      ),
      'ip_teilung_minuten': JsonSchema.integer(
        description: 'Sperrzeit in Minuten bei ip_teilung „minuten“ (ab 1)',
      ),
    },
    pflicht: ['cmid', 'name'],
    zerstoerend: true,
    ausfuehren: (a) {
      final rawGroups = a['gruppen'];
      List<int>? groupIds;
      if (rawGroups != null) {
        if (rawGroups is! List) {
          throw MoodleFehler('gruppen muss eine Liste von Gruppennummern sein.');
        }
        groupIds = [
          for (final g in rawGroups)
            if (g is int)
              g
            else
              throw MoodleFehler('gruppen darf nur ganze Zahlen enthalten.'),
        ];
      }
      return writeAttendanceSession(
        moodle,
        freigaben,
        cmid: zahl(a, 'cmid'),
        name: text(a, 'name'),
        sessionId: zahlOder(a, 'termin'),
        templateSessionId: zahlOder(a, 'vorlage_termin'),
        groupIds: groupIds,
        date: a['datum'] as String?,
      startTime: a['beginn'] as String?,
      durationMinutes: zahlOder(a, 'dauer_minuten'),
      description: a['beschreibung'] as String?,
      options: AttendanceSessionOptions(
        statusSet: zahlOder(a, 'statussatz'),
        calendarEvent: _boolOder(a, 'kalender'),
        absenteeReport: _boolOder(a, 'abwesenheitsbericht'),
        studentsCanMark: _boolOder(a, 'selbsteintragung'),
        allowUpdateStatus: _boolOder(a, 'status_aenderbar'),
        earlyOpenMinutes: zahlOder(a, 'vorlauf_minuten'),
        autoAssignStatus: _boolOder(a, 'automatische_zuweisung'),
        studentPassword: a['passwort'] as String?,
        randomPassword: _boolOder(a, 'zufallspasswort'),
        includeQrCode: _boolOder(a, 'qr_code'),
        rotateQrCode: _boolOder(a, 'qr_code_rotierend'),
        automark: a['automatische_markierung'] as String?,
        automarkCmid: zahlOder(a, 'automatische_markierung_aktivitaet'),
        useDefaultSubnet: _boolOder(a, 'standard_subnet'),
        subnet: a['subnet'] as String?,
        preventSharedIp: a['ip_teilung'] as String?,
        preventSharedIpTime: zahlOder(a, 'ip_teilung_minuten'),
      ),
    );
    },
  );

  aufrufe.registrieren(
    server,
    'anwesenheit_status_setzen',
    titel: 'Anwesenheitsstatus ändern, ergänzen oder löschen',
    beschreibung:
        'Ändert Kürzel (1–2 Zeichen), Beschreibung (1–30 Zeichen), Punkte, Verfügbarkeit, Nichtmarkierung oder Sichtbarkeit vorhandener Status eines Statussatzes '
        '(aendern), ergänzt einen neuen Status (hinzufuegen) und/oder löscht einen ungenutzten Status (loeschen). '
        'Das Löschen eines Status fragt auf jeder Freigabestufe und ist nur möglich, solange keine Einträge daran hängen. '
        'Änderungen an bestehenden Status wirken rückwirkend auf bereits erfasste Einträge; sie und ein neuer Status mit neuem Höchstwert fragen an bestehenden Aktivitäten '
        'ebenfalls auf jeder Freigabestufe. verified stammt aus der Rückleseprobe.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'statussatz': statussatzSchema,
      'aendern': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'status': JsonSchema.integer(
              description: 'Statusnummer aus anwesenheit_lesen',
            ),
            'kuerzel': JsonSchema.string(
              description: 'Neues Kürzel (1–2 Zeichen)',
            ),
            'beschreibung': JsonSchema.string(
              description: 'Neue Beschreibung (1–30 Zeichen)',
            ),
            'punkte': JsonSchema.number(description: 'Neue Punkte (ab 0)'),
            'verfuegbarkeit': JsonSchema.string(
              description: 'Selbsteintragung verfügbar: immer, nie oder minuten',
            ),
            'verfuegbar_minuten': JsonSchema.integer(
              description: 'Minuten ab Terminbeginn bei verfuegbarkeit „minuten“ (ab 1)',
            ),
            'vor_termin_verfuegbar': JsonSchema.boolean(
              description: 'Status bereits vor Terminbeginn verfügbar',
            ),
            'automatisch_unmarkiert': JsonSchema.boolean(
              description: 'Automatisch setzen, wenn nicht markiert (höchstens ein Status je Satz)',
            ),
            'sichtbar': JsonSchema.boolean(
              description: 'Status ein- oder ausblenden (Ausblenden nur ohne Einträge)',
            ),
          },
          required: ['status'],
        ),
        description: 'Liste vorhandener Status, deren Felder geändert werden',
      ),
      'hinzufuegen': JsonSchema.object(
        properties: {
          'kuerzel': JsonSchema.string(description: 'Kürzel (1–2 Zeichen)'),
          'beschreibung': JsonSchema.string(
            description: 'Beschreibung (1–30 Zeichen)',
          ),
          'punkte': JsonSchema.number(description: 'Punkte (ab 0, Standard 0)'),
        },
        required: ['kuerzel', 'beschreibung'],
        description: 'Ein neuer Status für diesen Statussatz',
      ),
      'loeschen': JsonSchema.integer(
        description:
            'Statusnummer eines ungenutzten Status zum unwiederbringlichen Löschen (fragt auf jeder Freigabestufe)',
      ),
    },
    pflicht: ['cmid', 'name'],
    zerstoerend: true,
    ausfuehren: (a) {
      final rawUpdates = a['aendern'];
      final updates = <AttendanceStatusUpdate>[];
      if (rawUpdates != null) {
        for (final item in objekte(rawUpdates, 'aendern')) {
          final id = item['status'];
          if (id is! int) {
            throw MoodleFehler('aendern[].status muss eine ganze Zahl sein.');
          }
          final rawGrade = item['punkte'];
          if (rawGrade != null && rawGrade is! num) {
            throw MoodleFehler('aendern[].punkte muss eine Zahl sein.');
          }
          final rawMins = item['verfuegbar_minuten'];
          if (rawMins != null && rawMins is! int) {
            throw MoodleFehler(
              'aendern[].verfuegbar_minuten muss eine ganze Zahl sein.',
            );
          }
          final rawBefore = item['vor_termin_verfuegbar'];
          if (rawBefore != null && rawBefore is! bool) {
            throw MoodleFehler(
              'aendern[].vor_termin_verfuegbar muss true oder false sein.',
            );
          }
          final rawUnmarked = item['automatisch_unmarkiert'];
          if (rawUnmarked != null && rawUnmarked is! bool) {
            throw MoodleFehler(
              'aendern[].automatisch_unmarkiert muss true oder false sein.',
            );
          }
          final rawVisible = item['sichtbar'];
          if (rawVisible != null && rawVisible is! bool) {
            throw MoodleFehler(
              'aendern[].sichtbar muss true oder false sein.',
            );
          }
          updates.add((
            id: id,
            acronym: item['kuerzel'] as String?,
            description: item['beschreibung'] as String?,
            grade: (rawGrade as num?)?.toDouble(),
            availability: item['verfuegbarkeit'] as String?,
            studentAvailabilityMinutes: rawMins as int?,
            availableBeforeSession: rawBefore as bool?,
            setUnmarked: rawUnmarked as bool?,
            visible: rawVisible as bool?,
          ));
        }
      }
      AttendanceStatusAdd? add;
      final rawAdd = a['hinzufuegen'];
      if (rawAdd != null) {
        if (rawAdd is! Map) {
          throw MoodleFehler('hinzufuegen muss ein Objekt sein.');
        }
        final acronym = rawAdd['kuerzel'];
        final desc = rawAdd['beschreibung'];
        final rawGrade = rawAdd['punkte'];
        if (acronym is! String || desc is! String) {
          throw MoodleFehler(
            'hinzufuegen braucht kuerzel und beschreibung als Text.',
          );
        }
        if (rawGrade != null && rawGrade is! num) {
          throw MoodleFehler('hinzufuegen.punkte muss eine Zahl sein.');
        }
        add = (
          acronym: acronym,
          description: desc,
          grade: (rawGrade as num?)?.toDouble() ?? 0,
        );
      }
      return writeAttendanceStatuses(
        moodle,
        freigaben,
        cmid: zahl(a, 'cmid'),
        name: text(a, 'name'),
        statusSet: zahlOder(a, 'statussatz') ?? 0,
        updates: updates,
        add: add,
        deleteStatusId: zahlOder(a, 'loeschen'),
      );
    },
  );
}
