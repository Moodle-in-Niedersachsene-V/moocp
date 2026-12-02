// Edge oder Chrome als Anmelde-Browser (E41), gesteuert über die Pipe des
// Browsers der Bildschirmfotos (E18, E28), nie über einen Port. Die Schnittstelle
// und die Regeln für diesen Browser stehen in anmelde_browser.dart.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../plattform/browser_start.dart';
import '../plattform/plattform.dart';
import '../protokoll.dart';
import '../testschalter.dart';
import 'anmelde_browser.dart';
import 'bildschirmfoto.dart' show browserWaehlen;
import 'browser_sitzung.dart';
import 'cdp_pipe.dart';
import 'moodle_zugang.dart' show MoodleFehler;

/// Die Schalter des Anmelde-Browsers. Nie ein Port: Die Steuerung läuft über
/// die Pipe. Ohne `--headless`, weil die Lehrkraft in dem Fenster arbeitet;
/// [ohneFenster] nur für den Integrationstest.
List<String> anmeldeBrowserArgumente({
  required Directory profil,
  bool ohneFenster = false,
}) => [
  if (ohneFenster) '--headless=new',
  '--remote-debugging-pipe',
  '--user-data-dir=${profil.path}',
  '--no-first-run',
  '--no-default-browser-check',
  '--disable-extensions',
  '--disable-sync',
  '--disable-default-apps',
  '--disable-component-update',
  '--password-store=basic',
  '--window-size=1000,900',
  'about:blank',
];

/// Edge oder Chrome über die Pipe.
class ChromeAnmeldeBrowserStarter implements AnmeldeBrowserStarter {
  ChromeAnmeldeBrowserStarter({
    required this.arbeitsordner,
    required this.protokoll,
    PlattformBrowser? plattform,
    BrowserStarter? starter,
    this.browserWahl,
    this.ohneFenster = false,
    this.zusatzArgumente = const [],
    this.anlaufgrenze = const Duration(seconds: 30),
    this.hartBeenden,
  }) : plattform = plattform ?? plattformBrowser,
       starter = starter ?? browserStarter {
    // [browserWahl], [zusatzArgumente] und [ohneFenster] sind nur für Tests da
    // (main.dart gibt sie nie mit) und werfen außerhalb des Testbetriebs. Sie
    // öffnen so keinen Weg im Betrieb: Der Browser bleibt sichtbar und an der
    // Pipe. Ein Port für die Fernsteuerung (E18) ist nie erlaubt, auch im Test
    // nicht: Er erreichte jedes Konto des Rechners.
    if (!testbetriebAktiv && (ohneFenster || browserWahl != null || zusatzArgumente.isNotEmpty)) {
      throw StateError('Browserwahl, Zusatzschalter und ein Anmelde-Browser ohne Fenster gibt es nur im Test.');
    }
    if (zusatzArgumente.any((a) => a.startsWith('--remote-debugging-port') || a.startsWith('--remote-debugging-address'))) {
      throw StateError('Der Anmelde-Browser wird nie über einen Port gesteuert.');
    }
  }

  /// Der Ordner, in dem das Wegwerf-Profil entsteht (der Arbeitsordner).
  final String arbeitsordner;
  final Protokoll protokoll;
  final PlattformBrowser plattform;
  final BrowserStarter starter;

  /// Browser und Name, fertig gewählt (Tests); sonst [browserWaehlen].
  final (String, String)? browserWahl;

  /// Nur im Test: Der Browser läuft ohne Fenster.
  final bool ohneFenster;

  /// Weitere Schalter (im Test `--no-sandbox` als Container-Benutzer).
  final List<String> zusatzArgumente;
  final Duration anlaufgrenze;
  final Future<int> Function(Directory profil, String programm)? hartBeenden;

  @override
  Future<AnmeldeBrowser> oeffnen(Uri adresse) async {
    final (name, programm) =
        browserWahl ??
        await browserWaehlen(
          plattform,
          wozu: 'Anmeldung über die Moodle-Seite',
        );
    final profil = await browserProfilAnlegen(starter, arbeitsordner);
    BrowserProzess? proz;
    CdpPipe? pipe;
    Future<void> raeumen() => browserBeenden(
      pipe,
      proz,
      profil,
      programm,
      protokoll,
      hartBeenden ?? plattform.prozesseBeenden,
    );
    return await beiFehlerAufraeumen(() async {
      try {
        proz = await starter.starten(programm, [
          ...anmeldeBrowserArgumente(profil: profil, ohneFenster: ohneFenster),
          ...zusatzArgumente,
        ], profil);
      } on BrowserStartFehler catch (x) {
        throw MoodleFehler('$name startet nicht: ${x.meldung}');
      }
      final laufend = proz!;
      final p = pipe = CdpPipe(laufend.eingang, laufend.senden);
      // Die Pipe steht, bevor irgendeine Seite geladen wird: Antwortet der
      // Browser nicht auf sie, gibt es keinen zweiten Weg (kein Port).
      try {
        await p.senden('Browser.getVersion').timeout(anlaufgrenze);
      } on TimeoutException {
        throw MoodleFehler(
          '$name antwortet nicht auf die Pipe-Steuerung (--remote-debugging-pipe) -- vermutlich ist er zu alt '
          'oder eine Richtlinie verbietet die Fernsteuerung. Es wurde nichts von Moodle geladen.',
        );
      } on MoodleFehler {
        throw MoodleFehler(
          '$name hat die Pipe-Steuerung sofort geschlossen -- er startet nicht oder kennt '
          '--remote-debugging-pipe nicht. Es wurde nichts von Moodle geladen.',
        );
      }
      final (seite, zielId) = await browserSeiteAnhaengenMitZiel(
        p,
        name,
        anlaufgrenze,
      );
      final b = ChromeAnmeldeBrowser._(p, seite, zielId, raeumen);
      await b._vorbereiten(adresse);
      return b;
    }, raeumen);
  }
}

