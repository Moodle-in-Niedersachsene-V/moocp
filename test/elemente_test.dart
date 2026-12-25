// Interaktive Elemente (lib/moodle/elemente.dart): der Kopf, den die App
// setzt, die Prüfung der Elementdatei und die Grenze für Code im Text.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moocp/codewarnung.dart';
import 'package:moocp/moodle/auswertung.dart';
import 'package:moocp/moodle/elemente.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/fragen_xml.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/wiki.dart' show wikiRahmenMeldung;
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';

final _instanz = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
final _kopf = elementKopf(_instanz, stylesheet: '/theme/styles.php/boost/17_1/all');

const _element = '''<!DOCTYPE html>
<html lang="de">
<head>
<title>Würfel</title>
<style>.flaeche { display: grid; }</style>
</head>
<body>
<button type="button" class="btn btn-primary" id="w">Würfeln</button>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle cx="5" cy="5" r="2"/></svg>
<script>
document.getElementById('w').addEventListener('click', function () {
  var k = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
  var r = document.body.getBoundingClientRect(); if (r.top < 0) {}
});
</script>
</body>
</html>
''';

void main() {
  group('Kopf', () {
    test('sperrt alles außer dem eigenen Moodle und hält offen geöffnete Dateien an', () {
      expect(_kopf, contains("default-src 'none'"));
      expect(_kopf, contains("style-src 'unsafe-inline' https://moodle.schule.example"));
      expect(_kopf, contains("form-action 'none'"));
      expect(_kopf, contains('<plaintext hidden>'));
      expect(_kopf, contains('href="https://moodle.schule.example/theme/styles.php/boost/17_1/all"'));
      expect(elementKopf(_instanz), isNot(contains('<link')));
    });

    test('ohne <head> oder mit etwas davor: abgewiesen', () {
      expect(() => mitKopf('<p>Nur ein Absatz</p>', _kopf), throwsA(isA<MoodleFehler>()));
      expect(() => mitKopf('<script>x()</script><html><head></head></html>', _kopf), throwsA(isA<MoodleFehler>()));
      expect(mitKopf('<!-- Kommentar --><!DOCTYPE html><html lang="de"><head></head></html>', _kopf),
          contains(kopfAnfang));
    });
  });

  group('Elementdatei', () {
    test('ein gewöhnliches Element: SVG-Namensraum, Koordinaten, Bootstrap -- kein Befund', () {
      expect(elementFehler(_element), isEmpty);
      expect(elementFehler(mitKopf(_element, _kopf)), isEmpty, reason: 'der Kopf der App zählt nicht');
    });

    test('Laden, Senden, Speichern, die Moodle-Seite: gemeldet', () {
      String mit(String code) => _element.replaceFirst('</script>', '$code\n</script>');
      expect(elementFehler(mit("fetch('/x');")), [contains('fetch')]);
      expect(elementFehler(mit("new XMLHttpRequest();")), [contains('XMLHttpRequest')]);
      expect(elementFehler(mit("localStorage.setItem('a', 1);")), [contains('Speichern im Browser')]);
      expect(elementFehler(mit('var c = document.cookie;')), [contains('Speichern im Browser')]);
      expect(elementFehler(mit('parent.document.title;')), [contains('Moodle-Seite')]);
      expect(elementFehler(mit("img.src = 'https://bilder.example/a.png';")), [contains('Adresse')]);
      expect(elementFehler(_element.replaceFirst('<title>', '<link rel="stylesheet" href="//cdn.example/a.css"><title>')),
          [contains('Adresse')]);
      expect(elementFehler(_element.replaceFirst('<title>', '<script src="bibliothek.js"></script><title>')),
          [contains('Nachgeladenes Skript')]);
      expect(elementFehler(_element.replaceFirst('<body>', '<body><iframe src="a.html"></iframe>')),
          [contains('Rahmen')]);
      expect(elementFehler(_element.replaceFirst('<title>', '<meta http-equiv="refresh" content="0"><title>')),
          [contains('http-equiv')]);
    });

    test('Wörter wie im Code, aber als Text: kein Befund; im Skript schon', () {
      expect(
          elementFehler(_element.replaceFirst(
              '<body>', '<body><p>We import goods. The box is on top. Ask a parent. Der Wert steht im localStorage.</p>')),
          isEmpty);
      String mit(String code) => _element.replaceFirst('</script>', '$code\n</script>');
      expect(elementFehler(mit("import('x.js');")), [contains('import')]);
      expect(elementFehler(mit('top.location;')), [contains('Moodle-Seite')]);
      expect(elementFehler(_element.replaceFirst('<button ', '<button onclick="parent.alert(1)" ')),
          [contains('Moodle-Seite')], reason: 'auch im Ereignis-Attribut');
    });
  });

  group('Code im Text eines Felds', () {
    test('Stellen: <script>, Ereignis-Attribute, javascript: und srcdoc', () {
      final s = skriptstellen('<p onclick="x()">a</p><script>y()</script><a href=" javascript:z()">b</a>'
          '<iframe srcdoc="&lt;p&gt;c&lt;/p&gt;"></iframe><p>onclick= ist hier nur Text</p>');
      expect(s, hasLength(4));
      expect(skriptstellen('<p>Ein Skript über JavaScript</p><img src="a.png" alt="">'), isEmpty);
      expect(skriptstellen('[[jsxgraph]]if (a<b && onclick=1) {}[[/jsxgraph]]', feldart: Feldart.stackQuestion), isEmpty,
          reason: 'Code einer STACK-Zeichnung ist kein HTML');
      expect(skriptstellen('<svg><set attributeName="onmouseover" to="x()"/></svg>'), hasLength(1),
          reason: 'eine SVG-Animation, die ein Ereignis-Attribut setzt');
    });

    List<CodeBefund> befunde(Map<String, String> felder,
            {Map<String, String> alt = const {}, Feldart feldart = Feldart.kursinhalt}) =>
        codeImTextBefunde(felder, alt: alt, feldart: feldart);

    test('neuer Code ist ein Befund, was schon in Moodle stand, darf bleiben', () {
      const alt = '<p>Text</p><script src="https://moodle.schule.example/lib/h5p/js/h5p-resizer.js"></script>';
      expect(befunde({'page': '$alt<p>mehr Text</p>'}, alt: {'page': alt}), isEmpty);
      final neu = befunde({'page': '$alt<script>neu()</script>'}, alt: {'page': alt});
      expect(neu.single.regel, CodeRegel.codeImText);
      expect(neu.single.zeile, startsWith('page.html: '));
      expect(neu.single.zeile, contains('<script>neu()'));
      expect(befunde({'page': '<button onclick="los()">Los</button>'}).single.regel, CodeRegel.codeImText);
      expect(befunde({'page': '<iframe sandbox="allow-scripts" srcdoc="x"></iframe>'}).single.regel, CodeRegel.codeImText);
      expect(codeImTextBefunde({'k': '<script>x()</script>'}, ort: (k) => 'Feld $k').single.zeile, startsWith('Feld k: '));
    });

    test('Element-Rahmen: nur mit sandbox="allow-scripts"', () {
      const gut = '<iframe sandbox="allow-scripts" title="Würfel" src="@@PLUGINFILE@@/wuerfel.html" height="300">'
          '</iframe>';
      expect(befunde({'page': gut}), isEmpty);
      for (final schlecht in [
        '<iframe title="Würfel" src="@@PLUGINFILE@@/wuerfel.html"></iframe>',
        '<iframe sandbox="allow-scripts allow-same-origin" src="@@PLUGINFILE@@/wuerfel.html"></iframe>',
        '<iframe sandbox="allow-scripts allow-top-navigation" src="@@PLUGINFILE@@/wuerfel.html"></iframe>',
        '<iframe sandbox="allow-scripts" allow="fullscreen; clipboard-write" src="@@PLUGINFILE@@/wuerfel.html"></iframe>',
        '<iframe sandbox="allow-scripts" allowfullscreen src="@@PLUGINFILE@@/wuerfel.html"></iframe>',
      ]) {
        final b = befunde({'page': schlecht});
        expect(b.single.regel, CodeRegel.rahmen, reason: schlecht);
        expect(b.single.eigeneRisiken, isNotEmpty, reason: schlecht);
      }
      // Was schon in Moodle stand, bleibt (E17).
      const alt = '<iframe sandbox="allow-scripts" allowfullscreen src="@@PLUGINFILE@@/wuerfel.html"></iframe>';
      expect(befunde({'page': '<p>neu</p>$alt'}, alt: {'page': alt}), isEmpty);
      // Ein Video vom fremden Rechner ist kein Element (das prüft die Auswertung als Einbettung).
      expect(elementRahmen('<iframe src="https://video.example/v/1"></iframe>'), isEmpty);
      expect(elementRahmen('<iframe sandbox="allow-scripts" src="https://moodle.schule.example/draftfile.php/5/user/'
              'draft/7/wuerfel.html"></iframe>')
          .single
          .datei, 'wuerfel.html');
    });

    test('only in a STACK question the code of a drawing is not read as HTML', () {
      const script = '<p>a</p>[[jsxgraph]]<script>x()</script>[[/jsxgraph]]';
      const frame = '[[jsxgraph]]<iframe src="@@PLUGINFILE@@/w.html"></iframe>[[/jsxgraph]]';
      List<CodeRegel> rules(String html, Feldart kind, {String old = ''}) =>
          [for (final b in befunde({'q': html}, alt: {'q': old}, feldart: kind)) b.regel];

      expect(rules('$script$frame', Feldart.stackQuestion), isEmpty);
      expect(rules('$script$frame', Feldart.kursinhalt), [CodeRegel.codeImText, CodeRegel.rahmen]);
      expect(rules('$script$frame', Feldart.frage), [CodeRegel.codeImText, CodeRegel.elementInFrage, CodeRegel.rahmen]);
      for (final kind in [Feldart.kursinhalt, Feldart.frage]) {
        expect(rules('<p>neu</p>$script$frame', kind, old: '$script$frame'), isEmpty, reason: 'was there before');
      }
      final counted = codeImText('$script$frame');
      expect((counted.code, counted.offeneRahmen), (1, 1));
      final drawing = codeImText('$script$frame', feldart: Feldart.stackQuestion);
      expect((drawing.code, drawing.offeneRahmen), (0, 0));
    });

    test('a STACK question follows the other rules for questions, and its old text is read the same way', () {
      const script = '<script>x()</script>';
      const frame = '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>';
      final b = befunde({'q': '$script$frame'}, feldart: Feldart.stackQuestion);
      expect(b.map((x) => x.regel), [CodeRegel.codeImText, CodeRegel.elementInFrage]);
      expect(b.first.risiken.join(' '), contains('bei jedem Versuch'));
      final moved = befunde({'q': '$script$frame'},
          alt: {'q': '[[jsxgraph]]$script$frame[[/jsxgraph]]'}, feldart: Feldart.stackQuestion);
      expect(moved.map((x) => x.regel), [CodeRegel.codeImText, CodeRegel.elementInFrage]);
    });

    test('the kind of a question follows its type; unknown or missing is no STACK question', () {
      expect(Feldart.ofQuestion('stack'), Feldart.stackQuestion);
      for (final type in ['shortanswer', 'multichoice', '', null]) {
        expect(Feldart.ofQuestion(type), Feldart.frage, reason: '$type');
      }
    });

    test('an unescaped less-than sign before ordinary words is no code', () {
      for (final text in [
        '<p>Für a<b, once more, only x>0</p>',
        'if a<b then one: 1 else two: 2; if c>d then three: 3;',
        'if (i<n && once) p->x = 1;',
        'Is a<b on the interval if c>d?',
        'x<y on= z>1',
        'if (a<b) on=1; else if (c>d) off=1;',
      ]) {
        for (final kind in Feldart.values) {
          expect(skriptstellen(text, feldart: kind), isEmpty, reason: text);
        }
      }
    });

    test('an event attribute counts with a value only', () {
      for (final html in ['<b onclick>a</b>', '<b onclick="">a</b>', '<b onclick=" ">a</b>', '<b on="x">a</b>']) {
        expect(skriptstellen(html), isEmpty, reason: html);
      }
      for (final html in ['<b onclick=x()>a</b>', '<b ONCLICK="x()">a</b>', '<svg/onload=x()>', '<b onclick="&#120;()">a</b>']) {
        expect(skriptstellen(html), hasLength(1), reason: html);
      }
    });

    test('an address is checked as the browser reads it', () {
      for (final address in ['&#106;avascript:x()', 'javas&#10;cript:x()', 'javas\ncript:x()']) {
        expect(befunde({'page': '<a href="$address">a</a>'}).single.regel, CodeRegel.codeImText, reason: address);
      }
      expect(befunde({'page': '<a href="https://moodle.schule.example/?a=1&amp;b=2">a &amp; b</a>'}), isEmpty);
    });

    test('Frage: Element ist ein Befund, Code im Text trägt das Frage-Risiko', () {
      const gut = '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/wuerfel.html"></iframe>';
      final b = befunde({'questiontext': '$gut<script>x()</script>'}, feldart: Feldart.frage);
      expect(b.map((x) => x.regel), [CodeRegel.codeImText, CodeRegel.elementInFrage]);
      expect(b.first.risiken.join(' '), contains('bei jedem Versuch'));
      expect(b.last.zeile, contains('wuerfel.html -- in Fragen nicht vorgesehen'));
      // Ein offener Rahmen in einer Frage ist beides.
      final offen = befunde({'q': '<iframe sandbox="allow-scripts allow-same-origin" src="@@PLUGINFILE@@/w.html"></iframe>'},
          feldart: Feldart.frage);
      expect(offen.map((x) => x.regel), containsAll([CodeRegel.elementInFrage, CodeRegel.rahmen]));
      // Was schon stand, bleibt.
      expect(befunde({'q': gut}, alt: {'q': gut}, feldart: Feldart.frage), isEmpty);
    });

    test('Wiki: jeder Rahmen wird abgewiesen, Code im Text bleibt ein Befund', () {
      const gut = '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/wuerfel.html"></iframe>';
      expect(wikiRahmenMeldung('seite.html', '<p>Text</p>'), isNull);
      final m = wikiRahmenMeldung('seite.html', '<p>a</p>$gut<iframe src="about:blank"></iframe>')!;
      expect(m, startsWith('Abgebrochen, nichts geschrieben: Rahmen in einer Wikiseite.'));
      expect(m, contains('seite.html: <iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/wuerfel.html">'));
      expect(m, contains('about:blank'));
      expect(m, contains('Moodle entfernt jeden Rahmen'));
      expect(m, isNot(contains('keine eingebundenen Dateien')));
      expect(befunde({'seite': '<script>x()</script>'}).single.regel, CodeRegel.codeImText);
    });

    group('elementDateiRahmenBefunde: Datei hinter einem Rahmen, der schon in Moodle stand', () {
      const offen = '<iframe sandbox="allow-scripts allow-same-origin" src="@@PLUGINFILE@@/w.html"></iframe>';
      const zu = '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>';

      List<CodeBefund> befunde(String text, String alt, {Feldart feldart = Feldart.kursinhalt, Set<String> geaendert = const {'w.html'}}) =>
          elementDateiRahmenBefunde({'page': text}, geaendert, alt: {'page': alt}, feldart: feldart, ordner: 'cm-1');

      test('geänderte Datei hinter einem offenen Rahmen: Befund rahmen mit den Rechten des Rahmens', () {
        final b = befunde('<p>a</p>$offen', '<p>a</p>$offen').single;
        expect(b.regel, CodeRegel.rahmen);
        expect(b.zeile, 'cm-1/dateien/w.html: Datei hinter einem nicht abgeschotteten Rahmen neu oder geändert');
        expect(b.ordner, 'cm-1');
        expect(b.risiken.join(), contains('allow-same-origin'));
      });

      test('in einer Frage: geänderte Datei hinter jedem Rahmen ist ein Befund elementInFrage', () {
        expect(befunde(zu, zu, feldart: Feldart.frage).single.regel, CodeRegel.elementInFrage);
        expect(befunde(offen, offen, feldart: Feldart.frage).single.regel, CodeRegel.elementInFrage);
        expect(befunde('<p>neu</p>$zu', '', feldart: Feldart.frage), isEmpty, reason: 'meldet schon codeImTextBefunde');
        expect(befunde(zu, zu, feldart: Feldart.stackQuestion).single.regel, CodeRegel.elementInFrage);
      });

      test('a frame inside a drawing counts unless the question is a STACK question', () {
        const drawing = '[[jsxgraph]]$offen[[/jsxgraph]]';
        expect(befunde(drawing, drawing).single.regel, CodeRegel.rahmen);
        expect(befunde(drawing, drawing, feldart: Feldart.frage).single.regel, CodeRegel.elementInFrage);
        expect(befunde(drawing, drawing, feldart: Feldart.stackQuestion), isEmpty);
        expect(befunde(drawing, offen, feldart: Feldart.stackQuestion), isEmpty, reason: 'moved into the drawing');
        // Moved out of the drawing the frame is new, and codeImTextBefunde reports it.
        expect(befunde(offen, drawing, feldart: Feldart.stackQuestion), isEmpty);
      });
    });
  });

  group('Vorbereiten im Arbeitsordner', () {
    late Directory ordner;
    setUp(() => ordner = Directory.systemTemp.createTempSync('moocp_elemente_'));
    tearDown(() => ordner.deleteSync(recursive: true));

    void datei(String pfad, String text) {
      final f = File(p.join(ordner.path, pfad));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(text);
    }

    String lies(String pfad) => File(p.join(ordner.path, pfad)).readAsStringSync();
    const feld = {'page': '<p>Probier aus:</p><iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>'};

    test('setzt den Kopf in neue Dateien', () {
      datei('dateien/w.html', _element);
      expect(elementeVorbereiten(ordner.path, feld, _kopf), isEmpty);
      expect(lies('dateien/w.html'), mitKopf(_element, _kopf));
    });

    test('a file named only in the drawing of a STACK question is no element', () {
      final fields = {'q': '[[jsxgraph]]${feld['page']}[[/jsxgraph]]'};
      datei('dateien/w.html', _element);
      elementeVorbereiten(ordner.path, fields, _kopf, feldart: Feldart.stackQuestion);
      expect(lies('dateien/w.html'), _element);
      elementeVorbereiten(ordner.path, fields, _kopf, feldart: Feldart.frage);
      expect(lies('dateien/w.html'), mitKopf(_element, _kopf));
    });

    test('lässt Dateien, die sich gegen den Stand nicht geändert haben, wie sie sind', () {
      datei('dateien/w.html', _element);
      datei('.stand/dateien/w.html', _element);
      elementeVorbereiten(ordner.path, feld, _kopf, stand: p.join(ordner.path, '.stand'));
      expect(lies('dateien/w.html'), _element);
    });

    test('ein Element, das lädt, ist ein Befund, und der Kopf kommt trotzdem hinein', () {
      final schlecht = _element.replaceFirst('</script>', "fetch('/x');\n</script>");
      datei('dateien/w.html', schlecht);
      final b = elementeVorbereiten(ordner.path, feld, _kopf);
      expect(b, isNotEmpty);
      expect(b.every((x) => x.regel == CodeRegel.elementinhalt && x.zeile.startsWith('${p.basename(ordner.path)}/w.html: ')), isTrue);
      expect(lies('dateien/w.html'), mitKopf(schlecht, _kopf));
    });

    test('kein UTF-8: harter Fehler', () {
      File(p.join(ordner.path, 'dateien', 'w.html'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([0xff, 0xfe, 0x41]);
      expect(() => elementeVorbereiten(ordner.path, feld, _kopf), throwsA(isA<MoodleFehler>()));
    });

    test('Datei mit Code, die kein Element ist: abgewiesen, ob verlinkt oder im Dateibereich', () async {
      Matcher abgewiesen(String pfad) =>
          throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains(pfad)));
      datei('dateien/x.html', _element);
      datei('page.html', '<p><a href="@@PLUGINFILE@@/x.html">Seite</a></p>');
      await expectLater(quelleLesen(ordner.path, kopf: _kopf), abgewiesen('dateien/x.html'));
      // Als Element eingebunden, darf dieselbe Datei auch verlinkt sein: Der Kopf hält sie offen geöffnet an.
      datei('page.html', '${feld['page']!.replaceAll('w.html', 'x.html')}<p><a href="@@PLUGINFILE@@/x.html">x</a></p>');
      await quelleLesen(ordner.path, kopf: _kopf);
      datei('bereiche/files/y.svg', '<svg xmlns="http://www.w3.org/2000/svg" onload="los()"></svg>');
      await expectLater(quelleLesen(ordner.path, kopf: _kopf), abgewiesen('bereiche/files/y.svg'));
      datei('bereiche/files/y.svg', '<svg xmlns="http://www.w3.org/2000/svg"><circle r="2"/></svg>');
      datei('bereiche/files/z.html', '<!DOCTYPE html><html><head><title>Z</title></head><body><p>Nur Text</p></body></html>');
      await quelleLesen(ordner.path, kopf: _kopf);
    });
  });

  test('Code in Dateien, die der Browser als Dokument öffnet', () {
    List<String> code(String name, String text) => codeInDatei(name, utf8.encode(text));
    expect(code('a.html', _element), isNotEmpty);
    expect(code('a.svg', '<svg onload="x()"></svg>'), isNotEmpty);
    expect(code('a.xml', '<html xmlns="http://www.w3.org/1999/xhtml"><script>x()</script></html>'), isNotEmpty);
    expect(codeInDatei('a.svgz', gzip.encode(utf8.encode('<svg><script>x()</script></svg>'))), isNotEmpty);
    expect(code('a.html', '<p>Nur Text</p>'), isEmpty);
    expect(code('a.txt', '<script>x()</script>'), isEmpty, reason: 'öffnet der Browser nicht als Dokument');
  });

  group('Fragen-XML', () {
    String xml(String datei, [String? inhalt]) => quizXml([
          '<question type="cloze"><name><text>ZZ Frage</text></name><questiontext format="html">'
              '<text><![CDATA[<p><a href="@@PLUGINFILE@@/$datei">Blatt</a> {1:MULTICHOICE_V:=a~b}</p>]]></text>'
              '<file name="$datei" path="/" encoding="base64">${base64Encode(utf8.encode(inhalt ?? _element))}</file>'
              '</questiontext></question>'
        ]);

    test('keine Datei mit Code, auch keine, die schon im XML steht: ein Befund', () {
      final r = fragenXmlPruefen(xml('blatt.html'));
      expect(r.code.single.regel, CodeRegel.dokumentdatei);
      expect(r.code.single.zeile, contains('Datei blatt.html enthält Code'));
      expect(fragenXmlPruefen(xml('blatt.txt')).code, isEmpty);
    });

    test('Element in einer Frage: Kopf eingesetzt, von der Dateiprüfung ausgenommen', () {
      String mitRahmen(String element) => quizXml([
            '<question type="cloze"><name><text>ZZ Frage</text></name><questiontext format="html">'
                '<text><![CDATA[<p>{1:MULTICHOICE_V:=a~b}</p><iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>]]></text>'
                '<file name="w.html" path="/" encoding="base64">${base64Encode(utf8.encode(element))}</file>'
                '</questiontext></question>'
          ]);
      final r = fragenXmlPruefen(mitRahmen(_element), kopf: _kopf);
      expect(r.code.map((b) => b.regel), [CodeRegel.elementInFrage]);
      final drin = RegExp(r'base64">([^<]+)</file>').firstMatch(r.xml)!.group(1)!;
      expect(utf8.decode(base64Decode(drin)), mitKopf(_element, _kopf));
      // Ein Element, das lädt, ist zusätzlich ein Befund.
      final schlecht = _element.replaceFirst('</script>', "fetch('/x');\n</script>");
      expect(fragenXmlPruefen(mitRahmen(schlecht), kopf: _kopf).code.map((b) => b.regel),
          containsAll([CodeRegel.elementInFrage, CodeRegel.elementinhalt]));
      // Ohne Kopf ist es ein harter Fehler.
      expect(() => fragenXmlPruefen(mitRahmen(_element)),
          throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('braucht den Kopf der App'))));
      expect(fragenCodeMeldung(r.code), startsWith('Nicht importiert, nichts hochgeladen:\n- '));
    });
  });

  group('Auswertung beim Lesen', () {
    test('Element, offener Rahmen, leerer Rahmen, srcdoc und Code im Text werden genannt', () {
      final a = feldAuswerten(
          'page',
          '<p>a</p><iframe sandbox="allow-scripts" title="W" src="@@PLUGINFILE@@/w.html"></iframe>'
              '<iframe title="X" src="@@PLUGINFILE@@/x.html"></iframe>'
              '<p><iframe class="w-100" sandbox="allow-scripts"></iframe></p>'
              '<iframe srcdoc="&lt;p&gt;b&lt;/p&gt;"></iframe>'
              '<script>alt()</script>',
          instanz: _instanz);
      expect(a.elemente, ['w.html', 'x.html']);
      final z = a.befunde.zeilen.join('\n');
      expect(z, contains('x.html'));
      expect(z, contains('Rahmen nicht abgeschottet'));
      expect(z, contains('leerer Rahmen'));
      expect(z, contains('srcdoc'));
      expect(z, contains('[Skript] <script>alt()'));
      expect(z, isNot(contains('w.html')));
    });

    test('Elementdatei ohne Kopf der App: Befund nur, wenn ein Rahmen sie einbindet', () {
      final d = dateiAuswerten('w.html', Uint8List.fromList(utf8.encode(_element)));
      expect(d.format, 'HTML');
      final felder = [
        feldAuswerten('page', '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>', instanz: _instanz)
      ];
      expect(uebersichtText(felder, {'w.html': d}), contains('ohne den Kopf der App'));
      expect(uebersichtText(felder, {'w.html': d}), contains('als interaktives Element eingebunden'));
      final verlinkt = [feldAuswerten('page', '<a href="@@PLUGINFILE@@/w.html">Seite</a>', instanz: _instanz)];
      expect(uebersichtText(verlinkt, {'w.html': d}), isNot(contains('ohne den Kopf der App')));
      expect(uebersichtText(verlinkt, {'w.html': d}), contains('enthält Code und ist kein Element'),
          reason: 'verlinkt läuft sie ohne Rahmen');
      expect(uebersichtText(felder, {'w.html': d}), isNot(contains('kein Element')));
    });
  });

  for (final b in basispfade) {
    group(unterBasispfad(b), () {
      final i = instanzUnter(b);

      test('Kopf: Stylesheet der Seite unter der Instanz, CSP nur mit der Herkunft', () {
        const stylesheet = '/theme/styles.php/boost/17_1/all';
        final doc = html_parser
            .parse('<html><head><link rel="stylesheet" href="$rechner$b$stylesheet"></head></html>');
        final kopf = elementKopf(i, stylesheet: themeStylesheetIn(doc, i));
        expect(kopf, contains('href="$rechner$b$stylesheet"'));
        // Die CSP nennt eine Herkunft, keinen Pfad (E22, E40); ihr erstes Ziel
        // ist bei Schriften und Bildern `data:`.
        for (final muster in [
          r"style-src 'unsafe-inline' (\S+);",
          r'font-src data: (\S+);',
          r'img-src data: (\S+);',
        ]) {
          expect(RegExp(muster).firstMatch(kopf)?.group(1), rechner, reason: muster);
        }
      });
    });
  }
}
