import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profile_dialog.dart';

const _needsHttps = 'Die Moodle-Adresse muss mit https:// beginnen.';

/// Opens the dialog (for [profil], or a new profile) and hands back what it
/// returns once it is closed.
Future<Profil? Function()> _openDialog(WidgetTester tester, {Profil? profil}) async {
  Profil? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<Profil>(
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
  return () => result;
}

FilledButton _button(WidgetTester tester, String text) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, text));

final _saved = Profil(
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
      final result = await _openDialog(tester);
      await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
      await tester.pump();
      await tester.tap(find.text('Hinzufügen'));
      await tester.pumpAndSettle();

      expect(result()?.name, 'Moodle Test');
      expect(result()?.adresse, 'https://test.schule.example');
      expect(result()?.mcpName, 'moodle-test');
    },
  );

  testWidgets(
    'Bearbeiten ändert Namen und Adresse, behält aber den MCP-Namen',
    (tester) async {
      final result = await _openDialog(tester, profil: _saved);
      await tester.enterText(find.byKey(const Key('profile-name')), 'Test Moodle');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://neu.schule.example');
      await tester.pump();
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();

      expect(result()?.name, 'Test Moodle');
      expect(result()?.adresse, 'https://neu.schule.example');
      expect(result()?.mcpName, 'moodle-test');
    },
  );

  testWidgets('an empty dialog adds nothing and only shows the hint', (tester) async {
    await _openDialog(tester);

    expect(_button(tester, 'Hinzufügen').onPressed, isNull);
    expect(find.text('Die Adresse, wie sie im Browser steht'), findsOneWidget);
    expect(find.textContaining('Moodle-Adresse muss'), findsNothing);
  });

  testWidgets('an http address is not saved and is explained in red once the field is left', (tester) async {
    final result = await _openDialog(tester);
    await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
    await tester.enterText(find.byKey(const Key('profile-address')), 'http://test.schule.example');
    await tester.pump();

    expect(_button(tester, 'Hinzufügen').onPressed, isNull, reason: 'no login is possible with this address');
    expect(find.text(_needsHttps), findsNothing, reason: 'no red while typing yet');

    // Leaving the field: back to the name.
    await tester.tap(find.byKey(const Key('profile-name')));
    await tester.pump();
    expect(find.text(_needsHttps), findsOneWidget);

    // Enter does not save it either.
    await tester.tap(find.byKey(const Key('profile-address')));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Moodle-Profil hinzufügen'), findsOneWidget);
    expect(result(), isNull);

    // Fixed while typing: the error goes, the button works.
    await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
    await tester.pump();
    expect(find.text(_needsHttps), findsNothing);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(result()?.adresse, 'https://test.schule.example');
  });

  testWidgets('an https address with user info is invalid', (tester) async {
    await _openDialog(tester);
    await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
    await tester.enterText(find.byKey(const Key('profile-address')), 'https://e.mustermann@test.schule.example');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(_button(tester, 'Hinzufügen').onPressed, isNull);
    expect(find.textContaining('Die Moodle-Adresse ist ungültig.'), findsOneWidget);
  });

  testWidgets('a saved http address is red as soon as the edit dialog opens, until it is fixed', (tester) async {
    final result = await _openDialog(tester, profil: _saved.copyWith(adresse: 'http://alt.schule.example'));

    expect(find.text(_needsHttps), findsOneWidget);
    expect(_button(tester, 'Übernehmen').onPressed, isNull);

    await tester.enterText(find.byKey(const Key('profile-address')), 'https://alt.schule.example');
    await tester.pump();
    expect(find.text(_needsHttps), findsNothing);
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();

    expect(result()?.adresse, 'https://alt.schule.example');
    expect(result()?.mcpName, 'moodle-test');
  });
}
