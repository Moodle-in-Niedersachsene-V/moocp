// Die laufenden Plugins (E35): starten, was die Lehrkraft angenommen hat,
// ihre Werkzeuge in den MCP-Servern der Profile anbieten, in denen sie
// eingeschaltet sind, nach einem Absturz neu starten und beim Beenden
// der App wieder beenden.
//
// Ein Plugin läuft einmal je App, auch mit mehreren Instanzprofilen; jeder
// Aufruf trägt das Profil, über das er kam (verbindung.dart). Gestartet wird
// jedes zugestimmte Plugin, auch eines, das gerade in keinem Profil
// eingeschaltet ist: Das Einschalten im Dialog „Plugins“ wirkt für Aufrufe
// sofort, und dafür muss es schon laufen.
//
// Start: die `argumente` aus der Beschreibungsdatei, dann ein freier Port auf
// 127.0.0.1 als Kommandozeilenparameter (`--port <Zahl>`), ein bei jedem Start neu erzeugter Schlüssel in der
// Umgebung des Prozesses (verbindung.dart, schluesselVariable), nie auf der
// Kommandozeile. Gemessen unter Windows (test/plugin_start_test.dart): Die
// Kommandozeile des Plugin-Prozesses, wie Win32_Process sie jedem Programm
// des Benutzers zeigt, enthält den Port und nicht den Schlüssel. Die Umgebung
// eines Prozesses steht in keiner Prozessliste; lesen kann sie nur, wer den
// Speicher des Prozesses lesen darf.
//
// Mit dem Schlüssel eines Starts meldet sich das Plugin auch an der Adresse
// der App für Plugins an (app_adresse.dart), die vor dem ersten Plugin
// öffnet; nach einem Neustart gilt dort nur der neue. Solange ein Aufruf beim
// Plugin läuft, gilt sein Token dort für dieses Plugin.
//
// Was das Plugin auf stdout und stderr schreibt, liest die App und verwirft
// es (E11): weder Konsole noch Protokoll, und ein volles Rohr hält das Plugin
// nicht an. Die Standardeingabe bleibt offen; endet sie, weil die App fort
// ist, beendet sich ein Plugin selbst (README, Teil 4) -- so bleibt keines
// zurück, auch wenn die App nicht ordentlich enden konnte.
//
// Ein Entwicklungs-Plugin (entwicklung.dart) startet die App nicht, sie hängt
// es an ([anhaengen]); seine Werkzeuge bietet sie hier mit an, in jedem
// Instanzprofil. Ein installiertes Plugin mit demselben Kurznamen startet in
// diesem Lauf nicht; seine Zustimmung und seine gemerkte Werkzeugliste bleiben,
// wie sie sind. Neustart und Ausfall unten gelten für ein angehängtes Plugin
// nicht.
//
// Datenschutzwarnung (datenschutz.dart, E36): Was aus einem Aufruf eines
// Werkzeugs eines Plugins an die KI zurückgeht -- jeder Text der Antwort und
// der Text eines Werkzeugfehlers des Plugins --, prüft [aufrufen] gegen alle
// Namen und Pfade, die die App seit ihrem Start für dieses Plugin geladen hat,
// bevor es die Hülle erreicht, die die erste Zeile ins Protokoll schreibt. Bei
// einem Treffer hält die App die Antwort an und fragt die Lehrkraft einmal für
// diese Antwort ([AufrufKontext.datenschutzwarnung]): „Sperren“ gibt der KI
// nur [gesperrtText] (Datenschutzsperre), „trotzdem an die KI geben“ lässt die
// Antwort unverändert hinaus. Ohne Entscheidung, nach der Frist und wenn der
// Client abbricht, ist es die Datenschutzsperre. Nichts wird gemerkt. Das
// Protokoll nennt Plugin, Werkzeug, Zahl der Treffer und die Entscheidung,
// nie ein Wort. Andere Inhalte als Text gibt die Verbindung ohnehin nicht
// weiter (verbindung.dart). Die Namen gelten je Plugin für alle Profile; sie
// liegen in [pruefung], die so lange lebt wie die App, und überstehen so das
// Ende eines Aufrufs, einen Neustart nach einem Absturz und das Wiederverbinden
// eines Entwicklungs-Plugins. Die Werkzeugliste prüft die App nicht auf Namen.
// Für jedes Plugin gilt außerdem der Pfad des Ordners für Downloads
// ([downloads]), den [beenden] auch leert.
//
// Hat das Plugin während des Aufrufs über eine Zusatzadresse an Moodle
// geschrieben (moodle_schreiben.dart), setzt [aufrufen] einen festen Satz vor
// alles, was die KI daraus bekommt: geprüft vom Plugin, nicht von moocp. Die
// Datenschutzprüfung prüft dabei weiter den ganzen Text des Plugins.
//
// Ausfall: Antwortet ein Plugin beim Start nicht binnen der Startfrist oder
// endet es dabei, bekommt es einen zweiten Versuch. Endet sein Programm
// später unerwartet, startet die App es neu, nach jedem Absturz -- außer es
// stürzt binnen der [LaufendePlugins.neustartFrist] (einer Minute) nach einem
// solchen Neustart wieder ab: Dann gilt es als ausgefallen, bis die Lehrkraft
// es im Dialog „Plugins“ manuell neu startet oder die App neu startet. Ein Plugin, das gleich nach jedem Start wieder abstürzt,
// beschäftigte die App sonst in einer Schleife, und die KI schickte Aufruf um
// Aufruf ins Leere; eines, das nur ab und zu abstürzt, bleibt nutzbar. Jeder
// Neustart ist ein ganz neuer: neuer Port, neuer Schlüssel, und die
// Prüfsumme des Ordners wird wieder gegen die Zustimmung geprüft. Antwortet
// das Plugin beim Neustart nicht oder endet es dabei, gibt es wie beim Start
// einen zweiten Versuch; scheitert auch der oder bricht der Neustart eine
// Regel, ist das Plugin ebenfalls ausgefallen. Ein Aufruf,
// der beim Absturz lief, wird nicht wiederholt: Ein Schreibvorgang könnte
// schon halb gelaufen sein. Die Werkzeuge eines ausgefallenen Plugins bleiben
// in der Werkzeugliste und antworten mit einem Fehler, der das Plugin nennt:
// So bekommt die KI einen Grund, den sie der Lehrkraft sagen kann, statt
// „unbekanntes Werkzeug“. Ins Protokoll gehen Absturz (mit Exit-Code),
// Neustart und Ausfall, nie etwas aus stdout oder stderr des Plugins.
//
// Teilaufgaben liegen als eigene Komponenten unter `lib/plugin/laufende_plugins/`:
// - `plugin_prozesse.dart` ([PluginProzesse]): Start, Neustart, Absturz, Ausfall
//   und Beenden der Plugin-Prozesse.
// - `werkzeugliste.dart` ([PluginWerkzeugliste]): Werkzeugliste je Profil,
//   64-Zeichen-Prüfung, Änderungsmeldungen und Skript-Angebote.
// - `profil_meldungen.dart` ([PluginProfilMeldungen]): Profil-Zustandsmeldungen
//   (`notifications/moocp/profil`) und Sitzungsabgleich.
// - `aufruf_ausfuehrung.dart` ([PluginAufrufAusfuehrung]): Werkzeugaufrufe,
//   Aktionen, Token-Bindung, Zeitgrenzen und Datenschutzwarnung (E36).
// - `typen.dart`: öffentliche Typen ([PluginAktionErgebnis], [ProzessStarter],
//   [gesperrtText]) und interne Hilfen.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show Listenable;

