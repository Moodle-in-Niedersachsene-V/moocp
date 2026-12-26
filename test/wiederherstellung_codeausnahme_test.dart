// Offline prüfbar: Die Schranke in `wiederherstellen` (E43). Code im Archiv geht an die Codeausnahme;
// ohne sie lehnt die Wiederherstellung ab (mit Hinweis), mit ihr fragt die Lehrkraft in der
// Codewarnung, und bis dahin geht nichts an Moodle. Die Moodle-Grenze ist ein Doppel, das jeden Zugriff zählt.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/codeausnahme.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/wiederherstellung.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

Uint8List _mbz({String? seite, String? questions}) {
  final archiv = Archive();
  void add(String n, String t) => archiv.addFile(ArchiveFile.bytes(n, utf8.encode(t)));
  add('moodle_backup.xml',
      '<moodle_backup><information><format>moodle2</format><type>activity</type></information><activities><activity>'
      '<modulename>page</modulename><title>Infoblatt</title><directory>activities/page_7</directory></activity></activities></moodle_backup>');
  add('files.xml', '<files></files>');
  add('activities/page_7/page.xml',
      seite ?? '<activity><page><content>&lt;p&gt;Hallo&lt;/p&gt;&lt;script&gt;geheimerCode()&lt;/script&gt;</content></page></activity>');
  if (questions != null) add('questions.xml', questions);
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv)));
}

Uint8List _scormMbz() {
  final archiv = Archive();
  void add(String n, String t) => archiv.addFile(ArchiveFile.bytes(n, utf8.encode(t)));
  add('moodle_backup.xml',
      '<moodle_backup><information><format>moodle2</format><type>activity</type></information><activities><activity>'
      '<modulename>scorm</modulename><title>Lernpaket</title><directory>activities/scorm_7</directory></activity></activities></moodle_backup>');
  add('files.xml', '<files></files>');
  add('activities/scorm_7/scorm.xml', '<activity><scorm><name>Lernpaket</name></scorm></activity>');
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv)));
}

/// Zählt jeden Zugriff auf Moodle.
class _Moodle extends MoodleZugang {
  _Moodle() : super(Protokoll());
  int zugriffe = 0;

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

/// Merkt sich die Codewarnung und antwortet mit [antwort].
class _Freigaben extends Freigaben {
  _Freigaben(super.protokoll, this.antwort);
  final bool antwort;
  final warnungen = <Codewarnung>[];

  @override
  Future<bool> anfragen(FreigabeAnfrage a) async {
    if (a.codewarnung != null) warnungen.add(a.codewarnung!);
    return antwort;
  }
}

void main() {
  late Directory ordner;
  late Vorgaenge vorgaenge;
  late _Moodle moodle;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('wh_codeausnahme_');
    File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_mbz());
    vorgaenge = Vorgaenge(ordner.path);
    moodle = _Moodle();
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  Future<String> aufruf(Freigaben f) => wiederherstellen(moodle, f, vorgaenge,
      datei: 'sicherung.mbz',
      instanz: 'Test',
      weg: 'aktueller_kurs_verschmelzen',
      kurs: 1,
      name: 'Testkurs',
      sichtbarkeit: WiederherstellungsSichtbarkeit.verborgen);

