// Ein eingebundener Name darf nie aus dateien/ hinausführen: `..%2F..%2Fx` in
// einer Adresse wird von dateiname() zu `../../x` entschlüsselt, und die App
// läse (und lüde hoch), was dort liegt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/elemente.dart';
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

    test('einfache Namen mit Leerzeichen und Umlauten bleiben', () {
      expect(lokaleDatei(p.join(quelle, 'dateien'), 'Bild Größe 1.png'), p.join(quelle, 'dateien', 'Bild Größe 1.png'));
    });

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

  group('über %2F und %5C im Quelltext', () {
    for (final adresse in ['..%2Fgeheim.json', '..%2F..%2Fgeheim.json', '..%5Cgeheim.json']) {
      final html = '<p><img src="@@PLUGINFILE@@/$adresse" alt="x"></p>';

      test('quelleLesen bricht ab: $adresse', () async {
        File(p.join(quelle, 'content_editor.html')).writeAsStringSync(html);
        await expectLater(quelleLesen(quelle, kopf: '<!-- k -->'), _abgebrochen);
      });

      test('Element-Rahmen bricht ab: $adresse', () {
        final rahmen = '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/$adresse.html"></iframe>';
        File(p.join(wurzel.path, 'geheim.json.html')).writeAsStringSync('<p>x</p>');
        expect(() => elementeVorbereiten(quelle, {'page': rahmen}, '<!-- k -->'), _abgebrochen);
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
