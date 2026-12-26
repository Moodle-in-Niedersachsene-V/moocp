// Offline prüfbar: Die Code-Schranke beim Übertragen (E43, E29). Bricht sie vor dem Vorgang ab (ohne
// Codeausnahme, abgelehnt, ohne Entscheidung), ist das Ziel abgelehnt, nicht fehlgeschlagen: Die übrigen Ziele
// beginnen nicht, und ein neuer Versuch ist nicht gesperrt. Nur erfundene Daten (A11): Kurse 12 und 34.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/codeausnahme.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/uebertragen.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/uebertragung_lauf.dart';
import 'package:path/path.dart' as p;

import 'eigene_sicherung.dart';

Uint8List _mbz(String code) {
  final archiv = Archive();
  void add(String n, String t) => archiv.addFile(ArchiveFile.bytes(n, utf8.encode(t)));
  add(
    'moodle_backup.xml',
    '<moodle_backup><information><format>moodle2</format><type>activity</type></information><activities><activity>'
        '<modulename>page</modulename><title>Infoblatt</title><directory>activities/page_7</directory></activity></activities></moodle_backup>',
  );
  add('files.xml', '<files></files>');
  add(
    'activities/page_7/page.xml',
    '<activity><page><content>&lt;p&gt;Hallo&lt;/p&gt;&lt;script&gt;$code()&lt;/script&gt;</content></page></activity>',
  );
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv)));
}

Uint8List _scormMbz() {
  final archiv = Archive();
  void add(String n, String t) => archiv.addFile(ArchiveFile.bytes(n, utf8.encode(t)));
  add(
    'moodle_backup.xml',
    '<moodle_backup><information><format>moodle2</format><type>activity</type></information><activities><activity>'
        '<modulename>scorm</modulename><title>Lernpaket</title><directory>activities/scorm_7</directory></activity></activities></moodle_backup>',
  );
  add('files.xml', '<files></files>');
  add('activities/scorm_7/scorm.xml', '<activity><scorm><name>Lernpaket</name></scorm></activity>');
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv)));
}

class _Moodle extends MoodleZugang {
  _Moodle() : super(Protokoll());
  int zugriffe = 0;

  @override
  bool get anmeldungBesteht => true;

  @override
  Uri? get basis => Uri.parse('https://moodle.schule.example/');

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    zugriffe++;
    throw MoodleFehler('Unerwarteter Dienst im Test: $name');
  }

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    zugriffe++;
    throw MoodleFehler('Unerwarteter Zugriff im Test: $pfadMitQuery');
  }
}

/// Die Freigabe zur Übertragung erteilt sie immer; die Codewarnung beantwortet [codeAntwort].
class _Freigaben extends Freigaben {
  _Freigaben(super.protokoll, this.codeAntwort);
  final bool codeAntwort;
  int warnungen = 0;

  @override
  Future<bool> anfragen(FreigabeAnfrage a) async {
    if (a.codewarnung == null) return true;
    warnungen++;
    return codeAntwort;
  }
}

void main() {
  late Directory ordner;
  late Vorgaenge vorgaenge;
  late _Moodle moodle;
  late String protokollPfad;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('uebertragen_code_');
    File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_mbz('geheimerCode'));
    vorgaenge = Vorgaenge(ordner.path);
    moodle = _Moodle();
    protokollPfad = p.join(ordner.path, 'uebertragungen.json');
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  Future<String> lauf(Freigaben f) => uebertragen(
    moodle,
    f,
    vorgaenge,
    profil: () =>
        Profil(kennung: 'zielprofil', name: 'Test', adresse: 'moodle.schule.example', port: 0, mcpName: 'moodle'),
    arbeitsordner: ordner.path,
    protokollPfad: protokollPfad,
    sichtbarkeit: WiederherstellungsSichtbarkeit.verborgen,
    ziele: const [
      ZielAngabe(kurs: 12, name: 'Kurs 12', weg: 'anderer_kurs_verschmelzen'),
      ZielAngabe(kurs: 34, name: 'Kurs 34', weg: 'anderer_kurs_verschmelzen'),
    ],
    angegeben: 'sicherung.mbz',
    sicherungMerken: (_) async {},
    kopienErfassen: (_) async {},
    beiVorgang: (_, _) {},
  );

  Future<void> keineSperre() async {
    final protokoll = await Uebertragungsprotokoll.laden(protokollPfad);
    for (final k in [12, 34]) {
      expect(
        wiederholungsRueckfrage(protokoll.eintraege, profil: 'zielprofil', kurs: k, datei: 'sicherung.mbz'),
        isNull,
      );
    }
  }

  test('ohne Codeausnahme: erstes Ziel abgelehnt, zweites nicht begonnen, neuer Versuch nicht gesperrt', () async {
    final f = _Freigaben(Protokoll(), true);
    final text = await Codeausnahme.angeboten(() => lauf(f));
    expect(text, contains('1 abgelehnt, 1 nicht begonnen'));
    expect(text, contains('Das Archiv enthält Code'));
    expect(text, isNot(contains('geheimerCode')));
    expect(f.warnungen, 0);
    expect(moodle.zugriffe, 0);
    await keineSperre();
  });

  test('Codewarnung abgelehnt: erstes Ziel abgelehnt, zweites nicht begonnen, neuer Versuch nicht gesperrt', () async {
    final f = _Freigaben(Protokoll(), false);
    final text = await Codeausnahme.mit('Das Element braucht Vollbild', 'uebertragen', f, (_) => lauf(f));
    expect(text, contains('1 abgelehnt, 1 nicht begonnen'));
    expect(f.warnungen, 1);
    expect(moodle.zugriffe, 0);
    await keineSperre();
  });

  test('own backup with a learning package (SCORM): no code warning, not blocked, goes on to Moodle', () async {
    File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_scormMbz());
    alsEigeneSicherung(ordner, 'sicherung.mbz');
    final f = _Freigaben(Protokoll(), true);
    final text = await Codeausnahme.angeboten(() => lauf(f));
    expect(text, isNot(contains('Lernpaket mit Code')));
    expect(f.warnungen, 0);
    expect(moodle.zugriffe, greaterThan(0));
  });

  test('foreign file with a learning package (SCORM): refused like a restore', () async {
    File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_scormMbz());
    final f = _Freigaben(Protokoll(), true);
    final text = await Codeausnahme.angeboten(() => lauf(f));
    expect(text, contains('Lernpaket mit Code (SCORM)'));
    expect(moodle.zugriffe, 0);
  });
}
