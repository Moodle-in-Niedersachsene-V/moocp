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

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show ChangeNotifier, Listenable;

import 'archiv.dart';
import 'entscheidung.dart';
import 'installationsablage.dart';
import 'plugin_update.dart';
import '../mcp/werkzeugquelle.dart';
import '../moodle/moodle_zugang.dart' show MoodleFehler, MoodleZugang;
import '../plattform/kindprozess.dart';
import '../plattform/plattform.dart';
import '../plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import '../profil.dart';
import '../moodle/script_template.dart';
import '../protokoll.dart';
import 'ablage.dart';
import 'app_adresse.dart';
import 'beschreibung.dart';
import 'dialoge.dart';
import 'downloads.dart';
import 'entwicklung.dart';
import 'moodle_schreiben.dart' show datenschutzAutomatischKennzeichnung, testantwortenKennzeichnung, zusatzKennzeichnung;
import 'datenschutz.dart';
import 'plugins.dart';
import 'pruefsumme.dart';
import 'schnittstelle.dart';
import 'verbindung.dart';
import 'zeitgrenze.dart';
import 'zustand.dart';

export 'verbindung.dart' show fensterGeoeffnetText, fensterNichtGeoeffnetText;

part 'live_installation.dart';
part 'prozessfamilie.dart';

/// Ergebnis einer von der Lehrkraft ausgelösten Plugin-Aktion (E42, #430).
class PluginAktionErgebnis {
  const PluginAktionErgebnis({required this.ok, this.text = ''});

  final bool ok;
  final String text;
}

/// Startet das Programm eines Plugins; die Vorgabe ist [prozessStarten].
typedef ProzessStarter =
    Future<Process> Function(
      String programm,
      List<String> argumente, {
      required Map<String, String> umgebung,
      required String arbeitsordner,
    });

/// [umgebung] kommt zu der Umgebung der App hinzu, ohne den Schlüssel eines
/// Entwicklungs-Plugins (plattform/kindprozess.dart); der Schlüssel dieses
/// Starts steht darin.
Future<Process> _prozessStarten(
  String programm,
  List<String> argumente, {
  required Map<String, String> umgebung,
  required String arbeitsordner,
}) => prozessStarten(programm, argumente, dazu: umgebung, arbeitsordner: arbeitsordner);

/// Wie oft die App versucht, ein Plugin zu starten, beim Start der App wie
/// beim Neustart nach einem Absturz: der Versuch und ein zweiter. Die beiden
/// Versuche eines Starts sind ein Start; als Neustart nach einem Absturz
/// ([LaufendePlugins.neustartFrist]) zählt keiner von ihnen.
const _startversuche = 2;

/// Eine Frist als Text für Protokoll und Dialog: „einer Minute“, „2 Minuten“,
/// „30 Sekunden“.
String _fristText(Duration d) => d.inSeconds % 60 == 0 && d.inMinutes > 0
    ? (d.inMinutes == 1 ? 'einer Minute' : '${d.inMinutes} Minuten')
    : (d.inSeconds == 1 ? 'einer Sekunde' : '${d.inSeconds} Sekunden');

/// Name und Version eines Plugins für das Protokoll.
String _name(PluginEintrag e) => '„${e.anzeigename}“ ${e.beschreibung!.version}';

/// Was die KI von dem Aufruf bekommt, der beim Absturz lief. Er sagt nicht,
/// das Plugin sei ausgefallen: Das steht erst nach dem Neustart fest, und
/// meist arbeitet es einen Augenblick später wieder.
String _absturzText(PluginEintrag e) =>
    'Das Plugin „${e.anzeigename}“ hat sich während dieses Aufrufs unerwartet beendet. '
    'Der Aufruf ist nicht zu Ende gelaufen und wird nicht wiederholt; ob davor schon '
    'etwas geschehen ist, ist offen. moocp startet das Plugin neu; gelingt das nicht, '
    'melden seine Werkzeuge den Ausfall.';

/// Was die KI von jedem Werkzeug eines ausgefallenen Plugins bekommt.
String _ausfallText(PluginEintrag e) =>
    'Das Plugin „${e.anzeigename}“ ist ausgefallen. Seine Werkzeuge stehen erst '
    'wieder zur Verfügung, wenn es in den Einstellungen unter „Plugins“ oder moocp neu gestartet wird.';

/// Was die KI bekommt, wenn die Datenschutzsperre die Antwort eines Plugins
/// angehalten hat: ein fester Text mit Plugin und Werkzeug, nie das Wort und
/// nie ein Auszug.
String gesperrtText(String plugin, String werkzeug) =>
    'Gesperrt: Die Antwort des Werkzeugs „$werkzeug“ (Plugin „$plugin“) enthält möglicherweise personenbezogene '
    'Daten und geht deshalb nicht an die KI, auch nicht in Teilen. Hol das Ergebnis nicht auf anderem Weg, '
    'sondern sag der Lehrkraft, dass es gesperrt wurde.';

class _Laufend {
  _Laufend(this.eintrag, this.prozess, this.verbindung, this.beendet, this.schluessel);
  final PluginEintrag eintrag;
  final Process prozess;
  final PluginVerbindung verbindung;
  final Future<int> beendet;

  /// Der Schlüssel dieses Starts, für das Abmelden an der Adresse der App.
  /// Geheim: in keinem Protokoll.
  final String schluessel;

  /// Erfüllt sich, wenn das Programm unerwartet endet; ein laufender Aufruf
  /// bekommt dann sofort den Fehler, statt auf eine Antwort zu warten, die
  /// nicht mehr kommt.
  final abgestuerzt = Completer<void>();

  String get name => _name(eintrag);
}

/// Die laufenden Plugins und ihre Werkzeuge, als eine Werkzeugquelle für die
/// MCP-Server aller Profile.
class LaufendePlugins implements WerkzeugQuelle {
  LaufendePlugins(
    this._protokoll, {
    this.starter = _prozessStarten,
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
  }) : _profileQuelle = profile,
       _jetzt = jetzt ?? DateTime.now,
       _timer = timer ?? Timer.new {
    zustaende.addListener(_werkzeugeMelden);
    for (final f in downloads?.pfadformen ?? const <String>{}) {
      pruefung.pfadSperren(f);
    }
    for (final f in ablage?.pfadformen ?? const <String>{}) {
      pruefung.pfadSperren(f, herkunft: Herkunft.datenOrdner);
    }
  }

  final Protokoll _protokoll;

  /// Der Ordner für Downloads über Zusatzadressen (downloads.dart), beim
  /// Start der App eingerichtet und geleert; [beenden] leert ihn wieder. Sein
  /// Pfad steht in der [pruefung], von Anfang an. Null ohne Oberfläche
  /// (Tests): Dann gibt es keinen solchen Download.
  final PluginDownloads? downloads;

  /// Die Ablage für Plugins (Datenordner, Einstellungen, Geheimnisse, E42);
  /// der Pfad der Datenordner steht wie [downloads] in der [pruefung].
  final PluginAblage? ablage;

  /// Die Namen und Pfade der Datenschutzprüfung, je Plugin, für die ganze App:
  /// geteilt mit der Adresse der App, an der ein Plugin Namen nennt, und mit
  /// einem angehängten Entwicklungs-Plugin. Nur im Arbeitsspeicher.
  final pruefung = Datenschutzpruefung();

  /// Die gemeldeten Zustände der Plugins (zustand.dart), geteilt mit der
  /// Adresse der App und der Oberfläche.
  final zustaende = PluginZustaende();

  /// Benachrichtigt die Oberfläche bei Änderungen an Zustand, Absturz oder
  /// Neustart eines Plugins.
  late final Listenable aenderungen = Listenable.merge([zustaende, _aktionenAenderung]);

  final _aktionenAenderung = _WerkzeugAenderung();
  final _laufendeAktionen = <String>{};
  final _aktionsMeldungen = <String, PluginAktionErgebnis>{};

