// Waiting for an event in a plain `test` (#486, pattern from #481): the test
// waits for the event itself, not for a point in time. The limit in real time
// is only an emergency brake that turns a real hang into a clear failure with
// a diagnosis. Under load (several suites side by side, a busy CI runner)
// sockets, pipes and processes answer late; a limit of a few seconds then
// turns a correct app red.
//
// For conditions without a future, use `bisWahr` from echte_ein_ausgabe.dart
// with `frist: notbremse`.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// The emergency brake for waiting on an event in real time. It stays below
/// the default timeout of 30 s per test, so the failure names what was awaited
/// instead of the generic timeout message.
const notbremse = Duration(seconds: 20);

/// Waits until [ereignis] completes and returns its value, at most [frist].
///
/// If [frueherAusgang] completes first (with a value or an error), the test
/// fails at once and names that outcome: the awaited event can no longer
/// come, and waiting for the brake would only hide the real cause. When
/// [frist] runs out, it writes the elapsed time and [diagnose] via
/// [printOnFailure], and the test fails with [was] as the reason. An error of
/// [ereignis] itself goes to the caller unchanged.
Future<T> bisEreignis<T>(
  Future<T> ereignis, {
  required String was,
  Future<Object?>? frueherAusgang,
  String Function()? diagnose,
  Duration frist = notbremse,
}) async {
  final uhr = Stopwatch()..start();
  void ausgeben(String wie) => printOnFailure(
    [
      'Waited for: $was',
      'Elapsed: ${uhr.elapsedMilliseconds} ms (emergency brake ${frist.inMilliseconds} ms); $wie',
      if (diagnose != null) 'State: ${diagnose()}',
    ].join('\n'),
  );

  // The brake and an earlier outcome both end the wait through [frueh]; the
  // brake is a timer of its own, so a TimeoutException of [ereignis] itself
  // reaches the caller unchanged.
  final frueh = Completer<Never>();
  var fertig = false;
  final bremse = Timer(frist, () {
    if (fertig || frueh.isCompleted) return;
    ausgeben('emergency brake applied');
    frueh.completeError(TestFailure('$was did not happen within ${frist.inSeconds} s (emergency brake)'));
  });
  // Set as soon as the event is there, before the wait resumes: an earlier
  // outcome in that gap is no longer a failure.
  final ergebnis = ereignis.whenComplete(() => fertig = true);
  if (frueherAusgang != null) {
    unawaited(
      frueherAusgang.then(
        (wert) {
          if (fertig || frueh.isCompleted) return;
          ausgeben('ended differently first');
          frueh.completeError(TestFailure('$was did not happen; first came: $wert'));
        },
        onError: (Object fehler) {
          if (fertig || frueh.isCompleted) return;
          ausgeben('ended differently first');
          frueh.completeError(TestFailure('$was did not happen; first came the error: $fehler'));
        },
      ),
    );
  }
  try {
    return await Future.any<T>([ergebnis, frueh.future]);
  } finally {
    fertig = true;
    bremse.cancel();
    frueh.future.ignore();
  }
}
