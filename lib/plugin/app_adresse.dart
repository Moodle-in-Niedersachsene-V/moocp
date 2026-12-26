// Die Adresse der App für Plugins (E35): dünner lokaler HTTP- und
// Sicherheits-Adapter auf 127.0.0.1, getrennt vom MCP-Server der KI-Werkzeuge,
// ein Server für alle Plugins und alle Instanzprofile.
//
// Aufgaben dieses Adapters: lokales Binden, Host-/Origin-Schutz gegen
// DNS-Rebinding (E6), zeitkonstante Bearer-Authentifizierung, 1-MB-Body-Framing,
// Aufruf-/Sitzungs-Token-Zuordnung und Routing. Teilaufgaben liegen unter
// `lib/plugin/app_adresse/` (typen.dart, http_schutz.dart, endpunkte.dart).
//
// Die drei tiefen Plugin-Laufzeitmodule ohne HttpRequest-Abhängigkeit liegen
// daneben:
// - moodle_lesen.dart ([MoodleLeser]): Positivlisten-/Datenschutzprüfung,
//   Hauptbereich-Extraktion und Datei-Weiterleitung.
// - lauf.dart ([LaufSteuerung]): Lauf-Lebenszyklus, Gleichzeitigkeits-Sperre,
//   10-Minuten-Auffrischung der Teilnehmendennamen und Lesen/Herunterladen
//   über Zusatzadressen.
// - moodle_schreiben.dart ([ZusatzSchreiber]): Einzel- und Sammelfreigaben
//   (E45), Codewarnungs-Ausnahmen (E43), Kennungs-Ausgabe/-Einlösung und
//   Schreibzähler.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../mcp/werkzeugquelle.dart';
import '../profil.dart';
import '../protokoll.dart';
import 'ablage.dart';
import 'app_adresse/endpunkte.dart';
import 'app_adresse/http_schutz.dart';
import 'app_adresse/typen.dart';
import 'beschreibung.dart' show Zusatzadresse;
import 'datenschutz.dart';
import 'dialoge.dart';
import 'downloads.dart';
import 'lauf.dart';
import 'moodle_lesen.dart';
import 'moodle_schreiben.dart';
import 'zeitgrenze.dart';
import 'zustand.dart';

export 'app_adresse/typen.dart' hide AktiverAufruf, AngemeldetesPlugin, angemeldeterAufrufErstellen;
export 'klartext.dart' show einzeilig;
export 'lauf.dart' show pfadLaufBeenden, pfadLaufBeginnen, pfadZusatzDatei, pfadZusatzLesen;
export 'moodle_lesen.dart' show KontextArt, pfadMoodleDatei, pfadMoodleLesen, pfadWerkzeug;
export 'moodle_schreiben.dart'
    show collectiveLineMax, collectiveOperationsMax, pathCollectiveApproval, pfadZusatzFreigabe, pfadZusatzSchreiben;

/// Die Adresse der App für Plugins: der HTTP-Server, die angemeldeten Plugins
/// mit ihren Schlüsseln und die laufenden Aufrufe mit ihren Token.
class AppAdresse {
  AppAdresse._(
    this._server,
    this._protokoll,
    this.anfrageHoechstens,
    PluginDialoge? dialoge,
    this.pruefung,
    this._downloads,
    this._ablage,
    this._profileQuelle,
    this._jetzt,
    this.zustaende,
  ) : _moodleLeser = MoodleLeser(pruefung: pruefung, ablage: _ablage) {
    _endpunkte = AppAdresseEndpunkte(
      protokoll: _protokoll,
      dialoge: dialoge,
      pruefung: pruefung,
      ablage: _ablage,
      zustaende: zustaende,
      moodleLeser: _moodleLeser,
    );
  }

  /// Nach dieser Zeit lädt moocp in einer Plugin-Sitzung die Teilnehmendennamen
  /// eines laufenden Laufs beim nächsten Lesen oder Herunterladen über eine
  /// Zusatzadresse neu.
  static const laufNamenAlter = LaufSteuerung.namenAlter;

