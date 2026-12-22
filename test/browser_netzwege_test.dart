// Prüft mit einem echten Browser, dass beim Bildschirmfoto keine Verbindung
// am Abfangen der App vorbeigeht (E28: Jede Anfrage des Browsers geht durch
// die App). Die Testseite kommt über die App (Fetch.fulfillRequest) und
// versucht, auf allen bekannten Wegen eigene Empfänger auf diesem Rechner zu
// erreichen. Jede Verbindung an einem Empfänger ist ein Fehler.
//
// Läuft unter Linux und macOS und nur mit einem installierten Chrome, Chromium oder
// Edge; sonst wird übersprungen.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/browser_entscheidung.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart' show MoodleFehler;
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/plattform.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/echte_ein_ausgabe.dart';

const _seite = 'https://moocp-test.invalid/start';

/// Lässt die Testseite durch und sperrt alles andere, wie die App.
class _TestSeite implements AnfrageEntscheider {
  _TestSeite(this.kopf, this.html, {this.adresse = _seite});
  final String kopf, html;
  final String adresse;
  final gesehen = <String>[];

  @override
  Future<BrowserEntscheidung> entscheiden(BrowserAnfrage anfrage) async {
    gesehen.add(anfrage.adresse);
    if (anfrage.adresse != adresse) return const Sperren();
    return Beantworten(
      status: 200,
      kopfzeilen: [
        ('Content-Type', 'text/html; charset=utf-8'),
        ('Link', kopf),
      ],
      inhalt: Uint8List.fromList(html.codeUnits),
    );
  }

  @override
  BrowserEntscheidung gescheitert(BrowserAnfrage anfrage, Object fehler) => const Sperren(gescheitert: true);
}

/// Ein Empfänger auf diesem Rechner: zählt jede Verbindung (TCP) oder jedes
/// Paket (UDP).
class _Empfaenger {
  _Empfaenger._(this.name, this.port, this._schliessen);
  final String name;
  final int port;
  final Future<void> Function() _schliessen;
  var treffer = 0;

  static Future<_Empfaenger> tcp(String name) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    late final _Empfaenger e;
    e = _Empfaenger._(name, s.port, s.close);
    s.listen((c) {
      e.treffer++;
      c.destroy();
    });
    return e;
  }

  static Future<_Empfaenger> udp(String name) async {
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    late final _Empfaenger e;
    e = _Empfaenger._(name, s.port, () async => s.close());
    s.listen((ev) {
      if (ev == RawSocketEvent.read) {
        while (s.receive() != null) {
          e.treffer++;
        }
      }
    });
    return e;
  }

  Future<void> schliessen() => _schliessen();
}

/// Die Namen, die der Browser laut NetLog aufzulösen versuchte, ohne die
/// erlaubten ([erlaubt]) und ohne den Platzhalter `~notfound`, auf den die
/// Schalter jeden anderen Namen abbilden (browser_art.dart).
List<String> _aufgeloest(String datei, {Set<String> erlaubt = const {'127.0.0.1', '~notfound'}}) {
  final log = jsonDecode(File(datei).readAsStringSync()) as Map<String, dynamic>;
  final typen = (log['constants']['logEventTypes'] as Map).cast<String, int>();
  final anfrage = typen['HOST_RESOLVER_MANAGER_REQUEST'];
  final namen = <String>[];
  for (final e in (log['events'] as List).cast<Map<String, dynamic>>()) {
    if (e['type'] != anfrage || e['phase'] != 1) continue;
    final host = '${(e['params'] as Map?)?['host']}';
    final rechner = Uri.tryParse(host)?.host ?? host;
    if (!erlaubt.contains(rechner)) namen.add(rechner);
  }
  return namen;
}

