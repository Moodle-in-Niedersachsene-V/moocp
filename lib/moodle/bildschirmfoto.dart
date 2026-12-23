// Werkzeug bildschirmfoto: wie eine Seite im Browser aussieht -- gesetzte
// Formeln, der Druck, eine Frage in der Vorschau. Damit prüft Claude, was es
// geschrieben hat, statt die Lehrkraft nachsehen zu lassen.
//
// Gerendert wird mit einem Browser ohne Fenster (gesteuerter_browser.dart):
// Wahl, Start über die Pipe, Wegwerf-Profil im Arbeitsordner und Aufräumen
// stehen dort. Nach jedem Bild -- gleich ob es gelang, verworfen wurde,
// scheiterte oder der Client abbrach -- sind Browser und Profil beseitigt.
//
// Schutz (A1) im Code, die Freigabe kommt obendrauf:
//   - Jede Anfrage des Browsers hält die App an, auch die abgeschotteter
//     Rahmen, und entscheidet (browser_entscheidung.dart, browserliste.dart).
//     Anfragen an Moodle stellt sie selbst (MoodleZugang.fuerBrowser, mit
//     Protokoll); der Browser bekommt nur die Antwort und nie das
//     Sitzungscookie. Als Seite lädt er nur die eine, die aufgenommen wird;
//     als Rahmen darin auch interaktive Elemente (elemente.dart), deren
//     Skriptfehler die Seite einsammelt.
//   - Nur Ansichten, die Inhalte zeigen und keine Personen, und davon nur
//     der Inhalt selbst ([_inhalt]) -- was auch die Textwerkzeuge liefern,
//     ohne Kopf, Navigation, Blöcke, Aktivitätskopf und, in der
//     Fragenvorschau, ohne Kommentare. Ein Wiki nur, wenn es die
//     Textwerkzeuge auch lesen (wiki.dart).
//   - Der Grund steht im Dialog; die Lehrkraft sieht jedes Bild und gibt es
//     frei, erst dann geht es an Claude. Ohne Freigabe wird es verworfen.
//   - Freigegebene Bilder gehen nur als PNG in den Arbeitsordner, die Antwort
//     nennt die Pfade. Kein Bild in der Antwort selbst (ImageContent oder
//     eingebettete Ressource, beides Base64 im JSON): Bionic gibt keines
//     davon ans Modell weiter (gemessen), Dateien öffnen kann jedes
//     KI-Werkzeug, mit dem die App arbeitet, und beides zugleich ließe das
//     Modell dasselbe Bild zweimal ansehen.
//
// Nebenwirkungen wie beim Ansehen im Browser: Moodle protokolliert den Aufruf
// unter dem eigenen Konto und setzt eventuell den Abschluss „angesehen"; die
// Fragenvorschau legt einen eigenen Vorschauversuch an.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import '../protokoll.dart';
import 'auswertung.dart' show kurz;
import 'browser_adapter.dart';
import 'browser_entscheidung.dart';
import 'formular_schreiben.dart';
import 'gesteuerter_browser.dart';
import 'instanzadresse.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import '../plattform/browser_art.dart';
import '../plattform/browser_start.dart';
import '../plattform/browser_suche.dart';
import 'wiki.dart';

/// Höchste Höhe eines Bilds. Längere Inhalte werden geteilt ([teilen]):
/// Claude verkleinert hohe Bilder, und Schrift wird dann unlesbar.
const double _teilhoehe = 1400;
const int _hoechstensTeile = 12;

/// So viel wiederholt der nächste Teil, wenn ein Element durchschnitten
/// werden muss, damit die Schnittkante in beiden Bildern zu sehen ist.
const double _ueberlappung = 100;

/// Ein Teil eines langen Inhalts, gemessen vom oberen Rand des Inhalts.
/// [zerschnitten]: Sein unterer Rand geht durch ein Element, das höher ist
/// als ein Teil; der nächste Teil beginnt dann [_ueberlappung] davor.
typedef Teil = ({double oben, double hoehe, bool zerschnitten});

