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
    test('current: nothing to say', () {
      expect(noticeContent(_state(1, 1), canSearch: true), isNull);
    });

    test('not set up: an informative tip, no warning icon, buttons to the settings', () {
      final c = noticeContent(_state(null, null), canSearch: true)!;
      expect(c.title, 'Tipp: Moodle-Seiten als Arbeitsblatt drucken');
      expect(c.text, contains('aussehen wie ein Arbeitsblatt'));
      expect(c.text, contains('„Seite x von y“'));
      expect(c.text, contains('noch nicht eingerichtet'));
      expect(c.text, contains('unter „Druckaufbereitung“'));
      expect(c.icon, Icons.print_outlined);
      expect(c.icon, isNot(Icons.warning_amber_outlined));
      expect(c.settingsButton, isTrue);
      expect(c.searchButton, isFalse);
    });

    test('outdated: names both versions and points to the settings', () {
      final c = noticeContent(_state(0, 0, expected: 2), canSearch: true)!;
      expect(c.title, 'Druckaufbereitung veraltet');
      expect(c.text, contains('Version 0 eingerichtet, moocp bringt Version 2 mit'));
      expect(c.text, contains('Moodle-Administration'));
      expect(c.icon, Icons.warning_amber_outlined);
      expect(c.settingsButton, isTrue);
    });

    test('incomplete: says what is missing, and that printing may fail', () {
      final noCss = noticeContent(_state(1, null), canSearch: true)!;
      expect(noCss.title, 'Druckaufbereitung unvollständig');
      expect(noCss.text, contains('Das Stylesheet fehlt (Skript Version 1)'));
      expect(noCss.text, contains('Der Ausdruck kann dadurch fehlerhaft sein.'));
      expect(noticeContent(_state(null, 1), canSearch: true)!.text, contains('Das Skript fehlt (Stylesheet Version 1)'));
      expect(noticeContent(_state(1, 0), canSearch: true)!.text, contains('Skript Version 1, Stylesheet Version 0'));
      final twice = evaluate(
        const ScriptFinding(present: true, versions: [1, 0]),
        const CssRead(CssFinding(present: true, version: 1)),
        1,
      );
      expect(noticeContent(twice, canSearch: true)!.text, contains('mehrfach eingefügt (Versionen 1, 0)'));
    });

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

    test('with several profiles the title starts with the profile name', () {
      expect(noticeContent(_state(0, 0), canSearch: true, profileName: 'Schule B')!.title,
          'Schule B: Druckaufbereitung veraltet');
    });

    test('the occasion of the update search carries the reason and the message', () {
      final occasion = newerOccasion(_state(3, 3));
      expect(occasion.grund, contains('(Version 3)'));
      expect(occasion.keinUpdateTitel, 'Druckaufbereitung neuer als moocp');
      expect(occasion.keinUpdateText, contains('Eine neuere moocp-Version gibt es derzeit nicht.'));
      expect(occasion.keinUpdateText, contains('der Ausdruck in Moodle ist davon nicht betroffen'));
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

    testWidgets('not set up: both buttons, the small print, OK is the filled default', (tester) async {
      final content = noticeContent(_state(null, null), canSearch: true)!;
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      unawaited(showPrintPreparationNotice(tester.element(find.byType(Scaffold)), content));
      await tester.pumpAndSettle();
      expect(find.text('Tipp: Moodle-Seiten als Arbeitsblatt drucken'), findsOneWidget);
      expect(find.text('Dieser Hinweis erscheint nur einmal.'), findsOneWidget);
      expect(find.text('Einstellungen öffnen'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'OK'), findsOneWidget);
      expect(find.byIcon(Icons.print_outlined), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_outlined), findsNothing);
    });

    testWidgets('"Einstellungen öffnen" answers settings', (tester) async {
      final content = noticeContent(_state(0, 0), canSearch: true)!;
      final choice = await open(tester, content, () => tester.tap(find.text('Einstellungen öffnen')));
      expect(choice, NoticeChoice.settings);
    });

    testWidgets('"OK" answers ok', (tester) async {
      final content = noticeContent(_state(0, 0), canSearch: true)!;
      expect(await open(tester, content, () => tester.tap(find.text('OK'))), NoticeChoice.ok);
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

    testWidgets('newer, cannot search: only OK', (tester) async {
      final content = noticeContent(_state(2, 2), canSearch: false)!;
      await open(tester, content, () async {
        expect(find.text('Jetzt suchen'), findsNothing);
        expect(find.text('Einstellungen öffnen'), findsNothing);
        expect(find.textContaining('Bitte moocp aktualisieren.'), findsOneWidget);
        await tester.tap(find.text('OK'));
      });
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
      search: (occasion, {required agreed}) async => calls.add('search agreed=$agreed ${occasion.keinUpdateTitel}'),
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
      expect(settings.druckaufbereitungGesehen, {'p1|notSetUp|s-|c-|e1', 'p1|outdated|s0|c0|e1'});
      expect(settings.saved, 2);
    });

    test('the key is stored per profile', () async {
      final n = make();
      await offer(n, _state(0, 0), profile: 'p1');
      expect(await offer(n, _state(0, 0), profile: 'p2'), NoticeOutcome.shown);
      expect(shown, hasLength(2));
    });

    test('a key stored earlier (saved settings) is not shown again', () async {
      settings.druckaufbereitungGesehen.add('p1|outdated|s0|c0|e1');
      expect(await offer(make(), _state(0, 0)), NoticeOutcome.nothingToShow);
      expect(shown, isEmpty);
    });

    test('no notice when current, without a verdict, or for a profile in the background', () async {
      final n = make();
      expect(await offer(n, _state(1, 1)), NoticeOutcome.nothingToShow);
      expect(await offer(n, null), NoticeOutcome.nothingToShow);
      expect(await offer(n, _state(0, 0), active: false), NoticeOutcome.nothingToShow);
      expect(shown, isEmpty);
      expect(settings.druckaufbereitungGesehen, isEmpty, reason: 'nothing was seen, so it comes later');
      expect(await offer(n, _state(0, 0)), NoticeOutcome.shown);
    });

    test('above another dialog or before the start is through it waits and is not marked seen', () async {
      final n = make();
      free = false;
      expect(await offer(n, _state(0, 0)), NoticeOutcome.blocked);
      expect(shown, isEmpty);
      expect(settings.druckaufbereitungGesehen, isEmpty);
      free = true;
      expect(await offer(n, _state(0, 0)), NoticeOutcome.shown);
    });

    test('"Einstellungen öffnen" opens the settings', () async {
      answer = NoticeChoice.settings;
      await offer(make(), _state(0, 0));
      expect(calls, ['settings']);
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

    test('newer, never asked about updates: asks as well', () async {
      await offer(make(), _state(2, 2));
      expect(shown.single.searchButton, isTrue);
      expect(calls, isEmpty);
    });

    test('newer, "OK": no search', () async {
      await offer(make(), _state(2, 2));
      expect(calls, isEmpty);
    });

    test('newer, moocp cannot search: only the request to update, even with the daily search on', () async {
      searchPossible = false;
      settings.updatePruefen = true;
      await offer(make(), _state(2, 2));
      expect(shown.single.text, endsWith('Bitte moocp aktualisieren.'));
      expect(calls, isEmpty);
    });

    test('a second offer while one is open is blocked', () async {
      final n = make();
      final first = offer(n, _state(0, 0));
      expect(await offer(n, _state(null, null)), NoticeOutcome.blocked);
      await first;
    });
  });
}