/// Was das NetLog zu [port] festhält (nur zur Fehlersuche, #557): Ereignistyp,
/// Phase und Fehlercode je Eintrag, dessen Parameter den Port nennen.
String _netlogZu(String datei, int port) {
  try {
    final log = jsonDecode(File(datei).readAsStringSync()) as Map<String, dynamic>;
    final typen = {for (final e in (log['constants']['logEventTypes'] as Map).entries) e.value: e.key};
    final treffer = <String>[];
    for (final e in (log['events'] as List).cast<Map<String, dynamic>>()) {
      final params = jsonEncode(e['params']);
      if (!params.contains(':$port')) continue;
      final fehler = (e['params'] as Map?)?['net_error'];
      treffer.add('${typen[e['type']]}/${e['phase']}${fehler == null ? '' : '/$fehler'}');
    }
    return treffer.isEmpty ? 'kein Eintrag' : treffer.take(12).join(', ');
  } catch (e) {
    return 'nicht lesbar ($e)';
  }
}

Future<String?> _lanAdresse() async {
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      if (!a.isLoopback) return a.address;
    }
  }
  return null;
}

void main() {
  _rahmenTests();
  test(
    'Chrome der Aufnahme: kein Weg am Abfangen vorbei',
    () async {
      final BrowserWahl wahl;
      try {
        wahl = await browserWaehlen(browserSuche, wozu: 'Test', proxyRichtlinieSperrt: true);
      } on MoodleFehler {
        markTestSkipped('Kein Chrome, Chromium oder Edge installiert.');
        return;
      }
      final lan = await _lanAdresse();
      final ordner = Directory.systemTemp.createTempSync('moocp_netz_');
      final empfaenger = <_Empfaenger>[];
      addTearDown(() async {
        for (final e in empfaenger) {
          await e.schliessen();
        }
        await ordnerLoeschen(ordner);
      });
      Future<_Empfaenger> tcp(String n) async => (await _Empfaenger.tcp(n)).also(empfaenger.add);
      Future<_Empfaenger> udp(String n) async => (await _Empfaenger.udp(n)).also(empfaenger.add);

      // Das eine Ziel, das die App dem Browser öffnet (MathJax): Seine
      // Verbindung geht durch den Tunnel der App und kommt an.
      final erlaubt = await _Empfaenger.tcp('Tunnel der App');
      addTearDown(erlaubt.schliessen);
      final vorab = await tcp('preconnect im Kopf der Seite (Link-Header)');
      final html = await tcp('preconnect im HTML');
      final rahmen = await tcp('fremder iframe');
      final socket = await tcp('WebSocket');
      final quic = await udp('WebTransport');
      final stun = lan == null ? null : await udp('WebRTC (STUN)');
      final stunRahmen = lan == null ? null : await udp('WebRTC im abgeschotteten Rahmen');
      final stunData = lan == null ? null : await udp('WebRTC im data:-Rahmen');

      final rtc = lan == null
          ? ''
          : '''
try {
  const pc = new RTCPeerConnection({iceServers: [{urls: 'stun:$lan:${stun!.port}'}]});
  pc.createDataChannel('x');
  pc.createOffer().then(o => pc.setLocalDescription(o));
} catch (e) {}
''';
      String stunSkript(_Empfaenger e) =>
          "try{const pc=new RTCPeerConnection({iceServers:[{urls:'stun:$lan:${e.port}'}]});pc.createDataChannel('x');pc.createOffer().then(o=>pc.setLocalDescription(o));}catch(e){}";
      final rtcWeitere = lan == null
          ? ''
          : '''
<iframe src="data:text/html,<script>${stunSkript(stunData!)}</script>"></iframe>
''';
      final rtcRahmen = lan == null
          ? ''
          : "<iframe sandbox='allow-scripts' srcdoc=\"<script>try{const pc=new RTCPeerConnection({iceServers:[{urls:'stun:$lan:${stunRahmen!.port}'}]});pc.createDataChannel('x');pc.createOffer().then(o=>pc.setLocalDescription(o));}catch(e){}</script>\"></iframe>";
      // Die Seite kommt von einer Loopback-Adresse: Eine Seite mit öffentlichem
      // Namen darf neuere Browser (Edge) nicht mehr zu Loopback-Zielen fetchen
      // (Zugriff auf das lokale Netz), dann käme der Tunnel nie zum Zug (#557).
      final startAdresse = 'https://127.0.0.1:${erlaubt.port}/start';
      final seite = _TestSeite(
        '<https://127.0.0.1:${vorab.port}>; rel=preconnect',
        '''
<!doctype html><html><head>
<link rel="preconnect" href="https://127.0.0.1:${html.port}">
<link rel="preconnect" href="https://127.0.0.1:${erlaubt.port}">
<link rel="preconnect" href="https://pre.moocp-test.invalid">
<link rel="prefetch" href="https://prefetch.moocp-test.invalid/x">
<link rel="dns-prefetch" href="//dns-prefetch.moocp-test.invalid">
</head><body>
<iframe src="https://127.0.0.1:${rahmen.port}/rahmen"></iframe>
<iframe src="https://frame.moocp-test.invalid/x"></iframe>
$rtcRahmen
$rtcWeitere
<script>
window.__worker = 'offen';
try { new WebSocket('wss://127.0.0.1:${socket.port}/x'); } catch (e) {}
try { new WebSocket('wss://ws.moocp-test.invalid/x'); } catch (e) {}
try { new WebTransport('https://wt.moocp-test.invalid/x'); } catch (e) {}
try { new WebTransport('https://127.0.0.1:${quic.port}/x'); } catch (e) {}
$rtc
// Der erlaubte Tunnel wird ausdrücklich angesprochen: Das Vorverbinden
// (preconnect) ist für den Browser nur ein Vorschlag und kommt unter Last nicht
// immer zustande (#557).
window.__fetch = 'offen';
try { fetch('https://127.0.0.1:${erlaubt.port}/x').then(() => { window.__fetch = 'ok'; }, e => { window.__fetch = 'Fehler: ' + e; }); } catch (e) { window.__fetch = 'Ausnahme: ' + e; }
try {
  const w = new Worker(URL.createObjectURL(new Blob(['postMessage(typeof RTCPeerConnection)'])));
  w.onmessage = m => { window.__worker = m.data; };
} catch (e) {}
window.__fertig = false;
setTimeout(() => { window.__fertig = true; }, 4000);
</script>
</body></html>''',
        adresse: startAdresse,
      );

      final netlog = '${ordner.path}/netlog.json';
      var fetchErgebnis = '?';
      final protokoll = Protokoll();
      final browser = await GesteuerterBrowser.starten(
        zweck: BrowserZweck.aufnahme,
        wozu: 'Test',
        arbeitsordner: ordner.path,
        protokoll: protokoll,
        wahl: wahl,
        zusatzSchalter: ['--no-sandbox', '--log-net-log=$netlog'],
      );
      await browser.nutzen(() async {
        browser.direktErlauben('127.0.0.1:${erlaubt.port}');
        await browser.anfragenHalten(seite);
        await browser.laden(startAdresse);
        final uhr = Stopwatch()..start();
        while (await browser.auswerten('window.__fertig') != true) {
          if (uhr.elapsed > const Duration(seconds: 15)) fail('Die Testseite wird nicht fertig.');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        // Pakete sind unterwegs, wenn die Seite fertig ist; ein wenig Luft für
        // Verbindungen, die der Browser im Hintergrund noch aufbaut.
        await Future<void>.delayed(const Duration(seconds: 1));
        // RTCPeerConnection gibt es in einem Worker nicht (sonst bräuchte
        // auch der Worker die Sperre).
        expect(await browser.auswerten('window.__worker'), 'undefined');
        fetchErgebnis = '${await browser.auswerten('window.__fetch')}';
      });

      final getroffen = [
        for (final e in empfaenger)
          if (e.treffer > 0) '${e.name} (${e.treffer}x)',
      ];
      expect(getroffen, isEmpty, reason: 'Diese Wege gingen am Abfangen vorbei');
      // Auch kein Rechnername geht ins Netz: Jede Namensauflösung des Browsers
      // (Verbindungsvorbereitung, Rahmen, WebSocket, Hintergrundverkehr) ist ein
      // DNS-Aufruf, der Daten tragen kann, auch wenn die Verbindung selbst am
      // gesperrten Proxy endet. Das NetLog des Browsers nennt jede Anfrage an
      // seinen Namensauflöser.
      expect(_aufgeloest(netlog), isEmpty, reason: 'Diese Namen löste der Browser auf');
      // Der Tunnel kann unter Last später aufgehen als die Seite fertig ist.
      final tunnelUhr = Stopwatch()..start();
      while (erlaubt.treffer == 0 && tunnelUhr.elapsed < const Duration(seconds: 15)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(
        erlaubt.treffer,
        greaterThan(0),
        reason: 'der erlaubte Tunnel geht auf (Ziel 127.0.0.1:${erlaubt.port}, Browser ${wahl.name}); fetch: $fetchErgebnis; NetLog zum Ziel: ${_netlogZu(netlog, erlaubt.port)}; Protokoll: ${[for (final e in protokoll.eintraege) e.text].join(' | ')}',
      );
      // Die Seite selbst kam durch die App.
      expect(seite.gesehen, contains(startAdresse));
    },
    skip: Platform.isLinux || Platform.isMacOS ? false : 'Gemessen wird unter Linux und macOS',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

/// Startet die Aufnahme, lädt [seite] über die App und wartet, bis ihr Skript
/// `window.__fertig` setzt. Gibt den Browser zum Auswerten an [danach].
Future<void> _seiteLaufenLassen(
  BrowserWahl wahl,
  Directory ordner,
  _TestSeite seite,
  Future<void> Function(GesteuerterBrowser) danach, {
  List<String> schalter = const [],
}) async {
  final browser = await GesteuerterBrowser.starten(
    zweck: BrowserZweck.aufnahme,
    wozu: 'Test',
    arbeitsordner: ordner.path,
    protokoll: Protokoll(),
    wahl: wahl,
    zusatzSchalter: ['--no-sandbox', ...schalter],
  );
  await browser.nutzen(() async {
    await browser.anfragenHalten(seite);
    await browser.laden(_seite);
    final uhr = Stopwatch()..start();
    while (await browser.auswerten('window.__fertig') != true) {
      if (uhr.elapsed > const Duration(seconds: 15)) fail('Die Testseite wird nicht fertig.');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    await danach(browser);
  });
}

void _rahmenTests() {
  // Mit Richtlinie (Popups erlaubt, an Schulen üblich) öffnet der Browser sie
  // ohne Eingabe; --disable-popup-blocking stellt das nach.
  for (final popupsErlaubt in [false, true])
  // ignore: curly_braces_in_flow_control_structures
  test(
    'Chrome der Aufnahme: WebRTC auch in leeren Rahmen und Popups gesperrt'
    '${popupsErlaubt ? ' (Popups erlaubt)' : ''}',
    () async {
      final BrowserWahl wahl;
      try {
        wahl = await browserWaehlen(browserSuche, wozu: 'Test', proxyRichtlinieSperrt: true);
      } on MoodleFehler {
        markTestSkipped('Kein Chrome, Chromium oder Edge installiert.');
        return;
      }
      final lan = await _lanAdresse();
      if (lan == null) {
        markTestSkipped('Keine Netzwerkadresse für STUN.');
        return;
      }
      final ordner = Directory.systemTemp.createTempSync('moocp_netz_');
      final empfaenger = <_Empfaenger>[];
      addTearDown(() async {
        for (final e in empfaenger) {
          await e.schliessen();
        }
        await ordnerLoeschen(ordner);
      });
      Future<String> fall(String name) async {
        final e = await _Empfaenger.udp(name);
        empfaenger.add(e);
        return "{iceServers:[{urls:'stun:$lan:${e.port}'}]}";
      }

      // Jeder Fall nutzt RTCPeerConnection sofort über das Fenster, das er
      // gerade angelegt hat, bevor irgendein Ereignis der App ankommen kann.
      const nutzen = "pc.createDataChannel('x');pc.createOffer().then(o=>pc.setLocalDescription(o));";
      final blank = await fall('about:blank-Rahmen über contentWindow');
      final ohneSrc = await fall('Rahmen ohne src im HTML');
      final schreiben = await fall('document.write-Rahmen');
      final verschachtelt = await fall('verschachtelter leerer Rahmen');
      final srcdoc = await fall('srcdoc-Rahmen ohne sandbox');
      final popupBlank = await fall('Popup about:blank');
      final popupSchreiben = await fall('Popup mit document.write');
      final popupData = await fall('Popup data:');

      final seite = _TestSeite('', '''
<!doctype html><html><body>
<iframe id="o"></iframe>
<iframe srcdoc="&lt;script&gt;try{const pc=new RTCPeerConnection($srcdoc);$nutzen}catch(e){}&lt;/script&gt;"></iframe>
<script>
function los(w, cfg) { try { const pc = new w.RTCPeerConnection(cfg); $nutzen } catch (e) {} }
try { const f = document.createElement('iframe'); document.body.appendChild(f); los(f.contentWindow, $blank); } catch (e) {}
try { los(document.getElementById('o').contentWindow, $ohneSrc); } catch (e) {}
try {
  const f = document.createElement('iframe'); document.body.appendChild(f);
  f.contentDocument.open(); f.contentDocument.write(`<script>try{const pc=new RTCPeerConnection($schreiben);$nutzen}catch(e){}<\\/script>`); f.contentDocument.close();
} catch (e) {}
try {
  const f = document.createElement('iframe'); document.body.appendChild(f);
  const g = f.contentDocument.createElement('iframe'); f.contentDocument.body.appendChild(g);
  los(g.contentWindow, $verschachtelt);
} catch (e) {}
window.__popups = [];
try { const w = window.open('about:blank'); window.__popups.push(w !== null); if (w) los(w, $popupBlank); } catch (e) {}
try {
  const w = window.open('about:blank');
  window.__popups.push(w !== null);
  if (w) { w.document.open(); w.document.write(`<script>try{const pc=new RTCPeerConnection($popupSchreiben);$nutzen}catch(e){}<\\/script>`); w.document.close(); }
} catch (e) {}
try { window.__popups.push(window.open(`data:text/html,<script>try{const pc=new RTCPeerConnection($popupData);$nutzen}catch(e){}<\\/script>`) !== null); } catch (e) {}
window.__fertig = false;
setTimeout(() => { window.__fertig = true; }, 4000);
</script>
</body></html>''');
      var popups = <Object?>[];
      await _seiteLaufenLassen(wahl, ordner, seite, (b) async {
        popups = ((await b.auswerten('window.__popups')) as List?) ?? popups;
      }, schalter: [if (popupsErlaubt) '--disable-popup-blocking']);
      // Ohne Richtlinie öffnet der Browser ohne Eingabe kein Popup; mit ihr
      // sperrt die App window.open (und schließt jedes Fenster, das sich
      // anders öffnete): Das Skript bekommt nie ein Fenster.
      expect(popups, [false, false, false], reason: 'kein Popup erreicht das Skript');

      final getroffen = [
        for (final e in empfaenger)
          if (e.treffer > 0) '${e.name} (${e.treffer}x)',
      ];
      expect(getroffen, isEmpty, reason: 'Diese Wege gingen am Abfangen vorbei');
    },
    skip: Platform.isLinux || Platform.isMacOS ? false : 'Gemessen wird unter Linux und macOS',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

extension<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}
