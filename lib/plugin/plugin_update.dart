// Schnittstelle und Updates der Plugins beim Start (E35, E19): nach dem
// Update von moocp und vor der Zustimmung (anmeldung.dart, startBisAnmeldung).
//
// Für jedes Plugin, je für sich:
//
//  1. Passt die Schnittstellenversion nicht (schnittstelle.dart), sagt ein
//     Dialog, welche Seite zu alt ist, und bietet deren Update an: von moocp,
//     wenn moocp zu alt ist, vom Plugin, wenn das Plugin zu alt ist. Ohne
//     Update bleibt das Plugin aus; die App läuft ohne es weiter. Ohne
//     Angebot eines Updates erscheint dieser Dialog einmal je Stand des
//     Plugins (Version, Prüfsumme) und Version der App
//     (Einstellungen.schnittstelleGesehen); danach steht der Grund nur noch
//     im Dialog „Plugins“ und bei jedem Start im Protokoll. Mit einem Angebot
//     erscheint er, wann immer die Suche eines findet.
//  2. Sonst wird nach einem Update des Plugins gesucht, nach denselben Regeln
//     wie für moocp: nur nach dem Ja zur täglichen Suche (dieselbe Einstellung
//     wie für moocp, kein eigenes Ja), auf jedem unterstützten System, auch
//     auf dem Mac, und nicht mit --kein-update (pluginUpdateMoeglich) -- auch
//     dort, wo sich moocp nicht selbst ersetzen kann, etwa im Entwicklerbau --,
//     höchstens einmal am Tag je Plugin, und nur für ein Plugin, dessen
//     jetzigem Stand die Lehrkraft zugestimmt hat. Die Repositorys stehen in
//     seiner Beschreibungsdatei, und die zählt erst mit der Zustimmung: Ein
//     Plugin, das niemand angenommen hat, bringt die App nicht dazu, irgendwo
//     anzufragen. Die Lehrkraft kann die Suche je Plugin abschalten (Dialog
//     „Plugins“, Plugins.updateSchalten).
//
// Gesucht wird mit der Prüfung von moocp (update.dart), nur mit den
// Repositorys des Plugins als Herkünften: dieselbe Positivliste
// (updateliste.dart), dieselbe eigene Verbindung ohne Sitzung, jede Anfrage
// im Protokoll; ein späteres Repository nur, wenn das frühere kein Release
// hat. Erwartet wird im Release das Archiv
// `<kurzname>_<system>_<arch>_<version>.moocp` sonst
// `<kurzname>_<version>.moocp` für alle Systeme, je samt `.moocp.sha256` (E46);
// ein Setup-Installer ist kein Weg für Updates. Installiert wird erst nach dem
// ausdrücklichen Ja der Lehrkraft und nach geprüfter Prüfsumme. Eine neue
// Zustimmung braucht ein solches Update nur, wenn sich Rechte erweitern oder
// ändern (Zusatzadressen, Werkzeuge für die KI, Aktionen für die KI,
// updateQuellen; entscheidung.dart).
//
// Ein Fehler hält nichts auf: weder das Update von moocp, das schon vorher
// lief, noch ein anderes Plugin. Er steht als „Plugin „X“: Update nicht
// möglich (Grund)“ im Protokoll. Wie bei moocp bleibt Vorübergehendes (Netz,
// Proxy, 403, 429, Serverfehler) still; nur wenn GitHub für jedes Repository
// des Plugins sagt, dass es dort nichts mehr gibt, sagt es auch ein Dialog --
// von selbst käme niemand darauf, dass dieses Plugin keine Updates mehr
// bekommt.
//
// Ein Entwicklungs-Plugin (entwicklung.dart) steht nicht in [Plugins] und wird
// hier nie gesucht; seine Schnittstelle prüft entwicklungVorbereiten.
//
// Ein MCP-Werkzeug dafür gibt es nicht (E19): Updates sind Sache der
// Lehrkraft. Diese Datei wird von nichts unter lib/mcp eingebunden.

import 'dart:io';

import 'package:path/path.dart' as pfad;

