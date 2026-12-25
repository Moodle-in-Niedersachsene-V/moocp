// Offline prüfbar: Fragen-XML bauen und prüfen, Export lesen, Test auswerten.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/moodle/frage_ersetzen.dart';
import 'package:moocp/moodle/fragen_xml.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/test.dart';
import 'package:path/path.dart' as p;

const _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><title>Probe</title>'
    '<desc>Ein Punkt</desc><circle cx="5" cy="5" r="2"/></svg>';

Map<String, Object?> _stackFrage() => {
      'name': 'ZZ Ohmsches Gesetz',
      'fragetext': '<p>R = 100 Ω, U = 5 V. I in mA? [[input:ans1]] [[validation:ans1]]</p>',
      'variablen': 'R:100; U:5; I:U/R*1000;',
      'eingaben': [
        {'name': 'ans1', 'typ': 'numerical', 'tans': 'I'}
      ],
      'prts': [
        {
          'name': 'prt1',
          'knoten': [
            {
              'test': 'NumRelative',
              'sans': 'ans1',
              'tans': 'I',
              'optionen': '0.01',
              'wahr': {'punkte': 1},
              'falsch': {'punkte': 0, 'feedback': '<p>Einheiten prüfen.</p>'},
            }
          ]
        }
      ],
      'tests': [
        {
          'beschreibung': 'richtig',
          'eingaben': {'ans1': '50'},
          'erwartet': {
            'prt1': {'punkte': 1, 'abzug': 0, 'hinweis': 'prt1-1-T'}
          }
        }
      ],
    };

