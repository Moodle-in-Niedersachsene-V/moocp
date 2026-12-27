// Der gesteuerte Browser: alles, was zu einem Browser gehört, den die App
// startet -- für Bildschirmfotos (E18, E28) und die SSO-Anmeldung (E41):
//
//   - wählen, in fester Reihenfolge und nie gegen eine Richtlinie;
//   - starten, mit einem privaten Wegwerf-Profil;
//   - jede Anfrage anhalten und einer Entscheidung vorlegen;
//   - eine Seite laden, in ihr messen, einen Bereich aufnehmen;
//   - Navigationen des obersten Rahmens melden und die Cookies genau eines
//     Rechners lesen;
//   - schließen und das Profil löschen, auf jedem Ausgang.
//
// Fail closed: Kommt der Steuerkanal nicht zustande, scheitert der Start, bevor
// etwas von Moodle geladen wird; einen anderen Kanal versucht die App nicht.
// Das Protokoll der Fernsteuerung spricht ein Adapter (browser_adapter.dart).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../plattform/browser_art.dart';
import '../plattform/browser_start.dart';
import '../plattform/browser_suche.dart';
import '../plattform/plattform.dart';
import '../protokoll.dart';
import '../zeit_takt.dart';
import 'browser_adapter.dart';
import 'browser_entscheidung.dart';
import 'cdp_adapter.dart';
import 'moodle_antwort.dart' show MoodleAbgebrochen, MoodleFehler;
import 'netzsperre.dart';

/// Ein gewählter Browser: seine Art und der Pfad seines Programms. [name] ist,
/// was Meldungen nennen (Vorgabe: der Name der Art).
class BrowserWahl {
  BrowserWahl(this.art, this.programm, {String? name}) : name = name ?? art.anzeige;
  final BrowserArt art;
  final String programm;
  final String name;
}

/// Der erste Browser in der Suchreihenfolge, der da ist und dessen
/// Fernsteuerung die Verwaltung nicht abgeschaltet hat. Fehlt einer nur wegen
/// der Richtlinie, sagt der Fehler das. [wozu] nennt in der Meldung, wofür er
/// gebraucht wird. Mit [proxyRichtlinieSperrt] (Bildschirmfotos) fällt auch ein
/// Browser weg, dessen Proxy die Verwaltung per Richtlinie festlegt: Sie
/// überstimmt den gesperrten Proxy der App (E28), und die Startprüfung
/// (netzsperre.dart) sähe es erst, nachdem der Browser schon Verbindungen
/// aufgebaut hat.
Future<BrowserWahl> browserWaehlen(
  BrowserSuche suche, {
  required String wozu,
  bool proxyRichtlinieSperrt = false,
}) async {
  final verboten = <BrowserArt>[];
  final mitProxy = <BrowserArt, String>{};
  for (final art in suche.arten) {
    final pfad = await suche.programm(art);
    if (pfad == null) continue;
    if (await suche.fernsteuerungVerboten(art)) {
      verboten.add(art);
      continue;
    }
    if (proxyRichtlinieSperrt) {
      final proxy = await suche.proxyRichtlinie(art);
      if (proxy != null) {
        mitProxy[art] = proxy;
        continue;
      }
    }
    return BrowserWahl(art, pfad);
  }
  if (verboten.isNotEmpty || mitProxy.isNotEmpty) {
    throw MoodleFehler(
      '${[
        if (verboten.isNotEmpty)
          'Auf diesem Rechner ist die Fernsteuerung von ${verboten.map((a) => a.anzeige).join(' und ')} per Richtlinie '
              'abgeschaltet (${{for (final a in verboten) a.richtlinie}.join(', ')})',
        if (mitProxy.isNotEmpty)
          'Auf diesem Rechner legt die Verwaltung per Richtlinie den Proxy von '
              '${[for (final e in mitProxy.entries) '${e.key.anzeige} (${e.value})'].join(' und ')} fest; '
              'damit lässt sich die Netzsperre der App nicht sicherstellen',
      ].join('. ')} -- ohne einen anderen Browser gibt es keine $wozu. '
      'Das entscheidet die Verwaltung des Rechners; die App umgeht es nicht.',
    );
  }
  final namen = [for (final a in suche.arten) a.anzeige];
  final weder = namen.length == 1
      ? namen.single
      : '${namen.sublist(0, namen.length - 1).join(', ')} noch ${namen.last}';
  throw MoodleFehler(
    'Weder $weder ist zu finden -- ohne einen davon gibt es keine $wozu.',
  );
}

