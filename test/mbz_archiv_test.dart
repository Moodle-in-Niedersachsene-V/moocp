// Bounded, immutable .mbz archive reader and raw tar entry replacer (E29 #8, #10; A1).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/mbz_archiv.dart';
import 'package:path/path.dart' as p;

/// Builds a ustar 512-byte tar entry with padded content.
List<int> _tarEintrag(String name, List<int> inhalt, {int typ = 0x30, bool falscheSumme = false}) {
  final kopf = Uint8List(512);
  void schreibe(int von, String s) {
    final b = latin1.encode(s);
    kopf.setRange(von, von + b.length, b);
  }

  schreibe(0, name);
  schreibe(100, '0000644\u0000');
  schreibe(108, '0000000\u0000');
  schreibe(116, '0000000\u0000');
  schreibe(124, '${inhalt.length.toRadixString(8).padLeft(11, '0')}\u0000');
  schreibe(136, '00000000000\u0000');
  kopf[156] = typ;
  schreibe(257, 'ustar\u000000');
  kopf.fillRange(148, 156, 0x20);
  var summe = 0;
  for (final b in kopf) {
    summe += b;
  }
  if (falscheSumme) summe += 1;
  schreibe(148, '${summe.toRadixString(8).padLeft(6, '0')}\u0000 ');
  final daten = [...inhalt, ...List<int>.filled((512 - inhalt.length % 512) % 512, 0)];
  return [...kopf, ...daten];
}

Uint8List _mbz(List<List<int>> eintraege) {
  final tar = Uint8List.fromList([...eintraege.expand((e) => e), ...List<int>.filled(1024, 0)]);
  return Uint8List.fromList(gzip.encode(tar));
}

/// Reads raw tar entries (header + padded data) independently of MbzArchiv.
Map<String, List<int>> _rohEintraege(List<int> mbz) {
  final tar = gzip.decode(mbz);
  final result = <String, List<int>>{};
  var pos = 0;
  while (pos + 512 <= tar.length && tar[pos] != 0) {
    final name = latin1.decode(tar.sublist(pos, pos + 100).takeWhile((b) => b != 0).toList());
    final size = int.parse(latin1.decode(tar.sublist(pos + 124, pos + 135)).trim(), radix: 8);
    final end = pos + 512 + (size + 511) ~/ 512 * 512;
    result[name] = tar.sublist(pos, end);
    pos = end;
  }
  return result;
}

