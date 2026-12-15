// aendern an einer Frage bricht ab, wenn die gelesene questionid nicht mehr die
// neueste Version ist (A3): Das Bearbeitungsformular einer alten Version
// bleibt in Moodle unverändert, der Vergleich damit allein bemerkt nichts.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/fragen.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/fragenbank_doppel.dart';

void main() {
  late FragenbankDoppel moodle;
  late MoodleZugang zugang;
  late Directory ao;
  late Directory vorgaenge;
  late DoppelEintrag eintrag;
  late String ordner;
  late Freigaben freigaben;

  setUp(() async {
    moodle = FragenbankDoppel();
    await moodle.starten();
    ao = Directory.systemTemp.createTempSync('frage-version-');
    vorgaenge = Directory.systemTemp.createTempSync('frage-version-vorgaenge-');
    freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    zugang = await MoodleZugang.fuerTest(Protokoll(), moodle.basis,
        benutzer: FragenbankDoppel.benutzer, passwort: FragenbankDoppel.passwort, schreibvorgaengeOrdner: vorgaenge.path);
    eintrag = moodle.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final id = eintrag.neueste.id;
    await frageLesen(zugang, ao.path, sammlung: FragenbankDoppel.sammlung, frage: id);
    ordner = p.join(ao.path, 'frage-$id');
  });

  tearDown(() async {
    await moodle.stoppen();
    ao.deleteSync(recursive: true);
    vorgaenge.deleteSync(recursive: true);
  });

  /// Jemand anderes speichert die Frage: eine weitere Version.
  void neuereVersion() => eintrag.versionen
      .add(DoppelVersion(900, eintrag.neueste.nr + 1, eintrag.neueste.xml));

  Future<String> speichern() => aendern(zugang, freigaben,
      ordner: ordner, arbeitsordner: ao.path, neuSpeichern: true);

  final abbruch = throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'meldung',
      allOf(contains('neueste Version'), contains('Nichts gespeichert'), contains('lesen'))));

  test('Neuere Version vor dem Aufruf, auch bei neu_speichern: Abbruch, nichts gespeichert', () async {
    neuereVersion();
    await expectLater(speichern(), abbruch);
    expect(moodle.gespeichertMitStatus, isEmpty);
  });

  test('Neuere Version während der Freigabe: Abbruch, nichts gespeichert', () async {
    freigaben = Freigaben(Protokoll());
    final f = expectLater(speichern(), abbruch);
    for (var i = 0; i < 200 && freigaben.aktuell == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    neuereVersion();
    freigaben.entscheiden(true);
    await f;
    expect(moodle.gespeichertMitStatus, isEmpty);
  });

  test('Aktuelle Version: speichert und prüft wie bisher', () async {
    final bericht = await speichern();
    expect(bericht, contains('Gespeichert'));
    expect(bericht, contains('verified: true'));
    expect(moodle.gespeichertMitStatus, hasLength(1));
    expect(eintrag.versionen, hasLength(2));
  });

  test('Geänderter Fragetext mit abschließendem Zeilenumbruch meldet verified: true', () async {
    File(p.join(ordner, 'questiontext.html')).writeAsStringSync('<p>Neuer Text.</p>\n');
    final bericht = await aendern(zugang, freigaben, ordner: ordner, arbeitsordner: ao.path);
    expect(bericht, contains('Gespeichert'));
    expect(bericht, contains('verified: true'));
    expect(eintrag.neueste.questiontext, '<p>Neuer Text.</p>');
  });
}
