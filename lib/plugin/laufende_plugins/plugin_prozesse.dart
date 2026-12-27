// Start, Neustart, Absturzerkennung, Ausfall und Beenden der Plugin-Prozesse
// (laufende_plugins.dart, E35, E42, E46).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../mcp/werkzeugquelle.dart';
import '../../plattform/plattform.dart';
import '../../protokoll.dart';
import '../app_adresse.dart';
import '../beschreibung.dart' show PluginFehler;
import '../entwicklung.dart';
import '../plugins.dart';
import '../pruefsumme.dart';
import '../schnittstelle.dart';
import '../verbindung.dart';
import '../zeitgrenze.dart';
import '../zustand.dart';
import 'typen.dart';

/// Verwaltet die gestarteten, neu startenden und ausgefallenen Plugin-Prozesse.
class PluginProzesse {
  PluginProzesse({
    required this._protokoll,
    required this.starter,
    required this.startfrist,
    required this.neustartFrist,
    required this.beendenFrist,
    required this._timer,
    required this._zustaende,
    required this._adresseHolen,
    required this._offenAdresse,
    required this._vergeben,
    required this._pluginsQuelle,
    required this._angehaengtQuelle,
    required this._aktiveProfileMerken,
    required this._aktiveProfileEntfernen,
    required this._aktionsMeldungEntfernen,
    required this._werkzeugeMelden,
    required this._istBeendet,
    required this._installationWartet,
    required this._startGesperrt,
    required this._nachPluginEnde,
  });

  final Protokoll _protokoll;
  final ProzessStarter starter;
  final Duration startfrist;
  final Duration neustartFrist;
  final Duration beendenFrist;
  final Zeitgeber _timer;
  final PluginZustaende _zustaende;
  final Future<AppAdresse> Function() _adresseHolen;
  final AppAdresse? Function() _offenAdresse;
  final Set<String> Function({required String ohne}) _vergeben;
  final Plugins? Function() _pluginsQuelle;
  final AngehaengtesPlugin? Function() _angehaengtQuelle;
  final void Function(PluginEintrag) _aktiveProfileMerken;
  final void Function(String ordner) _aktiveProfileEntfernen;
  final void Function(String ordner) _aktionsMeldungEntfernen;
  final void Function() _werkzeugeMelden;
  final bool Function() _istBeendet;

  /// Ob für diesen Ordner ein Update vorbereitet ist.
  final bool Function(String ordner) _installationWartet;

  /// Ob der Ordner gerade ersetzt wird oder auf den Austausch wartet.
  final bool Function(String ordner) _startGesperrt;

  /// Setzt nach dem Ende des Programms das vorbereitete Update ein.
  final Future<void> Function(LaufendesPlugin) _nachPluginEnde;

  /// Ordner, deren Programm gerade gestartet wird.
  final _startOrdner = <String>{};

  final _laufend = <String, LaufendesPlugin>{};
  final _fehler = <String, String>{};

  /// Seit wann ein Plugin nach seinem letzten Neustart läuft (je Ordner);
  /// fehlt, solange es seit dem Start der App nicht neu gestartet wurde.
  final _seitNeustart = <String, Stopwatch>{};

  /// Plugins, die nach einem Absturz gerade neu starten: die Werkzeuge von
  /// vorher, damit sie in der Liste bleiben, und der Neustart, auf den ein
  /// Aufruf wartet.
  final _neustart = <String, ({PluginEintrag eintrag, List<WerkzeugBeschreibung> werkzeuge, Future<void> fertig})>{};

  /// Ausgefallene Plugins mit den Werkzeugen, die sie zuletzt genannt haben;
  /// leer, wenn sie nie welche genannt haben.
  final _ausgefallen = <String, ({PluginEintrag eintrag, List<WerkzeugBeschreibung> werkzeuge})>{};

  /// Prozesse, deren Plugin gerade startet: [alleBeenden] beendet auch sie,
  /// damit keines zurückbleibt, wenn die App während des Starts geschlossen wird.
  final _imStart = <Process, Future<int>>{};

  Iterable<LaufendesPlugin> get laufende => _laufend.values;

  LaufendesPlugin? laufendFuer(String ordner) => _laufend[ordner];

  ({PluginEintrag eintrag, List<WerkzeugBeschreibung> werkzeuge, Future<void> fertig})? neustartFuer(String ordner) =>
      _neustart[ordner];

  /// Warum das Plugin nicht läuft, ein Satz auf Deutsch; null, wenn es läuft
  /// oder nicht gestartet werden sollte.
  String? startfehler(PluginEintrag e) => _fehler[e.ordner];

