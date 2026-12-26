// Die Adresse der App für Plugins (E35): dünner lokaler HTTP- und
// Sicherheits-Adapter auf 127.0.0.1, getrennt vom MCP-Server der KI-Werkzeuge,
// ein Server für alle Plugins und alle Instanzprofile.
//
// Aufgaben dieses Adapters: lokales Binden, Host-/Origin-Schutz gegen
// DNS-Rebinding (E6), zeitkonstante Bearer-Authentifizierung, 1-MB-Body-Framing,
// Aufruf-/Sitzungs-Token-Zuordnung und Routing.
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
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../freigabe.dart' show Bestaetigungen, Freigaben;
import '../mcp/werkzeugquelle.dart';
import '../moodle/moodle_zugang.dart';
import '../namenssperre.dart' show Namenssperre, texteIn;
import '../profil.dart';
import '../protokoll.dart';
import 'ablage.dart';
import 'beschreibung.dart' show Zusatzadresse;
import 'datenschutz.dart';
import 'dialoge.dart';
import 'downloads.dart';
import 'hauptbereich.dart' show isolateSchwelleZeichen;
import 'klartext.dart';
import 'lauf.dart';
import 'moodle_lesen.dart';
import 'moodle_schreiben.dart';
import 'testantworten.dart';
import 'zeitgrenze.dart';
import 'zustand.dart';

export 'klartext.dart' show einzeilig;
export 'lauf.dart' show pfadLaufBeenden, pfadLaufBeginnen, pfadZusatzDatei, pfadZusatzLesen;
export 'moodle_lesen.dart' show KontextArt, pfadMoodleDatei, pfadMoodleLesen, pfadWerkzeug;
export 'moodle_schreiben.dart'
    show collectiveLineMax, collectiveOperationsMax, pathCollectiveApproval, pfadZusatzFreigabe, pfadZusatzSchreiben;

/// Der Kopf, in dem das Token eines Aufrufs (oder einer Aktion) mitgeht.
const aufrufKopf = 'Moocp-Aufruf';

/// Der Kopf, in dem das Token einer Plugin-Sitzung mitgeht.
const sitzungKopf = 'Moocp-Sitzung';

/// Die Funktionen der Adresse, je ein Pfad.
const pfadProfile = '/v1/profile';
const pfadSitzungBeginnen = '/v1/sitzung/beginnen';
const pfadSitzungBeenden = '/v1/sitzung/beenden';
const pfadProtokoll = '/v1/protokoll';
const pfadArbeitsordner = '/v1/arbeitsordner';
const pfadAuswahl = '/v1/dialog/auswahl';
const pfadEingabe = '/v1/dialog/eingabe';
const pfadPfadwahl = '/v1/dialog/pfad';
const pfadHinweis = '/v1/dialog/hinweis';
const pfadFreigabe = '/v1/freigabe';
const pfadNamen = '/v1/namen';
const pfadPfade = '/v1/pfade';
const pfadDatenordner = '/v1/datenordner';
const pfadEinstellungenSetzen = '/v1/einstellungen/setzen';
const pfadEinstellungenLesen = '/v1/einstellungen/lesen';
const pfadGeheimnisSetzen = '/v1/geheimnis/setzen';
const pfadGeheimnisLesen = '/v1/geheimnis/lesen';
const pfadGeheimnisLoeschen = '/v1/geheimnis/loeschen';
const pfadZustand = '/v1/zustand';

/// Höchstens so viele Namen nimmt /v1/namen in einer Anfrage: genug für alle
/// Teilnehmenden einer großen Schule auf einmal.
const namenJeAnfrageHoechstens = 5000;

/// Höchstlänge eines Namens in Zeichen: Ein Name ist kein Text.
const nameHoechstens = 200;

/// Höchstens so viele verschiedene Namen hält die App je Plugin, bis sie
/// endet. Sie liegen im Arbeitsspeicher; die Grenze hält ein Plugin davon ab,
/// ihn zu füllen, und reicht für viele Kurse.
const namenJePluginHoechstens = 100000;

