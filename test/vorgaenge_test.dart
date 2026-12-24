import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/sicherung_regeln.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('vorgaenge-'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('zwei zuvor gelesene Speicher verlieren weder Neuanlagen noch Statusänderungen', () async {
    final a = Vorgaenge(folder.path, profilKennung: 'a');
    final b = Vorgaenge(folder.path, profilKennung: 'b');
    await Future.wait([a.alle(), b.alle()]);
    final one = await a.neu(kurs: 12, cmid: 7, datei: 'a.mbz');
    final two = await b.neu(kurs: 12, cmid: 8, datei: 'b.mbz');
    await Future.wait([
      a.aktualisieren(one, stand: SicherungStand.unklar),
      b.neu(kurs: 12, cmid: 9, datei: 'c.mbz'),
      a.neu(kurs: 12, cmid: 10, datei: 'd.mbz'),
    ]);
    final restarted = Vorgaenge(folder.path);
    expect((await restarted.alle()).map((v) => v.datei).toSet(), {'a.mbz', 'b.mbz', 'c.mbz', 'd.mbz'});
    expect((await restarted.finde(one.id))!.stand, SicherungStand.unklar);
    expect(await a.finde(two.id), isNull);
    expect(await b.finde(one.id), isNull);
  });

  test('Instanzbindung folgt der aktuellen normalisierten Basis und behält den Installationspfad', () async {
    var basis = Uri.parse('https://MOODLE.schule.example/installation/./');
    final store = Vorgaenge(folder.path, profilKennung: 'a', instanzBasis: () => basis);
    final old = await store.neu(kurs: 12, cmid: 7, datei: 'a.mbz');
    basis = Uri.parse('https://moodle.schule.example/installation');
    expect(await store.finde(old.id), isNotNull);
    basis = Uri.parse('https://moodle.schule.example/andere-installation');
    expect(await store.finde(old.id), isNull);
    expect(() => store.pruefeBindung(old), throwsA(isA<Exception>()));
    basis = Uri.parse('https://moodle.schule.example/installation/');
    expect(await store.finde(old.id), isNotNull);
  });
}
