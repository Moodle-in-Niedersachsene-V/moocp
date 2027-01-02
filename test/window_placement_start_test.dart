// When the main page gives the window its remembered place: after the first
// frame and only at start. Windows reports the new size at once; during a build
// that breaks the frame.

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/app_fenster.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/main.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/window_placement_keeper.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/window_placement.dart';
import 'package:nativeapi/nativeapi.dart' as nativ;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// Records when its bounds are set: during a build, and in which phase of the
/// scheduler.
class _FakeWindow implements Window {
  nativ.Rectangle current = const nativ.Rectangle(x: 10, y: 10, width: 900, height: 700);
  final restores = <({bool building, SchedulerPhase phase})>[];
  int listeners = 0;

  @override
  nativ.Rectangle get bounds => current;

  @override
  set bounds(nativ.Rectangle value) {
    restores.add((
      building: WidgetsBinding.instance.buildOwner?.debugBuilding ?? false,
      phase: SchedulerBinding.instance.schedulerPhase,
    ));
    current = value;
  }

  @override
  void setSize(nativ.Size size, bool animate) =>
      bounds = nativ.Rectangle(x: current.x, y: current.y, width: size.width, height: size.height);

  @override
  int addListener(FutureOr<void> Function(WindowEvent) callback) => ++listeners;

  @override
  bool removeListener(int listenerId) => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnsavedSettings extends Einstellungen {
  /// The federal state is answered, so no query page opens over the app.
  _UnsavedSettings({super.profile}) {
    schoolSelection = const SchoolSelection('andere', {'andere'});
  }

  @override
  Future<void> speichern() async {}
}

void main() {
  late _FakeWindow window;

  setUp(() {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    window = _FakeWindow();
    readDisplays = () => const [DisplayArea(ScreenRect(0, 0, 1920, 1040), isPrimary: true)];
  });

  tearDown(() {
    hauptFenster = null;
    readDisplays = systemDisplays;
  });

  testWidgets('the remembered place is restored after the first frame, and only once', (tester) async {
    hauptFenster = window;
    final profile = Profil(
      kennung: Profil.standardKennung,
      name: 'Moodle',
      adresse: 'https://moodle.schule.example',
      port: 47811,
      mcpName: 'moodle',
    );
    final settings = _UnsavedSettings(profile: [profile])..windowPlacement = const WindowPlacement(ScreenRect(100, 100, 1000, 800));
    final log = Protokoll();
    final moodle = MoodleZugang(log);
    final approvals = Freigaben(log);
    await tester.pumpWidget(MoocpApp(
      settings,
      log,
      moodle,
      McpDienst(settings, moodle, log, approvals, 'arbeitsordner', profil: profile),
      approvals,
      const Arbeitsordner('arbeitsordner'),
      profilWerkzeuge: const [],
      // Never completes: the start stops here, before anything else happens.
      einrichtungsstand: (_) => Completer<Never>().future,
    ));
    await tester.pump();

    expect(window.restores, [(building: false, phase: SchedulerPhase.idle)]);
    expect((window.current.width, window.current.height), (1000, 800));
    // The main page itself and the keeper, which remembers later changes.
    expect(window.listeners, 2);

    // Coming to the front later does not move a window that is in use.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(window.restores, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