void main() {
  group('MbzArchiv.oeffnen: Grenzen, SHA-256 und Pfad-Traversal', () {
    test('öffnet ein gültiges .mbz-Archiv, indiziert XML-Dateien und prüft SHA-256', () {
      const backupXml = '<moodle_backup><information>'
          '<original_wwwroot>https://moodle.schule.example</original_wwwroot>'
          '<activities><activity><modulename>page</modulename><title>ZZ Seite</title>'
          '<directory>activities/page_1</directory></activity></activities>'
          '<settings><setting><activity>page_1</activity></setting></settings>'
          '</information></moodle_backup>';
      final bild = utf8.encode('PNG');
      final bildSha1 = sha1.convert(bild).toString();
      final bytes = _mbz([
        _tarEintrag('moodle_backup.xml', utf8.encode(backupXml)),
        _tarEintrag('activities/page_1/page.xml', utf8.encode('<page/>')),
        _tarEintrag('activities/page_1/inforef.xml', utf8.encode('<inforef><file><id>7</id></file></inforef>')),
        _tarEintrag(
          'files.xml',
          utf8.encode('<files><file id="7"><contenthash>$bildSha1</contenthash>'
              '<filename>bild.png</filename><filepath>/</filepath>'
              '<component>mod_page</component><filearea>content</filearea>'
              '<userid>99</userid><author>E. Mustermann</author></file></files>'),
        ),
        _tarEintrag('files/${bildSha1.substring(0, 2)}/$bildSha1', bild),
        _tarEintrag('questions.xml', utf8.encode('<question_categories/>')),
      ]);
      final digest = sha256.convert(bytes).toString();

      final archiv = MbzArchiv.oeffnen(bytes, erwarteterSha256: digest);

      expect(archiv.originalWwwroot, 'https://moodle.schule.example');
      expect(archiv.aktivitaeten, [(modul: 'page', titel: 'ZZ Seite', verzeichnis: 'activities/page_1')]);
      expect(archiv.aktivitaetsVerzeichnis(modul: 'page', titel: 'ZZ Seite'), 'activities/page_1');
      expect(archiv.inforefDateiIds('activities/page_1'), {'7'});
      expect(archiv.filesEintraege?.single.filename, 'bild.png');
      expect(archiv.inhaltsDatei(bildSha1), bild);
      expect(archiv.questionsXml, '<question_categories/>');
    });

    test('lehnt SHA-256-Abweichung ab', () {
      final bytes = _mbz([_tarEintrag('moodle_backup.xml', utf8.encode('<moodle_backup/>'))]);

      expect(
        () => MbzArchiv.oeffnen(bytes, erwarteterSha256: '0' * 64),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.sha256Abweichung)),
      );
    });

    test('lehnt Archive über der Größenobergrenze ab (E29 #8, Speicher und Datei)', () async {
      final bytes = _mbz([_tarEintrag('a.txt', utf8.encode('hallo'))]);
      expect(archivGrenzeStandard, 200 * 1024 * 1024);

      expect(
        () => MbzArchiv.oeffnen(bytes, maxBytes: bytes.length - 1),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.zuGross)),
      );

      final dir = await Directory.systemTemp.createTemp('mbz_archiv_test_');
      addTearDown(() => dir.delete(recursive: true));
      final datei = File(p.join(dir.path, 'gross.mbz'))..writeAsBytesSync(bytes);
      await expectLater(
        MbzArchiv.ausDatei(datei, maxBytes: bytes.length - 1),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.zuGross)),
      );
    });

    test('lehnt entpackte Inhalte über der Entpack-Obergrenze ab', () {
      final bytes = _mbz([_tarEintrag('big.bin', Uint8List(16 * 1024))]);

      expect(
        () => MbzArchiv.oeffnen(bytes, maxEntpackt: 4096),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.zuGross)),
      );
    });

    test('lehnt abgeschnittene gzip-Dateien über den RFC-1952-Trailer ab', () {
      final bytes = _mbz([_tarEintrag('moodle_backup.xml', utf8.encode('<moodle_backup/>'))]);
      final gekuerzt = Uint8List.sublistView(bytes, 0, bytes.length - 4);

      expect(
        () => MbzArchiv.oeffnen(gekuerzt),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.beschaedigt)),
      );
    });

    test('lehnt Pfad-Traversal und unsichere Aktivitätsverzeichnisse ab', () {
      for (final boese in ['../etc/passwd', '/abs/pfad.txt', r'a\b.txt']) {
        final bytes = _mbz([_tarEintrag(boese, utf8.encode('x'))]);
        expect(
          () => MbzArchiv.oeffnen(bytes),
          throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.pfadUnsicher)),
          reason: boese,
        );
      }

      // Unsafely pointing <directory> inside moodle_backup.xml must not resolve.
      final bytes = _mbz([
        _tarEintrag(
          'moodle_backup.xml',
          utf8.encode('<moodle_backup><activities><activity>'
              '<modulename>page</modulename><title>A</title><directory>../evil</directory>'
              '</activity></activities></moodle_backup>'),
        ),
      ]);
      final archiv = MbzArchiv.oeffnen(bytes);
      expect(archiv.aktivitaetsVerzeichnis(modul: 'page', titel: 'A'), isNull);
    });

    test('lehnt Archive mit zu vielen Einträgen ab', () {
      final bytes = _mbz([
        _tarEintrag('a.txt', utf8.encode('1')),
        _tarEintrag('b.txt', utf8.encode('2')),
        _tarEintrag('c.txt', utf8.encode('3')),
      ]);

      expect(
        () => MbzArchiv.oeffnen(bytes, maxEintraege: 2),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.zuVieleEintraege)),
      );
    });
  });

  group('MbzArchiv.tarEintraegeErsetzen', () {
    test('ersetzt nur getroffene Einträge und erhält alle übrigen byte-identisch (E29 #10)', () {
      final quelle = _mbz([
        _tarEintrag('moodle_backup.xml', utf8.encode('<moodle_backup/>')),
        _tarEintrag('badges.xml', utf8.encode('<badges><manual_awards><manual_award id="1"/></manual_awards></badges>')),
        _tarEintrag('files/ab/abcdef', List<int>.generate(700, (i) => i % 256)),
      ]);

      final neu = MbzArchiv.tarEintraegeErsetzen(
        quelle,
        (pfad, _) => pfad == 'badges.xml' ? Uint8List.fromList(utf8.encode('<badges><manual_awards/></badges>')) : null,
      );

      expect(neu, isNotNull);
      final vorher = _rohEintraege(quelle);
      final nachher = _rohEintraege(neu!);
      expect(nachher.keys.toList(), vorher.keys.toList());
      expect(nachher['moodle_backup.xml'], vorher['moodle_backup.xml']);
      expect(nachher['files/ab/abcdef'], vorher['files/ab/abcdef']);
      expect(MbzArchiv.oeffnen(neu).text('badges.xml'), '<badges><manual_awards/></badges>');
    });

    test('liefert null bei unverändertem Archiv und setzt Größen- und Pfadgrenzen durch', () {
      final quelle = _mbz([_tarEintrag('moodle_backup.xml', utf8.encode('<moodle_backup/>'))]);
      expect(MbzArchiv.tarEintraegeErsetzen(quelle, (_, _) => null), isNull);

      expect(
        () => MbzArchiv.tarEintraegeErsetzen(quelle, (_, _) => null, maxBytes: quelle.length - 1),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.zuGross)),
      );
      final traversal = _mbz([_tarEintrag('../evil.xml', utf8.encode('x'))]);
      expect(
        () => MbzArchiv.tarEintraegeErsetzen(traversal, (_, _) => null),
        throwsA(isA<MbzArchivFehler>().having((e) => e.art, 'art', MbzFehlerArt.pfadUnsicher)),
      );
    });
  });
}
