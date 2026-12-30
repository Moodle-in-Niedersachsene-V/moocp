import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/hauptfenster_anzeigen.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final level in Bestaetigungen.values) {
      testWidgets('level "${level.text}", ${brightness.name}: every entry of the open menu is readable', (tester) async {
        final theme = ThemeData(colorSchemeSeed: const Color(0xFF0851A0), brightness: brightness);
        final colors = theme.colorScheme;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(child: BestaetigungenFeld(stufe: level, aendern: (_) async {})),
            ),
          ),
        );

        Color colorOf(Finder text) {
          final rich = tester.widget<RichText>(find.descendant(of: text, matching: find.byType(RichText)));
          return rich.text.style!.color!;
        }

        final warning = level == Bestaetigungen.keine;
        expect(colorOf(find.text('Bestätigungen: ${level.text}')), warning ? colors.onError : colors.onSurface);

        await tester.tap(find.byType(BestaetigungenFeld));
        await tester.pumpAndSettle();

        // The menu is drawn on canvasColor.
        for (final entry in Bestaetigungen.values) {
          final name = find.text(entry.text);
          expect(name, findsOneWidget);
          final description = find.descendant(
            of: find.ancestor(of: name, matching: find.byType(Column)).first,
            matching: find.byType(Text),
          );
          expect(description, findsNWidgets(2));
          for (final text in [name, description.last]) {
            expect(_contrast(colorOf(text), theme.canvasColor), greaterThanOrEqualTo(4.5), reason: entry.text);
          }
          expect(colorOf(name), entry == Bestaetigungen.keine ? colors.error : colors.onSurface);
        }
      });
    }
  }
}

/// The contrast ratio of two colors (WCAG); readable text has at least 4.5.
double _contrast(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}
