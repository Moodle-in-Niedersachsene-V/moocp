// The settings as a full-screen page with categories (#478): list and details,
// the narrow window, the back arrow, the category kept for the run of the app,
// the embedded „KI-Werkzeuge“ and „Offene Sperren“.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/teacher_memory.dart';
import 'package:path/path.dart' as p;


class _Speicher extends Einstellungen {
  int gespeichert = 0;
  @override
  Future<void> speichern() async => gespeichert++;
}

class _WartenderCodex extends CodexCli {
  _WartenderCodex(super.umgebung);
  final installation = Completer<String?>();
  int aufrufe = 0;
  bool eingerichtet = false;

  @override
  bool get bedienbar => true;
  @override
  Future<String?> eintragen({String name = 'moodle'}) {
    aufrufe++;
    return installation.future;
  }
}

/// „Installieren“ steht im zweiten Schritt von „KI-Werkzeuge“.
Future<void> schritt2(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('einrichtung-weiter')));
  await tester.pumpAndSettle();
}

void main() {
  Future<void> groesse(WidgetTester tester, double breite) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(breite, 900);
    addTearDown(tester.view.reset);
  }

  /// Opens the settings from a button, as the app does, and returns what they
  /// closed with.
  Future<ValueNotifier<EinstellungenErgebnis?>> oeffnen(
    WidgetTester tester, {
    Einstellungen? einstellungen,
    Plugins? plugins,
    ValueNotifier<SettingsCategory?>? zuletzt,
    SettingsCategory? anfang,
    MoodleZugang? moodle,
    Future<Einrichtungsstand> Function()? pruefen,
    bool weitereInstanz = false,
    bool loeschen = false,
    List<Profil> profile = const [],
    ValueListenable<bool>? beschaeftigt,
    bool settle = true,
    Future<String> Function(String)? vorlagen,
    TeacherMemoryStore? memory,
  }) async {
    final ergebnis = ValueNotifier<EinstellungenErgebnis?>(null);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => ergebnis.value = await showDialog<EinstellungenErgebnis>(
            context: context,
            builder: (_) => EinstellungenDialog(
              einstellungen: einstellungen ?? _Speicher(),
              plugins: plugins,
              protokoll: Protokoll(),
              eigene: '0.15.0',
              updateMoeglich: true,
              sitzungLaeuft: false,
              moodle: moodle,
              einrichtungPruefen: pruefen,
              weitereInstanzMoeglich: weitereInstanz,
              profilLoeschenMoeglich: loeschen,
              profile: profile,
              aktuellesProfil: profile.isEmpty ? null : profile.last,
              beschaeftigt: beschaeftigt,
              lastCategory: zuletzt,
              initialCategory: anfang,
              teacherMemory: memory,
              loadPrintTemplate: vorlagen ?? (a) async => File(a).readAsStringSync(),
              loadPrintFonts: () async => const [],
            ),
          ),
          child: const Text('öffnen'),
        ),
      ),
    ));
    await tester.tap(find.text('öffnen'));
    // A running check animates its progress bar, which never settles.
    settle ? await tester.pumpAndSettle() : await tester.pump(const Duration(milliseconds: 500));
    return ergebnis;
  }

  testWidgets('Plugins stehen vor KI-Werkzeugen; die gemerkte Auswahl bleibt', (tester) async {
    await groesse(tester, 1200);
    final zuletzt = ValueNotifier<SettingsCategory?>(SettingsCategory.aiTools);
    await oeffnen(tester,
      plugins: Plugins(_Speicher(), Protokoll(), []),
      zuletzt: zuletzt,
      pruefen: () async => Einrichtungsstand(skills: const [], werkzeuge: const []),
    );
    final plugins = find.byKey(const Key('kategorie-plugins'));
    final ki = find.byKey(const Key('kategorie-aiTools'));
    expect(tester.getTopLeft(plugins).dy, lessThan(tester.getTopLeft(ki).dy));
    expect(zuletzt.value, SettingsCategory.aiTools);
    expect(tester.widget<ListTile>(ki).selected, isTrue);
    await tester.tap(plugins);
    await tester.pumpAndSettle();
    expect(zuletzt.value, SettingsCategory.plugins);
    expect(find.byType(PluginsBereich), findsOneWidget);
  });

  testWidgets('closing with unsaved details about the teacher asks first and never drops them unasked', (tester) async {
    await groesse(tester, 1200);
    final folder = Directory.systemTemp.createTempSync('settings-memory-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = TeacherMemoryStore(File(p.join(folder.path, 'teacher-memory.json')));
    final subjects = find.byKey(const Key('memory-subjects'));
    Future<void> close() async {
      await tester.tap(find.byTooltip('Zurück'));
      await tester.pumpAndSettle();
    }

    var result = await oeffnen(tester, memory: store, anfang: SettingsCategory.teacherMemory);
    await tester.enterText(subjects, 'Mathematik');
    await close();
    await tester.tap(find.text('Weiter bearbeiten'));
    await tester.pumpAndSettle();
    expect(result.value, isNull);
    expect(find.text('Mathematik'), findsOneWidget);

    // Saving fails: the page stays open with the reason and the typed text.
    final tooLong = 'x' * (maxSubjectLength + 1);
    await tester.enterText(subjects, tooLong);
    await close();
    await tester.tap(find.byKey(const Key('memory-close-save')));
    await tester.pumpAndSettle();
    expect(result.value, isNull);
    expect(find.textContaining('zu lang'), findsOneWidget);
    expect(find.text(tooLong), findsOneWidget);

    await tester.enterText(subjects, 'Mathematik');
    await close();
    await tester.tap(find.byKey(const Key('memory-close-save')));
    await tester.pumpAndSettle();
    expect(result.value, EinstellungenErgebnis.fertig);
    expect(store.read().subjects, ['Mathematik']);

    result = await oeffnen(tester, memory: store, anfang: SettingsCategory.teacherMemory);
    await tester.enterText(subjects, 'Sport');
    await close();
    await tester.tap(find.byKey(const Key('memory-close-discard')));
    await tester.pumpAndSettle();
    expect(result.value, EinstellungenErgebnis.fertig);
    expect(store.read().subjects, ['Mathematik']);
  });

  testWidgets('ohne gemerkte Kategorie ist Plugins vorgewählt und das Menü bleibt offen', (tester) async {
    await groesse(tester, 1200);
    final speicher = _Speicher();
    await oeffnen(tester, einstellungen: speicher, plugins: Plugins(speicher, Protokoll(), []));
    expect(tester.widget<ListTile>(find.byKey(const Key('kategorie-plugins'))).selected, isTrue);
    expect(speicher.einstellungenMenueEingeklappt, isNull);
  });

  group('Moodle-Instanzen', () {
    final a = Profil(kennung: Profil.standardKennung, name: 'Moodle', adresse: 'https://moodle.schule.example', port: 47811, mcpName: 'moodle');
    final b = Profil(kennung: 'k2', name: 'Moodle Test', adresse: 'https://test.schule.example', port: 47812, mcpName: 'moodle-test');

    testWidgets('with one instance no profile is named; adding closes the settings', (tester) async {
      await groesse(tester, 1200);
      final ergebnis = await oeffnen(tester, weitereInstanz: true, profile: [a]);
      await tester.tap(find.byKey(const Key('kategorie-instances')));
      await tester.pumpAndSettle();
      expect(find.textContaining('(moodle)'), findsNothing);
      await tester.tap(find.byKey(const Key('add-profile')));
      await tester.pumpAndSettle();
      expect(ergebnis.value, EinstellungenErgebnis.profilHinzufuegen);
    });

    testWidgets('from two on the list names them and marks the chosen one; deleting closes the settings', (tester) async {
      await groesse(tester, 1200);
      final ergebnis = await oeffnen(tester, weitereInstanz: true, loeschen: true, profile: [a, b]);
      await tester.tap(find.byKey(const Key('kategorie-instances')));
      await tester.pumpAndSettle();
      expect(find.text('Moodle (moodle)'), findsOneWidget);
      expect(find.text('https://test.schule.example'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('instanz-k2')), matching: find.text('gewählt')), findsOneWidget);
      await tester.tap(find.byKey(const Key('delete-profile')));
      await tester.pumpAndSettle();
      expect(ergebnis.value, EinstellungenErgebnis.profilLoeschen);
    });

    testWidgets('during a sign-in both buttons are off and say why', (tester) async {
      await groesse(tester, 1200);
      final beschaeftigt = ValueNotifier(true);
      await oeffnen(tester, weitereInstanz: true, loeschen: true, profile: [a, b], beschaeftigt: beschaeftigt);
      await tester.tap(find.byKey(const Key('kategorie-instances')));
      await tester.pumpAndSettle();
      ButtonStyleButton knopf(String key) => tester.widget<ButtonStyleButton>(find.byKey(Key(key)));
      expect(knopf('add-profile').onPressed, isNull);
      expect(knopf('delete-profile').onPressed, isNull);
      expect(find.text('Während einer Anmeldung lässt sich kein Profil hinzufügen oder löschen.'), findsOneWidget);

      beschaeftigt.value = false;
      await tester.pumpAndSettle();
      expect(knopf('add-profile').onPressed, isNotNull);
    });
  });

  group('Offene Sperren', () {
    late Directory ordner;
    late MoodleZugang moodle;
    setUp(() {
      ordner = Directory.systemTemp.createTempSync('einstellungen-sperren-');
      moodle = MoodleZugang(Protokoll(), schreibvorgaengeOrdner: ordner.path);
      final h = '0' * 64;
      Schreibdatensatz(moodle, Formularziel.frage(12, 5001)).beginnen({'a': h}, {'a': h});
    });
    tearDown(() => ordner.deleteSync(recursive: true));

    testWidgets('the list counts open locks; lifting one takes the waiting time and the tick, then the count goes', (tester) async {
      await groesse(tester, 1200);
      await oeffnen(tester, moodle: moodle);
      expect(find.text('1 Objekt gesperrt'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('kategorie-locks')), matching: find.text('1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('kategorie-locks')));
      await tester.pump();
      final vorgang = offeneSperren(moodle).single.vorgang;
      await tester.tap(find.byKey(Key('geprueft-$vorgang')));
      await tester.pump();
      await tester.tap(find.byKey(Key('aufheben-$vorgang')));
      await tester.pump();
      expect(offeneSperren(moodle), hasLength(1), reason: 'not before the waiting time');

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.byKey(Key('aufheben-$vorgang')));
      await tester.pumpAndSettle();
      expect(offeneSperren(moodle), isEmpty);
      expect(find.text('Es gibt keine offene Sperre.'), findsOneWidget);
      expect(find.text('Keine'), findsOneWidget, reason: 'the summary in the list follows');
    });
  });

  group('KI-Werkzeuge', () {
    late Directory heim;
    late EinrichtungsUmgebung env;
    setUp(() {
      heim = Directory.systemTemp.createTempSync('einstellungen-ki-');
      env = EinrichtungsUmgebung(variablen: {'USERPROFILE': heim.path, 'HOME': heim.path});
    });
    tearDown(() => heim.deleteSync(recursive: true));

    Future<Einrichtungsstand> Function() pruefenMit(Einstellungen e) => () => einrichtungPruefen(
          umgebung: env,
          skills: const [],
          selection: null,
          abgewaehlt: e.werkzeugeAbgewaehlt,
          gefunden: [CodexCli(env)],
        );

    testWidgets('installation survives resizing in both directions', (tester) async {
      await groesse(tester, 1200);
      final werkzeug = _WartenderCodex(env);
      var pruefungen = 0;
      Future<Einrichtungsstand> pruefen() async {
        pruefungen++;
        return Einrichtungsstand(skills: const [], werkzeuge: [
          Werkzeugstand(werkzeug: werkzeug, gewaehlt: true,
            verbindungen: [
              Profilverbindung(const Einrichtungsprofil('Moodle', 'moodle'),
                  werkzeug.eingerichtet ? Verbindung.aktuell : Verbindung.fehlt),
            ],
            skills: const [], stand: const {}, entfernen: const {}),
        ]);
      }
      await oeffnen(tester, pruefen: pruefen);
      await schritt2(tester);
      await tester.tap(find.byKey(const Key('einrichtung-installieren')));
      await tester.pump();
      expect(werkzeug.aufrufe, 1);
      await groesse(tester, 600);
      await tester.pump();
      expect(find.byKey(const Key('einrichtung-installieren')), findsOneWidget);
      expect(pruefungen, 1);
      expect(tester.widget<FilledButton>(find.byKey(const Key('einrichtung-installieren'))).onPressed, isNull);
      werkzeug.eingerichtet = true;
      werkzeug.installation.complete(null);
      await tester.pumpAndSettle();
      expect(werkzeug.aufrufe, 1);
      expect(pruefungen, 2);
      expect(find.textContaining('eingetragen'), findsWidgets);
      await groesse(tester, 1200);
      await tester.pumpAndSettle();
      expect(find.textContaining('eingetragen'), findsWidgets);
    });

    testWidgets('without a ticked tool „Installieren“ is off, and closing asks as at the start', (tester) async {
      await groesse(tester, 1200);
      final e = _Speicher()..werkzeugeAbgewaehlt = {'codex'};
      final ergebnis = await tester.runAsync(() => oeffnen(tester, einstellungen: e, pruefen: pruefenMit(e)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      await schritt2(tester);
      final knopf = tester.widget<FilledButton>(find.byKey(const Key('einrichtung-installieren')));
      expect(knopf.onPressed, isNull);
      expect(find.textContaining('Mindestens ein KI-Werkzeug muss eingerichtet bleiben'), findsOneWidget);

      await tester.tap(find.byKey(const Key('einstellungen-zurueck')));
      await tester.pumpAndSettle();
      // The opening ran outside the fake clock (file access); so does its end.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byType(EinstellungenDialog), findsNothing);
      expect(ergebnis!.value, EinstellungenErgebnis.einrichten, reason: 'the caller shows the dialog of the start');
    });

    testWidgets('closing while a check runs waits for it, so a lost last tool is not missed', (tester) async {
      await groesse(tester, 1200);
      final pruefung = Completer<Einrichtungsstand>();
      final ergebnis = await oeffnen(tester, pruefen: () => pruefung.future, settle: false);
      expect(find.text('Prüfe Verbindung und Skills …'), findsOneWidget);

      await tester.tap(find.byKey(const Key('einstellungen-zurueck')));
      await tester.pump();
      expect(find.byType(EinstellungenDialog), findsOneWidget, reason: 'the check has not answered yet');

      pruefung.complete(Einrichtungsstand(werkzeuge: const [], skills: const []));
      await tester.pumpAndSettle();
      expect(find.byType(EinstellungenDialog), findsNothing);
      expect(ergebnis.value, EinstellungenErgebnis.einrichten);
    });
  });

  group('Text scaling', () {
    testWidgets('at 200 % text scale the expanded menu scales for Druckaufbereitung and keeps the detail pane usable', (tester) async {
      double titleMaxWidth() {
        final tile = find.byKey(const Key('kategorie-printPreparation'));
        final title = find.descendant(of: tile, matching: find.text('Druckaufbereitung'));
        return tester.renderObject<RenderBox>(title).constraints.maxWidth;
      }

      await groesse(tester, 1260);
      tester.platformDispatcher.textScaleFactorTestValue = 1.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await oeffnen(tester);
      final widthAt100 = tester.getSize(find.byKey(const Key('kategorie-printPreparation'))).width;
      final titleWidthAt100 = titleMaxWidth();

      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      await tester.pumpAndSettle();
      final widthAt200 = tester.getSize(find.byKey(const Key('kategorie-printPreparation'))).width;
      final titleWidthAt200 = titleMaxWidth();
      final detailWidthAt200 = 1260 - (widthAt200 + 24) - 1;

      expect(widthAt200, greaterThan(widthAt100), reason: 'menu width grows with text scale');
      expect(titleWidthAt200, greaterThanOrEqualTo(titleWidthAt100 * 2),
          reason: 'title gets twice the horizontal space at 200 % so Druckaufbereitung does not break mid-word');
      expect(detailWidthAt200, greaterThanOrEqualTo(600), reason: 'detail pane stays usable at 1260 px');
      expect(tester.takeException(), isNull);

      // Narrow desktop window (just above einstellungenSchmal): menu width is clamped so details stay usable.
      await groesse(tester, 800);
      await tester.pumpAndSettle();
      final clampedMenuWidth = tester.getSize(find.byKey(const Key('kategorie-printPreparation'))).width + 24;
      expect(clampedMenuWidth, lessThanOrEqualTo(800 * 0.45 + 0.1));
      expect(800 - clampedMenuWidth - 1, greaterThanOrEqualTo(400), reason: 'detail pane stays usable at 800 px');
      expect(tester.takeException(), isNull);
    });
  });

}