void main() {
  test('STACK bauen: Pflichtelemente, Knoten 0-basiert, besteht die Prüfung', () {
    final xml = quizXml([stackXml(_stackFrage(), version: '2026010500')]);
    expect(xml, contains('<stackversion><text>2026010500</text></stackversion>'));
    expect(xml, contains('<forbidfloat>0</forbidfloat>'));
    expect(xml, contains('<name>0</name>'), reason: 'sichtbarer Knoten 1 ist im XML 0');
    expect(xml, contains('<truenextnode>-1</truenextnode>'));
    expect(xml, contains('<trueanswernote>prt1-1-T</trueanswernote>'));
    final fragen = fragenXmlPruefen(xml).fragen;
    expect(fragen.single.typ, 'stack');
  });

  test('STACK bauen verweigert: ohne Tests, ohne Platzhalter, Knoten 0', () {
    expect(() => stackXml({..._stackFrage(), 'tests': []}, version: '1'), throwsA(isA<MoodleFehler>()));
    final zufall = {..._stackFrage(), 'variablen': 'k : rand([2,3,5]); R : 100*k;'};
    expect(() => stackXml(zufall, version: '1'), throwsA(isA<MoodleFehler>()), reason: 'rand() ohne hinweis');
    expect(stackXml({...zufall, 'hinweis': 'k={@k@}'}, version: '1'), contains('k={@k@}'));
    expect(() => stackXml({..._stackFrage(), 'fragetext': '<p>ohne Feld</p>'}, version: '1'),
        throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains('[[input:ans1]]'))));
    final f = _stackFrage();
    ((f['prts'] as List).first as Map)['knoten'] = [
      {'nr': 0, 'sans': 'ans1', 'tans': 'I'}
    ];
    expect(() => stackXml(f, version: '1'), throwsA(isA<MoodleFehler>()));
  });

  test('STACK: [[validation:…]] für jede Eingabe, Auswahllisten ohne Anzeige der Validierung', () {
    final auswahl = {
      ..._stackFrage(),
      'fragetext': '<p>[[input:ans1]] [[validation:ans1]] [[input:ans2]] [[validation:ans2]]</p>',
      'eingaben': [
        {'name': 'ans1', 'typ': 'numerical', 'tans': 'I'},
        {'name': 'ans2', 'typ': 'dropdown', 'tans': '[[4,true],[2,false]]'},
      ],
    };
    final xml = quizXml([stackXml(auswahl, version: '1')]);
    expect(RegExp('<showvalidation>(.)</showvalidation>').allMatches(xml).map((m) => m[1]), ['1', '0']);
    fragenXmlPruefen(xml);
    // Eine ausdrückliche Angabe gilt weiter.
    final eingaben = [
      for (final e in auswahl['eingaben'] as List) {...e as Map, 'showvalidation': 2}
    ];
    expect(stackXml({...auswahl, 'eingaben': eingaben}, version: '1'), isNot(contains('<showvalidation>0')));

    // Gemessen: Ohne den Platzhalter importiert Moodle, aber das Formular
    // lehnt jede spätere Änderung ab -- auch bei Auswahllisten und showvalidation 0.
    for (final ohne in ['[[validation:ans1]]', '[[validation:ans2]]']) {
      final f = {...auswahl, 'fragetext': (auswahl['fragetext'] as String).replaceFirst(ohne, '')};
      expect(() => fragenXmlPruefen(quizXml([stackXml(f, version: '1')])),
          throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains(ohne))));
    }
  });

  test('STACK mit Zeichnung: gebundene Eingabe verborgen, ohne Prüfanzeige, Musterantwort nicht angezeigt', () {
    Map<String, Object?> frage({String attribute = ' input-ref-ans2="ans2Ref"', Map<String, Object?> ans2 = const {}}) => {
          ..._stackFrage(),
          'fragetext': '<p>I in mA? [[input:ans1]] [[validation:ans1]]</p><p>Ziehe P auf den Arbeitspunkt.</p>'
              '[[jsxgraph$attribute]]\nvar board = JXG.JSXGraph.initBoard(divid, {axis: true});\n'
              "var p = board.create('point', [1, 1]);\nstack_jxg.bind_point(ans2Ref, p);\n[[/jsxgraph]]",
          'eingaben': [
            {'name': 'ans1', 'typ': 'numerical', 'tans': 'I'},
            {'name': 'ans2', 'typ': 'algebraic', 'tans': '[5,50]', 'gebunden': true, ...ans2},
          ],
        };
    final xml = quizXml([stackXml(frage(), version: '1')]);
    expect(xml, contains('<div class="d-none">[[input:ans2]] [[validation:ans2]]</div>'));
    expect(RegExp('<showvalidation>(.)</showvalidation>').allMatches(xml).map((m) => m[1]), ['1', '0']);
    expect(RegExp('<options>([^<]*)</options>').allMatches(xml).map((m) => m[1]), ['', 'hideanswer,allowempty']);
    expect(xml, isNot(contains('<mustverify>1')));
    fragenXmlPruefen(xml);
    // Eine ausdrückliche Angabe gilt weiter.
    expect(stackXml(frage(ans2: {'options': 'allowempty'}), version: '1'), contains('<options>allowempty</options>'));

    void verweigert(Map<String, Object?> f, String text) => expect(() => stackXml(f, version: '1'),
        throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains(text))), reason: text);
    verweigert(frage(attribute: ''), 'kein [[jsxgraph input-ref-ans2');
    verweigert(frage(attribute: ' input-ref-ans3="x"'), 'input-ref-ans3');
    verweigert(frage(ans2: {'typ': 'numerical'}), 'braucht typ algebraic');
    final mitPlatzhalter = frage();
    mitPlatzhalter['fragetext'] = '${mitPlatzhalter['fragetext']}<p>[[input:ans2]] [[validation:ans2]]</p>';
    verweigert(mitPlatzhalter, 'setzt stack_xml die Platzhalter selbst');

    // Was von außen lädt, kommt nicht durch die Prüfung vor dem Import.
    expect(() => fragenXmlPruefen(quizXml([stackXml(frage(attribute: ' input-ref-ans2="r" version="cdn"'), version: '1')])),
        throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains('fremden Rechner'))));
    final xmlHand = xml.replaceFirst('input-ref-ans2="ans2Ref"', 'input-ref-ans2="ans2Ref" input-ref-ans9="x"');
    expect(() => fragenXmlPruefen(xmlHand),
        throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains('input-ref-ans9'))));

    // Eingabenamen mit Großbuchstaben bindet STACK wie geschrieben.
    final gross = quizXml([stackXml(frage(attribute: ' input-ref-ansG="ans2Ref"', ans2: {'name': 'ansG'}), version: '1')]);
    expect(gross, contains('<div class="d-none">[[input:ansG]] [[validation:ansG]]</div>'));
    fragenXmlPruefen(gross);
    verweigert(frage(attribute: ' input-ref-ansg="ans2Ref"', ans2: {'name': 'ansG'}), 'input-ref-ansg');
  });

  test('STACK: Teile ohne Antwort -- allowempty nur mit Knoten für EMPTYANSWER, Abzug je Zweig', () {
    Map<String, Object?> frage(List<Map<String, Object?>> knoten, {String optionen = 'allowempty'}) => {
          ..._stackFrage(),
          'eingaben': [
            {'name': 'ans1', 'typ': 'numerical', 'tans': 'I', 'options': optionen}
          ],
          'prts': [
            {'name': 'prt1', 'knoten': knoten}
          ],
        };
    final leer = {
      'test': 'AlgEquiv',
      'sans': 'ans1',
      'tans': 'EMPTYANSWER',
      'wahr': {'punkte': 0, 'abzug': 0, 'feedback': '<p>Nicht bearbeitet.</p>'},
      'falsch': {'weiter': 2},
    };
    final rechnen = {'nr': 2, 'test': 'NumRelative', 'sans': 'ans1', 'tans': 'I', 'optionen': '0.01'};
    final xml = stackXml(frage([leer, rechnen]), version: '1');
    expect(xml, contains('<truepenalty>0</truepenalty>'));
    // Der Leer-Knoten ist immer leise, der Rechenknoten nicht.
    expect(RegExp('<quiet>(.)</quiet>').allMatches(xml).map((m) => m[1]), ['1', '0']);
    expect(xml, contains('<falsepenalty></falsepenalty>'), reason: 'ohne Angabe der Abzug der Frage');
    fragenXmlPruefen(quizXml([xml]));
    // Ohne den Knoten liefe der Baum mit EMPTYANSWER in den Rechentest.
    expect(() => stackXml(frage([rechnen..remove('nr')]), version: '1'),
        throwsA(predicate((e) => e is MoodleFehler && e.meldung.contains('prt1 prüft das nicht'))));
    // Ohne allowempty braucht es ihn nicht.
    stackXml(frage([rechnen], optionen: ''), version: '1');
  });

  test('STACK: Einheiten tippt man mit Leerzeichen -- units setzt Sterne selbst', () {
    final f = {
      ..._stackFrage(),
      'eingaben': [
        {'name': 'ans1', 'typ': 'units', 'tans': 'ta'}
      ],
    };
    expect(stackXml(f, version: '1'), contains('<insertstars>4</insertstars>'));
    expect(stackXml(_stackFrage(), version: '1'), contains('<insertstars>0</insertstars>'));
  });

  test('CodeRunner bauen verweigert, was still danebenginge', () {
    final gut = {
      'name': 'ZZ Summe',
      'fragetext': '<p>Schreibe summe(a, b).</p>',
      'typ': 'python3',
      'musterloesung': 'def summe(a, b):\n    return a + b',
      'tests': [
        {'code': 'print(summe(2, 3))', 'erwartet': '5'}
      ],
    };
    final xml = quizXml([coderunnerXml(gut)]);
    expect(xml, contains('<prototypetype>0</prototypetype>'));
    expect(xml, contains('<validateonsave>1</validateonsave>'));
    fragenXmlPruefen(xml);
    expect(() => coderunnerXml({...gut, 'musterloesung': ''}), throwsA(isA<MoodleFehler>()));
    expect(() => coderunnerXml({...gut, 'tests': []}), throwsA(isA<MoodleFehler>()));
    expect(
        () => coderunnerXml({
              ...gut,
              'tests': [
                {'code': 'print(1)'}
              ]
            }),
        throwsA(isA<MoodleFehler>()));
    expect(() => coderunnerXml({...gut, 'typ': 'sql'}), throwsA(predicate((e) => '$e'.contains('.db'))));
  });

  test('Prüfung vor dem Import: Typen, ordering, doppelte Sachnummern', () {
    String q(String typ, String inhalt, {String name = 'ZZ Frage', String idn = ''}) =>
        '<question type="$typ"><name><text>$name</text></name><questiontext format="html"><text>x</text>'
        '</questiontext><idnumber>$idn</idnumber>$inhalt</question>';
    // Jeder Typ geht zur Rundlaufprobe (E38); es gibt keine Liste gemessener Typen mehr.
    expect(fragenXmlPruefen(quizXml([q('ddmarker', '')])).fragen.single.typ, 'ddmarker');
    expect(fragenXmlPruefen(quizXml([q('formulas', '')])).fragen.single.typ, 'formulas');
    expect(() => fragenXmlPruefen(quizXml([q('ordering', '<layouttype>1</layouttype>')])),
        throwsA(predicate((e) => '$e'.contains('shownumcorrect') && '$e'.contains('Namen'))));
    expect(() => fragenXmlPruefen(quizXml([q('truefalse', '', idn: 'A1'), q('truefalse', '', name: 'ZZ B', idn: 'A1')])),
        throwsA(predicate((e) => '$e'.contains('mehrfach'))));
    final ok = fragenXmlPruefen(quizXml(['<question type="category"><category><text>x</text></category></question>',
      q('truefalse', '', idn: 'A1')])).fragen;
    expect(ok.single.idnummer, 'A1');
  });

  group('Code check of the question XML', () {
    List<CodeRegel> rules(String type, String fields) => [
          for (final b in fragenXmlPruefen(quizXml([
            '<question type="$type"><name><text>ZZ &lt;script&gt;-Element</text></name>$fields</question>',
          ])).code)
            b.regel,
        ];
    const script = '<text><![CDATA[<script>x()</script>]]></text>';

    test('every text is read as HTML, whatever its format says', () {
      for (final format in ['', ' format="html"', ' format="moodle_auto_format"', ' format="markdown"', ' format="zz"']) {
        expect(rules('multichoice', '<questiontext$format>$script</questiontext>'), [CodeRegel.codeImText],
            reason: format);
        expect(rules('multichoice', '<answer fraction="100"$format>$script</answer>'), [CodeRegel.codeImText],
            reason: format);
      }
      expect(rules('gapfill', '<questiontext format="plain_text">$script</questiontext>'), [CodeRegel.codeImText],
          reason: 'only the core types are known to follow plain_text');
    });

    test('texts that Moodle shows escaped may name a tag', () {
      expect(rules('essay', '<questiontext format="plain_text">$script</questiontext>'), isEmpty);
      expect(rules('shortanswer', '<answer fraction="100" format="moodle_auto_format">$script</answer>'), isEmpty);
      expect(rules('shortanswer', '<answer fraction="100"><text>a</text><feedback>$script</feedback></answer>'),
          [CodeRegel.codeImText]);
      String tests(String columns) => '<resultcolumns>$columns</resultcolumns><answer>x</answer>'
          '<prototypetype>0</prototypetype><validateonsave>1</validateonsave>'
          '<testcases><testcase><expected>$script</expected></testcase></testcases>';
      expect(rules('coderunner', tests('')), isEmpty);
      expect(rules('coderunner', tests('[["Soll", "expected", "%h"]]')), [CodeRegel.codeImText]);
    });

    test('the code of a drawing is not read as HTML in a STACK question only', () {
      const drawing = '<questiontext format="html"><text><![CDATA[[[jsxgraph]]<script>x()</script>'
          '<iframe sandbox="allow-scripts" src="https://moodle.schule.example/pluginfile.php/1/w.html"></iframe>'
          '[[/jsxgraph]]]]></text></questiontext>';
      final stack = quizXml([stackXml(_stackFrage(), version: '1')]);
      const code = '[[jsxgraph]]<script>x()</script>[[/jsxgraph]]';
      final withDrawing = stack.replaceFirst('[[input:ans1]]', '[[input:ans1]]$code');
      expect(withDrawing, isNot(stack));
      expect(fragenXmlPruefen(withDrawing).code, isEmpty);
      expect(fragenXmlPruefen(stack.replaceFirst('[[input:ans1]]', '[[input:ans1]]<script>x()</script>')).code.single.regel,
          CodeRegel.codeImText);
      for (final type in ['shortanswer', 'multichoice']) {
        expect(() => rules(type, drawing), throwsA(predicate((e) => '$e'.contains('w.html'))), reason: 'the element counts');
        expect(rules(type, '<questiontext><text><![CDATA[$code]]></text></questiontext>'), [CodeRegel.codeImText]);
      }
    });

    test('a file named only in the drawing of a STACK question is no element', () {
      const drawing = '[[jsxgraph]]<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>[[/jsxgraph]]';
      final file = '<file name="w.html" path="/" encoding="base64">${base64Encode(utf8.encode('<p>ZZ</p>'))}</file>';
      final stack = quizXml([stackXml(_stackFrage(), version: '1')])
          .replaceFirst('[[input:ans1]]', '[[input:ans1]]$drawing')
          .replaceFirst('</questiontext>', '$file</questiontext>');
      expect(stack, allOf(contains(drawing), contains(file)));
      expect(fragenXmlPruefen(stack).code, isEmpty);
      expect(() => rules('essay', '<questiontext><text><![CDATA[$drawing]]></text>$file</questiontext>'),
          throwsA(predicate((e) => '$e'.contains('braucht den Kopf der App'))));
    });

    test('choices of matching and gapselect may name a tag, those of ddwtos may not', () {
      String matching(String text, String answer) =>
          '<subquestion format="html">$text<answer>$answer</answer></subquestion>';
      expect(rules('matching', matching('<text>a</text>', script)), isEmpty);
      expect(rules('matching', matching(script, '<text>a</text>')), [CodeRegel.codeImText]);
      String gaps(String choice) =>
          '<questiontext format="html"><text>[[1]]</text></questiontext><$choice>$script<group>1</group></$choice>';
      expect(rules('gapselect', gaps('selectoption')), isEmpty);
      expect(rules('ddwtos', gaps('dragbox')), [CodeRegel.codeImText]);
    });

    test('Maxima code of a STACK question: a comparison is no tag, a matrix no block', () {
      for (final maxima in [
        '/* n<m, so only one root */ ta: x>1;',
        'if a<b then one: 1 else two: 2; if c>d then three: 3;',
        'm: [[style, 1], [include, 2]];',
      ]) {
        final question = _stackFrage()..['variablen'] = maxima;
        ((question['prts']! as List).first as Map)['feedbackvariablen'] = maxima;
        final xml = quizXml([stackXml(question, version: '1')]);
        expect(RegExp(r'<(question|feedback)variables><text>[^<]+</text>').allMatches(xml), hasLength(2));
        expect(fragenXmlPruefen(xml).code, isEmpty, reason: maxima);
      }
    });

    test('a STACK question loads nothing from outside in any text, with or without format', () {
      final stack = quizXml([stackXml(_stackFrage(), version: '1')]);
      final changed = stack.replaceFirst('</question>',
          '<hint><text>[[geogebra]][[/geogebra]]</text></hint></question>');
      expect(() => fragenXmlPruefen(changed), throwsA(predicate((e) => '$e'.contains('[[geogebra]]'))));
    });
  });

  test('Zeichnung aus dateien/ wird eingebettet und geprüft', () {
    final ordner = Directory.systemTemp.createTempSync('moocp');
    try {
      File(p.join(ordner.path, 'zz-punkt.svg')).writeAsStringSync(_svg);
      final xml = quizXml([
        '<question type="description"><name><text>ZZ Bild</text></name><questiontext format="html">'
            '<text><![CDATA[<p><img src="@@PLUGINFILE@@/zz-punkt.svg" alt="Ein Punkt"></p>]]></text></questiontext></question>'
      ]);
      final fertig = fragenXmlPruefen(xml, dateiordner: ordner.path).xml;
      expect(fertig, contains('<file name="zz-punkt.svg" path="/" encoding="base64">'));
      expect(() => fragenXmlPruefen(xml.replaceAll('zz-punkt', 'fehlt'), dateiordner: ordner.path),
          throwsA(predicate((e) => '$e'.contains('fehlt'))));
    } finally {
      ordner.deleteSync(recursive: true);
    }
  });

  test('SVG mit <script> aus dateien/: kein harter Fehler, sondern Befund dokumentdatei', () {
    final ordner = Directory.systemTemp.createTempSync('moocp');
    try {
      const mitSkript = '<svg xmlns="http://www.w3.org/2000/svg"><title>T</title><desc>D</desc><script>los()</script></svg>';
      expect(zeichnungPruefen('zz-punkt.svg', mitSkript), '');
      expect(zeichnungPruefen('Zz.svg', mitSkript), contains('Dateiname'));
      expect(zeichnungPruefen('zz-punkt.svg', mitSkript.replaceAll('xmlns="http://www.w3.org/2000/svg"', '')),
          contains('xmlns'));
      expect(zeichnungPruefen('zz-punkt.svg', mitSkript.replaceAll('<desc>D</desc>', '')), contains('title'));
      expect(zeichnungPruefen('zz-punkt.svg', mitSkript.replaceAll('<script>', '<image href="https://x.example/a.png"/><script>')),
          contains('externer Verweis'));
      File(p.join(ordner.path, 'zz-punkt.svg')).writeAsStringSync(mitSkript);
      final xml = quizXml([
        '<question type="description"><name><text>ZZ Bild</text></name><questiontext format="html">'
            '<text><![CDATA[<p><img src="@@PLUGINFILE@@/zz-punkt.svg" alt="Ein Punkt"></p>]]></text></questiontext></question>'
      ]);
      final r = fragenXmlPruefen(xml, dateiordner: ordner.path);
      expect(r.code.single.regel, CodeRegel.dokumentdatei);
      expect(r.code.single.zeile, contains('zz-punkt.svg'));
      // Die Werkzeuge ohne code_ausnahme (stack_xml, coderunner_xml) betten sie über _zeichnungen ein und
      // brechen an der Schranke ab: derselbe Befund im gebauten XML.
      final gut = {
        'name': 'ZZ Summe',
        'fragetext': '<p>Schreibe summe(a, b).</p>',
        'typ': 'python3',
        'musterloesung': 'def summe(a, b):\n    return a + b',
        'tests': [
          {'code': 'print(summe(2, 3))', 'erwartet': '5'}
        ],
        'zeichnungen': [
          {'name': 'zz-punkt.svg'}
        ],
      };
      final gebaut = quizXml([coderunnerXml(gut, dateien: {'zz-punkt.svg': utf8.encode(mitSkript)})]);
      expect(fragenXmlPruefen(gebaut).code.single.regel, CodeRegel.dokumentdatei);
    } finally {
      ordner.deleteSync(recursive: true);
    }
  });

  test('Export lesen: questionid aus dem Kommentar, Typnamen, Antworten', () {
    final fragen = fragenAusXml('''<?xml version="1.0" encoding="UTF-8"?>
<quiz>
<!-- question: 0  -->
  <question type="category"><category><text>\$course\$/Standard</text></category></question>
<!-- question: 5011  -->
  <question type="matching"><name><text>ZZ Zuordnen</text></name>
    <questiontext format="html"><text><![CDATA[<p>Ordne zu.</p>]]></text></questiontext>
    <defaultgrade>2.0000000</defaultgrade><idnumber>LS2-A1</idnumber><hidden>0</hidden></question>
<!-- question: 5012  -->
  <question type="multichoice"><name><text>ZZ Wahl</text></name>
    <questiontext format="html"><text>Welche?</text></questiontext><defaultgrade>1</defaultgrade>
    <answer fraction="100"><text>a</text></answer><answer fraction="0"><text>b</text></answer></question>
</quiz>''');
    expect(fragen.map((f) => '${f.id} ${f.typ} ${f.idnummer} ${f.antworten}/${f.richtig}').toList(),
        ['5011 match LS2-A1 0/0', '5012 multichoice null 2/1']);
  });

  test('Test auswerten: Seiten, Plätze, Summe, Beste Bewertung, Befunde', () {
    const seite = '''<html><body><script>M.cfg = {"courseId":43,"contextid":7};</script>
<div data-quizid="9"><script>var x = {"quizid":"77"};</script>
<ul><li class="pagenumber" id="page-1">Seite 1</li>
<li class="activity slot qtype_multichoice" id="slot-501"><span class="activityname">ZZ Wahl</span>
<a href="/question/bank/editquestion/question.php?cmid=5002&id=5012">bearbeiten</a><span class="instancemaxmark">1,00</span></li>
<li class="activity slot qtype_truefalse" id="slot-502"><span class="activityname">ZZ Ja/Nein</span><span class="instancemaxmark">0,00</span></li>
<li class="pagenumber" id="page-2">Seite 2</li>
<li class="activity slot qtype_description" id="slot-503"><span class="activityname">ZZ Hinweis</span><span class="instancemaxmark">0,00</span></li>
</ul><p>Summe der Punkte: 1,00</p><input name="maxgrade" value="10,00"></div></body></html>''';
    final t = testAuswerten(9532, seite);
    expect(t.quizid, 77);
    expect(t.kurs, 43);
    expect(t.seiten, 2);
    expect([for (final x in t.plaetze) '${x.slotid}:${x.seite}:${x.punkte}:${x.frage}'],
        ['501:1:1.0:5012', '502:1:0.0:null', '503:2:0.0:null']);
    expect(t.proSeite, 2);
    expect(t.befunde().join('\n'), allOf(contains('weicht'), contains('1 Frage(n) mit 0 Punkten')));
  });

  test('Ersetzen: Sachnummer nur in der Frage geleert, nicht in der Kategorie', () {
    const xml = '<?xml version="1.0" encoding="UTF-8"?><quiz>'
        '<question type="category"><category><text>top</text></category><idnumber>et-01</idnumber></question>'
        '<question type="truefalse"><name><text>ZZ Ja</text></name>'
        '<questiontext format="html"><text><![CDATA[<p>Ja?</p>]]></text></questiontext>'
        '<idnumber>et-01</idnumber></question></quiz>';
    final aus = ohneSachnummer(xml, 'et-01');
    expect(fragenAusXml(aus).single.idnummer, isNull);
    expect(aus, contains('<idnumber>et-01</idnumber></question><question type="truefalse">'));
    expect(aus, contains('<![CDATA[<p>Ja?</p>]]>'));
    expect(ohneSachnummer(xml, 'andere'), contains('</questiontext><idnumber>et-01</idnumber>'));
  });
}
