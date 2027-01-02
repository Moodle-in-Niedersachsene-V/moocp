// AJAX-Dienst-Projektions-Seam und zentrale Fehler-Positivliste (#919, #918).
//
// Prüft über SchreibPruefstand + MoodleDoppel unter /schule, dass:
// - Fehlerantworten aller AJAX-Dienste nur Dienstname, HTTP-Status und bekannte
//   Fehlercodes nach außen geben (keine rohen Server-Texte, Debug-Ausgaben oder
//   unbekannte Fehlercodes in KI-Antwort oder Protokoll),
// - die typisierte Projektions-Schnittstelle unbekannte Zusatzfelder mit
//   erfundenen Personendaten noch an der Transportgrenze verwirft.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _baitName = 'Erika Mustermann';
const _baitDetail = 'Musterperson-Debug-Stacktrace-4711';

class _AjaxLeakDouble extends MoodleDoppel {
  _AjaxLeakDouble() : super(basispfad: werkzeugBasispfade.first);
}

void main() {
  late _AjaxLeakDouble doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _AjaxLeakDouble();
    stand = await SchreibPruefstand.starten(doppel, stufe: Bestaetigungen.keine);
  });

  tearDown(() => stand.stoppen());

  String allLogs() => [for (final a in Art.values) ...stand.zeilen(a)].join('\n');

  group('Zentrale Fehler-Positivliste für alle AJAX-Dienste (#919)', () {
    test('raw server message, debuginfo and unknown errorcode never reach AI or log', () async {
      doppel.lesedienste['core_courseformat_get_state'] = (_) => throw const MoodleFehlerAntwort(200, [
            {
              'error': true,
              'exception': {
                'message': 'Zugriff für $_baitName verweigert',
                'debuginfo': _baitDetail,
                'errorcode': 'custom_error_$_baitName',
              },
            },
          ]);

      final answer = await stand.ohneFreigabe('kurs_uebersicht', {'kurs': MoodleDoppel.kurs});

      expect(answer, contains('core_courseformat_get_state'));
      expect(answer, contains('HTTP 200'));
      expect(answer, isNot(contains(_baitName)));
      expect(answer, isNot(contains(_baitDetail)));
      expect(answer, isNot(contains('custom_error_')));
      final log = allLogs();
      expect(log, isNot(contains(_baitName)));
      expect(log, isNot(contains(_baitDetail)));
    });

    test('known errorcode is reported with service name and HTTP status, without server message', () async {
      doppel.lesedienste['core_courseformat_get_state'] = (_) => throw const MoodleFehlerAntwort(200, [
            {
              'error': true,
              'exception': {
                'message': 'Geheimer Text für $_baitName',
                'errorcode': 'nopermissions',
              },
            },
          ]);

      final answer = await stand.ohneFreigabe('kurs_uebersicht', {'kurs': MoodleDoppel.kurs});

      expect(answer, contains('core_courseformat_get_state'));
      expect(answer, contains('HTTP 200'));
      expect(answer, contains('nopermissions'));
      expect(answer, isNot(contains(_baitName)));
      expect(allLogs(), isNot(contains(_baitName)));
    });

    test('non-JSON or raw HTTP error body never leaks to AI or log', () async {
      doppel.lesedienste['core_courseformat_get_state'] = (_) =>
          throw const MoodleFehlerAntwort(400, '<html>Fatal error for $_baitName: $_baitDetail</html>');

      final answer = await stand.ohneFreigabe('kurs_uebersicht', {'kurs': MoodleDoppel.kurs});

      expect(answer, contains('core_courseformat_get_state'));
      expect(answer, contains('HTTP 400'));
      expect(answer, isNot(contains(_baitName)));
      expect(answer, isNot(contains(_baitDetail)));
      final log = allLogs();
      expect(log, isNot(contains(_baitName)));
      expect(log, isNot(contains(_baitDetail)));
    });

    test('unexpected JSON object error without errorcode never leaks raw body', () async {
      doppel.lesedienste['core_courseformat_get_state'] = (_) => throw const MoodleFehlerAntwort(
            200,
            {'error': 'Unbekannter Fehler bei $_baitName', 'stacktrace': _baitDetail},
          );

      final answer = await stand.ohneFreigabe('kurs_uebersicht', {'kurs': MoodleDoppel.kurs});

      expect(answer, contains('core_courseformat_get_state'));
      expect(answer, contains('HTTP 200'));
      expect(answer, isNot(contains(_baitName)));
      expect(answer, isNot(contains(_baitDetail)));
      expect(allLogs(), isNot(contains(_baitName)));
    });
  });

  group('Typisierter Projektions-Seam an MoodleDienst (#919)', () {
    test('dienstProjiziert projects directly to target model and drops unknown extra fields', () async {
      doppel.lesedienste['core_courseformat_get_state'] = (_) => {
            'course': {'id': MoodleDoppel.kurs},
            'unexpected_extra_field': _baitName,
            'nested_leak': {'author': _baitDetail},
          };

      final courseId = await stand.zugang.dienstProjiziert<int>(
        'core_courseformat_get_state',
        {'courseid': MoodleDoppel.kurs},
        projizieren: (roh) {
          final course = roh is Map ? roh['course'] : null;
          final id = course is Map ? course['id'] : null;
          if (id is! int) throw StateError('missing course id');
          return id;
        },
      );

      expect(courseId, MoodleDoppel.kurs);
      expect(allLogs(), isNot(contains(_baitName)));
      expect(allLogs(), isNot(contains(_baitDetail)));
    });
  });
}
