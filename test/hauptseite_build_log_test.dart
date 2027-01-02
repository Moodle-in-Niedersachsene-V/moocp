// Logging to Protokoll during a main-page build/layout must not throw
// "setState() or markNeedsBuild() called during build" or enter an error loop
// (#794).

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/hauptseite.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnsavedSettings extends Einstellungen {
  /// The federal state is answered, so no query page opens over the app.
  _UnsavedSettings({super.profile}) {
    schoolSelection = const SchoolSelection('andere', {'andere'});
  }

  @override
  Future<void> speichern() async {}
}

class _CountingProtokoll extends Protokoll {
  int hinweiseReads = 0;
  bool logOnEveryBuild = false;

  @override
  List<String> get hinweise {
    hinweiseReads++;
    if (logOnEveryBuild) {
      eintrag(Art.fehler, 'persistent build error #$hinweiseReads');
    }
    return super.hinweise;
  }
}

void main() {
  setUp(() {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
  });

  Widget buildTestApp({
    required _CountingProtokoll log,
    required ValueNotifier<List<String>> entriesToLogDuringBuild,
  }) {
    final profile = Profil(
      kennung: Profil.standardKennung,
      name: 'Moodle',
      adresse: 'https://moodle.schule.example',
      port: 47811,
      mcpName: 'moodle',
    );
    final settings = _UnsavedSettings(profile: [profile]);
    final moodle = MoodleZugang(log);
    final approvals = Freigaben(log);
    return MaterialApp(
      home: Stack(
        children: [
          Hauptseite(
            settings,
            log,
            moodle,
            McpDienst(settings, moodle, log, approvals, 'arbeitsordner', profil: profile),
            approvals,
            const Arbeitsordner('arbeitsordner'),
            profilWerkzeuge: const [],
            // Never completes: keeps startup quiet during the test.
            einrichtungsstand: (_) => Completer<Never>().future,
          ),
          ValueListenableBuilder<List<String>>(
            valueListenable: entriesToLogDuringBuild,
            builder: (context, pending, _) {
              if (pending.isNotEmpty) {
                final batch = List<String>.of(pending);
                pending.clear();
                for (final entry in batch) {
                  log.eintrag(Art.info, entry);
                }
              }
              return const SizedBox.shrink();
            },
          ),
        ],
      ),
    );
  }

  testWidgets('logging during build defers and coalesces without error or loop', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final log = _CountingProtokoll();
    final entriesToLogDuringBuild = ValueNotifier<List<String>>([]);
    addTearDown(entriesToLogDuringBuild.dispose);

    final recordedErrors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    late int buildsBefore;
    try {
      FlutterError.onError = (details) {
        recordedErrors.add(details);
        // Mirror lib/main.dart: Flutter errors are written to Protokoll.
        // Cap re-entry so a regression fails cleanly instead of hanging forever.
        if (recordedErrors.length < 20) {
          log.eintrag(Art.fehler, 'Fehler in der Oberfläche: ${details.exceptionAsString()}');
        }
      };

      await tester.pumpWidget(
        buildTestApp(
          log: log,
          entriesToLogDuringBuild: entriesToLogDuringBuild,
        ),
      );
      await tester.pump();

      buildsBefore = log.hinweiseReads;

      // Trigger multiple log entries synchronously during a single build frame.
      entriesToLogDuringBuild.value = [
        'entry one during build',
        'entry two during build',
        'entry three during build',
      ];
      await tester.pump();
    } finally {
      FlutterError.onError = previousOnError;
    }

    // No FlutterError (especially no setState-during-build) and no loop.
    expect(
      recordedErrors.map((e) => e.exceptionAsString()).toList(),
      isEmpty,
    );
    expect(
      log.eintraege.where((e) => e.text.startsWith('Fehler in der Oberfläche')),
      isEmpty,
    );
    // Deferred until after the frame, so Hauptseite has not rebuilt yet in that frame.
    expect(log.hinweiseReads, buildsBefore);

    // One subsequent frame applies all coalesced entries in a single rebuild.
    await tester.pump();
    expect(log.hinweiseReads, buildsBefore + 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(find.text('entry one during build'), findsOneWidget);
    expect(find.text('entry two during build'), findsOneWidget);
    expect(find.text('entry three during build'), findsOneWidget);

    // Tear down widget tree cleanly.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('logging outside build updates Hauptseite immediately', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final log = _CountingProtokoll();
    final entriesToLogDuringBuild = ValueNotifier<List<String>>([]);
    addTearDown(entriesToLogDuringBuild.dispose);

    await tester.pumpWidget(
      buildTestApp(
        log: log,
        entriesToLogDuringBuild: entriesToLogDuringBuild,
      ),
    );
    await tester.pump();

    expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
    final buildsBefore = log.hinweiseReads;

    log.hinweis('immediate notice outside build');
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pump();
    expect(log.hinweiseReads, buildsBefore + 1);
    expect(find.text('immediate notice outside build'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('persistent logging on every build stops looping after one deferred rebuild', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final log = _CountingProtokoll();
    final entriesToLogDuringBuild = ValueNotifier<List<String>>([]);
    addTearDown(entriesToLogDuringBuild.dispose);

    await tester.pumpWidget(
      buildTestApp(
        log: log,
        entriesToLogDuringBuild: entriesToLogDuringBuild,
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Enable persistent logging on every Hauptseite build and trigger one rebuild.
    final buildsBefore = log.hinweiseReads;
    log.logOnEveryBuild = true;
    log.eintrag(Art.info, 'trigger build with persistent error');

    // Frame 1: Hauptseite rebuilds and logs during build -> schedules one deferred rebuild.
    await tester.pump();
    expect(log.hinweiseReads, buildsBefore + 1);
    expect(tester.binding.hasScheduledFrame, isTrue);

    // Frame 2: Deferred rebuild runs and logs again during build -> must NOT schedule Frame 3.
    await tester.pump();
    expect(log.hinweiseReads, buildsBefore + 2);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Subsequent idle log entries still update immediately once the error stops.
    log.logOnEveryBuild = false;
    log.hinweis('later idle notice');
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect(log.hinweiseReads, buildsBefore + 3);
    expect(find.text('later idle notice'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