  /// Ob die Aktion [kennung] von [e] gerade läuft. Der Stand liegt hier statt
  /// in der Oberfläche, damit er einen Wechsel der Kategorie übersteht (#506).
  bool aktionLaeuft(PluginEintrag e, String kennung) => _laufendeAktionen.contains('${e.ordner}:$kennung');

  /// Das letzte Ergebnis einer Aktion von [e] (nur mit Text oder Fehler).
  PluginAktionErgebnis? aktionsMeldung(PluginEintrag e) => _aktionsMeldungen[e.ordner];

  /// Löst die Aktion auf Klick aus: höchstens einmal zugleich je Aktion, mit
  /// Ergebnis in [aktionsMeldung]; Änderungen kommen über [aenderungen].
  Future<void> aktionStarten(PluginEintrag e, String kennung, {required Profil profil}) async {
    final schluessel = '${e.ordner}:$kennung';
    if (!_laufendeAktionen.add(schluessel)) return;
    _aktionsMeldungen.remove(e.ordner);
    _aktionenAenderung.melden();
    try {
      final ergebnis = await aktionAusfuehren(e, kennung, profil: profil);
      if (!ergebnis.ok || ergebnis.text.isNotEmpty) _aktionsMeldungen[e.ordner] = ergebnis;
    } finally {
      _laufendeAktionen.remove(schluessel);
      _aktionenAenderung.melden();
    }
  }

  final _werkzeugAenderung = _WerkzeugAenderung();

  /// Meldet jedes Mal, wenn sich die Werkzeuge ändern könnten, die [werkzeuge]
  /// nennt: ein Plugin gestartet, abgestürzt, neu gestartet, ausgefallen,
  /// beendet, in einem Profil ein- oder ausgeschaltet, ein Entwicklungs-Plugin
  /// verbunden. Es meldet lieber einmal zu viel als zu wenig; wer zuhört
  /// (McpDienst.werkzeugAenderung), vergleicht die Listen selbst.
  Listenable get werkzeugAenderung => _werkzeugAenderung;

  void _werkzeugeMelden() {
    if (!_beendet) _werkzeugAenderung.melden();
  }

  /// Der aktuelle Zustand von [e] (App-seitig gesetzt oder vom laufenden
  /// Plugin über `/v1/zustand` gemeldet); null ohne Meldung.
  PluginZustandsmeldung? zustand(PluginEintrag e) => zustaende.fuer(e);

  /// Setzt einen Zustand von App-Seite für [e] (z. B. `problem` bei ungültigen
  /// Verknüpfungen im Plugin-Ordner).
  void zustandSetzen(PluginEintrag e, PluginZustandsmeldung meldung) => zustaende.appSetzen(e.ordner, meldung);

  /// Entfernt einen von App-Seite gesetzten Zustand für [e].
  void zustandEntfernen(PluginEintrag e) => zustaende.appEntfernen(e.ordner);

  /// Die Dialoge der Plugins, die die Oberfläche zeigt (dialoge.dart); null,
  /// wenn niemand sie zeigt (Tests): Dann lehnt die Adresse der App jeden
  /// Dialog ab.
  final PluginDialoge? dialoge;

  /// Wie das Programm eines Plugins gestartet wird; die Vorgabe ist
  /// [prozessStarten] mit Umgebung und Arbeitsordner.
  final ProzessStarter starter;

  /// So lange darf ein Plugin brauchen, bis es auf initialize antwortet und
  /// seine Werkzeuge nennt; danach gilt der Versuch als gescheitert. Gemessen
  /// mit dem Zeitgeber (`timer`), wie die Zeitgrenzen der Aufrufe.
  final Duration startfrist;

  /// Stürzt ein Plugin binnen dieser Frist nach einem Neustart wieder ab,
  /// startet die App es nicht noch einmal: Es ist ausgefallen. Danach startet
  /// jeder Absturz es neu. Einstellbar nur für Tests.
  final Duration neustartFrist;

  /// Frist nach `notifications/moocp/ende` und dem Schließen der Standardeingabe,
  /// bis moocp ein weiterlaufendes Plugin hart beendet (Vorgabe 3 Sekunden, E42).
  final Duration beendenFrist;

  final DateTime Function() _jetzt;
  final Zeitgeber _timer;

  /// Für ein Entwicklungs-Plugin: wie oft die App nachsieht, ob die
  /// Verbindung steht, und wie lange ein Versuch dauern darf
  /// ([AngehaengtesPlugin]).
  final Duration entwicklungsIntervall;
  final Duration entwicklungsFrist;

  Plugins? _plugins;

  /// Liefert die aktuellen Instanzprofile samt [AufrufKontext] für `/v1/profile`
  /// und Plugin-Sitzungen (`/v1/sitzung/beginnen`).
  Iterable<({Profil profil, AufrufKontext kontext})> Function()? _profileQuelle;

  /// Verbindet die Quelle der Instanzprofile (etwa aus dem Hauptfenster, das
  /// Profile hinzufügen und entfernen kann).
  void profileSetzen(Iterable<({Profil profil, AufrufKontext kontext})> Function() quelle) {
    _profileQuelle = quelle;
  }

  /// Beendet jede laufende Plugin-Sitzung, deren Profil fehlt, nicht mehr
  /// angemeldet ist oder in dem das Plugin ausgeschaltet wurde, und meldet
  /// betroffenen laufenden Plugins `notifications/moocp/profil` (`ausgeschaltet`).
  void sitzungenAbgleichen() {
    _werkzeugeMelden();
    _offen?.sitzungenAbgleichen();
    final quelle = _profileQuelle;
    final nachKennung = quelle == null
        ? const <String, Profil>{}
        : {for (final p in quelle()) p.profil.kennung: p.profil};
    for (final l in _laufend.values.toList()) {
      final ordner = l.eintrag.ordner;
      final vorher = _aktiveProfileJePlugin[ordner] ?? const <String>{};
      final jetztAktiv = _plugins?.stand(l.eintrag).profile ?? const <String>{};
      for (final kennung in vorher) {
        if (!jetztAktiv.contains(kennung)) {
          final profil = nachKennung[kennung];
          if (profil != null) {
            unawaited(l.verbindung.profilMelden(profil.mcpName, PluginProfilZustand.ausgeschaltet));
          }
        }
      }
      _aktiveProfileJePlugin[ordner] = Set<String>.from(jetztAktiv);
      // Ein Rückruf, der während des Laufs bekannt wird, beendet das Plugin.
      if (_plugins?.rueckrufGrund(l.eintrag) != null) unawaited(pluginBeenden(l.eintrag));
    }
  }

  /// Meldet jedem in [profil] eingeschalteten laufenden Plugin, dass sich
  /// [profil] angemeldet hat (`notifications/moocp/profil`, `angemeldet`, E42).
  Future<void> profilAngemeldet(Profil profil) =>
      _profilMeldenAn(profil.mcpName, PluginProfilZustand.angemeldet, [
        for (final l in _laufend.values)
          if (_aktiv(l.eintrag, profil)) l,
      ]);

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen von [profil] und
  /// meldet jedem in [profil] eingeschalteten laufenden Plugin
  /// `notifications/moocp/profil` (`abgemeldet`).
  Future<void> profilAbgemeldet(Profil profil) async {
    _offen?.sitzungenFuerProfilBeenden(profil.kennung);
    await _profilMeldenAn(profil.mcpName, PluginProfilZustand.abgemeldet, [
      for (final l in _laufend.values)
        if (_aktiv(l.eintrag, profil)) l,
    ]);
  }

