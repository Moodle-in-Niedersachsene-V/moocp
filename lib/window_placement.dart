// Where the app window opens and what of its place is worth remembering,
// without Flutter and without I/O: the window and display calls live in
// plattform/window_placement_keeper.dart, which feeds this file fixed values.
//
// All rectangles are in the logical screen coordinates nativeapi uses for
// windows and displays alike (origin top left, logical pixels), so no
// conversion is needed here.

import 'dart:math' as math;

/// A rectangle on the screen, in logical pixels.
final class ScreenRect {
  const ScreenRect(this.x, this.y, this.width, this.height);

  final double x;
  final double y;
  final double width;
  final double height;

  double get right => x + width;
  double get bottom => y + height;
  double get area => width * height;

  /// The area this rectangle shares with [other]; 0 if they do not overlap.
  double overlap(ScreenRect other) {
    final w = math.min(right, other.right) - math.max(x, other.x);
    final h = math.min(bottom, other.bottom) - math.max(y, other.y);
    return w > 0 && h > 0 ? w * h : 0;
  }

  @override
  bool operator ==(Object other) =>
      other is ScreenRect && other.x == x && other.y == y && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);

  @override
  String toString() => 'ScreenRect($x, $y, $width, $height)';
}

/// A connected display: the part of it a window may use (without task bar or
/// menu bar), and whether it is the primary one.
final class DisplayArea {
  const DisplayArea(this.workArea, {this.isPrimary = false});

  final ScreenRect workArea;
  final bool isPrimary;
}

/// The remembered place of the window: its normal (not maximized) bounds and
/// whether it was maximized.
final class WindowPlacement {
  const WindowPlacement(this.bounds, {this.maximized = false});

  final ScreenRect bounds;
  final bool maximized;

  /// The stored form in the settings file. The keys are German like the rest
  /// of that file, whose language stays as it is.
  Map<String, Object?> toJson() => {
        'x': bounds.x,
        'y': bounds.y,
        'breite': bounds.width,
        'hoehe': bounds.height,
        'maximiert': maximized,
      };

  /// Reads [toJson]'s form; null for anything else (missing or non-finite
  /// numbers, an empty size), so a damaged entry means "nothing remembered".
  static WindowPlacement? fromJson(Object? json) {
    if (json is! Map) return null;
    double? number(String key) {
      final v = json[key];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final x = number('x'), y = number('y'), w = number('breite'), h = number('hoehe');
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
    return WindowPlacement(ScreenRect(x, y, w, h), maximized: json['maximiert'] == true);
  }

  @override
  bool operator ==(Object other) => other is WindowPlacement && other.bounds == bounds && other.maximized == maximized;

  @override
  int get hashCode => Object.hash(bounds, maximized);

  @override
  String toString() => 'WindowPlacement($bounds, maximized: $maximized)';
}

/// What to do with the window at start.
final class StartPlacement {
  const StartPlacement(this.bounds, {required this.setPosition, required this.maximize});

  /// The normal bounds to give the window. Without [setPosition] only their
  /// size applies.
  final ScreenRect bounds;
  final bool setPosition;

  /// Whether to maximize the window after giving it [bounds].
  final bool maximize;

  @override
  bool operator ==(Object other) =>
      other is StartPlacement && other.bounds == bounds && other.setPosition == setPosition && other.maximize == maximize;

  @override
  int get hashCode => Object.hash(bounds, setPosition, maximize);