/// Der Adapter zum Protokoll der Art.
BrowserAdapter adapterFuer(BrowserArt art, BrowserProzess prozess) => switch (art.protokoll) {
  BrowserProtokoll.cdp => CdpAdapter(prozess),
};

/// Ein laufender Browser der App.
class GesteuerterBrowser {
  GesteuerterBrowser._(this.name, this._programm, this._profil, this._protokoll, this._hartBeenden, this._netz);

  /// Der Name, den Meldungen nennen.
  final String name;
  final String _programm;
  final Directory _profil;
  final Protokoll _protokoll;
  final Future<int> Function(Directory profil, String programm) _hartBeenden;

  /// Der gesperrte Proxy eines Bildschirmfotos (netzsperre.dart); null bei der
  /// Anmeldung.
  final Netzsperre? _netz;
  BrowserProzess? _prozess;
  BrowserAdapter? _adapter;
  var _abgebrochen = false;
  Future<void>? _schliessen;

  /// Unterwegs befindliche Anfragen und die letzte Regung, für die Ruhe nach
  /// dem Laden ([laden]).
  var _unterwegs = 0;
  var _zuletzt = DateTime.now();

  /// Wählt einen Browser, legt sein Profil in [arbeitsordner] an, startet ihn
  /// für [zweck] und baut den Steuerkanal auf. Scheitert das, ist nichts mehr
  /// zu schließen. Erfüllt sich [abbruch], endet der Browser sofort.
  ///
  /// [suche], [starter], [wahl], [adapter], [zusatzSchalter] und [ohneFenster]
  /// sind für Tests austauschbar. [anlaufgrenze] ist die Zeit, in der der
  /// Browser auf den Steuerkanal antworten muss.
  static Future<GesteuerterBrowser> starten({
    required BrowserZweck zweck,
    required String wozu,
    required String arbeitsordner,
    required Protokoll protokoll,
    BrowserSuche? suche,
    BrowserStarter? starter,
    BrowserWahl? wahl,
    BrowserAdapterBau? adapter,
    List<String> zusatzSchalter = const [],
    bool ohneFenster = false,
    Future<void>? abbruch,
    Duration anlaufgrenze = const Duration(seconds: 30),
    Future<int> Function(Directory profil, String programm)? hartBeenden,
  }) async {
    if (zusatzSchalter.any(fernsteuerungOhnePipe)) {
      throw StateError('Ein Browser der App wird nie über einen Port gesteuert.');
    }
    final gewaehlt = wahl ?? await browserWaehlen(
      suche ?? browserSuche,
      wozu: wozu,
      proxyRichtlinieSperrt: zweck == BrowserZweck.aufnahme,
    );
    final st = starter ?? browserStarter;
    final netz = zweck == BrowserZweck.aufnahme ? await Netzsperre.oeffnen(protokoll) : null;
    final Directory profil;
    try {
      profil = await st.profilAnlegen(arbeitsordner);
    } on BrowserStartFehler catch (x) {
      await netz?.schliessen();
      // Ein Profil ohne private Rechte wird nie benutzt.
      throw MoodleFehler(
        'Das Profil des Browsers ließ sich nicht anlegen: ${x.meldung}',
      );
    }
    final b = GesteuerterBrowser._(
      gewaehlt.name,
      gewaehlt.programm,
      profil,
      protokoll,
      hartBeenden ?? plattformProzesse.prozesseBeenden,
      netz,
    );
    try {
      final BrowserProzess prozess;
      try {
        prozess = b._prozess = await st.starten(gewaehlt.programm, [
          ...gewaehlt.art.schalter(
            zweck,
            profil: profil.path,
            ohneFenster: ohneFenster,
            proxy: netz?.proxyAdresse,
          ),
          ...zusatzSchalter,
        ], profil);
      } on BrowserStartFehler catch (x) {
        throw MoodleFehler('${gewaehlt.name} startet nicht: ${x.meldung}');
      }
      final a = b._adapter = adapter != null ? adapter(prozess) : adapterFuer(gewaehlt.art, prozess);
      if (abbruch != null) {
        unawaited(
          abbruch.then((_) {
            if (b._schliessen != null) return null;
            b._abgebrochen = true;
            return prozess.beenden();
          }),
        );
      }
      await a.verbinden(gewaehlt.name, anlaufgrenze);
      if (netz != null) await a.netzAbriegeln(netz, grenze: anlaufgrenze);
      return b;
    } catch (x) {
      await b.schliessen();
      // Der Client wartet nicht mehr: nicht der Fehler der gekappten Verbindung.
      if (b._abgebrochen && x is MoodleFehler) throw MoodleAbgebrochen();
      rethrow;
    }
  }

