// moocp -- lokale App, über die ein KI-Werkzeug (Claude Code, Codex (ChatGPT-App oder CLI),
// LM Studio) mit Moodle-Kursen arbeitet: ohne
// Längengrenze, mit Sperr- und Positivliste im Code und einem Protokoll, das
// die Lehrkraft sieht.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import 'anmeldeart_bereich.dart';
import 'anmeldedaten.dart';
import 'profil_sitzungen.dart';
import 'arbeitsordner.dart';
import 'einrichtung.dart';
import 'einrichtung_dialog.dart';
import 'einstellungen.dart';
import 'einstellungen_dialog.dart';
import 'marketplace/marketplace.dart';
import 'plugin_verwaltung.dart';
import 'einstellungen_ort.dart';
import 'codewarnung_dialog.dart';
import 'datenschutz_dialog.dart';
import 'einzelstart.dart';
import 'freigabe.dart';
import 'installer/installer_start.dart';
import 'profile_dialog.dart';
import 'log.dart';
import 'mcp/bruecke.dart' show profilAusArgumenten;
import 'mcp/kanal.dart';
import 'mcp/mcp_dienst.dart';
import 'moodle/instanzadresse.dart';
import 'moodle/instanzen.dart';
import 'moodle/lernsituation_pruefung.dart' show schucuVorlagenDateien, schucuVorlagenOrdner;
import 'moodle/moodle_zugang.dart';
import 'moodle/zeilenvergleich.dart';
import 'nur_maus.dart';
import 'mcp/werkzeugquelle.dart';
import 'plattform/kindprozess.dart';
import 'plattform/neustart.dart';
import 'plattform/plattform.dart' show benutzerordner;
import 'plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import 'plattform/window_placement_keeper.dart';
import 'plattform/zwischenablage.dart';
import 'plugin/dialoge.dart';
import 'plugin/downloads.dart';
import 'plugin/entwicklung.dart';
import 'plugin/ablage.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugin_update.dart';
import 'plugin/skills.dart';
import 'plugin/plugins.dart';
import 'plugin/werkzeugliste.dart';
import 'print_preparation/checker.dart';
import 'print_preparation_notice.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'ueber.dart';
import 'update/selbst_update.dart';
import 'update/update.dart';
import 'testbetrieb_rahmen.dart';
import 'testschalter.dart';
import 'start_fehler.dart';
import 'update/update_dialoge.dart';

export 'profil_sitzungen.dart'
    show Instanz, AnmeldeAuftrag, ProfilSitzungen, AnmeldedatenSpeicher, SitzungsRueckfragen;
export 'nur_maus.dart' show Sperrzeit;

part 'plugin_dialoge.dart';

/// Das Fenster der App. Null, wo es keines gibt oder der Zugriff scheitert;
/// die Aufrufer lassen das Fenster dann, wie es ist.
///
/// Die App hat genau ein Fenster; es wird einmal ermittelt und behalten, beim
/// Aufbau der Oberfläche, solange die App vorn ist. Jedes Mal neu zu fragen
/// geht nicht: `WindowManager.getCurrent()` liefert das gerade aktive Fenster,
/// also nichts, sobald die App im Hintergrund liegt -- genau dann, wenn ein
/// Dialog sie nach vorn holen soll. `getAll()` taugt auch nicht: Es zählt die
/// sichtbaren Fenster aller Programme auf, nicht nur die eigenen.
Window? _appFenster() {
  final bekannt = _fenster;
  if (bekannt != null) return bekannt;
  try {
    return _fenster = WindowManager.instance.getCurrent();
  } catch (_) {
    return null;
  }
}

Window? _fenster;

Future<void> main(List<String> argumente) async {
  // Keine Ausgabe auf die Konsole, von niemandem: debugPrint schweigt -- auch
  // in Paketen, deren Fehlertexte Inhalte enthalten können (etwa der sichere
  // Speicher beim Entschlüsseln). Fehler gehen nur mit ihrem TYP ins
  // Protokoll, nie mit ihrem Text. So gerät das Passwort in keine Ausgabe.
  debugPrint = (String? message, {int? wrapWidth}) {};
  // Der Installer unter Linux (E24) läuft aus dem entpackten Paket, ohne
  // Einzelstart-Sperre, Einstellungen und MCP-Server.
  if (Platform.isLinux && installerVerlangt(argumente)) exit(await linuxInstallerAusfuehren(argumente));
  if (argumente.contains(claudeEntfernenSchalter)) {
    exit(await _claudeEntfernen());
  }
  if (argumente.contains(werkzeuglisteSchalter)) exit(await _werkzeugliste(argumente.contains('--profil') ? (profilAusArgumenten(argumente) ?? '') : null));
  if (argumente.contains(versionSchalter)) exit(await _version());
  // Läuft gerade die Installation eines Updates (Linux, .run), endet diese App
  // sofort und ohne Spuren; das Hilfsskript startet moocp danach selbst.
  if (Platform.isLinux && SelfUpdate.helperRunning()) exit(0);
  lizenzAnmelden();
  // Die fertige Windows-App hat keine Konsole; print ginge dort ins Leere und
  // Windows meldet „Das Handle ist ungültig". Ausgabe also nur mit Konsole
  // (flutter run). Das Protokoll der App gibt es in beiden Fällen.
  if (!kReleaseMode) loggingEinrichten(stufe: Level.ALL);
  mcpLogsUmleiten();
  WidgetsFlutterBinding.ensureInitialized();
  // Vor allem, was Einstellungen und Arbeitsordner anfasst: Eine zweite App
  // holt hier nur die laufende nach vorn (einzelstart.dart). Unter Windows
  // hat windows/runner/main.cpp das schon geprüft und gibt immer eine Sperre
  // zurück.
  final einzel = await Einzelstart.sichern(einstellungenOrdner);
  if (einzel == null) exit(0);
  // Erst nach dem Einzelstart: Läuft die App schon, holt ein zweiter Start
  // mit `--plugin-entwicklung` nur das Fenster nach vorn, und der Parameter
  // wirkt nicht (plugin/entwicklung.dart).
  final entwicklungsOrdner = entwicklungsOrdnerAus(argumente);
  final einstellungen = await Einstellungen.laden();
  final protokoll = Protokoll(
    datei: File(p.join(einstellungenOrdner, 'protokoll.log')),
  );
  // Rechte der Einstellungsdatei, die sich nicht setzen ließen, gehören ins
  // Protokoll (auch die vom Laden, das vor dem Protokoll geschah).
  Einstellungen.rechteMelder = (m) => protokoll.eintrag(Art.fehler, m);
  FlutterError.onError = (d) => protokoll.eintrag(
    Art.fehler,
    'Fehler in der Oberfläche: ${fehlerBeschreibung(d.exception, d.stack)}',
  );
  WidgetsBinding.instance.platformDispatcher.onError = (e, st) {
    protokoll.eintrag(
      Art.fehler,
      'Unerwarteter Fehler: ${fehlerBeschreibung(e, st)}',
    );
    return true;
  };
  protokoll.eintrag(Art.info, 'App gestartet');
  // Kein privater Ordner (Linux): Fehlermeldung statt Absturz ohne Fenster,
  // und nichts wird geschrieben oder geleert (plattform/privater_ordner.dart).
  final Arbeitsordner arbeitsordner;
  final int geblieben;
  final PluginDownloads downloads;
  final int downloadsGeblieben;
  try {
    (arbeitsordner, geblieben) = Arbeitsordner.einrichten();
    (downloads, downloadsGeblieben) = PluginDownloads.einrichten();
  } on PrivaterOrdnerFehler catch (e) {
    protokoll.eintrag(Art.fehler, 'Privater Ordner nicht benutzbar: Meldung im Fenster');
    runApp(StartFehlerApp(e.meldung));
    return;
  }
  protokoll.eintrag(
    Art.info,
    geblieben == 0
        ? 'Arbeitsordner geleert: ${arbeitsordner.pfad}'
        : 'Arbeitsordner: ${arbeitsordner.pfad} -- $geblieben Einträge in Benutzung, nicht gelöscht',
  );
  // Im AppImage steht der Ort der Datei neben der Kopie der Brücke; er stimmt
  // nur, solange das AppImage dort liegt.
  final hinweisFehler = appImageHinweisAktualisieren();
  if (hinweisFehler != null) protokoll.eintrag(Art.fehler, hinweisFehler);
  // Die Brücke erreicht die App über den Kanal des Kontos und liest die
  // Werkzeugliste aus einer Datei darin, solange die App nicht läuft
  // (mcp/kanal.dart); unter Windows fragt sie die exe.
  unawaited(werkzeuglisteAblegen(protokoll, einstellungen.profile.isEmpty ? [Profil.migriert('')] : einstellungen.profile));
  // Je Instanzprofil ein Zugang, eine Freigabe und ein MCP-Server mit eigenem
  // Endpunkt und Servernamen (E31). Das erste Profil ist das Hauptprofil, dessen
  // Anmeldung die Oberfläche zeigt.
  final profile = einstellungen.profile.isEmpty
      ? [Profil.migriert('')]
      : einstellungen.profile;
  // Mit einem Profil steht kein Profilname vor den Zeilen des Protokolls
  // (Protokoll.profilnamenZeigen); die Oberfläche stellt es um, wenn eines
  // dazukommt oder wegfällt.
  protokoll.profilnamenZeigen = profile.length > 1;
  final register = MoodleInstanzen(protokoll);
  // Die Plugins laufen einmal je App; ihre Werkzeuge bietet jeder MCP-Server
  // an, in dessen Profil sie eingeschaltet sind. Gestartet werden sie erst
  // nach der Zustimmung (_HauptseiteState._pluginsStarten).
  // Der Ordner für Downloads der Plugins über Zusatzadressen, außerhalb des
  // Arbeitsordners (plugin/downloads.dart): beim Start geleert wie dieser,
  // beim Beenden von LaufendePlugins.beenden. Sein Pfad gehört in kein
  // Protokoll.
  protokoll.eintrag(
    Art.info,
    downloadsGeblieben == 0
        ? 'Ordner für Downloads von Plugins geleert'
        : 'Ordner für Downloads von Plugins: $downloadsGeblieben Einträge in Benutzung, nicht gelöscht',
  );
  final laufendePlugins = LaufendePlugins(
    protokoll,
    dialoge: PluginDialoge(),
    downloads: downloads,
    ablage: PluginAblage.standard(),
  );
  final appVersion = await appVersionFuerMcp();
  final instanzen = [
    for (final pr in profile)
      _instanzFuer(
        pr,
        einstellungen,
        register,
        protokoll,
        arbeitsordner,
        laufendePlugins,
        mehrere: profile.length > 1,
        version: appVersion,
      ),
  ];
  Instanz instanzErstellen(Profil pr) => _instanzFuer(
    pr,
    einstellungen,
    register,
    protokoll,
    arbeitsordner,
    laufendePlugins,
    mehrere: true,
    version: appVersion,
  );
  // Reste früherer Updates im Temp-Verzeichnis; der Installer, der die App
  // gerade neu gestartet hat, läuft noch und bleibt bis zum nächsten Start.
  // Eine zweite Instanz (MOOCP_INSTANZ) räumt nicht: Der Temp-Bereich ist mit
  // der normalen App geteilt, die dort gerade ein Update bereitliegen haben kann.
  if (!zweiteInstanz) resteWegraeumen();
  // Mac und Linux: aus welchem Paket die App stammt, und unter Linux, wie sie
  // sich damit selbst ersetzt (E24). Eine zweite Instanz tut beides nicht.
  final paket = zweiteInstanz ? null : updatePaket(argumente, Platform.environment);
  final selfUpdate = SelfUpdate.forPackage(paket)?..cleanUp();
  // Gestartet wird der MCP-Server erst, wenn die App eingerichtet und
  // angemeldet ist (_HauptseiteState._mcpStarten).
  final haupt = instanzen.first;
  runApp(
    MoocpApp(
      einstellungen,
      protokoll,
      haupt.moodle,
      haupt.dienst,
      haupt.freigaben,
      arbeitsordner,
      printPreparation: haupt.printPreparation,
      weitere: instanzen.sublist(1),
      instanzErstellen: instanzErstellen,
      // Eine zweite Instanz (MOOCP_INSTANZ) aktualisiert die App nicht.
      updatefaehig: !zweiteInstanz && updateMoeglich(argumente, Platform.environment),
      updatePaket: paket,
      selfUpdate: selfUpdate,
      pluginUpdatefaehig: pluginUpdateMoeglich(argumente),
      marketplaceTaeglich: !argumente.contains(keinUpdateSchalter),
      pluginsLaden: () =>
          Plugins.laden(einstellungen, protokoll, Directory(pluginsOrdner)),
      laufendePlugins: laufendePlugins,
      entwicklungVorbereiten: entwicklungsOrdner == null
          ? null
          : () => entwicklungVorbereiten(
              entwicklungsOrdner,
              Platform.environment,
            ),
      fokus: einzel.fokus,
    ),
  );
}

/// Die Werkzeugquellen jedes MCP-Servers neben den eingebauten Werkzeugen:
/// die Plugins. `moocp.exe --werkzeugliste` (_werkzeugliste) baut seinen
/// Server selbst und nimmt die Werkzeuge der Plugins aus dem, was die App von
/// ihnen gemerkt hat (plugin/werkzeugliste.dart): Dort läuft kein Plugin.
List<WerkzeugQuelle> _werkzeugquellen(LaufendePlugins plugins) => [plugins];

/// Ein Instanzprofil mit allem, was daran hängt: Zugang, Freigaben und
/// MCP-Server. Mit mehreren Profilen bekommt jedes seinen Unterordner im
/// Arbeitsordner (nach der Kennung), damit Dateien nicht zusammenfallen; bei
/// einem Profil bleibt der Ordner wie bisher.
Instanz _instanzFuer(
  Profil pr,
  Einstellungen einstellungen,
  MoodleInstanzen register,
  Protokoll protokoll,
  Arbeitsordner arbeitsordner,
  LaufendePlugins plugins, {
  required bool mehrere,
  required String version,
}) {
  final ansicht = protokoll.fuer(pr.name);
  final zugang = register.zugang(pr);
  final ordner = mehrere
      ? (Directory(
          p.join(arbeitsordner.pfad, pr.kennung),
        )..createSync(recursive: true)).path
      : arbeitsordner.pfad;
  final freigaben = Freigaben(ansicht, stufe: pr.bestaetigungen);
  final printPreparation = PrintPreparationChecker(zugang);
  return Instanz(
    zugang,
    freigaben,
    McpDienst(
      einstellungen,
      zugang,
      ansicht,
      freigaben,
      ordner,
      profil: pr,
      werkzeugquellen: _werkzeugquellen(plugins),
      werkzeugAenderung: plugins.werkzeugAenderung,
      scriptOffers: plugins.scriptOffers,
      version: version,
      schucuVorlagen: _schucuVorlagen,
      fragetypNotizGeliefert: _fragetypNotizGeliefert,
      printPreparationState: () => printPreparation.state.value,
    ),
    printPreparation: printPreparation,
  );
}

/// Die mit dem Skill moodle-fragen gelieferte Fragetyp-Notiz (pubspec.yaml,
/// E38); null, wenn es zu dem Typ keine gibt.
Future<String?> _fragetypNotizGeliefert(String typ) async {
  try {
    return await rootBundle.loadString('skills/moodle-fragen/fragetypen/$typ.md', cache: false);
  } on FlutterError {
    return null;
  }
}

/// Die CD-Vorlagen der SchuCu-Tabelle für lernsituation_pruefen: Assets aus
/// dem Skill lernsituation (pubspec.yaml), geladen über den rootBundle, der zu
/// Flutter gehört -- die Prüfung selbst bleibt ohne Flutter.
Future<Map<String, String>> _schucuVorlagen() async => {
  for (final MapEntry(key: art, value: datei) in schucuVorlagenDateien.entries)
    art: await rootBundle.loadString('$schucuVorlagenOrdner/$datei', cache: false),
};