import '../mcp/werkzeugquelle.dart';
import '../moodle/moodle_zugang.dart' show MoodleZugang;
import '../moodle/script_template.dart';
import '../plattform/kindprozess.dart';
import '../plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import '../plattform/prozess_windows.dart';
import '../profil.dart';
import '../protokoll.dart';
import '../zeit_takt.dart';
import 'ablage.dart';
import 'app_adresse.dart';
import 'archiv.dart';
import 'beschreibung.dart';
import 'datenschutz.dart';
import 'dialoge.dart';
import 'downloads.dart';
import 'entscheidung.dart';
import 'entwicklung.dart';
import 'installationsablage.dart';
import 'laufende_plugins/aufruf_ausfuehrung.dart';
import 'laufende_plugins/plugin_prozesse.dart';
import 'laufende_plugins/profil_meldungen.dart';
import 'laufende_plugins/typen.dart';
import 'laufende_plugins/werkzeugliste.dart';
import 'plugin_update.dart';
import 'plugins.dart';
import 'pruefsumme.dart';
import 'zeitgrenze.dart';
import 'zustand.dart';

export '../plattform/prozess_windows.dart' show ProcessTableEntry;
export 'laufende_plugins/typen.dart' show PluginAktionErgebnis, ProzessStarter, gesperrtText;
export 'verbindung.dart' show fensterGeoeffnetText, fensterNichtGeoeffnetText;

