import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/main.dart'
    show
        FreigabeDialog,
        FreigabeDialoge,
        PluginDialogAnzeige,
        PluginDialogFenster,
        Sperrzeit;
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/datenschutz.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/moodle_schreiben.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/nur_maus.dart';

FreigabeAnfrage _anfrage(String titel) =>
    FreigabeAnfrage(titel: titel, punkte: const [], vergleich: const []);

Widget _fenster(Freigaben freigaben) => MaterialApp(
  home: FreigabeDialoge(
    freigaben: freigaben,
    nachVorn: (_) async {},
    child: const Scaffold(body: Text('Hauptfenster')),
  ),
);

/// Das Fenster der App mit den Dialogen der Plugins.
Widget _pluginFenster(PluginDialoge dialoge) => MaterialApp(
  home: PluginDialogAnzeige(
    dialoge: dialoge,
    nachVorn: () async {},
    child: const Scaffold(body: Text('Hauptfenster')),
  ),
);

PluginDialog _pluginDialog(PluginDialogArt art, Map<String, Object?> json) =>
    PluginDialog.ausJson(art, 'Plugin „Beispiel“', json);

/// Ob der Knopf mit [text] gerade etwas annimmt.
bool _knopfFrei(WidgetTester tester, String text) =>
    tester
        .widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>()))
        .onPressed !=
    null;

