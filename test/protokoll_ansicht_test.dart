// The log in the main window (lib/protokoll_ansicht.dart): "Kopieren" puts the
// whole log on the clipboard (#912). The clipboard of the computer stays
// untouched; every test passes its own.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/plattform/zwischenablage.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/protokoll_ansicht.dart';

void main() {
  Future<void> pump(WidgetTester tester, Protokoll log, TextAblegen put) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ProtokollAnsicht(log, clipboard: Zwischenablage(mitHtml: false, text: put)),
      ),
    ),
  );

  testWidgets('copies every entry, oldest first, exactly as in the log file', (tester) async {
    final folder = Directory.systemTemp.createTempSync('moocp_912_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/protokoll.log');
    final log = Protokoll(datei: file, uhr: () => DateTime(2026, 1, 2, 3, 4, 5));
    final copied = <String>[];
    await pump(tester, log, (text) async => copied.add(text));
    // Far more than the list shows at once.
    for (var i = 1; i <= 300; i++) {
      log.eintrag(i.isEven ? Art.info : Art.anmeldung, 'Eintrag $i');
    }
    await tester.pump();

    await tester.tap(find.text('Kopieren'));
    await tester.pump();

    final lines = copied.single.split('\n');
    expect(lines.take(2), [
      '2026-01-02T03:04:05.000  anmeldung  Eintrag 1',
      '2026-01-02T03:04:05.000  info       Eintrag 2',
    ]);
    expect(lines, hasLength(301), reason: '300 entries and the end of the last line');
    expect(copied.single, file.readAsStringSync());
  });

  testWidgets('confirms the copy only while the clipboard holds the log as shown', (tester) async {
    final log = Protokoll()..eintrag(Art.info, 'eins');
    var put = Completer<void>();
    await pump(tester, log, (_) => put.future);

    await tester.tap(find.text('Kopieren'));
    put.complete();
    await tester.pump();
    expect(find.text('Kopiert'), findsOneWidget);

    log.eintrag(Art.info, 'zwei');
    await tester.pump();
    expect(find.text('Kopieren'), findsOneWidget);

    // An entry that arrives while the copy is under way is not in it.
    put = Completer<void>();
    await tester.tap(find.text('Kopieren'));
    log.eintrag(Art.info, 'drei');
    put.complete();
    await tester.pump();
    expect(find.text('Kopiert'), findsNothing);
  });

  testWidgets('a failed copy is reported until one works', (tester) async {
    final log = Protokoll()..eintrag(Art.info, 'eins');
    var fails = true;
    await pump(tester, log, (_) async {
      if (fails) throw StateError('clipboard in use');
    });
    final message = find.textContaining('ging nicht');

    await tester.tap(find.text('Kopieren'));
    await tester.pump();
    expect(message, findsOneWidget);
    expect(find.text('Kopiert'), findsNothing);

    fails = false;
    await tester.tap(find.text('Kopieren'));
    await tester.pump();
    expect(message, findsNothing);
    expect(find.text('Kopiert'), findsOneWidget);
  });

  testWidgets('an empty log cannot be copied', (tester) async {
    final log = Protokoll()..eintrag(Art.info, 'eins');
    await pump(tester, log, (_) async {});
    TextButton button() => tester.widget(find.widgetWithText(TextButton, 'Kopieren'));
    expect(button().enabled, isTrue);

    log.leeren();
    await tester.pump();
    expect(button().enabled, isFalse);
  });
}
