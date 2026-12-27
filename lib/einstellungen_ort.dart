// Wo die Einstellungen liegen, ohne Flutter: Das braucht außer der App auch
// die Brücke (mcp/bruecke.dart), ein eigenes Programm ohne Flutter.
// einstellungen.dart selbst hängt über freigabe.dart an Flutter.
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

const standardPort = 47811;

Map<String, String>? _umgebungFuerOrte;

/// Die Umgebung, aus der die Orte unten abgeleitet werden. Nur die gemeinsame
/// Testkonfiguration setzt sie (test/flutter_test_config.dart), damit kein Test
/// in den echten Einstellungsordner der Person am Rechner schreibt. Sie gilt
/// auch für die Umgebung, die Kindprozesse erben (plattform/kindprozess.dart).
Map<String, String>? get umgebungFuerOrte => _umgebungFuerOrte;

/// Nur Testcode setzt sie; die App nie.
@visibleForTesting
set umgebungFuerOrte(Map<String, String>? umgebung) => _umgebungFuerOrte = umgebung;

/// The environment in effect: [umgebungFuerOrte], else that of the process.
/// Under `flutter test` without a substitute it is an error.
Map<String, String> get locationEnvironment {
  final ersatz = umgebungFuerOrte;
  if (ersatz != null) return ersatz;
  // `flutter test` setzt FLUTTER_TEST. Ein Test, der hier ohne Ersatz landet,
  // würde die echten Einstellungen lesen oder überschreiben: lieber laut
  // scheitern (nur im Testlauf, der Betrieb ändert sich nicht).
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    throw StateError(
      'Ein Test greift auf den echten Einstellungsordner zu. Die Testkonfiguration '
      'lenkt ihn in einen Temp-Ordner (umgebungFuerOrte); wer sie zurücksetzt, '
      'muss einen eigenen Ordner angeben.',
    );
  }
  return Platform.environment;
}

/// Name einer zweiten Instanz neben der normalen App, unter Linux (#612) und
/// auf dem Mac (#665): eigene Ordner für Einstellungen (`moocp-<name>`),
/// Arbeitsordner und Kanal, keine KI-Werkzeuge. Den Schlüsselbund benutzt sie
/// unter Linux nicht, auf dem Mac mit eigenem Dienstnamen
/// (plattform/mac_schluesselbund.dart). Gelesen wird sie von App und Brücke.
const instanzVariable = 'MOOCP_INSTANZ';

/// Null ohne die Variable. Ein ungültiger Name ist ein Fehler und fällt nie
/// auf die Ordner der normalen App zurück.
String? instanzName(Map<String, String> umgebung, {required bool linux, required bool macos}) {
  final name = umgebung[instanzVariable];
  if (!(linux || macos) || name == null || name.isEmpty) return null;
  if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,15}$').hasMatch(name)) {
    throw StateError('$instanzVariable: erlaubt sind bis zu 16 Kleinbuchstaben, Ziffern und Bindestriche.');
  }
  return name;
}

/// Anhang an Ordnernamen einer zweiten Instanz: `-<name>`, sonst leer.
String instanzZusatz(Map<String, String> umgebung, {required bool linux, required bool macos}) {
  final name = instanzName(umgebung, linux: linux, macos: macos);
  return name == null ? '' : '-$name';
}

/// Ob diese App eine zweite Instanz ist.
bool get zweiteInstanz => instanzName(locationEnvironment, linux: Platform.isLinux, macos: Platform.isMacOS) != null;

/// `%APPDATA%\moocp` unter Windows, `~/Library/Application Support/moocp` auf
/// dem Mac, `~/.config/moocp` unter Linux: Einstellungen und Protokoll.
String get einstellungenOrdner => einstellungenOrdnerFuer(
  locationEnvironment,
  macos: Platform.isMacOS,
  linux: Platform.isLinux,
);

