// The avatars of script templates (E51): check and scaling of the pictures,
// the store and the token that keeps picture data out of the AI's files.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/avatar/avatar_data.dart';
import 'package:moocp/avatar/avatar_image.dart';
import 'package:moocp/avatar/avatar_store.dart';

/// A PNG of the given size in one colour.
Future<Uint8List> pngOf(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<(int, int)> _size(Uint8List png) async {
  final frame = await (await ui.instantiateImageCodec(png)).getNextFrame();
  return (frame.image.width, frame.image.height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a large picture is scaled into a square of at most 192 pixels', () async {
    final png = await prepareAvatar(await pngOf(900, 300));
    expect(await _size(png), (192, 192));
    expect(png.length, lessThanOrEqualTo(avatarMaxBytes));
  });

  test('a small picture is not scaled up', () async {
    expect(await _size(await prepareAvatar(await pngOf(20, 40))), (40, 40));
  });

  for (final (what, bytes, reason) in [
    ('SVG', utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'), 'kein JPEG'),
    ('GIF', utf8.encode('GIF89a......'), 'kein JPEG'),
    ('broken PNG', [0x89, 0x50, 0x4E, 0x47, 1, 2, 3], 'nicht lesen'),
    ('too large', List.filled(avatarInputMaxBytes + 1, 0), 'zu groß'),
  ]) {
    test('rejected: $what', () async {
      await expectLater(
        prepareAvatar(bytes),
        throwsA(isA<AvatarRejected>().having((e) => e.message, 'message', contains(reason))),
      );
    });
  }

  test('store: add, rename, replace, remove survive a new start', () async {
    final folder = Directory.systemTemp.createTempSync('avatar-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/avatare.json');
    final store = AvatarStore(file);
    await store.add(' Eule ', await pngOf(10, 10));
    await store.add('Dachs', await pngOf(12, 12));
    expect(store.names, ['Dachs', 'Eule']);
    await expectLater(store.add('eule', await pngOf(10, 10)), throwsA(isA<AvatarRejected>()));
    store.rename('Eule', 'Uhu');
    await store.replaceImage('Uhu', await pngOf(30, 30));
    store.remove('Dachs');
    final again = AvatarStore(file);
    expect(again.names, ['Uhu']);
    expect(again.dataUri('Uhu'), startsWith('data:image/png;base64,'));
    expect(again.dataUri('Eule'), isNull);
    expect(await _size(again.avatars.single.png), (30, 30));
  });

  test('store: a broken file is an empty list', () {
    final folder = Directory.systemTemp.createTempSync('avatar-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/avatare.json')..writeAsStringSync('{kaputt');
    expect(AvatarStore(file).names, isEmpty);
  });

  test('pictures in a script block become a token and come back', () {
    const uri = 'data:image/png;base64,QUJDREVGRw==';
    const html = '<!-- moocp-skript zz/chat -->\n<script data-a="$uri"></script>\n<!-- /moocp-skript zz/chat -->';
    final short = AvatarData.collapse(html);
    expect(short, isNot(contains('QUJD')));
    expect(AvatarData.expand(short), html);
    expect(AvatarData.collapse('<img src="data:image/png;base64,WFla">'), contains('WFla'));
  });
}