part 'laufende_plugins/live_installation.dart';
part 'laufende_plugins/prozessfamilie.dart';

/// Die laufenden Plugins und ihre Werkzeuge, als eine Werkzeugquelle für die
/// MCP-Server aller Profile.
class LaufendePlugins implements WerkzeugQuelle {
  LaufendePlugins(
    this._protokoll, {
    this.starter = standardProzessStarter,
    this.startfrist = const Duration(seconds: 20),
    this.neustartFrist = const Duration(minutes: 1),
    this.beendenFrist = const Duration(seconds: 3),
    this.entwicklungsIntervall = const Duration(seconds: 3),
    this.entwicklungsFrist = const Duration(seconds: 2),
    this.dialoge,
    this.downloads,
    this.ablage,
    Iterable<({Profil profil, AufrufKontext kontext})> Function()? profile,
    DateTime Function()? jetzt,
    Zeitgeber? timer,
    ProcessTableReader? processTable,
    Future<void> Function(Duration)? replaceDelay,
  }) : _jetzt = jetzt ?? DateTime.now,
       _timer = timer ?? Timer.new,
       _processTable = processTable ?? defaultPluginProcessTable,
       _replaceDelay = replaceDelay ?? Future<void>.delayed {
    _profile = PluginProfilMeldungen(
      profileQuelle: profile,
      pluginsQuelle: () => _plugins,
      angehaengtQuelle: () => _angehaengt,
      laufendePlugins: () => _prozesse.laufende,
      offenAdresse: () => _offen,
      werkzeugeMelden: () => _werkzeuge.melden(),
      pluginBeenden: pluginBeenden,
    );
    _prozesse = PluginProzesse(
      protokoll: _protokoll,
      starter: starter,
      startfrist: startfrist,
      neustartFrist: neustartFrist,
      beendenFrist: beendenFrist,
      timer: _timer,
      zustaende: zustaende,
      adresseHolen: _adresseHolen,
      offenAdresse: () => _offen,
      vergeben: ({required String ohne}) => _werkzeuge.vergeben(ohne: ohne, eingebaut: _eingebaut),
      pluginsQuelle: () => _plugins,
      angehaengtQuelle: () => _angehaengt,
      aktiveProfileMerken: _profile.aktiveProfileMerken,
      aktiveProfileEntfernen: _profile.aktiveProfileEntfernen,
      aktionsMeldungEntfernen: (ordner) => _aufrufe.aktionsMeldungEntfernen(ordner),
      werkzeugeMelden: () => _werkzeuge.melden(),
      istBeendet: () => _beendet,
      installationWartet: _installationen.containsKey,
      // After a failed update the previous version keeps running.
      startGesperrt: (ordner) =>
          _installiertGerade.contains(ordner) ||
          (_installationen.containsKey(ordner) && !_installationsFehler.containsKey(ordner)),
      nachPluginEnde: _nachPluginEndeInstallieren,
    );
    _werkzeuge = PluginWerkzeugliste(
      protokoll: _protokoll,
      alleWerkzeuge: _prozesse.alleWerkzeuge,
      istAktiv: _profile.aktiv,
      pluginsQuelle: () => _plugins,
      angehaengtQuelle: () => _angehaengt,
      istBeendet: () => _beendet,
    );
    _aufrufe = PluginAufrufAusfuehrung(
      protokoll: _protokoll,
      pruefung: pruefung,
      ablage: ablage,
      jetzt: _jetzt,
      timer: _timer,
      offenAdresse: () => _offen,
      angehaengtQuelle: () => _angehaengt,
      prozesseQuelle: () => _prozesse,
      werkzeugeQuelle: () => _werkzeuge,
      profileQuelle: () => _profile,
    );
    zustaende.addListener(_werkzeuge.melden);
    for (final f in downloads?.pfadformen ?? const <String>{}) {
      pruefung.pfadSperren(f);
    }
    for (final f in ablage?.pfadformen ?? const <String>{}) {
      pruefung.pfadSperren(f, herkunft: Herkunft.datenOrdner);
    }
  }

  final Protokoll _protokoll;

  /// Der Ordner für Downloads über Zusatzadressen (downloads.dart), beim
  /// Start der App eingerichtet und geleert; [beenden] leert ihn wieder.
  final PluginDownloads? downloads;

