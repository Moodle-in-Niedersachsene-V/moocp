// Zweite Instanz neben der normalen App (MOOCP_INSTANZ, #612): eigene Ordner
// für Einstellungen, Laufzeit und Kanal, keine KI-Werkzeuge, kein
// Schlüsselbund.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/plattform/privater_ordner.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _System implements PrivatSystem {
  @override
  int get uid => 1000;
  @override
  PrivatAngabe? angabe(String pfad) => const PrivatAngabe(ordner: true, uid: 1000, modus: 0x1c0, verknuepfung: false);
  @override
  void anlegen(String pfad) {}
}

void main() {
  const test_ = {'HOME': '/home/e', 'XDG_RUNTIME_DIR': '/run/x', instanzVariable: 'test'};

  group('Ordner', () {
    test('Einstellungen liegen unter Linux neben, nie in den normalen', () {
      expect(einstellungenOrdnerFuer(test_, macos: false, linux: true), '/home/e/.config/moocp-test');
      expect(einstellungenOrdnerFuer({...test_, instanzVariable: ''}, macos: false, linux: true), '/home/e/.config/moocp');
    });

    test('Mac und Windows kennen die Variable nicht', () {
      expect(instanzName(test_, linux: false), isNull);
    });

    test('ein ungültiger Name fällt nie auf die normale App zurück', () {
      for (final name in ['../x', 'A', 'a/b', '-a', 'a' * 17]) {
        expect(() => instanzName({instanzVariable: name}, linux: true), throwsStateError, reason: name);
      }
    });

    test('Laufzeitordner und Kanal sind eigene', () {
      expect(
        privatesBasisPfad(umgebung: test_, system: _System()),
        '/run/x/moocp-test',
      );
      final orte = kanalOrdnerKetten(test_, macos: false, system: _System()).map((k) => k.last).toList();
      expect(orte, contains('/run/x/moocp-test/kanal'));
      expect(orte, contains('/tmp/moocp-1000-test/kanal'));
      expect(orte.where((o) => o.contains('/moocp/') || o.contains('moocp-1000/')), isEmpty);
    }, skip: !Platform.isLinux);
  });

  group('in der Testinstanz', () {
    setUp(() => umgebungFuerOrte = {...umgebungFuerOrte!, instanzVariable: 'test'});
    tearDown(() => umgebungFuerOrte = {...umgebungFuerOrte!}..remove(instanzVariable));

    test('gibt es keine KI-Werkzeuge zum Einrichten oder Austragen', () {
      expect(alleWerkzeuge({'HOME': '/home/e', instanzVariable: 'test'}), isEmpty);
    });

    test('speichert die App keine Anmeldung', () async {
      SharedPreferences.setMockInitialValues({'anmeldung.merken': true, 'anmeldung.instanzbenutzer': 'e.mustermann'});
      await Anmeldedaten.speichern('neu', 'geheim', instanzadresse: 'https://moodle.schule.example');
      await Anmeldedaten.loeschen();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue);
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      expect((await Anmeldedaten.laden()).merken, isFalse);
    });

    test('bleibt der Schlüsselbund auch für Plugins unberührt', () async {
      final speicher = SystemGeheimnisSpeicher();
      expect(await speicher.lesen('x'), isNull);
      await speicher.loeschen('x');
      await expectLater(speicher.schreiben('x', 'y'), throwsA(isA<SchluesselbundFehler>()));
    });
  }, skip: !Platform.isLinux);
}
