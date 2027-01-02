// Responsive main page layout regression tests (#827): in narrow windows
// (~600 px), login and log stack vertically at full width with a visible
// AppBar title and zero RenderFlex overflow; at desktop widths (1280 px),
// the two-column side-by-side layout and full status chips stay intact.

import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/main.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/protokoll_ansicht.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnsavedSettings extends Einstellungen {
  /// The federal state is answered, so no query page opens over the app.
  _UnsavedSettings({super.profile}) {
    schoolSelection = const SchoolSelection('andere', {'andere'});
  }

  @override
  Future<void> speichern() async {}
}

Profil _profile(String id, String name, String mcpName, int port, {Bestaetigungen approvals = Bestaetigungen.mittel}) =>
    Profil(
      kennung: id,
      name: name,
      adresse: 'https://$mcpName.schule.example',
      port: port,
      mcpName: mcpName,
      bestaetigungen: approvals,
    );

Instanz _instance(Einstellungen settings, Protokoll log, Profil profile) {
  final view = log.fuer(profile.name);
  final moodle = MoodleZugang(view);
  final approvals = Freigaben(view, stufe: profile.bestaetigungen);
  return Instanz(moodle, approvals, McpDienst(settings, moodle, view, approvals, 'arbeitsordner', profil: profile));
}

void main() {
  setUp(() {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<Protokoll> pumpMainPage(WidgetTester tester, {required Size size, required List<Profil> profiles}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final settings = _UnsavedSettings(profile: profiles);
    final log = Protokoll();
    final instances = [for (final p in settings.profile) _instance(settings, log, p)];

    await tester.pumpWidget(
      MoocpApp(
        settings,
        log,
        instances.first.moodle,
        instances.first.dienst,
        instances.first.freigaben,
        const Arbeitsordner('arbeitsordner'),
        weitere: instances.sublist(1),
        profilWerkzeuge: const [],
        // Stop startup before external tool checks or dialogs open.
        einrichtungsstand: (_) => Completer<Never>().future,
      ),
    );
    await tester.pump();
    return log;
  }

  final standard = _profile(Profil.standardKennung, 'Moodle', 'moodle', 47811);

  testWidgets(
    'narrow window (600 px) stacks login and log vertically with readable log width and visible AppBar title',
    (tester) async {
      final log = await pumpMainPage(tester, size: const Size(600, 800), profiles: [standard]);
      const entryText = 'Anmeldung bei https://moodle.schule.example vorbereitet';
      log.eintrag(Art.info, entryText);
      await tester.pump();

      expect(tester.takeException(), isNull);

      final titleFinder = find.descendant(of: find.byType(AppBar), matching: find.text('moocp'));
      expect(titleFinder, findsOneWidget);
      final titleRect = tester.getRect(titleFinder);
      expect(titleRect.width, greaterThanOrEqualTo(40));
      expect(titleRect.left, greaterThanOrEqualTo(0));
      expect(titleRect.right, lessThanOrEqualTo(600));

      expect(find.byTooltip('MCP startet nach der Anmeldung'), findsOneWidget);
      expect(find.byTooltip('nicht angemeldet'), findsOneWidget);

      final loginRect = tester.getRect(find.byKey(const Key('hauptseite-anmeldung')));
      final logRect = tester.getRect(find.byType(ProtokollAnsicht));
      expect(loginRect.width, closeTo(600, 1));
      expect(logRect.width, closeTo(600, 1));
      expect(logRect.top, greaterThanOrEqualTo(loginRect.bottom));

      final entryRect = tester.getRect(find.text(entryText));
      expect(
        entryRect.width,
        greaterThan(300),
        reason: 'log entry must have full readable line width instead of 1 char per line',
      );
      expect(entryRect.height, lessThan(60));

      // Login form and log controls remain usable.
      await tester.enterText(find.widgetWithText(TextField, 'Moodle-Adresse'), 'https://neu.schule.example');
      await tester.pump();
      expect(find.text('https://neu.schule.example'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Leeren'));
      await tester.pump();
      expect(find.text(entryText), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'narrow window (600 px) keeps multi-profile AppBar title visible without overflow even with approvals=keine',
    (tester) async {
      final risky = _profile(Profil.standardKennung, 'Moodle', 'moodle', 47811, approvals: Bestaetigungen.keine);
      final second = _profile('k2', 'Moodle Test', 'moodle-test', 47812);

      await pumpMainPage(tester, size: const Size(600, 800), profiles: [risky, second]);

      expect(tester.takeException(), isNull);

      final titleFinder = find.descendant(of: find.byType(AppBar), matching: find.text('moocp — Moodle (moodle)'));
      expect(titleFinder, findsOneWidget);
      final titleRect = tester.getRect(titleFinder);
      expect(titleRect.width, greaterThanOrEqualTo(40));
      expect(titleRect.right, lessThanOrEqualTo(600));

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets('wide window (1280 px) preserves side-by-side two-column layout and full status chips', (tester) async {
    await pumpMainPage(tester, size: const Size(1280, 800), profiles: [standard]);

    expect(tester.takeException(), isNull);

    final loginRect = tester.getRect(find.byKey(const Key('hauptseite-anmeldung')));
    final logRect = tester.getRect(find.byType(ProtokollAnsicht));
    expect(loginRect.width, closeTo(460, 1));
    expect(logRect.left, greaterThanOrEqualTo(loginRect.right));
    expect(logRect.top, closeTo(loginRect.top, 1));
    expect(logRect.width, greaterThan(700));

    expect(find.text('MCP startet nach der Anmeldung'), findsOneWidget);
    expect(find.text('nicht angemeldet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('resizing across the 860 px breakpoint preserves panel state and input focus', (tester) async {
    await pumpMainPage(tester, size: const Size(1280, 800), profiles: [standard]);

    final addressField = find.widgetWithText(TextField, 'Moodle-Adresse');
    await tester.tap(addressField);
    await tester.pump();
    expect(tester.widget<TextField>(addressField).focusNode!.hasFocus, isTrue);

    final logStateBefore = tester.state(find.byType(ProtokollAnsicht));

    // Shrink below 860 px breakpoint (Row -> Column).
    tester.view.physicalSize = const Size(600, 800);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      tester.state(find.byType(ProtokollAnsicht)),
      same(logStateBefore),
      reason: 'ProtokollAnsicht state must be reparented, not recreated',
    );
    expect(
      tester.widget<TextField>(addressField).focusNode!.hasFocus,
      isTrue,
      reason: 'input focus must survive resizing across the breakpoint',
    );

    // Expand back above 860 px breakpoint (Column -> Row).
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.state(find.byType(ProtokollAnsicht)), same(logStateBefore));
    expect(tester.widget<TextField>(addressField).focusNode!.hasFocus, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
