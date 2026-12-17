import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profile_dialog.dart';

const _mussHttps = 'Die Moodle-Adresse muss mit https:// beginnen.';

/// Opens the dialog (for [profil], or a new profile) and hands back what it
/// returns once it is closed.
Future<Profil? Function()> _oeffnen(WidgetTester tester, {Profil? profil}) async {
  Profil? ergebnis;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => ergebnis = await showDialog<Profil>(
            context: context,
            builder: (_) => ProfileDialog(profil: profil),
          ),
          child: const Text('Öffnen'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Öffnen'));
  await tester.pumpAndSettle();
  return () => ergebnis;
}

FilledButton _knopf(WidgetTester tester, String text) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, text));

final _alt = Profil(
  kennung: 'abc12345',
  name: 'Moodle Test',
  adresse: 'https://alt.schule.example',
  port: 47812,
  mcpName: 'moodle-test',
);

void main() {
  testWidgets(
    'Lehrkraft kann ein Profil anlegen und der Servername kommt aus dem Namen',
    (tester) async {
      final ergebnis = await _oeffnen(tester);
      await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
      await tester.pump();
      await tester.tap(find.text('Hinzufügen'));
      await tester.pumpAndSettle();

      expect(ergebnis()?.name, 'Moodle Test');
      expect(ergebnis()?.adresse, 'https://test.schule.example');
      expect(ergebnis()?.mcpName, 'moodle-test');
    },
  );

  testWidgets(
    'Bearbeiten ändert Namen und Adresse, behält aber den MCP-Namen',
    (tester) async {
      final ergebnis = await _oeffnen(tester, profil: _alt);
      await tester.enterText(find.byKey(const Key('profile-name')), 'Test Moodle');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://neu.schule.example');
      await tester.pump();
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();

      expect(ergebnis()?.name, 'Test Moodle');
      expect(ergebnis()?.adresse, 'https://neu.schule.example');
      expect(ergebnis()?.mcpName, 'moodle-test');
    },
  );

  testWidgets('ein leerer Dialog lässt nichts hinzufügen und zeigt nur den Hinweis', (tester) async {
    await _oeffnen(tester);

    expect(_knopf(tester, 'Hinzufügen').onPressed, isNull);
    expect(find.text('Die Adresse, wie sie im Browser steht'), findsOneWidget);
    expect(find.textContaining('Moodle-Adresse muss'), findsNothing);
  });

  testWidgets('eine http-Adresse wird nicht gespeichert und nach dem Verlassen rot erklärt', (tester) async {
    final ergebnis = await _oeffnen(tester);
    await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
    await tester.enterText(find.byKey(const Key('profile-address')), 'http://test.schule.example');
    await tester.pump();

    expect(_knopf(tester, 'Hinzufügen').onPressed, isNull, reason: 'mit dieser Adresse ist keine Anmeldung möglich');
    expect(find.text(_mussHttps), findsNothing, reason: 'beim Tippen noch kein Rot');

    // Leaving the field: back to the name.
    await tester.tap(find.byKey(const Key('profile-name')));
    await tester.pump();
    expect(find.text(_mussHttps), findsOneWidget);

    // Enter does not save it either.
    await tester.tap(find.byKey(const Key('profile-address')));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Moodle-Profil hinzufügen'), findsOneWidget);
    expect(ergebnis(), isNull);

    // Fixed while typing: the error goes, the button works.
    await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
    await tester.pump();
    expect(find.text(_mussHttps), findsNothing);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(ergebnis()?.adresse, 'https://test.schule.example');
  });

  testWidgets('eine https-Adresse mit Benutzerkennung ist ungültig', (tester) async {
    await _oeffnen(tester);
    await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
    await tester.enterText(find.byKey(const Key('profile-address')), 'https://e.mustermann@test.schule.example');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(_knopf(tester, 'Hinzufügen').onPressed, isNull);
    expect(find.textContaining('Die Moodle-Adresse ist ungültig.'), findsOneWidget);
  });

  testWidgets('eine gespeicherte http-Adresse ist beim Bearbeiten sofort rot, bis sie korrigiert ist', (tester) async {
    final ergebnis = await _oeffnen(tester, profil: _alt.copyWith(adresse: 'http://alt.schule.example'));

    expect(find.text(_mussHttps), findsOneWidget);
    expect(_knopf(tester, 'Übernehmen').onPressed, isNull);

    await tester.enterText(find.byKey(const Key('profile-address')), 'https://alt.schule.example');
    await tester.pump();
    expect(find.text(_mussHttps), findsNothing);
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();

    expect(ergebnis()?.adresse, 'https://alt.schule.example');
    expect(ergebnis()?.mcpName, 'moodle-test');
  });
}
