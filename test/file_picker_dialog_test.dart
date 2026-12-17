// The file picker dialog (lib/file_picker_dialog.dart): what it says about a
// typed path, and that the plugin installation keeps accepting any existing
// file, as it did before the dialog was shared.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/file_picker_dialog.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late String text;
  late String png;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('moocp_picker_');
    text = p.join(dir.path, 'notiz.txt');
    png = p.join(dir.path, 'logo.png');
    File(text).writeAsStringSync('x');
    File(png).writeAsBytesSync(const [1, 2, 3]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, {bool enforce = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FilePickerDialog(
            title: 'Datei wählen',
            extensions: const ['.png', '.jpg'],
            fieldLabel: 'Bilddatei',
            confirmLabel: 'Wählen',
            enforceExtensions: enforce,
          ),
        ),
      ),
    );
  }

  Future<void> type(WidgetTester tester, String path) async {
    await tester.enterText(find.byType(TextField), path);
    await tester.pump();
  }

  bool confirmEnabled(WidgetTester tester) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Wählen')).onPressed != null;

  testWidgets('an existing file with the wrong extension gets its own message', (tester) async {
    await open(tester);
    await type(tester, text);
    expect(find.text('Diese Datei hat nicht die Endung .png oder .jpg.'), findsOneWidget);
    expect(find.text('Diese Datei gibt es nicht.'), findsNothing);
    expect(confirmEnabled(tester), isFalse);
  });

  testWidgets('a path that does not exist says so', (tester) async {
    await open(tester);
    await type(tester, p.join(dir.path, 'fehlt.png'));
    expect(find.text('Diese Datei gibt es nicht.'), findsOneWidget);
    expect(confirmEnabled(tester), isFalse);
  });

  testWidgets('a file with an allowed extension, in any case, can be confirmed', (tester) async {
    await open(tester);
    await type(tester, png);
    expect(find.textContaining('Diese Datei'), findsNothing);
    expect(confirmEnabled(tester), isTrue);
  });

  testWidgets('without enforced extensions any existing file counts (plugin installation)', (tester) async {
    await open(tester, enforce: false);
    await type(tester, text);
    expect(find.textContaining('Diese Datei'), findsNothing);
    expect(confirmEnabled(tester), isTrue);
  });
}