/// Höchstens so viele Pfade nimmt /v1/pfade in einer Anfrage.
const pfadeJeAnfrageHoechstens = 1000;

/// Höchstlänge eines gemeldeten Pfads in Zeichen.
const gemeldeterPfadHoechstens = 1000;

/// Höchstens so viele verschiedene Pfade hält die App je Plugin, bis sie
/// endet (Arbeitsspeicher, wie bei den Namen).
const pfadeJePluginHoechstens = 10000;

/// So lang darf eine Protokollzeile eines Plugins höchstens werden; was
/// darüber hinausgeht, schneidet die App ab.
const protokollzeileHoechstens = 500;

class _Plugin {
  _Plugin(this.info, this.schluessel);

  final PluginInfo info;

  /// Geheim: in keinem Protokoll und keiner Antwort; bleibt im HTTP-Adapter.
  final List<int> schluessel;
}

/// Ein Instanzprofil, wie es die Adresse der App für `/v1/profile` und
/// Plugin-Sitzungen (`/v1/sitzung/beginnen`) sieht.
class PluginProfil {
  const PluginProfil({
    required this.profil,
    required this.kontext,
    required this.aktiv,
  });

  /// Das Instanzprofil (liefert `mcpName`, `kennung`, `name`).
  final Profil profil;

  /// Der Kontext dieses Profils (Protokoll, Arbeitsordner, Moodle-Zugang,
  /// eingebaute Werkzeuge, Freigaben).
  final AufrufKontext kontext;

  /// Ob das Plugin [kurzname] in diesem Profil eingeschaltet ist.
  final bool Function(String kurzname) aktiv;
}

class _Aufruf {
  _Aufruf({
    required this.token,
    required this.kontext,
    required this.lauf,
    required this.schreiben,
    this.arbeitsordnerErlaubt = true,
    this.warAngemeldet = false,
  });

  /// Das Token dieses Kontexts (geheim: in keinem Protokoll, keiner Antwort).
  final String token;
  final PluginKontext kontext;
  final LaufSteuerung lauf;
  final ZusatzSchreiber schreiben;

  /// Ob `/v1/arbeitsordner` in diesem Kontext erlaubt ist (false für die
  /// KI-Aktion `fenster`, da sie kein Weg zur KI ist).
  final bool arbeitsordnerErlaubt;

  /// Ob das Profil beim Start einer Aktion angemeldet war (für den Abgleich
  /// in [AppAdresse.sitzungenAbgleichen]).
  final bool warAngemeldet;

  int _testDialogantworten = 0;

  /// Wie viele Dialoge der Testbetrieb in diesem Aufruf aus vorbereiteten
  /// Antworten beantwortet hat (testantworten.dart).
  int get testDialogantworten => _testDialogantworten;

  void testDialogantwortGezaehlt() => _testDialogantworten++;

  void beenden() {
    kontext.beenden();
    lauf.kontextBeenden();
    schreiben.verfallen();
  }
}

/// Ein angemeldeter Aufruf ([AppAdresse.aufrufAnmelden]): [ende] beendet
/// ihn, und er sagt, ob das Plugin darin über eine Zusatzadresse geschrieben
/// hat.
class AngemeldeterAufruf {
  AngemeldeterAufruf._(this.ende, this._aufruf);

  /// Der Aufruf ist fertig; sein Token und seine Kennungen gelten nicht mehr.
  final void Function() ende;
  final _Aufruf? _aufruf;

  /// Erfüllt sich, sobald der Kontext endet oder abgebrochen wird (auch von
  /// außen, etwa beim Ausschalten im Profil oder Abmelden).
  Future<void> get endeFuture => _aufruf?.kontext.ende ?? Completer<void>().future;

  /// Wie viele Schreibvorgänge das Plugin in diesem Aufruf über eine
  /// Zusatzadresse an Moodle gesendet hat.
  int get zusatzSchreibvorgaenge => _aufruf?.schreiben.schreibvorgaenge ?? 0;

