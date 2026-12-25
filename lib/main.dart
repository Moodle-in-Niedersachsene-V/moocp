// moocp -- lokale App, über die ein KI-Werkzeug (Claude Code, Codex (ChatGPT-App oder CLI),
// LM Studio) mit Moodle-Kursen arbeitet: ohne
// Längengrenze, mit Sperr- und Positivliste im Code und einem Protokoll, das
// die Lehrkraft sieht.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'profil_sitzungen.dart';
import 'arbeitsordner.dart';
import 'einrichtung.dart';
import 'einstellungen.dart';
import 'einstellungen_ort.dart';
import 'einzelstart.dart';
import 'freigabe.dart';
import 'installer/installer_start.dart';
import 'log.dart';
import 'mcp/bruecke.dart' show profilAusArgumenten;
import 'mcp/mcp_dienst.dart';
import 'moodle/instanzen.dart';
import 'moodle/moodle_zugang.dart';
import 'mcp/werkzeugquelle.dart';
import 'plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import 'plugin/dialoge.dart';
import 'plugin/downloads.dart';
import 'plugin/entwicklung.dart';
import 'plugin/ablage.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugin_update.dart';
import 'plugin/plugins.dart';
import 'print_preparation/checker.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'ueber.dart';
import 'update/selbst_update.dart';
import 'update/update.dart';
import 'testbetrieb_rahmen.dart';
import 'testschalter.dart';
import 'start_fehler.dart';
import 'hauptseite.dart';
import 'kommandozeile.dart';

// Was früher in dieser Datei stand und von Tests über sie erreicht wird.
export 'app_fenster.dart';
export 'freigabe_dialoge.dart';
export 'freigabe_warteschlange.dart';
export 'hauptfenster_anzeigen.dart';
export 'hauptseite.dart';
export 'kommandozeile.dart';
export 'plugin_dialoge.dart';
export 'protokoll_ansicht.dart';

export 'profil_sitzungen.dart'
    show Instanz, AnmeldeAuftrag, ProfilSitzungen, AnmeldedatenSpeicher, SitzungsRueckfragen;
export 'nur_maus.dart' show Sperrzeit;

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
    exit(await claudeEntfernen());
  }
  if (argumente.contains(werkzeuglisteSchalter)) exit(await werkzeuglisteAusgeben(argumente.contains('--profil') ? (profilAusArgumenten(argumente) ?? '') : null));
  if (argumente.contains(versionSchalter)) exit(await versionAusgeben());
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
/// die Plugins. `moocp.exe --werkzeugliste` (werkzeuglisteAusgeben) baut seinen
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
      schucuVorlagen: mitgelieferteSchucuVorlagen,
      fragetypNotizGeliefert: fragetypNotizGeliefert,
      printPreparationState: () => printPreparation.state.value,
    ),
    printPreparation: printPreparation,
  );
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

