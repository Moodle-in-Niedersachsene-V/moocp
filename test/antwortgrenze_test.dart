// The response limit of MoodleZugang on an injected timer (#498): it must
// behave like Future.timeout and Stream.timeout, which it replaces.
import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/antwortgrenze.dart';

import 'hilfen/fake_zeit.dart';

void main() {
  const grenze = Duration(seconds: 30);

  group('mitAntwortgrenze', () {
    test('a result before the limit comes through, and its timer ends with it', () async {
      final zeit = FakeZeit();
      expect(await mitAntwortgrenze(Future.value(7), grenze, timer: zeit.fabrik), 7);
      expect(zeit.gestellt, [grenze]);
      expect(zeit.timer, isEmpty, reason: 'no timer is left behind');
    });

    test('an error before the limit comes through unchanged', () async {
      final zeit = FakeZeit();
      await expectLater(
        mitAntwortgrenze(Future<int>.error(const SocketException('weg')), grenze, timer: zeit.fabrik),
        throwsA(isA<SocketException>()),
      );
      expect(zeit.timer, isEmpty);
    });

    test('when the limit runs out: TimeoutException with the limit; a late result is dropped', () async {
      final zeit = FakeZeit();
      final spaet = Completer<int>();
      final f = mitAntwortgrenze(spaet.future, grenze, timer: zeit.fabrik);
      await zeit.vor(grenze - const Duration(milliseconds: 1));
      var fertig = false;
      unawaited(f.then((_) => fertig = true, onError: (_) => fertig = true));
      await Future<void>.delayed(Duration.zero);
      expect(fertig, isFalse, reason: 'not before the limit');
      await zeit.vor(const Duration(milliseconds: 1));
      await expectLater(f, throwsA(isA<TimeoutException>().having((e) => e.duration, 'duration', grenze)));
      spaet.complete(1);
      spaet.future.ignore();
    });
  });

  group('stromMitAntwortgrenze', () {
    test('each part restarts the limit; the end of the stream ends the timer', () async {
      final zeit = FakeZeit();
      final quelle = StreamController<int>();
      final teile = <int>[];
      final fertig = stromMitAntwortgrenze(quelle.stream, grenze, timer: zeit.fabrik).forEach(teile.add);
      await zeit.vor(const Duration(seconds: 20));
      quelle.add(1);
      await zeit.vor(const Duration(seconds: 20));
      quelle.add(2);
      await zeit.vor(const Duration(seconds: 20));
      await quelle.close();
      await fertig;
      expect(teile, [1, 2], reason: '60 s in all, but never 30 s without a part');
      expect(zeit.timer, isEmpty);
    });

    test('no part within the limit: the stream reports a TimeoutException, and await for ends with it', () async {
      final zeit = FakeZeit();
      final quelle = StreamController<int>();
      addTearDown(quelle.close);
      final teile = <int>[];
      Future<void> lesen() async {
        await for (final t in stromMitAntwortgrenze(quelle.stream, grenze, timer: zeit.fabrik)) {
          teile.add(t);
        }
      }

      final f = expectLater(lesen(), throwsA(isA<TimeoutException>().having((e) => e.duration, 'duration', grenze)));
      quelle.add(1);
      await zeit.vor(grenze);
      await f;
      expect(teile, [1]);
      expect(quelle.hasListener, isFalse, reason: 'await for cancels the source');
      expect(zeit.timer, isEmpty);
    });

    test('an error of the source comes through unchanged and starts the limit again', () async {
      final zeit = FakeZeit();
      final quelle = StreamController<int>();
      addTearDown(quelle.close);
      final fehler = <Object>[];
      final abo = stromMitAntwortgrenze(quelle.stream, grenze, timer: zeit.fabrik).listen((_) {}, onError: fehler.add);
      await zeit.vor(const Duration(seconds: 20));
      quelle.addError(const SocketException('weg'));
      await zeit.vor(const Duration(seconds: 20));
      expect(fehler.single, isA<SocketException>(), reason: '40 s in all, but 20 s since the error');
      await zeit.vor(const Duration(seconds: 10));
      expect(fehler.last, isA<TimeoutException>());
      await abo.cancel();
      expect(zeit.timer, isEmpty);
    });

    test('while the listener pauses, the time does not count', () async {
      final zeit = FakeZeit();
      final quelle = StreamController<int>();
      addTearDown(quelle.close);
      final abo = stromMitAntwortgrenze(quelle.stream, grenze, timer: zeit.fabrik).listen((_) {});
      final fehler = <Object>[];
      abo.onError(fehler.add);
      abo.pause();
      await zeit.vor(const Duration(minutes: 5));
      expect(fehler, isEmpty);
      abo.resume();
      await zeit.vor(grenze);
      expect(fehler.single, isA<TimeoutException>());
      await abo.cancel();
      expect(zeit.timer, isEmpty);
    });
  });
}