  /// Die Ablage für Plugins (Datenordner, Einstellungen, Geheimnisse, E42);
  /// der Pfad der Datenordner steht wie [downloads] in der [pruefung].
  final PluginAblage? ablage;

  /// Die Namen und Pfade der Datenschutzprüfung, je Plugin, für die ganze App.
  final pruefung = Datenschutzpruefung();

  /// Die gemeldeten Zustände der Plugins (zustand.dart), geteilt mit der
  /// Adresse der App und der Oberfläche.
  final zustaende = PluginZustaende();

  late final PluginProfilMeldungen _profile;
  late final PluginProzesse _prozesse;
  late final PluginWerkzeugliste _werkzeuge;
  late final PluginAufrufAusfuehrung _aufrufe;

  /// Benachrichtigt die Oberfläche bei Änderungen an Zustand, Absturz oder
  /// Neustart eines Plugins.
  late final Listenable aenderungen = Listenable.merge([zustaende, _aufrufe.aktionenAenderung]);

  /// Ob die Aktion [kennung] von [e] gerade läuft.
  bool aktionLaeuft(PluginEintrag e, String kennung) => _aufrufe.aktionLaeuft(e, kennung);

  /// Das letzte Ergebnis einer Aktion von [e] (nur mit Text oder Fehler).
  PluginAktionErgebnis? aktionsMeldung(PluginEintrag e) => _aufrufe.aktionsMeldung(e);

  /// Löst die Aktion auf Klick aus: höchstens einmal zugleich je Aktion, mit
  /// Ergebnis in [aktionsMeldung]; Änderungen kommen über [aenderungen].
  Future<void> aktionStarten(PluginEintrag e, String kennung, {required Profil profil}) =>
      _aufrufe.aktionStarten(e, kennung, profil: profil);

  /// Meldet jedes Mal, wenn sich die Werkzeuge ändern könnten, die [werkzeuge]
  /// nennt.
  Listenable get werkzeugAenderung => _werkzeuge.werkzeugAenderung;

  /// Der aktuelle Zustand von [e] (App-seitig gesetzt oder vom laufenden
  /// Plugin über `/v1/zustand` gemeldet); null ohne Meldung.
  PluginZustandsmeldung? zustand(PluginEintrag e) => zustaende.fuer(e);

  /// Setzt einen Zustand von App-Seite für [e].
  void zustandSetzen(PluginEintrag e, PluginZustandsmeldung meldung) => zustaende.appSetzen(e.ordner, meldung);

  /// Entfernt einen von App-Seite gesetzten Zustand für [e].
  void zustandEntfernen(PluginEintrag e) => zustaende.appEntfernen(e.ordner);

  /// Die Dialoge der Plugins, die die Oberfläche zeigt (dialoge.dart).
  final PluginDialoge? dialoge;

  /// Wie das Programm eines Plugins gestartet wird.
  final ProzessStarter starter;

  /// So lange darf ein Plugin brauchen, bis es auf initialize antwortet und
  /// seine Werkzeuge nennt; danach gilt der Versuch als gescheitert.
  final Duration startfrist;

  /// Stürzt ein Plugin binnen dieser Frist nach einem Neustart wieder ab,
  /// startet die App es nicht noch einmal: Es ist ausgefallen.
  final Duration neustartFrist;

  /// Frist nach `notifications/moocp/ende` und dem Schließen der Standardeingabe,
  /// bis moocp ein weiterlaufendes Plugin hart beendet (Vorgabe 3 Sekunden, E42).
  final Duration beendenFrist;

  final DateTime Function() _jetzt;
  final Zeitgeber _timer;
  final ProcessTableReader _processTable;
  final Future<void> Function(Duration) _replaceDelay;

  /// Für ein Entwicklungs-Plugin: wie oft die App nachsieht, ob die
  /// Verbindung steht, und wie lange ein Versuch dauern darf.
  final Duration entwicklungsIntervall;
  final Duration entwicklungsFrist;

  Plugins? _plugins;

  /// Das angehängte Entwicklungs-Plugin; null ohne `--plugin-entwicklung` oder
  /// wenn die Lehrkraft es abgelehnt hat.
  AngehaengtesPlugin? _angehaengt;

  /// Die Namen der eingebauten Werkzeuge, aus [starten]; auch ein Neustart
  /// prüft die Werkzeugnamen dagegen.
  Set<String> _eingebaut = const {};

  /// Gleicht nach einer Installation die gewählten Plugin-Skills ab.
  Future<bool> Function()? skillsSynchronisieren;