/// Aufruf durch die Deinstallation (installer/moocp.nsi): die
/// Einrichtung in den KI-Werkzeugen entfernen und mit dem Code aus [Entfernt]
/// enden. Ohne Fenster: Es erscheint erst mit dem ersten Bild
/// (windows/runner/flutter_window.cpp), und ohne runApp gibt es keins. Kein
/// MCP-Server, kein Protokoll -- die Deinstallation löscht dessen Ordner
/// ohnehin.
Future<int> _claudeEntfernen() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    final gespeichert = await _gespeicherteEinstellungen();
    return (await einrichtungEntfernen(
      umgebung: EinrichtungsUmgebung(),
      // Die Skills der App und die der Plugins, die die App installiert hat
      // (je Werkzeug); die Plugins selbst liest sie dafür nicht.
      skills: [for (final s in await _skillPakete()) s.name],
      pluginOrdner: gespeichert?.pluginSkillOrdner ?? const {},
      mcpNamen: _gespeicherteMcpNamen(gespeichert),
      // Ordner gleichen Namens, die nicht von moocp stammen, bleiben.
      auslassen: gespeichert?.fremdeSkillOrdner ?? const {},
    )).code;
  } catch (_) {
    return 3; // unbekannt, was geblieben ist: beides melden
  }
}

/// Alle Skill-Pakete, die die Einrichtung kennt, für die Einrichtung beim
/// Start wie für das Entfernen bei der Deinstallation ([skillPaketeFinden]).
/// Die der App liegen als Assets im Bundle; das AssetManifest und der
/// rootBundle gehören zu Flutter, deshalb steht ihr Zugriff hier und nicht in
/// einrichtung.dart.
Future<List<SkillPaket>> _skillPakete() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  return skillPaketeFinden(
    appAssets: manifest.listAssets(),
    laden: (a) async => (await rootBundle.load(a)).buffer.asUint8List(),
  );
}

/// Die gespeicherten Einstellungen für die Deinstallation. Liest die Datei nur
/// und schreibt sie nicht (anders als [Einstellungen.laden]): Die
/// Deinstallation legt nichts neu an. null, wenn die Datei fehlt oder kaputt
/// ist.
Future<Einstellungen?> _gespeicherteEinstellungen() async {
  try {
    final j = jsonDecode(
      await einstellungenDatei.readAsString(),
    ) as Map<String, dynamic>;
    return Einstellungen.aus(
      j,
      Einstellungen(moodleAdresse: ''),
    );
  } catch (_) {
    return null;
  }
}

/// Die MCP-Namen aller gespeicherten Profile, immer mit `moodle`. Ohne
/// lesbare Einstellungen bleibt es beim Namen `moodle`.
List<String> _gespeicherteMcpNamen(Einstellungen? gespeichert) =>
    {mcpName, ...?gespeichert?.profile.map((pr) => pr.mcpName)}.toList();

/// `moocp.exe --werkzeugliste`, für die Brücke (mcp/bruecke.dart), wenn die
/// App nicht angemeldet ist oder nicht läuft: die Werkzeugliste als eine
/// Zeile JSON nach stdout, dann enden. Ohne Fenster (wie _claudeEntfernen),
/// und ohne Einstellungen, Protokoll oder Arbeitsordner zu schreiben -- die
/// Beschreibungen der eingebauten Werkzeuge hängen an keinem davon, und neben
/// einer laufenden App verschränkten sich sonst die Zeilen im Protokoll. Die
/// Einstellungsdatei wird nur gelesen: Aus ihr stammen die gemerkten
/// Werkzeuge der Plugins (plugin/werkzeugliste.dart), ohne dass ein Plugin
/// läuft. Eine Ausnahme von E11 wie die Brücke selbst: Auf stdout stehen nur
/// Namen, Beschreibungen und Parameter der Werkzeuge. Meldungen von mcp_dart
/// gehen an den Logger, und dem hört hier niemand zu.
Future<int> _werkzeugliste(String? profilName) async {
  try {
    mcpLogsUmleiten();
    stdout.writeln(
      jsonEncode(
        await werkzeuglisteFuerBruecke(
          einstellungen: () => einstellungenDatei,
          plugins: () => Directory(pluginsOrdner),
          profilName: profilName,
          version: await appVersionFuerMcp(),
        ),
      ),
    );
    await stdout.flush();
    return 0;
  } catch (_) {
    return 1;
  }
}

/// Wohin die App die Werkzeugliste für die Brücke ablegt und woraus sie sie
/// bildet; die Tests setzen eigene Orte ein, damit keiner die Einstellungen
/// oder den Kanal des Kontos berührt.
class WerkzeuglisteOrt {
  const WerkzeuglisteOrt({this.kanal, this.einstellungen, this.plugins});

  /// Ohne Angabe der Kanal dieses Systems.
  final KanalOrt? kanal;
  final File Function()? einstellungen;
  final Directory Function()? plugins;
}

/// Legt die Werkzeugliste für die Brücke jedes Profils ab (nur Linux und Mac,
/// siehe KanalOrt.listeLesen): je Profil dasselbe, was `--werkzeugliste
/// --profil Name` ausgibt. Sie wird aus der gespeicherten Einstellungsdatei
/// gebildet, gilt also erst, nachdem gespeichert ist. Neu abgelegt wird sie
/// bei jeder Änderung, die in die Liste eingeht: Start, Start der Plugins,
/// neues Profil, Plugin ein- oder ausgeschaltet oder angenommen. Ein Fehler
/// dabei ändert nichts am Start; die Brücke sagt dann, dass sie keine Liste
/// hat.
Future<void> werkzeuglisteAblegen(
  Protokoll protokoll,
  Iterable<Profil> profile, {
  WerkzeuglisteOrt ort = const WerkzeuglisteOrt(),
}) async {
  if (Platform.isWindows) return;
  for (final profil in profile) {
    try {
      final liste = await werkzeuglisteFuerBruecke(
        einstellungen: ort.einstellungen ?? () => einstellungenDatei,
        plugins: ort.plugins ?? () => Directory(pluginsOrdner),
        profilName: profil.mcpName,
        version: await appVersionFuerMcp(),
      );
      await (ort.kanal ?? standardKanalOrt).listeAblegen(profil.mcpName, jsonEncode(liste));
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Werkzeugliste für die Brücke nicht abgelegt (${e.runtimeType})');
    }
  }
}

/// Löscht die Liste eines gelöschten Profils (siehe [werkzeuglisteAblegen]).
Future<void> werkzeuglisteEntfernen(
  Protokoll protokoll,
  Profil profil, {
  WerkzeuglisteOrt ort = const WerkzeuglisteOrt(),
}) async {
  if (Platform.isWindows) return;
  try {
    await (ort.kanal ?? standardKanalOrt).listeEntfernen(profil.mcpName);
  } catch (e) {
    protokoll.eintrag(Art.fehler, 'Werkzeugliste für die Brücke nicht gelöscht (${e.runtimeType})');
  }
}

/// Die Version der App für den MCP-Server (`serverInfo`, mcp_dienst.dart):
/// wie in `pubspec.yaml`, ohne die Umformung für den Dialog „Über". Lässt sie
/// sich nicht lesen, bleibt der Server bei „unbekannt" -- sie ist eine
/// Angabe für den Client, kein Grund, den Start anzuhalten.
Future<String> appVersionFuerMcp() async {
  try {
    // Idempotent; die Werkzeugliste für die Brücke läuft vor der Hauptanwendung.
    WidgetsFlutterBinding.ensureInitialized();
    final v = (await PackageInfo.fromPlatform()).version;
    return v.isEmpty ? 'unbekannt' : v;
  } catch (_) {
    return 'unbekannt';
  }
}

/// `moocp.exe --version`: die Version wie im Dialog „Über" nach stdout, dann
/// enden. moocp.exe ist ein Windows-Programm ohne Konsole; lesbar ist die
/// Antwort über ein Rohr, etwa `moocp.exe --version | more`.
Future<int> _version() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    stdout.writeln(versionText(await PackageInfo.fromPlatform()));
    await stdout.flush();
    return 0;
  } catch (_) {
    return 1;
  }
}

class MoocpApp extends StatelessWidget {
  const MoocpApp(
    this.einstellungen,
    this.protokoll,
    this.moodle,
    this.dienst,
    this.freigaben,
    this.arbeitsordner, {
    this.printPreparation,
    this.weitere = const [],
    this.instanzErstellen,
    this.einrichtungsstand,
    this.updatefaehig = false,
    this.updatePaket,
    this.selfUpdate,
    this.pluginUpdatefaehig = false,
    this.marketplaceTaeglich = false,
    this.pluginsLaden,
    this.laufendePlugins,
    this.entwicklungVorbereiten,
    this.fokus,
    this.werkzeuglisteOrt = const WerkzeuglisteOrt(),
    this.profilWerkzeuge,
    super.key,
  });
  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final MoodleZugang moodle;
  final McpDienst dienst;
  final Freigaben freigaben;
  final Arbeitsordner arbeitsordner;
  final PrintPreparationChecker? printPreparation;

  /// Ob nach Updates von Plugins gesucht werden darf
  /// (plugin/plugin_update.dart, pluginUpdateMoeglich): unabhängig davon, ob
  /// sich moocp selbst ersetzen kann.
  final bool pluginUpdatefaehig;

  /// Ob bei installierten Plugins die Liste des Marketplace beim Start geholt
  /// wird (E46): ohne `--kein-update`.
  final bool marketplaceTaeglich;

  /// Mit `--plugin-entwicklung` gesetzt: liest Beschreibungsdatei und
  /// Schlüssel des Entwicklungs-Plugins (plugin/entwicklung.dart) und wirft
  /// `PluginFehler`, wenn das nicht geht. Sonst null.
  final EntwicklungsPlugin Function()? entwicklungVorbereiten;

  /// Die laufenden Plugins, eine Werkzeugquelle aller MCP-Server; null, wenn
  /// die App keine startet (Tests).
  final LaufendePlugins? laufendePlugins;

  /// Die weiteren Profile neben dem Hauptprofil (moodle, dienst, freigaben).
  final List<Instanz> weitere;
  final Instanz Function(Profil profil)? instanzErstellen;

  /// Sucht die Plugins beim Start (plugin/plugins.dart); null, wenn die App
  /// keine sucht. Die App setzt es in `main`, Tests nicht: So liest ein Test
  /// nie im Einstellungsordner der App.
  final Future<Plugins> Function()? pluginsLaden;

  /// Ob diese App sich selbst aktualisieren kann (update.dart,
  /// updateMoeglich, nur Windows).
  final bool updatefaehig;

  /// Mac und Linux: das Paket, aus dem die installierte App stammt
  /// (update.dart, updatePaket); die Prüfung sagt dann nur Bescheid. Ohne
  /// [updatefaehig] und ohne Paket wird nicht geprüft und nicht gefragt.
  final UpdatePaket? updatePaket;

  /// Linux: wie sich die App selbst ersetzt (update/selbst_update.dart).
  final SelfUpdate? selfUpdate;

  /// Ersatz für die Prüfung der Einrichtung, nur für die README-Bilder
  /// (tool/bilder_test.dart): Die echte Prüfung sähe auf dem Rechner nach,
  /// und ihr Dialog zeigte den echten Pfad zur claude.exe im Bild.
  final Future<Einrichtungsstand> Function(List<Einrichtungsprofil> profile)? einrichtungsstand;

  /// Wenn eine zweite Anmeldung das Fenster verlangt (einzelstart.dart).
  final Stream<void>? fokus;

  /// Wohin die Werkzeugliste für die Brücke kommt; Tests setzen eigene Orte.
  final WerkzeuglisteOrt werkzeuglisteOrt;

  /// Die KI-Werkzeuge, aus denen ein gelöschtes Profil ausgetragen wird; null:
  /// alle des Systems. Tests geben eine leere Liste.
  final List<KiWerkzeug>? profilWerkzeuge;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: testbetriebAktiv
          ? '$appName – DEBUG TESTBETRIEB'
          : zweiteInstanz
          ? '$appName – TESTINSTANZ'
          : appName,
      debugShowCheckedModeBanner: false,
      // Über allen Seiten und Dialogen: im Testbetrieb der rote Hinweis.
      builder: (context, kind) => TestbetriebRahmen(kind: kind ?? const SizedBox.shrink()),
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF0851A0),
        useMaterial3: true,
        // Scrollbalken immer sichtbar, sobald Inhalt überläuft (auch unter macOS).
        scrollbarTheme: const ScrollbarThemeData(
          thumbVisibility: WidgetStatePropertyAll(true),
        ),
      ),
      // Deutsch auch in den eingebauten Texten: Lizenzseite, Kontextmenü.
      locale: const Locale('de'),
      supportedLocales: const [Locale('de')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Hauptseite(
        einstellungen,
        protokoll,
        moodle,
        dienst,
        freigaben,
        arbeitsordner,
        printPreparation: printPreparation,
        weitere: weitere,
        instanzErstellen: instanzErstellen,
        einrichtungsstand: einrichtungsstand,
        updatefaehig: updatefaehig,
        updatePaket: updatePaket,
        selfUpdate: selfUpdate,
        pluginUpdatefaehig: pluginUpdatefaehig,
        marketplaceTaeglich: marketplaceTaeglich,
        pluginsLaden: pluginsLaden,
        laufendePlugins: laufendePlugins,
        entwicklungVorbereiten: entwicklungVorbereiten,
        fokus: fokus,
        werkzeuglisteOrt: werkzeuglisteOrt,
        profilWerkzeuge: profilWerkzeuge,
      ),
    );
  }
}

class Hauptseite extends StatefulWidget {
  const Hauptseite(
    this.einstellungen,
    this.protokoll,
    this.moodle,
    this.dienst,
    this.freigaben,
    this.arbeitsordner, {
    this.printPreparation,
    this.weitere = const [],
    this.instanzErstellen,
    this.einrichtungsstand,
    this.updatefaehig = false,
    this.updatePaket,
    this.selfUpdate,
    this.pluginUpdatefaehig = false,
    this.marketplaceTaeglich = false,
    this.pluginsLaden,
    this.laufendePlugins,
    this.entwicklungVorbereiten,
    this.fokus,
    this.werkzeuglisteOrt = const WerkzeuglisteOrt(),
    this.profilWerkzeuge,
    super.key,
  });
  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final MoodleZugang moodle;
  final McpDienst dienst;
  final Freigaben freigaben;
  final Arbeitsordner arbeitsordner;
  final PrintPreparationChecker? printPreparation;
  final bool pluginUpdatefaehig;

  /// Ob bei installierten Plugins die Liste des Marketplace beim Start geholt
  /// wird (E46): ohne `--kein-update`.
  final bool marketplaceTaeglich;
  final LaufendePlugins? laufendePlugins;
  final EntwicklungsPlugin Function()? entwicklungVorbereiten;
  final List<Instanz> weitere;
  final Instanz Function(Profil profil)? instanzErstellen;
  final Future<Einrichtungsstand> Function(List<Einrichtungsprofil> profile)? einrichtungsstand;
  final bool updatefaehig;
  final UpdatePaket? updatePaket;
  final SelfUpdate? selfUpdate;
  final Future<Plugins> Function()? pluginsLaden;
  final Stream<void>? fokus;

  /// Wohin die Werkzeugliste für die Brücke kommt; Tests setzen eigene Orte.
  final WerkzeuglisteOrt werkzeuglisteOrt;

  /// Die KI-Werkzeuge, aus denen ein gelöschtes Profil ausgetragen wird; null:
  /// alle des Systems. Tests geben eine leere Liste.
  final List<KiWerkzeug>? profilWerkzeuge;

  @override
  State<Hauptseite> createState() => _HauptseiteState();
}

class _HauptseiteState extends State<Hauptseite> with WidgetsBindingObserver {
  late final ProfilSitzungen _sitzungen = ProfilSitzungen(
    einstellungen: widget.einstellungen,
    protokoll: widget.protokoll,
    instanzen: [
      Instanz(widget.moodle, widget.freigaben, widget.dienst, printPreparation: widget.printPreparation),
      ...widget.weitere,
    ],
    laufendePlugins: widget.laufendePlugins,
    rueckfragen: SitzungsRueckfragen(
      profilLoeschenBestaetigen: _profilLoeschenBestaetigen,
      einrichtungPruefen: _einrichtungPruefen,
      werkzeugEintraegeEntfernen: _werkzeugEintraegeEntfernen,
      instanzErstellen: widget.instanzErstellen,
      aufListeAblegen: _listeAblegen,
      aufListeEntfernen: (profil) => _listeKette = _listeKette.then(
        (_) => werkzeuglisteEntfernen(widget.protokoll, profil, ort: widget.werkzeuglisteOrt),
      ),
      aufPrintHinweis: (instanz) => unawaited(_offerPrintNotice(instanz)),
      startDialogOffen: () => mounted && ModalRoute.of(context)?.isCurrent == false,
    ),
  );

