// The helper for waiting on an event (test/hilfen/notbremse.dart, #486): it
// returns the event, fails at once with an earlier outcome, and fails with a
// diagnosis when the emergency brake applies. The short limits here race
// nothing: the awaited completers never complete.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/notbremse.dart';

void main() {
  test('the emergency brake stays below the default timeout of 30 s per test', () {
    expect(notbremse, lessThan(const Duration(seconds: 30)));
  });

  test('returns the value of the event', () async {
    expect(await bisEreignis(Future.value(7), was: 'the number'), 7);
  });

  test('an event that comes before the earlier outcome wins, and the later outcome changes nothing', () async {
    final spaeter = Completer<String>();
    expect(await bisEreignis(Future.value('da'), was: 'the event', frueherAusgang: spaeter.future), 'da');
    spaeter.complete('zu spät');
    spaeter.future.ignore();
    await Future<void>.delayed(Duration.zero);
  });

  test('an earlier outcome fails at once and names it', () async {
    final uhr = Stopwatch()..start();
    await expectLater(
      bisEreignis(Completer<void>().future, was: 'the approval', frueherAusgang: Future.value('Nicht ausgeführt')),
      throwsA(isA<TestFailure>().having((f) => f.message, 'message', allOf(contains('the approval'), contains('Nicht ausgeführt')))),
    );
    expect(uhr.elapsed, lessThan(notbremse), reason: 'not only at the emergency brake');
  });

  test('an earlier error fails at once and names it', () async {
    await expectLater(
      bisEreignis(Completer<void>().future, was: 'the start', frueherAusgang: Future<void>.error(StateError('abgestürzt'))),
      throwsA(isA<TestFailure>().having((f) => f.message, 'message', contains('abgestürzt'))),
    );
  });

  test('an error of the event itself goes to the caller unchanged', () async {
    await expectLater(bisEreignis(Future<void>.error(StateError('kaputt')), was: 'the event'), throwsStateError);
  });

  test('a timeout of the event itself is not taken for the emergency brake', () async {
    await expectLater(
      bisEreignis(Future<void>.error(TimeoutException('Moodle antwortet nicht')), was: 'the event'),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('the emergency brake fails with what was awaited and asks for the diagnosis', () async {
    var gefragt = 0;
    await expectLater(
      bisEreignis(
        Completer<void>().future,
        was: 'the end of the input',
        frist: const Duration(milliseconds: 50),
        diagnose: () {
          gefragt++;
          return 'nothing received';
        },
      ),
      throwsA(isA<TestFailure>().having((f) => f.message, 'message', contains('the end of the input'))),
    );
    expect(gefragt, 1);
  });
}
