// Restores the app window to where it was last closed and remembers every
// move, resize and maximize shortly after it happens, so that the place
// survives a crash too. The decisions (is the saved place on a display, how
// large may the window be, what to remember) are in ../window_placement.dart;
// this file only reads and sets the window and asks for the displays.
//
// The window comes from window_manager, the display list from nativeapi's
// DisplayManager, the same source window_manager uses itself to place a
// window (E25: native parts only from what is there anyway). Both report in
// the same coordinates on every platform, so nothing is converted: logical
// pixels with the origin at the top left of the screen space (cnativeapi:
// Windows GetMonitorLogicalRects and PhysicalToLogicalRect, macOS frame and
// visibleFrame flipped to top left, Linux GDK monitor geometry and GTK window
// size, both in application pixels).
//
// The installer (lib/installer/) has a fixed size and does not use this.

import 'dart:async';

import 'package:nativeapi/nativeapi.dart' as nativ;
import 'package:window_manager/window_manager.dart';

import '../window_placement.dart';
import 'plattform.dart';

/// How long the window has to rest before its place is saved: a drag sends
/// a stream of moves, and only where it ends counts.
const saveDelay = Duration(milliseconds: 500);

/// The step of [WindowPlacementKeeper] that failed.
enum PlacementStep { restore, listen, read, save }

/// Keeps the place of [window]: [restore] once at start, [listen] for the
/// changes, [flush] before closing, [dispose] at the end.
class WindowPlacementKeeper {
  WindowPlacementKeeper(this.window, {required this.saved, required this.save, required this.failed});

  final Window window;

  /// The place remembered last; updated with each save.
  WindowPlacement? saved;

  /// Stores a new place (in the settings).
  final Future<void> Function(WindowPlacement placement) save;

  /// Reports a failed window or save call, with the type of the error only
  /// (its text may carry paths).
  final void Function(PlacementStep step, Object error) failed;

  ListenerId? _listener;
  Timer? _timer;
  Future<void>? _saving;

  /// Gives the window its remembered place. Without one, or without a
  /// display list, the window stays as the system created it.
  void restore() {
    try {
      final displays = [
        for (final d in nativ.DisplayManager.instance.getAll())
          DisplayArea(_rect(d.workArea), isPrimary: d.isPrimary),
      ];
      final start = startPlacement(
        saved: saved,
        initial: _rect(window.bounds),
        displays: displays,
        canPosition: windowPositionKnown,
      );
      if (start == null) return;
      final b = start.bounds;
      if (start.setPosition) {
        window.bounds = nativ.Rectangle(x: b.x, y: b.y, width: b.width, height: b.height);
      } else {
        // Wayland: a client can neither learn nor choose where its window
        // is; the compositor places it. Only the size is restored there.
        window.setSize(nativ.Size(width: b.width, height: b.height), false);
      }
      if (start.maximize) window.maximize();
    } catch (e) {
      failed(PlacementStep.restore, e);
    }
  }

  /// Saves the place [saveDelay] after the last move, resize, maximize or
  /// restore of the window.
  void listen() {
    if (_listener != null) return;
    try {
      _listener = window.addListener((event) {
        if (event is WindowMovedEvent ||
            event is WindowResizedEvent ||
            event is WindowMaximizedEvent ||
            event is WindowRestoredEvent) {
          _timer?.cancel();
          _timer = Timer(saveDelay, _record);
        }
      });
    } catch (e) {
      failed(PlacementStep.listen, e);
    }
  }

  /// Saves a change that is still waiting for [saveDelay], and waits for a
  /// running save. Called before the window closes.
  Future<void> flush() async {
    final timer = _timer;
    if (timer != null && timer.isActive) {
      timer.cancel();
      _record();
    }
    await _saving;
  }

  void _record() {
    final WindowPlacement? changed;
    try {
      changed = nextPlacement(
        saved,
        bounds: _rect(window.bounds),
        maximized: window.isMaximized,
        minimized: window.isMinimized,
        fullScreen: window.isFullScreen,
        positionKnown: windowPositionKnown,
      );
    } catch (e) {
      failed(PlacementStep.read, e);
      return;
    }
    if (changed == null) return;
    final WindowPlacement next = changed;
    saved = next;
    // One save after the other: the settings file is written as a whole.
    final before = _saving ?? Future<void>.value();
    _saving = before.then((_) => save(next)).catchError((Object e) => failed(PlacementStep.save, e));
  }

  void dispose() {
    _timer?.cancel();
    final listener = _listener;
    _listener = null;
    if (listener == null) return;
    try {
      window.removeListener(listener);
    } catch (_) {
      // The window is already gone; there is nothing left to listen to.
    }
  }

  static ScreenRect _rect(nativ.Rectangle r) => ScreenRect(r.x, r.y, r.width, r.height);
}
