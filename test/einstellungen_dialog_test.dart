// The settings as a full-screen page with categories (#478): list and details,
// the narrow window, the back arrow, the category kept for the run of the app,
// the embedded „KI-Werkzeuge“ and „Offene Sperren“.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/print_preparation/state.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';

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
  }) async {
    final ergebnis = ValueNotifier<EinstellungenErgebnis?>(null);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => ergebnis.value = await showDialog<EinstellungenErgebnis>(
            context: context,
            builder: (_) => EinstellungenDialog(
              einstellungen: einstellungen ?? _Speicher(),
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

  testWidgets('a category without what it needs is missing; the first one shown is chosen', (tester) async {
    await groesse(tester, 1200);
    await oeffnen(tester);
    expect(find.byKey(const Key('kategorie-aiTools')), findsNothing);
    expect(find.byKey(const Key('kategorie-plugins')), findsNothing);
    expect(find.byKey(const Key('kategorie-locks')), findsNothing);
    expect(find.byKey(const Key('kategorie-instances')), findsNothing);
    expect(find.byKey(const Key('kategorie-updates')), findsOneWidget);
    expect(find.byKey(const Key('kategorie-about')), findsOneWidget);
    expect(find.text('Jetzt nach Updates suchen'), findsOneWidget, reason: 'details of the first category beside the list');
  });

  testWidgets('a click on a category shows its details beside the list and is kept for the next opening', (tester) async {
    await groesse(tester, 1200);
    final zuletzt = ValueNotifier<SettingsCategory?>(null);
    final ergebnis = await oeffnen(tester, zuletzt: zuletzt);
    await tester.tap(find.byKey(const Key('kategorie-about')));
    await tester.pumpAndSettle();
    expect(find.text('Lizenzen ansehen'), findsOneWidget);
    expect(find.byKey(const Key('kategorie-updates')), findsOneWidget, reason: 'the list stays');
    expect(zuletzt.value, SettingsCategory.about);

    await tester.tap(find.byKey(const Key('einstellungen-zurueck')));
    await tester.pumpAndSettle();
    expect(ergebnis.value, EinstellungenErgebnis.fertig);
    expect(find.byType(EinstellungenDialog), findsNothing);

    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Lizenzen ansehen'), findsOneWidget, reason: 'the settings open where they were left');
  });

  testWidgets('a given category wins over the last one', (tester) async {
    await groesse(tester, 1200);
    await oeffnen(tester, zuletzt: ValueNotifier(SettingsCategory.updates), anfang: SettingsCategory.about);
    expect(find.text('Lizenzen ansehen'), findsOneWidget);
  });

  testWidgets('in a narrow window list and details come one after the other; back goes to the list first', (tester) async {
    await groesse(tester, 500);
    final ergebnis = await oeffnen(tester);
    expect(find.text('Jetzt nach Updates suchen'), findsNothing, reason: 'only the list');
    await tester.tap(find.byKey(const Key('kategorie-updates')));
    await tester.pumpAndSettle();
    expect(find.text('Jetzt nach Updates suchen'), findsOneWidget);
    expect(find.byKey(const Key('kategorie-about')), findsNothing);
    expect(find.widgetWithText(AppBar, 'Updates'), findsOneWidget, reason: 'the title names the category');

    await tester.tap(find.byKey(const Key('einstellungen-zurueck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kategorie-about')), findsOneWidget);
    expect(ergebnis.value, isNull, reason: 'still open');

    await tester.tap(find.byKey(const Key('einstellungen-zurueck')));
    await tester.pumpAndSettle();
    expect(ergebnis.value, EinstellungenErgebnis.fertig);
  });

  testWidgets('Escape closes the settings', (tester) async {
    await groesse(tester, 1200);
    final ergebnis = await oeffnen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(ergebnis.value, EinstellungenErgebnis.fertig);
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
    late Map<String, String> env;
    setUp(() {
      heim = Directory.systemTemp.createTempSync('einstellungen-ki-');
      env = {'USERPROFILE': heim.path, 'HOME': heim.path};
    });
    tearDown(() => heim.deleteSync(recursive: true));

    Future<Einrichtungsstand> Function() pruefenMit(Einstellungen e) => () => einrichtungPruefen(
          umgebung: env,
          skills: const [],
          wahlSkills: const {},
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

    testWidgets('the setup is checked in place, without „Beenden“ and „Weiter“', (tester) async {
      await groesse(tester, 1200);
      final e = _Speicher();
      await tester.runAsync(() => oeffnen(tester, einstellungen: e, pruefen: pruefenMit(e)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('Codex (ChatGPT-App oder CLI)'), findsOneWidget);
      expect(find.text('Beenden'), findsNothing);
      expect(find.text('Nochmal prüfen'), findsOneWidget);
      await schritt2(tester);
      expect(find.text('Weiter'), findsNothing, reason: 'nothing to close here');
      expect(find.text('Zurück'), findsOneWidget);
      final knopf = tester.widget<FilledButton>(find.byKey(const Key('einrichtung-installieren')));
      expect(knopf.onPressed, isNotNull, reason: 'a ticked tool needs the connection');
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

  group('print preparation', () {
    testWidgets('the category is always there, after „Updates“ and before „Moodle-Instanzen“', (tester) async {
      await groesse(tester, 1200);
      await oeffnen(tester, weitereInstanz: true);
      final unten = {
        for (final k in ['updates', 'printPreparation', 'instances', 'about'])
          k: tester.getTopLeft(find.byKey(Key('kategorie-$k'))).dy,
      };
      expect(unten['updates']!, lessThan(unten['printPreparation']!));
      expect(unten['printPreparation']!, lessThan(unten['instances']!));
      expect(
        find.descendant(of: find.byKey(const Key('kategorie-printPreparation')), matching: find.text('Druckaufbereitung')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('kategorie-printPreparation')), matching: find.text('Erst nach der Anmeldung')),
        findsOneWidget,
        reason: 'without a Moodle access nothing is known',
      );
    });

    testWidgets('the given category opens it, without a login and without a button for the check', (tester) async {
      await groesse(tester, 1200);
      await oeffnen(tester, anfang: SettingsCategory.printPreparation);
      expect(find.text('Für die Moodle-Administration'), findsOneWidget);
      expect(find.byKey(const Key('print-recheck')), findsNothing);
      expect(find.textContaining('Erst nach der Anmeldung bekannt'), findsOneWidget);
    });

    testWidgets('what was typed survives a change of category', (tester) async {
      await groesse(tester, 1200);
      await oeffnen(tester, anfang: SettingsCategory.printPreparation);
      await tester.enterText(find.byKey(const Key('print-school-name')), 'Muster-Schule');
      await tester.enterText(find.byKey(const Key('print-font-body')), 'Calibri');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-about')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-school-name')), findsNothing);
      await tester.tap(find.byKey(const Key('kategorie-printPreparation')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('print-school-name'))).controller!.text, 'Muster-Schule');
      expect(tester.widget<TextField>(find.byKey(const Key('print-font-body'))).controller!.text, 'Calibri');
      expect(
        tester.widget<TextField>(find.byKey(const Key('print-font-body-chain'))).controller!.text,
        '"Calibri", "Carlito", sans-serif',
      );
    });

    testWidgets('after a sign-in the list says „Veraltet“ with a badge, and the button checks again', (tester) async {
      await groesse(tester, 1200);
      final vorherHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = vorherHttp);
      final doppel = MoodleDoppel();
      const css = '/theme/styles.php/boost/1700000000_1/all';
      // Real sockets: outside the fake clock of the widget test.
      final moodle = (await tester.runAsync(() async {
        await doppel.starten();
        doppel.loginPageExtra =
            '<link rel="stylesheet" href="${doppel.basis}$css"><script>var x = document.getElementById("ab-print-root");</script>';
        doppel.seiten[css] = (_) => ':root{--ab-logo:url("https://moodle.schule.example/logo.png")}';
        final m = await MoodleZugang.fuerTest(Protokoll(), doppel.basis,
            benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
        await m.checkPrintPreparation();
        return m;
      }))!;
      addTearDown(() async {
        moodle.abmelden(stillschweigend: true);
        await doppel.stoppen();
      });
      expect(moodle.printPreparationState.value!.status, PrintPreparationStatus.outdated);

      await oeffnen(tester, moodle: moodle, anfang: SettingsCategory.printPreparation);
      final kachel = find.byKey(const Key('kategorie-printPreparation'));
      expect(find.descendant(of: kachel, matching: find.text('Veraltet (Version 0)')), findsOneWidget);
      expect(find.descendant(of: kachel, matching: find.byType(Badge)), findsOneWidget);
      expect(find.byKey(const Key('print-recheck')), findsOneWidget);
    });
  });
}
