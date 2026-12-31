import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/attendance.dart';
import '../../moodle/moodle_antwort.dart';
import '../werkzeug_bereich.dart';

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
        'und den Statussatz (Nummer, Kürzel, Beschreibung, Punkte, Sichtbarkeit) einer Anwesenheit (mod_attendance). '
        'Mit termin liest es zusätzlich Datum, Beginn, Ende, Dauer und eventuell aktive Zusatzoptionen '
        '(Selbsteintragung, Passwort, QR, automatische Markierung, IP-Bereich) dieses Termins. '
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
        'Legt einen einzelnen gemeinsamen Termin an (wenn termin fehlt; braucht datum, beginn und dauer_minuten) '
        'oder ändert einen vorhandenen gemeinsamen Termin (wenn termin angegeben ist). '
        'Keine Serien (mehrere Termine = mehrere Aufrufe), kein Löschen, keine Gruppentermine (bei getrennten Gruppen abgelehnt). '
        'Neue Termine schalten Selbsteintragung, Passwort, QR-Code, automatische Markierung und IP-Bereich immer aus; '
        'Kalender-Extras bleiben auf Moodle-Vorgabe. Bei vorhandenen Terminen bleiben solche Optionen erhalten und werden genannt. '
        'verified stammt aus der Rückleseprobe.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'termin': terminSchema,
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
    },
    pflicht: ['cmid', 'name'],
    zerstoerend: true,
    ausfuehren: (a) => writeAttendanceSession(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      sessionId: zahlOder(a, 'termin'),
      date: a['datum'] as String?,
      startTime: a['beginn'] as String?,
      durationMinutes: zahlOder(a, 'dauer_minuten'),
      description: a['beschreibung'] as String?,
    ),
  );

  aufrufe.registrieren(
    server,
    'anwesenheit_status_setzen',
    titel: 'Anwesenheitsstatus ändern oder ergänzen',
    beschreibung:
        'Ändert Kürzel (max. 2 Zeichen), Beschreibung (max. 30 Zeichen) oder Punkte vorhandener Status eines Statussatzes '
        '(aendern) und/oder ergänzt einen neuen Status (hinzufuegen). Kein Löschen, kein Ausblenden. '
        'Änderungen an bestehenden Status wirken rückwirkend auf bereits erfasste Einträge; sie und ein neuer Status mit neuem Höchstwert fragen an bestehenden Aktivitäten '
        'auf jeder Freigabestufe. verified stammt aus der Rückleseprobe.',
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
          updates.add((
            id: id,
            acronym: item['kuerzel'] as String?,
            description: item['beschreibung'] as String?,
            grade: (rawGrade as num?)?.toDouble(),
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
      );
    },
  );
}