import '../einstellungen.dart';
import '../protokoll.dart';
import '../update/update.dart';
import 'archiv.dart';
import 'beschreibung.dart';
import 'entscheidung.dart';
import 'plugins.dart';
import 'pruefsumme.dart';
import 'schnittstelle.dart';

/// Womit jede Zeile der Update-Prüfung eines Plugins im Protokoll beginnt.
String pluginUpdateName(PluginBeschreibung b) => 'Plugin „${b.name}“, Update';

/// Die Prüfung für ein Plugin: die Prüfung von moocp mit den Repositorys aus
/// seiner Beschreibungsdatei (ohne sie mit dem aus dem Marketplace,
/// Plugins.updateQuellen), den Archivnamen (archiv.dart) samt `.sha256`
/// (E42, E46) und
/// eigenen Dateinamen im Temp-Verzeichnis. Nur für die Systeme, auf denen
/// [pluginUpdateMoeglich] gilt.
Update pluginUpdate(
  PluginBeschreibung b,
  Protokoll protokoll, {
  String? system,
  String? arch,
}) {
  final ziel = system != null && arch != null
      ? PluginSystemZiel(system: system, arch: arch)
      : aktuellesPluginSystem()!;
  return Update(
    protokoll,
    quellen: b.updateQuellen,
    archivNamen: (v) => [
      pluginArchivName(b.kurzname, ziel.system, ziel.arch, v),
      pluginArchivNameAlle(b.kurzname, v),
    ],
    dateiPraefix: '${pluginDateiPraefix}_${b.kurzname}_update',
    protokollName: pluginUpdateName(b),
    testordnerErlaubt: true,
  );
}

/// Ob nach Updates von Plugins gesucht werden darf: auf allen unterstützten
/// Desktop-Systemen (Windows, macOS, Linux mit x64 oder arm64) und ohne
/// `--kein-update` (E42, #438). Anders als bei moocp selbst (update.dart,
/// updateMoeglich) zählt nicht, ob die App aus dem Installationsverzeichnis
/// läuft: Ein Plugin-Archiv ersetzt das Plugin, nicht die App, also auch im
/// Entwicklerbau. [unterstuetzt] nur für Tests.
bool pluginUpdateMoeglich(List<String> argumente, {bool? unterstuetzt}) =>
    (unterstuetzt ?? aktuellesPluginSystem() != null) && !argumente.contains(keinUpdateSchalter);

/// Warum für [e] jetzt nicht nach einem Update gesucht wird; null: es wird
/// gesucht. [updatefaehig] ist [pluginUpdateMoeglich]. [manuell]: Der Klick
/// auf „Nach Updates suchen“ ist das Ja zu genau dieser Suche, auch ohne die
/// tägliche und am selben Tag noch einmal.
String? pluginUpdateAusgelassen(
  Plugins plugins,
  PluginEintrag e,
  Einstellungen einstellungen, {
  required bool updatefaehig,
  required DateTime jetzt,
  bool manuell = false,
}) {
  final b = e.beschreibung;
  if (b == null) return 'Das Plugin wird nicht geladen.';
  if (!updatefaehig) return 'moocp sucht hier keine Updates von Plugins.';
  if (!manuell && einstellungen.updatePruefen != true) return 'Die tägliche Suche nach Updates ist ausgeschaltet.';
  if (!plugins.zugestimmtFuerStand(e)) return 'Dem jetzigen Stand des Plugins ist nicht zugestimmt.';
  if (plugins.updateQuellen(e).isEmpty) return 'Das Plugin nennt keine Update-Quellen.';
  // Nach einem Rückruf ist der Klick das Ja, auch bei „nicht suchen“: Sonst
  // käme niemand an die Version, die wieder läuft.
  if (plugins.updateStufe(e) == PluginUpdateStufe.nichtSuchen && !(manuell && plugins.rueckrufGrund(e) != null)) {
    return 'Die Suche nach Updates ist für dieses Plugin ausgeschaltet.';
  }
  if (!manuell && einstellungen.pluginUpdates[e.ordner]?.zuletzt == tagesdatum(jetzt)) return 'Heute schon gesucht.';
  return null;
}

