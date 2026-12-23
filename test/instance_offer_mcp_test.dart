// Only offering what the instance can do (#600, E47), as an AI tool sees it:
// the tool list, the selectable values and the exclusion list in
// kurs_uebersicht and status. In doubt everything stays visible.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/course_badge_double.dart';
import 'hilfen/instance_offer_double.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _exclusion = 'Auf dieser Instanz nicht verfügbar';

void main() {
  final running = <SchreibPruefstand>[];
  tearDown(() async {
    for (final s in running) {
      await s.stoppen();
    }
    running.clear();
  });

  Future<SchreibPruefstand> start(InstanceOfferDouble doppel, {Duration? offerWait, String mcpName = 'test'}) async {
    final s = await SchreibPruefstand.starten(doppel, angebotsFrist: offerWait, mcpName: mcpName);
    running.add(s);
    return s;
  }

  Future<Map<String, Map>> tools(SchreibPruefstand s) async => {
        for (final t in (await s.client.call('tools/list'))['tools'] as List) (t as Map)['name'] as String: t,
      };

  List<String> types(Map<String, Map> t) =>
      (((t['aktivitaet_anlegen']!['inputSchema'] as Map)['properties'] as Map)['typ'] as Map)['enum']
          .cast<String>();

  Future<String> overview(SchreibPruefstand s) => s.ohneFreigabe('kurs_uebersicht', {'kurs': MoodleDoppel.kurs});

  test('missing activities: no tools, no value, one exclusion list', () async {
    final s = await start(InstanceOfferDouble(missing: {'learningmap', 'board', 'kanban', 'checklist'}));
    final t = await tools(s);
    for (final name in [
      'lernlandkarte_zielkontext',
      'lernlandkarte_verknuepfungen_setzen',
      'board_lesen',
      'board_aendern',
      'kanban_lesen',
      'kanban_aendern',
      'fortschrittsliste_lesen',
      'fortschrittsliste_aendern',
    ]) {
      expect(t, isNot(contains(name)));
    }
    expect(t, contains('wiki_lesen'));
    expect(types(t), isNot(anyOf(contains('learningmap'), contains('board'), contains('kanban'), contains('checklist'))));
    expect(types(t), containsAll(['page', 'wiki', 'subsection', 'qbank']), reason: 'never in the chooser: keep');
    final description = t['aktivitaet_anlegen']!['description'] as String;
    expect(description, isNot(contains('Lernlandkarte')));
    expect(description, isNot(contains('kanban')));

    for (final text in [await overview(s), await s.ohneFreigabe('status', {})]) {
      expect(text, contains('$_exclusion: Board (board), Fortschrittsliste (checklist), Kanban-Board (kanban), Lernlandkarte (learningmap).'));
      expect(text, contains('diese Instanz bietet es nicht an'));
    }
    expect(s.doppel.schreibversuche, isEmpty);
  });

  test('nothing missing: all tools and no extra line', () async {
    final s = await start(InstanceOfferDouble());
    final t = await tools(s);
    expect(t.keys, containsAll(['board_lesen', 'kursbadges_lesen', 'forum_antworten', 'test_lesen', 'buch_lesen']));
    expect(types(t), contains('learningmap'));
    expect(await overview(s), isNot(contains(_exclusion)));
    expect(await s.ohneFreigabe('status', {}), isNot(contains(_exclusion)));
  });

  for (final code in ['badgesdisabled', 'coursebadgesdisabled']) {
    test('$code: no badge tools', () async {
      final s = await start(InstanceOfferDouble()..badgesError = code);
      final t = await tools(s);
      expect(t.keys.where((n) => n.startsWith('kursbadge')), isEmpty);
      expect(await overview(s), contains('$_exclusion: Kursbadges.'));
    });
  }

  test('completion off on the site: completion values and criteria fall out', () async {
    final s = await start(InstanceOfferDouble()..completion = false);
    final t = await tools(s);
    for (final name in ['kursbadge_anlegen', 'kursbadge_aendern']) {
      final schema = jsonEncode(t[name]!['inputSchema']);
      expect(schema, isNot(contains('"aktivitaetsabschluss":')));
      expect(schema, isNot(contains('"kursabschluss":')));
      expect(schema, contains('"vergabe_von_hand":'));
    }
    expect(t['voraussetzungen_setzen']!['description'], isNot(contains('abschluss {')));
    expect(t.keys.where((n) => n.startsWith('kursblock_')), isEmpty);
    expect(await overview(s), contains('$_exclusion: Aktivitäts- und Kursabschluss.'));
  });

  group('in doubt everything stays visible', () {
    Future<void> expectAllVisible(SchreibPruefstand s) async {
      final t = await tools(s);
      expect(t.keys, containsAll(['board_lesen', 'lernlandkarte_zielkontext', 'kursbadges_lesen']));
      expect(types(t), contains('board'));
      expect(await overview(s), isNot(contains(_exclusion)));
    }

    test('only one course with editing rights', () async {
      await expectAllVisible(await start(InstanceOfferDouble(missing: {'board'})..courses = [MoodleDoppel.kurs]));
    });

    test('a course without editing rights does not count', () async {
      final d = InstanceOfferDouble(missing: {'board', 'learningmap'});
      d.modules[InstanceOfferDouble.kursB] = {};
      await expectAllVisible(await start(d));
    });

    test('no course at all', () async {
      await expectAllVisible(await start(InstanceOfferDouble(missing: {'board'})..courses = []));
    });

    test('the chooser fails', () async {
      final d = InstanceOfferDouble(missing: {'board'})..lesenScheitert.add('core_course_get_course_content_items');
      await expectAllVisible(await start(d));
    });

    test('the account lacks the right in one course only', () async {
      final d = InstanceOfferDouble();
      d.modules[MoodleDoppel.kurs] = allChooserModules.difference({'board'});
      await expectAllVisible(await start(d));
    });

    test('badge overview and settings form give no clear answer', () async {
      final d = InstanceOfferDouble();
      d.seiten['/badges/index.php'] = (_) => '<div class="box errorbox" data-rel="fatalerror">'
          '<a href="https://docs.moodle.org/501/en/error/moodle/nopermissions">x</a></div>';
      d.seiten['/course/edit.php'] = (_) => '<div class="box errorbox" data-rel="fatalerror">ZZ</div>';
      await expectAllVisible(await start(d));
    });
  });

  test('each instance profile is judged on its own', () async {
    final a = await start(InstanceOfferDouble(missing: {'board'}));
    final b = await start(InstanceOfferDouble(missing: {'kanban'})..badgesError = 'badgesdisabled', mcpName: 'other');
    final ta = await tools(a);
    final tb = await tools(b);
    expect(ta.keys, allOf(isNot(contains('board_lesen')), contains('kanban_lesen'), contains('kursbadges_lesen')));
    expect(tb.keys, allOf(contains('board_lesen'), isNot(contains('kanban_lesen')), isNot(contains('kursbadges_lesen'))));
  });

  test('a session that started earlier is told that the list changed', () async {
    final d = InstanceOfferDouble(missing: {'board'})..chooserGate = Completer<void>();
    final s = await start(d, offerWait: Duration.zero);
    expect(await tools(s), contains('board_lesen'));
    final changed = s.client.naechste('notifications/tools/list_changed');
    d.chooserGate!.complete();
    await changed;
    expect(await tools(s), isNot(contains('board_lesen')));
    expect(s.client.gemeldet('notifications/tools/list_changed'), 1);
  });

  test('status does not wait for a slow probe', () async {
    final d = InstanceOfferDouble(missing: {'board'})..chooserGate = Completer<void>();
    final s = await start(d, offerWait: Duration.zero);
    final status = await s.ohneFreigabe('status', {}).timeout(const Duration(seconds: 5));
    d.chooserGate!.complete();
    expect(status, isNot(contains('nicht verfügbar')));
  });

  test('course pages are opened in a course visited last, which Moodle then marks as visited', () async {
    final d = InstanceOfferDouble()..recent = [InstanceOfferDouble.kursB];
    final s = await start(d);
    await s.ohneFreigabe('status', {});
    expect(d.pageCourses, ['badges ${InstanceOfferDouble.kursB}', 'edit ${InstanceOfferDouble.kursB}']);
  });

  test('no course visited last with editing rights: another own course', () async {
    final d = InstanceOfferDouble()..recent = [99];
    final s = await start(d);
    await s.ohneFreigabe('status', {});
    expect(d.pageCourses, ['badges ${MoodleDoppel.kurs}', 'edit ${MoodleDoppel.kurs}']);
  });

  test('only reads, and the badge page yields nothing about people', () async {
    final s = await start(InstanceOfferDouble()..badges.add(DoubleBadge(31, 'ZZ Badge', awarded: true)));
    await s.ohneFreigabe('status', {});
    final log = [for (final a in Art.values) ...s.zeilen(a)].join('\n');
    for (final part in bait) {
      expect(log, isNot(contains(part)));
    }
    expect(s.doppel.schreibversuche, isEmpty);
  });
}