/// Der Ordner für eine gegebene Umgebung; getrennt, damit sich der Pfad auch
/// ohne den Rechner prüfen lässt, auf dem er gebraucht wird.
String einstellungenOrdnerFuer(
  Map<String, String> umgebung, {
  required bool macos,
  bool linux = false,
}) {
  // Ohne Benutzerordner gäbe es nur den Temp-Ordner, und Einstellungen wie
  // Sicherungen lägen dann dort, wo der Rechner sie jederzeit löscht. Also
  // lieber ein klarer Fehler (E29).
  if (macos) {
    final heim = umgebung['HOME'];
    if (heim == null || heim.isEmpty) {
      throw StateError('Der Benutzerordner (HOME) ist nicht gesetzt; die Einstellungen können nicht gespeichert werden.');
    }
    return p.join(heim, 'Library', 'Application Support', 'moocp${instanzZusatz(umgebung, linux: false, macos: true)}');
  }
  if (linux) {
    // XDG Base Directory: $XDG_CONFIG_HOME, wenn gesetzt und absolut (die
    // Spezifikation verlangt, ein relativer Wert wird ignoriert), sonst
    // ~/.config.
    final ordner = 'moocp${instanzZusatz(umgebung, linux: true, macos: false)}';
    final xdg = umgebung['XDG_CONFIG_HOME'];
    if (xdg != null && p.posix.isAbsolute(xdg)) return p.join(xdg, ordner);
    final heim = umgebung['HOME'];
    if (heim == null || !p.posix.isAbsolute(heim)) {
      throw StateError('Der absolute Benutzerordner (HOME) ist nicht gesetzt; die Einstellungen können nicht gespeichert werden.');
    }
    return p.join(heim, '.config', ordner);
  }
  final appdata = umgebung['APPDATA'];
  if (appdata == null || appdata.isEmpty) {
    throw StateError('Der Ordner %APPDATA% ist nicht gesetzt; die Einstellungen können nicht gespeichert werden.');
  }
  return p.join(appdata, 'moocp');
}

File get einstellungenDatei => File(p.join(einstellungenOrdner, 'einstellungen.json'));

/// Der Ordner für Sicherungen einer Aktivität (E29): außerhalb des Arbeitsordners,
/// der beim Start und Beenden geleert wird. Unter Windows `%APPDATA%\moocp\sicherungen`,
/// auf dem Mac `~/Library/Application Support/moocp/sicherungen`, unter Linux
/// `~/.config/moocp/sicherungen`.
String get sicherungenOrdner =>
    sicherungenOrdnerFuer(locationEnvironment, macos: Platform.isMacOS, linux: Platform.isLinux);

String sicherungenOrdnerFuer(Map<String, String> umgebung, {required bool macos, bool linux = false}) =>
    p.join(einstellungenOrdnerFuer(umgebung, macos: macos, linux: linux), 'sicherungen');

/// Der Ordner der Plugins (E35): `plugins` im Einstellungsordner, auf allen
/// Plattformen. Der Entwicklungsbau auf dem Mac hat kein festes
/// Installationsverzeichnis, und unter Windows wandert der Einstellungsordner mit
/// dem Benutzerprofil, sodass Plugins und Zustimmungen auf jedem Rechner
/// bereitstehen, auf dem die App installiert ist. Jedes Plugin liegt in einem
/// Unterordner, `plugins/<name>`.
String get pluginsOrdner =>
    pluginsOrdnerFuer(locationEnvironment, macos: Platform.isMacOS, linux: Platform.isLinux);

String pluginsOrdnerFuer(Map<String, String> umgebung, {required bool macos, bool linux = false}) =>
    p.join(einstellungenOrdnerFuer(umgebung, macos: macos, linux: linux), 'plugins');

/// Der Wurzelordner für Datenordner der Plugins (E42): `plugin-daten` im
/// Einstellungsordner, außerhalb des Plugin-Ordners und des Arbeitsordners.
/// Jedes Plugin bekommt `plugin-daten/<kurzname>`.
String get pluginDatenOrdner =>
    pluginDatenOrdnerFuer(locationEnvironment, macos: Platform.isMacOS, linux: Platform.isLinux);

String pluginDatenOrdnerFuer(Map<String, String> umgebung, {required bool macos, bool linux = false}) =>
    p.join(einstellungenOrdnerFuer(umgebung, macos: macos, linux: linux), 'plugin-daten');

/// Der Wurzelordner für von moocp gespeicherte Plugin-Einstellungen und
/// Schlüsselverzeichnisse (E42): `plugin-einstellungen` im Einstellungsordner,
/// getrennt vom Datenordner und vom Geheimnisspeicher.
String get pluginEinstellungenOrdner =>
    pluginEinstellungenOrdnerFuer(locationEnvironment, macos: Platform.isMacOS, linux: Platform.isLinux);

String pluginEinstellungenOrdnerFuer(Map<String, String> umgebung, {required bool macos, bool linux = false}) =>
    p.join(einstellungenOrdnerFuer(umgebung, macos: macos, linux: linux), 'plugin-einstellungen');
