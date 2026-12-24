// The settings category „Avatare“ (E51): add, rename, delete, errors.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/avatar/avatar_store.dart';
import 'package:moocp/avatar/avatars_section.dart';
import 'package:moocp/print_preparation_section.dart' show PickedLogoFile;

void main() {
  testWidgets('add with a name, rename, delete; a wrong file is named', (tester) async {
    final folder = Directory.systemTemp.createTempSync('avatar-ui-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = AvatarStore(File('${folder.path}/avatare.json'));
    final png = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(const ui.Rect.fromLTWH(0, 0, 8, 8), ui.Paint());
      final image = await recorder.endRecording().toImage(8, 8);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }))!;
    var bytes = <int>[1, 2, 3];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AvatarsSection(
          store: store,
          pickFile: (_) async => PickedLogoFile('eule.png', bytes.length, () async => bytes),
        ),
      ),
    ));

    Future<void> settle() async {
      // Decoding the picture runs outside the fake clock.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
      }
    }

    await tester.tap(find.text('Avatar hinzufügen …'));
    await settle();
    await tester.tap(find.text('Speichern'));
    await settle();
    expect(find.text('Die Datei ist kein JPEG, PNG oder WebP.'), findsOneWidget);
    expect(store.names, isEmpty);

    bytes = png;
    await tester.tap(find.text('Avatar hinzufügen …'));
    await settle();
    await tester.tap(find.text('Speichern'));
    await settle();
    expect(store.names, ['eule']);

    await tester.tap(find.text('Umbenennen …'));
    await settle();
    await tester.enterText(find.byType(TextField), 'Uhu');
    await tester.tap(find.text('Speichern'));
    await settle();
    expect(find.text('Uhu'), findsOneWidget);

    await tester.tap(find.text('Löschen …'));
    await settle();
    await tester.tap(find.text('Löschen'));
    await settle();
    expect(store.names, isEmpty);
    expect(find.text('Noch kein Avatar angelegt.'), findsOneWidget);
  });
}
