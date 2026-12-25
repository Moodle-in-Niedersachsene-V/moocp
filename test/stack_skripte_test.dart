// Offline prüfbar: Skriptblöcke in STACK-Fragen -- nur [[jsxgraph]] mit der
// JSXGraph-Version, die STACK mitbringt, und nichts, was nachlädt.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/auswertung.dart';
import 'package:moocp/moodle/elemente.dart' show Feldart;
import 'package:moocp/moodle/formeln.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/stack_skripte.dart';

String _block(String code, [String attribute = ' input-ref-ans1="ans1Ref" width="400px"']) =>
    '<p>Ziehe den Punkt.</p>[[jsxgraph$attribute]]\n$code\n[[/jsxgraph]]';

const _zeichnung = '''
var board = JXG.JSXGraph.initBoard(divid, {boundingbox: [-1, 5, 5, -1], axis: true, showCopyright: false});
// Kommentar: der Punkt wird an ans1 gebunden
var p = board.create('point', [{#x0#}, {#y0#}], {name: 'P', snapToGrid: true});
for (var i = 0; i < 3; i++) { board.create('point', [i, 0], {fixed: true}); }
board.create('text', [1, 4, '\\\\(f(x) = {@f@}\\\\)'], {useMathJax: true});
stack_jxg.bind_point(ans1Ref, p);
''';