  /// Bindet die An- und Abmelde-Hörer von [moodle] an [profilAngemeldet] und
  /// [profilAbgemeldet] und merkt sich den zuletzt gemeldeten Zustand:
  /// `abgemeldet` geht nur hinaus, wenn zuvor `angemeldet` gemeldet war (nicht
  /// nach stillschweigendem Abmelden bei frischem SSO-Start oder fehlgeschlagener
  /// Anmeldung). Gibt eine Funktion zum Lösen beider Hörer zurück.
  void Function() profilAnmeldungBinden(Profil Function() profil, MoodleZugang moodle) {
    var gemeldetAngemeldet = moodle.anmeldungBesteht;
    void an() {
      gemeldetAngemeldet = true;
      unawaited(profilAngemeldet(profil()));
    }
    void ab() {
      if (!gemeldetAngemeldet) return;
      gemeldetAngemeldet = false;
      unawaited(profilAbgemeldet(profil()));
    }
    moodle.anmeldeHoererHinzufuegen(an);
    moodle.abmeldeHoererHinzufuegen(ab);
    return () {
      moodle.anmeldeHoererEntfernen(an);
      moodle.abmeldeHoererEntfernen(ab);
    };
  }

  /// Beendet alle laufenden Plugin-Sitzungen des entfernten Profils und meldet
  /// jedem laufenden Plugin, das vor dem Entfernen in diesem Profil eingeschaltet
  /// war, `notifications/moocp/profil` (`entfernt`).
  Future<void> profilEntfernt(String profilKennung, {String? mcpName}) async {
    final name = mcpName ?? _profilMcpName(profilKennung);
    final betroffen = [
      for (final l in _laufend.values)
        if (_aktiveProfileJePlugin[l.eintrag.ordner]?.contains(profilKennung) == true) l,
    ];
    _offen?.sitzungenFuerProfilBeenden(profilKennung);
    for (final s in _aktiveProfileJePlugin.values) {
      s.remove(profilKennung);
    }
    if (name != null) await _profilMeldenAn(name, PluginProfilZustand.entfernt, betroffen);
  }

  String? _profilMcpName(String profilKennung) {
    final quelle = _profileQuelle;
    if (quelle == null) return null;
    for (final (:profil, kontext: _) in quelle()) {
      if (profil.kennung == profilKennung) return profil.mcpName;
    }
    return null;
  }

  Future<void> _profilMeldenAn(String mcpName, PluginProfilZustand zustand, List<_Laufend> ziele) async {
    await Future.wait([
      if (_angehaengt case final a?) a.profilMelden(mcpName, zustand),
      for (final l in ziele) l.verbindung.profilMelden(mcpName, zustand),
    ]);
  }

  /// Merkt sich die Profile, in denen [e] aktuell eingeschaltet ist, um beim
  /// Ausschalten gezielt `notifications/moocp/profil` (`ausgeschaltet`) zu senden.
  final _aktiveProfileJePlugin = <String, Set<String>>{};

  void _aktiveProfileMerken(PluginEintrag e) {
    final stand = _plugins?.stand(e);
    _aktiveProfileJePlugin[e.ordner] = stand == null ? <String>{} : Set<String>.from(stand.profile);
  }

  bool _aktivNachKurzname(String kurzname, Profil profil) {
    if (_angehaengt?.plugin.kurzname == kurzname) return true;
    final plugins = _plugins;
    if (plugins == null) return false;
    final e = plugins.eintraege.where((x) => x.beschreibung?.kurzname == kurzname).firstOrNull;
    return e != null && _aktiv(e, profil);
  }

  List<PluginProfil> _pluginProfile() {
    final quelle = _profileQuelle;
    if (quelle == null) return const [];
    return [
      for (final (:profil, :kontext) in quelle())
        PluginProfil(
          profil: profil,
          kontext: kontext,
          aktiv: (kurzname) => _aktivNachKurzname(kurzname, profil),
        ),
    ];
  }

  /// Das angehängte Entwicklungs-Plugin; null ohne `--plugin-entwicklung` oder
  /// wenn die Lehrkraft es abgelehnt hat.
  AngehaengtesPlugin? _angehaengt;

  /// Die Namen der eingebauten Werkzeuge, aus [starten]; auch ein Neustart
  /// prüft die Werkzeugnamen dagegen.
  Set<String> _eingebaut = const {};

  Future<bool> Function()? skillsSynchronisieren;
  Directory? _installationsWurzel;
  PluginInstallationsablage? _installationsablage;
  final _installationen = <String, VorbereitetePluginInstallation>{};
  final _installationsFehler = <String, String>{};
  final _installationsInfo = <String, String>{};
  final _installationsSkillFehler = <String>{};
  Future<void> _installationsKette = Future.value();
  final _installiertGerade = <String>{};
  final _startOrdner = <String>{};
  Future<void> _startKette = Future.value();
  Timer? _installationsTimer;
  bool _prueftInstallationen = false;

  final _laufend = <String, _Laufend>{};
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

  /// Prozesse, deren Plugin gerade startet: [beenden] beendet auch sie, damit
  /// keines zurückbleibt, wenn die App während des Starts geschlossen wird.
  final _imStart = <Process, Future<int>>{};

  /// Gesetzt von [beenden]; danach startet nichts mehr, und ein endendes
  /// Programm ist kein Absturz.
  bool _beendet = false;

