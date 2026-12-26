// Der Anmelde-Browser (E41) auf dem gesteuerten Browser
// (gesteuerter_browser.dart): Er wählt, startet und räumt auf wie bei den
// Bildschirmfotos. Die Regeln für diesen Browser stehen in
// anmelde_browser.dart.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../plattform/browser_art.dart';
import '../plattform/browser_start.dart';
import '../plattform/browser_suche.dart';
import '../protokoll.dart';
import '../testschalter.dart';
import 'anmelde_browser.dart';
import 'browser_adapter.dart';
import 'cdp_adapter.dart';
import 'gesteuerter_browser.dart';

/// Öffnet den Anmelde-Browser als gesteuerten Browser.
class GesteuerterAnmeldeStarter implements AnmeldeBrowserStarter {
  GesteuerterAnmeldeStarter({
    required this.arbeitsordner,
    required this.protokoll,
    this.suche,
    this.starter,
    this.adapter,
    this.browserWahl,
    this.ohneFenster = false,
    this.zusatzArgumente = const [],
    this.anlaufgrenze = const Duration(seconds: 30),
    this.hartBeenden,
  }) {
    // [browserWahl], [adapter], [zusatzArgumente] und [ohneFenster] sind nur für
    // Tests da (main.dart gibt sie nie mit) und werfen außerhalb des
    // Testbetriebs. Sie öffnen so keinen Weg im Betrieb: Der Browser bleibt
    // sichtbar und an der Pipe. Ein Port für die Fernsteuerung (E18) ist nie
    // erlaubt, auch im Test nicht: Er erreichte jedes Konto des Rechners.
    if (!testbetriebAktiv && (ohneFenster || browserWahl != null || adapter != null || zusatzArgumente.isNotEmpty)) {
      throw StateError('Browserwahl, Zusatzschalter und ein Anmelde-Browser ohne Fenster gibt es nur im Test.');
    }
    if (zusatzArgumente.any(fernsteuerungOhnePipe)) {
      throw StateError('Der Anmelde-Browser wird nie über einen Port gesteuert.');
    }
  }

  /// Der Ordner, in dem das Wegwerf-Profil entsteht (der Arbeitsordner).
  final String arbeitsordner;
  final Protokoll protokoll;
  final BrowserSuche? suche;
  final BrowserStarter? starter;
  final BrowserAdapterBau? adapter;

  /// Fertig gewählter Browser (Tests); sonst die Suche ([browserWaehlen]).
  final BrowserWahl? browserWahl;

  /// Nur im Test: Der Browser läuft ohne Fenster.
  final bool ohneFenster;

  /// Weitere Schalter (im Test `--no-sandbox` als Container-Benutzer).
  final List<String> zusatzArgumente;
  final Duration anlaufgrenze;
  final Future<int> Function(Directory profil, String programm)? hartBeenden;

  @override
  Future<AnmeldeBrowser> oeffnen(Uri adresse) async {
    final browser = await GesteuerterBrowser.starten(
      zweck: BrowserZweck.anmeldung,
      wozu: 'Anmeldung im Browser',
      arbeitsordner: arbeitsordner,
      protokoll: protokoll,
      suche: suche,
      starter: starter,
      adapter: adapter,
      wahl: browserWahl,
      zusatzSchalter: zusatzArgumente,
      ohneFenster: ohneFenster,
      anlaufgrenze: anlaufgrenze,
      hartBeenden: hartBeenden,
    );
    return await beiFehlerAufraeumen(() async {
      browser.cookiesPruefen();
      final anmelde = GesteuerterAnmeldeBrowser._(browser);
      await browser.oeffnenUndVerfolgen(adresse.toString());
      unawaited(browser.seiteGeschlossen.then((_) => anmelde._vonLehrkraft()));
      return anmelde;
    }, browser.schliessen);
  }
}

class GesteuerterAnmeldeBrowser implements AnmeldeBrowser {
  GesteuerterAnmeldeBrowser._(this._browser);

  final GesteuerterBrowser _browser;
  final _zu = Completer<void>();
  var _beendet = false;

  /// Nur im Test (testschalter.dart): führt ein Skript in der Seite aus. Der
  /// Integrationstest klickt damit den Anmeldeknopf, den im Betrieb die
  /// Lehrkraft klickt; die App selbst klickt und tippt nie.
  @visibleForTesting
  Future<Object?> skriptFuerTest(String js) {
    if (!testbetriebAktiv) throw StateError('Nur im Test.');
    return _browser.auswerten(js);
  }

  /// Nur im Test: schließt den Browser, wie es die Lehrkraft mit dem Fenster
  /// tut. Aufgeräumt wird dabei nichts; die App erfährt es nur vom Ende des
  /// Browsers.
  @visibleForTesting
  Future<void> fensterSchliessenFuerTest() async {
    if (!testbetriebAktiv) throw StateError('Nur im Test.');
    // Beide sind selbst nur Testhilfen und werfen außerhalb des Testbetriebs.
    // ignore: invalid_use_of_visible_for_testing_member
    await (_browser.adapterFuerTest as CdpAdapter).browserSchliessenFuerTest();
  }

  void _vonLehrkraft() {
    if (!_beendet && !_zu.isCompleted) _zu.complete();
  }

  @override
  Stream<Uri> get navigationen => _browser.navigationen;

  @override
  Future<void> get geschlossenVonLehrkraft => _zu.future;

  @override
  Future<Map<String, String>> cookies(Uri instanz) => _browser.cookiesVon(instanz);

  @override
  Future<Object?> auswerten(String js) => _browser.auswerten(js);

  @override
  Future<void> schliessen() async {
    if (_beendet) return;
    _beendet = true;
    await _browser.schliessen();
  }
}
