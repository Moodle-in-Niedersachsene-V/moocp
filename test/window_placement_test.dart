// Where the app window opens and what of its place is remembered
// (lib/window_placement.dart), with fixed displays and rectangles; stored in
// the settings under `fensterlage` (lib/einstellungen.dart). The window and
// display calls themselves (lib/plattform/window_placement_keeper.dart) need
// a real window and are checked by hand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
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
  });

  group('stored form', () {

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

}