  List<Instanz> get _instanzen => _sitzungen.instanzen;
  int get _profilIndex => _sitzungen.profilIndex;
  Instanz get _aktiv => _sitzungen.aktiv;
  Profil _profilFuer(Instanz instanz) => _sitzungen.profilFuer(instanz);
  Profil get _profil => _sitzungen.profil;
  bool get _mehrere => _sitzungen.mehrere;
  String? get _profilnameAnzeige => _sitzungen.profilnameAnzeige;
  List<Profil> get _alleProfile => _sitzungen.alleProfile;

  MoodleZugang get _moodle => _aktiv.moodle;
  Freigaben get _freigaben => _aktiv.freigaben;
  McpDienst get _dienst => _aktiv.dienst;

  late final TextEditingController _adresse = TextEditingController(
    text: _sitzungen.adresse,
  );
  final _benutzer = TextEditingController();
  final _passwort = TextEditingController();

  LoginMessage? _letzteMeldung;
  int _letzterProfilIndex = 0;
  Anmeldeart _letzteAnmeldeart = Anmeldeart.passwort;
  late String _letzteAdresse = _sitzungen.adresse;
  String _letzterBenutzer = '';
  String _letztesPasswort = '';
  final _messageKey = GlobalKey();

  void _showMessage() {
    final context = _messageKey.currentContext;
    if (context == null || !context.mounted) return;
    // First its end, then its start: a banner taller than the column shows
    // its beginning.
    Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  /// What is missing or wrong in the address, user name and password fields,
  /// shown at the field itself ([_checkLoginFields]); null when nothing is.
  String? _addressError;
  String? _userError;
  String? _passwordError;
  final _adressFokus = FocusNode();
  final _userFocus = FocusNode();
  final _passwordFocus = FocusNode();

  /// Gesetzt, sobald _beenden läuft.
  bool _beendet = false;

  /// Gesetzt, wenn _beenden aufgeräumt hat: Erst dann geht ein Schließwunsch
  /// an das Fenster durch (_fensterEreignis).
  bool _schliessen = false;

  /// Die Anmeldung von _fensterEreignis am Fenster, zum Abmelden.
  ListenerId? _fensterAbo;

  /// Restores the window to its last place and remembers each change; set
  /// once the window is known (_fensterAnmelden).
  WindowPlacementKeeper? _placementKeeper;

  /// Die laufende Version („0.9.4"), für die Update-Prüfung und die
  /// Einstellungen; leer, wenn sie sich nicht lesen lässt.
  String _version = '';

  /// Die beim Start gefundenen Plugins mit der Entscheidung der Lehrkraft
  /// (_pluginSchritt); null, solange nicht gesucht wurde oder die App keine
  /// sucht.
  Plugins? _plugins;

  /// Das Entwicklungs-Plugin, das die Lehrkraft in diesem Lauf anhängen will
  /// (_pluginSchritt); null ohne `--plugin-entwicklung` oder nach Ablehnung.
  EntwicklungsPlugin? _entwicklung;

  void _sitzungGeaendert() {
    _beschaeftigtMelder.value = _sitzungen.beschaeftigt;
    final profilGewechselt = _letzterProfilIndex != _sitzungen.profilIndex;
    _letzterProfilIndex = _sitzungen.profilIndex;
    if (_letzteAnmeldeart != _profil.anmeldeart) {
      _letzteAnmeldeart = _profil.anmeldeart;
      _userError = null;
      _passwordError = null;
    }
    if (_letzteAdresse != _sitzungen.adresse) {
      _letzteAdresse = _sitzungen.adresse;
      if (_adresse.text != _letzteAdresse) {
        _adresse.text = _letzteAdresse;
        _clearFieldErrors();
        _markLoadedAddress();
      }
    } else if (profilGewechselt) {
      _clearFieldErrors();
      _markLoadedAddress();
    }
    if (_letzterBenutzer != _sitzungen.benutzer) {
      _letzterBenutzer = _sitzungen.benutzer;
      if (_benutzer.text != _letzterBenutzer) _benutzer.text = _letzterBenutzer;
    }
    if (_letztesPasswort != _sitzungen.passwort) {
      _letztesPasswort = _sitzungen.passwort;
      if (_passwort.text != _letztesPasswort) _passwort.text = _letztesPasswort;
    }
    final meldung = _sitzungen.meldung;
    if (!identical(meldung, _letzteMeldung)) {
      _letzteMeldung = meldung;
      if (meldung != null) WidgetsBinding.instance.addPostFrameCallback((_) => _showMessage());
    }
    if (mounted) setState(() {});
  }

  // Anmeldestatus und Kopfzeile folgen dem Protokoll: Jede Neuanmeldung oder
  // jedes Verwerfen der Zugangsdaten schreibt dort einen Eintrag.
  void _aktualisieren() {
    if (mounted) setState(() {});
  }

  StreamSubscription<void>? _fokusAbo;

  @override
  void initState() {
    super.initState();
    _letzteAnmeldeart = _profil.anmeldeart;
    _sitzungen.hoererHinzufuegen(_sitzungGeaendert);
    // The address saved last: not valid, it is red from the first frame.
    _markLoadedAddress();
    _adressFokus.addListener(() {
      if (_adressFokus.hasFocus) return;
      if (mounted) _markAddress();
      unawaited(_sitzungen.anmeldeseiteErkennen(adressFehlerVorhanden: _addressError != null));
    });
    WidgetsBinding.instance.addObserver(this);
    _fensterAnmelden();
    widget.protokoll.addListener(_aktualisieren);
    _fokusAbo = widget.fokus?.listen((_) => _fensterZeigen());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fensterAnmelden();
      if (_fensterAbo == null) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Fenster der App nicht ermittelt: Dialoge holen es nicht nach vorn, bis es einmal aktiv war',
        );
      }
      _starten();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _fensterAnmelden(spaet: true);
  }

  /// Meldet _fensterEreignis am Fenster an, sobald es bekannt ist (siehe
  /// _appFenster). Läuft beim Aufbau und, falls die App beim Start nicht vorn
  /// war, noch einmal, wenn sie aktiv wird (didChangeAppLifecycleState). Das
  /// ist dann [spaet]: Das Fenster ist schon in Gebrauch und springt nicht
  /// mehr an seine gemerkte Stelle.
  void _fensterAnmelden({bool spaet = false}) {
    if (_fensterAbo != null) return;
    try {
      final fenster = _appFenster();
      _fensterAbo = fenster?.addListener(_fensterEreignis);
      if (fenster != null) _placementStart(fenster, restore: !spaet);
    } catch (_) {
      // Ohne Fensterzugriff bleibt das Schließen, wie das Fenster es vorgibt.
    }
  }

  /// Starts remembering the place of the window, the first time the window
  /// is known, and with [restore] gives it its last place first. That is at
  /// start; if the app was not in front then (_appFenster), the window is
  /// only known once the app becomes active, and without [restore]: a window
  /// that is already in use would jump.
  void _placementStart(Window fenster, {required bool restore}) {
    if (_placementKeeper != null) return;
    final keeper = WindowPlacementKeeper(
      fenster,
      saved: widget.einstellungen.windowPlacement,
      save: (placement) {
        widget.einstellungen.windowPlacement = placement;
        return widget.einstellungen.speichern();
      },
      failed: (step, error) => widget.protokoll.eintrag(
        Art.fehler,
        switch (step) {
          PlacementStep.restore => 'Fensterlage nicht wiederhergestellt: ${fehlerBeschreibung(error)}',
          PlacementStep.listen || PlacementStep.read =>
            'Fensterlage nicht gelesen, sie wird nicht gemerkt: ${fehlerBeschreibung(error)}',
          PlacementStep.save => 'Fensterlage nicht gespeichert: ${fehlerBeschreibung(error)}',
        },
      ),
    );
    _placementKeeper = keeper;
    if (restore) keeper.restore();
    keeper.listen();
  }

  /// Eine zweite Anmeldung hat die App gestartet: Das Fenster kommt aus dem
  /// Hintergrund, auch aus der Minimierung. Anders als _nachVorn bleibt es
  /// nicht oben, sondern verhält sich wie jedes andere Fenster.
  Future<void> _fensterZeigen() async {
    try {
      final fenster = _appFenster();
      if (fenster == null) return;
      if (fenster.isMinimized) fenster.restore();
      fenster.show();
      fenster.focus();
    } catch (_) {
      // Ohne Fensterzugriff bleibt das Fenster, wie es ist.
    }
  }

  /// Der Start in fester Reihenfolge: Update der App, Prüfung je Plugin
  /// (Schnittstelle, Update), Zustimmung zu Plugins, ihr Start, KI-Werkzeuge
  /// einrichten, anmelden, dann der MCP-Server (_mcpStarten); die
  /// Reihenfolge der ersten Schritte steht in startBisAnmeldung, der Start
  /// der Server in mcpServerStarten. Nur
  /// ausdrücklich gebundene Debug-Testprofile melden sich vor einem wartenden
  /// Einrichtungsdialog an, damit ihr MCP-Server für den Live-Test bereitsteht.
  /// Die Einrichtung selbst bleibt erforderlich und wird nicht automatisch
  /// geändert.
  ///
  /// Die Update-Prüfung steht davor: Ein Update bringt auch neue Skills;
  /// würde die App vorher einrichten, installierte sie die Version, die
  /// gleich ersetzt wird. Und weil der MCP-Server zuletzt startet, hängt zu
  /// diesem Zeitpunkt noch keine Sitzung eines KI-Werkzeugs an der App.
  Future<void> _starten() async {
    _standAnbieten();
    _sitzungen.freigabestufenProtokollieren();
    final ausgang = await startBisAnmeldung(
      update: _updateSchritt,
      pluginPruefung: _pluginPruefSchritt,
      pluginZustimmung: _pluginSchritt,
      pluginsStarten: _pluginsStarten,
      einrichtungUndAnmeldung: () => testprofilVorEinrichtungStarten(
        gebunden: _sitzungen.hatTestprofilGebunden,
        anmelden: _sitzungen.testprofileStarten,
        einrichtungPruefen: _einrichtungPruefen,
      ),
      weiter: () => mounted,
    );
    switch (ausgang) {
      case StartAusgang.beenden:
        await _beenden();
        return;
      case StartAusgang.abgebrochen:
        // Ist die Oberfläche fort, endet die App: Kein Plugin bleibt zurück.
        if (!mounted) await widget.laufendePlugins?.beenden();
        return;
      case StartAusgang.bereit:
        break;
    }
    if (!mounted) return;
    await _sitzungen.startAnmeldung();
    _retryPrintNotices();
    if (!mounted) return;
    _praesenzAnbieten();
  }

  /// Zeigt der Brücke schon während des Starts, wie es um jedes Profil steht,
  /// damit `status` nie warten muss (#526).
  void _standAnbieten() {
    unawaited(
      appStandAnbieten(standardKanalOrt, _sitzungen.profilStaende).then<void>(
        (_) {},
        onError: (Object e) => widget.protokoll.eintrag(Art.fehler, 'Stand der Profile nicht angeboten (${e.runtimeType})'),
      ),
    );
  }

  bool _praesenzAngeboten = false;

  /// Zeigt der Brücke, dass die App läuft, auch wenn ein Profil nicht angemeldet
  /// ist: Dann antwortet sie sofort „nicht angemeldet“, statt fünf Minuten zu
  /// warten (#526). Erst nach den automatischen Anmeldungen beim Start: Vorher
  /// wäre ein Profil, das sich gerade anmeldet, fälschlich als nicht angemeldet
  /// gemeldet. Ein Fehler hier ändert nichts am Start.
  void _praesenzAnbieten() {
    if (_praesenzAngeboten) return;
    _praesenzAngeboten = true;
    unawaited(
      appPraesenzAnbieten(standardKanalOrt, nichtAngemeldet: _nichtAngemeldetAngefragt).then<void>(
        (_) {},
        onError: (Object e) => widget.protokoll.eintrag(Art.fehler, 'Anwesenheit der App nicht angezeigt (${e.runtimeType})'),
      ),
    );
  }

  /// Das Update der App beim Start. Liefert true, wenn ein Installer läuft und
  /// die App sich beenden muss.
  Future<bool> _updateSchritt() async {
    _version = await _eigeneVersion();
    if (_version.isEmpty) return false;
    final verfehlt = await updateStandMelden(widget.einstellungen, _version, widget.protokoll);
    if (!mounted || (!widget.updatefaehig && widget.updatePaket == null)) return false;
    // Linux: Die Installation lief ohne Fenster; hier erfährt es die Lehrkraft.
    if (verfehlt != null && widget.selfUpdate != null) {
      await updateNichtInstalliert(context,
          version: verfehlt, eigene: _version, sicherung: widget.selfUpdate!.backup());
      if (!mounted) return false;
    }
    return updateSchritt(
      context,
      einstellungen: widget.einstellungen,
      protokoll: widget.protokoll,
      eigene: _version,
      paket: widget.updatePaket,
      selfUpdate: widget.selfUpdate,
      imBrowserOeffnen: imBrowserOeffnen,
    );
  }

  /// Sucht die Plugins und prüft je Plugin Schnittstelle und Update
  /// (plugin/plugin_update.dart). Ist der Installer eines Plugins gelaufen,
  /// liest die App die Plugins neu und prüft die aktualisierten noch einmal;
  /// die Zustimmung danach fragt nach ihrem neuen Stand. Liefert true, wenn
  /// der Installer von moocp läuft. Ohne Plugin im Ordner -- und ohne Suche,
  /// wenn die App keine einsetzt -- geschieht nichts, auch kein Eintrag im
  /// Protokoll. Nichts davon startet ein Plugin.
  Future<bool> _pluginPruefSchritt() async {
    final laden = widget.pluginsLaden;
    if (laden == null) return false;
    Future<Plugins?> lesen() async {
      try {
        final geladen = await laden();
        // Ein- und Ausschalten und Zustimmen ändert die Werkzeuge, die die
        // Brücke anbietet (E35, E21).
        geladen.geaendert = _listeAblegen;
        // Ein bekannter Rückruf gilt ohne Verbindung und mit --kein-update.
        geladen.vermerke = _marketplace.vermerke;
        return geladen;
      } catch (e) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Plugins nicht gelesen (${e.runtimeType})',
        );
        return null;
      }
    }

    final plugins = _plugins = await lesen();
    if (plugins == null || plugins.eintraege.isEmpty || !mounted) return false;
    // Vor der Update-Suche und vor jedem Start: Rückrufe.
    if (widget.marketplaceTaeglich) await marketplaceBeimStart(_marketplace, widget.einstellungen);
    if (!mounted) return false;
    Future<PluginPruefErgebnis> pruefen(Plugins p, {Set<String>? nur}) =>
        pluginsPruefen(
          plugins: p,
          einstellungen: widget.einstellungen,
          protokoll: widget.protokoll,
          updatefaehig: widget.pluginUpdatefaehig,
          moocpUpdateMoeglich: widget.updatefaehig && _version.isNotEmpty,
          appVersion: _version,
          dialoge: PluginPruefDialogeUi(
            context,
            einstellungen: widget.einstellungen,
            protokoll: widget.protokoll,
            eigene: _version,
            deinstallieren: (e) => pluginDeinstallieren(
              context,
              plugins: p,
              e: e,
              ablage: widget.laufendePlugins?.ablage,
              protokoll: widget.protokoll,
            ),
          ),
          nur: nur,
          weiter: () => mounted,
        );
    final ergebnis = await pruefen(plugins);
    if (ergebnis.beenden) return true;
    if (ergebnis.aktualisiert.isEmpty || !mounted) return false;
    final neu = _plugins = await lesen();
    if (neu == null || !mounted) return false;
    // Den Tag der Suche haben die aktualisierten schon: Gesucht wird nicht
    // noch einmal, nur die Schnittstelle des neuen Stands geprüft.
    if ((await pruefen(neu, nur: ergebnis.aktualisiert.keys.toSet())).beenden) return true;
    if (!mounted) return false;
    final hinweise = await pluginUpdatesUebernehmen(neu, ergebnis.aktualisiert);
    if (mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      for (final h in hinweise) {
        messenger?.showSnackBar(SnackBar(content: Text(h.text)));
      }
    }
    return false;
  }

  /// Fragt die Lehrkraft nach den Plugins, über deren jetzigen Stand noch
  /// nicht entschieden ist (plugin_verwaltung.dart, pluginSchritt); gesucht
  /// hat sie schon _pluginPruefSchritt. Nichts davon startet ein Plugin.
  ///
  /// Mit `--plugin-entwicklung` kommt davor die Frage nach dem
  /// Entwicklungs-Plugin (plugin_verwaltung.dart, entwicklungSchritt); hängt
  /// die Lehrkraft es an, fragt der Schritt nicht nach einem installierten mit
  /// demselben Kurznamen.
  Future<void> _pluginSchritt() async {
    final vorbereiten = widget.entwicklungVorbereiten;
    if (vorbereiten != null && mounted) {
      _entwicklung = await entwicklungSchritt(
        context,
        vorbereiten: vorbereiten,
        protokoll: widget.protokoll,
      );
    }
    final plugins = _plugins;
    if (plugins != null && mounted) {
      await pluginSchritt(
        context,
        plugins: plugins,
        profile: _alleProfile,
        ohneKurzname: _entwicklung?.kurzname,
        laufende: widget.laufendePlugins,
        ablage: widget.laufendePlugins?.ablage,
        protokoll: widget.protokoll,
      );
    }
    final ablage = widget.laufendePlugins?.ablage;
    final vorhandene = vorhandeneKurznamenFuerAblage(plugins, entwicklungKurzname: _entwicklung?.kurzname);
    if (ablage != null && vorhandene != null && mounted) {
      await verwaisteAblagenSchritt(
        context,
        ablage: ablage,
        vorhandene: vorhandene,
        protokoll: widget.protokoll,
      );
    }
  }

  /// Legt die Werkzeugliste der Profile für die Brücke neu ab, nachdem sich
  /// etwas geändert hat, das in sie eingeht (gespeichert muss schon sein).
  ///
  /// Die Aufrufe laufen nacheinander, denn zwei zugleich schrieben dieselbe
  /// Zwischendatei. Niemand wartet darauf: Die Liste liegt längst da, wenn die
  /// Lehrkraft in der Einrichtung auf „Installieren“ klickt.
  Future<void> _listeKette = Future.value();
  void _listeAblegen() {
    final profile = _alleProfile.toList();
    _listeKette = _listeKette.then(
      (_) => werkzeuglisteAblegen(widget.protokoll, profile, ort: widget.werkzeuglisteOrt),
    );
  }

  /// Startet die Plugins, denen die Lehrkraft zugestimmt hat
  /// (plugin/laufende_plugins.dart), einmal je App. Was nicht startet, steht
  /// mit dem Grund im Protokoll und im Dialog „Plugins“. Ein angenommenes
  /// Entwicklungs-Plugin hängt sie davor an.
  Future<void> _pluginsStarten() async {
    final plugins = _plugins;
    final laufende = widget.laufendePlugins;
    final entwicklung = _entwicklung;
    if (laufende == null || (plugins == null && entwicklung == null)) return;
    final eingebaut = await widget.dienst.eingebauteWerkzeugnamen();
    if (entwicklung != null) {
      await laufende.anhaengen(entwicklung, eingebaut: eingebaut);
    }
    if (plugins != null) await laufende.starten(plugins, eingebaut: eingebaut);
    // Die Werkzeuge der Plugins stehen jetzt in den Einstellungen.
    _listeAblegen();
  }

  /// Ohne Version keine Update-Prüfung: Was sich mit nichts vergleichen
  /// lässt, wird nicht angeboten.
  Future<String> _eigeneVersion() async {
    try {
      return versionOhneBuild(await PackageInfo.fromPlatform());
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Version nicht lesbar (${e.runtimeType})',
      );
      return '';
    }
  }

  /// The category the settings showed last, for this run of the app.
  final _einstellungenZuletzt = ValueNotifier<SettingsCategory?>(null);

  /// Mirrors [_beschaeftigt] for the open settings, which do not rebuild with
  /// this page.
  final _beschaeftigtMelder = ValueNotifier<bool>(false);

  /// Das Angebot an Plugins (E46), einmal je Lauf.
  late final _marketplace = Marketplace(widget.protokoll);

  /// The settings, from the gear in the title bar; the i-icon opens them on
  /// „Über moocp“ ([kategorie]).
  Future<void> _einstellungenZeigen({SettingsCategory? kategorie}) async {
    final ergebnis = await showDialog<EinstellungenErgebnis>(
      context: context,
      useSafeArea: false,
      builder: (_) => EinstellungenDialog(
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
        eigene: _version,
        updateMoeglich: widget.updatefaehig || widget.updatePaket != null,
        updatePaket: widget.updatePaket,
        selfUpdate: widget.selfUpdate,
        imBrowserOeffnen: imBrowserOeffnen,
        sitzungLaeuft: _dienst.laeuft,
        profilname: _profilnameAnzeige,
        mcpName: _mehrere ? _profil.mcpName : null,
        profilLoeschenMoeglich: widget.instanzErstellen != null || _mehrere,
        weitereInstanzMoeglich: widget.instanzErstellen != null,
        plugins: _plugins,
        profile: _alleProfile,
        aktuellesProfil: _profil,
        laufendePlugins: widget.laufendePlugins,
        appNeustarten: _appNeustarten,
        pluginAblage: widget.laufendePlugins?.ablage,
        pluginsOrdner: Directory(pluginsOrdner),
        marketplace: _marketplace,
        pluginUpdatefaehig: widget.pluginUpdatefaehig,
        moodle: _moodle,
        printPreparation: _aktiv.printPreparation,
        einrichtungPruefen: zweiteInstanz ? null : _einrichtungsstand,
        onEinrichtungGeprueft: (stand) {
          // As after the dialog: what the teacher has seen does not open it
          // again at the next start.
          if (stand != null && stand.bereit) unawaited(_skillFehlerGesehenMerken());
        },
        beschaeftigt: _beschaeftigtMelder,
        lastCategory: _einstellungenZuletzt,
        initialCategory: kategorie,
      ),
    );
    if (!mounted) return;
    switch (ergebnis) {
      case EinstellungenErgebnis.beenden:
        await _beenden();
      case EinstellungenErgebnis.einrichten:
        await _einrichtungPruefen(immer: true);
      case EinstellungenErgebnis.profilLoeschen:
        await _sitzungen.profilLoeschen();
      case EinstellungenErgebnis.profilHinzufuegen:
        await _profilBearbeiten(neu: true);
      case EinstellungenErgebnis.fertig:
      case null:
        break;
    }
  }

  /// Startet moocp neu, etwa damit ein frisch zugestimmtes Plugin läuft (#539):
  /// Das Hilfsprogramm wartet auf das Ende dieser App und startet sie dann
  /// (plattform/neustart.dart); beendet wird auf dem regulären Weg
  /// (_beenden: Plugins zu, Arbeitsordner geleert). Läuft gerade Arbeit oder
  /// wartet eine Freigabe, fragt die App vorher noch einmal.
  Future<void> _appNeustarten() async {
    if (_beendet) return;
    if (_sitzungen.arbeitLaeuft) {
      final ja = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Trotzdem neu starten?'),
          content: const SizedBox(
            width: 460,
            child: Text(
              'moocp arbeitet gerade, oder eine Freigabe wartet auf Ihre Antwort. '
              'Ein Neustart bricht das ab.',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Trotzdem neu starten')),
          ],
        ),
      );
      if (ja != true || !mounted || _beendet) return;
    }
    try {
      await appNeustartVorbereiten();
    } catch (e) {
      widget.protokoll.eintrag(Art.fehler, 'Neustart nicht gestartet (${e.runtimeType})');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('moocp ließ sich nicht neu starten. Bitte beenden und selbst starten.')),
        );
      }
      return;
    }
    widget.protokoll.eintrag(Art.info, 'moocp wird neu gestartet');
    await _beenden();
  }

  final _angefragt = <String, DateTime>{};

  /// Ein KI-Werkzeug hat ein Profil angefragt, das nicht angemeldet ist (die
  /// Brücke hat es sofort abgewiesen): Die Lehrkraft erfährt es, statt zu
  /// raten, warum nichts passiert (#526). Je Profil höchstens einmal je Minute.
  void _nichtAngemeldetAngefragt(String mcpName) {
    // Der Endpunkt lauscht länger, als die Seite lebt.
    if (!mounted) return;
    final jetzt = DateTime.now();
    final zuletzt = _angefragt[mcpName];
    if (zuletzt != null && jetzt.difference(zuletzt) < const Duration(minutes: 1)) return;
    _angefragt[mcpName] = jetzt;
    Instanz? instanz;
    for (final i in _instanzen) {
      if (i.dienst.profil.mcpName == mcpName) instanz = i;
    }
    // Ein angemeldetes Profil hat einen Server und wird nie abgewiesen; eine
    // Meldung dazu kommt von einem Rennen beim Start und ist hier überholt.
    if (instanz != null && instanz.moodle.angemeldet) return;
    final name = instanz == null ? mcpName : _profilFuer(instanz).name;
    widget.protokoll.eintrag(Art.info, 'Ein KI-Werkzeug hat das nicht angemeldete Profil $name angefragt');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 15),
        content: Text('Ein KI-Werkzeug braucht das Profil „$name“, es ist nicht angemeldet. Bitte in moocp bei diesem Profil anmelden.'),
      ),
    );
  }

  Future<bool> _profilLoeschenBestaetigen(Profil profil, {required bool letztes}) async {
    if (!mounted) return false;
    final bestaetigt = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('MCP-Profil löschen?'),
        content: Text(
          '„${profil.name}“ (${profil.mcpName}) wird aus moocp entfernt. '
          'Die Moodle-Anmeldung und gespeicherte Anmeldedaten dieses Profils werden gelöscht. '
          'Der Eintrag „${profil.mcpName}“ wird auch aus Claude Code, Codex (ChatGPT-App oder CLI), LM Studio und Antigravity entfernt, '
          'soweit er dort steht.'
          '${letztes ? ' Danach ist moocp wie frisch eingerichtet: ohne Profil, bis Sie eine Moodle-Adresse eintragen.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Profil löschen'),
          ),
        ],
      ),
    );
    return bestaetigt == true && mounted;
  }

  /// Entfernt den Eintrag des gelöschten Profils aus den KI-Werkzeugen. Gibt
  /// zurück, was dort stehen blieb („Werkzeug (Name)"); die Gründe stehen
  /// nicht im Protokoll, denn sie können nur Ausgaben der Programme sein (E11).
  Future<List<String>> _werkzeugEintraegeEntfernen(Profil profil) async {
    try {
      final rest = await profilEintragEntfernen(
        umgebung: EinrichtungsUmgebung(),
        name: profil.mcpName,
        werkzeuge: widget.profilWerkzeuge,
      );
      widget.protokoll.eintrag(
        rest.isEmpty ? Art.info : Art.fehler,
        rest.isEmpty
            ? 'Profil gelöscht: Eintrag in den KI-Werkzeugen entfernt'
            : 'Profil gelöscht: Eintrag in ${rest.length} KI-Werkzeug(en) bleibt stehen',
      );
      return rest;
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Einträge in den KI-Werkzeugen nicht entfernt (${e.runtimeType})',
      );
      return ['alle Werkzeuge (${profil.mcpName})'];
    }
  }

  /// Prüft Verbindung und Skills (einrichtung.dart). Beim Start erscheint der
  /// Dialog nur, wenn etwas nicht passt, über den Knopf in der Titelzeile
  /// immer ([immer]); ohne Einrichtung läuft die App nicht
  /// (einrichtung_dialog.dart). Liefert, ob die App eingerichtet ist.
  Future<bool> _einrichtungPruefen({bool immer = false}) async {
    if (zweiteInstanz) {
      widget.protokoll.eintrag(Art.info, 'Testinstanz: KI-Werkzeuge werden nicht eingerichtet');
      return true;
    }
    Einrichtungsstand? stand;
    try {
      stand = await _einrichtungsstand();
    } catch (e, st) {
      widget.protokoll.eintrag(
        Art.fehler,
        'KI-Werkzeuge einrichten: Prüfung fehlgeschlagen: ${fehlerBeschreibung(e, st)}',
      );
    }
    if (!mounted) return false;
    // Wer Claude Code benutzt, dessen Programmdatei aber nicht gefunden wird:
    // Wo gesucht und was verworfen wurde, zeigt eine geänderte Ablage von
    // Claude Desktop ohne Diagnoseskript.
    for (final w in stand?.werkzeuge ?? const <Werkzeugstand>[]) {
      final k = w.werkzeug;
      if (k is ClaudeCode && !k.bedienbar && k.suchbericht.isNotEmpty) {
        widget.protokoll.eintrag(
          Art.info,
          'Claude Code: ${Platform.isWindows ? 'claude.exe' : 'claude'} nicht gefunden; ${k.suchbericht.join('; ')}',
        );
      }
    }
    // Ein Skill-Paket eines Plugins, das sich nicht installieren lässt, hält
    // nichts auf; das Protokoll nennt Plugin und Grund, der Dialog auch.
    for (final f in stand?.skillFehler ?? const <String>[]) {
      widget.protokoll.eintrag(Art.fehler, 'KI-Werkzeuge einrichten: $f');
    }
    if (!immer && stand != null && !stand.brauchtEtwas) {
      widget.protokoll.eintrag(
        Art.info,
        'KI-Werkzeuge einrichten: Verbindung und Skills aktuell',
      );
      await _skillFehlerGesehenMerken();
      return true;
    }
    final bereit = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EinrichtungDialog(
        stand: stand,
        pruefen: _einrichtungsstand,
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
      ),
    );
    if (bereit != true) {
      await _beenden();
      return false;
    }
    await _skillFehlerGesehenMerken();
    return true;
  }

  /// Die Stände der unbrauchbaren Skill-Pakete von Plugins aus der letzten
  /// Prüfung (plugin/skills.dart, PluginSkills.fehlerStand).
  Set<String> _skillFehlerStand = const {};

  /// Merkt sich, welche unbrauchbaren Skill-Pakete die Lehrkraft gesehen hat:
  /// genau die der letzten Prüfung. So öffnet derselbe Hinweis den Dialog
  /// beim nächsten Start nicht wieder; ein neuer oder geänderter schon, und
  /// einer, der verschwunden war und wiederkommt, auch.
  Future<void> _skillFehlerGesehenMerken() async {
    final e = widget.einstellungen;
    final neu = _skillFehlerStand;
    if (neu.length == e.skillFehlerGesehen.length &&
        neu.containsAll(e.skillFehlerGesehen)) {
      return;
    }
    final alt = e.skillFehlerGesehen;
    e.skillFehlerGesehen = {...neu};
    try {
      await e.speichern();
    } catch (x) {
      // Gilt für diesen Lauf; der nächste Start zeigt den Hinweis noch einmal.
      e.skillFehlerGesehen = alt;
      widget.protokoll.eintrag(
        Art.fehler,
        'Gesehene Hinweise zu Skills nicht gespeichert (${x.runtimeType})',
      );
    }
  }

  /// Die Prüfung der Einrichtung, mit den Skills der App und denen der
  /// Plugins, denen zugestimmt ist (plugin/skills.dart). Danach hält sie fest,
  /// welche Plugin-Skills die App installiert hat (pluginSkillsGemerkt), damit
  /// sie sie entfernen kann, wenn das Plugin fort ist, und bei der
  /// Deinstallation.
  Future<Einrichtungsstand> _einrichtungsstand() async {
    // Alle Instanzprofile, auch die noch nie angemeldeten.
    final profile = [for (final pr in _alleProfile) Einrichtungsprofil(pr.name, pr.mcpName)];
    if (widget.einrichtungsstand != null) return widget.einrichtungsstand!(profile);
    final e = widget.einstellungen;
    final app = await _skillPakete();
    final appNamen = {for (final s in app) s.name};
    // Das Ja zum Entwicklungs-Plugin zählt für die Einrichtung als Zustimmung
    // (plugin/skills.dart); ohne Ja oder ohne Parameter bringt es keine Skills.
    final entwicklung = _entwicklung;
    final plugins = await pluginSkillsLesen(
      _plugins,
      appNamen: appNamen,
      entwicklung: entwicklung == null
          ? null
          : (
              ordner: entwicklung.ordner,
              beschreibung: entwicklung.beschreibung,
            ),
    );
    final wahl = {...appWahlSkills, ...plugins.wahlSkills};
    final umgebung = EinrichtungsUmgebung();
    final stand = await einrichtungPruefen(
      umgebung: umgebung,
      profile: profile,
      skills: [...app, ...plugins.pakete],
      wahlSkills: wahl,
      abgewaehlt: e.werkzeugeAbgewaehlt,
      gewaehlt: e.wahlSkills ?? gewaehltVorgabe(umgebung, wahl.keys),
      verwaist: verwaisteSkills(
        skillNamen(e.pluginSkillOrdner),
        plugins,
        appNamen,
      ),
      pluginSkills: e.pluginSkillOrdner,
      fremd: e.fremdeSkillOrdner,
      gesehen: e.skillFehlerGesehen,
      skillFehler: plugins.fehler,
      skillFehlerNeu: !e.skillFehlerGesehen.containsAll(plugins.fehlerStand),
    );
    _skillFehlerStand = {...plugins.fehlerStand, ...stand.konfliktStand};
    // Fremde Ordner gleichen Namens bleiben fremd, auch wenn moocp den Skill
    // inzwischen in einem anderen Werkzeug installiert hat (einrichtung.dart).
    if (stand.fremdeOrdner.length != e.fremdeSkillOrdner.length ||
        !stand.fremdeOrdner.containsAll(e.fremdeSkillOrdner)) {
      final alt = e.fremdeSkillOrdner;
      e.fremdeSkillOrdner = stand.fremdeOrdner;
      try {
        await e.speichern();
      } catch (x) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Fremde Skill-Ordner nicht gemerkt (${x.runtimeType})',
        );
        e.fremdeSkillOrdner = alt.union(stand.fremdeOrdner);
      }
    }
    // Je Werkzeug gemerkt.
    final gemerkt = pluginSkillsGemerkt(
      gemerkt: e.pluginSkillOrdner,
      stand: stand,
      werkzeuge: alleWerkzeuge(umgebung),
    );
    if (gemerkt.length != e.pluginSkillOrdner.length ||
        !gemerkt.containsAll(e.pluginSkillOrdner)) {
      final alt = e.pluginSkillOrdner;
      e.pluginSkillOrdner = gemerkt;
      try {
        await e.speichern();
      } catch (x) {
        // Bleibt für diesen Lauf gemerkt; der nächste Start versucht es wieder.
        widget.protokoll.eintrag(
          Art.fehler,
          'Skills der Plugins nicht gemerkt (${x.runtimeType})',
        );
        e.pluginSkillOrdner = alt.union(gemerkt);
      }
    }
    return stand;
  }

  /// Schließen läuft über _beenden, damit der Arbeitsordner geleert wird:
  /// Der Schließwunsch (Knopf im Fensterrahmen, Alt+F4) wird angehalten, bis
  /// _beenden aufgeräumt hat und das Fenster selbst schließt. Angehalten wird
  /// sofort, noch in diesem Aufruf; später nähme das Fenster es nicht mehr an.
  void _fensterEreignis(WindowEvent ereignis) {
    if (ereignis is! WindowCloseRequestedEvent || _schliessen) return;
    ereignis.request.cancel();
    unawaited(_beenden());
  }

  /// Der einzige Weg aus der App, über das Fenster wie über den Dialog
  /// „KI-Werkzeuge einrichten": Arbeitsordner leeren, dann schließen. Was sich
  /// nicht löschen lässt, weil es in Benutzung ist, leert der nächste Start.
  ///
  /// Geschlossen wird auf dem Weg, den Windows selbst nimmt (WM_CLOSE, dann
  /// WM_DESTROY): Die Engine baut sich ab, solange die Nachrichtenschleife
  /// noch läuft. Wer stattdessen nur die Schleife beendet, erreicht das nicht:
  /// windows/runner/main.cpp ruft dann CoUninitialize, und erst danach baut
  /// sich die Engine ab. Das endet mit einer Zugriffsverletzung in
  /// flutter_windows.dll, und für den Fehlerbericht hält Windows das Fenster
  /// gut fünf Sekunden stehen. Auf dem Weg über WM_CLOSE ist die App nach
  /// einer halben Sekunde zu, ohne Absturz (gemessen).
  Future<void> _beenden() async {
    // close() unten meldet das Schließen noch einmal (_fensterEreignis).
    if (_beendet) return;
    _beendet = true;
    try {
      // Eine laufende SSO-Anmeldung zuerst abbrechen und abwarten: Browser zu,
      // Profil im Arbeitsordner gelöscht, bevor er geleert wird.
      await _sitzungen.ssoVorBeendenAbbrechen();
      // Zuerst die Plugins: Verbindung zu, Prozess beendet, nach drei
      // Sekunden hart (laufende_plugins.dart).
      await widget.laufendePlugins?.beenden();
      final geblieben = widget.arbeitsordner.leeren();
      widget.protokoll.eintrag(
        Art.info,
        geblieben == 0
            ? 'App beendet, Arbeitsordner geleert'
            : 'App beendet, $geblieben Einträge im Arbeitsordner in Benutzung, der nächste Start leert sie',
      );
    } catch (e, st) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Arbeitsordner leeren: ${fehlerBeschreibung(e, st)}',
      );
    } finally {
      await _sitzungen.speichernVorBeendenAbwarten();
      try {
        // A move just before closing is still waiting for its save.
        await _placementKeeper?.flush().timeout(const Duration(seconds: 2));
      } catch (_) {
        // A failed save is already in the log; here only the waiting counts.
      }
      _schliessen = true;
      _appFenster()?.close();
    }
  }

  Future<void> _profilBearbeiten({bool neu = false}) async {
    if (_sitzungen.beschaeftigt) return;
    final aktuell = neu ? null : _profil;
    final ergebnis = await showDialog<Object>(
      context: context,
      builder: (_) => ProfileDialog(profil: aktuell, port: _sitzungen.naechsterFreierPort()),
    );
    if (!mounted) return;
    if (ergebnis == ProfileDialog.loeschen) {
      await _sitzungen.profilLoeschen();
      return;
    }
    if (ergebnis is! Profil) return;
    await _sitzungen.profilUebernehmen(ergebnis);
  }

  Future<void> _nachVorn(bool an) async {
    try {
      final fenster = _appFenster();
      if (fenster == null) return;
      if (an) {
        if (fenster.isMinimized) fenster.restore();
        fenster.show();
        fenster.isAlwaysOnTop = true;
        fenster.focus();
      } else {
        fenster.isAlwaysOnTop = false;
      }
    } catch (_) {
      // Ohne Fensterzugriff bleibt der Dialog trotzdem offen.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sitzungen.hoererEntfernen(_sitzungGeaendert);
    _sitzungen.dispose();
    _printRetryTimer?.cancel();
    final abo = _fensterAbo;
    if (abo != null) _appFenster()?.removeListener(abo);
    _placementKeeper?.dispose();
    widget.protokoll.removeListener(_aktualisieren);
    _fokusAbo?.cancel();
    _adressFokus.dispose();
    _userFocus.dispose();
    _passwordFocus.dispose();
    _adresse.dispose();
    _benutzer.dispose();
    _passwort.dispose();
    _einstellungenZuletzt.dispose();
    _beschaeftigtMelder.dispose();
    super.dispose();
  }

  /// Checks the fields of a login the teacher starts herself, before anything
  /// is saved or sent, and shows each problem at its field; the first such
  /// field gets the focus. Nothing has reached Moodle then, so the password
  /// stays in its field and the profile keeps its saved address (E7: a failed
  /// login changes nothing). [password]: the login with user name and
  /// password; without it only the address counts (login in the browser).
  bool _checkLoginFields({required bool password}) {
    final addressError = Instanzadresse.inputProblem(_adresse.text);
    final userError = password && _benutzer.text.trim().isEmpty ? 'Bitte den Benutzernamen eintragen.' : null;
    final passwordError = password && _passwort.text.isEmpty ? 'Bitte das Passwort eintragen.' : null;
    setState(() {
      _addressChecked = true;
      _addressError = addressError;
      _userError = userError;
      _passwordError = passwordError;
    });
    final firstWrong = addressError != null
        ? _adressFokus
        : userError != null
        ? _userFocus
        : passwordError != null
        ? _passwordFocus
        : null;
    firstWrong?.requestFocus();
    return firstWrong == null;
  }

  /// Once set, the address field is checked while the teacher types
  /// ([_markAddress]); until then typing shows no error.
  bool _addressChecked = false;

  /// A filled-in address that is not valid keeps both login buttons disabled:
  /// the field says why, in red, from the first time the teacher leaves it,
  /// presses Enter or tries to log in, and from then on while she types. An
  /// empty field only shows its hint.
  void _markAddress() => setState(_updateAddressMark);

  void _updateAddressMark() {
    final empty = _adresse.text.trim().isEmpty;
    // Leaving an empty field does not turn the first character red.
    _addressChecked = _addressChecked || !empty;
    _addressError = empty ? null : Instanzadresse.inputProblem(_adresse.text);
  }

  /// Whether the address field holds an address a login can go to.
  bool get _addressUsable => Instanzadresse.inputProblem(_adresse.text) == null;

  /// Whether "Anmelden" (and Enter in the password field) makes sense now:
  /// nothing else running, not logged in, and address, user name and password
  /// filled in.
  bool get _passwordLoginPossible =>
      _sitzungen.eingerichtet &&
      !_sitzungen.beschaeftigt &&
      !_sitzungen.wartet &&
      !_sitzungen.rememberWriting &&
      !_moodle.angemeldet &&
      _addressUsable &&
      _benutzer.text.trim().isNotEmpty &&
      _passwort.text.isNotEmpty;

  void _clearFieldErrors() {
    _addressChecked = false;
    _addressError = null;
    _userError = null;
    _passwordError = null;
  }

  /// A loaded address that is not valid is red and checked while the teacher
  /// types; a valid one is checked like a typed one, from the first time she
  /// leaves the field, so replacing it does not turn the first character red.
  void _markLoadedAddress() {
    final empty = _adresse.text.trim().isEmpty;
    _addressError = empty ? null : Instanzadresse.inputProblem(_adresse.text);
    _addressChecked = _addressError != null;
  }

  Future<void> _anmeldenKlick() async {
    if (_sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting) return;
    if (!_checkLoginFields(password: true)) return;
    await _sitzungen.anmelden();
  }

  Future<void> _ssoAnmeldenKlick() async {
    if (_sitzungen.beschaeftigt || _moodle.angemeldet) return;
    if (!_checkLoginFields(password: false)) return;
    await _sitzungen.ssoAnmelden();
  }

  /// The notice about the print preparation (E44): once per verdict and
  /// profile, only for the profile on screen, never above another dialog.
  late final _printNotices = PrintPreparationNotices(
    settings: widget.einstellungen,
    save: () async {
      try {
        await widget.einstellungen.speichern();
      } catch (e) {
        widget.protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
      }
    },
    canShow: () => mounted && _sitzungen.eingerichtet && !_beendet && (ModalRoute.of(context)?.isCurrent ?? true),
    show: (inhalt) => showPrintPreparationNotice(context, inhalt),
    canSearch: () => (widget.updatefaehig || widget.updatePaket != null) && _version.isNotEmpty,
    openSettings: () => _einstellungenZeigen(kategorie: SettingsCategory.printPreparation),
    search: (occasion, {required agreed}) async {
      final beenden = await updateSchritt(
        context,
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
        eigene: _version,
        sitzungLaeuft: _dienst.laeuft,
        occasion: occasion,
        agreedOnce: agreed,
        paket: widget.updatePaket,
        selfUpdate: widget.selfUpdate,
        imBrowserOeffnen: imBrowserOeffnen,
      );
      if (beenden && mounted) await _beenden();
    },
  );

  Timer? _printRetryTimer;

  Future<void> _offerPrintNotice(Instanz instanz) async {
    if (!mounted) return;
    final outcome = await _printNotices.offer(
      profileId: instanz.dienst.profil.kennung,
      state: instanz.printPreparation.state.value,
      active: identical(instanz, _aktiv),
      profileName: _mehrere ? _profilFuer(instanz).name : null,
    );
    // Another dialog is open or the start is not through: look again soon.
    if (outcome == NoticeOutcome.blocked && mounted) {
      _printRetryTimer?.cancel();
      _printRetryTimer = Timer(const Duration(seconds: 3), _retryPrintNotices);
    }
  }

  void _retryPrintNotices() {
    if (!mounted) return;
    unawaited(_offerPrintNotice(_aktiv));
  }

  @override
  Widget build(BuildContext context) {
    // Je Profil ein Freigabe-Dialog: Anfragen eines weiteren Profils erscheinen
    // sonst bei niemandem und liefen nur bis zur Frist.
    return Stack(
      children: [
        for (final i in _instanzen)
          FreigabeDialoge(
            key: ValueKey(i.dienst.profil.kennung),
            freigaben: i.freigaben,
            profilname: _mehrere ? _profilFuer(i).name : null,
            mcpName: _mehrere ? _profilFuer(i).mcpName : null,
            nachVorn: _nachVorn,
            child: const SizedBox.shrink(),
          ),
        // Die Dialoge der Plugins, für alle Profile zusammen: Ein Plugin
        // läuft einmal je App.
        if (widget.laufendePlugins?.dialoge case final dialoge?)
          PluginDialogAnzeige(
            dialoge: dialoge,
            nachVorn: _fensterZeigen,
            child: const SizedBox.shrink(),
          ),
        _seite(context),
      ],
    );
  }

  Widget _seite(BuildContext context) {
    final angemeldet = _moodle.angemeldet;
    final klein = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _mehrere
              ? '$appName — ${_profil.name} (${_profil.mcpName})'
              : appName,
        ),
        actions: [
          // Unabhängig vom gewählten Profil; neu gezeichnet wird mit dem
          // Protokoll, in das jeder Ausfall eine Zeile schreibt.
          if (widget.laufendePlugins?.entwicklung case final e?)
            Flexible(
              child: EntwicklungsPluginAnzeige(
                name: e.name,
                verbunden: e.verbunden,
              ),
            ),
          if (widget.laufendePlugins?.ausgefalleneNamen case final namen?
              when namen.isNotEmpty)
            Flexible(child: PluginAusfallAnzeige(namen: namen)),
          BestaetigungenFeld(stufe: _freigaben.stufe, aendern: _sitzungen.stufeAendern),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Was die Stufen bedeuten',
            onPressed: () => bestaetigungenHilfe(
              context,
              profilname: _profilnameAnzeige,
              mcpName: _mehrere ? _profil.mcpName : null,
            ),
          ),
          // Die beiden Anzeigen dürfen schrumpfen: Sonst läuft die Titelzeile
          // über, sobald jemand das Fenster schmaler zieht als die 1280 px,
          // mit denen es startet. Der Text wird dann gekürzt, der Tooltip
          // zeigt ihn ganz; das Feld links daneben bleibt unangetastet.
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _anzeige(
                Icon(
                  _dienst.laeuft
                      ? Icons.lan
                      : _sitzungen.mcpVersucht
                      ? Icons.error_outline
                      : Icons.hourglass_empty,
                  size: 18,
                ),
                _dienst.laeuft
                    ? 'MCP${_mehrere ? ' ${_profil.mcpName}' : ''} läuft (nur dieses Konto)'
                    : _sitzungen.mcpVersucht
                    ? 'MCP-Server läuft nicht'
                    : 'MCP startet nach der Anmeldung',
              ),
            ),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _anzeige(
                Icon(
                  angemeldet ? Icons.check_circle : Icons.cancel,
                  size: 18,
                  color: angemeldet ? Colors.green : Colors.red,
                ),
                angemeldet ? 'bei Moodle angemeldet' : 'nicht angemeldet',
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Einstellungen',
            onPressed: _einstellungenZeigen,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              icon: const Icon(Icons.info_outline),
              tooltip: 'Über $appName',
              onPressed: () => _einstellungenZeigen(kategorie: SettingsCategory.about),
            ),
          ),
        ],
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 460,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Notices about inserted scripts (E51): until the teacher closes
                // them, even while the log scrolls on.
                for (final notice in widget.protokoll.hinweise) _noticeCard(notice),
                // Die Auswahl gibt es nur mit mehreren Profilen; eine weitere
                // Instanz verbindet man über die Einstellungen
                // (einstellungen_dialog.dart). Bearbeiten und Löschen gibt es
                // auch mit einem Profil.
                _karte('Moodle-Profil', [
                  if (_mehrere)
                    DropdownButtonFormField<int>(
                      initialValue: _profilIndex,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Instanz'),
                      items: [
                        for (var i = 0; i < _instanzen.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: _profilEintrag(_instanzen[i]),
                          ),
                      ],
                      onChanged: _sitzungen.beschaeftigt
                          ? null
                          : (i) {
                              if (i != null) unawaited(_sitzungen.profilWaehlen(i));
                            },
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (_mehrere)
                        OutlinedButton.icon(
                          onPressed:
                              _sitzungen.beschaeftigt || widget.instanzErstellen == null
                              ? null
                              : () => _profilBearbeiten(neu: true),
                          icon: const Icon(Icons.add),
                          label: const Text('Profil hinzufügen'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _sitzungen.beschaeftigt
                            ? null
                            : () => _profilBearbeiten(),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Profil bearbeiten'),
                      ),
                    ],
                  ),
                ]),
                _karte('Moodle-Anmeldung', [
                  if (_sitzungen.meldung case final message?)
                    Padding(
                      key: _messageKey,
                      padding: const EdgeInsets.only(bottom: 12),
                      child: LoginMessageBanner(
                        message: message,
                        onClose: _sitzungen.meldungSchliessen,
                      ),
                    ),
                  TextField(
                    controller: _adresse,
                    focusNode: _adressFokus,
                    onSubmitted: (_) => _markAddress(),
                    onChanged: (v) {
                      _sitzungen.adresseGeaendert(v);
                      if (_addressChecked) _markAddress();
                    },
                    enabled: !_sitzungen.beschaeftigt && !_sitzungen.wartet && !_moodle.angemeldet,
                    decoration: InputDecoration(
                      labelText: 'Moodle-Adresse',
                      hintText: 'https://moodle.schule.example',
                      helperText: _adresse.text.trim().isEmpty ? 'Die Adresse, wie sie im Browser steht' : null,
                      errorText: _addressError,
                      errorMaxLines: 3,
                    ),
                  ),
                  if (_sitzungen.adressHinweis case final hinweis? when _addressError == null && !angemeldet)
                    Padding(
                      key: const Key('adresse-hinweis'),
                      padding: const EdgeInsets.only(top: 8),
                      child: LoginMessageBanner(message: LoginMessage.warning(hinweis)),
                    ),
                  const SizedBox(height: 8),
                  AnmeldeartBereich(
                    art: _profil.anmeldeart,
                    erkannt: _sitzungen.erkannt,
                    erkennungLaeuft: _sitzungen.erkennt,
                    gesperrt: _sitzungen.beschaeftigt || _sitzungen.wartet,
                    angemeldet: angemeldet,
                    anmeldungAufrechterhalten: _profil.anmeldungAufrechterhalten,
                    aufWechsel: _sitzungen.anmeldeartWechseln,
                    aufAufrechterhalten: _sitzungen.aufrechterhaltenAendern,
                    aufBrowserAnmelden: _sitzungen.eingerichtet && _addressUsable ? _ssoAnmeldenKlick : null,
                    aufAbbrechen: _sitzungen.ssoLaeuft ? _sitzungen.ssoAbbrechen : null,
                    passwortTeil: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                  TextField(
                    controller: _benutzer,
                    focusNode: _userFocus,
                    enabled: !_sitzungen.wartet,
                    onChanged: (v) {
                      _userError = null;
                      _sitzungen.benutzerGeaendert(v);
                    },
                    decoration: InputDecoration(
                      labelText: 'Benutzername',
                      errorText: _userError,
                    ),
                  ),
                  TextField(
                    controller: _passwort,
                    focusNode: _passwordFocus,
                    enabled: !_sitzungen.wartet,
                    obscureText: true,
                    // Was die Lehrkraft selbst tippt, gehört ihr, nicht dem Speicher.
                    onChanged: (v) {
                      _passwordError = null;
                      _sitzungen.passwortGeaendert(v);
                    },
                    decoration: InputDecoration(
                      labelText: 'Passwort',
                      errorText: _passwordError,
                      helperText: _sitzungen.passwordHint,
                      helperMaxLines: 3,
                    ),
                    onSubmitted: (_) {
                      if (_passwordLoginPossible) {
                        unawaited(_anmeldenKlick());
                      } else {
                        _markAddress();
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        onTap: _sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting
                            ? null
                            : () => _sitzungen.merkenAendern(!_sitzungen.merken),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: _sitzungen.merken,
                              // Locked like the row: a running login has already
                              // taken the value (#422).
                              onChanged: _sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting
                                  ? null
                                  : (v) => _sitzungen.merkenAendern(v ?? false),
                            ),
                            const Text('Anmeldedaten speichern'),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                      FilledButton(
                        // Erst nach „KI-Werkzeuge einrichten" (_starten).
                        onPressed: _passwordLoginPossible ? _anmeldenKlick : null,
                        child: Text(_sitzungen.beschaeftigt || _sitzungen.wartet ? 'Melde an …' : 'Anmelden'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ohne Haken bleiben Benutzername und Passwort nur im Arbeitsspeicher, solange '
                    'die App läuft -- für die automatische Neuanmeldung, wenn die Sitzung abläuft. '
                    'Mit Haken speichert die App sie nach einer erfolgreichen Anmeldung -- den '
                    'Benutzernamen in ihren Einstellungen, das Passwort '
                    '${Anmeldedaten.schutz} (${Anmeldedaten.lesbarFuer}) -- und meldet sich beim Start '
                    'selbst an. Haken weg: beides wird sofort gelöscht. Das Passwort geht nie an '
                    'die KI und in kein Protokoll.',
                    style: klein,
                  ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        // Auch bei abgelaufener SSO-Sitzung: Abmelden beendet die wartenden Aufrufe.
                        onPressed: angemeldet || _moodle.ssoAbgelaufen ? _sitzungen.abmelden : null,
                        child: const Text('Abmelden'),
                      ),
                      // Nur im Testbetrieb: Auf dem Mac ist der Debug-Bau der normale Bau.
                      if (testbetriebAktiv)
                        TextButton(
                          onPressed: angemeldet
                              ? _moodle.sitzungVerwerfen
                              : null,
                          child: const Text('Sitzung verwerfen (Test)'),
                        ),
                    ],
                  ),
                ]),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: ProtokollAnsicht(widget.protokoll)),
        ],
      ),
    );
  }

  /// Ein Profil in der Auswahl. Steht es auf „keine", also ohne Rückfrage vor
  /// Änderungen, ist die Zeile rot und sagt es: Das Feld in der Titelzeile
  /// zeigt nur die Stufe des gewählten Profils, und ein anderes, das im
  /// Hintergrund ohne Rückfrage schreiben darf, soll man nicht erst beim
  /// Wechseln entdecken (E20).
  Widget _profilEintrag(Instanz i) {
    final profil = _profilFuer(i);
    final keine = i.freigaben.stufe == Bestaetigungen.keine;
    final rot = Theme.of(context).colorScheme.error;
    return Row(
      children: [
        if (keine) ...[
          Icon(Icons.warning_amber_rounded, size: 18, color: rot),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            '${profil.name} (${profil.mcpName})'
            '${keine ? ' – Bestätigungen: keine' : ''}',
            overflow: TextOverflow.ellipsis,
            style: keine
                ? TextStyle(color: rot, fontWeight: FontWeight.bold)
                : null,
          ),
        ),
      ],
    );
  }

  /// Eine Anzeige in der Titelzeile. Der Text wird gekürzt, wenn der Platz
  /// nicht reicht, und steht dann im Tooltip.
  Widget _anzeige(Icon symbol, String text) => Tooltip(
    message: text,
    child: Chip(
      avatar: symbol,
      label: Text(text, overflow: TextOverflow.ellipsis),
    ),
  );

  Widget _noticeCard(String text) {
    final farben = Theme.of(context).colorScheme;
    return Card(
      color: farben.errorContainer,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        leading: Icon(Icons.info_outline, color: farben.onErrorContainer),
        title: Text(text, style: TextStyle(color: farben.onErrorContainer)),
        trailing: IconButton(
          icon: Icon(Icons.close, color: farben.onErrorContainer),
          tooltip: 'Hinweis schließen',
          onPressed: () => widget.protokoll.hinweisSchliessen(text),
        ),
      ),
    );
  }

  Widget _karte(String titel, List<Widget> inhalt) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titel, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...inhalt,
        ],
      ),
    ),
  );
}

