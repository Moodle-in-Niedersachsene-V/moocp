// Reachability and completion-condition warnings across all four learning-map
// tools: lernlandkarte_prototyp, aktivitaet_anlegen (learningmap),
// lernlandkarte_aendern, and sichtbarkeit_setzen (#831).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/karten_doppel.dart';
import 'hilfen/map_prototype_pages.dart';
import 'hilfen/map_skeleton.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void _setCompletion(MoodleDoppel moodle, Map<int, String> values) {
  for (final e in values.entries) {
    moodle.modeditZusatz[e.key] = () => '<input type="hidden" name="completion" value="${e.value}">';
  }
}

void main() {
  group('lernlandkarte_prototyp warnings', () {
    late MapPrototypeMoodle moodle;
    late SchreibPruefstand app;

    setUp(() async {
      moodle = MapPrototypeMoodle(basispfad: '/schule')
        ..aktivitaet(101, 'page', 'ZZ Eins', sichtbar: true)
        ..aktivitaet(102, 'page', 'ZZ Zwei', sichtbar: true)
        ..aktivitaet(103, 'page', 'ZZ Drei', sichtbar: true);
      app = await SchreibPruefstand.starten(moodle, mapPrototypeCode: mapPrototypeCode);
    });
    tearDown(() => app.stoppen());

    Future<String> build(Map<String, Object?> map) => app.ohneFreigabe('lernlandkarte_prototyp', {
      'datei': writePrototype('${app.arbeitsordner}/karte', {'a': map}),
      'kurs': MoodleDoppel.kurs,
    });

    test('warns about unreachable linked place behind planned predecessor and missing completion', () async {
      moodle.completion[103] = '0';

      final answer = await build(
        chainMap(second: const {'id': 'p2', 'x': 350, 'y': 200, 'titel': 'ZZ Geplant'}),
      );

      expect(
        answer,
        allOf(
          contains('Kartenprototyp geschrieben'),
          contains('p3 erst hinter p2'),
          contains('Umgehung'),
          contains('Abschlussbedingung'),
          contains('„ZZ Drei“'),
        ),
        reason: answer,
      );
    });

    test('emits no reachability or completion warnings for a clean map', () async {
      final answer = await build(chainMap());

      expect(answer, contains('Kartenprototyp geschrieben'), reason: answer);
      expect(answer, isNot(contains('Umgehung')), reason: answer);
      expect(answer, isNot(contains('Abschlussbedingung')), reason: answer);
      expect(answer, isNot(contains('Hinweise:')), reason: answer);
    });
  });

  group('aktivitaet_anlegen, lernlandkarte_aendern, sichtbarkeit_setzen warnings', () {
    late KartenDoppel moodle;
    late SchreibPruefstand app;

    setUp(() async {
      moodle = KartenDoppel(basispfad: '/schule')
        ..aktivitaet(mapCmid, 'learningmap', mapName, sichtbar: false)
        ..aktivitaet(102, 'page', 'ZZ Seite', sichtbar: true)
        ..aktivitaet(103, 'page', 'ZZ Zweite Seite', sichtbar: true);
      _setCompletion(moodle, const {102: '2', 103: '2'});
      moodle.schreibdienste['core_courseformat_update_course'] = (args) {
        final action = args['action'] as String;
        final ids = (args['ids'] as List).cast<int>();
        for (final id in ids) {
          final current = moodle.aktivitaeten[id]!;
          moodle.aktivitaet(id, current.modul, current.name, sichtbar: action == 'cm_show' || action == 'cm_stealth');
        }
        return <String, Object?>{};
      };
      app = await SchreibPruefstand.starten(moodle);
      app.freigaben.stufe = Bestaetigungen.keine;
    });
    tearDown(() => app.stoppen());

    String writeDraftFolder(String name, Map<String, Object?> draft) {
      final dir = Directory('${app.arbeitsordner}/$name')..createSync(recursive: true);
      File('${dir.path}/lernlandkarte.json').writeAsStringSync(jsonEncode(draft));
      Directory('${dir.path}/bereiche/backgroundfile').createSync(recursive: true);
      File('${dir.path}/bereiche/backgroundfile/karte.png').writeAsBytesSync(pngHeader(800, 600));
      return dir.path;
    }

    Map<String, Object?> mapDraft({
      required bool p2Planned,
      bool bypass = false,
    }) => {
      'breite': 800,
      'orte': [
        {
          'id': 'p1',
          'x': 100,
          'y': 100,
          'startort': true,
          'ziel': {'cmid': 102, 'name': 'ZZ Seite'},
        },
        if (p2Planned)
          {'id': 'p2', 'x': 300, 'y': 100, 'titel': 'ZZ Geplant'}
        else
          {
            'id': 'p2',
            'x': 300,
            'y': 100,
            'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
          },
        if (p2Planned)
          {
            'id': 'p3',
            'x': 500,
            'y': 100,
            'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
          },
      ],
      'wege': [
        {'von': 'p1', 'nach': 'p2'},
        if (p2Planned) {'von': 'p2', 'nach': 'p3'},
        if (p2Planned && bypass) {'von': 'p1', 'nach': 'p3'},
      ],
    };

    test('aktivitaet_anlegen warns about unreachable linked place and missing completion without blocking', () async {
      _setCompletion(moodle, const {102: '2', 103: '0'});
      final folder = writeDraftFolder('neu-warn', mapDraft(p2Planned: true));

      final answer = await app.ohneFreigabe('aktivitaet_anlegen', {
        'kurs': MoodleDoppel.kurs,
        'abschnitt_id': 1,
        'typ': 'learningmap',
        'name': 'ZZ Neue Karte',
        'ordner': folder,
      });

      expect(
        answer,
        allOf(
          contains('verified: true'),
          contains('p3 erst hinter p2'),
          contains('Umgehung'),
          contains('Abschlussbedingung'),
          contains('„ZZ Zweite Seite“'),
        ),
        reason: answer,
      );
    });

    test('aktivitaet_anlegen emits no warnings for a reachable map with completion conditions', () async {
      final folder = writeDraftFolder('neu-ok', mapDraft(p2Planned: true, bypass: true));

      final answer = await app.ohneFreigabe('aktivitaet_anlegen', {
        'kurs': MoodleDoppel.kurs,
        'abschnitt_id': 1,
        'typ': 'learningmap',
        'name': 'ZZ Saubere Karte',
        'ordner': folder,
      });

      expect(answer, contains('verified: true'), reason: answer);
      expect(answer, isNot(contains('Hinweise zur Lernlandkarte')), reason: answer);
      expect(answer, isNot(contains('Umgehung')), reason: answer);
      expect(answer, isNot(contains('Abschlussbedingung')), reason: answer);
    });

    test('lernlandkarte_aendern warns about unreachable linked place and missing completion', () async {
      _setCompletion(moodle, const {102: '2', 103: '0'});
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});

      // p0 (102) -> p2 (planned) -> p3 (newly linked to 103, untracked).
      final answer = await app.ohneFreigabe('lernlandkarte_aendern', {
        'cmid': mapCmid,
        'name': mapName,
        'karte': {
          'orte': [
            {
              'id': 'p3',
              'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
            },
          ],
        },
      });

      expect(
        answer,
        allOf(
          contains('verified: true'),
          contains('p3 erst hinter p2'),
          contains('Umgehung'),
          contains('Abschlussbedingung'),
          contains('„ZZ Zweite Seite“'),
        ),
        reason: answer,
      );
    });

    test('lernlandkarte_aendern emits no warnings when bypass is added and completion is enabled', () async {
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});

      final answer = await app.ohneFreigabe('lernlandkarte_aendern', {
        'cmid': mapCmid,
        'name': mapName,
        'karte': {
          'orte': [
            {
              'id': 'p3',
              'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
            },
          ],
          'wege': [
            {'von': 'p0', 'nach': 'p3'},
          ],
        },
      });

      expect(answer, contains('verified: true'), reason: answer);
      expect(answer, isNot(contains('Hinweise zur Lernlandkarte')), reason: answer);
      expect(answer, isNot(contains('Umgehung')), reason: answer);
      expect(answer, isNot(contains('Abschlussbedingung')), reason: answer);
    });

    test('sichtbarkeit_setzen warns when making a map visible with unreachable place and missing completion', () async {
      _setCompletion(moodle, const {102: '2', 103: '0'});
      // Link p3 behind planned p2 on the stored map.
      ((moodle.store['places'] as List)[2] as Map)['linkedActivity'] = 103;

      final answer = await app.ohneFreigabe('sichtbarkeit_setzen', {
        'kurs': MoodleDoppel.kurs,
        'cmid': mapCmid,
        'name': mapName,
        'sichtbar': true,
      });

      expect(
        answer,
        allOf(
          contains('verified: true'),
          contains('p3 erst hinter p2'),
          contains('Umgehung'),
          contains('Abschlussbedingung'),
          contains('„ZZ Zweite Seite“'),
        ),
        reason: answer,
      );
    });

    test('sichtbarkeit_setzen emits no warnings when making a clean map visible or when hiding a map', () async {
      // Clean map: p0 (102) -> p2 (planned, no target) -> p3 (planned, no target), 102 has completion.
      final shown = await app.ohneFreigabe('sichtbarkeit_setzen', {
        'kurs': MoodleDoppel.kurs,
        'cmid': mapCmid,
        'name': mapName,
        'sichtbar': true,
      });

      expect(shown, contains('verified: true'), reason: shown);
      expect(shown, isNot(contains('Hinweise zur Lernlandkarte')), reason: shown);

      // Even if a problem is introduced, hiding the map does not emit reachability warnings.
      _setCompletion(moodle, const {102: '0', 103: '0'});
      ((moodle.store['places'] as List)[2] as Map)['linkedActivity'] = 103;
      final hidden = await app.ohneFreigabe('sichtbarkeit_setzen', {
        'kurs': MoodleDoppel.kurs,
        'cmid': mapCmid,
        'name': mapName,
        'sichtbar': false,
      });

      expect(hidden, contains('verified: true'), reason: hidden);
      expect(hidden, isNot(contains('Hinweise zur Lernlandkarte')), reason: hidden);
    });

    test('session expiry during post-write completion check keeps verified: true and creates no E37 lock', () async {
      // First completion check (102) drops the session so the next check (103)
      // hits SitzungAbgelaufen after the write and read-back already succeeded.
      moodle.modeditZusatz[102] = () {
        moodle.loseSessionForGood();
        return '<input type="hidden" name="completion" value="2">';
      };
      final folder = writeDraftFolder('neu-session-drop', mapDraft(p2Planned: true, bypass: true));

      final answer = await app.ohneFreigabe('aktivitaet_anlegen', {
        'kurs': MoodleDoppel.kurs,
        'abschnitt_id': 1,
        'typ': 'learningmap',
        'name': 'ZZ Karte Sessionabbruch',
        'ordner': folder,
      });

      expect(
        answer,
        allOf(
          contains('verified: true'),
          contains('Abschlussverfolgung nicht geprüft: „ZZ Zweite Seite“'),
        ),
        reason: answer,
      );
      expect(app.sperren, isEmpty);
    });
  });
}