/// Der Stand, zu dem der Dialog „Plugin bleibt aus“ einmal erscheint: Ordner,
/// Version und Prüfsumme des Plugins und Version der App, je in einer Zeile
/// (Einstellungen.schnittstelleGesehen). Ein Update von moocp oder des
/// Plugins ändert ihn.
String schnittstelleStand(PluginEintrag e, String appVersion) =>
    [e.ordner, e.beschreibung?.version ?? '', e.pruefsumme ?? '', appVersion].join('\n');

/// Das Ergebnis der Suche für ein Plugin.
class PluginUpdatePruefung {
  const PluginUpdatePruefung(this.eintrag, this.update, {this.neu, this.fehler, this.adressenWeg = false});

  final PluginEintrag eintrag;

  /// Die Prüfung, mit der gesucht wurde; mit ihr wird auch geladen.
  final Update update;

  /// Eine neuere Version; null, wenn es keine gibt oder die Suche scheiterte.
  final NeueVersion? neu;

  /// Warum die Suche scheiterte, ein Satz für Protokoll und Dialog.
  final String? fehler;

  /// Ob GitHub für jedes Repository des Plugins gesagt hat, dass es dort
  /// nichts mehr gibt (UpdateAdressenWeg); dann zeigt es auch ein Dialog.
  final bool adressenWeg;
}

/// Die Meldung, wenn die Suche für ein Plugin scheitert.
String pluginUpdateNichtMoeglich(PluginBeschreibung b, String grund) =>
    'Plugin „${b.name}“: Update nicht möglich ($grund)';

/// Sucht für [e] nach einem Update, wenn [pluginUpdateAusgelassen] nichts
/// dagegen hat; sonst null. Der Tag der Suche wird vorher gemerkt, auch wenn
/// sie scheitert -- wie bei moocp (update.dart, heuteSchonGeprueft). Wirft
/// nie: Jeder Fehler steht im Ergebnis und im Protokoll.
Future<PluginUpdatePruefung?> pluginUpdatePruefen(
  Plugins plugins,
  PluginEintrag e,
  Einstellungen einstellungen,
  Protokoll protokoll, {
  required bool updatefaehig,
  required DateTime jetzt,
  Update Function(PluginBeschreibung b, Protokoll protokoll) erzeugen = pluginUpdate,
  bool manuell = false,
}) async {
  if (pluginUpdateAusgelassen(plugins, e, einstellungen, updatefaehig: updatefaehig, jetzt: jetzt, manuell: manuell) !=
      null) {
    return null;
  }
  final b = e.beschreibung!;
  final alt = einstellungen.pluginUpdates[e.ordner] ?? const PluginUpdateStand();
  einstellungen.pluginUpdates = {...einstellungen.pluginUpdates, e.ordner: alt.mit(zuletzt: tagesdatum(jetzt))};
  try {
    await einstellungen.speichern();
  } catch (x) {
    protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${x.runtimeType})');
  }
  final update = erzeugen(b.mitUpdateQuellen(plugins.updateQuellen(e)), protokoll);
  try {
    final neu = await update.pruefen(b.version);
    if (neu != null && plugins.vermerke?.rueckruf(b.kurzname, neu.version) != null) {
      protokoll.eintrag(Art.info, '${pluginUpdateName(b)}: Version ${neu.version} ist zurückgerufen');
      return PluginUpdatePruefung(e, update);
    }
    return PluginUpdatePruefung(e, update, neu: neu);
  } on UpdateAdressenWeg catch (x) {
    protokoll.eintrag(Art.fehler, pluginUpdateNichtMoeglich(b, x.meldung));
    return PluginUpdatePruefung(e, update, fehler: x.meldung, adressenWeg: true);
  } on UpdateFehler catch (x) {
    protokoll.eintrag(Art.info, pluginUpdateNichtMoeglich(b, x.meldung));
    return PluginUpdatePruefung(e, update, fehler: x.meldung);
  } on UpdateAbgebrochen {
    protokoll.eintrag(Art.info, pluginUpdateNichtMoeglich(b, 'abgebrochen'));
    return PluginUpdatePruefung(e, update, fehler: 'Abgebrochen.');
  } catch (x) {
    final grund = 'unerwarteter Fehler (${x.runtimeType})';
    protokoll.eintrag(Art.fehler, pluginUpdateNichtMoeglich(b, grund));
    return PluginUpdatePruefung(e, update, fehler: grund);
  }
}