  /// Wie viele davon der Testbetrieb automatisch freigegeben hat.
  int get zusatzTestSchreibvorgaenge => _aufruf?.schreiben.testSchreibvorgaenge ?? 0;

  /// Wie viele davon wegen der Freigabestufe der Lehrkraft ohne Dialog
  /// gesendet wurden.
  int get zusatzOhneFrageSchreibvorgaenge => _aufruf?.schreiben.ohneFrageSchreibvorgaenge ?? 0;

  /// Wie viele Dialoge des Plugins der Testbetrieb in diesem Aufruf aus
  /// vorbereiteten Antworten beantwortet hat.
  int get testDialogantworten => _aufruf?.testDialogantworten ?? 0;
}

/// Die Adresse der App für Plugins: der HTTP-Server, die angemeldeten Plugins
/// mit ihren Schlüsseln und die laufenden Aufrufe mit ihren Token.
class AppAdresse {
  AppAdresse._(
    this._server,
    this._protokoll,
    this.anfrageHoechstens,
    this._dialoge,
    this.pruefung,
    this._downloads,
    this._ablage,
    this._profileQuelle,
    this._jetzt,
    this.zustaende,
  ) : _moodleLeser = MoodleLeser(pruefung: pruefung, ablage: _ablage);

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
  final PluginDialoge? _dialoge;
  final PluginDownloads? _downloads;
  final PluginAblage? _ablage;
  final Iterable<PluginProfil> Function()? _profileQuelle;
  final DateTime Function() _jetzt;
  final MoodleLeser _moodleLeser;

  Iterable<PluginProfil> _profile() => _profileQuelle?.call() ?? const [];

  /// Die gemeldeten Zustände der Plugins (zustand.dart).
  final PluginZustaende zustaende;

  /// Die Namen und Pfade der Datenschutzprüfung, je Plugin; sie bleiben, auch
  /// wenn sich ein Plugin mit neuem Schlüssel anmeldet.
  final Datenschutzpruefung pruefung;

  /// Die Adresse, wie sie beim initialize an das Plugin geht.
  Uri get adresse => Uri.parse('http://127.0.0.1:${_server.port}');

  /// Die angemeldeten Plugins nach Kurzname.
  final _plugins = <String, _Plugin>{};

  /// Die laufenden Aufrufe und Aktionen nach Token (`Moocp-Aufruf`).
  final _aufrufe = <String, _Aufruf>{};

  /// Die laufenden Plugin-Sitzungen nach Token (`Moocp-Sitzung`).
  final _sitzungen = <String, _Aufruf>{};

  bool _beendet = false;

