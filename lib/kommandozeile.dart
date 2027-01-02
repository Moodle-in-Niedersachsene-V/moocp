import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'einrichtung.dart';
import 'einstellungen.dart';
import 'einstellungen_ort.dart';
import 'log.dart';
import 'mcp/kanal.dart';
import 'moodle/lernlandkarte_prototyp.dart' show mapPrototypeAssets;
import 'moodle/lernsituation_pruefung.dart' show schucuVorlagenDateien, schucuVorlagenOrdner;
import 'plugin/werkzeugliste.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'ueber.dart';

/// Die mit dem Skill moodle-fragen gelieferte Fragetyp-Notiz (pubspec.yaml,
/// E38); null, wenn es zu dem Typ keine gibt.
Future<String?> fragetypNotizGeliefert(String typ) async {
  try {
    return await rootBundle.loadString('skills/moodle-fragen/fragetypen/$typ.md', cache: false);
  } on FlutterError {
    return null;
  }
}

/// Die CD-Vorlagen der SchuCu-Tabelle für lernsituation_pruefen: Assets aus
/// dem Skill bbs-niedersachsen (pubspec.yaml), geladen über den rootBundle, der zu
/// Flutter gehört -- die Prüfung selbst bleibt ohne Flutter.
Future<Map<String, String>> mitgelieferteSchucuVorlagen() async => {
  for (final MapEntry(key: art, value: datei) in schucuVorlagenDateien.entries)
    art: await rootBundle.loadString('$schucuVorlagenOrdner/$datei', cache: false),
};

/// The code of a map prototype, bundled with the app (pubspec.yaml).
Future<String> bundledMapPrototypeCode() async =>
    (await Future.wait([for (final a in mapPrototypeAssets) rootBundle.loadString(a, cache: false)])).join('\n');

/// Aufruf durch die Deinstallation (installer/moocp.nsi): die
/// Einrichtung in den KI-Werkzeugen entfernen und mit dem Code aus [Entfernt]
/// enden. Ohne Fenster: Es erscheint erst mit dem ersten Bild
/// (windows/runner/flutter_window.cpp), und ohne runApp gibt es keins. Kein
/// MCP-Server, kein Protokoll -- die Deinstallation löscht dessen Ordner
/// ohnehin.
Future<int> claudeEntfernen() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    final gespeichert = await gespeicherteEinstellungen();
    return (await einrichtungEntfernen(
      umgebung: EinrichtungsUmgebung(),
      // Die Skills der App und die der Plugins, die die App installiert hat
      // (je Werkzeug); die Plugins selbst liest sie dafür nicht.
      skills: [for (final s in await mitgelieferteSkillPakete()) s.name],
      pluginOrdner: gespeichert?.pluginSkillOrdner ?? const {},
      mcpNamen: gespeicherteMcpNamen(gespeichert),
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
Future<List<SkillPaket>> mitgelieferteSkillPakete() async {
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
Future<Einstellungen?> gespeicherteEinstellungen() async {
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
List<String> gespeicherteMcpNamen(Einstellungen? gespeichert) =>
    {mcpName, ...?gespeichert?.profile.map((pr) => pr.mcpName)}.toList();

/// `moocp.exe --werkzeugliste`, für die Brücke (mcp/bruecke.dart), wenn die
/// App nicht angemeldet ist oder nicht läuft: die Werkzeugliste als eine
/// Zeile JSON nach stdout, dann enden. Ohne Fenster (wie claudeEntfernen),
/// und ohne Einstellungen, Protokoll oder Arbeitsordner zu schreiben -- die
/// Beschreibungen der eingebauten Werkzeuge hängen an keinem davon, und neben
/// einer laufenden App verschränkten sich sonst die Zeilen im Protokoll. Die
/// Einstellungsdatei wird nur gelesen: Aus ihr stammen die gemerkten
/// Werkzeuge der Plugins (plugin/werkzeugliste.dart), ohne dass ein Plugin
/// läuft. Eine Ausnahme von E11 wie die Brücke selbst: Auf stdout stehen nur
/// Namen, Beschreibungen und Parameter der Werkzeuge. Meldungen von mcp_dart
/// gehen an den Logger, und dem hört hier niemand zu.
Future<int> werkzeuglisteAusgeben(String? profilName) async {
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
Future<int> versionAusgeben() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    stdout.writeln(versionText(await PackageInfo.fromPlatform()));
    await stdout.flush();
    return 0;
  } catch (_) {
    return 1;
  }
}