class ChromeAnmeldeBrowser implements AnmeldeBrowser {
  ChromeAnmeldeBrowser._(this._pipe, this._seite, this._zielId, this._raeumen);

  final CdpPipe _pipe;
  final CdpSitzung _seite;
  final Future<void> Function() _raeumen;
  final _navigationen = StreamController<Uri>();
  final _zu = Completer<void>();
  var _beendet = false;
  final String _zielId;

  /// Nur im Test (testschalter.dart): führt ein Skript in der Seite aus. Der
  /// Integrationstest klickt damit den Anmeldeknopf, den im Betrieb die
  /// Lehrkraft klickt; die App selbst klickt und tippt nie.
  @visibleForTesting
  Future<Object?> skriptFuerTest(String js) async {
    if (!testbetriebAktiv) throw StateError('Nur im Test.');
    final r = await _seite.senden('Runtime.evaluate', {
      'expression': js,
      'returnByValue': true,
    });
    return (r['result'] as Map?)?['value'];
  }

  /// Nur im Test: schließt den Browser, wie es die Lehrkraft mit dem Fenster tut.
  @visibleForTesting
  Future<void> fensterSchliessenFuerTest() async {
    if (!testbetriebAktiv) throw StateError('Nur im Test.');
    await _pipe.senden('Browser.close').catchError((_) => <String, dynamic>{});
  }

  @override
  Stream<Uri> get navigationen => _navigationen.stream;

  @override
  Future<void> get geschlossenVonLehrkraft => _zu.future;

  Future<void> _vorbereiten(Uri adresse) async {
    // Der Browser endet (Fenster zu, Prozess weg): Die Pipe schließt.
    unawaited(_pipe.ende.then((_) => _vonLehrkraft()));
    _pipe.alleEreignisse.listen((e) {
      if (e['method'] == 'Target.targetDestroyed' &&
          (e['params'] as Map?)?['targetId'] == _zielId) {
        _vonLehrkraft();
      }
    });
    _seite.ereignisse.listen((e) {
      if (e['method'] != 'Page.frameNavigated') return;
      final rahmen = ((e['params'] as Map?)?['frame'] as Map?);
      // Nur der oberste Rahmen; eingebettete (iframe) zählen nicht.
      if (rahmen == null || rahmen['parentId'] != null) return;
      final u = Uri.tryParse('${rahmen['url']}');
      if (u != null && !_navigationen.isClosed) _navigationen.add(u);
    });
    // Das Ziel steht seit dem Anhängen fest: Schließt die Lehrkraft die Seite,
    // gilt die Anmeldung als abgebrochen, auch wenn der Browser weiterläuft.
    // Nicht verfolgt werden neue Fenster und Tabs (window.open, target=_blank):
    // Ihre Navigationen und ihr Schließen sieht die App nicht. Eine Anmeldung,
    // die dort endet, beendet die Frist von 15 Minuten (sso_anmeldung.dart).
    await _pipe.senden('Target.setDiscoverTargets', {'discover': true});
    await _seite.senden('Page.enable');
    await _seite.senden('Page.navigate', {'url': adresse.toString()});
  }

  void _vonLehrkraft() {
    if (!_beendet && !_zu.isCompleted) _zu.complete();
  }

  @override
  Future<Map<String, String>> cookies(Uri instanz) async {
    // Network.getCookies liefert, was der Browser an diese Adresse sendet --
    // Cookies des Instanz-Rechners (und seiner Elternzone), nie die des
    // Anbieters. Zur Sicherheit zusätzlich nach Rechner gefiltert.
    final r = await _seite.senden('Network.getCookies', {
      'urls': [instanz.replace(path: '/', query: '').toString()],
    });
    return cookiesFuerRechner(
      ((r['cookies'] as List?) ?? const []).cast<Map>(),
      instanz.host,
    );
  }

  @override
  Future<void> schliessen() async {
    if (_beendet) return;
    _beendet = true;
    try {
      await _raeumen();
    } finally {
      if (!_navigationen.isClosed) await _navigationen.close();
    }
  }
}

/// Aus [cookies] (Antwort von `Network.getCookies`) die, die zum Rechner [host]
/// gehören: Cookies genau dieses Rechners und die einer Elternzone
/// (`.schule.example`), die der Browser an ihn sendet; nie die eines anderen
/// Rechners oder eines Unterrechners. Bei gleichem Namen gilt der letzte.
Map<String, String> cookiesFuerRechner(Iterable<Map> cookies, String host) {
  final h = host.toLowerCase();
  final ergebnis = <String, String>{};
  for (final c in cookies) {
    final domain = '${c['domain']}'.toLowerCase();
    final ohnePunkt = domain.startsWith('.') ? domain.substring(1) : domain;
    if (ohnePunkt == h || h.endsWith('.$ohnePunkt')) {
      ergebnis['${c['name']}'] = '${c['value']}';
    }
  }
  return ergebnis;
}