/// Entpackt und installiert ein geladenes Plugin-Archiv aus einer Update-Quelle
/// in [pluginsOrdner] (E42, #438) und räumt die heruntergeladenen Temp-Dateien
/// anschließend auf. Wirft [UpdateFehler], wenn Prüfung oder Entpacken
/// scheitern; am bestehenden Plugin bleibt dann nichts verändert.
Future<PluginArchivInstallation> pluginArchivUpdateAusfuehren(
  File archivDatei,
  PluginEintrag eintrag,
  String version,
  Protokoll protokoll, {
  required Directory pluginsOrdner,
  String? system,
  String? arch,
  Future<void> Function()? vorEinsetzen,
  void Function(PluginBeschreibung beschreibung)? pruefen,
}) async {
  final b = eintrag.beschreibung!;
  final name = pluginUpdateName(b);
  try {
    final ergebnis = await pluginAusArchivInstallieren(
      archivDatei,
      pluginsOrdner: pluginsOrdner,
      zielOrdnerName: eintrag.ordner,
      system: system,
      arch: arch,
      vorEinsetzen: vorEinsetzen == null ? null : (_) => vorEinsetzen(),
      pruefen: pruefen,
    );
    protokoll.eintrag(Art.info, '$name: Version $version aus Archiv installiert');
    return ergebnis;
  } on PluginFehler catch (e) {
    protokoll.eintrag(Art.fehler, '$name: Installation fehlgeschlagen (${e.grund})');
    throw UpdateFehler(e.grund);
  } finally {
    final eltern = archivDatei.parent;
    final elternName = pfad.basename(eltern.path);
    if (elternName.startsWith('${pluginDateiPraefix}_') && elternName.endsWith('_archiv')) {
      try {
        if (eltern.existsSync()) eltern.deleteSync(recursive: true);
      } catch (_) {}
    } else {
      wegwerfen(archivDatei);
      wegwerfen(File('${archivDatei.path}.sha256'));
    }
  }
}

/// Das neue Archiv verlangt andere oder mehr Rechte.
class _RechteGeaendert implements Exception {}

/// Lädt und installiert das gefundene Update [p] ohne Klick (Stufe
/// „automatisch“, E46). Null: Die Rechte ändern sich, also fragt der Aufrufer;
/// am Plugin ist dann nichts verändert. Wirft [UpdateFehler].
Future<PluginGepruefteInstallation?> pluginAutomatischEinspielen(
  Plugins plugins,
  PluginUpdatePruefung p,
  Protokoll protokoll, {
  String? system,
  String? arch,
  Future<void> Function()? vorEinsetzen,
}) async {
  final e = p.eintrag;
  final neu = p.neu!;
  final alt = plugins.zugestimmteRechte(e.ordner);
  if (alt == null) return null;
  final datei = await p.update.herunterladen(neu, (_, _) {});
  String? vorher;
  try {
    vorher = (await pluginPruefsummeUndVerknuepfungen(Directory(e.pfad))).summe;
  } catch (_) {
    // Ohne Prüfsumme des Stands davor fragt die Zustimmung neu.
  }
  try {
    final ergebnis = await pluginArchivUpdateAusfuehren(
      datei,
      e,
      neu.version,
      protokoll,
      pluginsOrdner: Directory(pfad.dirname(e.pfad)),
      system: system,
      arch: arch,
      vorEinsetzen: vorEinsetzen,
      pruefen: (b) {
        if (alt.vergleichenMit(PluginRechte.ausBeschreibung(b)) == PluginRechteVergleich.erweitert) {
          throw _RechteGeaendert();
        }
        if (plugins.vermerke?.rueckruf(b.kurzname, b.version) != null) {
          throw PluginFehler('Die Version ${b.version} ist zurückgerufen.');
        }
      },
    );
    return PluginGepruefteInstallation(vorher: vorher, nachher: ergebnis.pruefsumme, automatisch: true);
  } on _RechteGeaendert {
    protokoll.eintrag(Art.info, '${pluginUpdateName(e.beschreibung!)}: Version ${neu.version} ändert Rechte, moocp fragt');
    return null;
  }
}

