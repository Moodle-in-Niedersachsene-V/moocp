// Where the app window opens and what of its place is remembered
// (lib/window_placement.dart), with fixed displays and rectangles; stored in
// the settings under `fensterlage` (lib/einstellungen.dart). The window and
// display calls themselves (lib/plattform/window_placement_keeper.dart) need
// a real window and are checked by hand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plattform/plattform.dart';
import 'package:moocp/window_placement.dart';
import 'package:path/path.dart' as p;

// Two displays side by side, the primary on the left: 1920 x 1080 with a
// 40 px task bar at the bottom, then 1280 x 1024 to the right of it.
const primary = DisplayArea(ScreenRect(0, 0, 1920, 1040), isPrimary: true);
const second = DisplayArea(ScreenRect(1920, 0, 1280, 984));
const both = [primary, second];

// Where the system creates the window before anything is restored.
const initial = ScreenRect(10, 10, 1280, 720);

void main() {
  group('startPlacement', () {
    test('without a saved place the window stays as the system created it', () {
      expect(startPlacement(saved: null, initial: initial, displays: both, canPosition: true), isNull);
    });

    test('without a known display the window stays as the system created it', () {
      const saved = WindowPlacement(ScreenRect(100, 100, 800, 600));
      expect(startPlacement(saved: saved, initial: initial, displays: const [], canPosition: true), isNull);
    });

    test('a place fully on a display is restored exactly, on the second display too', () {
      const onPrimary = WindowPlacement(ScreenRect(200, 150, 900, 700));
      const onSecond = WindowPlacement(ScreenRect(2000, 100, 1000, 800), maximized: true);
      expect(
        startPlacement(saved: onPrimary, initial: initial, displays: both, canPosition: true),
        const StartPlacement(ScreenRect(200, 150, 900, 700), setPosition: true, maximize: false),
      );
      expect(
        startPlacement(saved: onSecond, initial: initial, displays: both, canPosition: true),
        const StartPlacement(ScreenRect(2000, 100, 1000, 800), setPosition: true, maximize: true),
      );
    });

    test('a window across both displays stays where it is', () {
      const saved = WindowPlacement(ScreenRect(1500, 100, 800, 600));
      expect(
        startPlacement(saved: saved, initial: initial, displays: both, canPosition: true),
        // Most of it (420 of 800 px) is on the primary display: it moves fully
        // onto that one, so its title bar is reachable.
        const StartPlacement(ScreenRect(1120, 100, 800, 600), setPosition: true, maximize: false),
      );
    });

    test('a window mostly on a display but partly off screen is moved fully onto it', () {
      const saved = WindowPlacement(ScreenRect(-100, -20, 800, 600));
      expect(
        startPlacement(saved: saved, initial: initial, displays: both, canPosition: true),
        const StartPlacement(ScreenRect(0, 0, 800, 600), setPosition: true, maximize: false),
      );
    });

    test('a window larger than the display it lands on is made to fit it', () {
      // Saved on a large display that is now the 1280 x 984 second one.
      const saved = WindowPlacement(ScreenRect(1920, 0, 1800, 1100));
      const onlySecond = [DisplayArea(ScreenRect(1920, 0, 1280, 984), isPrimary: true)];
      expect(
        startPlacement(saved: saved, initial: initial, displays: onlySecond, canPosition: true),
        const StartPlacement(ScreenRect(1920, 0, 1280, 984), setPosition: true, maximize: false),
      );
    });

    test('a place on an unplugged second display opens centred on the primary one in the initial size', () {
      const saved = WindowPlacement(ScreenRect(2000, 100, 1000, 800));
      expect(
        startPlacement(saved: saved, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(320, 160, 1280, 720), setPosition: true, maximize: false),
      );
    });

    test('the fallback keeps the maximized state and fits a small primary display', () {
      const saved = WindowPlacement(ScreenRect(5000, 5000, 1000, 800), maximized: true);
      const small = [DisplayArea(ScreenRect(0, 0, 1024, 728), isPrimary: true)];
      expect(
        startPlacement(saved: saved, initial: initial, displays: small, canPosition: true),
        const StartPlacement(ScreenRect(0, 4, 1024, 720), setPosition: true, maximize: true),
      );
    });

    test('less than half of the window on a display counts as off screen', () {
      // 300 of 1000 px wide lie on the primary display.
      const saved = WindowPlacement(ScreenRect(-700, 100, 1000, 600));
      expect(
        startPlacement(saved: saved, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(320, 160, 1280, 720), setPosition: true, maximize: false),
      );
    });

    test('without a primary flag the first display is the primary one', () {
      const saved = WindowPlacement(ScreenRect(9000, 0, 800, 600));
      const unflagged = [DisplayArea(ScreenRect(100, 0, 1600, 900)), DisplayArea(ScreenRect(1700, 0, 1600, 900))];
      expect(
        startPlacement(saved: saved, initial: initial, displays: unflagged, canPosition: true),
        const StartPlacement(ScreenRect(260, 90, 1280, 720), setPosition: true, maximize: false),
      );
    });

    test('the invisible window frame at the screen edge is kept', () {
      // Windows saves a window flush with the left edge at x = -7.
      const flush = WindowPlacement(ScreenRect(-7, 100, 900, 700));
      expect(
        startPlacement(saved: flush, initial: initial, displays: both, canPosition: true),
        const StartPlacement(ScreenRect(-7, 100, 900, 700), setPosition: true, maximize: false),
      );
    });

    test('a window snapped to half the screen, 7 px over the work area, is kept', () {
      const half = WindowPlacement(ScreenRect(-7, 0, 974, 1047));
      expect(
        startPlacement(saved: half, initial: initial, displays: both, canPosition: true),
        const StartPlacement(ScreenRect(-7, 0, 974, 1047), setPosition: true, maximize: false),
      );
      const right = WindowPlacement(ScreenRect(953, 0, 974, 1047));
      expect(
        startPlacement(saved: right, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(953, 0, 974, 1047), setPosition: true, maximize: false),
      );
    });

    test('a window beyond the frame tolerance is still clamped onto the display', () {
      const left = WindowPlacement(ScreenRect(-20, 100, 900, 700));
      expect(
        startPlacement(saved: left, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(0, 100, 900, 700), setPosition: true, maximize: false),
      );
      const tall = WindowPlacement(ScreenRect(100, 0, 900, 1060));
      expect(
        startPlacement(saved: tall, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(100, 0, 900, 1040), setPosition: true, maximize: false),
      );
      // The top has no invisible frame: the title bar stays on the display.
      const high = WindowPlacement(ScreenRect(100, -7, 900, 700));
      expect(
        startPlacement(saved: high, initial: initial, displays: const [primary], canPosition: true),
        const StartPlacement(ScreenRect(100, 0, 900, 700), setPosition: true, maximize: false),
      );
    });

    test('without a known position (Wayland) only the size applies, kept within the primary display', () {
      const saved = WindowPlacement(ScreenRect(2000, 100, 2400, 800), maximized: true);
      expect(
        startPlacement(saved: saved, initial: initial, displays: both, canPosition: false),
        const StartPlacement(ScreenRect(10, 10, 1920, 800), setPosition: false, maximize: true),
      );
    });
  });

  group('nextPlacement', () {
    const last = WindowPlacement(ScreenRect(100, 100, 900, 700));

    WindowPlacement? next(
      WindowPlacement? from,
      ScreenRect bounds, {
      bool maximized = false,
      bool minimized = false,
      bool fullScreen = false,
      bool positionKnown = true,
    }) => nextPlacement(
      from,
      bounds: bounds,
      maximized: maximized,
      minimized: minimized,
      fullScreen: fullScreen,
      positionKnown: positionKnown,
    );

    test('a moved or resized normal window is remembered as it is', () {
      expect(next(last, const ScreenRect(300, 200, 1000, 750)), const WindowPlacement(ScreenRect(300, 200, 1000, 750)));
      expect(next(null, const ScreenRect(300, 200, 1000, 750)), const WindowPlacement(ScreenRect(300, 200, 1000, 750)));
    });

    test('an unchanged place gives nothing to save', () {
      expect(next(last, const ScreenRect(100, 100, 900, 700)), isNull);
    });

    test('maximizing keeps the normal bounds from before', () {
      expect(
        next(last, const ScreenRect(0, 0, 1920, 1040), maximized: true),
        const WindowPlacement(ScreenRect(100, 100, 900, 700), maximized: true),
      );
      expect(
        next(null, const ScreenRect(0, 0, 1920, 1040), maximized: true),
        const WindowPlacement(ScreenRect(0, 0, 1920, 1040), maximized: true),
      );
    });

    test('un-maximizing remembers the normal bounds again', () {
      const maximized = WindowPlacement(ScreenRect(100, 100, 900, 700), maximized: true);
      expect(next(maximized, const ScreenRect(100, 100, 900, 700)), last);
    });

    test('a minimized or full-screen window or an empty size changes nothing', () {
      expect(next(last, const ScreenRect(-32000, -32000, 160, 28), minimized: true), isNull);
      expect(next(last, const ScreenRect(0, 0, 1920, 1080), fullScreen: true), isNull);
      expect(next(last, const ScreenRect(0, 0, 0, 0)), isNull);
    });

    test('without a known position (Wayland) the size is taken and the position kept', () {
      expect(next(last, const ScreenRect(0, 0, 1000, 750), positionKnown: false), const WindowPlacement(ScreenRect(100, 100, 1000, 750)));
      expect(next(null, const ScreenRect(0, 0, 1000, 750), positionKnown: false), const WindowPlacement(ScreenRect(0, 0, 1000, 750)));
    });
  });

  group('stored form', () {
    test('round trip through the German keys', () {
      const placement = WindowPlacement(ScreenRect(-1200.5, 40, 1000, 800), maximized: true);
      expect(placement.toJson(), {'x': -1200.5, 'y': 40.0, 'breite': 1000.0, 'hoehe': 800.0, 'maximiert': true});
      expect(WindowPlacement.fromJson(jsonDecode(jsonEncode(placement.toJson()))), placement);
    });

    test('a damaged entry means nothing remembered', () {
      expect(WindowPlacement.fromJson(null), isNull);
      expect(WindowPlacement.fromJson('x'), isNull);
      expect(WindowPlacement.fromJson({'x': 0, 'y': 0, 'breite': 800}), isNull);
      expect(WindowPlacement.fromJson({'x': 0, 'y': 0, 'breite': 0, 'hoehe': 600}), isNull);
      expect(WindowPlacement.fromJson({'x': '0', 'y': 0, 'breite': 800, 'hoehe': 600}), isNull);
      expect(WindowPlacement.fromJson({'x': double.nan, 'y': 0, 'breite': 800, 'hoehe': 600}), isNull);
      expect(
        WindowPlacement.fromJson({'x': 1, 'y': 2, 'breite': 800, 'hoehe': 600}),
        const WindowPlacement(ScreenRect(1, 2, 800, 600)),
      );
    });

    test('the settings keep the place once for the app and leave older keys as they are', () async {
      final dir = Directory.systemTemp.createTempSync('moocp_fensterlage_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'einstellungen.json'));
      final settings = Einstellungen(moodleAdresse: 'https://moodle.schule.example');
      await settings.speichernNach(file);
      final before = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(before.containsKey('fensterlage'), isFalse);

      settings.windowPlacement = const WindowPlacement(ScreenRect(200, 150, 900, 700), maximized: true);
      await settings.speichernNach(file);
      final after = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(after['fensterlage'], {'x': 200.0, 'y': 150.0, 'breite': 900.0, 'hoehe': 700.0, 'maximiert': true});
      expect({...after}..remove('fensterlage'), before);

      final loaded = await Einstellungen.laden(datei: file);
      expect(loaded.windowPlacement, settings.windowPlacement);
    });
  });

  group('waylandSession', () {
    test('WAYLAND_DISPLAY means Wayland unless GDK_BACKEND puts X11 first', () {
      expect(waylandSession({'WAYLAND_DISPLAY': 'wayland-0'}), isTrue);
      expect(waylandSession({'WAYLAND_DISPLAY': 'wayland-0', 'GDK_BACKEND': 'x11'}), isFalse);
      expect(waylandSession({'WAYLAND_DISPLAY': 'wayland-0', 'GDK_BACKEND': 'x11,wayland'}), isFalse);
      expect(waylandSession({'GDK_BACKEND': 'wayland,x11'}), isTrue);
      expect(waylandSession({'DISPLAY': ':0'}), isFalse);
      expect(waylandSession({'WAYLAND_DISPLAY': ''}), isFalse);
    });
  });
}