/// Der Text der Anzeige eines Entwicklungs-Plugins:
/// „Entwicklungs-Plugin: A“, ohne Verbindung mit „(nicht verbunden)“.
String entwicklungsPluginText(String name, {required bool verbunden}) =>
    'Entwicklungs-Plugin: $name${verbunden ? '' : ' (nicht verbunden)'}';

/// Die Anzeige in der Titelzeile, solange ein Entwicklungs-Plugin angehängt
/// ist (plugin/entwicklung.dart), für jedes Instanzprofil, auch wenn die
/// Verbindung gerade fehlt: Die Lehrkraft soll nie übersehen, dass ein
/// Programm von außerhalb der Installation mitarbeitet. Ohne Verbindung rot.
/// Sie schrumpft mit der Titelzeile; der Tooltip sagt, was das heißt.
class EntwicklungsPluginAnzeige extends StatelessWidget {
  const EntwicklungsPluginAnzeige({
    required this.name,
    required this.verbunden,
    super.key,
  });

  final String name;
  final bool verbunden;

  @override
  Widget build(BuildContext context) {
    final farbe = Theme.of(context).colorScheme;
    final text = entwicklungsPluginText(name, verbunden: verbunden);
    final (hinten, vorn) = verbunden
        ? (farbe.tertiary, farbe.onTertiary)
        : (farbe.error, farbe.onError);
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message:
            '$text. moocp wurde mit $pluginEntwicklungSchalter gestartet und hat ein Plugin von außerhalb der '
            'Installation angehängt, in jedem Moodle-Profil. Ohne Verbindung antworten seine Werkzeuge mit einem '
            'Fehler, bis es wieder erreichbar ist.',
        child: Material(
          color: hinten,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.developer_mode, size: 18, color: vorn),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: vorn, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Der Text der Anzeige ausgefallener Plugins: „Plugin „A“ ausgefallen“,
/// bei mehreren „Plugins „A“, „B“ ausgefallen“.
String pluginAusfallText(List<String> namen) =>
    '${namen.length == 1 ? 'Plugin' : 'Plugins'} '
    '${namen.map((n) => '„$n“').join(', ')} ausgefallen';

/// Die Anzeige in der Titelzeile, sobald ein Plugin ausgefallen ist
/// (plugin/laufende_plugins.dart): rot wie die Stufe „keine“ und für jedes
/// Instanzprofil, denn ein Plugin läuft einmal je App. Sie schrumpft mit der
/// Titelzeile; der Tooltip zeigt den ganzen Text und was zu tun ist. Ohne
/// ausgefallenes Plugin zeigt sie nichts.
class PluginAusfallAnzeige extends StatelessWidget {
  const PluginAusfallAnzeige({required this.namen, super.key});

  final List<String> namen;

  @override
  Widget build(BuildContext context) {
    if (namen.isEmpty) return const SizedBox.shrink();
    final farbe = Theme.of(context).colorScheme;
    final text = pluginAusfallText(namen);
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message:
            '$text. Seine Werkzeuge antworten mit einem Fehler, bis das Plugin '
            'unter „Plugins“ oder moocp neu gestartet wird; der Grund steht im Protokoll.',
        child: Material(
          color: farbe.error,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.extension_off_outlined,
                  size: 18,
                  color: farbe.onError,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: farbe.onError,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ein Satz je Stufe, fürs Protokoll.
const _stufeKurz = {
  Bestaetigungen.keine: 'Änderungen in Moodle laufen ohne Rückfrage',
  Bestaetigungen.mittel:
      'Freigabe vor Ändern, Verschieben, Sichtbarkeit, Löschen',
  Bestaetigungen.alle:
      'Freigabe vor jedem Schreibvorgang, auch verborgen Angelegtem',
};

/// Das Feld in der Titelzeile: welche Bestätigungen die Lehrkraft vor
/// Änderungen in Moodle will. Bei „keine" ist das ganze Feld in Warnfarbe --
/// abgeschaltete Rückfragen sollen man im Vorbeigehen sehen.
class BestaetigungenFeld extends StatelessWidget {
  const BestaetigungenFeld({
    required this.stufe,
    required this.aendern,
    super.key,
  });

  final Bestaetigungen stufe;
  final Future<void> Function(Bestaetigungen) aendern;

  @override
  Widget build(BuildContext context) {
    final warnung = stufe == Bestaetigungen.keine;
    final farbe = Theme.of(context).colorScheme;
    final vorn = warnung ? farbe.onError : farbe.onSurface;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Material(
        color: warnung ? farbe.error : farbe.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: warnung ? farbe.error : farbe.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<Bestaetigungen>(
              value: stufe,
              isDense: true,
              // Ohne feste Zeilenhöhe: Die Einträge im Menü sind zweizeilig
              // (Name und Kurztext) und passen nicht in die Vorgabe von 48.
              itemHeight: null,
              borderRadius: BorderRadius.circular(8),
              focusColor: Colors.transparent,
              iconEnabledColor: vorn,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: vorn),
              // Im geöffneten Menü steht jede Stufe mit ihrem Kurztext; im Feld
              // selbst ist nur Platz für ihren Namen.
              selectedItemBuilder: (_) => [
                for (final x in Bestaetigungen.values)
                  Row(
                    children: [
                      if (x == Bestaetigungen.keine) ...[
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: vorn,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        'Bestätigungen: ${x.text}',
                        style: TextStyle(
                          color: vorn,
                          fontWeight: x == Bestaetigungen.keine
                              ? FontWeight.bold
                              : null,
                        ),
                      ),
                    ],
                  ),
              ],
              items: [
                for (final x in Bestaetigungen.values)
                  DropdownMenuItem(
                    value: x,
                    child: SizedBox(
                      width: 320,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            x.text,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: x == Bestaetigungen.keine
                                  ? farbe.error
                                  : null,
                            ),
                          ),
                          Text(
                            _stufeKurz[x]!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              onChanged: (x) {
                if (x != null) aendern(x);
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Der Hilfe-Dialog hinter dem Fragezeichen neben dem Feld.
Future<void> bestaetigungenHilfe(
  BuildContext context, {
  String? profilname,
  String? mcpName,
}) => showDialog<void>(
  context: context,
  builder: (context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final farbe = Theme.of(context).colorScheme;
    Widget stufe(String name, Color? ton, String was, String wofuer) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: ton),
          ),
          const SizedBox(height: 2),
          Text(was),
          const SizedBox(height: 2),
          Text(wofuer, style: klein),
        ],
      ),
    );
    return AlertDialog(
      title: Text(
        profilname == null
            ? 'Bestätigungen vor Änderungen'
            : '$profilname ($mcpName) — Bestätigungen vor Änderungen',
      ),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bevor die App etwas in Moodle schreibt, zeigt sie Ihnen in einem Fenster, was '
                'geschieht -- mit Kurs, Namen und, wo es Text gibt, einem Vergleich vorher/nachher. '
                'Hier stellen Sie ein, wie oft das sein soll. Ohne Entscheidung innerhalb von '
                '30 Minuten geschieht nichts.',
                style: klein,
              ),
              const Divider(height: 28),
              stufe(
                'alle',
                null,
                'Jeder Vorgang, der in Moodle etwas schreibt, wird gezeigt -- auch verborgen '
                    'Angelegtes und was die KI gleich danach hineinschreibt, Kopien, neue Fragenkategorien '
                    'und importierte Fragen.',
                'Für den Anfang, solange Sie sehen wollen, was die KI tut. Rechnen Sie mit vielen '
                    'Fenstern: Eine Lernsituation mit zwölf Blättern bedeutet zwölf Bestätigungen.',
              ),
              stufe(
                'mittel',
                null,
                'Gezeigt wird, was Bestehendes anfasst oder sofort für Lernende sichtbar wird: '
                    'Ändern, Verschieben, Sichtbarkeit, Löschen, sichtbar Anlegen.',
                'Die Voreinstellung. Neues entsteht verborgen und ohne Rückfrage, ebenso was die KI '
                    'gleich danach hineinschreibt, etwa die Spalten eines neuen Boards -- sehen kann es '
                    'nur, wer den Kurs bearbeiten darf, und sichtbar wird es erst mit Ihrer Freigabe.',
              ),
              stufe(
                'keine',
                farbe.error,
                'Schreibfreigaben entfallen, auch beim Löschen einzelner Objekte. Fachliche Karten-Zuordnungen und '
                    'das Ersetzen eines Kurses durch eine Wiederherstellung (es löscht alle Inhalte) brauchen '
                    'weiterhin Ihre Entscheidung.',
                'Nur für den Fall, dass Sie sich sicher sind und zügig arbeiten wollen. Das Feld ist '
                    'dann rot. Was bleibt: Die KI kommt an keine Daten von Lernenden, nennt vor jedem '
                    'Verschieben, Verbergen und Löschen den Namen, wie er jetzt in Moodle steht, und '
                    'bricht ab, wenn er nicht passt. Jeder Vorgang steht im Protokoll. Die Freigabe je '
                    'Bildschirmfoto bleibt in jedem Fall: Sie entscheidet nicht über eine Änderung, '
                    'sondern darüber, welches Bild aus Ihrem Kurs an die KI geht.',
              ),
              const Divider(height: 28),
              Text(
                'Die Einstellung bleibt über einen Neustart hinweg. Die KI kann sie nicht ändern und '
                'erfährt nur, welche gilt -- damit sie keine Rückfrage ankündigt, die nicht kommt.',
                style: klein,
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Schließen'),
        ),
      ],
    );
  },
);

/// Zeigt die offene Freigabeanfrage als Dialog, immer genau einen. Die
/// Entscheidung geht an das wartende Werkzeug; beantwortet die App die Anfrage
/// selbst (Frist, Abbruch), schließt sich der Dialog, und die nächste
/// wartende Anfrage öffnet ihren.
class FreigabeDialoge extends StatefulWidget {
  const FreigabeDialoge({
    super.key,
    required this.freigaben,
    required this.nachVorn,
    required this.child,
    this.profilname,
    this.mcpName,
  });
  final Freigaben freigaben;

  /// Profilname und MCP-Name im Dialog, nur mit mehreren Profilen; sonst null,
  /// und der Dialog nennt kein Profil.
  final String? profilname;
  final String? mcpName;

  /// Nach vorn und dort bleiben, solange ein Dialog offen ist -- ein Dialog
  /// hinter anderen Fenstern wird übersehen, und dann läuft nur die Frist ab.
  final Future<void> Function(bool an) nachVorn;

  final Widget child;

  @override
  State<FreigabeDialoge> createState() => _FreigabeDialogeState();
}

class _FreigabeDialogeState extends State<FreigabeDialoge> {
  FreigabeAnfrage? _gezeigt;
  Route<bool>? _dialog;

  @override
  void initState() {
    super.initState();
    widget.freigaben.addListener(_zeigen);
  }

  @override
  void didUpdateWidget(covariant FreigabeDialoge oldWidget) {
    super.didUpdateWidget(oldWidget);
    final freigabenGewechselt = oldWidget.freigaben != widget.freigaben;
    final profilGewechselt =
        oldWidget.profilname != widget.profilname ||
        oldWidget.mcpName != widget.mcpName;
    if (!freigabenGewechselt && !profilGewechselt) return;
    if (freigabenGewechselt) {
      oldWidget.freigaben.removeListener(_zeigen);
      widget.freigaben.addListener(_zeigen);
    }
    _gezeigt = null;
    final alt = _dialog;
    _dialog = null;
    if (alt != null && alt.isActive) {
      alt.navigator!.removeRoute(alt);
      widget.nachVorn(false);
    }
    _zeigen();
  }

  @override
  void dispose() {
    widget.freigaben.removeListener(_zeigen);
    super.dispose();
  }

  void _zeigen() {
    final a = widget.freigaben.aktuell;
    if (identical(a, _gezeigt)) return;
    // Die App hat die gezeigte Anfrage selbst beantwortet: genau deren Dialog
    // schließen. Ein pop() träfe, was gerade oben liegt, oder bliebe ganz
    // aus, wenn sich darüber inzwischen etwas geändert hat -- und die nächste
    // Anfrage kommt im selben Zug.
    final alt = _dialog;
    _gezeigt = null;
    _dialog = null;
    if (alt != null && alt.isActive) alt.navigator!.removeRoute(alt);
    if (a == null || !mounted) {
      if (alt != null) widget.nachVorn(false);
      return;
    }
    _gezeigt = a;
    // Eine Übergabe kommt nach vorn, bleibt aber nicht oben: Die Lehrkraft
    // speichert dabei im Browser, und der muss über die App können.
    widget.nachVorn(true).then((_) {
      if (a.uebergabe && identical(_gezeigt, a)) widget.nachVorn(false);
    });
    // Eine eigene Route statt showDialog, damit sich genau sie wieder
    // entfernen lässt; eingestellt wie bei showDialog.
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<bool>(
      context: context,
      builder: (_) => FreigabeDialog(
        a,
        widget.freigaben,
        profilname: widget.profilname,
        mcpName: widget.mcpName,
      ),
      barrierDismissible: false,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    );
    _dialog = route;
    navigator.push(route).then((ja) {
      // Oben entfernt: Die Anfrage ist schon beantwortet.
      if (!identical(_dialog, route)) return;
      _gezeigt = null;
      _dialog = null;
      widget.nachVorn(false);
      if (identical(widget.freigaben.aktuell, a)) {
        widget.freigaben.entscheiden(ja ?? false);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class FreigabeDialog extends StatefulWidget {
  const FreigabeDialog(
    this.anfrage,
    this.freigaben, {
    this.profilname,
    this.mcpName,
    this.browser = imBrowserOeffnen,
    this.dateimanager = imDateimanagerOeffnen,
    this.zwischenablage = alsHtmlKopieren,
    super.key,
  });
  final FreigabeAnfrage anfrage;

  /// Profilname und MCP-Name unter dem Titel, nur mit mehreren Profilen.
  final String? profilname;
  final String? mcpName;

  /// Für die Frist und den Zähler der wartenden Anfragen, der sich ändert,
  /// während der Dialog offen ist.
  final Freigaben freigaben;

  /// Öffnen [FreigabeAnfrage.oeffnen] und [FreigabeAnfrage.ordner] und
  /// kopieren; im Test ersetzt.
  final Future<void> Function(Uri) browser;
  final Future<void> Function(String) dateimanager;
  final Future<void> Function(String) zwischenablage;

  @override
  State<FreigabeDialog> createState() => _FreigabeDialogState();
}

/// Die Übergabe (Knöpfe zum Öffnen und Kopieren) sieht anders aus als eine
/// Freigabe: Sie kommt oft direkt nach „Änderung speichern?", an derselben
/// Stelle, und ein Blick genügte sonst, um den Abschlussknopf für „Speichern"
/// zu halten -- die App läse dann zurück, obwohl niemand gespeichert hat.
/// Deshalb ein farbiges Band, nummerierte Schritte mit Haken, ein Knopf in
/// eigener Farbe, und der erst, wenn jedes Feld kopiert und jede Einstellung
/// abgehakt ist -- ohne das kann niemand im Browser den neuen Stand
/// gespeichert haben.
///
/// Die Schritte gehen der Reihe nach, jeder gibt den nächsten frei: Wer erst
/// einfügt und dann eine neue Datei hineinzieht, hat sie doppelt im Text
/// (gemessen); hineingezogen vor dem Einfügen ersetzt das Einfügen sie.
/// Beim zweiten Blick (schritteVerlangt aus) ist alles frei.
class _FreigabeDialogState extends State<FreigabeDialog> {
  FreigabeAnfrage get anfrage => widget.anfrage;
  Freigaben get freigaben => widget.freigaben;
  String? get profilname => widget.profilname;
  String? get mcpName => widget.mcpName;

  bool _geoeffnet = false;
  bool _ordnerOffen = false;
  final _kopiert = <String>{};
  final _abgehakt = <int>{};

  /// Scroll the operations list and the facts of moocp of a collective
  /// approval (FreigabeAnfrage.operations).
  final _operationsScroll = ScrollController();
  final _factsScroll = ScrollController();

  /// Whether the list of operations of a collective approval has been scrolled
  /// to its end once (or fits without scrolling): "Freigeben" waits for it, so
  /// no operation is approved unseen.
  bool _listEnd = false;

  void _noteListMetrics(ScrollMetrics m) {
    if (_listEnd || m.extentAfter > 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_listEnd) setState(() => _listEnd = true);
    });
  }

  @override
  void dispose() {
    _operationsScroll.dispose();
    _factsScroll.dispose();
    super.dispose();
  }

  /// Die Nummern der Schritte: Formular, Ordner, Abhaken, Kopieren,
  /// Speichern -- je nachdem, welche es gibt.
  ({int ordner, int abhaken, int kopieren, int speichern}) get _nr {
    final ordner = (anfrage.oeffnen != null ? 1 : 0) + 1;
    final abhaken = ordner + (anfrage.ordner != null ? 1 : 0);
    final kopieren = abhaken + anfrage.abhaken.length;
    return (
      ordner: ordner,
      abhaken: abhaken,
      kopieren: kopieren,
      speichern: kopieren + anfrage.kopieren.length,
    );
  }

  bool get _ordnerFrei =>
      !anfrage.schritteVerlangt || anfrage.oeffnen == null || _geoeffnet;
  double _schrift(BuildContext context) => MediaQuery.textScalerOf(context).scale(1);

  bool get _abhakenFrei =>
      _ordnerFrei &&
      (!anfrage.schritteVerlangt || anfrage.ordner == null || _ordnerOffen);
  bool get _kopierenFrei =>
      _abhakenFrei &&
      (!anfrage.schritteVerlangt || _abgehakt.length == anfrage.abhaken.length);
  bool get _allesGetan =>
      _kopierenFrei &&
      (!anfrage.schritteVerlangt ||
          anfrage.kopieren.every((k) => _kopiert.contains(k.$1)));

  /// Was von der Frist bleibt: Sie läuft ab der Anfrage, und wer gewartet
  /// hat, hat weniger. Ohne [FreigabeAnfrage.ablauf] (nicht über
  /// Freigaben.anfragen gestellt, etwa im Bild fürs Handbuch) die volle.
  String _restfrist() {
    final rest = anfrage.ablauf?.difference(DateTime.now()) ?? freigaben.frist;
    final minuten = (rest.inSeconds / 60).round();
    return minuten <= 1 ? 'einer Minute' : '$minuten Minuten';
  }

  @override
  Widget build(BuildContext context) {
    // Die Datenschutzwarnung sieht anders aus als jede Freigabe und hat
    // eigene Knöpfe (datenschutz_dialog.dart); sonst gilt hier dasselbe.
    if (anfrage.datenschutz != null) {
      return DatenschutzwarnungDialog(anfrage, freigaben, profilname: profilname, mcpName: mcpName);
    }
    // Ebenso die Codewarnung (E43): rot, mit den Befunden und der Begründung.
    if (anfrage.codewarnung != null) {
      return CodewarnungDialog(anfrage, freigaben, profilname: profilname, mcpName: mcpName);
    }
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12);
    Widget zeile(Zeile z) {
      final (zeichen, farbe) = switch (z.art) {
        ZeilenArt.weg => ('− ', const Color(0x33E53935)),
        ZeilenArt.neu => ('+ ', const Color(0x3343A047)),
        ZeilenArt.gleich => ('  ', Colors.transparent),
        ZeilenArt.ausgelassen => ('  ', Colors.transparent),
      };
      return Container(
        color: farbe,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(
          '$zeichen${z.text}',
          style: z.art == ZeilenArt.ausgelassen
              ? mono.copyWith(fontStyle: FontStyle.italic, color: Colors.grey)
              : mono,
        ),
      );
    }

    final summary = CollectiveSummary(anfrage.operations);
    final listOk = anfrage.operations.isEmpty || _listEnd;
    final scrollAll = anfrage.operations.isNotEmpty;
    // A list that fits sends no scroll notification worth waiting for: look
    // once it is laid out.
    if (!listOk) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_listEnd &&
            _operationsScroll.hasClients &&
            _operationsScroll.position.maxScrollExtent <= 1) {
          setState(() => _listEnd = true);
        }
      });
    }
    final gross =
        anfrage.vergleich.isNotEmpty ||
        anfrage.bilder.isNotEmpty ||
        anfrage.links.isNotEmpty ||
        anfrage.operations.isNotEmpty;
    final knoepfe = anfrage.uebergabe;
    // Ohne Zeilenvergleich und Bilder gehört der Platz den Verweisen: Punkte
    // und Verweise scrollen zusammen, die Bestätigung darunter bleibt stehen.
    final linksFuellen =
        anfrage.links.isNotEmpty &&
        !knoepfe &&
        anfrage.vergleich.isEmpty &&
        anfrage.bilder.isEmpty;
    // Eine Bestätigung außerhalb der Übergabe (etwa vor dem Löschen eines
    // ganzen Kurses): Der Abschlussknopf geht erst, wenn jede abgehakt ist.
    final bestaetigen = !knoepfe && anfrage.abhaken.isNotEmpty;
    const orange = Color(0xFFE65100);
    const rot = Color(0xFFB71C1C);
    Widget linkGruppe(FreigabeLinkGruppe g) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (g.warnung) ...[
                const Icon(Icons.warning_amber_rounded, color: rot, size: 20),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  g.titel,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: g.warnung ? rot : null,
                  ),
                ),
              ),
            ],
          ),
          for (final l in g.links)
            InkWell(
              onTap: () => widget.browser(l.adresse),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Icon(Icons.open_in_new, size: 14),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: l.text,
                              style: TextStyle(
                                decoration: TextDecoration.underline,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                            if (l.warnung != null)
                              TextSpan(
                                text: '  –  ${l.warnung}',
                                style: const TextStyle(color: rot),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    Widget schritt(int n, Widget inhalt, {bool? getan}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: getan == true
                ? const Icon(Icons.check_circle, color: Colors.green, size: 20)
                : Text(
                    '$n.',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
          Flexible(child: inhalt),
        ],
      ),
    );
    Widget punkteUndLinks() {
      final inhalt = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in anfrage.punkte) Text('•  $p'),
          for (final g in anfrage.links) linkGruppe(g),
        ],
      );
      if (anfrage.operations.isEmpty) {
        return SingleChildScrollView(child: inhalt);
      }
      // Collective approval: the facts of moocp are many lines in a small box,
      // so the scrollbar stays visible and shows that there is more.
      return Scrollbar(
        controller: _factsScroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _factsScroll,
          padding: const EdgeInsets.only(right: 12),
          child: inhalt,
        ),
      );
    }
    // Die Haken zum Bestätigen; jeder bleibt anklickbar, solange der Bereich scrollt.
    // Material statt DecoratedBox: Ein Hintergrund zwischen Material und ListTile
    // verdeckte dessen Tintenwirkung (Flutter weist darauf hin).
    Widget tickBox() => Material(
      color: const Color(0x14B71C1C),
      shape: const RoundedRectangleBorder(side: BorderSide(color: rot)),
      child: Column(
        children: [
          for (final (i, text) in anfrage.abhaken.indexed)
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _abgehakt.contains(i),
              title: Text(
                text,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onChanged: !_abhakenFrei
                  ? null
                  : (an) => setState(
                      () => an == true ? _abgehakt.add(i) : _abgehakt.remove(i),
                    ),
            ),
        ],
      ),
    );
    // Entschieden wird nur mit der Maus (nur_maus.dart).
    return NurMaus(
      child: AlertDialog(
        backgroundColor: knoepfe ? const Color(0xFFFFF3E0) : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            knoepfe
                ? Row(
                    children: [
                      const Icon(Icons.front_hand, color: orange, size: 32),
                      const SizedBox(width: 12),
                      Expanded(child: Text(anfrage.titel)),
                    ],
                  )
                : Text(anfrage.titel),
            if (profilname != null)
              Text(
                '$profilname ($mcpName)',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            // Ruft ein Plugin ein eingebautes Werkzeug auf, sieht die
            // Lehrkraft hier, dass nicht die KI direkt fragt (E35).
            if (anfrage.aufrufer case final aufrufer?)
              Row(
                children: [
                  const Icon(Icons.extension, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Aufgerufen vom $aufrufer, nicht direkt von der KI',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
          ],
        ),
        // Der kleine Dialog braucht Platz für eine volle Liste, den Satz zur
        // Frist und den Zähler darunter, auch bei 125 % Schriftgröße
        // (freigabe_test.dart); die großen fangen den Zähler im Zeilenvergleich
        // oder in den Bildern auf.
        content: SizedBox(
          width: gross || knoepfe ? 900 : 620,
          // Die Übergabe kommt nur bei geändertem Text, also immer mit
          // Zeilenvergleich; der gibt den Schritten Platz ab.
          // Mit Haken (ohne Übergabe) bekommt der Inhalt die volle Höhe, die das
          // Fenster hergibt (SizedBox wird auf den freien Platz gekürzt): Punkte
          // und Haken scrollen in einem eigenen Bereich über den Knöpfen.
          height: anfrage.bilder.isNotEmpty
              ? 680
              : gross || knoepfe || bestaetigen
              ? 560
              : anfrage.vomPlugin != null
              ? 360
              // Eine Bestätigung zum Abhaken (mehrzeilig, fett) unter den Punkten braucht
              // ihren Platz zusätzlich, auch bei größerer Schrift, sonst läuft der Dialog
              // unten über.
              : bestaetigen
              ? (264 + 110 * anfrage.abhaken.length * _schrift(context) * _schrift(context))
                    .clamp(264, 720)
                    .toDouble()
              : 264,
          // A collective approval has more parts than a large text size and a
          // small window leave room for: its content scrolls as a whole, and
          // the list of operations and the facts keep a fixed height inside.
          child: _ScrollIf(
            scrollAll,
            Column(
            mainAxisSize: scrollAll ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Collective approval: how uniform the list is, worked out by
              // moocp itself and visible without scrolling.
              if (anfrage.operations.isNotEmpty) ...[
                Semantics(
                  container: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.fact_check_outlined, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'moocp: ${summary.line}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (anfrage.grund != null) ...[
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: 'Wozu: ',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      TextSpan(text: anfrage.grund),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              // Bittet ein Plugin um eine Freigabe, stammen Titel und Text von
              // ihm: als reiner Text gezeigt und als ungeprüft gekennzeichnet,
              // damit die Lehrkraft sie nicht für eine Übersicht von moocp hält.
              if (anfrage.vomPlugin case final text?) ...[
                Text(
                  'Titel und Beschreibung stammen vom ${anfrage.aufrufer ?? 'Plugin'}; moocp hat sie nicht geprüft:',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                _RoomFor(
                  scrollAll,
                  140,
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black26),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: Text(text),
                    ),
                  ),
                  flexible: true,
                ),
                const SizedBox(height: 8),
              ],
              // Collective approval of a plugin (E45): one row per write
              // operation, the number in a column of fixed width. What moocp
              // worked out itself ("moocp: POST …", "moocp: Felder: …") stands
              // above the line of the plugin, which sits indented on its own
              // background ("Plugin: …"), so a line break in the plugin's text
              // never looks like another line of moocp. A row whose address or
              // field names differ from the most frequent combination says so
              // in words ("weicht ab") and in bold, not by colour alone. The
              // list scrolls for itself, so the facts of moocp below stay in
              // view.
              if (anfrage.operations.isNotEmpty) ...[
                Text(
                  'Adresse und Felder: von moocp ermittelt. '
                  '${anfrage.operations.length == 1 ? 'Zeile' : 'Zeilen'}: '
                  '${anfrage.aufrufer ?? 'Plugin'}, ungeprüft.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                _RoomFor(
                  scrollAll,
                  300,
                  flex: 2,
                  Semantics(
                    label: anfrage.operations.length == 1
                        ? 'Liste mit 1 Vorgang'
                        : 'Liste der ${anfrage.operations.length} Vorgänge',
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black26),
                      ),
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (n) {
                          _noteListMetrics(n.metrics);
                          return false;
                        },
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            _noteListMetrics(n.metrics);
                            return false;
                          },
                          child: Scrollbar(
                            controller: _operationsScroll,
                            thumbVisibility: true,
                            child: ListView.builder(
                              controller: _operationsScroll,
                              padding: const EdgeInsets.all(8),
                              itemCount: anfrage.operations.length,
                              itemBuilder: (_, i) =>
                                  _OperationRow(anfrage.operations[i], i, summary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              // Bei einer Freigabe über viele Objekte (etwa mehrere Aktivitäten)
              // viele Punkte: Sie scrollen für sich,
              // damit der Zeilenvergleich darunter sichtbar bleibt.
              if (bestaetigen && anfrage.links.isEmpty)
                // Punkte, Moodles Text und alle Haken scrollen zusammen; die
                // Knöpfe darunter liegen nie darüber, und jeder Haken bleibt
                // erreichbar, wie viele es auch sind.
                Expanded(
                  flex: anfrage.vergleich.isEmpty && anfrage.bilder.isEmpty
                      ? 1
                      : 2,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final p in anfrage.punkte) Text('•  $p'),
                        const SizedBox(height: 8),
                        tickBox(),
                      ],
                    ),
                  ),
                )
              else if (linksFuellen)
                Expanded(child: punkteUndLinks())
              else if (anfrage.operations.isNotEmpty)
                // Takes what the list of operations leaves (a third of the
                // room at most) and scrolls for itself; no fixed height, so
                // nothing overflows at large text sizes.
                _RoomFor(scrollAll, 140, punkteUndLinks(), flexible: true)
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: knoepfe
                        ? 72
                        : gross
                        ? 200
                        : 180,
                  ),
                  child: punkteUndLinks(),
                ),
              // Mit Verweisen stehen die Haken darunter, scrollen aber für sich,
              // wenn es viele sind.
              if (bestaetigen && anfrage.links.isNotEmpty) ...[
                const SizedBox(height: 8),
                Flexible(child: SingleChildScrollView(child: tickBox())),
              ],
              if (knoepfe) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  color: orange,
                  child: Text(
                    'Jetzt sind Sie dran: Die App kann hier nicht selbst speichern.'
                    '${anfrage.schritteVerlangt ? ' Der Reihe nach: Jeder Schritt gibt den nächsten frei.' : ''}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Die Schritte scrollen für sich, wenn der Platz nicht reicht
                // (125 % Schrift, viele Felder); der Zeilenvergleich bleibt sichtbar.
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (anfrage.oeffnen != null)
                          schritt(
                            1,
                            getan: _geoeffnet,
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.open_in_new, size: 18),
                                label: const Text('Formular in Moodle öffnen'),
                                onPressed: () {
                                  widget.browser(anfrage.oeffnen!);
                                  setState(() => _geoeffnet = true);
                                },
                              ),
                            ),
                          ),
                        // Neue Dateien zuerst: Hineingezogen legt Moodle sie unter
                        // ihrem Namen ab (gemessen), und der eingefügte Inhalt
                        // findet sie danach.
                        if (anfrage.ordner != null)
                          schritt(
                            _nr.ordner,
                            getan: _ordnerOffen,
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.folder_open, size: 18),
                                label: const Text(
                                  'Ordner mit den neuen Dateien öffnen',
                                ),
                                onPressed: !_ordnerFrei
                                    ? null
                                    : () {
                                        widget.dateimanager(anfrage.ordner!);
                                        setState(() => _ordnerOffen = true);
                                      },
                              ),
                            ),
                          ),
                        for (final (i, text) in anfrage.abhaken.indexed)
                          schritt(
                            _nr.abhaken + i,
                            getan: _abgehakt.contains(i),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _abgehakt.contains(i),
                              title: Text(text),
                              onChanged: !_abhakenFrei
                                  ? null
                                  : (an) => setState(
                                      () => an == true
                                          ? _abgehakt.add(i)
                                          : _abgehakt.remove(i),
                                    ),
                            ),
                          ),
                        for (final (i, (beschriftung, text))
                            in anfrage.kopieren.indexed)
                          schritt(
                            _nr.kopieren + i,
                            getan: _kopiert.contains(beschriftung),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.content_copy, size: 18),
                                label: Text(
                                  '„$beschriftung" kopieren, im Editor dieses Feldes alles markieren '
                                  '($_strg+A) und einfügen ($_strg+V)'
                                  '${anfrage.ordner != null ? ' -- das ersetzt auch das Hineingezogene' : ''}',
                                ),
                                onPressed: !_kopierenFrei
                                    ? null
                                    : () async {
                                        try {
                                          await widget.zwischenablage(text);
                                        } finally {
                                          if (mounted) {
                                            setState(
                                              () => _kopiert.add(beschriftung),
                                            );
                                          }
                                        }
                                      },
                              ),
                            ),
                          ),
                        schritt(
                          _nr.speichern,
                          const Text(
                            'Im Browser speichern; fragt der Schutzdienst, bestätigen.',
                          ),
                        ),
                        schritt(
                          _nr.speichern + 1,
                          Text('Erst dann hier „${anfrage.knopf}".'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (anfrage.vergleich.isNotEmpty) ...[
                Text(
                  'Quelltext, vorher (−) und nachher (+):',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black12),
                    ),
                    child: SelectionArea(
                      child: ListView(
                        children: [for (final z in anfrage.vergleich) zeile(z)],
                      ),
                    ),
                  ),
                ),
              ] else if (anfrage.bilder.isNotEmpty) ...[
                Text(
                  'Genau diese Bilder gehen weiter:',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black12),
                    ),
                    child: ListView(
                      children: [
                        for (final b in anfrage.bilder)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Image.memory(b, fit: BoxFit.fitWidth),
                          ),
                      ],
                    ),
                  ),
                ),
              ] else if (!linksFuellen &&
                  !scrollAll &&
                  !(bestaetigen && anfrage.links.isEmpty))
                const Spacer(),
              const SizedBox(height: 8),
              Text(
                'Ohne Entscheidung innerhalb von ${_restfrist()} ${anfrage.ohneEntscheidung}.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              // Nach der Entscheidung kommt der nächste Dialog -- die Lehrkraft
              // soll das vorher wissen, nicht erst überrascht werden.
              ListenableBuilder(
                listenable: freigaben,
                builder: (context, _) => switch (freigaben.wartend) {
                  0 => const SizedBox.shrink(),
                  final n => Text(
                    n == 1
                        ? '1 weitere Anfrage wartet.'
                        : '$n weitere Anfragen warten.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                },
              ),
            ],
          ),
          ),
        ),
        actions: [
          // Die Knöpfe nehmen erst nach der Sperrzeit etwas an (siehe Sperrzeit).
          Sperrzeit(
            builder: (bereit) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Says why the button is locked, for the eyes and for screen
                // readers alike; beside the buttons, so it takes no height.
                if (!listOk)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          '„${anfrage.knopf}“ erst nach dem Ende der Liste.',
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
                OutlinedButton(
                  onPressed: bereit
                      ? () => Navigator.of(context).pop(false)
                      : null,
                  child: Text(anfrage.ablehnen),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: listOk
                      ? ''
                      : 'Erst die Liste bis zum Ende scrollen.',
                  child: FilledButton(
                    style: knoepfe
                        ? FilledButton.styleFrom(backgroundColor: orange)
                        : null,
                    onPressed:
                        bereit &&
                            listOk &&
                            (!(knoepfe || bestaetigen) || _allesGetan)
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    child: Text(anfrage.knopf),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Die Taste, die auf dieser Plattform kopiert und einfügt, für die Schritte
/// der Übergabe.
String get _strg => Platform.isMacOS ? 'Cmd' : 'Strg';

/// Öffnet eine Seite in Moodle im Standardbrowser -- dort ist die Lehrkraft
/// selbst angemeldet; die Sitzung der App geht nicht mit. Nur https: Die
/// Adresse geht an die Shell des Systems, und die führte anderes auch aus.
/// Plattformverzweigung am Rand (E29).
Future<void> imBrowserOeffnen(Uri adresse) async {
  if (adresse.scheme != 'https') return;
  final (programm, argumente) = Platform.isWindows
      ? ('rundll32', ['url.dll,FileProtocolHandler', adresse.toString()])
      : Platform.isMacOS
      ? ('open', [adresse.toString()])
      : ('xdg-open', [adresse.toString()]);
  await prozessStarten(programm, argumente, modus: ProcessStartMode.detached);
}

/// Öffnet einen Ordner im Dateimanager (Explorer, Finder), damit die
/// Lehrkraft Dateien daraus in den Editor im Browser zieht. Nur ein
/// vorhandener Ordner.
Future<void> imDateimanagerOeffnen(String ordner) async {
  if (!Directory(ordner).existsSync()) return;
  final programm = Platform.isWindows
      ? 'explorer'
      : Platform.isMacOS
      ? 'open'
      : 'xdg-open';
  await prozessStarten(programm, [ordner], modus: ProcessStartMode.detached);
}

/// Das Protokoll im Fenster, der neueste Eintrag unten. Steht die Liste ganz
/// unten, folgt sie neuen Einträgen; wer hochscrollt, hält sie an, bis er
/// wieder ganz unten ist.
class ProtokollAnsicht extends StatefulWidget {
  const ProtokollAnsicht(this.protokoll, {super.key});
  final Protokoll protokoll;

  @override
  State<ProtokollAnsicht> createState() => _ProtokollAnsichtState();
}

class _ProtokollAnsichtState extends State<ProtokollAnsicht> {
  static const _symbole = {
    Art.werkzeug: (Icons.smart_toy_outlined, Colors.indigo),
    Art.moodle: (Icons.public, Colors.blueGrey),
    Art.schreiben: (Icons.edit_note, Colors.deepPurple),
    Art.anmeldung: (Icons.key, Colors.teal),
    Art.gesperrt: (Icons.block, Colors.red),
    Art.fehler: (Icons.error_outline, Colors.orange),
    Art.info: (Icons.info_outline, Colors.grey),
  };

  String _zeit(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  final _scroll = ScrollController();

  // Ob die Liste folgt, ändert sich mit jeder Bewegung (Mausrad,
  // Scrollbalken, Ziehen, eigener Sprung ans Ende). Ein neuer Eintrag ist
  // keine Bewegung: Er verschiebt nur das Ende, und die Liste folgt weiter.
  bool _folgen = true;

  bool get _unten =>
      _scroll.position.pixels >= _scroll.position.maxScrollExtent - 1;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _folgen = _unten);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Kommt nach dem Bild, in dem sich Länge oder Höhe der Liste geändert
  // haben (neuer Eintrag, Leeren, Fenstergröße). Die Länge ist nur geschätzt,
  // solange nicht alle Einträge gebaut sind; landet der Sprung zu früh, kommt
  // die nächste Meldung und springt weiter.
  bool _groesseGeaendert(ScrollMetricsNotification _) {
    if (!_scroll.hasClients) return false;
    if (_unten) {
      _folgen = true;
    } else if (_folgen) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              // Die Spalte hat nur, was neben den festen 460 px der linken
              // bleibt: Bei schmalem Fenster kürzt sich die Überschrift, der
              // Knopf „Leeren“ bleibt ganz.
              Expanded(
                child: Text(
                  'Protokoll',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: widget.protokoll.leeren,
                child: const Text('Leeren'),
              ),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _groesseGeaendert,
            child: ListenableBuilder(
              listenable: widget.protokoll,
              builder: (context, _) {
                final e = widget.protokoll.eintraege;
                return ListView.builder(
                  controller: _scroll,
                  itemCount: e.length,
                  itemBuilder: (context, i) {
                    final x = e[i];
                    final (symbol, farbe) = _symbole[x.art]!;
                    return ListTile(
                      dense: true,
                      leading: Icon(symbol, color: farbe, size: 18),
                      title: SelectableText(
                        x.text,
                        style: const TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: 12.5,
                        ),
                      ),
                      trailing: Text(
                        _zeit(x.zeit),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// [child] scrolling as a whole when [scroll], else as it is.
class _ScrollIf extends StatelessWidget {
  const _ScrollIf(this.scroll, this.child);
  final bool scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      scroll ? SingleChildScrollView(child: child) : child;
}

  /// A part of the content column: with [scroll] (the column is unbounded)
  /// [height] tall at most, else it takes the room it is given ([flexible]
  /// shrinks to its content, otherwise it fills its share of [flex]).
class _RoomFor extends StatelessWidget {
  const _RoomFor(
    this.scroll,
    this.height,
    this.child, {
    this.flexible = false,
    this.flex = 1,
  });
  final bool scroll;
  final double height;
  final Widget child;
  final bool flexible;
  final int flex;

  @override
  Widget build(BuildContext context) {
    if (scroll) {
      return flexible
          ? ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height),
              child: child,
            )
          : SizedBox(height: height, child: child);
    }
    return flexible
        ? Flexible(flex: flex, child: child)
        : Expanded(flex: flex, child: child);
  }
}

  /// One row of the list of a collective approval (see build).
class _OperationRow extends StatelessWidget {
  const _OperationRow(this.o, this.i, this.summary);
  final ApprovalOperation o;
  final int i;
  final CollectiveSummary summary;

  @override
  Widget build(BuildContext context) {
    final deviation = summary.deviations[i];
    final bold = const TextStyle(
      fontFamily: 'Consolas',
      fontWeight: FontWeight.bold,
    );
    return Semantics(
      container: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.all(4),
        decoration: deviation == null
            ? null
            : BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.18),
                border: Border.all(color: Colors.orange.shade800, width: 1.5),
              ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 44 * MediaQuery.textScalerOf(context).scale(1),
              child: Text(
                '${i + 1}.',
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (deviation != null)
                    Semantics(
                      container: true,
                      label:
                          'Vorgang ${i + 1} weicht vom häufigsten ab: $deviation',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber, size: 16),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'weicht ab ($deviation)',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Text('moocp: ${o.address}', style: bold),
                  Text(
                    'moocp: Felder: ${o.fields.isEmpty ? 'keine' : o.fields.join(', ')}',
                    style: bold,
                  ),
                  Container(
                    margin: const EdgeInsets.only(left: 16, top: 2),
                    padding: const EdgeInsets.all(4),
                    color: Colors.black12,
                    child: Text('Plugin: ${o.line}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
