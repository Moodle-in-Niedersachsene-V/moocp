import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/installationsablage.dart';

void main() {
  test('Ein vorbereitetes Update übersteht eine neue Ablageinstanz und veränderte Quelldateien', () async {
    final ordner = Directory.systemTemp.createTempSync('plugin-wartend-');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final quelle = File('${ordner.path}/beispiel_1.2.0.moocp')
      ..writeAsBytesSync([1, 2, 3]);
    File(
      '${quelle.path}.sha256',
    ).writeAsStringSync('${sha256.convert([1, 2, 3])}  beispiel_1.2.0.moocp\n');
    final ablage = PluginInstallationsablage(
      Directory('${ordner.path}/wartend'),
    );
    await ablage.vormerken(
      quelle,
      ziel: 'beispiel',
      geprueft: false,
      prozessIds: {42},
    );
    quelle.writeAsBytesSync([9]);
    final neu = PluginInstallationsablage(Directory('${ordner.path}/wartend'));
    final wartend = await neu.lesen();
    expect(wartend.single.ziel, 'beispiel');
    expect(wartend.single.geprueft, isFalse);
    expect(wartend.single.prozessIds, {42});
    expect(await wartend.single.archiv.readAsBytes(), [1, 2, 3]);
    await neu.entfernen(wartend.single);
    expect(await neu.lesen(), isEmpty);
  });
}