/// Was die Prüfung beim Start die Lehrkraft fragt; die App zeigt dafür
/// Dialoge (update/update_dialoge.dart, PluginPruefDialogeUi), Tests setzen
/// ein Double ein.
abstract class PluginPruefDialoge {
  /// Die Schnittstelle von [e] passt nicht ([PluginEintrag.unpassend],
  /// [PluginEintrag.fehler] sagt, welche Seite zu alt ist). [moocpUpdate]: Die
  /// App kann nach einem Update von moocp suchen. [pruefung]: das Ergebnis der
  /// Suche nach einem Update des Plugins, null, wenn nicht gesucht wurde.
  /// Rückgabe: true, wenn die Lehrkraft das angebotene Update will.
  Future<bool> schnittstelle(PluginEintrag e, {bool moocpUpdate = false, PluginUpdatePruefung? pruefung});

  /// Sucht nach einem Update von moocp und bietet es an. Rückgabe: true, wenn
  /// sein Installer läuft und die App sich beenden muss.
  Future<bool> moocpAktualisieren();

  /// Bietet das Update [p] des Plugins an, lädt es nach dem Ja und führt den
  /// Archiv ein. Rückgabe: was eingesetzt wurde; null, wenn nichts.
  Future<PluginGepruefteInstallation?> angebot(PluginUpdatePruefung p);

  /// GitHub kennt keines der Repositorys des Plugins mehr.
  Future<void> adressenWeg(PluginUpdatePruefung p);

  /// [e] ist zurückgerufen und startet nicht. Rückgabe: true, wenn die
  /// Lehrkraft es deinstalliert hat.
  Future<bool> rueckruf(PluginEintrag e, String grund);

  /// [e] wird nicht mehr angeboten, läuft aber weiter. Rückgabe: true, wenn
  /// die Lehrkraft es deinstalliert hat.
  Future<bool> eingestellt(PluginEintrag e, String grund);
}

/// Was die Prüfung beim Start ergab.
class PluginPruefErgebnis {
  const PluginPruefErgebnis({this.beenden = false, this.aktualisiert = const {}});

  /// Der Installer von moocp läuft; die App muss sich beenden.
  final bool beenden;

  /// Die aktualisierten Plugin-Ordner mit dem, was eingesetzt wurde; die App
  /// liest die Plugins danach neu und entscheidet mit
  /// [pluginUpdatesUebernehmen], ob die Zustimmung neu fragt.
  final Map<String, PluginGepruefteInstallation> aktualisiert;
}