void main() {
  test('Erlaubt: [[jsxgraph]] ohne fremde Quelle, auch mit version="local" und style', () {
    expect(stackSkriptFehler(_block(_zeichnung)), isEmpty);
    expect(stackSkriptFehler(_block(_zeichnung, ' version="local" style="empty"')), isEmpty);
    // Andere STACK-Blöcke laden nichts.
    expect(stackSkriptFehler('[[if test="a>1"]]x[[/if]] [[input:ans1]] [[validation:ans1]] [[reveal input="a"]]'),
        isEmpty);
  });

  test('Abgewiesen: Versionen von fremden Rechnern und eigene Adressen', () {
    for (final a in [
      ' version="cdn"',
      ' version="1.12.2"',
      ' Version="cdn"',
      ' overridejs="https://x.example/j.js"',
      " overrideCSS='a.css'",
    ]) {
      expect(stackSkriptFehler(_block(_zeichnung, a)), [contains('fremden Rechner')], reason: a);
    }
  });

  test('Abgewiesen: Blöcke, die laden oder ausführen', () {
    for (final b in ['iframe', 'javascript', 'script', 'style', 'geogebra', 'parsons', 'include']) {
      expect(stackSkriptFehler('<p>x</p>[[$b src="a"]]y[[/$b]]'), [contains('[[$b]]')], reason: b);
      expect(stackSkriptFehler('[[ ${b.toUpperCase()} ]]'), isNotEmpty, reason: b);
    }
  });

  test('Abgewiesen: Adressen und Netzzugriffe im Code', () {
    for (final c in [
      "board.create('image', ['https://bilder.example/a.png', [0, 0], [1, 1]]);",
      "var u = '//cdn.example/x.js';",
      "import x from 'mod.js';",
      "const m = await import('mod.js');",
      "fetch('daten.json');",
      'var r = new XMLHttpRequest();',
      "var w = new WebSocket('wss://x');",
      "navigator.sendBeacon('/x', 'y');",
    ]) {
      expect(stackSkriptFehler(_block(c)), isNotEmpty, reason: c);
    }
    // Ein Kommentar mit // ist keine Adresse, ein Wort mit „import" kein import.
    expect(stackSkriptFehler(_block('// wichtig\nvar important = 1; // https fehlt hier')), isEmpty);
  });

  test('Bindungen: die Eingaben aus input-ref-…', () {
    expect(jsxgraphEingaben(_block(_zeichnung, ' input-ref-ans1="a" input-ref-ans2=\'b\'')), {'ans1', 'ans2'});
    expect(jsxgraphEingaben('[[jsxgraph]]x[[/jsxgraph]]'), isEmpty);
    // Groß und Klein wie in STACK: input-ref-ansG bindet ansG; ein anders
    // geschriebenes Präfix bindet dort nichts.
    expect(jsxgraphEingaben(_block(_zeichnung, ' input-ref-ansG="g" Input-Ref-ans2="b"')), {'ansG'});
  });

  test('Der Code ist kein Text: keine Formelfehler, keine Befunde aus dem Code', () {
    final html = _block('$_zeichnung var s = "\\\\(a"; if (a < b) { }');
    expect(ohneJsxgraphCode(html), '<p>Ziehe den Punkt.</p>[[jsxgraph input-ref-ans1="ans1Ref" width="400px"]][[/jsxgraph]]');
    expect(formelFehler(html), isEmpty);
    // Dieselbe Zeile als Text wäre ein Fehler.
    expect(formelFehler(r'<p>var s = "\(a";</p>'), isNotEmpty);
    final instanz = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
    final a = feldAuswerten('questiontext', html, instanz: instanz, feldart: Feldart.stackQuestion);
    expect(a.befunde.zeilen, isEmpty);
    final b = feldAuswerten('questiontext', _block(_zeichnung, ' version="cdn"'),
        instanz: instanz, feldart: Feldart.stackQuestion);
    expect(b.befunde.zeilen, [contains('[Skript]')]);
  });

  test('the reading report reads the code of a drawing as HTML except in a STACK question', () {
    final instanz = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
    final html = _block('<script>x()</script>');
    expect(feldAuswerten('page', html, instanz: instanz).befunde.zeilen, [contains('ohne Abschottung')]);
    expect(feldAuswerten('questiontext', html, instanz: instanz, feldart: Feldart.stackQuestion).befunde.zeilen, isEmpty);
    expect(feldAuswerten('questiontext', html, instanz: instanz, feldart: Feldart.frage).befunde.zeilen,
        [contains('ohne Abschottung')]);
    const element = '[[jsxgraph]]<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>[[/jsxgraph]]';
    expect(feldAuswerten('page', element, instanz: instanz).elemente, ['w.html']);
    expect(feldAuswerten('q', element, instanz: instanz, feldart: Feldart.stackQuestion).elemente, isEmpty);
  });

  test('blocks are found as the pattern of a whole block finds them', () {
    final whole = RegExp(r'\[\[\s*jsxgraph\b([^\]]*)\]\]([\s\S]*?)\[\[\s*/\s*jsxgraph\s*\]\]');
    const parts = ['[[jsxgraph]]', '[[jsxgraph a="1"]]', '[[/jsxgraph]]', '[[ / jsxgraph ]]', '[[jsxgraph', ']', ']]', 'x'];
    for (var n = 0; n < 8 * 8 * 8 * 8 * 8; n++) {
      final text = [for (var k = n, i = 0; i < 5; i++, k ~/= 8) parts[k % 8]].join();
      expect(ohneJsxgraphCode(text), text.replaceAllMapped(whole, (m) => '[[jsxgraph${m.group(1)}]][[/jsxgraph]]'),
          reason: text);
      expect([for (final b in jsxgraphBloecke(text)) b.code], [for (final m in whole.allMatches(text)) m.group(2)],
          reason: text);
    }
  });

  test('many opening markers without a closing one stay as they are', () {
    for (final marker in ['[[jsxgraph]]', '[[jsxgraph']) {
      final text = marker * 200000;
      expect(ohneJsxgraphCode(text), text);
      expect(ohneJsxgraphCode('[[/jsxgraph]]$text'), '[[/jsxgraph]]$text');
    }
  });

  test('Vor dem Schreiben: bricht mit allen Fundstellen ab', () {
    stackSkriptePruefen({'questiontext': _block(_zeichnung)});
    expect(
        () => stackSkriptePruefen({
              'questiontext': _block(_zeichnung, ' version="cdn"'),
              'generalfeedback': '[[geogebra]][[/geogebra]]',
            }),
        throwsA(predicate((e) =>
            e is MoodleFehler &&
            e.meldung.contains('questiontext.html') &&
            e.meldung.contains('generalfeedback.html') &&
            e.meldung.contains('nichts geschrieben'))));
  });
}