  // Vorbereitete Installationen (laufende_plugins/live_installation.dart).
  Directory? _installationsWurzel;
  PluginInstallationsablage? _installationsablage;
  final _installationen = <String, VorbereitetePluginInstallation>{};
  final _installationsFehler = <String, String>{};
  final _installationsInfo = <String, String>{};
  final _installationsSkillFehler = <String>{};
  Future<void> _installationsKette = Future.value();
  final _installiertGerade = <String>{};
  final _replacingFolders = <String>{};
  Future<void> _startKette = Future.value();
  Timer? _installationsTimer;
  bool _prueftInstallationen = false;

  /// Gesetzt von [beenden]; danach startet nichts mehr, und ein endendes
  /// Programm ist kein Absturz.
  bool _beendet = false;

  /// Die Adresse der App für Plugins (app_adresse.dart): geöffnet vor dem
  /// ersten Plugin, geschlossen mit [beenden].
  Future<AppAdresse>? _adresse;

  /// Die geöffnete Adresse, sobald [_adresse] sich erfüllt hat.
  AppAdresse? _offen;

  Future<AppAdresse> _adresseHolen() =>
      _adresse ??= AppAdresse.starten(
        _protokoll,
        dialoge: dialoge,
        pruefung: pruefung,
        downloads: downloads,
        ablage: ablage,
        profile: _profile.pluginProfile,
        jetzt: _jetzt,
        zustaende: zustaende,
      ).then((a) => _offen = a);

  /// Die Adresse der App für Plugins; null, solange kein Plugin gestartet
  /// oder angehängt ist.
  Uri? get appAdresse => _offen?.adresse;

  /// Verbindet die Quelle der Instanzprofile.
  void profileSetzen(Iterable<({Profil profil, AufrufKontext kontext})> Function() quelle) =>
      _profile.profileSetzen(quelle);

  /// Beendet jede laufende Plugin-Sitzung, deren Profil fehlt, nicht mehr
  /// angemeldet ist oder in dem das Plugin ausgeschaltet wurde.
  void sitzungenAbgleichen() => _profile.sitzungenAbgleichen();

  /// Meldet jedem in [profil] eingeschalteten laufenden Plugin `angemeldet`.
  Future<void> profilAngemeldet(Profil profil) => _profile.profilAngemeldet(profil);

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen von [profil] und
  /// meldet `abgemeldet`.
  Future<void> profilAbgemeldet(Profil profil) => _profile.profilAbgemeldet(profil);

  /// Bindet die An- und Abmelde-Hörer von [moodle] an [profilAngemeldet] und
  /// [profilAbgemeldet].
  void Function() profilAnmeldungBinden(Profil Function() profil, MoodleZugang moodle) =>
      _profile.profilAnmeldungBinden(profil, moodle);

  /// Beendet alle laufenden Plugin-Sitzungen des entfernten Profils und meldet
  /// `entfernt`.
  Future<void> profilEntfernt(String profilKennung, {String? mcpName}) =>
      _profile.profilEntfernt(profilKennung, mcpName: mcpName);

  /// Warum das Plugin nicht läuft, ein Satz auf Deutsch; null, wenn es läuft
  /// oder nicht gestartet werden sollte.
  String? startfehler(PluginEintrag e) => _prozesse.startfehler(e);

  /// Ob das Plugin läuft.
  bool laeuft(PluginEintrag e) => _prozesse.laeuft(e);

  /// Ob das Plugin nach einem Absturz gerade neu startet.
  bool startetNeu(PluginEintrag e) => _prozesse.startetNeu(e);

  /// Ob das Plugin ausgefallen ist.
  bool ausgefallen(PluginEintrag e) => _prozesse.ausgefallen(e);

  /// Die Namen der ausgefallenen Plugins, für die Titelzeile.
  List<String> get ausgefalleneNamen => _prozesse.ausgefalleneNamen;

  /// Das angehängte Entwicklungs-Plugin für die Titelzeile.
  ({String name, bool verbunden})? get entwicklung => switch (_angehaengt) {
    final a? => (name: a.plugin.name, verbunden: a.verbunden),
    null => null,
  };

