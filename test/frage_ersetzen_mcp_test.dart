import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/fragenbank_doppel.dart';
import 'mcp_client.dart';

void main() {
  late FragenbankDoppel moodle;
  late MoodleZugang zugang;
  late Directory ordner;
  late McpDienst dienst;
  late McpTestClient client;
  late DoppelEintrag alt;

  setUp(() async {
    moodle = FragenbankDoppel();
    await moodle.starten();
    alt = moodle.legeAn('shortanswer', 'ZZ Alt', 'zz-alt');
    moodle.legeTestAn(40, 'ZZ Test', [(alt, 1, 2.0)]);
    ordner = Directory.systemTemp.createTempSync('frage-ersetzen-mcp-');
    File(p.join(ordner.path, 'neu.xml')).writeAsStringSync(
      '<?xml version="1.0" encoding="UTF-8"?><quiz>${FragenbankDoppel.frageXml('shortanswer', 'ZZ Neu', 'zz-neu', 'B')}</quiz>',
    );
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final profil = Profil(
      kennung: 'stabil',
      name: 'Test',
      adresse: moodle.basis.toString(),
      port: port,
      mcpName: 'test',
    );
    final protokoll = Protokoll();
    final freigaben = Freigaben(protokoll, stufe: Bestaetigungen.keine);
    zugang = await MoodleZugang.fuerTest(
      protokoll,
      moodle.basis,
      benutzer: FragenbankDoppel.benutzer,
      passwort: FragenbankDoppel.passwort,
      schreibvorgaengeOrdner: p.join(ordner.path, 'vorgaenge'),
    );
    dienst = McpDienst(
      Einstellungen(profile: [profil]),
      zugang,
      protokoll,
      freigaben,
      ordner.path,
      profil: profil,
      fragenSicherungsOrdner: p.join(ordner.path, 'sicherungen'),
    );
    await dienst.starten();
    client = McpTestClient(port);
    await client.initialize();
  });

  tearDown(() async {
    await dienst.stoppen();
    await client.schliessen();
    await moodle.stoppen();
    ordner.deleteSync(recursive: true);
  });

  Future<String> replace() => client.tool('frage_ersetzen', {
    'sammlung': FragenbankDoppel.sammlung,
    'kategorie': 'ZZ Probe',
    'frage': alt.neueste.id,
    'name': 'ZZ Alt',
    'datei': 'neu.xml',
    'tests': [
      {'cmid': 40, 'name': 'ZZ Test'},
    ],
    'loeschen': false,
  });

  test('A locked quiz prevents all writes', () async {
    Schreibdatensatz(zugang, Formularziel.inhalt(40)).beginnen({}, {});
    expect(await replace(), contains('aendern_status'));
    expect(moodle.eintraege, hasLength(1));
    expect(moodle.platzEinfuegenVersuche, 0);
  });

  test('A lost response locks the quiz without a retry', () async {
    moodle.platzEinfuegenOhneAntwort = true;
    expect(await replace(), contains('aendern_status'));
    expect(offeneSperren(zugang), hasLength(1));
    final next = await client.tool('test_aendern', {
      'cmid': 40,
      'name': 'ZZ Test',
      'aktionen': [
        {
          'art': 'punkte',
          'platz': moodle.testPlaetze[40]!.first.slotid,
          'wert': 3,
        },
      ],
    });
    expect(next, contains('aendern_status'));
    expect(moodle.platzEinfuegenVersuche, 1);
  });

  test('A rejected request does not lock the quiz', () async {
    moodle.platzEinfuegenStatus = 403;
    expect(await replace(), contains('verified: false'));
    expect(offeneSperren(zugang), isEmpty);
    expect(moodle.platzEinfuegenVersuche, 1);
  });

  test('A later lost response reports the completed and unclear slots', () async {
    moodle.testPlaetze[40]!.add(DoppelPlatz(600, alt.neueste.id, 1, 2));
    moodle.platzEinfuegenOhneAntwortAb = 2;
    final response = await replace();
    expect(response, allOf(contains('Aktion 1: ausgeführt'), contains('Aktion 2: unklar')));
    expect(offeneSperren(zugang), hasLength(1));
    expect(moodle.platzEinfuegenVersuche, 2);
  });

  test('A rejected import changes nothing, names the reason and does not lock', () async {
    moodle.importStatus = 403;
    final response = await replace();
    expect(response, allOf(contains('Nichts geändert'), contains('HTTP 403'), contains('verified: false')));
    expect(response, isNot(contains('Ausgang unklar')));
    expect(offeneSperren(zugang), isEmpty);
    expect(moodle.eintraege, hasLength(1));
    expect(moodle.platzEinfuegenVersuche, 0);
  });

  for (final fall in ['lost connection', 'HTTP 500']) {
    test('An import with $fall locks the question bank against a second import', () async {
      if (fall == 'HTTP 500') {
        moodle.importStatus = 500;
      } else {
        moodle.importOhneAntwort = true;
      }
      final response = await replace();
      expect(response, allOf(contains('Ausgang unklar'), contains('verified: false')));
      expect(response, isNot(contains('Nichts geändert')));
      expect(offeneSperren(zugang), hasLength(1));
      expect(await replace(), contains('aendern_status'));
      expect(moodle.importVersuche, 1);
      expect(moodle.platzEinfuegenVersuche, 0);
    });
  }

  test('A successful replacement is verified and unlocked', () async {
    expect(await replace(), contains('verified: true'));
    expect(offeneSperren(zugang), isEmpty);
    expect(moodle.testPlaetze[40]!.single.frage, isNot(alt.neueste.id));
  });
}
