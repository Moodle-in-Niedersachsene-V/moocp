// The notice about the print preparation (E44): what each verdict says, which
// buttons it has, and when the notice comes (once per verdict and profile,
// only for the profile on screen, never above another dialog).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/print_preparation/state.dart';
import 'package:moocp/print_preparation_notice.dart';

PrintPreparationState _state(int? script, int? css, {int expected = 1, bool cssReadable = true}) {
  final s = script == null ? const ScriptFinding.absent() : ScriptFinding(present: true, versions: [script]);
  final CssCheck c = !cssReadable
      ? const CssUnreadable('Zeitüberschreitung')
      : css == null
      ? const CssRead(CssFinding.absent())
      : CssRead(CssFinding(present: true, version: css));
  return evaluate(s, c, expected);
}

class _Settings extends Einstellungen {
  _Settings({bool? search}) : super(updatePruefen: search);
  int saved = 0;
  @override
  Future<void> speichern() async => saved++;
}

void main() {
  group('noticeContent', () {

    test('newer: asks before searching, or asks to update when moocp cannot search', () {
      final state = _state(2, 2);
      final asks = noticeContent(state, canSearch: true)!;
      expect(asks.title, 'Druckaufbereitung neuer als moocp');
      expect(asks.text, contains('(Version 2) ist neuer als die, die moocp kennt (Version 1)'));
      expect(asks.text, contains('Jetzt bei GitHub nach einer neuen moocp-Version suchen?'));
      expect(asks.searchButton, isTrue);
      expect(asks.settingsButton, isFalse);
      final cannot = noticeContent(state, canSearch: false)!;
      expect(cannot.text, endsWith('Bitte moocp aktualisieren.'));
      expect(cannot.searchButton, isFalse);
      expect(cannot.settingsButton, isFalse);
    });
  });

  group('dialog', () {
    Future<NoticeChoice?> open(WidgetTester tester, NoticeContent content, Future<void> Function() act) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      NoticeChoice? choice;
      unawaited(showPrintPreparationNotice(tester.element(find.byType(Scaffold)), content).then((v) => choice = v));
      await tester.pumpAndSettle();
      await act();
      await tester.pumpAndSettle();
      return choice;
    }

    testWidgets('"Einstellungen öffnen" answers settings', (tester) async {
      final content = noticeContent(_state(0, 0), canSearch: true)!;
      final choice = await open(tester, content, () => tester.tap(find.text('Einstellungen öffnen')));
      expect(choice, NoticeChoice.settings);
    });

    testWidgets('newer: "Jetzt suchen" and "OK", no settings button', (tester) async {
      final content = noticeContent(_state(2, 2), canSearch: true)!;
      final choice = await open(tester, content, () async {
        expect(find.text('Einstellungen öffnen'), findsNothing);
        expect(find.text('OK'), findsOneWidget);
        await tester.tap(find.text('Jetzt suchen'));
      });
      expect(choice, NoticeChoice.search);
    });
  });

  group('PrintPreparationNotices', () {
    late _Settings settings;
    late List<NoticeContent> shown;
    late List<String> calls;
    late bool free;
    late bool searchPossible;
    NoticeChoice answer = NoticeChoice.ok;

    PrintPreparationNotices make() => PrintPreparationNotices(
      settings: settings,
      save: () => settings.speichern(),
      canShow: () => free,
      show: (content) async {
        shown.add(content);
        return answer;
      },
      canSearch: () => searchPossible,
      openSettings: () async => calls.add('settings'),
      search: (occasion, {required agreed}) async => calls.add('search agreed=$agreed ${occasion.noUpdateTitle}'),
    );

    setUp(() {
      settings = _Settings();
      shown = [];
      calls = [];
      free = true;
      searchPossible = true;
      answer = NoticeChoice.ok;
    });

    Future<NoticeOutcome> offer(PrintPreparationNotices n, PrintPreparationState? s,
            {String profile = 'p1', bool active = true}) =>
        n.offer(profileId: profile, state: s, active: active);

    test('once per verdict: the same key does not come twice, a new key does', () async {
      final n = make();
      expect(await offer(n, _state(null, null)), NoticeOutcome.shown);
      expect(await offer(n, _state(null, null)), NoticeOutcome.nothingToShow);
      expect(shown, hasLength(1));
      expect(await offer(n, _state(0, 0)), NoticeOutcome.shown);
      expect(shown, hasLength(2));
      expect(settings.printPreparationNoticesSeen, {'p1|notSetUp|v-|e1', 'p1|outdated|v0|e1'});
      expect(settings.saved, 2);
    });

    test('no notice when current, without a verdict, or for a profile in the background', () async {
      final n = make();
      expect(await offer(n, _state(1, 1)), NoticeOutcome.nothingToShow);
      expect(await offer(n, null), NoticeOutcome.nothingToShow);
      expect(await offer(n, _state(0, 0), active: false), NoticeOutcome.nothingToShow);
      expect(shown, isEmpty);
      expect(settings.printPreparationNoticesSeen, isEmpty, reason: 'nothing was seen, so it comes later');
      expect(await offer(n, _state(0, 0)), NoticeOutcome.shown);
    });

    test('above another dialog or before the start is through it waits and is not marked seen', () async {
      final n = make();
      free = false;
      expect(await offer(n, _state(0, 0)), NoticeOutcome.blocked);
      expect(shown, isEmpty);
      expect(settings.printPreparationNoticesSeen, isEmpty);
      free = true;
      expect(await offer(n, _state(0, 0)), NoticeOutcome.shown);
    });

    test('"OK" does nothing further', () async {
      await offer(make(), _state(null, null));
      expect(calls, isEmpty);
    });

    test('newer with the daily search on: searches at once, without a question', () async {
      settings.updatePruefen = true;
      expect(await offer(make(), _state(2, 2)), NoticeOutcome.shown);
      expect(shown, isEmpty);
      expect(calls, ['search agreed=false Druckaufbereitung neuer als moocp']);
    });

    test('newer without the daily search: asks, and "Jetzt suchen" counts as yes for this one search', () async {
      settings.updatePruefen = false;
      answer = NoticeChoice.search;
      await offer(make(), _state(2, 2));
      expect(shown.single.searchButton, isTrue);
      expect(calls, ['search agreed=true Druckaufbereitung neuer als moocp']);
      expect(settings.updatePruefen, isFalse, reason: 'the standing setting stays as it is');
    });

    test('newer, moocp cannot search: only the request to update, even with the daily search on', () async {
      searchPossible = false;
      settings.updatePruefen = true;
      await offer(make(), _state(2, 2));
      expect(shown.single.text, endsWith('Bitte moocp aktualisieren.'));
      expect(calls, isEmpty);
    });
  });
}
