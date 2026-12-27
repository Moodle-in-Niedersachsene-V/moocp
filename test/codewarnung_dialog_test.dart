// Das Fenster der Codewarnung (E43): Befunde und Begründung stehen da, die
// Knöpfe nehmen erst nach der Wartezeit etwas an, und nur die Maus entscheidet.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/freigabe_warteschlange.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/protokoll.dart';


Widget _fenster(Freigaben freigaben) => MaterialApp(
  home: FreigabeDialoge(
    freigaben: freigaben,
    nachVorn: (_) async {},
    child: const Scaffold(body: Text('Hauptfenster')),
  ),
);

FreigabeAnfrage _anfrage({bool sicherung = false}) => FreigabeAnfrage(
  titel: 'Achtung: Code, den moocp sonst sperrt',
  punkte: const [],
  vergleich: const [],
  knopf: 'Trotzdem ausführen',
  ablehnen: 'Abbrechen',
  ohneEntscheidung: 'wird nichts geschrieben',
  ab: Bestaetigungen.keine,
  codewarnung: Codewarnung(
    werkzeug: 'aendern',
    sicherung: sicherung,
    begruendung: 'Das Element braucht Vollbild für den Schaltungseditor.',
    befunde: const [
      CodeBefund(CodeRegel.codeImText, 'page.html: <script>alert(1)</script>'),
      CodeBefund(CodeRegel.rahmen, 'editor.html: <iframe allowfullscreen>', eigeneRisiken: ['Vollbild ohne Rückfrage.']),
    ],
  ),
);

void main() {
  testWidgets('Titel, Befunde mit Risiko, Begründung, Hinweis und Frist stehen da', (tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll());
    await tester.pumpWidget(_fenster(f));
    unawaited(f.anfragen(_anfrage()));
    await tester.pumpAndSettle();

    expect(find.text('Achtung: Code, den moocp sonst sperrt'), findsOneWidget);
    expect(find.textContaining('Die Befunde hat moocp selbst ermittelt'), findsOneWidget);
    expect(find.textContaining('aendern – 2 Befunde'), findsOneWidget);
    expect(find.byKey(const ValueKey('codewarnung-befund-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('codewarnung-befund-1')), findsOneWidget);
    expect(find.text('Code im Text'), findsOneWidget);
    expect(find.text('page.html: <script>alert(1)</script>'), findsOneWidget);
    expect(find.text('Vollbild ohne Rückfrage.'), findsOneWidget);
    expect(find.text('Begründung (vom Aufrufer, nicht geprüft)'), findsOneWidget);
    expect(find.text('Das Element braucht Vollbild für den Schaltungseditor.'), findsOneWidget);
    expect(find.textContaining('legt dazu bitte ein Issue'), findsOneWidget);
    expect(find.textContaining('wird nichts geschrieben'), findsOneWidget);
    expect(find.textContaining('Aus einer Sicherung'), findsNothing);
    f.entscheiden(false);
    await tester.pumpAndSettle();
  });

  testWidgets('Knöpfe: erst nach der Wartezeit; Abbrechen ruhig, Ausführen rot', (tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll());
    await tester.pumpWidget(_fenster(f));
    unawaited(f.anfragen(_anfrage()));
    await tester.pumpAndSettle();

    final abbrechen = find.byKey(const ValueKey('codewarnung-abbrechen'));
    final ausfuehren = find.byKey(const ValueKey('codewarnung-ausfuehren'));
    expect(tester.widget<ButtonStyleButton>(abbrechen).onPressed, isNull);
    expect(tester.widget<ButtonStyleButton>(ausfuehren).onPressed, isNull);
    expect(tester.widget<ButtonStyleButton>(ausfuehren).style!.backgroundColor!.resolve({}), const Color(0xFFB71C1C));
    expect(tester.widget<ButtonStyleButton>(abbrechen).style?.backgroundColor, isNull);

    await tester.pump(Sperrzeit.dauerVorgabe);
    expect(tester.widget<ButtonStyleButton>(abbrechen).onPressed, isNotNull);
    expect(tester.widget<ButtonStyleButton>(ausfuehren).onPressed, isNotNull);
    f.entscheiden(false);
    await tester.pumpAndSettle();
  });

  testWidgets('„Abbrechen“ ergibt false, „Trotzdem ausführen“ true', (tester) async {
    for (final (taste, erwartet) in [('codewarnung-abbrechen', false), ('codewarnung-ausfuehren', true)]) {
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Freigaben(Protokoll());
      await tester.pumpWidget(_fenster(f));
      final antwort = f.anfragen(_anfrage());
      await tester.pumpAndSettle();
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.byKey(ValueKey(taste)));
      await tester.pumpAndSettle();
      expect(await antwort, erwartet, reason: taste);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

}