/// Prüft jedes Plugin, je für sich, in der Reihenfolge von
/// [Plugins.eintraege]: erst die Schnittstelle, dann das Update. [nur]
/// beschränkt die Prüfung auf diese Plugin-Ordner (nach einem Update eines
/// Plugins: nur die aktualisierten). [moocpUpdateMoeglich]: Die App kann sich
/// selbst aktualisieren und kennt ihre Version. [appVersion] ist die
/// laufende Version der App, für [schnittstelleStand].
Future<PluginPruefErgebnis> pluginsPruefen({
  required Plugins plugins,
  required Einstellungen einstellungen,
  required Protokoll protokoll,
  required bool updatefaehig,
  required bool moocpUpdateMoeglich,
  required String appVersion,
  required PluginPruefDialoge dialoge,
  DateTime Function() uhr = DateTime.now,
  Update Function(PluginBeschreibung b, Protokoll protokoll) erzeugen = pluginUpdate,
  Set<String>? nur,
  bool Function() weiter = _immer,
}) async {
  final aktualisiert = <String, PluginGepruefteInstallation>{};
  Future<PluginUpdatePruefung?> suchen(PluginEintrag e) => pluginUpdatePruefen(
        plugins,
        e,
        einstellungen,
        protokoll,
        updatefaehig: updatefaehig,
        jetzt: uhr(),
        erzeugen: erzeugen,
      );

  // Ob der Dialog zur Schnittstelle für diesen Stand schon erschienen ist;
  // [gesehen] merkt ihn, sobald er erschienen ist.
  final stand = {for (final e in plugins.eintraege) e.ordner: schnittstelleStand(e, appVersion)};
  bool schonGesehen(PluginEintrag e) => einstellungen.schnittstelleGesehen.contains(stand[e.ordner]);
  Future<void> gesehen(PluginEintrag e) async {
    final s = stand[e.ordner]!;
    if (einstellungen.schnittstelleGesehen.contains(s)) return;
    final alt = einstellungen.schnittstelleGesehen;
    // Je Plugin nur der letzte Stand: Ein früherer kommt nicht wieder.
    einstellungen.schnittstelleGesehen = {
      for (final x in alt)
        if (!x.startsWith('${e.ordner}\n')) x,
      s,
    };
    try {
      await einstellungen.speichern();
    } catch (x) {
      // Gilt für diesen Lauf; der nächste Start zeigt den Dialog noch einmal.
      protokoll.eintrag(Art.fehler, 'Gesehener Hinweis zu einem Plugin nicht gespeichert (${x.runtimeType})');
    }
  }

  // Ein Hinweis zu Rückruf oder „eingestellt“ erscheint einmal je Stand und
  // Grund; danach steht er in den Einstellungen unter „Plugins“.
  Future<bool> hinweis(PluginEintrag e, String art, String grund, Future<bool> Function() zeigen) async {
    final s = [e.ordner, art, e.beschreibung?.version ?? '', grund].join('\n');
    if (einstellungen.pluginHinweiseGesehen.contains(s)) return false;
    final deinstalliert = await zeigen();
    einstellungen.pluginHinweiseGesehen = {...einstellungen.pluginHinweiseGesehen, s};
    try {
      await einstellungen.speichern();
    } catch (x) {
      protokoll.eintrag(Art.fehler, 'Gesehener Hinweis zu einem Plugin nicht gespeichert (${x.runtimeType})');
    }
    return deinstalliert;
  }

  // Ein gefundenes Update: bei „automatisch“ ohne Klick, sonst, nach einem
  // Rückruf und bei geänderten Rechten mit Frage.
  Future<void> anbieten(PluginUpdatePruefung p) async {
    final e = p.eintrag;
    if (plugins.updateStufe(e) == PluginUpdateStufe.automatisch && plugins.rueckrufGrund(e) == null) {
      try {
        final installiert = await pluginAutomatischEinspielen(plugins, p, protokoll);
        if (installiert != null) {
          aktualisiert[e.ordner] = installiert;
          return;
        }
      } on UpdateFehler catch (f) {
        protokoll.eintrag(Art.fehler, pluginUpdateNichtMoeglich(e.beschreibung!, f.meldung));
        return;
      }
    }
    final installiert = await dialoge.angebot(p);
    if (installiert != null) aktualisiert[e.ordner] = installiert;
  }

  // Eine Kopie: Wer im Hinweis deinstalliert, ändert die Liste.
  for (final e in [...plugins.eintraege]) {
    if (!weiter()) break;
    if (nur != null && !nur.contains(e.ordner)) continue;
    final b = e.beschreibung;
    if (b == null) continue;
    try {
      if (plugins.rueckrufGrund(e) case final grund?) {
        protokoll.eintrag(Art.fehler, 'Plugin „${b.name}“ bleibt aus: zurückgerufen');
        if (await hinweis(e, 'zurueckgerufen', grund, () => dialoge.rueckruf(e, grund))) continue;
        if (!weiter()) break;
        final p = await suchen(e);
        if (p?.neu != null && weiter()) await anbieten(p!);
        continue;
      }
      if (plugins.eingestelltGrund(e) case final grund?) {
        if (await hinweis(e, 'eingestellt', grund, () => dialoge.eingestellt(e, grund))) continue;
        if (!weiter()) break;
      }
      switch (e.unpassend) {
        case SchnittstellenUrteil.moocpZuAlt:
          protokoll.eintrag(Art.fehler, 'Plugin „${b.name}“ bleibt aus: ${e.fehler}');
          if (schonGesehen(e)) break;
          final ja = await dialoge.schnittstelle(e, moocpUpdate: moocpUpdateMoeglich);
          await gesehen(e);
          if (ja && moocpUpdateMoeglich) {
            if (await dialoge.moocpAktualisieren()) return PluginPruefErgebnis(beenden: true, aktualisiert: aktualisiert);
          }
        case SchnittstellenUrteil.pluginZuAlt:
          protokoll.eintrag(Art.fehler, 'Plugin „${b.name}“ bleibt aus: ${e.fehler}');
          final p = await suchen(e);
          if (!weiter()) break;
          if (p?.neu != null && plugins.updateStufe(e) == PluginUpdateStufe.automatisch) {
            await anbieten(p!);
            break;
          }
          // Mit einem Angebot erscheint er, wann immer die Suche eines findet.
          if (p?.neu == null && schonGesehen(e)) break;
          final ja = await dialoge.schnittstelle(e, pruefung: p);
          await gesehen(e);
          if (ja && p?.neu != null) {
            final installiert = await dialoge.angebot(p!);
            if (installiert != null) aktualisiert[e.ordner] = installiert;
          }
        case SchnittstellenUrteil.passt:
          // Kommt nicht vor: Ein passendes Plugin hat kein Urteil.
          break;
        case null:
          if (!e.ladbar) continue;
          final p = await suchen(e);
          if (p == null || !weiter()) continue;
          if (p.neu != null) {
            await anbieten(p);
          } else if (p.adressenWeg) {
            await dialoge.adressenWeg(p);
          }
      }
    } catch (x) {
      // Auch ein Fehler im Dialog oder beim Installer hält kein anderes Plugin
      // auf.
      protokoll.eintrag(Art.fehler, pluginUpdateNichtMoeglich(b, 'unerwarteter Fehler (${x.runtimeType})'));
    }
  }
  return PluginPruefErgebnis(aktualisiert: aktualisiert);
}

