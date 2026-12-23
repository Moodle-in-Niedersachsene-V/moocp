// kursblock_lesen, kursblock_setzen and kursblock_entfernen over MCP against the
// Moodle double (#216).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/course_block_double.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _course = MoodleDoppel.kurs;

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _cases(basispfad));
  }
}

void _cases(String basispfad) {
  late CourseBlockDouble moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = CourseBlockDouble(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => stand.stoppen());

  Map<String, String> block({String title = '', String pages = '*'}) => CourseBlockDouble.defaults()
    ..['config_progressTitle'] = title
    ..['bui_pagetypepattern'] = pages;

  Map<String, Object?> set(String action, {int? id, Map<String, Object?> more = const {}}) =>
      {'kurs': _course, 'block': 'completion_progress', 'aktion': action, 'blockid': ?id, ...more};

  group('kursblock_lesen', () {
    test('settings without block content or group names, editing off again', () async {
      moodle.blocks[70] = block(title: 'ZZ Weg', pages: 'course-view-*');
      final a = await stand.ohneFreigabe('kursblock_lesen', {'kurs': _course});
      expect(a, contains('Block 70'));
      expect(a, contains('Titel: „ZZ Weg"'));
      expect(a, contains('nur auf der Kursseite'));
      expect(a, contains('Abschlussverfolgung im Kurs: an'));
      expect(a, isNot(contains('37 %')));
      expect(a, isNot(contains('Mustermann')));
      expect(moodle.schreibversuche, isEmpty);
      expect(moodle.editing, isFalse);
    });

    test('editing stays on if the session had it on', () async {
      moodle.editing = true;
      await stand.ohneFreigabe('kursblock_lesen', {'kurs': _course});
      expect(moodle.editing, isTrue);
    });

    test('not installed or not addable', () async {
      moodle.addable = false;
      final a = await stand.ohneFreigabe('kursblock_lesen', {'kurs': _course});
      expect(a, contains('nicht installiert oder'));
    });
  });

  group('kursblock_setzen hinzufuegen', () {
    test('asks, adds on all pages in course order, verified', () async {
      final a = await stand.mitFreigabe('kursblock_setzen', set('hinzufuegen', more: {'titel': 'ZZ Weg'}), ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      final points = a.anfrage.punkte.join('\n');
      expect(points, contains(MoodleDoppel.kursName));
      expect(points, contains('Lernende sehen den Block sofort'));
      expect(a.antwort, contains('verified: true'));
      final added = moodle.blocks.values.single;
      expect(added['config_orderby'], 'orderbycourse');
      expect(added['bui_pagetypepattern'], '*');
      expect(added['config_progressTitle'], 'ZZ Weg');
      expect(moodle.submitted['config_group'], ['group-7']);
      expect(moodle.submitted.keys, isNot(contains('cancel')));
      expect(moodle.editing, isFalse);
      expect(stand.sperren, isEmpty);
    });

    test('rejected: nothing written', () async {
      final a = await stand.mitFreigabe('kursblock_setzen', set('hinzufuegen'), ja: false);
      expect(a.antwort, contains(abgelehnt));
      expect(moodle.schreibversuche, isEmpty);
      expect(moodle.editing, isFalse);
    });

    test('completion tracking off is said before and after', () async {
      moodle.completion = false;
      final a = await stand.mitFreigabe('kursblock_setzen', set('hinzufuegen'), ja: true);
      expect(a.anfrage.punkte.join('\n'), contains('Abschlussverfolgung ist im Kurs ausgeschaltet'));
      expect(a.antwort, contains('Abschlussverfolgung ist im Kurs ausgeschaltet'));
    });

    test('already there: no second block', () async {
      moodle.blocks[70] = block();
      final a = await stand.ohneFreigabe('kursblock_setzen', set('hinzufuegen'));
      expect(a, contains('schon im Kurs'));
      expect(a, contains('einstellen'));
      expect(moodle.schreibversuche, isEmpty);
    });

    test('not addable: nothing written', () async {
      moodle.addable = false;
      final a = await stand.ohneFreigabe('kursblock_setzen', set('hinzufuegen'));
      expect(a, contains('nicht installiert oder'));
      expect(moodle.schreibversuche, isEmpty);
    });

    test('Moodle keeps the settings: not verified', () async {
      moodle.schreibenOhneWirkung = true;
      final a = await stand.mitFreigabe('kursblock_setzen', set('hinzufuegen'), ja: true);
      expect(a.antwort, isNot(contains('verified: true')));
    });
  });

  group('kursblock_setzen einstellen', () {
    test('only the named settings change', () async {
      moodle.blocks[70] = block(title: 'ZZ Weg', pages: 'course-view-*');
      final a = await stand.mitFreigabe(
          'kursblock_setzen',
          set('einstellen', id: 70, more: {'erscheint': 'alle_seiten', 'prozent': true, 'lange_balken': 'umbruch'}),
          ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.antwort, contains('verified: true'));
      final v = moodle.blocks[70]!;
      expect(v['bui_pagetypepattern'], '*');
      expect(v['config_showpercentage'], '1');
      expect(v['config_longbars'], 'wrap');
      expect(v['config_orderby'], 'orderbytime');
      expect(v['config_progressTitle'], 'ZZ Weg');
      expect(v['config_group'], 'group-7');
    });

    test('already so: nothing written', () async {
      moodle.blocks[70] = block(title: 'ZZ Weg');
      final a = await stand.ohneFreigabe('kursblock_setzen', set('einstellen', id: 70, more: {'titel': 'ZZ Weg'}));
      expect(a, startsWith('Nichts geändert'));
      expect(moodle.schreibversuche, isEmpty);
    });

    test('unknown block number: nothing written', () async {
      moodle.blocks[70] = block();
      final a = await stand.ohneFreigabe('kursblock_setzen', set('einstellen', id: 99, more: {'prozent': true}));
      expect(a, contains('99'));
      expect(moodle.schreibversuche, isEmpty);
    });
  });

  group('kursblock_entfernen', () {
    Map<String, Object?> remove(String title) =>
        {'kurs': _course, 'block': 'completion_progress', 'blockid': 70, 'titel': title};

    test('asks, removes, verified', () async {
      moodle.blocks[70] = block(title: 'ZZ Weg');
      final a = await stand.mitFreigabe('kursblock_entfernen', remove('ZZ Weg'), ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.antwort, contains('verified: true'));
      expect(moodle.blocks, isEmpty);
      expect(moodle.editing, isFalse);
    });

    test('other title: nothing written', () async {
      moodle.blocks[70] = block(title: 'ZZ Weg');
      final a = await stand.ohneFreigabe('kursblock_entfernen', remove('ZZ anders'));
      expect(a, contains('ZZ Weg'));
      expect(moodle.schreibversuche, isEmpty);
      expect(moodle.blocks, hasLength(1));
    });
  });

  test('a block number the app did not find is not on the allowlist', () async {
    final url = stand.zugang.erlaubt(
        'GET',
        Uri.parse('$coursePath?id=$_course&bui_deleteid=70&bui_confirm=1&sesskey=x'),
        null,
        null,
        null);
    expect(url, isFalse);
  });
}