  /// Die Adresse der App für Plugins (app_adresse.dart): geöffnet vor dem
  /// ersten Plugin, geschlossen mit [beenden]. Ohne Plugin gibt es sie nicht.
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
        profile: _pluginProfile,
        jetzt: _jetzt,
        zustaende: zustaende,
      ).then((a) => _offen = a);

  /// Die Adresse der App für Plugins; null, solange kein Plugin gestartet
  /// oder angehängt ist.
  Uri? get appAdresse => _offen?.adresse;

  /// Warum das Plugin nicht läuft, ein Satz auf Deutsch; null, wenn es läuft
  /// oder nicht gestartet werden sollte.
  String? startfehler(PluginEintrag e) => _fehler[e.ordner];

  Future<void> zugestimmteStarten() {
    final lauf = _startKette.then((_) => _zugestimmteStarten());
    _startKette = lauf.catchError((Object _) {});
    return lauf;
  }

  /// Ob das Plugin läuft.
  bool laeuft(PluginEintrag e) => _laufend.containsKey(e.ordner);

  /// Ob das Plugin nach einem Absturz gerade neu startet.
  bool startetNeu(PluginEintrag e) => _neustart.containsKey(e.ordner);

  /// Ob das Plugin ausgefallen ist: Es läuft erst wieder nach manuellem
  /// Neustart im Dialog „Plugins“ ([neustarten]) oder nach einem Neustart der
  /// App; der Grund steht in [startfehler].
  bool ausgefallen(PluginEintrag e) => _ausgefallen.containsKey(e.ordner);

  /// Die Namen der ausgefallenen Plugins, für die Titelzeile. Jeder Ausfall
  /// schreibt eine Zeile ins Protokoll; die Titelzeile folgt dem Protokoll
  /// und erfährt so davon.
  List<String> get ausgefalleneNamen => [for (final a in _ausgefallen.values) a.eintrag.anzeigename];

  /// Das angehängte Entwicklungs-Plugin für die Titelzeile: Name und ob es
  /// gerade verbunden ist; null, wenn keines angehängt ist. Jede Verbindung
  /// und jeder Verlust schreibt eine Zeile ins Protokoll, dem die Titelzeile
  /// folgt.
  ({String name, bool verbunden})? get entwicklung => switch (_angehaengt) {
    final a? => (name: a.plugin.name, verbunden: a.verbunden),
    null => null,
  };

  /// Hängt das Entwicklungs-Plugin an, dem die Lehrkraft in diesem Lauf
  /// zugestimmt hat (entwicklung.dart): einmal je App, vor [starten], damit
  /// ein installiertes Plugin mit demselben Kurznamen nicht startet. Wartet
  /// höchstens auf den ersten Versuch; ist das Plugin noch nicht erreichbar,
  /// verbindet sich die App später. Nichts davon geht in die Einstellungen.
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
      vergeben: () => _vergeben(ohne: ''),
      intervall: entwicklungsIntervall,
      versuchsfrist: entwicklungsFrist,
      adresse: adresse,
      beiWerkzeugen: _werkzeugeMelden,
    );
    _angehaengt = a;
    await a.starten();
  }

  /// Startet jedes Plugin, dem für seinen jetzigen Stand zugestimmt ist und
  /// das noch nicht läuft, nacheinander in der Reihenfolge von
  /// [Plugins.eintraege]. [eingebaut] sind die Namen der eingebauten
  /// Werkzeuge; ein Plugin, dessen Werkzeug einen davon oder den eines schon
  /// gestarteten Plugins trägt, lädt nicht. Was nicht startet, steht mit dem
  /// Grund im Protokoll und in [startfehler]; die App läuft ohne es. Antwortet
  /// ein Plugin nicht binnen der [startfrist] oder endet es dabei, bekommt es
  /// einen zweiten Versuch; scheitert auch der, ist es ausgefallen.
  ///
  /// Die Werkzeugliste eines gestarteten Plugins merkt sich die App in den
  /// Einstellungen ([Plugins.werkzeugeMerken]), damit `moocp.exe
  /// --werkzeugliste` sie ohne das Plugin ausgeben kann; vorher verwirft sie
  /// die gemerkten Listen, die zu keinem zugestimmten Stand mehr gehören
  /// ([Plugins.werkzeugeAufraeumen]). Aufgeräumt wird hier und nicht beim
  /// Suchen, weil erst jetzt feststeht, wem die Lehrkraft zugestimmt hat.
  Future<void> starten(Plugins plugins, {required Set<String> eingebaut}) async {
    _plugins?.aenderungsHoererEntfernen(sitzungenAbgleichen);
    _plugins = plugins;
    plugins.beiAenderung(sitzungenAbgleichen);
    _eingebaut = eingebaut;
    await plugins.werkzeugeAufraeumen();
    for (final stand in plugins.staende) {
      if (_beendet) return;
      final e = stand.eintrag;
      if (e.verknuepfungsFehler && e.fehler != null) {
        zustandSetzen(e, PluginZustandsmeldung(art: PluginZustandsart.problem, text: e.fehler!));
        continue;
      }
      if (stand.zustand == PluginZustand.offen && plugins.verknuepfungenSeitZustimmungGeaendert(e)) {
        const grund =
            'Eine Verknüpfung im Plugin-Ordner hat ein anderes Ziel als bei der Zustimmung; '
            'das Plugin startet nicht, bis Sie erneut zustimmen.';
        zustandSetzen(e, const PluginZustandsmeldung(art: PluginZustandsart.problem, text: grund));
        _protokoll.eintrag(Art.fehler, 'Plugin „${e.anzeigename}“ nicht gestartet: $grund');
        continue;
      }
      // Ein Plugin ohne Programm (E46) besteht nur aus Skills: nichts zu starten.
      if (stand.zustand != PluginZustand.zugestimmt || e.ohneProgramm || _bekannt(e.ordner) || _installiertGerade.contains(e.ordner) || _installationen.containsKey(e.ordner)) continue;
      if (_angehaengt case final a? when a.plugin.kurzname == e.beschreibung!.kurzname) {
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
          if (_beendet) return;
          if (versuche < _startversuche) {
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

  bool _bekannt(String ordner) =>
      _startOrdner.contains(ordner) || _laufend.containsKey(ordner) || _neustart.containsKey(ordner) || _ausgefallen.containsKey(ordner);

  Future<_Laufend> _starten(PluginEintrag e) async {
    _startOrdner.add(e.ordner);
    try {
      return await _startenVorbereitet(e);
    } finally {
      _startOrdner.remove(e.ordner);
    }
  }

  Future<_Laufend> _startenVorbereitet(PluginEintrag e) async {
    final b = e.beschreibung!;
    // Der Rückruf vor jedem Start, auch vor einem Neustart (E46).
    if (_plugins?.rueckrufGrund(e) case final grund?) throw PluginFehler('Zurückgerufen: $grund');
    // Die Schnittstelle vor jedem Start, auch vor einem Neustart
    // (schnittstelle.dart). Ein unpassendes Plugin lädt schon beim Suchen
    // nicht (plugins.dart); diese Prüfung hält das fest, gleich woher der
    // Eintrag kommt.
    final urteil = schnittstelleUrteil(b.schnittstelle);
    if (urteil != SchnittstellenUrteil.passt) throw PluginFehler(schnittstelleGrund(urteil, b.schnittstelle));
    // Unmittelbar vor dem Start noch einmal, auch vor einem Neustart: Seit der
    // Suche kann jemand Dateien ausgetauscht haben. Weicht die Summe ab,
    // startet das Plugin nicht; beim nächsten Start fragt die Zustimmung neu.
    // Zwischen dieser Summe und dem Start des Programms bleibt ein kurzes
    // Zeitfenster; ein Programm, das genau dann getauscht wird, liefe.
    // Hingenommen: Wer das kann, schreibt ohnehin im Benutzerprofil der
    // Lehrkraft und erreicht dort mehr als den Plugin-Ordner.
    final String summe;
    try {
      summe = await pluginPruefsumme(Directory(e.pfad));
    } on PluginVerknuepfungsFehler catch (f) {
      zustandSetzen(e, PluginZustandsmeldung(art: PluginZustandsart.problem, text: f.grund));
      rethrow;
    } on FileSystemException catch (x) {
      throw PluginFehler('Die Dateien des Plugins lassen sich nicht lesen (${x.runtimeType}).');
    }
    if (summe != e.pruefsumme) {
      const grund =
          'Die Dateien oder Verknüpfungen des Plugins haben sich seit der Zustimmung geändert; '
          'moocp fragt beim nächsten Start neu.';
      zustandSetzen(e, const PluginZustandsmeldung(art: PluginZustandsart.problem, text: grund));
      throw const PluginFehler(grund);
    }
    if (_beendet) throw const PluginFehler('moocp wurde während des Starts beendet.');
    final AppAdresse adresse;
    try {
      adresse = await _adresseHolen();
    } on SocketException {
      throw const PluginFehler('Die Adresse der App für Plugins ließ sich nicht öffnen.');
    }
    final port = await _freierPort();
    final schluessel = _schluessel();
    // Mit dem Schlüssel dieses Starts meldet sich das Plugin an der Adresse
    // der App an; der Schlüssel eines früheren Starts gilt dort nicht mehr.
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
        weiter: () => lebt && !_beendet,
        adresse: adresse.adresse,
        aktionen: b.aktionen,
        pluginName: e.anzeigename,
        werkzeugeErlaubt: b.werkzeuge,
      );
      if (_beendet) {
        await verbindung.schliessen();
        throw const PluginFehler('moocp wurde während des Starts beendet.');
      }
      return _Laufend(e, prozess, verbindung, beendet, schluessel);
    } catch (_) {
      adresse.pluginAbmelden(b.kurzname, schluessel);
      await _prozessBeenden(prozess, beendet, frist: beendenFrist);
      rethrow;
    } finally {
      // Only drops the bookkeeping entry. Do not await the removed future here: inside `finally` that would wait for the queued process exit.
      unawaited(_imStart.remove(prozess));
    }
  }

  /// Die Werkzeugnamen der eingebauten Werkzeuge und aller anderen Plugins,
  /// auch der ausgefallenen: Deren Werkzeuge bleiben in der Liste. Für das
  /// Entwicklungs-Plugin selbst ist [ohne] leer; seine eigenen Werkzeuge
  /// zählen dann nicht, für jedes andere Plugin schon.
  Set<String> _vergeben({required String ohne}) => {
    ..._eingebaut,
    for (final (e, liste) in _alle())
      if (e.ordner != ohne) ...liste.map((w) => w.name),
    if (ohne.isNotEmpty) ...?_angehaengt?.werkzeuge.map((w) => w.name),
  };

  /// Jedes Plugin mit Werkzeugen in der Liste: laufend, im Neustart,
  /// ausgefallen.
  Iterable<(PluginEintrag, List<WerkzeugBeschreibung>)> _alle() sync* {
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

  /// Nimmt ein gestartetes Plugin auf und achtet von nun an darauf, ob sein
  /// Programm unerwartet endet.
  void _einsetzen(_Laufend l) {
    _laufend[l.eintrag.ordner] = l;
    _aktiveProfileMerken(l.eintrag);
    _fehler.remove(l.eintrag.ordner);
    zustaende.appEntfernen(l.eintrag.ordner);
    zustaende.benachrichtigen();
    unawaited(l.beendet.then((code) => _abgestuerzt(l, code)));
  }

  /// Das Programm eines laufenden Plugins ist zu Ende. Hat die App es selbst
  /// beendet ([beenden] nimmt es vorher aus der Liste), ist das kein Absturz.
  void _abgestuerzt(_Laufend l, int code) {
    final e = l.eintrag;
    if (_beendet || !identical(_laufend[e.ordner], l)) return;
    _laufend.remove(e.ordner);
    _aktiveProfileJePlugin.remove(e.ordner);
    l.abgestuerzt.complete();
    _offen?.pluginAbmelden(e.beschreibung!.kurzname, l.schluessel);
    unawaited(l.verbindung.schliessen());
    _protokoll.eintrag(Art.fehler, 'Plugin ${l.name} unerwartet beendet (Exit-Code $code)');
    if (_installationen.containsKey(e.ordner)) {
      _neustart[e.ordner] = (eintrag: e, werkzeuge: const [], fertig: _nachPluginEndeInstallieren(l));
      _werkzeugeMelden();
      zustaende.benachrichtigen();
      return;
    }
    final werkzeuge = l.verbindung.werkzeuge;
    final seit = _seitNeustart[e.ordner];
    if (seit != null && seit.elapsed < neustartFrist) {
      _ausfallen(
        e,
        werkzeuge,
        'Es hat sich binnen ${_fristText(neustartFrist)} nach seinem Neustart wieder unerwartet beendet.',
      );
      return;
    }
    _neustart[e.ordner] = (eintrag: e, werkzeuge: werkzeuge, fertig: _neustarten(e, werkzeuge));
    zustaende.benachrichtigen();
  }

  /// Startet ein ausgefallenes Plugin auf Wunsch der Lehrkraft neu (Knopf
  /// „Neu starten“ im Dialog „Plugins“). Nach dem Neustart gelten ein neuer
  /// Port, ein neuer Schlüssel und wieder die Regel für wiederholte Abstürze
  /// ([neustartFrist]). Gibt zurück, ob das Plugin danach läuft.
  Future<bool> neustarten(PluginEintrag e) async {
    if (_beendet) return false;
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
    zustaende.benachrichtigen();
    await fertig;
    return laeuft(e);
  }

  /// Der Neustart nach einem Absturz. Liefert das Plugin danach andere
  /// Werkzeuge, melden die MCP-Server es den verbundenen KI-Werkzeugen
  /// ([werkzeugAenderung]); die Namensregeln gelten neu.
  Future<void> _neustarten(PluginEintrag e, List<WerkzeugBeschreibung> vorher) async {
    // Erst nach einem Schritt, damit _abgestuerzt den Neustart eingetragen
    // hat, bevor er ihn wieder austrägt.
    await Future<void>.delayed(Duration.zero);
    _Laufend? gestartet;
    try {
      // Wie beim Start der App ([starten]): Antwortet das Plugin nicht binnen
      // der Startfrist oder endet es dabei, gibt es einen zweiten Versuch; ein
      // Plugin, das nach einem Absturz einmal langsam hochkommt, soll nicht bis
      // zum Neustart der App ausfallen. Regelverstöße (Prüfsumme,
      // Werkzeugnamen) bekommen keinen.
      for (var versuche = 1; gestartet == null; versuche++) {
        try {
          gestartet = await _starten(e);
        } on PluginStartFehler catch (f) {
          if (_beendet || versuche >= _startversuche) rethrow;
          _protokoll.eintrag(
            Art.fehler,
            'Plugin „${e.anzeigename}“ nicht neu gestartet: ${f.grund} moocp versucht es noch einmal.',
          );
        }
      }
    } on PluginFehler catch (f) {
      _neustart.remove(e.ordner);
      if (!_beendet) _ausfallen(e, vorher, f.grund);
      return;
    } catch (x) {
      _neustart.remove(e.ordner);
      if (!_beendet) _ausfallen(e, vorher, 'Der Neustart ist gescheitert (${x.runtimeType}).');
      return;
    }
    final l = gestartet;
    _neustart.remove(e.ordner);
    _seitNeustart[e.ordner] = Stopwatch()..start();
    _einsetzen(l);
    _protokoll.eintrag(Art.info, 'Plugin ${l.name} neu gestartet (${l.verbindung.werkzeuge.length} Werkzeuge)');
    try {
      await _plugins?.werkzeugeMerken(e, l.verbindung.werkzeuge);
    } catch (x) {
      _protokoll.eintrag(Art.fehler, 'Werkzeugliste des Plugins ${l.name} nicht gemerkt (${x.runtimeType})');
    }
  }

  void _ausfallen(PluginEintrag e, List<WerkzeugBeschreibung> werkzeuge, String grund) {
    _ausgefallen[e.ordner] = (eintrag: e, werkzeuge: werkzeuge);
    _fehler[e.ordner] = grund;
    _protokoll.eintrag(
      Art.fehler,
      'Plugin ${_name(e)} ausgefallen: $grund Es lässt sich in den Einstellungen unter „Plugins“ neu starten.',
    );
    zustaende.benachrichtigen();
  }

  /// Die Werkzeuge der Plugins, die in [profil] eingeschaltet sind, ohne
  /// die, deren Name mit `mcp__<Profil>__` davor länger als 64 Zeichen wäre
  /// (verbindung.dart, werkzeugnameZuLang): Claude Code nähme sie nicht an.
  /// Der Kurzname ist so begrenzt, dass bei einem Profilnamen bis 17 Zeichen
  /// alles passt, und länger wird der eines neuen Profils nicht; nur ein
  /// Profil mit älterem, längerem Namen kann betroffen sein. Was fehlt, nennt das
  /// Protokoll einmal je Profil, Plugin und Werkzeugliste, nicht bei jeder
  /// Sitzung, und der Dialog „Plugins“ beim Plugin ([zuLangeWerkzeuge]).
  @override
  List<WerkzeugBeschreibung> werkzeuge(Profil profil) {
    final ergebnis = <WerkzeugBeschreibung>[];
    void dazu(String plugin, List<WerkzeugBeschreibung> liste) {
      final zuLang = [for (final w in liste) if (werkzeugnameZuLang(profil.mcpName, w.name)) w.name];
      ergebnis.addAll(zuLang.isEmpty ? liste : liste.where((w) => !zuLang.contains(w.name)));
      if (zuLang.isNotEmpty && _zuLangGemeldet.add('${profil.kennung}\n$plugin\n${zuLang.join('\n')}')) {
        _protokoll.eintrag(
          Art.info,
          'Plugin „$plugin“: ${_werkzeugeText(zuLang.length)} fehlen im Profil „${profil.name}“ (${profil.mcpName}); '
          'mit mcp__${profil.mcpName}__ davor wären ihre Namen länger als $mcpWerkzeugnameHoechstens Zeichen.',
        );
      }
    }

    for (final (e, liste) in _alle()) {
      if (_aktiv(e, profil)) dazu(e.anzeigename, liste);
    }
    // Ein Entwicklungs-Plugin ist in jedem Profil eingeschaltet.
    if (_angehaengt case final a?) dazu(a.plugin.name, a.werkzeuge);
    return ergebnis;
  }

  /// Was das Protokoll über zu lange Werkzeugnamen schon gesagt hat
  /// ([werkzeuge]).
  final _zuLangGemeldet = <String>{};

  static String _werkzeugeText(int n) => n == 1 ? '1 Werkzeug' : '$n Werkzeuge';

  /// Für den Dialog „Plugins“: je Profil aus [profile], in dem [e]
  /// eingeschaltet ist und Werkzeuge fehlen, weil ihr Name dort zu lang wäre
  /// ([werkzeuge]), ein Satz; leer, wenn nichts fehlt.
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) {
    final liste = [
      for (final (x, l) in _alle())
        if (x.ordner == e.ordner) ...l,
    ];
    return [
      for (final profil in profile)
        if (_aktiv(e, profil))
          if (liste.where((w) => werkzeugnameZuLang(profil.mcpName, w.name)).length case final n when n > 0)
            'Im Profil „${profil.name}“ fehlen ${_werkzeugeText(n)}: Mit dem technischen Namen des Profils '
                '(${profil.mcpName}) davor wären ihre Namen länger als $mcpWerkzeugnameHoechstens Zeichen, mehr '
                'nimmt Claude Code nicht an. In einem Profil mit kürzerem Namen sind sie da.',
    ];
  }

  bool _aktiv(PluginEintrag e, Profil profil) => _plugins?.stand(e).aktivIn(profil.kennung) ?? false;

  /// The script templates of the plugins that are allowed and switched on in
  /// the profile [profilKennung], plus those of the attached development plugin
  /// (E51). Also without a running program.
  List<ScriptOffer> scriptOffers(String profilKennung) => [
    for (final s in _plugins?.staende ?? const <PluginStand>[])
      if (s.aktivIn(profilKennung))
        for (final t in s.eintrag.beschreibung!.scriptTemplates)
          (plugin: s.eintrag.beschreibung!.kurzname, pluginName: s.eintrag.anzeigename, template: t),
    if (_angehaengt case final a?)
      for (final t in a.plugin.beschreibung.scriptTemplates)
        (plugin: a.plugin.kurzname, pluginName: a.plugin.name, template: t),
  ];

  /// Führt den Aufruf beim Plugin aus. Solange er läuft, gilt sein Token an
  /// der Adresse der App für genau dieses Plugin (app_adresse.dart); danach
  /// und nach einem Abbruch nicht mehr.
  @override
  Future<String> aufrufen(WerkzeugAufruf aufruf) async {
    final angehaengt = _angehaengt;
    if (angehaengt != null && angehaengt.werkzeuge.any((w) => w.name == aufruf.name)) {
      final pl = angehaengt.plugin;
      final grenze = angehaengt.zeitgrenzeFuer(aufruf.name);
      if (angehaengt.istFensterAktion(aufruf.name)) {
        return _mitTokenOhnePluginAntwort(
          pl.kurzname,
          pl.name,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => angehaengt.aufrufen(aufruf, abbruch: abbruch),
        );
      }
      return _mitToken(
        pl.kurzname,
        pl.name,
        aufruf,
        zeitgrenze: grenze,
        f: (abbruch) => angehaengt.aufrufen(aufruf, abbruch: abbruch),
      );
    }
    while (true) {
      final e = _besitzer(aufruf.name);
      if (e == null) throw MoodleFehler('Das Werkzeug „${aufruf.name}“ gehört zu keinem laufenden Plugin.');
      // Gefragt wird bei jedem Aufruf: Ausschalten im Dialog „Plugins“ wirkt
      // sofort, auch in einer Sitzung, die das Werkzeug noch in ihrer Liste
      // hat.
      if (!_aktiv(e, aufruf.profil)) {
        throw MoodleFehler(
          'Das Plugin „${e.anzeigename}“ ist im Profil „${aufruf.profil.name}“ nicht eingeschaltet; '
          'sein Werkzeug steht hier nicht zur Verfügung.',
        );
      }
      // Startet das Plugin gerade neu, wartet der Aufruf darauf und schaut
      // dann noch einmal: Danach läuft es, ist ausgefallen oder hat das
      // Werkzeug nicht mehr.
      final neustart = _neustart[e.ordner];
      if (neustart != null) {
        await neustart.fertig;
        continue;
      }
      final l = _laufend[e.ordner];
      if (l == null) throw MoodleFehler(_ausfallText(e));
      final grenze = l.verbindung.zeitgrenzeFuer(aufruf.name);
      final aktion = l.verbindung.kiAktionen[aufruf.name];
      if (aktion != null && aktion.istFenster) {
        return _mitTokenOhnePluginAntwort(
          e.beschreibung!.kurzname,
          e.anzeigename,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => _fensterFuerKi(l, aufruf, abbruch),
        );
      }
      if (aktion != null) {
        return _mitToken(
          e.beschreibung!.kurzname,
          e.anzeigename,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => _aktionFuerKi(l, aktion, aufruf, abbruch),
        );
      }
      return _mitToken(
        e.beschreibung!.kurzname,
        e.anzeigename,
        aufruf,
        zeitgrenze: grenze,
        f: (abbruch) => _aufrufenBei(l, aufruf, abbruch),
      );
    }
  }

  /// Löst eine benannte Aktion eines laufenden Plugins im Auftrag der Lehrkraft
  /// aus (Klick in „Plugins“, Kontext „Aktion“, E42). Nichts davon geht an die
  /// KI; das Aktions-Token gilt bis zum Ende der Aktion.
  Future<PluginAktionErgebnis> aktionAusfuehren(
    PluginEintrag e,
    String kennung, {
    required Profil profil,
    AufrufKontext? kontext,
  }) async {
    final b = e.beschreibung;
    if (b == null) {
      return const PluginAktionErgebnis(ok: false, text: 'Das Plugin ist nicht geladen.');
    }
    final aktion = b.aktionen.where((a) => a.kennung == kennung).firstOrNull;
    if (aktion == null) {
      return const PluginAktionErgebnis(ok: false, text: 'Das Plugin kennt diese Aktion nicht.');
    }
    final l = _laufend[e.ordner];
    if (l == null) {
      return PluginAktionErgebnis(ok: false, text: 'Das Plugin „${e.anzeigename}“ läuft nicht.');
    }
    if (!_aktiv(e, profil)) {
      return PluginAktionErgebnis(
        ok: false,
        text: 'Das Plugin „${e.anzeigename}“ ist im Profil „${profil.name}“ ausgeschaltet.',
      );
    }
    final aufrufKontext = kontext ?? _kontextFuerProfil(profil.kennung);
    final token = aufrufToken();
    final grenze = Duration(seconds: aktion.wirksameZeitgrenze);
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: grenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = aufrufKontext == null
        ? null
        : _offen?.aktionAnmelden(
            b.kurzname,
            token: token,
            profil: profil,
            kontext: aufrufKontext,
            abbruch: l.abgestuerzt.future,
            uhr: uhr,
          );
    final wirksamerAbbruch = Future.any<void>([
      angemeldet?.endeFuture ?? Completer<void>().future,
      zeitAbbruch.future,
    ]);
    try {
      final antwort = await _aktionBei(
        l,
        aktion.kennung,
        profil: profil,
        token: token,
        abbruch: wirksamerAbbruch,
      );
      uhr.stoppen();
      if (antwort.isError) {
        _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen');
        return PluginAktionErgebnis(
          ok: false,
          text: antwort.text.isEmpty ? 'Die Aktion konnte nicht ausgeführt werden.' : antwort.text,
        );
      }
      _protokoll.eintrag(Art.info, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ ausgeführt');
      return PluginAktionErgebnis(ok: true, text: antwort.text);
    } on MoodleFehler catch (x) {
      if (uhr.abgelaufen) return _aktionZeitgrenzeErgebnis(l, aktion, grenze);
      _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen');
      return PluginAktionErgebnis(ok: false, text: x.meldung);
    } catch (x) {
      if (uhr.abgelaufen) return _aktionZeitgrenzeErgebnis(l, aktion, grenze);
      _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen (${x.runtimeType})');
      return const PluginAktionErgebnis(ok: false, text: 'Die Aktion konnte nicht ausgeführt werden.');
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  PluginAktionErgebnis _aktionZeitgrenzeErgebnis(_Laufend l, PluginAktion aktion, Duration grenze) {
    _protokoll.eintrag(
      Art.fehler,
      'Plugin ${l.name}: Aktion „${aktion.kennung}“ nach Zeitgrenze (${zeitgrenzeFristText(grenze)}) abgebrochen',
    );
    return PluginAktionErgebnis(
      ok: false,
      text: aktionZeitgrenzeAbgelaufenText(l.eintrag.anzeigename, aktion.text, grenze),
    );
  }

  MoodleFehler _zeitgrenzeFehler(
    WerkzeugAufruf aufruf,
    String plugin,
    Duration zeitgrenze,
    AngemeldeterAufruf? angemeldet, {
    bool? warnungGesendet,
  }) {
    (aufruf.kontext?.protokoll ?? _protokoll).eintrag(
      Art.fehler,
      'Plugin „$plugin“, Werkzeug ${aufruf.name}: Zeitgrenze (${zeitgrenzeFristText(zeitgrenze)}) überschritten, Aufruf abgebrochen',
    );
    final text = zeitgrenzeAbgelaufenText(plugin, aufruf.name, zeitgrenze);
    return MoodleFehler(
      _hatKennzeichnung(angemeldet, warnungGesendet: warnungGesendet)
          ? _gekennzeichnet(plugin, angemeldet, text, warnungGesendet: warnungGesendet)
          : text,
    );
  }

  AufrufKontext? _kontextFuerProfil(String profilKennung) {
    final quelle = _profileQuelle;
    if (quelle == null) return null;
    for (final (:profil, :kontext) in quelle()) {
      if (profil.kennung == profilKennung) return kontext;
    }
    return null;
  }

  bool _hatKennzeichnung(AngemeldeterAufruf? angemeldet, {bool? warnungGesendet}) =>
      (angemeldet?.zusatzSchreibvorgaenge ?? 0) > 0 ||
      (angemeldet?.testDialogantworten ?? 0) > 0 ||
      warnungGesendet != null;

  String _gekennzeichnet(
    String plugin,
    AngemeldeterAufruf? angemeldet,
    String text, {
    bool? warnungGesendet,
  }) {
    final n = angemeldet?.zusatzSchreibvorgaenge ?? 0;
    final d = angemeldet?.testDialogantworten ?? 0;
    return [
      if (n > 0)
        zusatzKennzeichnung(
          plugin,
          n,
          automatisch: angemeldet!.zusatzTestSchreibvorgaenge,
          ohneFrage: angemeldet.zusatzOhneFrageSchreibvorgaenge,
        ),
      if (d > 0) testantwortenKennzeichnung(plugin, d),
      if (warnungGesendet != null) datenschutzAutomatischKennzeichnung(plugin, gesendet: warnungGesendet),
      text,
    ].join('\n\n');
  }

  /// Wie [_mitToken], aber für `fenster`: Kein Text des Plugins erreicht die
  /// KI, daher entfällt die Datenschutzprüfung auf die Antwort, und
  /// `/v1/arbeitsordner` ist gesperrt. Feste Kennzeichnungen (Schreibvorgänge
  /// über Zusatzadressen, Testdialogantworten) gelten wie sonst, auch im
  /// Fehlerfall.
  Future<String> _mitTokenOhnePluginAntwort(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf, {
    required Duration zeitgrenze,
    required Future<String> Function(Future<void> abbruch) f,
  }) async {
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: zeitgrenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = _offen?.aufrufAnmelden(kurzname, aufruf, arbeitsordnerErlaubt: false, uhr: uhr);
    final wirksamerAbbruch = Future.any<void>([aufruf.abbruch, zeitAbbruch.future]);
    try {
      final text = await f(wirksamerAbbruch);
      uhr.stoppen();
      return _hatKennzeichnung(angemeldet) ? _gekennzeichnet(plugin, angemeldet, text) : text;
    } on MoodleFehler catch (x) {
      if (uhr.abgelaufen) throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet);
      if (!_hatKennzeichnung(angemeldet)) rethrow;
      throw MoodleFehler(_gekennzeichnet(plugin, angemeldet, x.meldung));
    } catch (_) {
      if (uhr.abgelaufen) throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet);
      rethrow;
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  Future<String> _fensterFuerKi(_Laufend l, WerkzeugAufruf aufruf, Future<void> abbruch) async {
    final plugin = l.eintrag.anzeigename;
    try {
      final antwort = await _aktionBei(
        l,
        'fenster',
        profil: aufruf.profil,
        token: aufruf.token,
        abbruch: abbruch,
      );
      if (antwort.isError) throw MoodleFehler(fensterNichtGeoeffnetText(plugin));
      return fensterGeoeffnetText(plugin);
    } on MoodleFehler {
      rethrow;
    } catch (_) {
      throw MoodleFehler(fensterNichtGeoeffnetText(plugin));
    }
  }

  Future<String> _aktionFuerKi(_Laufend l, PluginAktion aktion, WerkzeugAufruf aufruf, Future<void> abbruch) async {
    final antwort = await _aktionBei(
      l,
      aktion.kennung,
      profil: aufruf.profil,
      token: aufruf.token,
      abbruch: abbruch,
    );
    if (antwort.isError) {
      throw PluginErgebnisFehler(antwort.text.isEmpty ? 'Das Plugin meldet einen Fehler.' : antwort.text);
    }
    return antwort.text.isEmpty ? 'Die Aktion „${aktion.text}“ wurde ausgeführt.' : antwort.text;
  }

  /// Der Aufruf mit seinem Token an der Adresse der App, und was zurückkommt,
  /// durch die Datenschutzprüfung: die Antwort und der Text eines
  /// Werkzeugfehlers des Plugins. Fehler, die moocp selbst meldet, tragen keinen Text des
  /// Plugins und gehen ungeprüft weiter.
  Future<String> _mitToken(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf, {
    required Duration zeitgrenze,
    required Future<String> Function(Future<void> abbruch) f,
  }) async {
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: zeitgrenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = _offen?.aufrufAnmelden(kurzname, aufruf, uhr: uhr);
    final wirksamerAbbruch = Future.any<void>([aufruf.abbruch, zeitAbbruch.future]);
    // Hat das Plugin in diesem Aufruf über eine Zusatzadresse geschrieben,
    // steht das vor allem, was die KI daraus bekommt, auch vor einem Fehler
    // und einer gesperrten Antwort (moodle_schreiben.dart). Der Satz kommt
    // von moocp, nach der Datenschutzprüfung, die nur den Text des Plugins prüft.
    // Ebenso, wenn der Testbetrieb Dialoge des Plugins aus vorbereiteten
    // Antworten beantwortet hat (testantworten.dart).
    // Ebenso, wenn nicht die Lehrkraft die Datenschutzwarnung zu dieser
    // Antwort beantwortet hat ([DatenschutzAusgang.automatisch]).
    bool? warnungGesendet;
    bool kennzeichnen() => _hatKennzeichnung(angemeldet, warnungGesendet: warnungGesendet);
    String gekennzeichnet(String text) =>
        _gekennzeichnet(plugin, angemeldet, text, warnungGesendet: warnungGesendet);

    try {
      final String text;
      try {
        text = await f(wirksamerAbbruch);
        uhr.stoppen();
      } on PluginErgebnisFehler catch (x) {
        uhr.stoppen();
        final bereinigt = ablage?.geheimnisseEntfernen(kurzname, x.meldung) ?? x.meldung;
        await _pruefen(kurzname, plugin, aufruf, bereinigt, gekennzeichnet, (g) => warnungGesendet = g);
        if (bereinigt == x.meldung && !kennzeichnen()) rethrow;
        throw PluginErgebnisFehler(gekennzeichnet(bereinigt));
      } on MoodleFehler catch (x) {
        if (uhr.abgelaufen) {
          throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet, warnungGesendet: warnungGesendet);
        }
        // Ein Ausfall des Plugins während des Aufrufs: Was moocp dazu sagt,
        // trägt keinen Text des Plugins.
        if (!kennzeichnen()) rethrow;
        throw MoodleFehler(gekennzeichnet(x.meldung));
      } catch (_) {
        if (uhr.abgelaufen) {
          throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet, warnungGesendet: warnungGesendet);
        }
        rethrow;
      }
      final bereinigt = ablage?.geheimnisseEntfernen(kurzname, text) ?? text;
      await _pruefen(kurzname, plugin, aufruf, bereinigt, gekennzeichnet, (g) => warnungGesendet = g);
      return gekennzeichnet(bereinigt);
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  /// Prüft [text] auf Namen und Pfade des Plugins. Ohne Treffer geschieht
  /// nichts. Bei einem Treffer wartet der Aufruf auf die Entscheidung der
  /// Lehrkraft (Datenschutzwarnung, eine für alle Treffer der Antwort): Nur
  /// bei „trotzdem an die KI geben“ geht [text] weiter, sonst wirft die
  /// Methode den Fehler mit [gesperrtText] (Datenschutzsperre). Ohne
  /// Entscheidung, nach der Frist, bei Abbruch des Clients und wo niemand
  /// fragen kann (kein [AufrufKontext]) ist es die Sperre. Das Protokoll
  /// nennt Plugin, Werkzeug, Zahl der Treffer und die Entscheidung, nie ein
  /// Wort. [kennzeichnen] setzt den Hinweis auf einen Schreibvorgang über eine
  /// Zusatzadresse davor.
  Future<void> _pruefen(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf,
    String text,
    String Function(String) kennzeichnen,
    void Function(bool gesendet) automatisch,
  ) async {
    // Der Name der angemeldeten Lehrkraft des Profils zählt für jedes Plugin,
    // das in diesem Profil arbeitet (E36); die App kennt ihn, sobald sie eine
    // Seite mit der Anmeldezeile gelesen hat.
    final lehrkraft = aufruf.kontext?.moodle.lehrkraftNamen ?? const <String>[];
    if (lehrkraft.isNotEmpty) pruefung.namenHinzufuegen(kurzname, lehrkraft, herkunft: Herkunft.lehrkraft);
    final funde = await pruefung.pruefenAsync(kurzname, [text]);
    if (funde.isEmpty) return;
    final kontext = aufruf.kontext;
    final protokoll = kontext?.protokoll ?? _protokoll;
    final ausgang = kontext == null
        ? DatenschutzAusgang.sperren
        : await kontext.datenschutzwarnung(
            warnung: Datenschutzwarnung(plugin: plugin, werkzeug: aufruf.name, funde: funde, kurzname: kurzname),
            abbruch: aufruf.abbruch,
            aufrufer: 'Plugin „$plugin“',
          );
    final gesendet = ausgang.gesendet;
    if (ausgang.automatisch) automatisch(gesendet);
    protokoll.eintrag(
      gesendet ? Art.info : Art.gesperrt,
      'Plugin „$plugin“, Werkzeug ${aufruf.name}: Datenschutzwarnung, ${funde.length} Treffer, '
      '${gesendet ? 'trotzdem gesendet' : 'gesperrt'}${ausgang.automatisch ? ' (automatisch, ohne Lehrkraft)' : ''}',
    );
    if (gesendet) return;
    throw MoodleFehler(kennzeichnen(gesperrtText(plugin, aufruf.name)));
  }

  PluginEintrag? _besitzer(String werkzeug) {
    for (final (e, liste) in _alle()) {
      if (liste.any((w) => w.name == werkzeug)) return e;
    }
    return null;
  }

  /// Ein Aufruf bei einem laufenden Plugin. Endet sein Programm dabei, kommt
  /// der Fehler des Ausfalls sofort; der Aufruf wird nicht wiederholt, auch
  /// wenn der Neustart gelingt.
  Future<String> _aufrufenBei(_Laufend l, WerkzeugAufruf aufruf, Future<void> abbruch) async {
    final text = _absturzText(l.eintrag);
    try {
      return await Future.any([
        l.verbindung.aufrufen(aufruf, abbruch: abbruch),
        l.abgestuerzt.future.then<String>((_) => throw MoodleFehler(text)),
      ]);
    } on MoodleFehler {
      rethrow;
    } catch (_) {
      // Endet das Programm, bricht oft zuerst die Verbindung ab, und das Ende
      // des Prozesses kommt einen Augenblick später. Ist es dann zu Ende,
      // war es der Absturz; sonst bleibt es beim Fehler der Verbindung.
      final weg = await l.abgestuerzt.future
          .then((_) => true)
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (weg) throw MoodleFehler(text);
      rethrow;
    }
  }

  Future<AktionAntwort> _aktionBei(
    _Laufend l,
    String kennung, {
    required Profil profil,
    required String token,
    required Future<void> abbruch,
  }) async {
    final text = _absturzText(l.eintrag);
    try {
      return await Future.any([
        l.verbindung.aktionAusloesen(kennung: kennung, profil: profil, token: token, abbruch: abbruch),
        l.abgestuerzt.future.then<AktionAntwort>((_) => throw MoodleFehler(text)),
      ]);
    } on MoodleFehler {
      rethrow;
    } catch (_) {
      final weg = await l.abgestuerzt.future
          .then((_) => true)
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (weg) throw MoodleFehler(text);
      rethrow;
    }
  }

  /// Beendet ein einzelnes laufendes Plugin (etwa vor dem Deinstallieren),
  /// meldet seinen Schlüssel an der Adresse der App ab und verwirft seinen
  /// Fehler- oder Ausfallzustand.
  Future<void> pluginBeenden(PluginEintrag e) async {
    final l = _laufend.remove(e.ordner);
    _aktiveProfileJePlugin.remove(e.ordner);
    _fehler.remove(e.ordner);
    _ausgefallen.remove(e.ordner);
    _seitNeustart.remove(e.ordner);
    if (_aktionsMeldungen.remove(e.ordner) != null) _aktionenAenderung.melden();
    _werkzeugeMelden();
    if (l == null) return;
    if (e.beschreibung case final b?) _offen?.pluginAbmelden(b.kurzname, l.schluessel);
    await l.verbindung.endeMelden();
    await l.verbindung.schliessen();
    await _prozessBeenden(l.prozess, l.beendet, frist: beendenFrist);
    _protokoll.eintrag(Art.info, 'Plugin ${l.name} beendet');
  }

  /// Beendet alle laufenden Plugins: `notifications/moocp/ende` senden,
  /// Verbindung schließen, Standardeingabe schließen, höchstens [beendenFrist]
  /// (Vorgabe 3 Sekunden) warten, dann hart beenden (plattform.dart, unter
  /// Windows samt den Prozessen, die das Plugin selbst gestartet hat). Alle
  /// zugleich, damit das Beenden der App nicht je Plugin wartet; ebenso ein
  /// Plugin, das gerade startet oder neu startet. Das ist kein Absturz: kein
  /// Neustart, kein Ausfall.
  Future<void> beenden() async {
    _beendet = true;
    _installationsTimer?.cancel();
    // Nur ein laufender Austausch wird abgewartet, damit er vollständig endet.
    if (_installiertGerade.isNotEmpty) await _installationsKette;
    _plugins?.aenderungsHoererEntfernen(sitzungenAbgleichen);
    final alle = _laufend.values.toList();
    _laufend.clear();
    _aktiveProfileJePlugin.clear();
    _aktionsMeldungen.clear();
    zustaende.allePluginMeldungenEntfernen();
    await Future.wait([
      ?_angehaengt?.beenden(),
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
    final adresse = _adresse;
    if (adresse != null) {
      try {
        await (await adresse).beenden();
      } catch (_) {
        // Ließ sie sich nicht öffnen, ist nichts zu schließen.
      }
    }
    // Erst wenn kein Plugin mehr läuft: Dann hält keines eine Datei offen.
    // Was dennoch stehen bleibt, leert der nächste Start. Ohne Pfad im
    // Protokoll.
    final d = downloads;
    if (d != null) {
      int geblieben;
      try {
        geblieben = d.leeren();
      } on PrivaterOrdnerFehler {
        // Nicht mehr privat (Linux): nicht leeren, was nicht der App gehört.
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

class _WerkzeugAenderung extends ChangeNotifier {
  void melden() => notifyListeners();
}