  /// Ob das Plugin läuft.
  bool laeuft(PluginEintrag e) => _laufend.containsKey(e.ordner);

  /// Ob das Plugin nach einem Absturz gerade neu startet.
  bool startetNeu(PluginEintrag e) => _neustart.containsKey(e.ordner);

  /// Ob das Plugin ausgefallen ist.
  bool ausgefallen(PluginEintrag e) => _ausgefallen.containsKey(e.ordner);

  /// Die Namen der ausgefallenen Plugins, für die Titelzeile.
  List<String> get ausgefalleneNamen => [for (final a in _ausgefallen.values) a.eintrag.anzeigename];

  /// Ob das Programm im Ordner gerade gestartet wird.
  bool startet(String ordner) => _startOrdner.contains(ordner);

  /// Ob das Plugin läuft, startet, neu startet oder ausgefallen ist.
  bool bekannt(String ordner) =>
      startet(ordner) || _laufend.containsKey(ordner) || _neustart.containsKey(ordner) || _ausgefallen.containsKey(ordner);

  /// Wartet, bis ein laufender Start oder Neustart im Ordner abgeschlossen
  /// ist. Danach ist der Prozess eingetragen und lässt sich beenden.
  Future<void> startAbwarten(String ordner) async {
    while (startet(ordner) || _neustart.containsKey(ordner)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Trägt den wartenden Versionswechsel nach dem Programmende aus.
  void neustartAustragen(String ordner) => _neustart.remove(ordner);

  /// Verwirft Fehler und Ausfall eines ersetzten Standes.
  void zustandVerwerfen(String ordner) {
    _fehler.remove(ordner);
    _ausgefallen.remove(ordner);
    _seitNeustart.remove(ordner);
  }

  /// Jedes Plugin mit Werkzeugen in der Liste: laufend, im Neustart,
  /// ausgefallen.
  Iterable<(PluginEintrag, List<WerkzeugBeschreibung>)> alleWerkzeuge() sync* {
    for (final l in _laufend.values) {
      yield (l.eintrag, l.verbindung.werkzeuge);
    }
    for (final n in _neustart.values) {
      yield (n.eintrag, n.werkzeuge);
    }
    for (final a in _ausgefallen.values) {
      yield (a.eintrag, a.werkzeuge);
    }
  }

  /// Startet jedes Plugin, dem für seinen jetzigen Stand zugestimmt ist und
  /// das noch nicht läuft, nacheinander in der Reihenfolge von
  /// [Plugins.eintraege].
  Future<void> starten(Plugins plugins) async {
    await plugins.werkzeugeAufraeumen();
    for (final stand in plugins.staende) {
      if (_istBeendet()) return;
      final e = stand.eintrag;
      if (e.verknuepfungsFehler && e.fehler != null) {
        _zustaende.appSetzen(e.ordner, PluginZustandsmeldung(art: PluginZustandsart.problem, text: e.fehler!));
        continue;
      }
      if (stand.zustand == PluginZustand.offen && plugins.verknuepfungenSeitZustimmungGeaendert(e)) {
        const grund =
            'Eine Verknüpfung im Plugin-Ordner hat ein anderes Ziel als bei der Zustimmung; '
            'das Plugin startet nicht, bis Sie erneut zustimmen.';
        _zustaende.appSetzen(e.ordner, const PluginZustandsmeldung(art: PluginZustandsart.problem, text: grund));
        _protokoll.eintrag(Art.fehler, 'Plugin „${e.anzeigename}“ nicht gestartet: $grund');
        continue;
      }
      // Ein Plugin ohne Programm (E46) besteht nur aus Skills: nichts zu starten.
      if (stand.zustand != PluginZustand.zugestimmt || e.ohneProgramm || bekannt(e.ordner) || _startGesperrt(e.ordner)) continue;
      if (_angehaengtQuelle() case final a? when a.plugin.kurzname == e.beschreibung!.kurzname) {
        const grund = 'In diesem Lauf ist ein Entwicklungs-Plugin mit demselben Kurznamen angehängt.';
        _fehler[e.ordner] = grund;
        _protokoll.eintrag(Art.info, 'Plugin „${e.anzeigename}“ nicht gestartet: $grund');
        continue;
      }
      var versuche = 0;
      while (true) {
        versuche++;
        try {
          final laufend = await _starten(e);
          _einsetzen(laufend);
          _protokoll.eintrag(
            Art.info,
            'Plugin ${laufend.name} gestartet (${laufend.verbindung.werkzeuge.length} Werkzeuge)',
          );
          await plugins.werkzeugeMerken(e, laufend.verbindung.werkzeuge);
        } on PluginStartFehler catch (f) {
          if (_istBeendet()) return;
          if (versuche < startversuche) {
            _protokoll.eintrag(
              Art.fehler,
              'Plugin „${e.anzeigename}“ nicht gestartet: ${f.grund} moocp versucht es noch einmal.',
            );
            continue;
          }
          _ausfallen(e, const [], f.grund);
        } on PluginFehler catch (f) {
          _fehler[e.ordner] = f.grund;
          _protokoll.eintrag(Art.fehler, 'Plugin „${e.anzeigename}“ nicht gestartet: ${f.grund}');
        }
        break;
      }
    }
  }

  Future<LaufendesPlugin> _starten(PluginEintrag e) async {
    _startOrdner.add(e.ordner);
    try {
      return await _startenVorbereitet(e);
    } finally {
      _startOrdner.remove(e.ordner);
    }
  }

  Future<LaufendesPlugin> _startenVorbereitet(PluginEintrag e) async {
    final b = e.beschreibung!;
    // Der Rückruf vor jedem Start, auch vor einem Neustart (E46).
    if (_pluginsQuelle()?.rueckrufGrund(e) case final grund?) throw PluginFehler('Zurückgerufen: $grund');
    // Die Schnittstelle vor jedem Start, auch vor einem Neustart
    // (schnittstelle.dart).
    final urteil = schnittstelleUrteil(b.schnittstelle);
    if (urteil != SchnittstellenUrteil.passt) throw PluginFehler(schnittstelleGrund(urteil, b.schnittstelle));
    // Unmittelbar vor dem Start noch einmal, auch vor einem Neustart: Seit der
    // Suche kann jemand Dateien ausgetauscht haben.
    final String summe;
    try {
      summe = await pluginPruefsumme(Directory(e.pfad));
    } on PluginVerknuepfungsFehler catch (f) {
      _zustaende.appSetzen(e.ordner, PluginZustandsmeldung(art: PluginZustandsart.problem, text: f.grund));
      rethrow;
    } on FileSystemException catch (x) {
      throw PluginFehler('Die Dateien des Plugins lassen sich nicht lesen (${x.runtimeType}).');
    }
    if (summe != e.pruefsumme) {
      const grund =
          'Die Dateien oder Verknüpfungen des Plugins haben sich seit der Zustimmung geändert; '
          'moocp fragt beim nächsten Start neu.';
      _zustaende.appSetzen(e.ordner, const PluginZustandsmeldung(art: PluginZustandsart.problem, text: grund));
      throw const PluginFehler(grund);
    }
    if (_istBeendet()) throw const PluginFehler('moocp wurde während des Starts beendet.');
    final AppAdresse adresse;
    try {
      adresse = await _adresseHolen();
    } on SocketException {
      throw const PluginFehler('Die Adresse der App für Plugins ließ sich nicht öffnen.');
    }
    final port = await _freierPort();
    final schluessel = _schluessel();
    adresse.pluginAnmelden(
      b.kurzname,
      e.anzeigename,
      schluessel,
      zusatzadressen: b.zusatzadressen,
      hatWegZurKi: b.hatWegZurKi,
    );
    final Process prozess;
    try {
      prozess = await starter(
        e.programmPfad!,
        [...b.argumente, '--port', '$port'],
        umgebung: {schluesselVariable: schluessel},
        arbeitsordner: e.pfad,
      );
    } on ProcessException {
      adresse.pluginAbmelden(b.kurzname, schluessel);
      throw const PluginFehler('Das Programm des Plugins ließ sich nicht starten.');
    }
    // E11: lesen und verwerfen.
    prozess.stdout.listen((_) {}, onError: (_) {});
    prozess.stderr.listen((_) {}, onError: (_) {});
    var lebt = true;
    final beendet = prozess.exitCode.whenComplete(() => lebt = false);
    _imStart[prozess] = beendet;
    try {
      final verbindung = await PluginVerbindung.verbinden(
        port: port,
        schluessel: schluessel,
        kurzname: b.kurzname,
        vergeben: _vergeben(ohne: e.ordner),
        frist: startfrist,
        timer: _timer,
        weiter: () => lebt && !_istBeendet(),
        adresse: adresse.adresse,
        aktionen: b.aktionen,
        pluginName: e.anzeigename,
        werkzeugeErlaubt: b.werkzeuge,
      );
      if (_istBeendet()) {
        await verbindung.schliessen();
        throw const PluginFehler('moocp wurde während des Starts beendet.');
      }
      return LaufendesPlugin(e, prozess, verbindung, beendet, schluessel);
    } catch (_) {
      adresse.pluginAbmelden(b.kurzname, schluessel);
      await _prozessBeenden(prozess, beendet, frist: beendenFrist);
      rethrow;
    } finally {
      // Only drops the bookkeeping entry. Do not await the removed future here: inside `finally` that would wait for the queued process exit.
      unawaited(_imStart.remove(prozess));
    }
  }

  /// Nimmt ein gestartetes Plugin auf und achtet von nun an darauf, ob sein
  /// Programm unerwartet endet.
  void _einsetzen(LaufendesPlugin l) {
    _laufend[l.eintrag.ordner] = l;
    _aktiveProfileMerken(l.eintrag);
    _fehler.remove(l.eintrag.ordner);
    _zustaende.appEntfernen(l.eintrag.ordner);
    _zustaende.benachrichtigen();
    unawaited(l.beendet.then((code) => _abgestuerzt(l, code)));
  }

  /// Das Programm eines laufenden Plugins ist zu Ende. Hat die App es selbst
  /// beendet, ist das kein Absturz.
  void _abgestuerzt(LaufendesPlugin l, int code) {
    final e = l.eintrag;
    if (_istBeendet() || !identical(_laufend[e.ordner], l)) return;
    _laufend.remove(e.ordner);
    _aktiveProfileEntfernen(e.ordner);
    l.abgestuerzt.complete();
    _offenAdresse()?.pluginAbmelden(e.beschreibung!.kurzname, l.schluessel);
    unawaited(l.verbindung.schliessen());
    _protokoll.eintrag(Art.fehler, 'Plugin ${l.name} unerwartet beendet (Exit-Code $code)');
    if (_installationWartet(e.ordner)) {
      _neustart[e.ordner] = (eintrag: e, werkzeuge: const [], fertig: _nachPluginEnde(l));
      _werkzeugeMelden();
      _zustaende.benachrichtigen();
      return;
    }
    final werkzeuge = l.verbindung.werkzeuge;
    final seit = _seitNeustart[e.ordner];
    if (seit != null && seit.elapsed < neustartFrist) {
      _ausfallen(
        e,
        werkzeuge,
        'Es hat sich binnen ${fristText(neustartFrist)} nach seinem Neustart wieder unerwartet beendet.',
      );
      return;
    }
    _neustart[e.ordner] = (eintrag: e, werkzeuge: werkzeuge, fertig: _neustarten(e, werkzeuge));
    _zustaende.benachrichtigen();
  }

  /// Startet ein ausgefallenes Plugin auf Wunsch der Lehrkraft neu (Knopf
  /// „Neu starten“ im Dialog „Plugins“).
  Future<bool> neustarten(PluginEintrag e) async {
    if (_istBeendet()) return false;
    if (_laufend.containsKey(e.ordner)) return true;
    if (_neustart[e.ordner] case final laufend?) {
      await laufend.fertig;
      return laeuft(e);
    }
    final vorher = _ausgefallen.remove(e.ordner)?.werkzeuge ?? const <WerkzeugBeschreibung>[];
    _fehler.remove(e.ordner);
    _seitNeustart.remove(e.ordner);
    final fertig = _neustarten(e, vorher);
    _neustart[e.ordner] = (eintrag: e, werkzeuge: vorher, fertig: fertig);
    _zustaende.benachrichtigen();
    await fertig;
    return laeuft(e);
  }

  /// Der Neustart nach einem Absturz.
  Future<void> _neustarten(PluginEintrag e, List<WerkzeugBeschreibung> vorher) async {
    // Erst nach einem Schritt, damit _abgestuerzt den Neustart eingetragen
    // hat, bevor er ihn wieder austrägt.
    await Future<void>.delayed(Duration.zero);
    LaufendesPlugin? gestartet;
    try {
      for (var versuche = 1; gestartet == null; versuche++) {
        try {
          gestartet = await _starten(e);
        } on PluginStartFehler catch (f) {
          if (_istBeendet() || versuche >= startversuche) rethrow;
          _protokoll.eintrag(
            Art.fehler,
            'Plugin „${e.anzeigename}“ nicht neu gestartet: ${f.grund} moocp versucht es noch einmal.',
          );
        }
      }
    } on PluginFehler catch (f) {
      _neustart.remove(e.ordner);
      if (!_istBeendet()) _ausfallen(e, vorher, f.grund);
      return;
    } catch (x) {
      _neustart.remove(e.ordner);
      if (!_istBeendet()) _ausfallen(e, vorher, 'Der Neustart ist gescheitert (${x.runtimeType}).');
      return;
    }
    final l = gestartet;
    _neustart.remove(e.ordner);
    _seitNeustart[e.ordner] = Stopwatch()..start();
    _einsetzen(l);
    _protokoll.eintrag(Art.info, 'Plugin ${l.name} neu gestartet (${l.verbindung.werkzeuge.length} Werkzeuge)');
    try {
      await _pluginsQuelle()?.werkzeugeMerken(e, l.verbindung.werkzeuge);
    } catch (x) {
      _protokoll.eintrag(Art.fehler, 'Werkzeugliste des Plugins ${l.name} nicht gemerkt (${x.runtimeType})');
    }
  }

  void _ausfallen(PluginEintrag e, List<WerkzeugBeschreibung> werkzeuge, String grund) {
    _ausgefallen[e.ordner] = (eintrag: e, werkzeuge: werkzeuge);
    _fehler[e.ordner] = grund;
    _protokoll.eintrag(
      Art.fehler,
      'Plugin ${pluginProtokollName(e)} ausgefallen: $grund Es lässt sich in den Einstellungen unter „Plugins“ neu starten.',
    );
    _zustaende.benachrichtigen();
  }

  /// Beendet ein einzelnes laufendes Plugin (etwa vor dem Deinstallieren),
  /// meldet seinen Schlüssel an der Adresse der App ab und verwirft seinen
  /// Fehler- oder Ausfallzustand. With [forUpdate], a call still running ends
  /// with the message that it is not repeated.
  Future<void> pluginBeenden(PluginEintrag e, {bool forUpdate = false}) async {
    final l = _laufend.remove(e.ordner);
    _aktiveProfileEntfernen(e.ordner);
    _fehler.remove(e.ordner);
    _ausgefallen.remove(e.ordner);
    _seitNeustart.remove(e.ordner);
    _aktionsMeldungEntfernen(e.ordner);
    _werkzeugeMelden();
    if (l == null) return;
    if (forUpdate && !l.abgestuerzt.isCompleted) {
      l.endedForUpdate = true;
      l.abgestuerzt.complete();
    }
    if (e.beschreibung case final b?) _offenAdresse()?.pluginAbmelden(b.kurzname, l.schluessel);
    await l.verbindung.endeMelden();
    await l.verbindung.schliessen();
    await _prozessBeenden(l.prozess, l.beendet, frist: beendenFrist);
    _protokoll.eintrag(Art.info, 'Plugin ${l.name} beendet');
  }

  /// Beendet alle laufenden und gerade startenden Plugin-Prozesse parallel.
  Future<void> alleBeenden() async {
    final alle = _laufend.values.toList();
    _laufend.clear();
    await Future.wait([
      for (final MapEntry(key: prozess, value: beendet) in _imStart.entries.toList())
        _prozessBeenden(prozess, beendet, frist: beendenFrist),
      for (final l in alle)
        () async {
          await l.verbindung.endeMelden();
          await l.verbindung.schliessen();
          await _prozessBeenden(l.prozess, l.beendet, frist: beendenFrist);
          _protokoll.eintrag(Art.info, 'Plugin ${l.name} beendet');
        }(),
    ]);
  }

  static Future<void> _prozessBeenden(
    Process prozess,
    Future<int> beendet, {
    Duration frist = const Duration(seconds: 3),
  }) async {
    try {
      await prozess.stdin.close();
    } catch (_) {
      // Das Rohr ist schon zu, weil der Prozess fort ist.
    }
    try {
      await beendet.timeout(frist);
      return;
    } on TimeoutException {
      await prozessbaumBeenden(prozess);
    }
    // Hart beendet endet er gleich; wartet die App nicht darauf, bliebe
    // er in Tests noch einen Augenblick in der Prozessliste.
    await beendet.timeout(const Duration(seconds: 3), onTimeout: () => -1);
  }

  static Future<int> _freierPort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  /// 32 Bytes aus dem sicheren Zufall. Steht in keinem Protokoll.
  static String _schluessel() {
    final zufall = Random.secure();
    return base64Url.encode([for (var i = 0; i < 32; i++) zufall.nextInt(256)]).replaceAll('=', '');
  }
}
