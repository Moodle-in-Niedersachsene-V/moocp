// The keeper's saving and reading rules (lib/plattform/window_placement_keeper.dart)
// with a window that only holds values; restoring needs a real display list
// and is checked by hand.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/window_placement_keeper.dart';
import 'package:moocp/window_placement.dart';
import 'package:nativeapi/nativeapi.dart' as nativ;
import 'package:window_manager/window_manager.dart';

class _FakeWindow implements Window {
  nativ.Rectangle current = const nativ.Rectangle(x: 100, y: 100, width: 900, height: 700);
  bool readFails = false;
  int listeners = 0;
  int removed = 0;
  void Function(WindowEvent)? callback;

  @override
  nativ.Rectangle get bounds {
    if (readFails) throw StateError('window gone');
    return current;
  }

  @override
  bool get isMaximized => false;
  @override
  bool get isMinimized => false;
  @override
  bool get isFullScreen => false;

  @override
  int addListener(FutureOr<void> Function(WindowEvent) callback) {
    listeners++;
    this.callback = callback;
    return listeners;
  }

  @override
  bool removeListener(int listenerId) {
    removed++;
    callback = null;
    return true;
  }

  void move(double x) {
    current = nativ.Rectangle(x: x, y: current.y, width: current.width, height: current.height);
    callback?.call(WindowMovedEvent(windowId: 1, newPosition: nativ.Point(x: x, y: current.y)));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeWindow window;
  late List<WindowPlacement> stored;
  late List<(PlacementStep, Object)> failures;
  bool saveFails = false;

  WindowPlacementKeeper keeper({WindowPlacement? saved}) => WindowPlacementKeeper(
    window,
    saved: saved,
    save: (placement) async {
      if (saveFails) throw const FormatException('locked');
      stored.add(placement);
    },
    failed: (step, error) => failures.add((step, error)),
  );

  setUp(() {
    window = _FakeWindow();
    stored = [];
    failures = [];
    saveFails = false;
  });

  test('a move is saved on flush', () async {
    final k = keeper()..listen();
    window.move(300);
    await k.flush();
    expect(stored, [const WindowPlacement(ScreenRect(300, 100, 900, 700))]);
    expect(failures, isEmpty);
  });

  test('a read failure is reported once and ends the listening', () async {
    final k = keeper()..listen();
    window.readFails = true;
    window.move(300);
    await k.flush();
    window.move(400);
    await k.flush();
    expect(failures.map((f) => f.$1), [PlacementStep.read]);
    expect(window.removed, 1);
    expect(stored, isEmpty);
  });

  test('a failed save is tried again by the next flush', () async {
    final k = keeper()..listen();
    saveFails = true;
    window.move(300);
    await k.flush();
    expect(failures.map((f) => f.$1), [PlacementStep.save]);
    expect(stored, isEmpty);
    expect(k.saved, isNull);

    saveFails = false;
    window.callback!(const WindowMovedEvent(windowId: 1, newPosition: nativ.Point(x: 300, y: 100)));
    await k.flush();
    expect(stored, [const WindowPlacement(ScreenRect(300, 100, 900, 700))]);
    expect(k.saved, stored.single);
  });

  test('flush retries a failed delayed save without another window event', () {
    fakeAsync((clock) {
      final k = keeper()..listen();
      saveFails = true;
      window.move(300);
      clock.elapse(saveDelay);
      expect(failures.map((f) => f.$1), [PlacementStep.save]);
      saveFails = false;
      unawaited(k.flush());
      clock.flushMicrotasks();
      expect(stored, [const WindowPlacement(ScreenRect(300, 100, 900, 700))]);
    });
  });

  test('after a failed save the place from the last good save stays the reference', () async {
    const first = WindowPlacement(ScreenRect(100, 100, 900, 700));
    final k = keeper(saved: first)..listen();
    saveFails = true;
    window.move(300);
    await k.flush();
    expect(k.saved, first);
    // Going back to the stored place needs no save.
    window.move(100);
    await k.flush();
    expect(stored, isEmpty);
  });
}