  @override
  String toString() => 'StartPlacement($bounds, setPosition: $setPosition, maximize: $maximize)';
}

/// The share of the window that has to lie on the connected displays for the
/// saved place to count as reachable. Less than that (the second monitor is
/// gone, the resolution shrank) and the window opens on the primary display.
const double minVisibleShare = 0.5;

/// Where the window opens, from the [saved] place, the [initial] bounds the
/// system created the window with, and the connected [displays].
///
/// Null means: leave the window as the system created it (nothing saved, or
/// no displays known). [canPosition] is false where the app cannot learn or
/// set its window position (Wayland); then only the saved size applies, kept
/// within the primary display.
StartPlacement? startPlacement({
  required WindowPlacement? saved,
  required ScreenRect initial,
  required List<DisplayArea> displays,
  required bool canPosition,
}) {
  if (saved == null || displays.isEmpty) return null;
  final primary = displays.firstWhere((d) => d.isPrimary, orElse: () => displays.first).workArea;
  if (!canPosition) {
    final size = (
      width: _fitLength(saved.bounds.width, primary.width, frameTolerance * 2),
      height: _fitLength(saved.bounds.height, primary.height, frameTolerance),
    );
    return StartPlacement(
      ScreenRect(initial.x, initial.y, size.width, size.height),
      setPosition: false,
      maximize: saved.maximized,
    );
  }
  final b = saved.bounds;
  final visible = displays.fold<double>(0, (sum, d) => sum + b.overlap(d.workArea));
  if (visible < b.area * minVisibleShare) {
    final size = _fit(initial, primary);
    return StartPlacement(
      ScreenRect(
        primary.x + (primary.width - size.width) / 2,
        primary.y + (primary.height - size.height) / 2,
        size.width,
        size.height,
      ),
      setPosition: true,
      maximize: saved.maximized,
    );
  }
  // The display the window lands on is the one holding most of it. It is
  // never larger than that display and lies fully on it, so its title bar
  // stays reachable; a window already on it keeps its exact place, also when
  // it exceeds the work area by no more than the invisible frame
  // ([frameTolerance]) at the left, right and bottom.
  var target = displays.first.workArea;
  for (final d in displays) {
    if (b.overlap(d.workArea) > b.overlap(target)) target = d.workArea;
  }
  final x = _fitAxis(b.x, b.width, target.x, target.right, before: frameTolerance, after: frameTolerance);
  final y = _fitAxis(b.y, b.height, target.y, target.bottom, before: 0, after: frameTolerance);
  return StartPlacement(
    ScreenRect(x.start, y.start, x.length, y.length),
    setPosition: true,
    maximize: saved.maximized,
  );
}

/// How far (logical pixels) a saved window may exceed the work area of its
/// display before it is moved or made smaller. On Windows the bounds of a
/// window include an invisible resize frame of about 7 logical pixels at the
/// left, right and bottom: a window flush with a screen edge, or snapped to
/// half the screen with Win+Arrow, is saved with such an overhang, and moving
/// or shrinking it on restore would change what the user had set. The top has
/// none (the title bar must stay on screen). Applied on every platform; where
/// there is no such frame, 8 pixels beyond the edge change nothing visible.
const double frameTolerance = 8;

/// The part of one axis a window takes: from [pos] over [len], kept as it is
/// within the work area from [start] to [end] widened by [before] and
/// [after]; otherwise no longer than the work area and moved fully into it.
({double start, double length}) _fitAxis(
  double pos,
  double len,
  double start,
  double end, {
  required double before,
  required double after,
}) {
  if (pos >= start - before && pos + len <= end + after) return (start: pos, length: len);
  final length = math.min(len, end - start);
  return (start: pos.clamp(start, end - length).toDouble(), length: length);
}

/// [length], no larger than [extent] plus [tolerance].
double _fitLength(double length, double extent, double tolerance) =>
    length <= extent + tolerance ? length : extent;

/// The size of [r], no larger than [area].
({double width, double height}) _fit(ScreenRect r, ScreenRect area) =>
    (width: math.min(r.width, area.width), height: math.min(r.height, area.height));

/// The place to remember after the window changed, from the [last] remembered
/// one and the window's state now. Null keeps [last] as it is.
///
/// Only normal bounds are remembered: while the window is maximized, the
/// bounds from before stay, so that un-maximizing after a restart returns to
/// them. A minimized or full-screen window changes nothing. Without
/// [positionKnown] (Wayland reports every window at 0,0) the size is taken
/// and the remembered position kept.
WindowPlacement? nextPlacement(
  WindowPlacement? last, {
  required ScreenRect bounds,
  required bool maximized,
  required bool minimized,
  required bool fullScreen,
  required bool positionKnown,
}) {
  if (minimized || fullScreen || bounds.width <= 0 || bounds.height <= 0) return null;
  final WindowPlacement next;
  if (maximized) {
    next = WindowPlacement(last?.bounds ?? bounds, maximized: true);
  } else if (!positionKnown && last != null) {
    next = WindowPlacement(ScreenRect(last.bounds.x, last.bounds.y, bounds.width, bounds.height));
  } else {
    next = WindowPlacement(bounds);
  }
  return next == last ? null : next;
}
