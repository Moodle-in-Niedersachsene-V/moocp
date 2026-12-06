// Der öffentliche Schreibaufruf darf einen Nur-Lese-Stand auch mit einem
// alten Formularziel daneben nicht an Moodle zurückschreiben.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/lesestand.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/fragenbank_doppel.dart';
import 'mcp_client.dart';

void main() {
  late FragenbankDoppel extern;
  late MoodleZugang moodle;
  late Directory arbeitsordner;
  late McpDienst dienst;
  late McpTestClient client;
  var freigaben = 0;

  setUp(() async {
    extern = FragenbankDoppel();
    await extern.starten();
    moodle = await extern.zugang();
    arbeitsordner = await Directory.systemTemp.createTemp('moocp-nurlese-');
    final port = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final profil = Profil(kennung: 'test', name: 'Test', adresse: extern.basis.toString(), port: port.port, mcpName: 'test');
    await port.close();
    final protokoll = Protokoll();
    final freigabe = Freigaben(protokoll);
    freigaben = 0;
    freigabe.addListener(() {
      if (freigabe.aktuell != null) {
        freigaben++;
        scheduleMicrotask(() => freigabe.entscheiden(false));
      }
    });
    dienst = McpDienst(Einstellungen(), moodle, protokoll, freigabe, arbeitsordner.path, profil: profil);
    await dienst.starten();
    client = McpTestClient(profil.port);
    await client.initialize();
    extern.anfragen.clear();
  });

  tearDown(() async {
    await client.schliessen();
    await dienst.stoppen();
    moodle.abmelden();
    await extern.stoppen();
    await arbeitsordner.delete(recursive: true);
  });

  test('aendern lehnt einen Nur-Lese-Stand vor Freigabe und Moodle-Zugriff ab', () async {
    final ordner = Directory(p.join(arbeitsordner.path, 'cm-70'));
    await Directory(p.join(ordner.path, '.stand')).create(recursive: true);
    await File(p.join(ordner.path, '.nur-lesen.json')).writeAsString('{}');
    // Ein früherer bearbeitbarer Stand darf die Kennzeichnung nicht aushebeln.
    await File(p.join(ordner.path, '.stand', 'ziel.json')).writeAsString(jsonEncode({'art': 'aktivitaet', 'id': 70}));
    await File(p.join(ordner.path, 'page.html')).writeAsString('<p>Geänderter Anzeigeinhalt</p>');

    final antwort = await client.tool('aendern', {'ordner': 'cm-70'});

    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('nicht zurückgeschrieben'));
    expect(freigaben, 0);
    expect(extern.anfragen, isEmpty);
  });

  test('Nur-Lese-Lesen ersetzt einen alten Bearbeitungsstand vollständig', () async {
    final ordner = Directory(p.join(arbeitsordner.path, 'cm-70'));
    await Directory(p.join(ordner.path, '.stand')).create(recursive: true);
    await File(p.join(ordner.path, '.stand', 'ziel.json')).writeAsString(jsonEncode({'art': 'aktivitaet', 'id': 70}));
    await File(p.join(ordner.path, 'alt.html')).writeAsString('Alter Stand');

    final antwort = await NurLeseStand(
      ziel: Formularziel.aktivitaet(70),
      quelle: 'Anzeige der Textseite',
      name: 'ZZ Lesen',
      modul: 'page',
      kurs: 12,
      felder: {'page': r'<h3>ZZ Inhalt</h3><p>Nur in der Datei: \(x^2\)</p>'},
      hinweise: ['Einstellungen nicht gelesen.'],
    ).speichern(arbeitsordner.path);

    expect(await File(p.join(ordner.path, 'page.html')).readAsString(), r'<h3>ZZ Inhalt</h3><p>Nur in der Datei: \(x^2\)</p>');
    expect(File(p.join(ordner.path, '.nur-lesen.json')).existsSync(), isTrue);
    expect(await File(p.join(ordner.path, 'lesehinweis.txt')).readAsString(), contains('nicht zurückgeschrieben'));
    expect(Directory(p.join(ordner.path, '.stand')).existsSync(), isFalse);
    expect(File(p.join(ordner.path, 'alt.html')).existsSync(), isFalse);
    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('Einstellungen nicht gelesen.'));
    expect(antwort, isNot(contains('Nur in der Datei')));
    expect(await client.tool('aendern', {'ordner': 'cm-70'}), contains('nicht zurückgeschrieben'));
    expect(extern.anfragen, isEmpty);
  });
}