  /// Führt [tun] aus und schließt den Browser, wie immer es ausgeht. Hat der
  /// Client abgebrochen, endet der Aufruf mit [MoodleAbgebrochen].
  Future<T> nutzen<T>(Future<T> Function() tun) async {
    try {
      return await tun();
    } on MoodleFehler {
      if (_abgebrochen) throw MoodleAbgebrochen();
      rethrow;
    } finally {
      await schliessen();
    }
  }

  BrowserAdapter get _a => _adapter!;

  /// Nur für Testhilfen, die am Adapter vorbei nichts nachstellen können.
  @visibleForTesting
  BrowserAdapter get adapterFuerTest => _a;

  BrowserFaehigkeiten get faehigkeiten => _a.faehigkeiten;

  /// Scheitert, wenn der Browser das Druckmedium nicht vortäuschen kann: lieber
  /// kein Bild als stillschweigend ein anderes.
  void druckPruefen() {
    if (!faehigkeiten.druckEmulation) {
      throw MoodleFehler('$name kann „wie gedruckt“ nicht -- kein Bild. Ohne druck erneut aufrufen.');
    }
  }

  Future<void> druckEmulieren() {
    druckPruefen();
    return _a.druckEmulieren();
  }

  /// Hält ab jetzt jede Anfrage des Browsers an und legt sie [entscheider] vor.
  Future<void> anfragenHalten(AnfrageEntscheider entscheider) {
    if (!faehigkeiten.abgeschotteteRahmen) {
      throw MoodleFehler(
        '$name kann nicht jede Anfrage anhalten (abgeschottete Rahmen) -- ohne das gibt es keine Bildschirmfotos.',
      );
    }
    return _a.anfragenHalten((g) => unawaited(_entscheiden(entscheider, g)));
  }

  Future<void> _entscheiden(AnfrageEntscheider entscheider, GehalteneAnfrage g) async {
    // Nach dem Schließen bekommt keine Anfrage mehr eine Entscheidung.
    if (_schliessen != null) return;
    _unterwegs++;
    _zuletzt = DateTime.now();
    Future<void> umsetzen(BrowserEntscheidung e) {
      for (final z in e.zeilen) {
        _protokoll.eintrag(z.art, z.text);
      }
      return g.beantworten(e);
    }

    try {
      await umsetzen(await entscheider.entscheiden(g.anfrage));
    } catch (x) {
      // Jeder Fehler endet hier: Die Anfrage läuft ohne Warten, ein Fehler, der
      // durchrutschte, wäre ein „unerwarteter Fehler" der App. Nach dem
      // Schließen braucht, was noch unterwegs war (etwa eine Schrift), keine
      // Antwort mehr.
      if (_schliessen != null) return;
      try {
        await umsetzen(entscheider.gescheitert(g.anfrage, x));
      } on MoodleFehler {
        // Die Seite ist schon weiter; nichts mehr zu tun.
      }
    } finally {
      _unterwegs--;
      _zuletzt = DateTime.now();
    }
  }

