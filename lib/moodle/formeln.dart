// Formelfehler: Stellen im HTML, an denen MathJax eine LaTeX-Formel nicht
// oder falsch setzen würde. Die Regeln stehen für die KI in
// skills/gemeinsam/html.md („Formeln"); dasselbe prüft lernsituation_pruefen
// am Entwurf (lernsituation_pruefung.dart), mit denselben Regeln aus formelBlockPruefen.
//
// Ein Formelfehler ist ein Syntaxfehler, kein Schönheitsfehler: Die
// Lernenden sehen kaputten Text. Deshalb bricht jedes Schreiben ab, dessen
// HTML einen enthält (formelnPruefen), auch wenn er schon vorher in Moodle
// stand -- repariert wird er im Plan, nicht übergangen. Beim Lesen erscheint
// er als Befund.
//
// Was hier zählt, gemessen auf der Testinstanz:
//   - Ein rohes „<" in einer Formel hält der Browser für den Anfang eines
//     Tags. Aus „\(x<y\)" wurde „\(x", der Rest verschwand, nichts war
//     gesetzt. Moodle speichert das Zeichen unverändert; die Rückleseprobe
//     sieht deshalb keinen Unterschied. Im geparsten HTML zeigt es sich als
//     Formel ohne Ende.
//   - Einfache Dollarzeichen setzt Moodles MathJax nicht; „$E = mc^2$" bleibt
//     so stehen. Gemeldet wird nur, wenn zwischen ihnen ein LaTeX-Befehl
//     steht -- ein Preis wie „5 $ bis 10 $" ist kein Fehler.
//   - In <code> setzt MathJax nichts; dort darf LaTeX als Beispiel stehen.
//
// Geprüft wird je Block (Absatz, Zelle, Listenpunkt …): Anfang und Ende einer
// Formel müssen im selben Block stehen, und zwar im selben Textstück. Liegt
// ein Tag dazwischen (<strong>, <br>), steht HTML in der Formel. „\\" ist ein
// Zeilenumbruch in LaTeX, auch als „\\[4pt]" -- kein Formelanfang.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'moodle_antwort.dart';
import 'stack_skripte.dart';

/// Elemente, die einen neuen Block beginnen: Eine Formel darf nicht über
/// ihre Grenze reichen.
const Set<String> formelBloecke = {
  'p', 'div', 'li', 'ul', 'ol', 'dl', 'dt', 'dd', 'table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th', //
  'caption', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'figure', 'figcaption', 'section',
  'article', 'header', 'footer', 'aside', 'details', 'summary', 'hr', 'form', 'fieldset',
};

/// Elemente, deren Inhalt MathJax nicht setzt oder der kein Text ist.
const Set<String> formelAuslassen = {'code', 'pre', 'script', 'style', 'svg', 'math', 'textarea', 'select'};

/// Die Formelfehler eines HTML-Felds, je einer als Satz. Leer: in Ordnung.
List<String> formelFehler(String html) {
  final bloecke = <List<String>>[[]];
  void besuche(dom.Node n) {
    if (n is dom.Text) {
      bloecke.last.add(n.text);
      return;
    }
    if (n is dom.Element) {
      final tag = n.localName ?? '';
      if (formelAuslassen.contains(tag)) return;
      // Die SchuCu-Tabelle folgt ihrer Vorlage und wird nicht geprüft.
      if (tag == 'table' && n.classes.contains('lernsituation')) return;
      final block = formelBloecke.contains(tag);
      if (block) bloecke.add([]);
      for (final k in n.nodes) {
        besuche(k);
      }
      if (block) bloecke.add([]);
      return;
    }
    for (final k in n.nodes) {
      besuche(k);
    }
  }

  // Der Code einer STACK-Zeichnung ist kein Text (stack_skripte.dart).
  besuche(html_parser.parseFragment(ohneJsxgraphCode(html)));
  return [for (final b in bloecke) if (b.isNotEmpty) ...formelBlockPruefen(b).map(formelSatz)];
}

String _kurz(String s, [int n = 40]) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= n ? t : '${t.substring(0, n)}…';
}

/// Was an einer Formel nicht stimmt.
enum FormelArt { ohneEndeVorAnfang, endeOhneAnfang, htmlInFormel, ohneEnde, einfacheDollar }

/// Ein Formelfehler: die [art], die betroffene Stelle als [text] (ungekürzt)
/// und bei Anfang und Ende das fehlende oder überzählige Ende ([ende], `\)`
/// oder `\]`). Den Satz bildet der Aufrufer: [formelSatz] für das Schreiben;
/// die Prüfung von Entwürfen (`lernsituation_pruefen`) kürzt und
/// normalisiert den Text wie ihre Python-Vorlage und hat eigene Sätze.
typedef FormelBefund = ({FormelArt art, String text, String ende});

