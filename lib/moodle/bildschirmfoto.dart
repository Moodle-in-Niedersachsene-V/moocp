// Werkzeug bildschirmfoto: wie eine Seite im Browser aussieht -- gesetzte
// Formeln, der Druck, eine Frage in der Vorschau. Damit prüft Claude, was es
// geschrieben hat, statt die Lehrkraft nachsehen zu lassen.
//
// Gerendert wird mit einem Browser ohne Fenster, gesteuert über das
// DevTools-Protokoll (CDP) -- kein Paket: Edge, sonst Chrome (im EWR lässt
// sich Edge deinstallieren; beide sprechen dasselbe Protokoll). Das Protokoll
// läuft über eine Pipe, die nur die App und der Browser kennen
// (--remote-debugging-pipe, plattform/browser_start.dart), nie über einen
// Port: Ein Port auf 127.0.0.1 erreicht jedes Konto des Rechners, und die
// Seite, die der Browser gerade zeigt, gehört zu Moodle. Die Verbindung steht
// samt Anhalten der Anfragen, bevor eine Seite von Moodle geladen wird; der
// Browser startet mit about:blank. Spricht er die Pipe nicht, scheitert die
// Aufnahme davor, ohne Ausweichen auf einen Port. Das Profil ist ein
// Wegwerf-Ordner im Arbeitsordner; nach jedem Bild -- gleich ob es gelang,
// verworfen wurde, scheiterte oder der Client abbrach -- wird der Browser
// beendet und der Ordner gelöscht (sonst beim nächsten Leeren des
// Arbeitsordners). Verbietet eine Richtlinie die Fernsteuerung
// (RemoteDebuggingAllowed), gibt es keine Bildschirmfotos; die App umgeht
// das nicht.
//
// Schutz (A1) im Code, die Freigabe kommt obendrauf:
//   - Jede Anfrage des Browsers hält die App an (Fetch-Domäne) und
//     entscheidet nach browserliste.dart. Angehalten wird auf der Ebene des
//     Browsers, nicht der Seite: Einen abgeschotteten Rahmen (<iframe
//     sandbox srcdoc>, so baut STACK seine Zeichnungen) führt der Browser als
//     eigenes Ziel in eigenem Prozess, und dessen Anfragen gingen an der
//     Fetch-Domäne der Seite vorbei direkt ins Netz (gemessen mit Edge 154,
//     08.10.2026). Kindziele anzuhängen fing davon nur die Module ab, nicht
//     ein gewöhnliches <script src>. Anfragen an Moodle stellt sie
//     selbst (MoodleZugang.fuerBrowser, mit Protokoll); der Browser bekommt
//     nur die Antwort und nie das Sitzungscookie. Als Seite lädt er nur die
//     eine, die aufgenommen wird; als Rahmen darin auch interaktive Elemente
//     (elemente.dart), deren Skriptfehler die Seite einsammelt.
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
import 'browserliste.dart';
import 'cdp_pipe.dart';
import 'formular_schreiben.dart';
import 'instanzadresse.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'sperrliste.dart';
import '../plattform/browser_start.dart';
import '../plattform/plattform.dart';
import 'wiki.dart';

/// Breite des Fensters in CSS-Pixeln: Moodle zeigt dabei das Layout eines
/// Bildschirms, nicht das eines Telefons.
const int _breite = 1280;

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

/// Name und Pfad des ersten Browsers in der Suchreihenfolge der Plattform,
/// der da ist und dessen Fernsteuerung die Verwaltung nicht abgeschaltet hat.
/// Fehlt einer nur wegen der Richtlinie, sagt der Fehler das.
Future<(String, String)> _browser({PlattformBrowser? plattform}) =>
    browserWaehlen(plattform ?? plattformBrowser);