  _Aufruf _aufrufErzeugen({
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
    return _Aufruf(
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
    _plugins[kurzname] = _Plugin(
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
    if (pl != null && _gleich(pl.schluessel, utf8.encode(schluessel))) {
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

  void _sitzungBeenden(_Aufruf s) {
    s.beenden();
    if (identical(_sitzungen[s.token], s)) _sitzungen.remove(s.token);
  }

  void _aufrufBeenden(_Aufruf a) {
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
    if (kontext == null || aufruf.token.isEmpty || _beendet) return AngemeldeterAufruf._(() {}, null);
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
    return AngemeldeterAufruf._(ende, a);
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
    if (token.isEmpty || _beendet) return AngemeldeterAufruf._(() {}, null);
    final moodle = kontext.moodle;
    late final _Aufruf a;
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
    return AngemeldeterAufruf._(ende, a);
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
    try {
      final res = r.response
        ..statusCode = antwort.status
        ..headers.contentType = ContentType.json
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (antwort.status == HttpStatus.unauthorized) {
        res.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Bearer');
      }
      final text = antwort.json['text'];
      if (text is String && text.length >= isolateSchwelleZeichen) {
        final daten = antwort.json;
        final bytes = await Isolate.run(() => utf8.encode(jsonEncode(daten)));
        res.add(bytes);
      } else {
        res.write(jsonEncode(antwort.json));
      }
      await res.close();
    } catch (_) {
      // Das Plugin wartet nicht mehr auf die Antwort.
    }
  }

  Future<PluginAntwort> _antwort(HttpRequest r) async {
    if (!_hostErlaubt(r)) {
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
    final daten = await _inhalt(r);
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

  static const _erlaubteHosts = {'127.0.0.1', 'localhost'};

  /// Host und Origin wie beim MCP-Server (mcp_dart, allowedHosts): Der Host
  /// muss 127.0.0.1 oder localhost heißen; ein Origin, wenn es einen gibt,
  /// ebenso, und „null“ nie.
  static bool _hostErlaubt(HttpRequest r) {
    final host = r.headers.value(HttpHeaders.hostHeader)?.trim().toLowerCase();
    if (host == null || host.isEmpty) return false;
    final i = host.indexOf(':');
    final name = i >= 0 && i == host.lastIndexOf(':') ? host.substring(0, i) : host;
    if (!_erlaubteHosts.contains(name)) return false;
    final origin = r.headers.value('origin')?.trim();
    if (origin == null || origin.isEmpty) return true;
    if (origin.toLowerCase() == 'null') return false;
    final u = Uri.tryParse(origin);
    return u != null && u.host.isNotEmpty && _erlaubteHosts.contains(u.host.toLowerCase());
  }

  /// Das Plugin zum Schlüssel im Kopf; null ohne Schlüssel oder mit einem,
  /// den die App nicht kennt. Jeder angemeldete Schlüssel wird ganz
  /// verglichen, ohne früh abzubrechen.
  _Plugin? _pluginAus(HttpRequest r) {
    final kopf = r.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!kopf.startsWith('Bearer ')) return null;
    final schluessel = utf8.encode(kopf.substring('Bearer '.length));
    if (schluessel.isEmpty) return null;
    _Plugin? treffer;
    for (final pl in _plugins.values) {
      if (_gleich(pl.schluessel, schluessel)) treffer = pl;
    }
    return treffer;
  }

  /// Das Token aus `Moocp-Aufruf` oder `Moocp-Sitzung` und der gültige Kontext
  /// dieses Plugins (Aufruf, Aktion oder Plugin-Sitzung).
  ({String? kopf, String? token, _Aufruf? kontext, bool doppelt}) _kontextAus(HttpRequest r, _Plugin plugin) {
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

  /// Der Inhalt der Anfrage als JSON-Objekt, höchstens [anfrageHoechstens]
  /// Bytes; ein leerer Inhalt gilt als `{}`. Sonst die Antwort mit dem Fehler.
  Future<Object> _inhalt(HttpRequest r) async {
    if (r.contentLength > anfrageHoechstens) {
      r.response.persistentConnection = false;
      return _zuGross();
    }
    final bytes = BytesBuilder(copy: false);
    final fertig = Completer<bool>();
    // Absichtlich nie abgebrochen: Ein Abbruch schlösse die Verbindung, bevor die
    // 413-Antwort hinausgeht; sonst endet es über onDone/onError.
    // ignore: cancel_subscriptions
    late final StreamSubscription<List<int>> abo;
    abo = r.listen(
      (teil) {
        if (fertig.isCompleted) return;
        if (bytes.length + teil.length > anfrageHoechstens) {
          bytes.clear();
          abo.pause();
          fertig.complete(false);
          return;
        }
        bytes.add(teil);
      },
      onDone: () {
        if (!fertig.isCompleted) fertig.complete(true);
      },
      onError: (Object x) {
        if (!fertig.isCompleted) fertig.completeError(x);
      },
      cancelOnError: true,
    );
    if (!await fertig.future) {
      r.response.persistentConnection = false;
      return _zuGross();
    }
    if (bytes.isEmpty) return <String, Object?>{};
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes.takeBytes()));
    } on FormatException {
      return pluginFehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage ist kein gültiges JSON in UTF-8.');
    }
    if (json is! Map<String, Object?>) {
      return pluginFehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage muss ein JSON-Objekt sein.');
    }
    return json;
  }

  PluginAntwort _zuGross() =>
      pluginFehler(HttpStatus.requestEntityTooLarge, 'Die Anfrage ist größer als $anfrageHoechstens Bytes.');

  void _protokollzeile(PluginInfo plugin, Protokoll ziel, String zeile) {
    ziel.eintrag(Art.info, '${plugin.aufrufer}: $zeile');
  }

  static final _funktionen = <String, _Funktion>{
    pfadProfile: const _Funktion(mitAufruf: false, ausfuehren: _profileGeben),
    pfadSitzungBeginnen: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeginnen),
    pfadSitzungBeenden: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeendenFunktion),
    pfadProtokoll: const _Funktion(mitAufruf: false, ausfuehren: _protokollSchreiben),
    pfadArbeitsordner: const _Funktion(mitAufruf: true, ausfuehren: _arbeitsordnerGeben),
    pfadWerkzeug: const _Funktion(mitAufruf: true, ausfuehren: _werkzeugAufrufen),
    for (final (pfad, art) in [
      (pfadAuswahl, PluginDialogArt.auswahl),
      (pfadEingabe, PluginDialogArt.eingabe),
      (pfadPfadwahl, PluginDialogArt.pfad),
      (pfadHinweis, PluginDialogArt.hinweis),
    ])
      pfad: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => _dialogZeigen(art, a, pl, au, d)),
    pfadFreigabe: const _Funktion(mitAufruf: true, ausfuehren: _freigabeAnfragen),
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
    pfadNamen: const _Funktion(mitAufruf: true, ausfuehren: _namenSperren),
    pfadPfade: const _Funktion(mitAufruf: true, ausfuehren: _pfadeSperren),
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
    pfadZustand: const _Funktion(mitAufruf: false, ausfuehren: _zustandMelden),
  };

  /// `POST /v1/profile` `{}`: die Instanzprofile, in denen dieses Plugin
  /// eingeschaltet ist.
  static Future<PluginAntwort> _profileGeben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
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
    _Plugin plugin,
    _Aufruf? aufruf,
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
    late final _Aufruf sitzung;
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
    a._protokollzeile(plugin.info, treffer.kontext.protokoll, 'Plugin-Sitzung begonnen');
    return (status: HttpStatus.ok, json: {'token': token});
  }

