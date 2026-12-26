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
      prozesse: {42: 'start-42'},
    );
    quelle.writeAsBytesSync([9]);
    final neu = PluginInstallationsablage(Directory('${ordner.path}/wartend'));
    final kaputt = Directory('${ordner.path}/wartend/kaputt')..createSync();
    File('${kaputt.path}/auftrag.json').writeAsStringSync('{');
    final fehler = <String>[];
    final wartend = await neu.lesen(beiFehler: fehler.add);
    expect(fehler, hasLength(1));
    expect(wartend.single.ziel, 'beispiel');
    expect(wartend.single.geprueft, isFalse);
    expect(wartend.single.prozesse, {42: 'start-42'});
    expect(await wartend.single.archiv.readAsBytes(), [1, 2, 3]);
    await neu.entfernen(wartend.single);
    expect(await neu.lesen(beiFehler: (_) {}), isEmpty);
  });
}