  /// Öffnet dem Browser des Bildschirmfotos einen Tunnel zu [ziel]
  /// (`rechner:port`), über den gesperrten Proxy der App (netzsperre.dart).
  void direktErlauben(String ziel) => _netz?.erlauben(ziel);

  Future<void> fensterSetzen(int breite, int hoehe) => _a.fensterSetzen(breite, hoehe);

  Future<void> vorJederSeite(String skript) => _a.vorJederSeite(skript);

  /// Lädt [adresse] und wartet, bis die Seite geladen ist ([frist]) und dann
  /// [ruhe] lang keine Anfrage mehr kommt, höchstens [ruheHoechstens].
  Future<void> laden(
    String adresse, {
    Duration frist = const Duration(seconds: 90),
    Duration ruhe = const Duration(milliseconds: 1500),
    Duration ruheHoechstens = const Duration(seconds: 30),
  }) async {
    final geladen = Completer<void>();
    geladen.future.ignore();
    final abo = _a.seiteGeladen.listen((_) {
      if (!geladen.isCompleted) geladen.complete();
    });
    unawaited(
      _a.verbindungBeendet.then((_) {
        if (!geladen.isCompleted) {
          geladen.completeError(MoodleFehler('Browser: Verbindung beendet.'));
        }
      }),
    );
    try {
      _zuletzt = DateTime.now();
      await _a.navigieren(adresse);
      await geladen.future.timeout(
        frist,
        onTimeout: () => throw MoodleFehler('Die Seite lädt nicht zu Ende (${frist.inSeconds} s).'),
      );
      final ende = DateTime.now().add(ruheHoechstens);
      while (true) {
        final jetzt = DateTime.now();
        if (!jetzt.isBefore(ende)) break;
        final vergangen = jetzt.difference(_zuletzt);
        if (_unterwegs <= 0 && vergangen >= ruhe) break;
        final bisEnde = ende.difference(jetzt);
        final warte = _unterwegs > 0
            ? const Duration(milliseconds: 50)
            : (ruhe - vergangen);
        final begrenzt = warte > const Duration(milliseconds: 200) ? const Duration(milliseconds: 200) : warte;
        await Future<void>.delayed(begrenzt < bisEnde ? begrenzt : bisEnde);
      }
    } finally {
      await abo.cancel();
    }
  }

  /// Der Wert des Skripts [js] in der Seite.
  Future<Object?> auswerten(String js) => _a.auswerten(js);

  Future<Uint8List> aufnehmen(Ausschnitt a) => _a.aufnehmen(a);

  /// Beginnt, [navigationen] und [seiteGeschlossen] zu melden, und lässt die
  /// Seite [adresse] laden, ohne auf sie zu warten: Der Browser gehört ab dann
  /// der Lehrkraft.
  Future<void> oeffnenUndVerfolgen(String adresse) async {
    await _a.navigationenVerfolgen();
    await _a.navigieren(adresse);
  }

  Stream<Uri> get navigationen => _a.navigationen;

  Stream<({String seite, String ziel})> get anforderungen => _a.anforderungen;

  Future<void> get seiteGeschlossen => _a.seiteGeschlossen;

  /// Scheitert, wenn der Browser keine Cookies lesen lässt.
  void cookiesPruefen() {
    if (!faehigkeiten.cookieZugriff) {
      throw MoodleFehler('$name gibt seine Cookies nicht her -- damit gibt es keine Anmeldung im Browser.');
    }
  }