  /// Hängt das Entwicklungs-Plugin an, dem die Lehrkraft in diesem Lauf
  /// zugestimmt hat (entwicklung.dart).
  Future<void> anhaengen(EntwicklungsPlugin plugin, {required Set<String> eingebaut}) async {
    if (_angehaengt != null || _beendet) return;
    _eingebaut = eingebaut;
    AppAdresse? adresse;
    try {
      adresse = await _adresseHolen();
    } on SocketException {
      _protokoll.eintrag(Art.fehler, 'Die Adresse der App für Plugins ließ sich nicht öffnen.');
    }
    final a = AngehaengtesPlugin(
      plugin,
      _protokoll,
      vergeben: () => _werkzeuge.vergeben(ohne: '', eingebaut: _eingebaut),
      intervall: entwicklungsIntervall,
      versuchsfrist: entwicklungsFrist,
      timer: _timer,
      adresse: adresse,
      beiWerkzeugen: _werkzeuge.melden,
    );
    _angehaengt = a;
    await a.starten();
  }

  /// Startet jedes Plugin, dem für seinen jetzigen Stand zugestimmt ist und
  /// das noch nicht läuft.
  Future<void> starten(Plugins plugins, {required Set<String> eingebaut}) async {
    _plugins?.aenderungsHoererEntfernen(sitzungenAbgleichen);
    _plugins = plugins;
    plugins.beiAenderung(sitzungenAbgleichen);
    _eingebaut = eingebaut;
    await _prozesse.starten(plugins);
  }

  /// Startet neu zugestimmte Plugins; Aufrufe laufen nacheinander.
  Future<void> zugestimmteStarten() {
    final lauf = _startKette.then((_) => _zugestimmteStarten());
    _startKette = lauf.catchError((Object _) {});
    return lauf;
  }

  /// Startet ein ausgefallenes Plugin auf Wunsch der Lehrkraft neu.
  Future<bool> neustarten(PluginEintrag e) => _prozesse.neustarten(e);

  @override
  List<WerkzeugBeschreibung> werkzeuge(Profil profil) => _werkzeuge.werkzeuge(profil);

  /// Für den Dialog „Plugins“: je Profil aus [profile], in dem [e]
  /// eingeschaltet ist und Werkzeuge fehlen, weil ihr Name dort zu lang wäre.
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) => _werkzeuge.zuLangeWerkzeuge(e, profile);

  /// The script templates of the plugins that are allowed and switched on in
  /// the profile [profilKennung], plus those of the attached development plugin
  /// (E51).
  List<ScriptOffer> scriptOffers(String profilKennung) => _werkzeuge.scriptOffers(profilKennung);

  @override
  Future<String> aufrufen(WerkzeugAufruf aufruf) => _aufrufe.aufrufen(aufruf);

  /// Löst eine benannte Aktion eines laufenden Plugins im Auftrag der Lehrkraft
  /// aus (Klick in „Plugins“, Kontext „Aktion“, E42).
  Future<PluginAktionErgebnis> aktionAusfuehren(
    PluginEintrag e,
    String kennung, {
    required Profil profil,
    AufrufKontext? kontext,
  }) => _aufrufe.aktionAusfuehren(e, kennung, profil: profil, kontext: kontext);

  /// Beendet ein einzelnes laufendes Plugin (etwa vor dem Deinstallieren).
  Future<void> pluginBeenden(PluginEintrag e) => _prozesse.pluginBeenden(e);

  /// Beendet alle laufenden Plugins, schließt die Adresse der App und leert
  /// den Download-Ordner.
  Future<void> beenden() async {
    _beendet = true;
    _installationsTimer?.cancel();
    // Nur ein laufender Austausch wird abgewartet, damit er vollständig endet.
    if (_installiertGerade.isNotEmpty) await _installationsKette;
    _plugins?.aenderungsHoererEntfernen(sitzungenAbgleichen);
    _profile.leeren();
    _aufrufe.aktionsMeldungenLeeren();
    zustaende.allePluginMeldungenEntfernen();
    await Future.wait([
      ?_angehaengt?.beenden(),
      _prozesse.alleBeenden(),
    ]);
    final adresse = _adresse;
    if (adresse != null) {
      try {
        await (await adresse).beenden();
      } catch (_) {
        // Ließ sie sich nicht öffnen, ist nichts zu schließen.
      }
    }
    final d = downloads;
    if (d != null) {
      int geblieben;
      try {
        geblieben = d.leeren();
      } on PrivaterOrdnerFehler {
        _protokoll.eintrag(Art.fehler, 'Ordner für Downloads von Plugins: nicht privat, nicht geleert');
        return;
      }
      if (geblieben > 0) {
        _protokoll.eintrag(
          Art.info,
          'Ordner für Downloads von Plugins: $geblieben Einträge in Benutzung, der nächste Start leert sie',
        );
      }
    }
  }
}