/// Die Auswahl selbst, ohne Betriebssystem: [plattform] liefert Pfade und
/// Richtlinien, die Tests als Fakes geben.
Future<(String, String)> browserWaehlen(PlattformBrowser plattform) async {
  final verboten = <String>[];
  for (final art in plattform.arten) {
    final pfad = await plattform.programm(art);
    if (pfad == null) continue;
    if (await plattform.fernsteuerungVerboten(art)) {
      verboten.add(art.anzeige);
      continue;
    }
    return (art.anzeige, pfad);
  }
  if (verboten.isNotEmpty) {
    throw MoodleFehler(
      'Auf diesem Rechner ist die Fernsteuerung von ${verboten.join(' und ')} per Richtlinie abgeschaltet '
      '(RemoteDebuggingAllowed) -- ohne sie gibt es keine Bildschirmfotos. Das entscheidet die Verwaltung des '
      'Rechners; die App umgeht es nicht.',
    );
  }
  final namen = [for (final a in plattform.arten) a.anzeige];
  final weder = namen.length == 1
      ? namen.single
      : '${namen.sublist(0, namen.length - 1).join(', ')} noch ${namen.last}';
  throw MoodleFehler(
    'Weder $weder ist zu finden -- ohne einen davon gibt es keine Bildschirmfotos.',
  );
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
  final bilder = <Uint8List>[];
  int ueberApp = 0, direkt = 0;
  final gesperrt = <String>[];
  final elementFehler = <String>{};
  String browser = '';
  String ausschnitt = '';
  String formeln = '';
}

/// Eine Anfrage des Browsers für Protokoll und Freigabe: eine Adresse der
/// Instanz als Moodle-Pfad ohne Werte ([adresseOhneWerte]); alles außerhalb
/// (auch derselbe Rechner unter anderem Port oder Ordner) mit Rechner und
/// Pfad, wie ein fremder Rechner. Nur zum Zeigen, die Entscheidung fällt in
/// [browserPruefen].
String _browserAdresseZeigen(Instanzadresse instanz, String url) {
  final eigen = instanz.relativ(url);
  final e = eigen == null ? null : Uri.tryParse(eigen);
  if (e != null) return adresseOhneWerte(e);
  final u = Uri.tryParse(url);
  return '${u?.host ?? ''}${u?.path ?? ''}';
}

/// Die Anfrage des Browsers an Moodle über die App ([MoodleZugang.fuerBrowser]):
/// die Adresse roh als Text, wie der Browser sie nennt.
typedef BrowserHolen = Future<Antwort> Function(
  String methode,
  String adresse, {
  required Set<String> seiten,
  String? rumpf,
  bool dokument,
});