  /// `POST /v1/sitzung/beenden` `{}` (mit Kopf `Moocp-Sitzung`) oder
  /// `{"token": "…"}`: beendet die Plugin-Sitzung.
  static Future<PluginAntwort> _sitzungBeendenFunktion(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final _Aufruf? ziel;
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
    a._protokollzeile(plugin.info, ziel.kontext.kontext.protokoll, 'Plugin-Sitzung beendet');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/namen` `{"namen": ["…", …]}`: Namen zum Sperren für dieses Plugin.
  static Future<PluginAntwort> _namenSperren(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['namen'];
    if (liste is! List || liste.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'namen fehlt: eine Liste mit mindestens einem Namen als Text.');
    }
    if (liste.length > namenJeAnfrageHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: höchstens $namenJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final namen = <String>[];
    for (final (i, n) in liste.indexed) {
      final nr = i + 1;
      if (n is! String) return pluginFehler(HttpStatus.badRequest, 'Name Nr. $nr ist kein Text; nichts aufgenommen.');
      if (n.length > nameHoechstens) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Name Nr. $nr ist länger als $nameHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Namenssperre.hatTeile(n)) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Name Nr. $nr enthält keinen Buchstaben und keine Ziffer; nichts aufgenommen.',
        );
      }
      namen.add(n);
    }
    final neu = Namenssperre()..hinzufuegen(namen);
    if (a.pruefung.anzahl(plugin.info.kurzname) + neu.anzahl > namenJePluginHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: Je Plugin hält moocp höchstens $namenJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    a.pruefung.namenHinzufuegen(plugin.info.kurzname, namen);
    aufruf!.kontext.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.info.aufrufer}: ${namen.length} ${namen.length == 1 ? 'Name' : 'Namen'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/pfade` `{"pfade": ["…", …]}`: Pfade zum Sperren für dieses Plugin.
  static Future<PluginAntwort> _pfadeSperren(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['pfade'];
    if (liste is! List || liste.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'pfade fehlt: eine Liste mit mindestens einem Pfad als Text.');
    }
    if (liste.length > pfadeJeAnfrageHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: höchstens $pfadeJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final pfade = <String>[];
    for (final (i, x) in liste.indexed) {
      final nr = i + 1;
      if (x is! String) return pluginFehler(HttpStatus.badRequest, 'Pfad Nr. $nr ist kein Text; nichts aufgenommen.');
      if (x.length > gemeldeterPfadHoechstens) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr ist länger als $gemeldeterPfadHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Datenschutzpruefung.pfadTaugt(x)) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr hat weniger als zwei Teile (ein Laufwerk, die Wurzel oder ein einzelner Name sperrte zu viel); '
          'nichts aufgenommen.',
        );
      }
      pfade.add(x);
    }
    if (a.pruefung.pfadAnzahl(plugin.info.kurzname) + a.pruefung.pfadeNeu(plugin.info.kurzname, pfade) >
        pfadeJePluginHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: Je Plugin hält moocp höchstens $pfadeJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    a.pruefung.pfadeHinzufuegen(plugin.info.kurzname, pfade);
    aufruf!.kontext.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.info.aufrufer}: ${pfade.length} ${pfade.length == 1 ? 'Pfad' : 'Pfade'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/dialog/<art>`: zeigt einen Dialog der Art [art] und wartet auf
  /// die Antwort.
  static Future<PluginAntwort> _dialogZeigen(
    PluginDialogArt art,
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final dialoge = a._dialoge;
    if (dialoge == null) return pluginFehler(HttpStatus.serviceUnavailable, 'moocp kann hier keine Dialoge zeigen.');
    final PluginDialog dialog;
    try {
      dialog = PluginDialog.ausJson(art, plugin.info.aufrufer, daten);
    } on FormatException catch (x) {
      return pluginFehler(HttpStatus.badRequest, x.message);
    }
    final k = aufruf!.kontext;
    return k.dialogSperre.einzeln(plugin.info, k, () async {
      final protokoll = k.kontext.protokoll;
      final datei = k.kontext.testDialogantworten;
      switch (datei == null ? null : testantwortSuchen(datei, plugin.info.kurzname, dialog)) {
        case TestantwortGegeben(:final antwort):
          aufruf.testDialogantwortGezaehlt();
          a._protokollzeile(
            plugin.info,
            protokoll,
            'Dialog „${art.name}“ im Testbetrieb aus einer vorbereiteten Antwort '
            '${antwort == null ? 'abgebrochen' : 'beantwortet'}, ohne Lehrkraft',
          );
          return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort, 'testbetrieb': true});
        case TestantwortUngueltig(:final grund):
          a._protokollzeile(plugin.info, protokoll, 'Testbetrieb: $grund; der Dialog „${art.name}“ erscheint');
        case null:
      }
      a._protokollzeile(plugin.info, protokoll, 'Dialog „${art.name}“ geöffnet');
      Future<Map<String, Object?>?> zeigen() => dialoge.zeigen(dialog, ende: k.ende);
      final antwort = await (k.uhr?.waehrendPause(zeigen) ?? zeigen());
      a._protokollzeile(plugin.info, protokoll, 'Dialog „${art.name}“ ${antwort == null ? 'abgebrochen' : 'beantwortet'}');
      return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort});
    });
  }

  static const _abFehler =
      'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe), „alle“ oder „keine“ (auf jeder Stufe fragen).';

  /// `POST /v1/freigabe` `{"titel": …, "zusammenfassung": …, "ab": …}`: bittet
  /// um eine Freigabe im Profil des Aufrufs.
  static Future<PluginAntwort> _freigabeAnfragen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final t = daten['titel'];
    final z = daten['zusammenfassung'];
    final titel = t is String ? einzeilig(t, dialogTitelHoechstens) : '';
    final zusammenfassung = z is String ? mehrzeilig(z, dialogTextHoechstens) : '';
    if (titel.isEmpty) return pluginFehler(HttpStatus.badRequest, 'titel fehlt: eine Zeile Text als Überschrift.');
    if (zusammenfassung.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'zusammenfassung fehlt: was freigegeben werden soll, als Text.');
    }
    final ab = abStufeAus(daten);
    if (ab == null) return pluginFehler(HttpStatus.badRequest, _abFehler);
    final k = aufruf!.kontext;
    return k.dialogSperre.einzeln(plugin.info, k, () async {
      Future<PluginFreigabeAusgang> fragen() => k.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: k.ende,
        aufrufer: plugin.info.aufrufer,
      );
      final ausgang = await (k.uhr?.waehrendPause(fragen) ?? fragen());
      final ohneFrage = ausgang == PluginFreigabeAusgang.ohneFrage && ab != Bestaetigungen.keine;
      final (wort, ausgangText) = switch (ausgang) {
        PluginFreigabeAusgang.freigegeben => ('erteilt', 'freigegeben'),
        PluginFreigabeAusgang.ohneFrage when ohneFrage => ('ohne Frage erteilt', 'freigegeben'),
        PluginFreigabeAusgang.abgelehnt => ('abgelehnt', 'abgelehnt'),
        PluginFreigabeAusgang.ohneFrage ||
        PluginFreigabeAusgang.automatisch ||
        PluginFreigabeAusgang.abgebrochen => ('abgebrochen', 'abgebrochen'),
      };
      a._protokollzeile(plugin.info, k.kontext.protokoll, 'Freigabe ab Stufe „${ab.text}“ -- $wort');
      return (
        status: HttpStatus.ok,
        json: {'ausgang': ausgangText, 'ohneFrage': ohneFrage},
      );
    });
  }

  /// `POST /v1/zustand`: Zustand des Plugins für die Lehrkraft (zustand.dart, E42).
  static Future<PluginAntwort> _zustandMelden(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final (:meldung, :fehler) = PluginZustandsmeldung.parsen(daten);
    if (fehler != null) return pluginFehler(HttpStatus.badRequest, fehler);
    a.zustaende.melden(plugin.info.kurzname, meldung!);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/protokoll` `{"text": …}`: eine Zeile ins Protokoll der App.
  static Future<PluginAntwort> _protokollSchreiben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final ziel = aufruf?.kontext.kontext.protokoll ?? a._protokoll;
    if (!plugin.info.hatWegZurKi) {
      ziel.eintrag(Art.gesperrt, '${plugin.info.aufrufer}: Anfrage an $pfadProtokoll abgewiesen (kein Weg zur KI)');
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI schreibt keinen eigenen Text ins Protokoll von moocp. '
        'Anfragen an Moodle protokolliert moocp selbst.',
      );
    }
    final text = daten['text'];
    final roh = text is String ? text : '';
    final bereinigt = a._ablage?.geheimnisseEntfernen(plugin.info.kurzname, roh) ?? roh;
    final zeile = einzeilig(bereinigt, protokollzeileHoechstens);
    if (zeile.isEmpty) return pluginFehler(HttpStatus.badRequest, 'text fehlt: eine Zeile Text für das Protokoll.');
    if (aufruf != null) {
      a._moodleLeser.lehrkraftSperren(
        plugin.info.kurzname,
        aufruf.kontext.kontext,
        hatWegZurKi: plugin.info.hatWegZurKi,
      );
    }
    final t = a.pruefung.trifft(plugin.info.kurzname, [bereinigt]);
    if (t.name || t.pfad) {
      a._protokollzeile(plugin.info, ziel, t.name ? protokollPlatzhalterName : protokollPlatzhalterPfad);
      return (status: HttpStatus.ok, json: <String, Object?>{});
    }
    a._protokollzeile(plugin.info, ziel, zeile);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/arbeitsordner` `{}`: der Pfad des Unterordners dieses Plugins
  /// im Arbeitsordner des Profils des Aufrufs.
  static Future<PluginAntwort> _arbeitsordnerGeben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final k = aufruf!.kontext;
    if (!plugin.info.hatWegZurKi) {
      k.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.info.aufrufer}: Anfrage an $pfadArbeitsordner abgewiesen (kein Weg zur KI)',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI bekommt keinen Unterordner im Arbeitsordner.',
      );
    }
    if (!aufruf.arbeitsordnerErlaubt) {
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: In der Aktion „fenster“ steht kein Unterordner im Arbeitsordner zur Verfügung.',
      );
    }
    final pfad = p.normalize(p.absolute(k.kontext.arbeitsordner, 'plugin-${plugin.info.kurzname}'));
    try {
      await Directory(pfad).create(recursive: true);
    } on FileSystemException catch (x) {
      return pluginFehler(HttpStatus.internalServerError, 'Der Ordner $pfad ließ sich nicht anlegen (${x.runtimeType}).');
    }
    return (status: HttpStatus.ok, json: {'pfad': pfad});
  }

  /// `POST /v1/werkzeug` `{"name": …, "argumente": {…}}`: ein eingebautes
  /// Werkzeug im Profil des Aufrufs.
  static Future<PluginAntwort> _werkzeugAufrufen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final name = daten['name'];
    final args = daten['argumente'] ?? <String, Object?>{};
    if (name is! String || name.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'name fehlt: der Name eines eingebauten Werkzeugs.');
    }
    if (args is! Map<String, Object?>) {
      return pluginFehler(HttpStatus.badRequest, 'argumente muss ein JSON-Objekt sein.');
    }
    final k = aufruf!.kontext;
    if (a._moodleLeser.datenschutzGesperrt(
      plugin.info,
      k,
      [name, ...texteIn(args)],
      'Aufruf eines Werkzeugs von moocp',
      k.kontext.protokoll,
    )) {
      return MoodleLeser.sperrAntwort('Der Aufruf');
    }
    final abgebrochen = k.abgebrochen();
    Future<EingebautErgebnis> ausfuehren() => k.kontext.eingebautAufrufen(
      name,
      args,
      abbruch: k.ende,
      aufrufer: plugin.info.aufrufer,
      ohneWegZurKi: !plugin.info.hatWegZurKi,
    );
    final uhr = k.uhr;
    try {
      final antwort = await Future.any<PluginAntwort>([
        (uhr == null
                ? ausfuehren()
                : Freigaben.mitWartezeit(ausfuehren, anhalten: uhr.anhalten, fortsetzen: uhr.fortsetzen))
            .then((e) => (status: HttpStatus.ok, json: {'text': e.text, 'fehlgeschlagen': e.fehlgeschlagen})),
        k.ende.then((_) => abgebrochen),
      ]);
      return k.vorbei ? abgebrochen : antwort;
    } on MoodleFehler catch (x) {
      return k.vorbei ? abgebrochen : pluginFehler(HttpStatus.badRequest, x.meldung);
    }
  }
}

class _Funktion {
  const _Funktion({required this.mitAufruf, required this.ausfuehren});

  /// Ob die Funktion das Token eines laufenden Aufrufs verlangt.
  final bool mitAufruf;
  final Future<PluginAntwort> Function(AppAdresse a, _Plugin plugin, _Aufruf? aufruf, Map<String, Object?> daten)
  ausfuehren;
}

/// Vergleicht zwei Schlüssel in einer Zeit, die nur von der Länge von [a]
/// abhängt, nicht davon, wo sie sich unterscheiden.
bool _gleich(List<int> a, List<int> b) {
  if (a.isEmpty || b.isEmpty) return false;
  var d = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i < b.length ? i : 0];
  }
  return d == 0;
}