/// Teilt einen Inhalt der Höhe [hoehe] in Teile von höchstens [hoechstens]
/// und schneidet nur, wo keine der [sperren] liegt -- Textzeilen, Bilder,
/// Formeln, Tabellenzeilen …, je (oben, unten): so tief wie möglich, und
/// lieber vor einem Element als hindurch, wenn es dann ganz in den nächsten
/// Teil passt. Nur ein Element, das höher ist als ein Teil, wird
/// durchschnitten, mit Überlappung. Ein Modell setzt eine zerschnittene
/// Zeile oder Formel nicht zuverlässig zusammen und hielte sie für kaputt;
/// ein einziges hohes Bild dagegen verkleinert es, bis nichts mehr lesbar ist.
List<Teil> teilen(
  double hoehe,
  List<(double, double)> sperren, {
  double hoechstens = _teilhoehe,
  double ueberlappung = _ueberlappung,
}) {
  final s = [
    for (final x in sperren)
      if (x.$2 > x.$1) x,
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  // Was sich überlappt, wird eine Sperre; was sich nur berührt, nicht --
  // zwischen zwei Zeilen darf geschnitten werden.
  final gesperrt = <(double, double)>[];
  for (final x in s) {
    if (gesperrt.isNotEmpty && x.$1 < gesperrt.last.$2) {
      gesperrt.last = (gesperrt.last.$1, math.max(gesperrt.last.$2, x.$2));
    } else {
      gesperrt.add(x);
    }
  }
  final teile = <Teil>[];
  var oben = 0.0;
  while (hoehe - oben > hoechstens) {
    final grenze = oben + hoechstens;
    final m = gesperrt.where((x) => x.$1 < grenze && grenze < x.$2).firstOrNull;
    if (m == null) {
      teile.add((oben: oben, hoehe: hoechstens, zerschnitten: false));
      oben = grenze;
    } else if (m.$1 - oben >= 1 &&
        (m.$2 - m.$1 <= hoechstens || m.$1 - oben >= hoechstens / 2)) {
      // Vor dem Element schneiden: Es passt ganz in den nächsten Teil, oder
      // es ist ohnehin zu hoch und beginnt erst in der unteren Hälfte.
      teile.add((oben: oben, hoehe: m.$1 - oben, zerschnitten: false));
      oben = m.$1;
    } else {
      teile.add((oben: oben, hoehe: hoechstens, zerschnitten: true));
      oben = grenze - ueberlappung;
    }
  }
  teile.add((oben: oben, hoehe: hoehe - oben, zerschnitten: false));
  return teile;
}

/// Der Grund, den die Lehrkraft im Dialog liest: ein Satz, was das Bild
/// prüfen soll. Er ist eine Angabe für ihre Entscheidung, keine Sicherung.
String grundPruefen(String? grund) {
  final g = (grund ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (g.isEmpty) {
    throw MoodleFehler(
      'Ohne Grund kein Bildschirmfoto: in einem Satz angeben, was das Bild prüfen soll (grund).',
    );
  }
  // Ein Wort wie „Testlauf" sagt der Lehrkraft nicht, wozu das Bild dient.
  // Die Meldung sagt, dass er zu knapp ist -- nicht „ohne Grund", das läse
  // das Modell als fehlenden Parameter.
  if (g.length < 10) {
    throw MoodleFehler(
      'Der Grund „$g" ist zu knapp; die Lehrkraft entscheidet danach, ob das Bild an dich geht. '
      'In einem Satz angeben, was das Bild prüfen soll (grund, ab 10 Zeichen), etwa „Prüfen, ob die Formeln auf '
      'Infoblatt 2 gesetzt werden".',
    );
  }
  if (g.length > 200) {
    throw MoodleFehler(
      'Der Grund hat ${g.length} Zeichen, höchstens 200 -- ein Satz genügt.',
    );
  }
  return g;
}

/// Wartet, bis MathJax fertig ist, und zählt die Formeln: gesetzt und als
/// Text stehen geblieben (ein Formelanfang, den MathJax nicht übernommen
/// hat; `code` zählt nicht). Der Filter legt EINE Hülle
/// (`.filter_mathjaxloader_equation`) um jedes Textfeld mit Formeln, nicht
/// um jede Formel; gezählt wird deshalb darin. Gesetzt: MathJax 3 macht aus
/// jeder Formel ein `mjx-container`, MathJax 2 hinterlässt je Formel ein
/// `script type="math/tex"`. Höchstens 30 s.
const String _warteAufFormeln = r'''
(async () => {
  const warte = ms => new Promise(r => setTimeout(r, ms));
  const zaehlen = () => {
    const huellen = [...document.querySelectorAll('.filter_mathjaxloader_equation')];
    let gesetzt = 0, text = 0;
    for (const h of huellen) {
      gesetzt += h.querySelectorAll('mjx-container, script[type^="math/tex"]').length;
      const w = document.createTreeWalker(h, NodeFilter.SHOW_TEXT, {acceptNode: n =>
        n.parentElement.closest('code, pre, script, mjx-container, .MathJax_Preview, .MathJax, .MathJax_Display')
          ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
      while (w.nextNode()) {
        const d = w.currentNode.data;
        text += (d.match(/\\\(|\\\[/g) || []).length + Math.floor((d.match(/\$\$/g) || []).length / 2);
      }
    }
    return {huellen: huellen.length, gesetzt, text};
  };
  let z = zaehlen(), ruhig = 0;
  for (let i = 0; i < 300 && z.huellen > 0; i++) {
    await warte(100);
    const n = zaehlen();
    ruhig = (window.MathJax && n.gesetzt === z.gesetzt && n.text === z.text) ? ruhig + 1 : 0;
    z = n;
    // Fertig: 1,5 s nichts Neues und nichts mehr als Text -- oder 5 s nichts
    // Neues, dann bleibt der Rest Text (der Befund, um den es geht).
    if (ruhig >= 15 && (z.text === 0 || ruhig >= 50)) break;
  }
  await document.fonts.ready;
  return JSON.stringify(z);
})()
''';

/// Druck vortäuschen: Das Druckmedium ist vorher emuliert; hier kommt das
/// Ereignis dazu, an dem eine Druckaufbereitung hängt (references/drucken.md
/// im Skill moodle: Sie baut beim Drucken #ab-print-root mit ihren Seiten).
/// Gibt die Lage jeder Seite zurück, leer ohne Druckaufbereitung.
const String _druckAusloesen = r'''
(async () => {
  const warte = ms => new Promise(r => setTimeout(r, ms));
  window.dispatchEvent(new Event('beforeprint'));
  for (let i = 0; i < 100; i++) {
    const w = document.getElementById('ab-print-root');
    if (w && w.children.length) { await warte(1000); break; }
    await warte(100);
  }
  await document.fonts.ready;
  const w = document.getElementById('ab-print-root');
  return JSON.stringify(w ? [...w.children].map(e => {
    const r = e.getBoundingClientRect();
    return {x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height};
  }).filter(r => r.w > 50 && r.h > 50) : []);
})()
''';

/// Der Inhalt je Ansicht, wie Moodle ihn ausgibt: Selektor und, wo das
/// gefundene Element nur innen liegt, der Kasten darum. Was nicht passt,
/// bricht ab -- kein Ausweichen auf einen größeren Bereich.
///   page:  mod/page/view.php, box($content, 'generalbox center clearfix');
///          ohne Aktivitätskopf und „Zuletzt geändert"
///   book:  mod/book/view.php, box_start('generalbox book_content',
///          'mod_book-chapter'): Kapiteltitel und Text, ohne Navigation
///   wiki:  mod/wiki/locallib.php, wiki_print_page_content: box($html) mit
///          dem Text in .no-overflow (wie wiki_lesen)
///   frage: die Frage selbst (.que) -- ohne Vorschauoptionen, technische
///          Angaben und Kommentare unter ihr
const Map<String, (String, String?)> _inhalt = {
  'page': ('#region-main .generalbox.center', null),
  'learningmap': ('.learningmap-render-container', null),
  'book': ('#mod_book-chapter', null),
  'wiki': ('#region-main .generalbox .no-overflow', '.generalbox'),
  'frage': ('#region-main .que', null),
};

/// Lage des Inhalts auf der ganzen Seite, null ohne Treffer; dazu, wo darin
/// nicht geschnitten werden darf ([teilen]): jede Textzeile, jedes Bild und
/// jede Zeichnung, jede Formel, jede Tabellenzeile, jedes Formularfeld, je
/// [oben, unten] vom oberen Rand des Inhalts. Bei Formeln zählt jedes Teil:
/// Die Hülle (MathJax 3 `mjx-container`) ist nur so hoch wie die Textzeile,
/// ein Bruch ragt darüber hinaus (gemessen: Schnitt durch den Zähler).
String _bereich((String, String?) inhalt) =>
    '''
(() => {
  const e = document.querySelector(${jsonEncode(inhalt.$1)});
  const z = e && ${inhalt.$2 == null ? 'e' : 'e.closest(${jsonEncode(inhalt.$2)})'};
  if (!z) return JSON.stringify(null);
  const r = z.getBoundingClientRect();
  const sperren = [];
  const dazu = q => { if (q.width > 0 && q.height > 0) sperren.push([q.top - r.top, q.bottom - r.top]); };
  const texte = document.createTreeWalker(z, NodeFilter.SHOW_TEXT);
  const stueck = document.createRange();
  while (texte.nextNode()) {
    if (!texte.currentNode.data.trim()) continue;
    stueck.selectNodeContents(texte.currentNode);
    for (const q of stueck.getClientRects()) dazu(q);
  }
  for (const k of z.querySelectorAll('img, svg, canvas, video, iframe, object, embed, tr, input, select, textarea, '
      + 'button, hr')) dazu(k.getBoundingClientRect());
  for (const k of z.querySelectorAll('mjx-container, .MathJax, .MathJax_Display')) {
    dazu(k.getBoundingClientRect());
    for (const t of k.querySelectorAll('*')) dazu(t.getBoundingClientRect());
  }
  return JSON.stringify({x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height, sperren});
})()
''';

/// Fehler in interaktiven Elementen: Der Kopf jedes Elements meldet sie mit
/// postMessage an die Seite (elemente.dart); hier hört die Seite zu. Der
/// Rahmen ist ein eigenes Ziel in eigenem Prozess -- an seine Konsole kommt
/// die Seite nicht heran, an seine Nachrichten schon.
const String _elementFehlerSammeln = r'''
window.__moocpFehler = [];
addEventListener('message', function (e) {
  if (e.data && typeof e.data.moocpFehler === 'string' && window.__moocpFehler.length < 20) {
    window.__moocpFehler.push(e.data.moocpFehler);
  }
});
''';

/// Was eine Aufnahme liefert: die Bilder und was dabei geschah.
class Aufnahme {
  Aufnahme(this._anfragen, this.browser);

  final Aufnahmeentscheider _anfragen;
  final String browser;
  final bilder = <Uint8List>[];
  int get ueberApp => _anfragen.ueberApp;
  int get direkt => _anfragen.direkt;

  /// Nicht Geladenes, das das Bild verändern kann.
  List<String> get gesperrt => _anfragen.befunde;
  final elementFehler = <String>{};
  String ausschnitt = '';
  String formeln = '';
}

/// Nimmt die Seite mit dem Moodle-Pfad [pfad] der Instanz [basis] auf (E40:
/// der Basispfad kommt über [Instanzadresse.absolut] davor, jede Anfrage des
/// Browsers wird roh geprüft). [suche], [starter], [adapter] und [browserWahl]
/// sind für Tests austauschbar (ein nachgebauter Browser statt des echten);
/// [abbruch] erfüllt sich, wenn der Client nicht mehr wartet: Dann endet der
/// Browser sofort. [anlaufgrenze] ist die Zeit, in der der Browser auf seine
/// Pipe antworten muss.
Future<Aufnahme> aufnehmen({
  required Instanzadresse basis,
  required BrowserHolen holen,
  required Protokoll protokoll,
  required String pfad,
  required (String, String?) inhalt,
  required String arbeitsordner,
  bool druck = false,
  BrowserSuche? suche,
  BrowserStarter? starter,
  BrowserAdapterBau? adapter,
  BrowserWahl? browserWahl,
  Future<void>? abbruch,
  Duration anlaufgrenze = const Duration(seconds: 30),
  Future<int> Function(Directory profil, String programm)? hartBeenden,
}) async {
  final browser = await GesteuerterBrowser.starten(
    zweck: BrowserZweck.aufnahme,
    wozu: 'Bildschirmfotos',
    arbeitsordner: arbeitsordner,
    protokoll: protokoll,
    suche: suche,
    starter: starter,
    adapter: adapter,
    wahl: browserWahl,
    abbruch: abbruch,
    anlaufgrenze: anlaufgrenze,
    hartBeenden: hartBeenden,
  );
  return browser.nutzen(() async {
    if (druck) browser.druckPruefen();
    final anfragen = Aufnahmeentscheider(
      instanz: basis,
      holen: holen,
      seite: pfad,
      mathjaxErlauben: browser.direktErlauben,
    );
    final a = Aufnahme(anfragen, browser.name);
    await browser.fensterSetzen(aufnahmeBreite, aufnahmeHoehe);
    await browser.anfragenHalten(anfragen);
    await browser.vorJederSeite(_elementFehlerSammeln);
    await browser.laden(basis.absolut(pfad));
    final fehler = jsonDecode(
      await _text(browser, 'JSON.stringify(window.__moocpFehler || [])'),
    ) as List;
    a.elementFehler.addAll(fehler.map((e) => kurz('$e', 300)));
    final fz = jsonDecode(await _text(browser, _warteAufFormeln)) as Map;
    a.formeln = fz['huellen'] == 0
        ? 'keine'
        : '${fz['gesetzt']} gesetzt${fz['text'] == 0 ? '' : ', ${fz['text']} als Text stehen geblieben'}';
    if (druck) {
      // Was die Druckaufbereitung auf ihre Seiten nimmt, bestimmt sie selbst:
      // Kopf und Fuß (Kurs, Titel, Logo, Schule, Seite, Datum) und den
      // Inhaltsbereich der Seite. Deshalb gibt es den Druck nur für Ansichten,
      // deren Inhaltsbereich keine Personen zeigt (bildschirmfoto).
      await browser.druckEmulieren();
      final blaetter = (jsonDecode(await _text(browser, _druckAusloesen)) as List).cast<Map>();
      if (blaetter.isNotEmpty) {
        if (blaetter.length > _hoechstensTeile) {
          throw MoodleFehler(
            'Der Ausdruck hat ${blaetter.length} Seiten, mehr als $_hoechstensTeile.',
          );
        }
        for (final s in blaetter) {
          a.bilder.add(
            await browser.aufnehmen((
              x: (s['x'] as num).floorToDouble(),
              y: (s['y'] as num).floorToDouble(),
              breite: (s['w'] as num).ceilToDouble(),
              hoehe: (s['h'] as num).ceilToDouble(),
            )),
          );
        }
        a.ausschnitt =
            'wie gedruckt mit der Druckaufbereitung, ${blaetter.length} Seite(n), je Seite ein Bild';
        return a;
      }
      // Ohne Druckaufbereitung: der Inhalt mit den Druck-Stylesheets.
    }
    // Das Fenster so hoch wie die Seite (soweit es geht): Dann braucht die
    // Aufnahme keine Fläche über den Sichtbereich hinaus, deren Umschalten das
    // Layout mancher Themes verschiebt (#34).
    final seitenhoehe = int.tryParse(await _text(browser, 'String(Math.ceil(document.documentElement.scrollHeight))'));
    if (seitenhoehe != null && seitenhoehe > aufnahmeHoehe) {
      await browser.fensterSetzen(aufnahmeBreite, math.min(seitenhoehe, _hoechsteFensterhoehe));
    }
    // Der Inhalt verschiebt sich, solange die Seite ihr Layout noch ändert
    // (Schriften, Seitenleisten, Übergänge): Gemessen wird erst, wenn zwei
    // Messungen hintereinander dasselbe ergeben, und nach der Aufnahme noch
    // einmal. Weicht die Lage dann ab, gilt das Bild nicht (#34).
    var fensterHoehe = math.min(math.max(aufnahmeHoehe, seitenhoehe ?? 0), _hoechsteFensterhoehe);
    for (var versuch = 1;; versuch++) {
      var b = await _ruhigMessen(browser, inhalt);
      var x = (b['x'] as num).floorToDouble(), y = (b['y'] as num).floorToDouble();
      var w = (b['w'] as num).ceilToDouble(), h = (b['h'] as num).ceilToDouble();
      if (w < 1 || h < 1) throw MoodleFehler('Der Inhalt ist leer.');
      // Scrollt die Seite in einem inneren Kasten (scrollHeight des Dokuments
      // ist dann nur die Fensterhöhe), zeigt erst die Lage des Inhalts, wie
      // hoch das Fenster sein muss.
      final noetig = (y + h).ceil();
      if (noetig > fensterHoehe && noetig <= _hoechsteFensterhoehe) {
        fensterHoehe = noetig;
        await browser.fensterSetzen(aufnahmeBreite, fensterHoehe);
        b = await _ruhigMessen(browser, inhalt);
        x = (b['x'] as num).floorToDouble();
        y = (b['y'] as num).floorToDouble();
        w = (b['w'] as num).ceilToDouble();
        h = (b['h'] as num).ceilToDouble();
      }
      final teile = teilen(h, [
        for (final s in (b['sperren'] as List? ?? const []).cast<List>())
          ((s[0] as num).toDouble(), (s[1] as num).toDouble()),
      ]);
      if (teile.length > _hoechstensTeile) {
        throw MoodleFehler(
          'Die Seite ist zu lang für Bildschirmfotos (${h.toInt()} Pixel, mehr als '
          '$_hoechstensTeile Teile).',
        );
      }
      final bilder = <Uint8List>[
        for (final t in teile) await browser.aufnehmen((x: x, y: y + t.oben, breite: w, hoehe: t.hoehe)),
      ];
      final danach = await _messen(browser, inhalt);
      if (danach == null || !_gleicheLage(b, danach)) {
        if (versuch < _aufnahmeVersuche) continue;
        throw MoodleFehler(
          'Die Seite hat ihr Layout während der Aufnahme verändert -- kein Bild. Später noch einmal versuchen. '
          '(Lage vorher ${_lage(b)}, nachher ${danach == null ? 'nicht mehr zu finden' : _lage(danach)})',
        );
      }
      final zerschnitten = [
        for (var i = 0; i < teile.length; i++)
          if (teile[i].zerschnitten) i + 1,
      ];
      a.ausschnitt =
          '${druck ? 'wie gedruckt (ohne Druckaufbereitung), ' : 'wie am Bildschirm, '}nur der Inhalt, '
          '${w.toInt()} × ${h.toInt()} Pixel'
          '${teile.length < 2 ? '' : ', in ${teile.length} Teilen, geteilt zwischen Zeilen und Elementen'}'
          '${zerschnitten.isEmpty ? '' : '; Teil ${zerschnitten.join(', ')} endet mitten in einem Element, das '
                    'höher ist als ein Bild, und der nächste wiederholt ${_ueberlappung.toInt()} Pixel davon'}';
      a.bilder.addAll(bilder);
      break;
    }
    return a;
  });
}

/// Wie oft eine Aufnahme wiederholt wird, wenn sich die Lage des Inhalts
/// während der Aufnahme ändert.
const int _aufnahmeVersuche = 3;

/// Höchste Fensterhöhe, die für die Aufnahme gesetzt wird; darüber hinaus
/// nimmt der Browser über den Sichtbereich hinaus auf.
const int _hoechsteFensterhoehe = 8000;

/// Abstand zwischen zwei Messungen, bis das Layout steht, und wie viele es
/// höchstens gibt.
const Duration _messabstand = Duration(milliseconds: 150);
const int _hoechstensMessungen = 20;

Future<Map?> _messen(GesteuerterBrowser browser, (String, String?) inhalt) async =>
    jsonDecode(await _text(browser, _bereich(inhalt))) as Map?;

String _lage(Map m) => ['x', 'y', 'w', 'h'].map((k) => '$k=${(m[k] as num).round()}').join(' ');

bool _gleicheLage(Map a, Map b) =>
    ['x', 'y', 'w', 'h'].every((k) => ((a[k] as num) - (b[k] as num)).abs() < 1);

/// Misst, bis zwei Messungen hintereinander dieselbe Lage ergeben.
Future<Map> _ruhigMessen(GesteuerterBrowser browser, (String, String?) inhalt) async {
  var vorher = await _messen(browser, inhalt);
  for (var i = 0; i < _hoechstensMessungen; i++) {
    if (vorher == null) {
      throw MoodleFehler('Der Inhalt (${inhalt.$1}) ist auf der Seite nicht zu finden -- kein Bild.');
    }
    await Future<void>.delayed(_messabstand);
    final jetzt = await _messen(browser, inhalt);
    if (jetzt != null && _gleicheLage(vorher, jetzt)) return jetzt;
    vorher = jetzt;
  }
  throw MoodleFehler('Die Seite kommt nicht zur Ruhe (ihr Layout ändert sich laufend) -- kein Bild.');
}

Future<String> _text(GesteuerterBrowser browser, String js) async => '${await browser.auswerten(js)}';

/// Nimmt eine Ansicht auf, zeigt die Bilder mit dem [grund] der Lehrkraft
/// und legt sie nur nach ihrer Freigabe in den Arbeitsordner. Entweder [cmid] (Textseite,
/// Buch, Wiki) oder [frage] mit [sammlung] (Fragenvorschau).
Future<String> bildschirmfoto(
  MoodleZugang moodle,
  Freigaben freigaben,
  Protokoll protokoll, {
  required String grund,
  int? cmid,
  int? kapitel,
  int? wikiseite,
  int? frage,
  int? sammlung,
  bool druck = false,
  required String arbeitsordner,
}) async {
  final wozu = grundPruefen(grund);
  final String pfad, seite, ansicht;
  final int? kurs;
  if (frage != null) {
    if (sammlung == null) {
      throw MoodleFehler(
        'Zur Frage gehört die Sammlung (cmid der Fragensammlung).',
      );
    }
    // Der Druck nimmt den ganzen Inhaltsbereich (_aufnehmen), in der
    // Vorschau also auch Kommentare unter der Frage.
    if (druck) {
      throw MoodleFehler(
        'Wie gedruckt gibt es Textseite, Buch und Wiki, keine Fragenvorschau.',
      );
    }
    final f = await formularHolen(
      moodle,
      '/course/modedit.php?update=$sammlung',
    );
    kurs = f.kurs;
    pfad =
        '/question/bank/previewquestion/preview.php?id=$frage&cmid=$sammlung';
    seite = 'Fragenvorschau: Frage $frage aus „${f.name}" (cmid $sammlung)';
    ansicht = 'frage';
  } else if (cmid != null) {
    final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    kurs = f.kurs;
    ansicht = f.modul ?? '';
    pfad = switch (ansicht) {
      'page' => '/mod/page/view.php?id=$cmid',
      'learningmap' when !druck => '/mod/learningmap/view.php?id=$cmid',
      'learningmap' => throw MoodleFehler(
        'Lernlandkarten haben keine Druckansicht über bildschirmfoto.',
      ),
      'book' =>
        '/mod/book/view.php?id=$cmid${kapitel == null ? '' : '&chapterid=$kapitel'}',
      'wiki' => await wikiAnsicht(moodle, cmid, f, seite: wikiseite),
      _ => throw MoodleFehler(
        'Bildschirmfotos gibt es von Textseite, Buch und Wiki, nicht von „${f.modul}".',
      ),
    };
    seite =
        '${typName(ansicht)} „${f.name}" (cmid $cmid'
        '${kapitel == null ? '' : ', Kapitel $kapitel'}${wikiseite == null ? '' : ', Wikiseite $wikiseite'})';
  } else {
    throw MoodleFehler('cmid oder frage mit sammlung angeben.');
  }
  protokoll.eintrag(Art.info, 'Bildschirmfoto: $seite -- Grund: $wozu');
  final instanz = moodle.instanz!;
  final adresse = Uri.parse(instanz.absolut(pfad));
  final name =
      '${frage != null ? 'frage-$frage' : 'cm-$cmid'}${kapitel == null ? '' : '-kapitel-$kapitel'}'
      '${wikiseite == null ? '' : '-seite-$wikiseite'}${druck ? '-druck' : ''}';
  return aufnahmeAnbieten(
    aufnahme: () => aufnehmen(
      basis: instanz,
      holen: moodle.fuerBrowser,
      protokoll: protokoll,
      pfad: pfad,
      inhalt: _inhalt[ansicht]!,
      arbeitsordner: arbeitsordner,
      druck: druck,
      abbruch: Freigaben.abbruchImAufruf,
    ),
    kursZeile: () async =>
        kurs == null ? null : 'Kurs: ${await kursBezeichnung(moodle, kurs)}',
    freigaben: freigaben,
    wozu: wozu,
    testziel: Testziel(kurse: [kurs]),
    seite: seite,
    adresse: adresse,
    druck: druck,
    name: name,
    arbeitsordner: arbeitsordner,
  );
}

/// Zeigt die Aufnahme der Lehrkraft und legt die Bilder nur nach ihrer
/// Freigabe in den Arbeitsordner. Der Browser ist dann längst beendet und
/// sein Profil gelöscht ([aufnahme] kehrt erst danach zurück); eine
/// Ablehnung, ein Verfall der Anfrage und der Abbruch des Clients schreiben
/// nichts. [name] benennt die Dateien (`bildschirmfoto-<name>[-n].png`).
@visibleForTesting
Future<String> aufnahmeAnbieten({
  required Future<Aufnahme> Function() aufnahme,
  required Future<String?> Function() kursZeile,
  required Freigaben freigaben,
  required String wozu,
  required String seite,
  required Uri adresse,
  required bool druck,
  required String name,
  required String arbeitsordner,
  Testziel? testziel,
}) async {
  final a = await aufnahme();
  final wo = [
    ?await kursZeile(),
    'Seite: $seite',
    'Adresse: $adresse',
    'Ausschnitt: ${a.ausschnitt}',
  ];
  // Die Lehrkraft entscheidet über die Bilder; was der Browser technisch
  // tat, braucht sie nur, wenn es das Bild verfälschen kann.
  final ja = await freigaben.anfragen(
    FreigabeAnfrage(
      testziel: testziel,
      titel: 'Bildschirmfoto an die KI geben?',
      grund: wozu,
      punkte: [
        ...wo,
        if (a.gesperrt.isNotEmpty)
          '${a.gesperrt.length} Anfrage(n) des Browsers nicht geladen (Datenschutz, fremde Rechner …) -- die '
              'Darstellung kann deshalb abweichen',
      ],
      vergleich: const [],
      bilder: a.bilder,
      knopf: 'An die KI geben',
      ablehnen: 'Verwerfen',
      ohneEntscheidung: 'wird das Bild verworfen',
      // Diese Freigabe kommt bei JEDER Stufe, auch bei „keine": Sie entscheidet
      // nicht über eine Änderung in Moodle, sondern darüber, welches Bild aus
      // dem Kurs an die KI geht (A1, E18).
      ab: Bestaetigungen.keine,
      // Im Testbetrieb die einzige Anfrage mit `ab: keine`, die automatisch
      // freigegeben werden darf (FreigabeAnfrage.bildschirmfoto).
      bildschirmfoto: true,
    ),
  );
  if (!ja) {
    return 'Nicht freigegeben: Die Lehrkraft hat das Bildschirmfoto verworfen. Nichts weitergegeben.';
  }
  // Ältere Bilder derselben Ansicht weg: Ein Bild zeigt den Stand beim
  // Aufnehmen, und von einer Aufnahme mit mehr Teilen bliebe sonst ein alter
  // Teil neben den neuen liegen.
  final alt = RegExp(
    '^bildschirmfoto-${RegExp.escape(name)}'
    r'(-\d+)?\.png$',
  );
  for (final f in Directory(arbeitsordner).listSync().whereType<File>()) {
    if (!alt.hasMatch(p.basename(f.path))) continue;
    try {
      f.deleteSync();
    } on FileSystemException {
      // Geöffnet und gesperrt: Gleichnamiges wird gleich überschrieben.
    }
  }
  final dateien = <String>[];
  for (var i = 0; i < a.bilder.length; i++) {
    final d = File(
      p.join(
        arbeitsordner,
        'bildschirmfoto-$name${a.bilder.length > 1 ? '-${i + 1}' : ''}.png',
      ),
    );
    await d.writeAsBytes(a.bilder[i]);
    dateien.add(d.path);
  }
  return [
    ...wo,
    'Formeln: ${a.formeln}',
    for (final f in a.elementFehler) 'Fehler im Element: $f',
    'Browser: ${a.browser}; Anfragen: ${a.ueberApp} über die App, ${a.direkt} direkt (MathJax), '
        '${a.gesperrt.length} nicht geladen',
    // „Nicht geladen", nicht „Gesperrt": So melden die Lesewerkzeuge eine
    // Lücke (A6), und das ist hier keine.
    for (final g in a.gesperrt) 'Nicht geladen: $g',
    // Nur die Pfade und wie lange sie gelten, keine Anleitung zum Öffnen:
    // Ein schwaches Modell folgte ihr nicht, ein starkes braucht sie nicht
    // (E21).
    'Bilder: ${dateien.join(', ')} -- der Stand von jetzt; nach einer Änderung ein neues Bildschirmfoto '
        'aufnehmen, nicht diese Dateien noch einmal öffnen.',
  ].join('\n');
}