  test('ohne Codeausnahme: abgelehnt, mit Hinweis, ohne Inhalt, ohne Zugriff auf Moodle', () async {
    final f = _Freigaben(Protokoll(), true);
    await expectLater(
      Codeausnahme.angeboten(() => aufruf(f)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(
        contains('Archiv abgelehnt, nichts hochgeladen: Das Archiv enthält Code'),
        contains('activities/page_7/page.xml: Code im Text (1 Stelle)'),
        contains(codeAusnahmeHinweis),
        isNot(contains('geheimerCode')),
      ))),
    );
    expect(f.warnungen, isEmpty);
    expect(moodle.zugriffe, 0);
  });

  test('mit Codeausnahme, von der Lehrkraft abgelehnt: Codewarnung als Sicherung, nichts an Moodle', () async {
    final f = _Freigaben(Protokoll(), false);
    await expectLater(
      Codeausnahme.mit('Das Element braucht Vollbild für den Editor', 'wiederherstellen_datei', f, (_) => aufruf(f)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Abgelehnt'))),
    );
    expect(f.warnungen, hasLength(1));
    expect(f.warnungen.single.sicherung, isTrue);
    expect(f.warnungen.single.befunde.single.regel, CodeRegel.codeImText);
    expect(moodle.zugriffe, 0);
  });

  test('mit Codeausnahme und Ja: die Schranke ist passiert, erst dann geht es an Moodle', () async {
    final f = _Freigaben(Protokoll(), true);
    await expectLater(
      Codeausnahme.mit('Das Element braucht Vollbild für den Editor', 'wiederherstellen_datei', f, (_) => aufruf(f)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', isNot(contains('Codeausnahme')))),
    );
    expect(f.warnungen, hasLength(1));
    expect(moodle.zugriffe, greaterThan(0));
  });

  group('STACK question that loads from outside', () {
    setUp(() => File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_mbz(
        seite: '<activity><page><content>&lt;p&gt;Hallo&lt;/p&gt;</content></page></activity>',
        questions: '<questions><question><qtype>stack</qtype><questiontext>'
            '[[jsxgraph version="geheim"]][[/jsxgraph]]</questiontext></question></questions>')));

    test('without a code exception: refused, without its content, nothing sent to Moodle', () async {
      final f = _Freigaben(Protokoll(), true);
      await expectLater(
        Codeausnahme.angeboten(() => aufruf(f)),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(
          contains('Archiv abgelehnt, nichts hochgeladen'),
          contains('questions.xml: STACK-Frage lädt von außen (1)'),
          contains(codeAusnahmeHinweis),
          isNot(contains('geheim')),
        ))),
      );
      expect(f.warnungen, isEmpty);
      expect(moodle.zugriffe, 0);
    });

    test('with a code exception: the teacher is asked, and only a yes goes on to Moodle', () async {
      for (final yes in [false, true]) {
        final f = _Freigaben(Protokoll(), yes);
        await expectLater(
          Codeausnahme.mit('Die Frage soll unverändert mit', 'wiederherstellen_datei', f, (_) => aufruf(f)),
          throwsA(isA<MoodleFehler>().having(
              (e) => e.meldung, 'meldung', yes ? contains('core_course_get_enrolled_courses_by_timeline_classification') : contains('Abgelehnt'))),
        );
        final finding = f.warnungen.single.befunde.single;
        expect(finding.regel, CodeRegel.stackLoads);
        expect(finding.risiken, isNotEmpty);
        expect(moodle.zugriffe, yes ? greaterThan(0) : 0);
      }
    });
  });

  test('nicht auf Code geprüft bleibt hart, auch mit Codeausnahme: keine Codewarnung, nichts an Moodle', () async {
    // Nicht lesbar und mit Schlüsselwort: Die App kann nicht sagen, ob Code darin steht.
    File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_mbz(seite: '<activity><page><content><script></activity>'));
    final f = _Freigaben(Protokoll(), true);
    await expectLater(
      Codeausnahme.mit('Das Element braucht Vollbild für den Editor', 'wiederherstellen_datei', f, (_) => aufruf(f)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(
        contains('Archiv abgelehnt, nichts hochgeladen: Das Archiv enthält Code'),
        contains('nicht auf Code geprüft'),
      ))),
    );
    expect(f.warnungen, isEmpty);
    expect(moodle.zugriffe, 0);
  });

  group('external backup with a learning package (SCORM)', () {
    setUp(() => File(p.join(ordner.path, 'sicherung.mbz')).writeAsBytesSync(_scormMbz()));

    test('without a code exception: refused, naming the rule, nothing sent to Moodle', () async {
      final f = _Freigaben(Protokoll(), true);
      await expectLater(
        Codeausnahme.angeboten(() => aufruf(f)),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(
          contains('activities/scorm_7: Lernpaket mit Code (SCORM)'),
          contains(codeAusnahmeHinweis),
        ))),
      );
      expect(f.warnungen, isEmpty);
      expect(moodle.zugriffe, 0);
    });

    test('with a code exception: the code warning comes first, and only a yes goes on to Moodle', () async {
      for (final yes in [false, true]) {
        final f = _Freigaben(Protokoll(), yes);
        await expectLater(
          Codeausnahme.mit('The package belongs to this lesson', 'wiederherstellen_datei', f, (_) => aufruf(f)),
          throwsA(isA<MoodleFehler>()),
        );
        expect(f.warnungen.single.befunde.single.regel, CodeRegel.lernpaket);
        expect(moodle.zugriffe, yes ? greaterThan(0) : 0);
      }
    });
  });
}