  /// Öffnet den Server auf 127.0.0.1 mit einem freien Port.
  static Future<AppAdresse> starten(
    Protokoll protokoll, {
    int anfrageHoechstens = 1024 * 1024,
    PluginDialoge? dialoge,
    Datenschutzpruefung? pruefung,
    PluginDownloads? downloads,
    PluginAblage? ablage,
    Iterable<PluginProfil> Function()? profile,
    DateTime Function()? jetzt,
    PluginZustaende? zustaende,
  }) async {
    final s = pruefung ?? Datenschutzpruefung();
    for (final f in downloads?.pfadformen ?? const <String>{}) {
      s.pfadSperren(f);
    }
    for (final f in ablage?.pfadformen ?? const <String>{}) {
      s.pfadSperren(f, herkunft: Herkunft.datenOrdner);
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final a = AppAdresse._(
      server,
      protokoll,
      anfrageHoechstens,
      dialoge,
      s,
      downloads,
      ablage,
      profile,
      jetzt ?? DateTime.now,
      zustaende ?? PluginZustaende(),
    );
    server.listen(a._bearbeiten, onError: (Object _) {});
    protokoll.eintrag(Art.info, 'Adresse der App für Plugins: ${a.adresse}');
    return a;
  }

  final HttpServer _server;
  final Protokoll _protokoll;
  final int anfrageHoechstens;
  final PluginDownloads? _downloads;
  final PluginAblage? _ablage;
  final Iterable<PluginProfil> Function()? _profileQuelle;
  final DateTime Function() _jetzt;
  final MoodleLeser _moodleLeser;
  late final AppAdresseEndpunkte _endpunkte;

  Iterable<PluginProfil> _profile() => _profileQuelle?.call() ?? const [];

  /// Die gemeldeten Zustände der Plugins (zustand.dart).
  final PluginZustaende zustaende;

  /// Die Namen und Pfade der Datenschutzprüfung, je Plugin; sie bleiben, auch
  /// wenn sich ein Plugin mit neuem Schlüssel anmeldet.
  final Datenschutzpruefung pruefung;

  /// Die Adresse, wie sie beim initialize an das Plugin geht.
  Uri get adresse => Uri.parse('http://127.0.0.1:${_server.port}');

  /// Die angemeldeten Plugins nach Kurzname.
  final _plugins = <String, AngemeldetesPlugin>{};

  /// Die laufenden Aufrufe und Aktionen nach Token (`Moocp-Aufruf`).
  final _aufrufe = <String, AktiverAufruf>{};

  /// Die laufenden Plugin-Sitzungen nach Token (`Moocp-Sitzung`).
  final _sitzungen = <String, AktiverAufruf>{};

  bool _beendet = false;

  AktiverAufruf _aufrufErzeugen({
    required KontextArt art,
    required String token,
    required String kurzname,
    required String profil,
    required AufrufKontext kontext,
    String? werkzeug,
    void Function()? aufraeumen,
    bool arbeitsordnerErlaubt = true,
    bool warAngemeldet = false,
    AufrufUhr? uhr,
  }) {
    final lauf = LaufSteuerung(leser: _moodleLeser, downloads: _downloads, jetzt: _jetzt);
    final schreiben = ZusatzSchreiber(leser: _moodleLeser, laufend: () => lauf.laufend);
    return AktiverAufruf(
      token: token,
      kontext: PluginKontext(
        art: art,
        kurzname: kurzname,
        profil: profil,
        werkzeug: werkzeug,
        kontext: kontext,
        uhr: uhr,
        aufraeumen: aufraeumen,
      ),
      lauf: lauf,
      schreiben: schreiben,
      arbeitsordnerErlaubt: arbeitsordnerErlaubt,
      warAngemeldet: warAngemeldet,
    );
  }

  /// Meldet das Plugin [kurzname] mit seinem [schluessel] an, unter [name]
  /// für Protokoll und Freigabe, mit den [zusatzadressen] seines
  /// zugestimmten Stands. Ein früherer Schlüssel und frühere Plugin-Sitzungen
  /// desselben Plugins gelten danach nicht mehr.
  void pluginAnmelden(
    String kurzname,
    String name,
    String schluessel, {
    List<Zusatzadresse> zusatzadressen = const [],
    bool hatWegZurKi = true,
  }) {
    sitzungenFuerPluginBeenden(kurzname);
    _plugins[kurzname] = AngemeldetesPlugin(
      PluginInfo(
        kurzname: kurzname,
        name: name,
        zusatzadressen: List.unmodifiable(zusatzadressen),
        hatWegZurKi: hatWegZurKi,
      ),
      utf8.encode(schluessel),
    );
    zustaende.entfernen(kurzname);
  }

  /// Meldet das Plugin [kurzname] ab, wenn [schluessel] noch der angemeldete
  /// ist: Sein Programm ist zu Ende. Alle seine Plugin-Sitzungen enden damit,
  /// und der gemeldete Zustand des Plugins verfällt. Ein schon neu
  /// angemeldeter Schlüssel bleibt.
  void pluginAbmelden(String kurzname, String schluessel) {
    final pl = _plugins[kurzname];
    if (pl != null && schluesselGleich(pl.schluessel, utf8.encode(schluessel))) {
      _plugins.remove(kurzname);
      sitzungenFuerPluginBeenden(kurzname);
      zustaende.entfernen(kurzname);
    }
  }

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen des Plugins [kurzname].
  void sitzungenFuerPluginBeenden(String kurzname) {
    for (final s in _sitzungen.values.where((s) => s.kontext.kurzname == kurzname).toList()) {
      _sitzungBeenden(s);
    }
    for (final a
        in _aufrufe.values
            .where((a) => a.kontext.art == KontextArt.aktion && a.kontext.kurzname == kurzname)
            .toList()) {
      _aufrufBeenden(a);
    }
  }

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen im Instanzprofil
  /// [profilKennung] (etwa beim Abmelden oder Entfernen des Profils).
  void sitzungenFuerProfilBeenden(String profilKennung) {
    for (final s in _sitzungen.values.where((s) => s.kontext.profil == profilKennung).toList()) {
      _sitzungBeenden(s);
    }
    for (final a
        in _aufrufe.values
            .where((a) => a.kontext.art == KontextArt.aktion && a.kontext.profil == profilKennung)
            .toList()) {
      _aufrufBeenden(a);
    }
  }

  /// Prüft alle laufenden Plugin-Sitzungen und Aktionen gegen die aktuellen
  /// Profile und beendet jede, deren Profil fehlt, nicht mehr angemeldet ist
  /// oder in dem das Plugin ausgeschaltet wurde.
  void sitzungenAbgleichen() {
    final aktionen = _aufrufe.values.where((a) => a.kontext.art == KontextArt.aktion).toList();
    if (_sitzungen.isEmpty && aktionen.isEmpty) return;
    final nachKennung = {for (final p in _profile()) p.profil.kennung: p};
    for (final s in _sitzungen.values.toList()) {
      final p = nachKennung[s.kontext.profil];
      if (p == null ||
          !p.aktiv(s.kontext.kurzname) ||
          !p.kontext.moodle.anmeldungBesteht ||
          p.kontext.moodle.basis == null) {
        _sitzungBeenden(s);
      }
    }
    for (final a in aktionen) {
      final p = nachKennung[a.kontext.profil];
      if (p == null ||
          !p.aktiv(a.kontext.kurzname) ||
          (a.warAngemeldet && (!p.kontext.moodle.anmeldungBesteht || p.kontext.moodle.basis == null))) {
        _aufrufBeenden(a);
      }
    }
  }

  void _sitzungBeenden(AktiverAufruf s) {
    s.beenden();
    if (identical(_sitzungen[s.token], s)) _sitzungen.remove(s.token);
  }

  void _aufrufBeenden(AktiverAufruf a) {
    a.kontext.uhr?.stoppen();
    a.beenden();
    if (identical(_aufrufe[a.token], a)) _aufrufe.remove(a.token);
  }

  /// Meldet einen Aufruf des Plugins [kurzname] an: Sein Token gilt von nun
  /// an für dieses Plugin, bis [AngemeldeterAufruf.ende] gerufen wird (der
  /// Aufruf ist fertig) oder der Client abbricht. Ohne [WerkzeugAufruf.kontext]
  /// gilt das Token nie.
  AngemeldeterAufruf aufrufAnmelden(
    String kurzname,
    WerkzeugAufruf aufruf, {
    bool arbeitsordnerErlaubt = true,
    AufrufUhr? uhr,
  }) {
    final kontext = aufruf.kontext;
    if (kontext == null || aufruf.token.isEmpty || _beendet) return angemeldeterAufrufErstellen(() {}, null);
    final a = _aufrufErzeugen(
      art: KontextArt.aufruf,
      token: aufruf.token,
      kurzname: kurzname,
      werkzeug: aufruf.name,
      kontext: kontext,
      profil: aufruf.profil.kennung,
      arbeitsordnerErlaubt: arbeitsordnerErlaubt,
      uhr: uhr,
    );
    _aufrufe[aufruf.token] = a;
    _moodleLeser.lehrkraftSperren(
      kurzname,
      kontext,
      hatWegZurKi: _plugins[kurzname]?.info.hatWegZurKi ?? true,
    );
    void ende() => _aufrufBeenden(a);

    unawaited(aufruf.abbruch.then((_) => ende()));
    return angemeldeterAufrufErstellen(ende, a);
  }

  /// Meldet eine Aktion des Plugins [kurzname] an (Klick der Lehrkraft,
  /// Kontext „Aktion“).
  AngemeldeterAufruf aktionAnmelden(
    String kurzname, {
    required String token,
    required Profil profil,
    required AufrufKontext kontext,
    Future<void>? abbruch,
    AufrufUhr? uhr,
  }) {
    if (token.isEmpty || _beendet) return angemeldeterAufrufErstellen(() {}, null);
    final moodle = kontext.moodle;
    late final AktiverAufruf a;
    void beiAbmeldung() => _aufrufBeenden(a);
    a = _aufrufErzeugen(
      art: KontextArt.aktion,
      token: token,
      kurzname: kurzname,
      kontext: kontext,
      profil: profil.kennung,
      aufraeumen: () => moodle.abmeldeHoererEntfernen(beiAbmeldung),
      warAngemeldet: moodle.anmeldungBesteht && moodle.basis != null,
      uhr: uhr,
    );
    _aufrufe[token] = a;
    moodle.abmeldeHoererHinzufuegen(beiAbmeldung);
    _moodleLeser.lehrkraftSperren(
      kurzname,
      kontext,
      hatWegZurKi: _plugins[kurzname]?.info.hatWegZurKi ?? true,
    );
    void ende() => _aufrufBeenden(a);

    if (abbruch != null) unawaited(abbruch.then((_) => ende()));
    return angemeldeterAufrufErstellen(ende, a);
  }

  /// Schließt den Server; jedes Token und jeder Schlüssel gilt danach nicht
  /// mehr.
  Future<void> beenden() async {
    if (_beendet) return;
    _beendet = true;
    for (final a in _aufrufe.values) {
      a.beenden();
    }
    _aufrufe.clear();
    for (final s in _sitzungen.values.toList()) {
      _sitzungBeenden(s);
    }
    _sitzungen.clear();
    _plugins.clear();
    zustaende.allePluginMeldungenEntfernen();
    await _server.close(force: true);
  }

  Iterable<ZusatzSchreiber> _mitbetroffeneSchreiber(PluginInfo plugin, PluginKontext kontext) =>
      kontext.art == KontextArt.aufruf
      ? const []
      : [
          for (final x in _aufrufe.values)
            if (!x.kontext.vorbei &&
                x.kontext.art == KontextArt.aufruf &&
                x.kontext.kurzname == plugin.kurzname &&
                x.kontext.profil == kontext.profil)
              x.schreiben,
        ];

  Future<void> _bearbeiten(HttpRequest r) async {
    PluginAntwort antwort;
    try {
      antwort = await _antwort(r);
    } catch (x) {
      // Nur der Typ (E11): Der Text eines Fehlers könnte Inhalte tragen.
      _protokoll.eintrag(Art.fehler, 'Adresse der App für Plugins: unerwarteter Fehler (${x.runtimeType})');
      antwort = pluginFehler(500, 'Unerwarteter Fehler in moocp.');
    }
    await antwortSchreiben(r, antwort);
  }

  Future<PluginAntwort> _antwort(HttpRequest r) async {
    if (!hostErlaubt(r)) {
      _protokoll.eintrag(Art.gesperrt, 'Anfrage an die Adresse der App für Plugins abgewiesen (Host oder Origin)');
      r.response.persistentConnection = false;
      return pluginFehler(HttpStatus.forbidden, 'Abgewiesen: Host oder Origin ist nicht erlaubt.');
    }
    final plugin = _pluginAus(r);
    if (plugin == null) {
      _protokoll.eintrag(Art.gesperrt, 'Anfrage an die Adresse der App für Plugins ohne gültigen Schlüssel abgewiesen');
      r.response.persistentConnection = false;
      return pluginFehler(HttpStatus.unauthorized, 'Nicht angemeldet.');
    }
    final funktion = _funktionen[r.uri.path];
    if (funktion == null) {
      r.response.persistentConnection = false;
      return pluginFehler(HttpStatus.notFound, 'Diese Funktion gibt es nicht.');
    }
    if (r.method != 'POST') {
      r.response.persistentConnection = false;
      return pluginFehler(HttpStatus.methodNotAllowed, 'Nur POST.');
    }
    final daten = await anfrageInhaltLesen(r, anfrageHoechstens: anfrageHoechstens);
    if (daten case final PluginAntwort fehler) return fehler;
    final kopf = _kontextAus(r, plugin);
    if (kopf.doppelt) {
      _protokoll.eintrag(
        Art.gesperrt,
        '${plugin.info.aufrufer}: Anfrage an ${r.uri.path} mit beiden Kontext-Köpfen abgewiesen',
      );
      return pluginFehler(
        HttpStatus.badRequest,
        'Entweder $aufrufKopf oder $sitzungKopf senden, nicht beides zugleich.',
      );
    }
    if (kopf.token != null && kopf.kontext == null || kopf.token == null && funktion.mitAufruf) {
      _protokoll.eintrag(
        Art.gesperrt,
        '${plugin.info.aufrufer}: Anfrage an ${r.uri.path} ohne gültiges '
        '${kopf.kopf == sitzungKopf ? 'Sitzungs-Token' : 'Aufruf-Token'} abgewiesen',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        kopf.token == null
            ? 'Diese Funktion braucht im Kopf $aufrufKopf das Token des Aufrufs (moocp/aufruf aus _meta) '
                  'oder im Kopf $sitzungKopf das Token einer Plugin-Sitzung.'
            : kopf.kopf == sitzungKopf
            ? 'Das Token gehört zu keiner laufenden Plugin-Sitzung dieses Plugins; es gilt nur, solange die Sitzung '
                  'besteht.'
            : 'Das Token gehört zu keinem laufenden Aufruf dieses Plugins; es gilt nur, solange der Aufruf '
                  'läuft und nicht abgebrochen ist.',
      );
    }
    return funktion.ausfuehren(this, plugin, kopf.kontext, daten as Map<String, Object?>);
  }

  /// Das Plugin zum Schlüssel im Kopf; null ohne Schlüssel oder mit einem,
  /// den die App nicht kennt. Jeder angemeldete Schlüssel wird ganz
  /// verglichen, ohne früh abzubrechen.
  AngemeldetesPlugin? _pluginAus(HttpRequest r) {
    final kopf = r.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!kopf.startsWith('Bearer ')) return null;
    final schluessel = utf8.encode(kopf.substring('Bearer '.length));
    if (schluessel.isEmpty) return null;
    AngemeldetesPlugin? treffer;
    for (final pl in _plugins.values) {
      if (schluesselGleich(pl.schluessel, schluessel)) treffer = pl;
    }
    return treffer;
  }