/// Der Satz zu einem Befund, wie ihn das Schreiben meldet.
String formelSatz(FormelBefund b) => switch (b.art) {
      FormelArt.ohneEndeVorAnfang =>
        'Formel ohne Ende: „${_kurz(b.text)}" -- vor dem nächsten Formelanfang fehlt ${b.ende}.',
      FormelArt.endeOhneAnfang => 'Formelende „${b.ende}" ohne Anfang: „${_kurz(b.text)}".',
      FormelArt.htmlInFormel => 'HTML in der Formel „${_kurz(b.text)}": Zwischen Anfang und Ende steht ein '
          'Tag. Hervorhebung und Zeilenumbruch macht LaTeX selbst.',
      FormelArt.ohneEnde => 'Formel ohne Ende: „${_kurz(b.text)}" -- ${b.ende} fehlt im selben '
          'Absatz. Steht ein rohes < darin? Als &lt; oder \\lt schreiben.',
      FormelArt.einfacheDollar =>
        r'LaTeX zwischen einfachen $ wird nicht gesetzt: „' '${_kurz(b.text)}' r'" -- \( … \) schreiben.',
    };

/// Prüft die Textstücke eines Blocks: die einzige Quelle der Formelregeln.
/// Ein Textstück endet an jedem Tag.
List<FormelBefund> formelBlockPruefen(List<String> stuecke) {
  final s = stuecke.join();
  // Zu jeder Stelle das Textstück, aus dem sie stammt.
  final stueck = <int>[];
  for (var i = 0; i < stuecke.length; i++) {
    stueck.addAll(List.filled(stuecke[i].length, i));
  }
  final aus = <FormelBefund>[];
  final ohneFormeln = StringBuffer();
  String? offen; // '(' oder '['
  var anfang = -1;
  var frei = 0; // ab hier Text außerhalb von Formeln
  var i = 0;
  while (i < s.length) {
    if (s[i] != r'\' || i + 1 >= s.length) {
      i++;
      continue;
    }
    final n = s[i + 1];
    if (n == '(' || n == '[') {
      if (offen != null) {
        aus.add((
          art: FormelArt.ohneEndeVorAnfang,
          text: s.substring(anfang, i),
          ende: offen == '(' ? r'\)' : r'\]',
        ));
      } else {
        ohneFormeln.write(s.substring(frei, i));
      }
      offen = n;
      anfang = i;
    } else if (n == ')' || n == ']') {
      final passt = (n == ')' && offen == '(') || (n == ']' && offen == '[');
      if (!passt) {
        aus.add((art: FormelArt.endeOhneAnfang, text: s.substring(i - (i < 30 ? i : 30), i + 2), ende: '\\$n'));
      } else if (stueck[anfang] != stueck[i + 1]) {
        aus.add((art: FormelArt.htmlInFormel, text: s.substring(anfang, i + 2), ende: ''));
      }
      if (passt) {
        offen = null;
        frei = i + 2;
      }
    }
    // Jeder andere Befehl, auch „\\" (Zeilenumbruch, „\\[4pt]") und „\$",
    // ist hier zu Ende.
    i += 2;
  }
  if (offen != null) {
    aus.add((art: FormelArt.ohneEnde, text: s.substring(anfang), ende: offen == '(' ? r'\)' : r'\]'));
  } else {
    ohneFormeln.write(s.substring(frei));
  }
  final dollar = RegExp(r'(?<![\\$])\$(?!\$)([^$]*?\\[A-Za-z]+[^$]*?)(?<![\\$])\$(?!\$)').firstMatch(ohneFormeln.toString());
  if (dollar != null) {
    aus.add((art: FormelArt.einfacheDollar, text: dollar.group(0)!, ende: ''));
  }
  return aus;
}

/// Bricht ab, wenn eines der Felder einen Formelfehler hat -- bevor etwas an
/// Moodle geht. [felder]: Feldname -> HTML.
void formelnPruefen(Map<String, String> felder) {
  final fehler = [
    for (final e in felder.entries)
      for (final f in formelFehler(e.value)) '${e.key}.html: $f'
  ];
  if (fehler.isEmpty) return;
  throw MoodleFehler('Abgebrochen, nichts geschrieben: Formelfehler, die Lernenden sähen kaputten Text.\n'
      '${fehler.map((f) => '  - $f').join('\n')}\n'
      'Erst beheben (Skill: references/html.md, „Formeln"). Stand der Fehler schon vorher in Moodle, gehört die '
      'Reparatur in den Plan.');
}
