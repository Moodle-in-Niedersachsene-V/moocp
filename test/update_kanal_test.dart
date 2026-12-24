import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/update/update_dialoge.dart' show wasErhaltenBleibt;
import 'package:moocp/update/update_kanal.dart';

class _Speicher extends Einstellungen {
  Map<String, Object?>? gespeichert;
  bool schreibFehler = false;
  @override
  Future<void> speichern() async {
    if (schreibFehler) throw const FileSystemException('Test: Schreiben nicht möglich');
    gespeichert = zuJson();
  }
}

void main() {
  testWidgets('Kanalwahl zeigt den Hinweis einmal und wartet auf einen Mausklick', (tester) async {
    final e = _Speicher()..updateZuletzt = '2026-12-01';
    await tester.pumpWidget(
      MaterialApp(
        home: EinstellungenDialog(
          einstellungen: e,
          protokoll: Protokoll(),
          eigene: '0.13.0',
          updateMoeglich: true,
          sitzungLaeuft: false,
        ),
      ),
    );
    expect(find.text('Update-Kanal'), findsOneWidget);
    Future<void> waehlen(String text) async {
      await tester.tap(find.byType(DropdownButton<UpdateKanal>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await waehlen('Stabil');
    expect(e.gespeichert?['updateKanal'], 'stabil');
    await waehlen('Testversionen (Nightly)');
    expect(find.textContaining('deutlich mehr Fehler'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(e.updateKanal, UpdateKanal.stabil);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(e.nightlyHinweisGesehen, isFalse);
    await waehlen('Testversionen (Nightly)');
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Nightly verwenden'));
    await tester.pumpAndSettle();
    expect(e.updateKanal, UpdateKanal.nightly);
    expect(e.updateZuletzt, isNull);
    expect(e.gespeichert?['nightlyHinweisGesehen'], isTrue);
    await waehlen('Stabil');
    await waehlen('Testversionen (Nightly)');
    expect(find.textContaining('deutlich mehr Fehler'), findsNothing);
    expect(e.updateKanal, UpdateKanal.nightly);
    e.schreibFehler = true;
    await waehlen('Stabil');
    expect(find.text('Update-Kanal nicht gespeichert'), findsOneWidget);
    expect(e.updateKanal, UpdateKanal.nightly);
    expect(e.gespeichert?['updateKanal'], 'nightly');
  });

  test('Unbekannter Kanal übersteht gewöhnliches Speichern, ausdrückliche Wahl ersetzt ihn', () async {
    final ordner = await Directory.systemTemp.createTemp('moocp_zukuenftiger_kanal_');
    addTearDown(() => ordner.delete(recursive: true));
    final datei = File('${ordner.path}/einstellungen.json');
    for (final wert in ['vorschau', {'name': 'vorschau', 'optionen': [1, null]}, 7, null]) {
      final e = Einstellungen.aus({'updateKanal': wert, 'zukuenftig': {'bleibt': true}}, Einstellungen());
      expect(e.updateKanal, UpdateKanal.stabil);
      e.updateZuletzt = '2026-12-01';
      await e.speichernNach(datei);
      final geladen = await Einstellungen.laden(datei: datei);
      expect(geladen.updateKanal, UpdateKanal.stabil);
      expect(geladen.zuJson()['updateKanal'], wert);
      expect(geladen.zuJson()['zukuenftig'], {'bleibt': true});
      geladen.updateKanal = UpdateKanal.stabil;
      expect(geladen.zuJson()['updateKanal'], 'stabil');
      geladen.updateKanal = UpdateKanal.nightly;
      expect(geladen.zuJson()['updateKanal'], 'nightly');
    }
  });

  test('ab 0.15.0, auch als Nightly oder ältere Version als die laufende, bleiben die Anmeldedaten erhalten', () {
    for (final neu in ['0.15.0', '0.15.1', '0.16.0', '1.0.0', '0.15.0+1', '0.15.0-nightly.20261204.1', '0.15.0.20261204.1']) {
      final satz = wasErhaltenBleibt(neu);
      expect(satz, contains('gespeicherte Anmeldedaten'), reason: neu);
      expect(satz, isNot(contains('neu eingeben')), reason: neu);
    }
  });
}