  /// Das Token aus `Moocp-Aufruf` oder `Moocp-Sitzung` und der gültige Kontext
  /// dieses Plugins (Aufruf, Aktion oder Plugin-Sitzung).
  ({String? kopf, String? token, AktiverAufruf? kontext, bool doppelt}) _kontextAus(
    HttpRequest r,
    AngemeldetesPlugin plugin,
  ) {
    final aToken = r.headers.value(aufrufKopf)?.trim();
    final sToken = r.headers.value(sitzungKopf)?.trim();
    final hatA = aToken != null && aToken.isNotEmpty;
    final hatS = sToken != null && sToken.isNotEmpty;
    if (hatA && hatS) return (kopf: null, token: null, kontext: null, doppelt: true);
    if (hatA) {
      final a = _aufrufe[aToken];
      return (
        kopf: aufrufKopf,
        token: aToken,
        kontext: a != null && !a.kontext.vorbei && a.kontext.kurzname == plugin.info.kurzname ? a : null,
        doppelt: false,
      );
    }
    if (hatS) {
      final s = _sitzungen[sToken];
      return (
        kopf: sitzungKopf,
        token: sToken,
        kontext: s != null && !s.kontext.vorbei && s.kontext.kurzname == plugin.info.kurzname ? s : null,
        doppelt: false,
      );
    }
    return (kopf: null, token: null, kontext: null, doppelt: false);
  }

