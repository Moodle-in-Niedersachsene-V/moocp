// Ein eingebundener Name darf nie aus dateien/ hinausführen: `..%2F..%2Fx` in
// einer Adresse wird von dateiname() zu `../../x` entschlüsselt, und die App
// läse (und lüde hoch), was dort liegt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/lokale_datei.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:path/path.dart' as p;

Matcher get _abgebrochen => throwsA(
  isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(contains('Abgebrochen, nichts geschrieben'), contains('kein einfacher Dateiname'))),
);

void main() {
  late Directory wurzel;
  late String quelle;

  setUp(() {
    wurzel = Directory.systemTemp.createTempSync('lokale_datei_');
    quelle = p.join(wurzel.path, 'quelle');
    Directory(p.join(quelle, 'dateien')).createSync(recursive: true);
    File(p.join(wurzel.path, 'geheim.json')).writeAsStringSync('GEHEIM');
  });
  tearDown(() => wurzel.deleteSync(recursive: true));

  final namen = ['..', '.', '', '../geheim.json', '..\\geheim.json', 'a/b.png', 'C:\\x.png', 'c:x.png', 'x.png:strom', 'a\u0000b.png'];

  group('lokalerPfad (Namen aus Moodle oder einer Sicherungsdatei)', () {
    test('Unterordner aus einfachen Namen bleiben im Ordner', () {
      expect(istEinfacherPfad('/unter/Bild Größe.png'), isTrue);
      expect(lokalerPfad(quelle, 'bereiche/files/unter/a.pdf'), p.join(quelle, 'bereiche', 'files', 'unter', 'a.pdf'));
    });

    for (final r in ['../geheim.json', 'bereiche/../../geheim.json', 'dateien/..\\geheim.json', 'dateien/C:x', '', '/', 'a/./b']) {
      test('lehnt „$r" ab, ohne etwas zu lesen oder zu schreiben', () {
        expect(istEinfacherPfad(r), isFalse);
        expect(
          () => lokalerPfad(quelle, r),
          throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('kein Pfad aus einfachen Namen'))),
        );
      });
    }
  });

  group('lokaleDatei', () {
    for (final n in namen) {
      test('lehnt ${n.replaceAll('\u0000', r'\0')} ab', () {
        expect(() => lokaleDatei(p.join(quelle, 'dateien'), n), _abgebrochen);
      });
    }

    test('eine Verknüpfung nach außen wird abgelehnt', () {
      final link = Link(p.join(quelle, 'dateien', 'l.png'));
      try {
        link.createSync(p.join(wurzel.path, 'geheim.json'));
      } on FileSystemException catch (e) {
        markTestSkipped('Verknüpfung nicht anlegbar: ${e.message}');
        return;
      }
      expect(() => lokaleDatei(p.join(quelle, 'dateien'), 'l.png'), _abgebrochen);
    });
  });

  /// Legt eine Verknüpfung (unter Windows eine Junction) auf einen Ordner an;
  /// null, wenn das System es nicht erlaubt.
  Link? ordnerLink(String pfad, String ziel) {
    try {
      return Link(pfad)..createSync(ziel);
    } on FileSystemException catch (e) {
      markTestSkipped('Verknüpfung nicht anlegbar: ${e.message}');
      return null;
    }
  }

  group('Verknüpfungen auf Ordner', () {
    late String aussen;

    setUp(() {
      aussen = p.join(wurzel.path, 'aussen');
      Directory(aussen).createSync();
      File(p.join(aussen, 'bild.png')).writeAsStringSync('AUSSEN');
    });

    test('dateien/ selbst als Verknüpfung nach außen: der Weg über elementeVorbereiten und quelleLesen ist zu', () async {
      Directory(p.join(quelle, 'dateien')).deleteSync();
      if (ordnerLink(p.join(quelle, 'dateien'), aussen) == null) return;
      File(p.join(quelle, 'content_editor.html')).writeAsStringSync('<p><img src="@@PLUGINFILE@@/bild.png" alt="x"></p>');
      await expectLater(quelleLesen(quelle, kopf: '<!-- k -->'), _abgebrochen);
    });

    test('lokalerPfad: Verknüpfung als Zwischenordner wird abgelehnt, auch für neue Dateien darunter', () {
      if (ordnerLink(p.join(quelle, 'bereiche'), aussen) == null) return;
      expect(() => lokalerPfad(quelle, 'bereiche/files/neu.txt'), throwsA(isA<MoodleFehler>()));
      expect(() => lokalerPfad(quelle, 'bereiche/bild.png'), throwsA(isA<MoodleFehler>()));
    });
  });

  group('Windows-Namen mit eingesetztem System', () {

    test('Windows nimmt gewöhnliche Namen, auch ähnliche wie Gerätenamen', () {
      for (final n in ['Bild Größe 1.png', 'CONTROL.txt', 'COM10.txt', 'NULL', 'x.con']) {
        expect(istEinfacherDateiname(n, windows: true), isTrue, reason: n);
      }
    });

    test('Überall gesperrt: Doppelpunkt und Trennzeichen', () {
      for (final w in [true, false]) {
        for (final n in ['a:b', 'a/b', r'a\b', '..']) {
          expect(istEinfacherDateiname(n, windows: w), isFalse, reason: '$n $w');
        }
      }
    });
  });

  group('über %2F und %5C im Quelltext', () {
    for (final adresse in ['..%2Fgeheim.json', '..%2F..%2Fgeheim.json', '..%5Cgeheim.json']) {
      final html = '<p><img src="@@PLUGINFILE@@/$adresse" alt="x"></p>';

      test('quelleLesen bricht ab: $adresse', () async {
        File(p.join(quelle, 'content_editor.html')).writeAsStringSync(html);
        await expectLater(quelleLesen(quelle, kopf: '<!-- k -->'), _abgebrochen);
      });

    }

    test('quelleLesen: Name mit Leerzeichen, Umlaut und %20 wird gelesen', () async {
      File(p.join(quelle, 'dateien', 'Bild Größe.png')).writeAsBytesSync([1, 2, 3]);
      File(p.join(quelle, 'content_editor.html')).writeAsStringSync(
        '<p><img src="@@PLUGINFILE@@/Bild%20Gr%C3%B6%C3%9Fe.png" alt="x"></p>',
      );
      final r = await quelleLesen(quelle, kopf: '<!-- k -->');
      expect(r.dateien['Bild Größe.png'], [1, 2, 3]);
    });
  });
}
