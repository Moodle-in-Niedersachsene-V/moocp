// Öffentliche Typen, Texthelfer und interne Datenmodelle der laufenden Plugins
// (laufende_plugins.dart, E35, E36, E42).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../../plattform/kindprozess.dart';
import '../plugins.dart';
import '../verbindung.dart';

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
Future<Process> standardProzessStarter(
  String programm,
  List<String> argumente, {
  required Map<String, String> umgebung,
  required String arbeitsordner,
}) => prozessStarten(programm, argumente, dazu: umgebung, arbeitsordner: arbeitsordner);

/// Wie oft die App versucht, ein Plugin zu starten, beim Start der App wie
/// beim Neustart nach einem Absturz: der Versuch und ein zweiter. Die beiden
/// Versuche eines Starts sind ein Start; als Neustart nach einem Absturz
/// (`LaufendePlugins.neustartFrist`) zählt keiner von ihnen.
const startversuche = 2;

/// Eine Frist als Text für Protokoll und Dialog: „einer Minute“, „2 Minuten“,
/// „30 Sekunden“.
String fristText(Duration d) => d.inSeconds % 60 == 0 && d.inMinutes > 0
    ? (d.inMinutes == 1 ? 'einer Minute' : '${d.inMinutes} Minuten')
    : (d.inSeconds == 1 ? 'einer Sekunde' : '${d.inSeconds} Sekunden');

/// Name und Version eines Plugins für das Protokoll.
String pluginProtokollName(PluginEintrag e) => '„${e.anzeigename}“ ${e.beschreibung!.version}';

/// Was die KI von dem Aufruf bekommt, der beim Absturz lief. Er sagt nicht,
/// das Plugin sei ausgefallen: Das steht erst nach dem Neustart fest, und
/// meist arbeitet es einen Augenblick später wieder.
/// [forUpdate]: the app ended it to install an update the teacher asked for.
String absturzText(PluginEintrag e, {bool forUpdate = false}) =>
    '${forUpdate ? 'moocp hat das Plugin „${e.anzeigename}“ während dieses Aufrufs für ein Update beendet. ' : 'Das Plugin „${e.anzeigename}“ hat sich während dieses Aufrufs unerwartet beendet. '}'
    'Der Aufruf ist nicht zu Ende gelaufen und wird nicht wiederholt; ob davor schon '
    'etwas geschehen ist, ist offen. moocp startet das Plugin neu; gelingt das nicht, '
    'melden seine Werkzeuge den Ausfall.';

/// Was die KI von jedem Werkzeug eines ausgefallenen Plugins bekommt.
String ausfallText(PluginEintrag e) =>
    'Das Plugin „${e.anzeigename}“ ist ausgefallen. Seine Werkzeuge stehen erst '
    'wieder zur Verfügung, wenn es in den Einstellungen unter „Plugins“ oder moocp neu gestartet wird.';

/// Was die KI bekommt, wenn die Datenschutzsperre die Antwort eines Plugins
/// angehalten hat: ein fester Text mit Plugin und Werkzeug, nie das Wort und
/// nie ein Auszug.
String gesperrtText(String plugin, String werkzeug) =>
    'Gesperrt: Die Antwort des Werkzeugs „$werkzeug“ (Plugin „$plugin“) enthält möglicherweise personenbezogene '
    'Daten und geht deshalb nicht an die KI, auch nicht in Teilen. Hol das Ergebnis nicht auf anderem Weg, '
    'sondern sag der Lehrkraft, dass es gesperrt wurde.';

/// Ein laufendes Plugin samt Prozess, MCP-Verbindung und Startschlüssel
/// (nur intern innerhalb von `laufende_plugins/`).
class LaufendesPlugin {
  LaufendesPlugin(this.eintrag, this.prozess, this.verbindung, this.beendet, this.schluessel);

  final PluginEintrag eintrag;
  final Process prozess;
  final PluginVerbindung verbindung;
  final Future<int> beendet;

  /// Der Schlüssel dieses Starts, für das Abmelden an der Adresse der App.
  /// Geheim: in keinem Protokoll.
  final String schluessel;

  /// Erfüllt sich, wenn das Programm unerwartet oder für ein Update endet; ein laufender Aufruf
  /// bekommt dann sofort den Fehler, statt auf eine Antwort zu warten, die
  /// nicht mehr kommt.
  final abgestuerzt = Completer<void>();

  /// Whether the app is ending the program to install an update.
  bool endedForUpdate = false;

  String get name => pluginProtokollName(eintrag);
}

/// Einfacher [ChangeNotifier] für Änderungsmeldungen an die Oberfläche und die
/// MCP-Server.
class PluginAenderungsMelder extends ChangeNotifier {
  void melden() => notifyListeners();
}