  static final _funktionen = <String, _Funktion>{
    pfadProfile: const _Funktion(mitAufruf: false, ausfuehren: _profileGeben),
    pfadSitzungBeginnen: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeginnen),
    pfadSitzungBeenden: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeendenFunktion),
    pfadProtokoll: _Funktion(mitAufruf: false, ausfuehren: (a, pl, au, d) => a._endpunkte.protokollSchreiben(pl, au, d)),
    pfadArbeitsordner: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.arbeitsordnerGeben(pl, au, d)),
    pfadWerkzeug: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.werkzeugAufrufen(pl, au, d)),
    for (final (pfad, art) in [
      (pfadAuswahl, PluginDialogArt.auswahl),
      (pfadEingabe, PluginDialogArt.eingabe),
      (pfadPfadwahl, PluginDialogArt.pfad),
      (pfadHinweis, PluginDialogArt.hinweis),
    ])
      pfad: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.dialogZeigen(art, pl, au, d)),
    pfadFreigabe: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.freigabeAnfragen(pl, au, d)),
    pfadMoodleLesen: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._moodleLeser.lesen(pl.info, au!.kontext, d)),
    pfadMoodleDatei: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._moodleLeser.datei(pl.info, au!.kontext, d)),
    pfadZusatzFreigabe: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => au!.schreiben.freigabeAnfragen(pl.info, au.kontext, d)),
    pathCollectiveApproval: _Funktion(
      mitAufruf: true,
      ausfuehren: (a, pl, au, d) => au!.schreiben.sammelfreigabeAnfragen(pl.info, au.kontext, d),
    ),
    pfadZusatzSchreiben: _Funktion(
      mitAufruf: true,
      ausfuehren: (a, pl, au, d) => au!.schreiben.schreiben(
        pl.info,
        au.kontext,
        d,
        mitbetroffen: () => a._mitbetroffeneSchreiber(pl.info, au.kontext),
      ),
    ),
    pfadLaufBeginnen: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => au!.lauf.beginnen(pl.info, au.kontext, d)),
    pfadLaufBeenden: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, _) async => au!.lauf.beenden(pl.info, au.kontext)),
    pfadZusatzLesen: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => au!.lauf.zusatzLesen(pl.info, au.kontext, d)),
    pfadZusatzDatei: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => au!.lauf.zusatzDatei(pl.info, au.kontext, d)),
    pfadNamen: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.namenSperren(pl, au, d)),
    pfadPfade: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => a._endpunkte.pfadeSperren(pl, au, d)),
    pfadDatenordner: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, _) => ablageDatenordner(a._ablage, a.pruefung, pl.info.kurzname),
    ),
    pfadEinstellungenSetzen: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, d) => ablageEinstellungenSetzen(a._ablage, pl.info.kurzname, d),
    ),
    pfadEinstellungenLesen: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, d) => ablageEinstellungenLesen(a._ablage, pl.info.kurzname, d),
    ),
    pfadGeheimnisSetzen: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, d) => ablageGeheimnisSetzen(a._ablage, pl.info.kurzname, d),
    ),
    pfadGeheimnisLesen: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, d) => ablageGeheimnisLesen(a._ablage, pl.info.kurzname, d),
    ),
    pfadGeheimnisLoeschen: _Funktion(
      mitAufruf: false,
      ausfuehren: (a, pl, _, d) => ablageGeheimnisLoeschen(a._ablage, pl.info.kurzname, d),
    ),
    pfadZustand: _Funktion(mitAufruf: false, ausfuehren: (a, pl, au, d) => a._endpunkte.zustandMelden(pl, au, d)),
  };

  /// `POST /v1/profile` `{}`: die Instanzprofile, in denen dieses Plugin
  /// eingeschaltet ist.
  static Future<PluginAntwort> _profileGeben(
    AppAdresse a,
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    return (
      status: HttpStatus.ok,
      json: {
        'profile': [
          for (final p in a._profile())
            if (p.aktiv(plugin.info.kurzname))
              {
                'profil': p.profil.mcpName,
                'kennung': p.profil.kennung,
                'name': p.profil.name,
                'angemeldet': p.kontext.moodle.angemeldet && p.kontext.moodle.basis != null,
              },
        ],
      },
    );
  }

  /// `POST /v1/sitzung/beginnen` `{"profil": "moodle"}`: beginnt eine
  /// Plugin-Sitzung für das genannte Instanzprofil.
  static Future<PluginAntwort> _sitzungBeginnen(
    AppAdresse a,
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final profilName = daten['profil'];
    if (profilName is! String || profilName.trim().isEmpty) {
      return pluginFehler(
        HttpStatus.badRequest,
        'profil fehlt: der technische Name des Instanzprofils (wie in $pfadProfile).',
      );
    }
    final gesucht = profilName.trim();
    final treffer = a._profile().where((p) => p.profil.mcpName == gesucht && p.aktiv(plugin.info.kurzname)).firstOrNull;
    if (treffer == null) {
      a._protokoll.eintrag(
        Art.gesperrt,
        '${plugin.info.aufrufer}: Plugin-Sitzung abgewiesen (Profil nicht vorhanden oder Plugin dort ausgeschaltet)',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Das Plugin ist in diesem Instanzprofil nicht eingeschaltet oder das Profil gibt es nicht.',
      );
    }
    final moodle = treffer.kontext.moodle;
    if (!moodle.angemeldet || moodle.basis == null) return MoodleLeser.nichtAngemeldet();
    final token = aufrufToken();
    late final AktiverAufruf sitzung;
    void beiAbmeldung() => a._sitzungBeenden(sitzung);
    sitzung = a._aufrufErzeugen(
      art: KontextArt.sitzung,
      token: token,
      kurzname: plugin.info.kurzname,
      kontext: treffer.kontext,
      profil: treffer.profil.kennung,
      aufraeumen: () => moodle.abmeldeHoererEntfernen(beiAbmeldung),
    );
    a._sitzungen[token] = sitzung;
    moodle.abmeldeHoererHinzufuegen(beiAbmeldung);
    a._moodleLeser.lehrkraftSperren(plugin.info.kurzname, treffer.kontext, hatWegZurKi: plugin.info.hatWegZurKi);
    a._endpunkte.protokollzeile(plugin.info, treffer.kontext.protokoll, 'Plugin-Sitzung begonnen');
    return (status: HttpStatus.ok, json: {'token': token});
  }

  /// `POST /v1/sitzung/beenden` `{}` (mit Kopf `Moocp-Sitzung`) oder
  /// `{"token": "…"}`: beendet die Plugin-Sitzung.
  static Future<PluginAntwort> _sitzungBeendenFunktion(
    AppAdresse a,
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final AktiverAufruf? ziel;
    if (aufruf != null && aufruf.kontext.art == KontextArt.sitzung) {
      final feld = daten['token'];
      if (feld != null && feld != aufruf.token) {
        return pluginFehler(HttpStatus.badRequest, 'token im Inhalt passt nicht zum Kopf $sitzungKopf.');
      }
      ziel = aufruf;
    } else {
      final t = daten['token'];
      if (t is! String || t.trim().isEmpty) {
        return pluginFehler(HttpStatus.badRequest, 'token fehlt: im Kopf $sitzungKopf oder als Feld „token“.');
      }
      final s = a._sitzungen[t.trim()];
      ziel = s != null && !s.kontext.vorbei && s.kontext.kurzname == plugin.info.kurzname ? s : null;
    }
    if (ziel == null) {
      return pluginFehler(
        HttpStatus.forbidden,
        'Das Token gehört zu keiner laufenden Plugin-Sitzung dieses Plugins; es gilt nur, solange die Sitzung besteht.',
      );
    }
    a._sitzungBeenden(ziel);
    a._endpunkte.protokollzeile(plugin.info, ziel.kontext.kontext.protokoll, 'Plugin-Sitzung beendet');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }
}

class _Funktion {
  const _Funktion({required this.mitAufruf, required this.ausfuehren});

  /// Ob die Funktion das Token eines laufenden Aufrufs verlangt.
  final bool mitAufruf;
  final Future<PluginAntwort> Function(
    AppAdresse a,
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  )
  ausfuehren;
}