/// Nimmt die Seite mit dem Moodle-Pfad [pfad] der Instanz [basis] auf (E40:
/// der Basispfad kommt über [Instanzadresse.absolut] davor, jede Anfrage
/// des Browsers geht roh an [browserPruefen]). [starter] und [browserWahl] sind für Tests
/// austauschbar (ein nachgebauter Browser statt des echten); [abbruch]
/// erfüllt sich, wenn der Client nicht mehr wartet: Dann endet der Browser
/// sofort. [anlaufgrenze] ist die Zeit, in der der Browser auf seine Pipe
/// antworten muss.
Future<Aufnahme> aufnehmen({
  required Instanzadresse basis,
  required BrowserHolen holen,
  required Protokoll protokoll,
  required String pfad,
  required (String, String?) inhalt,
  required String arbeitsordner,
  bool druck = false,
  BrowserStarter? starter,
  (String, String)? browserWahl,
  Future<void>? abbruch,
  Duration anlaufgrenze = const Duration(seconds: 30),
  Future<int> Function(Directory profil, String programm)? hartBeenden,
}) async {
  final (browser, programm) = browserWahl ?? await _browser();
  final st = starter ?? browserStarter;
  final profil = await _profilAnlegen(st, arbeitsordner);
  BrowserProzess? proz;
  CdpPipe? pipe;
  var abgebrochen = false;
  try {
    try {
      proz = await st.starten(
        programm,
        browserArgumente(profil: profil, breite: _breite),
        profil,
      );
    } on BrowserStartFehler catch (x) {
      throw MoodleFehler('$browser startet nicht: ${x.meldung}');
    }
    final laufend0 = proz;
    pipe = CdpPipe(laufend0.eingang, laufend0.senden);
    if (abbruch != null) {
      unawaited(
        abbruch.then((_) {
          abgebrochen = true;
          return laufend0.beenden();
        }),
      );
    }
    // Die Pipe steht, bevor irgendetwas von Moodle geladen wird: Antwortet der
    // Browser nicht auf sie, gibt es keinen zweiten Weg (kein Port).
    try {
      await pipe.senden('Browser.getVersion').timeout(anlaufgrenze);
    } on TimeoutException {
      throw MoodleFehler(
        '$browser antwortet nicht auf die Pipe-Steuerung (--remote-debugging-pipe) -- vermutlich ist er zu alt '
        'oder eine Richtlinie verbietet die Fernsteuerung. Es wurde nichts von Moodle geladen; bitte den '
        'Browser aktualisieren.',
      );
    } on MoodleFehler {
      if (abgebrochen) rethrow;
      throw MoodleFehler(
        '$browser hat die Pipe-Steuerung sofort geschlossen -- er startet nicht oder kennt '
        '--remote-debugging-pipe nicht. Es wurde nichts von Moodle geladen.',
      );
    }
    final netz = pipe;
    final cdp = await _seiteAnhaengen(pipe, browser, anlaufgrenze);

    final a = Aufnahme()..browser = browser;
    // Als Seite nur die aufgenommene und ihre Umleitungen, als Moodle-Pfade
    // (browserliste.dart).
    final seiten = {pfad};
    String? mathjax;
    var laufend = 0;
    var zuletzt = DateTime.now();
    var fertig = false;
    final geladen = Completer<void>();
    geladen.future.ignore();

    Future<void> anfrage(Map<String, dynamic> e) async {
      laufend++;
      zuletzt = DateTime.now();
      final id = e['requestId'];
      final req = (e['request'] as Map).cast<String, dynamic>();
      final methode = '${req['method']}';
      // Roh, wie der Browser sie nennt: nie erst durch Uri.parse
      // (instanzadresse.dart).
      final url = '${req['url']}';
      final dokument = e['resourceType'] == 'Document';
      final rumpf = req['postData'] as String?;
      try {
        final (weg, grund) = browserPruefen(
          methode,
          url,
          instanz: basis,
          seiten: seiten,
          dokument: dokument,
          rumpf: rumpf,
          mathjax: mathjax,
        );
        switch (weg) {
          case BrowserWeg.direkt:
            if (grund != 'eingebettet') {
              a.direkt++;
              final u = Uri.tryParse(url);
              protokoll.eintrag(
                Art.moodle,
                'Browser direkt: $methode ${u?.host}${u?.path} ($grund)',
              );
            }
            await netz.senden('Fetch.continueRequest', {'requestId': id});
          case BrowserWeg.gesperrt:
            final wo = _browserAdresseZeigen(basis, url);
            final zaehlt = veraendertBild(grund, e['resourceType'] as String?);
            if (zaehlt) a.gesperrt.add('$methode $wo ($grund)');
            // Ein Treffer der Sperrliste ist ein Schutzfall und steht so da.
            // Alles andere ist nur nicht geladen; als Sperre gemeldet sähe es
            // aus wie ein Fehler.
            if (grund.startsWith('Datenschutz-Sperre')) {
              protokoll.eintrag(
                Art.gesperrt,
                'Browser gesperrt: $methode $wo ($grund)',
              );
            } else {
              protokoll.eintrag(
                Art.info,
                'Browser: nicht geladen${zaehlt ? '' : ' (fürs Bild nicht nötig)'}: $methode $wo ($grund)',
              );
            }
            await netz.senden('Fetch.failRequest', {
              'requestId': id,
              'errorReason': 'BlockedByClient',
            });
          case BrowserWeg.ueberApp:
            final r = await holen(
              methode,
              url,
              seiten: seiten,
              rumpf: rumpf,
              dokument: dokument,
            );
            a.ueberApp++;
            if (dokument) {
              mathjax ??= mathjaxQuelle(r.text);
              // Die Fragenvorschau leitet auf sich selbst mit previewid um.
              final ziel = r.ort == null ? null : r.moodlePfadVon(r.ort!);
              if (ziel != null) seiten.add(ziel);
            }
            final typ = r.inhaltstyp ?? 'application/octet-stream';
            final text =
                typ.startsWith('text/') ||
                typ.contains('javascript') ||
                typ.contains('json');
            await netz.senden('Fetch.fulfillRequest', {
              'requestId': id,
              'responseCode': r.status,
              'responseHeaders': [
                {
                  'name': 'Content-Type',
                  'value': text ? '$typ; charset=utf-8' : typ,
                },
                if (r.ort != null) {'name': 'Location', 'value': r.ort},
                // Der Rahmen einer STACK-Zeichnung hat keine Herkunft; seine
                // Module lädt er nur mit dieser Kopfzeile (browserliste.dart).
                if (grund == stackSkript)
                  {'name': 'Access-Control-Allow-Origin', 'value': '*'},
              ],
              'body': base64Encode(r.bytes),
            });
        }
      } catch (x) {
        // Jeder Fehler endet hier: Die Anfrage läuft ohne Warten (unawaited),
        // ein Fehler, der durchrutschte, wäre ein „unerwarteter Fehler" der App.
        // Nach dem Bild beendet _beenden die Verbindung; was dann noch
        // unterwegs war (etwa eine Schrift), braucht keine Antwort mehr.
        if (fertig) return;
        final grund = x is MoodleFehler ? x.meldung : '${x.runtimeType}';
        final wo = _browserAdresseZeigen(basis, url);
        if (!a.gesperrt.any((g) => g.contains(wo.split('?').first))) {
          a.gesperrt.add('$methode $wo ($grund)');
        }
        try {
          await netz.senden('Fetch.failRequest', {
            'requestId': id,
            'errorReason': 'Failed',
          });
        } on MoodleFehler {
          // Die Seite ist schon weiter; nichts mehr zu tun.
        }
      } finally {
        laufend--;
        zuletzt = DateTime.now();
      }
    }

    final abo = cdp.ereignisse.listen((e) {
      if (e['method'] == 'Page.loadEventFired' && !geladen.isCompleted) {
        geladen.complete();
      }
    });
    unawaited(
      pipe.ende.then((_) {
        if (!geladen.isCompleted) {
          geladen.completeError(MoodleFehler('Browser: Verbindung beendet.'));
        }
      }),
    );
    final aboNetz = netz.ereignisse.listen((e) {
      if (e['method'] == 'Fetch.requestPaused') {
        unawaited(
          anfrage((e['params'] as Map?)?.cast<String, dynamic>() ?? const {}),
        );
      }
    });
    try {
      await cdp.senden('Page.enable');
      await cdp.senden('Emulation.setDeviceMetricsOverride', {
        'width': _breite,
        'height': 900,
        'deviceScaleFactor': 1,
        'mobile': false,
      });
      await netz.senden('Fetch.enable', {
        'patterns': [
          {'urlPattern': '*', 'requestStage': 'Request'},
        ],
      });
      await cdp.senden('Page.addScriptToEvaluateOnNewDocument', {
        'source': _elementFehlerSammeln,
      });
      await cdp.senden('Page.navigate', {'url': basis.absolut(pfad)});
      await geladen.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () =>
            throw MoodleFehler('Die Seite lädt nicht zu Ende (90 s).'),
      );
      // Ruhe: 1,5 s ohne neue Anfrage, höchstens 30 s.
      final ende = DateTime.now().add(const Duration(seconds: 30));
      while (DateTime.now().isBefore(ende) &&
          (laufend > 0 ||
              DateTime.now().difference(zuletzt) <
                  const Duration(milliseconds: 1500))) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final fehler = jsonDecode(
        await _auswerten(cdp, 'JSON.stringify(window.__moocpFehler || [])'),
      ) as List;
      a.elementFehler.addAll(fehler.map((e) => kurz('$e', 300)));
      final f = await _auswerten(cdp, _warteAufFormeln);
      final fz = jsonDecode(f) as Map;
      a.formeln = fz['huellen'] == 0
          ? 'keine'
          : '${fz['gesetzt']} gesetzt${fz['text'] == 0 ? '' : ', ${fz['text']} als Text stehen geblieben'}';
      if (druck) {
        // Was die Druckaufbereitung auf ihre Seiten nimmt, bestimmt sie selbst:
        // Kopf und Fuß (Kurs, Titel, Logo, Schule, Seite, Datum) und den
        // Inhaltsbereich der Seite. Deshalb gibt es den Druck nur für Ansichten,
        // deren Inhaltsbereich keine Personen zeigt (bildschirmfoto).
        await cdp.senden('Emulation.setEmulatedMedia', {'media': 'print'});
        final blaetter = (jsonDecode(
          await _auswerten(cdp, _druckAusloesen),
        ) as List).cast<Map>();
        if (blaetter.isNotEmpty) {
          if (blaetter.length > _hoechstensTeile) {
            throw MoodleFehler(
              'Der Ausdruck hat ${blaetter.length} Seiten, mehr als $_hoechstensTeile.',
            );
          }
          for (final s in blaetter) {
            final r = await cdp.senden('Page.captureScreenshot', {
              'format': 'png',
              'captureBeyondViewport': true,
              'clip': {
                'x': (s['x'] as num).floorToDouble(),
                'y': (s['y'] as num).floorToDouble(),
                'width': (s['w'] as num).ceilToDouble(),
                'height': (s['h'] as num).ceilToDouble(),
                'scale': 1,
              },
            });
            a.bilder.add(base64Decode('${r['data']}'));
          }
          a.ausschnitt =
              'wie gedruckt mit der Druckaufbereitung, ${blaetter.length} Seite(n), je Seite ein Bild';
          return a;
        }
        // Ohne Druckaufbereitung: der Inhalt mit den Druck-Stylesheets.
      }
      final b = jsonDecode(await _auswerten(cdp, _bereich(inhalt))) as Map?;
      if (b == null) {
        throw MoodleFehler(
          'Der Inhalt (${inhalt.$1}) ist auf der Seite nicht zu finden -- kein Bild.',
        );
      }
      final x = (b['x'] as num).floorToDouble(),
          y = (b['y'] as num).floorToDouble();
      final w = (b['w'] as num).ceilToDouble(),
          h = (b['h'] as num).ceilToDouble();
      if (w < 1 || h < 1) throw MoodleFehler('Der Inhalt ist leer.');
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
      for (final t in teile) {
        final r = await cdp.senden('Page.captureScreenshot', {
          'format': 'png',
          'captureBeyondViewport': true,
          'clip': {
            'x': x,
            'y': y + t.oben,
            'width': w,
            'height': t.hoehe,
            'scale': 1,
          },
        });
        a.bilder.add(base64Decode('${r['data']}'));
      }
      return a;
    } finally {
      fertig = true;
      await abo.cancel();
      await aboNetz.cancel();
    }
  } on MoodleFehler {
    // Der Client wartet nicht mehr: nicht der Fehler der gekappten Verbindung.
    if (abgebrochen) throw MoodleAbgebrochen();
    rethrow;
  } finally {
    await _beenden(
      pipe,
      proz,
      profil,
      programm,
      protokoll,
      hartBeenden ?? plattformBrowser.prozesseBeenden,
    );
  }
}