void main() {
  for (final ja in [true, false]) {
    testWidgets(
      'fachliche Kandidatenentscheidung bei keine: ${ja ? 'bestätigen' : 'ablehnen'}',
      (tester) async {
        final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
        await tester.pumpWidget(_fenster(freigaben));
        final antwort = freigaben.anfragen(
          FreigabeAnfrage(
            titel: 'Lernlandkarte ändern?',
            punkte: const [
              'Ort p1: ZZ Quelle → ZZ Vertiefung (cmid 72)',
              'Begründung der KI (Vorschlag): Gleicher Lerngegenstand.',
            ],
            vergleich: const [],
            ab: Bestaetigungen.keine,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('ZZ Vertiefung'), findsOneWidget);
        expect(find.textContaining('Gleicher Lerngegenstand'), findsOneWidget);
        await tester.pump(Sperrzeit.dauerVorgabe);
        await tester.tap(find.text(ja ? 'Speichern' : 'Abbrechen'));
        await tester.pumpAndSettle();
        expect(await antwort, ja);
        expect(freigaben.ausgelassen, 0);
      },
    );
  }

  // Ruft ein Plugin ein eingebautes Werkzeug auf (E35), sieht die Lehrkraft
  // im Dialog, dass nicht die KI direkt fragt.
  for (final plugin in [true, false]) {
    testWidgets('der Dialog nennt ${plugin ? 'das Plugin als Aufrufer' : 'keinen Aufrufer, wenn die KI direkt fragt'}',
        (tester) async {
      final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
      await tester.pumpWidget(_fenster(freigaben));
      final antwort = Freigaben.mitAbbruch(
        Completer<void>().future,
        () => freigaben.anfragen(_anfrage('Änderung speichern?')),
        aufrufer: plugin ? 'Plugin „Beispiel“' : null,
      );
      await tester.pumpAndSettle();
      expect(find.text('Änderung speichern?'), findsOneWidget);
      expect(
        find.text('Aufgerufen vom Plugin „Beispiel“, nicht direkt von der KI'),
        plugin ? findsOneWidget : findsNothing,
      );
      expect(find.textContaining('Aufgerufen vom'), plugin ? findsOneWidget : findsNothing);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(await antwort, isFalse);
    });
  }

  testWidgets('Bild außerhalb des erneut geprüften Testumfangs braucht persönliche Freigabe', (tester) async {
    final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    await tester.pumpWidget(_fenster(freigaben));
    final anfrage = FreigabeAnfrage(titel: 'ZZ Bild?', punkte: const [], vergleich: const [],
      ab: Bestaetigungen.keine,
      bilder: [base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=')]);
    final antwort = freigaben.imTest(() => freigaben.anfragen(anfrage), pruefen: () async => false);
    await tester.pumpAndSettle();
    expect(find.text('ZZ Bild?'), findsOneWidget);
    await tester.pump(Sperrzeit.dauerVorgabe);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(await antwort, isFalse);
    expect(freigaben.testfreigaben, 0);
  });

  for (final fall in ['Zustimmung', 'Ablehnung', 'Fristablauf', 'Abbruch']) {
    testWidgets('realer Dialog: $fall beendet die Anfrage korrekt', (
      tester,
    ) async {
      final freigaben = Freigaben(
        Protokoll(),
        frist: const Duration(seconds: 3),
      );
      await tester.pumpWidget(_fenster(freigaben));
      final abbruch = Completer<void>();
      final antwort = Freigaben.mitAbbruch(
        abbruch.future,
        () => freigaben.anfragen(_anfrage('ZZ Änderung?')),
      );
      await tester.pumpAndSettle();
      expect(find.text('ZZ Änderung?'), findsOneWidget);
      switch (fall) {
        case 'Zustimmung':
          await tester.pump(Sperrzeit.dauerVorgabe);
          await tester.tap(find.text('Speichern'));
        case 'Ablehnung':
          await tester.pump(Sperrzeit.dauerVorgabe);
          await tester.tap(find.text('Abbrechen'));
        case 'Fristablauf':
          await tester.pump(const Duration(seconds: 3));
        case 'Abbruch':
          abbruch.complete();
      }
      await tester.pumpAndSettle();
      expect(await antwort, fall == 'Zustimmung');
      expect(find.text('ZZ Änderung?'), findsNothing);
      expect(freigaben.aktuell, isNull);
      expect(freigaben.testfreigaben, 0);
    });
  }

  testWidgets('nur Maus: Tabulator erreicht keinen Knopf, Return, Enter und Leertaste entscheiden nichts', (tester) async {
    final freigaben = Freigaben(Protokoll());
    await tester.pumpWidget(_fenster(freigaben));
    final antwort = freigaben.anfragen(_anfrage('ZZ Änderung?'));
    await tester.pumpAndSettle();
    await tester.pump(Sperrzeit.dauerVorgabe);

    await tabUndTasten(tester, ['Speichern', 'Abbrechen']);
    expect(freigaben.aktuell, isNotNull, reason: 'nichts entschieden');

    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(await antwort, isTrue, reason: 'mit der Maus geht es');
  });

  // Ein zweiter Dialog über einer offenen Freigabe (ein Dialog eines Plugins,
  // die Warnung der Datenschutzprüfung, die Freigabe eines anderen Profils): Ist
  // er zu, liegt die Freigabe wieder oben, und ihre Wartezeit beginnt neu --
  // sonst träfe ein Doppelklick, dessen erster Klick dem oberen Dialog galt,
  // die Freigabe darunter.
  testWidgets('liegt die Freigabe wieder oben, beginnt ihre Wartezeit neu', (tester) async {
    final freigaben = Freigaben(Protokoll());
    await tester.pumpWidget(_fenster(freigaben));
    final antwort = freigaben.anfragen(_anfrage('ZZ Änderung?'));
    await tester.pumpAndSettle();
    await tester.pump(Sperrzeit.dauerVorgabe);
    expect(_knopfFrei(tester, 'Speichern'), isTrue);

    final navigator = Navigator.of(tester.element(find.text('Hauptfenster')), rootNavigator: true);
    final oben = DialogRoute<void>(
      context: tester.element(find.text('Hauptfenster')),
      builder: (context) => AlertDialog(
        title: const Text('Darüber'),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Schließen'))],
      ),
    );
    unawaited(navigator.push(oben));
    await tester.pumpAndSettle();
    await tester.pump(Sperrzeit.dauerVorgabe * 2);
    await tester.tap(find.text('Schließen'));
    await tester.pump();

    expect(_knopfFrei(tester, 'Speichern'), isFalse, reason: 'die Wartezeit beginnt neu');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(freigaben.aktuell, isNotNull, reason: 'ein Klick gleich danach entscheidet nichts');

    await tester.pump(Sperrzeit.dauerVorgabe);
    expect(_knopfFrei(tester, 'Speichern'), isTrue);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(await antwort, isTrue);
  });

  testWidgets(
    'wechselt den Listener bei Profilwechsel auch mit offenem Dialog',
    (tester) async {
      final alt = Freigaben(Protokoll());
      final neu = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(alt));
      unawaited(alt.anfragen(_anfrage('Altes Profil')));
      await tester.pumpAndSettle();
      expect(find.text('Altes Profil'), findsOneWidget);

      await tester.pumpWidget(_fenster(neu));
      await tester.pumpAndSettle();
      expect(find.text('Altes Profil'), findsNothing);
      alt.entscheiden(false);
      unawaited(neu.anfragen(_anfrage('Neues Profil')));
      await tester.pumpAndSettle();

      expect(find.text('Neues Profil'), findsOneWidget);
      neu.entscheiden(false);
    },
  );

  group('Freigabe vor dem Löschen eines Kurses: Liste mit Links, Hervorhebung, Bestätigung', () {
    const knopf = 'Löschen und wiederherstellen';
    const bestaetigung =
        'Ich habe die Liste geprüft. Alle Inhalte des Kurses „ZZ Kurs" werden gelöscht, '
        'auch Abgaben, Beiträge und Bewertungen der Lernenden.';
    final forum = Uri.parse('https://moodle.schule.example/mod/forum/view.php?id=6');
    final seite = Uri.parse('https://moodle.schule.example/mod/page/view.php?id=5');

    FreigabeAnfrage loeschen({List<String> abhaken = const [bestaetigung]}) => FreigabeAnfrage(
      titel: 'Vorhandene Inhalte löschen und wiederherstellen?',
      punkte: const ['Profil: Test', 'Kurs 12 „ZZ Kurs" (bestehender Kurs)'],
      vergleich: const [],
      knopf: knopf,
      abhaken: abhaken,
      links: [
        FreigabeLinkGruppe(
          'Zuerst ansehen (1): kann Daten von Lernenden enthalten oder wird von moocp nicht unterstützt',
          [FreigabeLink('„ZZ Forum" (Forum)', forum, warnung: 'kann Daten von Lernenden enthalten')],
          warnung: true,
        ),
        FreigabeLinkGruppe('Weitere Aktivitäten, die gelöscht werden (1)', [FreigabeLink('„ZZ Seite" (Textseite)', seite)]),
      ],
      ab: Bestaetigungen.keine,
    );

    testWidgets('der Knopf geht erst nach dem Haken; Links öffnen im Browser und ersetzen den Haken nicht', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      final antwort = f.anfragen(loeschen());
      expect(f.aktuell, isNotNull, reason: 'Löschen fragt auch bei „keine"');
      final geoeffnet = <Uri>[];
      for (final skala in [1.0, 1.25]) {
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(skala)),
              child: Scaffold(body: FreigabeDialog(f.aktuell!, f, browser: (u) async => geoeffnet.add(u))),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'kein Überlauf bei ${(skala * 100).round()} %');
      }
      await tester.pump(Sperrzeit.dauerVorgabe);
      bool frei() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, knopf)).onPressed != null;

      // Keine Übergabe: kein orangenes Band, keine nummerierten Schritte.
      expect(find.textContaining('Jetzt sind Sie dran'), findsNothing);
      expect(find.text(bestaetigung), findsOneWidget);
      expect(frei(), isFalse, reason: 'noch nichts bestätigt');

      // Die Warngruppe steht oben, mit Warnzeichen; die übrigen darunter.
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      final warnung = tester.getTopLeft(find.textContaining('Zuerst ansehen')).dy;
      final rest = tester.getTopLeft(find.textContaining('Weitere Aktivitäten')).dy;
      expect(warnung, lessThan(rest));
      expect(find.textContaining('kann Daten von Lernenden enthalten', findRichText: true), findsWidgets);

      // Ein Link öffnet die Aktivität im Browser; das ersetzt die Bestätigung nicht.
      await tester.tap(find.textContaining('„ZZ Forum" (Forum)', findRichText: true));
      await tester.tap(find.textContaining('„ZZ Seite" (Textseite)', findRichText: true));
      expect(geoeffnet, [forum, seite]);
      expect(frei(), isFalse);

      // Haken setzen, zurücknehmen, wieder setzen.
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(frei(), isTrue);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(frei(), isFalse, reason: 'ein zurückgenommener Haken sperrt den Knopf wieder');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(frei(), isTrue);
      f.entscheiden(true);
      expect(await antwort, isTrue);
    });

    testWidgets('im echten Dialog der App: Knopf gesperrt, dann Haken, dann Klick gibt frei', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      await tester.pumpWidget(_fenster(freigaben));
      final antwort = freigaben.anfragen(loeschen());
      await tester.pumpAndSettle();
      expect(find.text('Vorhandene Inhalte löschen und wiederherstellen?'), findsOneWidget);
      await tester.pump(Sperrzeit.dauerVorgabe);
      // Gesperrt: ein Klick tut nichts.
      await tester.tap(find.text(knopf));
      await tester.pumpAndSettle();
      expect(freigaben.aktuell, isNotNull);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text(knopf));
      await tester.pumpAndSettle();
      expect(await antwort, isTrue);
      expect(freigaben.aktuell, isNull);
    });

    testWidgets('Ablehnen geht ohne Haken', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      await tester.pumpWidget(_fenster(freigaben));
      final antwort = freigaben.anfragen(loeschen());
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(await antwort, isFalse);
    });

    testWidgets('mit mehreren Aktivitäten scrollt die Liste für sich; die Bestätigung bleibt sichtbar', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      final antwort = f.anfragen(FreigabeAnfrage(
        titel: 'Vorhandene Inhalte löschen und wiederherstellen?',
        punkte: const ['Profil: Test'],
        vergleich: const [],
        knopf: knopf,
        abhaken: const [bestaetigung],
        links: [
          FreigabeLinkGruppe('Weitere Aktivitäten, die gelöscht werden (80)', [
            for (var i = 1; i <= 80; i++)
              FreigabeLink('„ZZ Seite $i" (Textseite)', Uri.parse('https://moodle.schule.example/mod/page/view.php?id=$i')),
          ]),
        ],
        ab: Bestaetigungen.keine,
      ));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreigabeDialog(f.aktuell!, f))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(bestaetigung), findsOneWidget, reason: 'sichtbar, ohne zu scrollen');
      expect(find.text(knopf), findsOneWidget);
      f.entscheiden(false);
      expect(await antwort, isFalse);
    });

    testWidgets('ohne abhaken ist der Knopf bei Links nach der Sperrzeit frei', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll());
      final antwort = f.anfragen(loeschen(abhaken: const []));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreigabeDialog(f.aktuell!, f))));
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, knopf)).onPressed, isNotNull);
      f.entscheiden(true);
      expect(await antwort, isTrue);
    });
  });

  group('Freigabe mit vielen Haken: Inhalt scrollt über den Knöpfen', () {
    testWidgets('25 Haken, langer Text, kleines Fenster: jeder Haken lässt sich anklicken, kein Knopf liegt darüber', (tester) async {
      tester.view.physicalSize = const Size(700, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      final antwort = f.anfragen(FreigabeAnfrage(
        titel: '25 Fragen endgültig löschen?',
        punkte: [
          'Aus der Fragensammlung cmid 7, jeweils mit allen Versionen:',
          for (var i = 0; i < 25; i++) '„ZZ Frage $i" (shortanswer, questionid ${2000 + i})',
          'Moodle fragt: ${List.filled(40, 'Die folgende Fragen und alle ihre Versionen werden gelöscht.').join(' ')}',
        ],
        vergleich: const [],
        knopf: 'Löschen',
        ab: Bestaetigungen.keine,
        abhaken: [for (var i = 0; i < 25; i++) 'Ich habe geprüft: „ZZ Frage $i" wird mit allen Versionen endgültig gelöscht.'],
      ));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreigabeDialog(f.aktuell!, f))));
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(tester.takeException(), isNull);
      final knoepfe = [find.widgetWithText(FilledButton, 'Löschen'), find.widgetWithText(OutlinedButton, 'Abbrechen')];
      for (final k in knoepfe) {
        expect(k, findsOneWidget);
      }
      final kisten = find.byType(CheckboxListTile);
      expect(kisten, findsNWidgets(25));
      for (var i = 0; i < 25; i++) {
        final kiste = kisten.at(i);
        await tester.ensureVisible(kiste);
        await tester.pump();
        final r = tester.getRect(kiste);
        for (final k in knoepfe) {
          expect(r.overlaps(tester.getRect(k)), isFalse, reason: 'Knopf liegt über Haken $i');
        }
        await tester.tap(find.descendant(of: kiste, matching: find.byType(Checkbox)));
        await tester.pump();
        expect(tester.widget<CheckboxListTile>(kisten.at(i)).value, isTrue, reason: 'Haken $i nicht angekommen');
      }
      expect(tester.widget<FilledButton>(knoepfe[0]).onPressed, isNotNull);
      f.entscheiden(false);
      expect(await antwort, isFalse);
    });
  });

  group('Dialoge eines Plugins', () {
    late PluginDialoge dialoge;
    setUp(() => dialoge = PluginDialoge());

    /// Zeigt [d] im Fenster der App; liefert die Antwort und das Ende des
    /// Aufrufs, zu dem er gehört.
    Future<({Future<Map<String, Object?>?> antwort, Completer<void> ende})> zeigen(
      WidgetTester tester,
      PluginDialog d,
    ) async {
      await tester.pumpWidget(_pluginFenster(dialoge));
      final ende = Completer<void>();
      final antwort = dialoge.zeigen(d, ende: ende.future);
      await tester.pumpAndSettle();
      return (antwort: antwort, ende: ende);
    }

    testWidgets('Auswahl, einfach: das Plugin oben als Absender, das Suchfeld filtert, ein Haken, die Nummer zurück', (tester) async {
      final z = await zeigen(
        tester,
        _pluginDialog(PluginDialogArt.auswahl, {
          'titel': 'Farbe wählen',
          'eintraege': ['Rot', 'Grün', 'Blau', 'Grau'],
        }),
      );

      expect(find.text('Absender: Plugin „Beispiel“'), findsOneWidget);
      expect(find.text('Farbe wählen'), findsOneWidget);
      expect(find.text('Rot'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'gr');
      await tester.pump();
      expect(find.text('Rot'), findsNothing);
      expect(find.text('Blau'), findsNothing);
      expect(find.text('Grün'), findsOneWidget);
      expect(find.text('Grau'), findsOneWidget);

      await tester.tap(find.text('Grün'));
      await tester.tap(find.text('Grau'));
      await tester.pump();
      expect(_knopfFrei(tester, 'Übernehmen'), isFalse, reason: 'Sperrzeit');
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(_knopfFrei(tester, 'Übernehmen'), isTrue);
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();

      expect(await z.antwort, {
        'gewaehlt': [3],
      }, reason: 'einfach: der zweite Haken ersetzt den ersten');
      expect(find.text('Farbe wählen'), findsNothing);
      expect(dialoge.aktuell, isNull);
    });

    testWidgets('Auswahl, mehrfach: mehrere Haken, auch über die Suche hinweg; ohne Haken geht Übernehmen nicht', (tester) async {
      final z = await zeigen(
        tester,
        _pluginDialog(PluginDialogArt.auswahl, {
          'titel': 'Farben wählen',
          'eintraege': ['Rot', 'Grün', 'Blau'],
          'mehrfach': true,
        }),
      );
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(_knopfFrei(tester, 'Übernehmen'), isFalse);

      await tester.tap(find.text('Blau'));
      await tester.enterText(find.byType(TextField), 'rot');
      await tester.pump();
      await tester.tap(find.text('Rot'));
      await tester.pump();
      expect(find.text('Mehrere wählbar, 2 gewählt'), findsOneWidget);
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();

      expect(await z.antwort, {
        'gewaehlt': [0, 2],
      });
    });

    testWidgets('Text des Plugins erscheint roh: kein Markdown, kein HTML, kein Link', (tester) async {
      const roh = 'Siehe **fett** und <b>dick</b>, [Link](https://moodle.schule.example)\nzweite Zeile';
      final z = await zeigen(tester, _pluginDialog(PluginDialogArt.hinweis, {'titel': '# Kein Titel', 'text': roh}));

      expect(find.text(roh), findsOneWidget);
      expect(find.text('# Kein Titel'), findsOneWidget);
      expect(
        find.ancestor(of: find.text(roh), matching: find.byType(InkWell)),
        findsNothing,
        reason: 'nichts im Text ist anklickbar',
      );
      dialoge.beantworten(dialoge.aktuell!, null);
      await tester.pumpAndSettle();
      expect(await z.antwort, isNull);
    });

    testWidgets('Hinweis: nur „OK“, die Antwort ist leer; Return, Leertaste und Tabulator entscheiden nichts', (tester) async {
      final z = await zeigen(tester, _pluginDialog(PluginDialogArt.hinweis, {'titel': 'Fertig', 'text': 'Erledigt.'}));
      expect(find.text('Abbrechen'), findsNothing);
      await tester.pump(Sperrzeit.dauerVorgabe);

      for (final taste in [
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(taste);
        await tester.pumpAndSettle();
      }
      expect(find.text('Fertig'), findsOneWidget);
      expect(dialoge.aktuell?.offen, isTrue);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await z.antwort, <String, Object?>{});
    });

    testWidgets('Eingabe: Text mit Vorgabe; Abbrechen liefert abgebrochen', (tester) async {
      var z = await zeigen(tester, _pluginDialog(PluginDialogArt.eingabe, {'titel': 'Name', 'vorgabe': 'ZZ'}));
      expect(find.text('ZZ'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  ZZ Probe  ');
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
      expect(await z.antwort, {'text': 'ZZ Probe'});

      z = await zeigen(tester, _pluginDialog(PluginDialogArt.eingabe, {'titel': 'Name'}));
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(_knopfFrei(tester, 'Übernehmen'), isFalse, reason: 'leer');
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(await z.antwort, isNull);
    });

    testWidgets('Eingabe eines Links: erst eine Adresse mit http oder https gilt', (tester) async {
      final z = await zeigen(tester, _pluginDialog(PluginDialogArt.eingabe, {'titel': 'Link', 'art': 'link'}));
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.enterText(find.byType(TextField), 'moodle.schule.example');
      await tester.pump();
      expect(_knopfFrei(tester, 'Übernehmen'), isFalse);
      expect(find.text('Ein Link beginnt mit https:// oder http://.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'https://moodle.schule.example/course/view.php?id=12');
      await tester.pump();
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
      expect(await z.antwort, {'text': 'https://moodle.schule.example/course/view.php?id=12'});
    });

    group('Wahl eines Ordners oder einer Datei', () {
      late Directory start;
      setUp(() {
        start = Directory.systemTemp.createTempSync('moocp_pfadwahl_');
        Directory(p.join(start.path, 'Unterordner')).createSync();
        File(p.join(start.path, 'a.txt')).writeAsStringSync('a');
      });
      tearDown(() => start.deleteSync(recursive: true));

      testWidgets('Ordner: beginnt im Startordner, ein Klick öffnet den Unterordner, Übernehmen nennt ihn', (tester) async {
        final z = await zeigen(
          tester,
          _pluginDialog(PluginDialogArt.pfad, {'titel': 'Ordner wählen', 'art': 'ordner', 'start': start.path}),
        );
        expect(find.text('Unterordner'), findsOneWidget);
        expect(find.text('a.txt'), findsNothing, reason: 'bei der Ordnerwahl keine Dateien');

        await tester.tap(find.text('Unterordner'));
        await tester.pump(Sperrzeit.dauerVorgabe);
        await tester.tap(find.text('Übernehmen'));
        await tester.pumpAndSettle();

        expect(await z.antwort, {'pfad': p.join(start.path, 'Unterordner')});
      });

      testWidgets('Datei: ein Klick wählt sie; ein Pfad, den es nicht gibt, gilt nicht', (tester) async {
        final z = await zeigen(
          tester,
          _pluginDialog(PluginDialogArt.pfad, {'titel': 'Datei wählen', 'art': 'datei', 'start': start.path}),
        );
        await tester.pump(Sperrzeit.dauerVorgabe);
        expect(_knopfFrei(tester, 'Übernehmen'), isFalse);
        await tester.enterText(find.byType(TextField), p.join(start.path, 'fehlt.txt'));
        await tester.pump();
        expect(_knopfFrei(tester, 'Übernehmen'), isFalse);
        expect(find.text('Diese Datei gibt es nicht.'), findsOneWidget);

        await tester.tap(find.text('a.txt'));
        await tester.pump();
        await tester.tap(find.text('Übernehmen'));
        await tester.pumpAndSettle();

        expect(await z.antwort, {'pfad': p.join(start.path, 'a.txt')});
      });

      testWidgets('ohne Startordner im Benutzerordner', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PluginDialogFenster(
                _pluginDialog(PluginDialogArt.pfad, {'titel': 'Ordner wählen', 'art': 'ordner'}),
                umgebung: {'USERPROFILE': start.path, 'HOME': start.path},
              ),
            ),
          ),
        );
        expect(find.text('Unterordner'), findsOneWidget);
        expect(find.widgetWithText(TextField, p.normalize(start.path)), findsOneWidget);
      });
    });

    testWidgets('endet der Aufruf oder läuft die Frist ab, schließt sich der Dialog: abgebrochen', (tester) async {
      var z = await zeigen(tester, _pluginDialog(PluginDialogArt.hinweis, {'titel': 'Eins'}));
      z.ende.complete();
      await tester.pumpAndSettle();
      expect(find.text('Eins'), findsNothing);
      expect(await z.antwort, isNull);

      dialoge = PluginDialoge(frist: const Duration(seconds: 3));
      z = await zeigen(tester, _pluginDialog(PluginDialogArt.hinweis, {'titel': 'Zwei'}));
      expect(find.text('Zwei'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Zwei'), findsNothing);
      expect(await z.antwort, isNull);
    });

    testWidgets('zwei Dialoge verschiedener Aufrufe: der zweite kommt nach dem ersten', (tester) async {
      final eins = await zeigen(tester, _pluginDialog(PluginDialogArt.hinweis, {'titel': 'Eins'}));
      final zwei = dialoge.zeigen(
        _pluginDialog(PluginDialogArt.hinweis, {'titel': 'Zwei'}),
        ende: Completer<void>().future,
      );
      await tester.pumpAndSettle();
      expect(find.text('Eins'), findsOneWidget);
      expect(find.text('Zwei'), findsNothing);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await eins.antwort, <String, Object?>{});
      expect(find.text('Zwei'), findsOneWidget);
      dialoge.beantworten(dialoge.aktuell!, null);
      await tester.pumpAndSettle();
      expect(await zwei, isNull);
    });
  });

  group('Freigabe eines Plugins im Dialog', () {
    late Freigaben freigaben;
    late McpDienst dienst;
    setUp(() {
      final protokoll = Protokoll();
      freigaben = Freigaben(protokoll);
      dienst = McpDienst(
        Einstellungen(),
        MoodleZugang(protokoll),
        protokoll,
        freigaben,
        '',
        profil: Profil.migriert(''),
      );
    });

    Future<PluginFreigabeAusgang> bitten() => dienst.pluginFreigabe(
      titel: 'Beispiel freigeben?',
      zusammenfassung: 'Das Beispiel ändert **nichts**.\n<i>Probe</i>',
      ab: Bestaetigungen.mittel,
      abbruch: Completer<void>().future,
      aufrufer: 'Plugin „Beispiel“',
    );

    testWidgets('die Zusammenfassung erscheint roh und als vom Plugin, ungeprüft; nur Maus, erst nach der Wartezeit', (tester) async {
      await tester.pumpWidget(_fenster(freigaben));
      final ausgang = bitten();
      await tester.pumpAndSettle();

      expect(find.text('Beispiel freigeben?'), findsOneWidget);
      expect(find.text('Aufgerufen vom Plugin „Beispiel“, nicht direkt von der KI'), findsOneWidget);
      expect(
        find.text('Titel und Beschreibung stammen vom Plugin „Beispiel“; moocp hat sie nicht geprüft:'),
        findsOneWidget,
      );
      expect(find.text('Das Beispiel ändert **nichts**.\n<i>Probe</i>'), findsOneWidget);
      expect(find.text('Ohne Entscheidung innerhalb von 30 Minuten wird nichts freigegeben.'), findsOneWidget);

      await tester.tap(find.text('Freigeben'));
      await tester.pumpAndSettle();
      expect(freigaben.aktuell, isNotNull, reason: 'vor der Wartezeit nimmt der Knopf nichts an');
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tabUndTasten(tester, ['Freigeben', 'Ablehnen']);
      expect(freigaben.aktuell, isNotNull, reason: 'Tabulator, Return und Leertaste entscheiden nichts');

      await tester.tap(find.text('Freigeben'));
      await tester.pumpAndSettle();
      expect(await ausgang, PluginFreigabeAusgang.freigegeben);
    });

    testWidgets('Schreiben über eine Zusatzadresse: Adresse ohne Werte, Feldnamen, Grund und der Kasten des Plugins', (tester) async {
      freigaben.stufe = Bestaetigungen.keine;
      await tester.pumpWidget(_fenster(freigaben));
      final uri = Uri.parse('https://moodle.schule.example/mod/beispiel/speichern.php?id=7&seite=2');
      final punkte = zusatzFreigabePunkte(
        uri,
        [const MapEntry('notiz', 'Erika'), const MapEntry('farbe', 'rot')],
        Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert die Notiz.'),
      );
      final ausgang = dienst.pluginFreigabe(
        titel: 'Notiz speichern?',
        zusammenfassung: 'Speichert die Notiz.',
        ab: Bestaetigungen.keine,
        abbruch: Completer<void>().future,
        aufrufer: 'Plugin „Beispiel“',
        punkte: punkte,
        protokolltitel: 'Schreiben über eine Zusatzadresse eines Plugins',
      );
      await tester.pumpAndSettle();

      expect(find.text('Notiz speichern?'), findsOneWidget);
      expect(find.text('Aufgerufen vom Plugin „Beispiel“, nicht direkt von der KI'), findsOneWidget);
      expect(
        find.text('Titel und Beschreibung stammen vom Plugin „Beispiel“; moocp hat sie nicht geprüft:'),
        findsOneWidget,
      );
      expect(find.text('Speichert die Notiz.'), findsOneWidget);
      expect(
        find.text('•  Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/speichern.php?id=…&seite=…'),
        findsOneWidget,
      );
      expect(find.text('•  Formularfelder (nur die Namen): notiz, farbe'), findsOneWidget);
      expect(find.textContaining('Grund dieser Zusatzadresse aus der Beschreibungsdatei'), findsOneWidget);
      expect(find.textContaining('Erika'), findsNothing);
      expect(find.textContaining('rot'), findsNothing);

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Freigeben'));
      await tester.pumpAndSettle();
      expect(await ausgang, PluginFreigabeAusgang.freigegeben);
    });

    /// Scrolls the dialog (large text does not leave room for everything) so
    /// that the list of operations starts at the top of the visible content.
    Future<void> showList(WidgetTester tester) async {
      await Scrollable.ensureVisible(tester.element(find.byType(ListView)), alignment: 0);
      await tester.pumpAndSettle();
    }

    /// Asks for a collective approval of [operations] with [punkte] at text
    /// scale [scale]; [check] runs while the dialog is open. With [scrolls]
    /// the list does not fit: "Freigeben" must stay locked until the list has
    /// been scrolled to its end, then the dialog is answered "Freigeben".
    /// Without, the button is active as soon as the waiting time is over.
    Future<void> collective(
      WidgetTester tester, {
      required List<ApprovalOperation> operations,
      required List<String> punkte,
      required double scale,
      required Future<void> Function() check,
      bool scrolls = true,
    }) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      freigaben.stufe = Bestaetigungen.keine;
      await tester.pumpWidget(
        MaterialApp(
          // Above the navigator, so the dialog route is scaled as well.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: FreigabeDialoge(
            freigaben: freigaben,
            nachVorn: (_) async {},
            child: const Scaffold(body: Text('Hauptfenster')),
          ),
        ),
      );
      final ausgang = dienst.pluginFreigabe(
        titel: 'Notizen speichern?',
        zusammenfassung: 'Speichert die Notizen.',
        ab: Bestaetigungen.keine,
        abbruch: Completer<void>().future,
        aufrufer: 'Plugin „Beispiel“',
        punkte: punkte,
        operations: operations,
        protokolltitel: 'Schreiben über Zusatzadressen eines Plugins',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'no overflow at ${(scale * 100).round()} %');
      await check();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await showList(tester);
      final reason = find.textContaining('erst nach dem Ende der Liste');
      // "Ablehnen" and "Abbrechen" are never locked by the list.
      expect(_knopfFrei(tester, 'Ablehnen'), isTrue);
      if (scrolls) {
        expect(_knopfFrei(tester, 'Freigeben'), isFalse, reason: 'locked until the end of the list');
        expect(reason, findsOneWidget);
        for (var i = 0; i < 60 && !_knopfFrei(tester, 'Freigeben'); i++) {
          await tester.fling(find.byType(ListView), const Offset(0, -2000), 8000);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pump();
      expect(_knopfFrei(tester, 'Freigeben'), isTrue);
      expect(reason, findsNothing);
      await tester.tap(find.text('Freigeben'));
      await tester.pumpAndSettle();
      expect(await ausgang, PluginFreigabeAusgang.freigegeben);
    }

    const facts = [
      'Diese Freigabe gilt für 60 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.',
      'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/speichern.php?id=…',
      'Formularfelder (nur die Namen): notiz, farbe',
      'moocp prüft die Formularwerte nur auf Code ohne Abschottung, sonst nicht, und liest nicht zurück; das tut das Plugin.',
    ];
    const address = 'POST /mod/beispiel/speichern.php?id=…';

    for (final scale in [1.0, 1.25, 2.0]) {
      testWidgets(
        'collective approval: summary line, numbered list with moocp rows and plugin line, deviating rows named, at ${(scale * 100).round()} %',
        (tester) async {
          await collective(
            tester,
            operations: [
              for (var i = 1; i <= 60; i++)
                // 3 of 61 differ: another address (40), another field set (41), no fields (61).
                (
                  address: i == 40 ? 'POST /mod/beispiel/loeschen.php?id=…' : address,
                  fields: i == 41 ? ['notiz', 'delete'] : ['notiz', 'farbe'],
                  line: 'Notiz $i speichern',
                ),
              (address: address, fields: <String>[], line: 'Ohne Felder'),
            ],
            punkte: facts,
            scale: scale,
            check: () async {
              expect(find.text('Notizen speichern?'), findsOneWidget);
              expect(find.text('Speichert die Notizen.'), findsOneWidget);
              // Visible at the top without scrolling, worked out by moocp.
              final summary = find.text(
                'moocp: 61 Vorgänge an 2 verschiedenen Adressen, mit 3 verschiedenen Feldsätzen; 3 weichen vom häufigsten ab',
              );
              expect(summary, findsOneWidget);
              expect(tester.getTopLeft(summary).dy, lessThan(tester.getTopLeft(find.text('Speichert die Notizen.')).dy));
              expect(
                find.textContaining('Zeilen: Plugin „Beispiel“, ungeprüft'),
                findsOneWidget,
              );
              expect(find.textContaining('Adresse und Felder: von moocp ermittelt'), findsOneWidget);
              // The number has its own column; moocp rows and the plugin line are labelled in words.
              expect(find.text('1.'), findsOneWidget);
              expect(find.text('moocp: $address'), findsWidgets);
              expect(find.text('moocp: Felder: notiz, farbe'), findsWidgets);
              expect(find.text('Plugin: Notiz 1 speichern'), findsOneWidget);
              expect(find.text('Plugin: Notiz 60 speichern'), findsNothing, reason: 'the list scrolls');
              expect(find.bySemanticsLabel('Liste der 61 Vorgänge'), findsOneWidget);
              expect(find.text('•  Formularfelder (nur die Namen): notiz, farbe'), findsOneWidget);
              expect(find.text('weicht ab (Felder)'), findsNothing, reason: 'row 41 is not built yet');
              // Both boxes show a scrollbar that stays visible.
              final bars = tester.widgetList<Scrollbar>(find.byType(Scrollbar)).toList();
              expect(bars.where((b) => b.thumbVisibility == true), hasLength(greaterThanOrEqualTo(2)));
              await showList(tester);
              // Scroll to the deviating rows: named in words, with their own address and fields.
              await tester.dragUntilVisible(find.text('Plugin: Notiz 41 speichern'), find.byType(ListView), const Offset(0, -200));
              expect(find.text('weicht ab (Felder)'), findsWidgets);
              expect(find.text('moocp: Felder: notiz, delete'), findsOneWidget);
              await tester.dragUntilVisible(find.text('Plugin: Notiz 40 speichern'), find.byType(ListView), const Offset(0, 200));
              expect(find.text('weicht ab (Adresse)'), findsOneWidget);
              expect(find.text('moocp: POST /mod/beispiel/loeschen.php?id=…'), findsOneWidget);
              expect(find.bySemanticsLabel('Vorgang 40 weicht vom häufigsten ab: Adresse'), findsOneWidget);
              // Back to the top: the end of the list was not reached yet.
              await tester.fling(find.byType(ListView), const Offset(0, 100000), 100000);
              await tester.pumpAndSettle();
            },
          );
        },
      );
    }

    testWidgets('collective approval: 200 lines of 200 characters and many addresses at 200 % do not overflow', (tester) async {
      await collective(
        tester,
        operations: [
          for (var i = 1; i <= 200; i++)
            (
              address: 'POST /mod/beispiel/seite$i.php?id=…&seite=…',
              fields: [for (var j = 0; j < 5; j++) 'feld_mit_langem_namen_${i}_$j'],
              line: ('Zeile $i ' * 40).substring(0, 200),
            ),
        ],
        punkte: [
          'Diese Freigabe gilt für 200 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.',
          for (var i = 1; i <= 200; i++) 'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/seite$i.php?id=…&seite=…',
          'Formularfelder (nur die Namen): ${[for (var i = 0; i < 100; i++) 'feld_mit_langem_namen_$i'].join(', ')}',
          facts.last,
        ],
        scale: 2.0,
        check: () async {
          expect(find.text('1.'), findsOneWidget);
          expect(find.bySemanticsLabel('Liste der 200 Vorgänge'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.0, 1.25, 2.0]) {
      testWidgets(
        'collective approval: rows with 100 long field names each show the real names and do not overflow, at ${(scale * 100).round()} %',
        (tester) async {
          List<String> names(int i) => [for (var j = 0; j < 100; j++) 'feld${12 + i}_${j}_wert_mit_langem_namen'];
          await collective(
            tester,
            operations: [
              for (var i = 1; i <= 20; i++) (address: address, fields: names(i), line: 'Eintrag $i speichern'),
            ],
            punkte: [
              'Diese Freigabe gilt für 20 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.',
              'Formularfelder (nur die Namen): feld#_#_wert_mit_langem_namen',
              'In den Feldnamen oben # steht für eine Zahl.',
              facts.last,
            ],
            scale: scale,
            check: () async {
              expect(find.text('moocp: 20 Vorgänge an 1 Adresse, mit 1 Feldsatz (Nummern in Feldnamen nicht mitgezählt); keiner weicht vom häufigsten ab'), findsOneWidget);
              expect(find.text('moocp: Felder: ${names(1).join(', ')}'), findsOneWidget);
              expect(find.text('•  In den Feldnamen oben # steht für eine Zahl.'), findsOneWidget);
              expect(find.textContaining('weicht ab'), findsNothing);
              expect(tester.takeException(), isNull);
            },
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('collective approval with exactly one operation: singular wording, button active without scrolling', (tester) async {
      await collective(
        tester,
        scrolls: false,
        operations: [(address: address, fields: ['notiz'], line: 'Notiz speichern')],
        punkte: const [
          'Diese Freigabe gilt für 1 Schreibvorgang; er steht mit Adresse und Feldern fest.',
          'Formularfelder (nur die Namen): notiz',
        ],
        scale: 1.0,
        check: () async {
          expect(find.text('moocp: 1 Vorgang an 1 Adresse, mit 1 Feldsatz'), findsOneWidget);
          expect(
            find.textContaining('Zeile: Plugin „Beispiel“, ungeprüft'),
            findsOneWidget,
          );
          expect(find.textContaining('Zeilen: Plugin'), findsNothing);
          expect(find.bySemanticsLabel('Liste mit 1 Vorgang'), findsOneWidget);
          expect(find.text('1.'), findsOneWidget);
          expect(find.text('Plugin: Notiz speichern'), findsOneWidget);
          expect(find.text('weicht ab (Felder)'), findsNothing);
          expect(find.text('•  Diese Freigabe gilt für 1 Schreibvorgang; er steht mit Adresse und Feldern fest.'), findsOneWidget);
        },
      );
    });

    for (final scale in [1.0, 1.25, 2.0]) {
      testWidgets('collective approval: a short uniform list needs no scrolling, at ${(scale * 100).round()} %', (tester) async {
        await collective(
          tester,
          scrolls: scale >= 2.0,
          operations: [
            for (var i = 1; i <= 2; i++) (address: address, fields: ['notiz'], line: 'Notiz $i speichern'),
          ],
          punkte: const ['Diese Freigabe gilt für 2 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.'],
          scale: scale,
          check: () async {
            expect(find.text('moocp: 2 Vorgänge an 1 Adresse, mit 1 Feldsatz; keiner weicht vom häufigsten ab'), findsOneWidget);
          },
        );
      });
    }

    testWidgets('collective approval: a locked "Freigeben" can still be declined', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      freigaben.stufe = Bestaetigungen.keine;
      await tester.pumpWidget(_fenster(freigaben));
      final ausgang = dienst.pluginFreigabe(
        titel: 'Notizen speichern?',
        zusammenfassung: 'Speichert die Notizen.',
        ab: Bestaetigungen.keine,
        abbruch: Completer<void>().future,
        aufrufer: 'Plugin „Beispiel“',
        punkte: facts,
        operations: [for (var i = 1; i <= 60; i++) (address: address, fields: ['notiz'], line: 'Notiz $i speichern')],
        protokolltitel: 'Schreiben über Zusatzadressen eines Plugins',
      );
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(_knopfFrei(tester, 'Freigeben'), isFalse);
      expect(_knopfFrei(tester, 'Ablehnen'), isTrue);
      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();
      expect(await ausgang, PluginFreigabeAusgang.abgelehnt);
    });

    testWidgets('Ablehnen', (tester) async {
      await tester.pumpWidget(_fenster(freigaben));
      final ausgang = bitten();
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();
      expect(await ausgang, PluginFreigabeAusgang.abgelehnt);
    });
  });

  group('Datenschutzwarnung', () {
    const pfad = r'C:\Temp\moocp_plugin_downloads';

    Datenschutzwarnung warnung(String text, {bool mitPfad = false}) {
      final p = Datenschutzpruefung()
        ..namenHinzufuegen('beispiel', ['Erika Mustermann'], herkunft: const Herkunft.teilnehmende(12))
        ..pfadSperren(pfad);
      return Datenschutzwarnung(plugin: 'Beispiel', werkzeug: 'beispiel_echo', funde: p.pruefen('beispiel', [text]));
    }

    FreigabeAnfrage anfrage(Datenschutzwarnung w) => FreigabeAnfrage(
      titel: 'Datenschutzwarnung',
      punkte: const [],
      vergleich: const [],
      knopf: 'Kein Name – trotzdem an die KI geben',
      ablehnen: 'Sperren',
      ohneEntscheidung: 'wird die Antwort gesperrt',
      ab: Bestaetigungen.keine,
      datenschutz: w,
      protokolltitel: 'Datenschutzwarnung',
    );

    testWidgets('Namen: Titel, Text, Quelle und das Wort rot und fett in 80 Zeichen Umgebung', (tester) async {
      final f = Freigaben(Protokoll());
      final lang = '${'vorher ' * 20}Erika${' nachher' * 20}';
      await tester.pumpWidget(_fenster(f));
      unawaited(f.anfragen(anfrage(warnung(lang))));
      await tester.pumpAndSettle();

      expect(find.text('Achtung: Möglicherweise personenbezogene Daten'), findsOneWidget);
      expect(find.textContaining('Namen von Personen sein könnten'), findsOneWidget);
      expect(find.textContaining('Plugin „Beispiel“, Werkzeug beispiel_echo'), findsOneWidget);
      expect(find.text('Quelle: Teilnehmende des Kurses 12'), findsOneWidget);
      // Das Wort als eigener Textabschnitt, rot und fett.
      final rich = tester.widgetList<SelectableText>(find.byType(SelectableText)).single.textSpan!;
      final spans = rich.children!.cast<TextSpan>();
      expect(spans[1].text, 'Erika');
      expect(spans[1].style?.fontWeight, FontWeight.bold);
      expect(spans[1].style?.color, const Color(0xFFB71C1C));
      // 80 Zeichen davor und danach, gekürzt mit „…“, nicht der ganze Text.
      expect(spans[0].text, startsWith('…'));
      expect(spans[0].text!.length, 81);
      expect(spans[2].text, endsWith('…'));
      expect(spans[2].text!.length, 81);
      expect(find.text('Plugin „Beispiel“, Werkzeug beispiel_echo – 1 Treffer'), findsOneWidget);
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });

    testWidgets('Pfad: eigener Titel und Text; Name und Pfad zusammen: beide Texte in einem Fenster', (tester) async {
      final f = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(f));
      unawaited(f.anfragen(anfrage(warnung('Datei in $pfad\\x.pdf'))));
      await tester.pumpAndSettle();

      expect(find.text('Achtung: Möglicherweise Speicherort personenbezogener Daten'), findsOneWidget);
      expect(find.textContaining('nennt einen Ordner, in dem Daten von Personen liegen können'), findsOneWidget);
      expect(find.textContaining('an moocp vorbei'), findsOneWidget);
      expect(find.textContaining('Namen von Personen sein könnten'), findsNothing);
      expect(find.text('Quelle: Pfad: Ordner für Downloads von Plugins'), findsOneWidget);

      unawaited(f.anfragen(anfrage(warnung('Erika und $pfad'))));
      f.entscheiden(false);
      await tester.pumpAndSettle();

      expect(find.text('Achtung: Möglicherweise personenbezogene Daten'), findsOneWidget);
      expect(find.textContaining('Namen von Personen sein könnten'), findsOneWidget);
      expect(find.textContaining('nennt einen Ordner'), findsOneWidget);
      expect(find.byKey(const ValueKey('datenschutz-fund-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('datenschutz-fund-1')), findsOneWidget);
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });

    testWidgets('Knöpfe: Sperren ruhig, „trotzdem“ rot mit Warnzeichen, abgesetzt; nach der Wartezeit', (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(f));
      unawaited(f.anfragen(anfrage(warnung('Erika'))));
      await tester.pumpAndSettle();

      final sperren = find.byKey(const ValueKey('datenschutz-sperren'));
      final senden = find.byKey(const ValueKey('datenschutz-senden'));
      expect(find.descendant(of: sperren, matching: find.text('Sperren')), findsOneWidget);
      expect(find.descendant(of: senden, matching: find.text('Kein Name – trotzdem an die KI geben')), findsOneWidget);
      expect(find.descendant(of: senden, matching: find.byIcon(Icons.warning_amber_rounded)), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(sperren).onPressed, isNull, reason: 'Wartezeit');
      expect(tester.widget<ButtonStyleButton>(senden).onPressed, isNull, reason: 'Wartezeit');
      final rot = tester.widget<ButtonStyleButton>(senden).style!.backgroundColor!.resolve({});
      expect(rot, const Color(0xFFB71C1C));
      expect(tester.widget<ButtonStyleButton>(sperren).style?.backgroundColor, isNull, reason: 'Standardfarbe');
      expect(tester.getTopLeft(senden).dx - tester.getTopRight(sperren).dx, greaterThan(100), reason: 'abgesetzt');

      await tester.pump(Sperrzeit.dauerVorgabe);
      expect(tester.widget<ButtonStyleButton>(sperren).onPressed, isNotNull);
      expect(tester.widget<ButtonStyleButton>(senden).onPressed, isNotNull);
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });

    testWidgets('„Sperren“ lehnt ab, „trotzdem“ gibt frei', (tester) async {
      for (final (taste, erwartet) in [('datenschutz-sperren', false), ('datenschutz-senden', true)]) {
        final f = Freigaben(Protokoll());
        await tester.pumpWidget(_fenster(f));
        final antwort = f.anfragen(anfrage(warnung('Erika')));
        await tester.pumpAndSettle();
        await tester.pump(Sperrzeit.dauerVorgabe);
        await tester.tap(find.byKey(ValueKey(taste)));
        await tester.pumpAndSettle();
        expect(await antwort, erwartet, reason: taste);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('nur mit der Maus: Tabulator, Return, Enter und Leertaste entscheiden nichts', (tester) async {
      final f = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(f));
      final antwort = f.anfragen(anfrage(warnung('Erika')));
      var fertig = false;
      unawaited(antwort.then((_) => fertig = true));
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);

      await tabUndTasten(tester, ['Sperren', 'Kein Name – trotzdem an die KI geben']);

      expect(fertig, isFalse);
      expect(find.byType(AlertDialog), findsOneWidget);
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });

    testWidgets('mehr als 20 Treffer: alle werden einzeln gezeigt, scrollbar', (tester) async {
      final f = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(f));
      unawaited(f.anfragen(anfrage(warnung(List.filled(25, 'Erika').join(' ')))));
      await tester.pumpAndSettle();

      final liste = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const ValueKey('datenschutz-fund-24')), 200, scrollable: liste);
      expect(find.byKey(const ValueKey('datenschutz-fund-24')), findsOneWidget);
      expect(find.textContaining('weitere Treffer'), findsNothing);
      expect(find.text('Plugin „Beispiel“, Werkzeug beispiel_echo – 25 Treffer'), findsOneWidget);
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });

    testWidgets('ohne Entscheidung bis zur Frist schließt sich das Fenster: nicht freigegeben', (tester) async {
      final f = Freigaben(Protokoll(), frist: const Duration(milliseconds: 200));
      await tester.pumpWidget(_fenster(f));
      final antwort = f.anfragen(anfrage(warnung('Erika')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(await antwort, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('fragt auch auf der Stufe „keine“; eine zweite Warnung wartet hinter der ersten', (tester) async {
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      await tester.pumpWidget(_fenster(f));
      unawaited(f.anfragen(anfrage(warnung('Erika'))));
      unawaited(f.anfragen(anfrage(warnung('Mustermann'))));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('1 weitere Anfrage wartet.'), findsOneWidget);
      expect(f.ausgelassen, 0);
      f.entscheiden(false);
      await tester.pumpAndSettle();
      f.entscheiden(false);
      await tester.pumpAndSettle();
    });
  });
}