/// Ergebnis einer automatischen Übernahme eines geprüften Plugin-Updates ohne
/// neue Zustimmung (E42, #439).
class PluginUpdateHinweis {
  const PluginUpdateHinweis({
    required this.eintrag,
    required this.uebernahme,
    required this.text,
  });

  final PluginEintrag eintrag;
  final PluginUpdateUebernahme uebernahme;
  final String text;
}

/// Prüft für alle über den App-Weg mit geprüfter Prüfsumme aktualisierten
/// Plugin-Ordner [aktualisiert], ob das Update ohne neue Zustimmung übernommen
/// werden kann (Rechte nicht gewachsen, E42 #439), und liefert die Hinweise
/// für die Lehrkraft.
Future<List<PluginUpdateHinweis>> pluginUpdatesUebernehmen(
  Plugins plugins,
  Map<String, PluginGepruefteInstallation> aktualisiert,
) async {
  final hinweise = <PluginUpdateHinweis>[];
  for (final MapEntry(key: ordner, value: installiert) in aktualisiert.entries) {
    final eintrag = plugins.eintraege.where((e) => e.ordner == ordner).firstOrNull;
    if (eintrag == null || !eintrag.ladbar) continue;
    final uebernahme = await plugins.geprueftesUpdateUebernehmen(eintrag, installiert);
    if (uebernahme != PluginUpdateUebernahme.neueZustimmungNoetig) {
      hinweise.add(
        PluginUpdateHinweis(
          eintrag: eintrag,
          uebernahme: uebernahme,
          text: pluginUpdateHinweisText(eintrag, uebernahme, automatisch: installiert.automatisch),
        ),
      );
    }
  }
  return hinweise;
}

bool _immer() => true;