  /// Die Cookies, die der Browser an die Instanz [instanz] sendet, als Name
  /// und Wert -- nur für diesen einen Rechner, nie die eines Anbieters.
  Future<Map<String, String>> cookiesVon(Uri instanz) async {
    cookiesPruefen();
    // Gefragt wird nach dem, was der Browser an den Pfad der Instanz sendet:
    // Moodle setzt das Sitzungscookie auf den Pfad der wwwroot (`/schule/`),
    // und an `/` sendet der Browser es dann nicht (#197). Zur Sicherheit
    // zusätzlich nach Rechner gefiltert.
    final pfad = instanz.path.endsWith('/') ? instanz.path : '${instanz.path}/';
    return cookiesFuerRechner(await _a.cookies(instanz.replace(path: pfad, query: '')), instanz.host);
  }

  /// Beendet den Browser samt Hilfsprozessen und löscht das Profil. Mehrfach
  /// aufrufbar. Regulär über den Steuerkanal ([BrowserAdapter.beenden]). Ging
  /// das nicht -- der Browser antwortet nicht, hängt --, endet der gestartete
  /// Prozess hart ([BrowserProzess.beenden]) und, falls das Profil dann noch
  /// festgehalten wird, jeder Prozess mit diesem Profil im Aufruf
  /// ([PlattformProzesse.prozesseBeenden]): Edge startet sich bisweilen neu und
  /// läuft in einem anderen Prozess weiter (gemessen), die Nummer des
  /// gestarteten sagt dann nichts. Was dabei misslingt, steht im Protokoll; ein
  /// Rest im Arbeitsordner verschwindet spätestens beim nächsten Leeren.
  Future<void> schliessen() => _schliessen ??= _raeumen();

  Future<void> _raeumen() async {
    try {
      await _adapter?.beenden();
    } catch (_) {
      // Prozess und Profil kommen trotzdem dran.
    }
    final proz = _prozess;
    if (proz != null) {
      // Gibt der Browser sich selbst auf, spart das den harten Weg.
      await proz.beendet.timeout(const Duration(seconds: 3), onTimeout: () => -1);
      try {
        await proz.beenden();
      } catch (_) {
        // Unten kommt das Profil dran.
      }
    }
    await _netz?.schliessen();
    if (await _profilLoeschen(10)) return;
    final n = await _hartBeenden(_profil, _programm);
    if (n != 0) {
      _protokoll.eintrag(
        Art.info,
        'Browser hart beendet: ${n < 0 ? 'Zahl unbekannt' : '$n Prozess(e)'}',
      );
    }
    if (await _profilLoeschen(20)) return;
    _protokoll.eintrag(
      Art.fehler,
      'Browserprofil nicht gelöscht: ${_profil.path} -- beim nächsten Leeren des Arbeitsordners',
    );
  }

  /// Löscht den Profilordner; ein Browser, der gerade endet, hält ihn kurz fest,
  /// darum mehrere [versuche] mit gestaffeltem Abstand (25 ms bis 500 ms).
  Future<bool> _profilLoeschen(int versuche) async {
    for (var i = 0; i < versuche; i++) {
      try {
        if (await _profil.exists()) await _profil.delete(recursive: true);
        return true;
      } on FileSystemException {
        await Future<void>.delayed(
          naechsterTakt(i, const Duration(milliseconds: 500), stufen: dateiSperreStufen),
        );
      }
    }
    return false;
  }
}

/// Aus [cookies] die, die zum Rechner [host] gehören: Cookies genau dieses
/// Rechners und die einer Elternzone (`.schule.example`), die der Browser an
/// ihn sendet; nie die eines anderen Rechners oder eines Unterrechners. Bei
/// gleichem Namen gilt der letzte.
Map<String, String> cookiesFuerRechner(Iterable<BrowserCookie> cookies, String host) {
  final h = host.toLowerCase();
  final ergebnis = <String, String>{};
  for (final c in cookies) {
    final domain = c.domain.toLowerCase();
    final ohnePunkt = domain.startsWith('.') ? domain.substring(1) : domain;
    if (ohnePunkt == h || h.endsWith('.$ohnePunkt')) {
      ergebnis[c.name] = c.wert;
    }
  }
  return ergebnis;
}