/// Legt das Profil an; scheitert das, steht es als Fehler da (ein Profil
/// ohne private Rechte wird nie benutzt).
Future<Directory> _profilAnlegen(
  BrowserStarter st,
  String arbeitsordner,
) async {
  try {
    return await st.profilAnlegen(arbeitsordner);
  } on BrowserStartFehler catch (x) {
    throw MoodleFehler(
      'Das Profil des Browsers ließ sich nicht anlegen: ${x.meldung}',
    );
  }
}

/// Hängt sich an die Seite des Browsers an (Target.attachToTarget, flatten):
/// Befehle an die Seite laufen über dieselbe Pipe, mit der Nummer der Sitzung.
/// Die Seite kommt beim Start mit about:blank, aber nicht im selben Augenblick.
Future<CdpSitzung> _seiteAnhaengen(
  CdpPipe pipe,
  String browser,
  Duration grenze,
) async {
  final bis = DateTime.now().add(grenze);
  while (true) {
    final r = await pipe.senden('Target.getTargets');
    final seite = ((r['targetInfos'] as List?) ?? const [])
        .cast<Map>()
        .where((t) => t['type'] == 'page')
        .firstOrNull;
    if (seite != null) {
      final a = await pipe.senden('Target.attachToTarget', {
        'targetId': seite['targetId'],
        'flatten': true,
      });
      return pipe.sitzung('${a['sessionId']}');
    }
    if (DateTime.now().isAfter(bis)) {
      throw MoodleFehler('$browser zeigt keine Seite.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Beendet hart jeden Prozess des Browsers, der mit [profil] läuft (Aufruf
/// von [plattformBrowser]), und gibt ihre Zahl zurück. Gefunden werden sie
/// am Profil im Aufruf, nicht an der Nummer des gestarteten Prozesses: Edge
/// beendet ihn gleich nach dem Start und läuft in einem neuen weiter (gemessen).
Future<bool> _profilLoeschen(Directory profil, int versuche) async {
  for (var i = 0; i < versuche; i++) {
    try {
      if (await profil.exists()) await profil.delete(recursive: true);
      return true;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
  return false;
}

/// Beendet den Browser samt Hilfsprozessen und löscht das Profil. Regulär
/// über die Pipe (Browser.close): Das beendet alle Prozesse und gibt das
/// Profil frei. Ging das nicht -- der Browser antwortet nicht, hängt --,
/// endet der gestartete Prozess hart ([BrowserProzess.beenden]) und, falls das
/// Profil dann noch festgehalten wird, jeder Prozess mit diesem Profil im
/// Aufruf ([hartBeenden], [PlattformBrowser.prozesseBeenden]): Edge startet
/// sich bisweilen neu und läuft in einem anderen Prozess weiter (gemessen),
/// die Nummer des gestarteten sagt dann nichts. Was dabei misslingt, steht im
/// Protokoll; ein Rest im Arbeitsordner verschwindet spätestens beim nächsten
/// Leeren.
Future<void> _beenden(
  CdpPipe? pipe,
  BrowserProzess? proz,
  Directory profil,
  String programm,
  Protokoll protokoll,
  Future<int> Function(Directory, String) hartBeenden,
) async {
  if (pipe != null && !pipe.geschlossen) {
    try {
      await pipe.senden('Browser.close').timeout(const Duration(seconds: 5));
    } catch (_) {
      // Dann eben hart, unten.
    }
  }
  try {
    await pipe?.schliessen().timeout(const Duration(seconds: 5));
  } catch (_) {
    // Die Pipe ist ohnehin gleich weg.
  }
  if (proz != null) {
    // Gibt der Browser sich selbst auf, spart das den harten Weg.
    await proz.beendet.timeout(const Duration(seconds: 3), onTimeout: () => -1);
    try {
      await proz.beenden();
    } catch (_) {
      // Unten kommt das Profil dran.
    }
  }
  if (await _profilLoeschen(profil, 10)) return;
  final n = await hartBeenden(profil, programm);
  if (n != 0) {
    protokoll.eintrag(
      Art.info,
      'Browser hart beendet: ${n < 0 ? 'Zahl unbekannt' : '$n Prozess(e)'}',
    );
  }
  if (await _profilLoeschen(profil, 20)) return;
  protokoll.eintrag(
    Art.fehler,
    'Browserprofil nicht gelöscht: ${profil.path} -- beim nächsten Leeren des Arbeitsordners',
  );
}

Future<String> _auswerten(CdpKanal cdp, String js) async {
  final r = await cdp.senden('Runtime.evaluate', {
    'expression': js,
    'awaitPromise': true,
    'returnByValue': true,
  });
  if (r['exceptionDetails'] != null) {
    throw MoodleFehler('Browser: Skript in der Seite gescheitert.');
  }
  return '${(r['result'] as Map?)?['value']}';
}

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
