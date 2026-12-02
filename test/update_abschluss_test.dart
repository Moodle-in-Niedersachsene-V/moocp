import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/update.dart';

class _TestEinstellungen extends Einstellungen {
  _TestEinstellungen(this.ziel);
  final File ziel;

  @override
  Future<void> speichern() => speichernNach(ziel);
}

void main() {
  test('Abgebrochene Rückkehr meldet die weiterhin laufende Nightly als Fehler', () async {
    final ordner = await Directory.systemTemp.createTemp('moocp_abschluss_');
    addTearDown(() => ordner.delete(recursive: true));
    final e = _TestEinstellungen(File('${ordner.path}/einstellungen.json'))..updateErwartet = '0.12.0';
    final protokoll = Protokoll();
    await updateStandMelden(e, '0.13.0.20261124.1', protokoll);
    expect(protokoll.eintraege.single.art, Art.fehler);
    expect(protokoll.eintraege.single.text, contains('0.12.0 wurde nicht installiert'));
  });

  test('Installiertes stabiles Ziel bestätigt die erfolgreiche Rückkehr', () async {
    final ordner = await Directory.systemTemp.createTemp('moocp_abschluss_');
    addTearDown(() => ordner.delete(recursive: true));
    final e = _TestEinstellungen(File('${ordner.path}/einstellungen.json'))..updateErwartet = '0.12.0';
    final protokoll = Protokoll();
    await updateStandMelden(e, '0.12.0', protokoll);
    expect(protokoll.eintraege.single.art, Art.info);
    expect(protokoll.eintraege.single.text, contains('auf Version 0.12.0 aktualisiert'));
    final geladen = await Einstellungen.laden(datei: e.ziel);
    expect(geladen.updateErwartet, isNull);
  });
}
