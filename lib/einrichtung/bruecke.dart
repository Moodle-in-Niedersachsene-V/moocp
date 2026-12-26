import 'dart:io';
import 'package:path/path.dart' as p;
import '../einstellungen_ort.dart';
import '../plattform/datei_rechte.dart';
import '../plattform/neustart.dart' show eigenesAppImage;
import 'umgebung.dart';

/// Ob die Kopie der Brücke im Einstellungsordner ([brueckeBereitstellen]) mit der
/// Brücke im laufenden AppImage übereinstimmt (Größe und Inhalt); eine Kopie
/// aus einer älteren App gilt als veraltet, damit „Aktualisieren“ sie ersetzt;
/// ebenso eine, deren Hinweis auf das AppImage ([appImageHinweis]) auf einen
/// anderen Ort zeigt als das laufende.
/// Außerhalb eines AppImage und ohne die Brücke dort zum Vergleichen: ja.
bool brueckeAktuell(String kopie, {EinrichtungsUmgebung? umgebung, String? quelle, String? einstellungen}) {
  final u = umgebung ?? EinrichtungsUmgebung();
  if (!imAppImage(u.variablen) || u.bruecke != null) return true;
  if (kopie != brueckenOrt(umgebung: u.variablen, einstellungen: einstellungen)) return true;
  // Der Hinweis auf das AppImage gehört zur Kopie: Zeigt er auf einen anderen
  // Ort als den jetzigen, würde die Brücke die App dort suchen, wo sie nicht
  // mehr liegt.
  try {
    final hinweis = File(p.join(p.dirname(kopie), appImageHinweis));
    if (!hinweis.existsSync() || hinweis.readAsStringSync() != (umgebungsWert(u.variablen, 'APPIMAGE') ?? '')) {
      return false;
    }
  } on FileSystemException {
    return false;
  }
  final von = File(quelle ?? p.join(p.dirname(Platform.resolvedExecutable), brueckeExe));
  if (!von.existsSync()) return true;
  try {
    final a = File(kopie);
    if (a.lengthSync() != von.lengthSync()) return false;
    final x = a.readAsBytesSync();
    final y = von.readAsBytesSync();
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  } on FileSystemException {
    return false;
  }
}

/// Die Datei neben der Kopie der Brücke, in der der Pfad des AppImage steht:
/// Ohne die App neben sich kann die Brücke sie sonst nicht starten
/// (bruecke.dart, moocpStarten).
const appImageHinweis = 'appimage';

/// Der Schalter, mit dem die Deinstallation (installer/moocp.nsi) die
/// App aufruft: Einrichtung entfernen, ohne Fenster, dann enden (main.dart).
/// Steht auch in windows/runner/main.cpp: Dieser Aufruf läuft auch neben
/// einer laufenden App. Der alte Name bleibt, damit die Deinstallation einer
/// älteren Version weiter wirkt.
const claudeEntfernenSchalter = '--claude-entfernen';

/// Auskünfte der App über stdout, ohne Fenster (main.dart): die
/// Werkzeugliste für die Brücke (mcp/bruecke.dart) und die Version. Stehen
/// auch in windows/runner/main.cpp: ohne Einzelstart-Sperre und ohne
/// Konsole.
const werkzeuglisteSchalter = '--werkzeugliste';
const versionSchalter = '--version';

/// Die Brücke für KI-Werkzeuge, die MCP nur über stdio sprechen
/// (mcp/bruecke.dart): ein eigenes Programm neben der App, gebaut von
/// windows/bruecke.cmake, tool/linux_bau.sh und tool/mac_bau.sh.
final brueckeExe = Platform.isWindows ? 'moocp-bruecke.exe' : 'moocp-bruecke';

/// Ob die App aus einem AppImage läuft (Linux): Das Programm liegt dann in
/// einem Einhängepunkt, den es nur für die Dauer des Laufs gibt.
// An APPIMAGE inherited from another program does not count ([eigenesAppImage]).
bool imAppImage([Map<String, String>? umgebung]) =>
    Platform.isLinux && eigenesAppImage(umgebung ?? Platform.environment, Platform.resolvedExecutable) != null;

/// Wohin die Einträge der KI-Werkzeuge zeigen: auf die Brücke neben der
/// laufenden App. Läuft die App aus einem AppImage, gäbe es diesen Pfad nach dem
/// Ende nicht mehr; dann ist es eine Kopie der Brücke im Einstellungsordner
/// ([brueckeBereitstellen]).
String brueckenOrt({Map<String, String>? umgebung, String? einstellungen}) =>
    imAppImage(umgebung)
        ? p.join(einstellungen ?? einstellungenOrdner, 'bruecke', brueckeExe)
        : p.join(p.dirname(Platform.resolvedExecutable), brueckeExe);

/// Sorgt dafür, dass die Brücke unter [ziel] liegt, bevor ein Eintrag auf sie
/// zeigt. Null, wenn sie da ist; sonst ein Satz, warum nicht. Aus einem
/// AppImage kopiert sie die Brücke von dort an ihren dauerhaften Ort ([ziel]
/// steht dann im Einstellungsordner) und ersetzt eine ältere Kopie, damit sie
/// zur laufenden App gehört; sonst liegt sie schon neben der App.
String? brueckeBereitstellen(String ziel, {EinrichtungsUmgebung? umgebung, String? quelle}) {
  final u = umgebung ?? EinrichtungsUmgebung();
  if (u.bruecke == null && imAppImage(u.variablen)) {
    final von = File(quelle ?? p.join(p.dirname(Platform.resolvedExecutable), brueckeExe));
    if (von.existsSync()) {
      try {
        Directory(p.dirname(ziel)).createSync(recursive: true);
        final zwischen = File('$ziel.neu');
        von.copySync(zwischen.path);
        const UnixDateiRechte().chmod(zwischen.path, 0x1ed);
        zwischen.renameSync(ziel);
        _appImageHinweisSchreiben(ziel, u.variablen);
      } on FileSystemException {
        return 'Die Brücke ließ sich nicht an ihren dauerhaften Ort kopieren.';
      }
    }
  }
  return File(ziel).existsSync() ? null : '$brueckeExe fehlt neben moocp: moocp neu installieren.';
}

/// Wo das AppImage liegt, neben die Kopie der Brücke [ziel] geschrieben, damit
/// die Brücke die App starten kann (bruecke.dart, moocpStarten).
void _appImageHinweisSchreiben(String ziel, Map<String, String>? umgebung) {
  final hinweis = File(p.join(p.dirname(ziel), appImageHinweis))
    ..writeAsStringSync(umgebungsWert(umgebung ?? Platform.environment, 'APPIMAGE') ?? '', flush: true);
  const UnixDateiRechte().chmod(hinweis.path, 0x180);
}

/// Schreibt bei jedem Start im AppImage den Hinweis auf den jetzigen Ort neu,
/// auch wenn die Brücke selbst gleich geblieben ist: Dasselbe AppImage kann
/// unter einem anderen Namen oder an einem anderen Ort liegen, und das alte
/// wird vielleicht gelöscht. Nur wenn es die Kopie der Brücke gibt, auf die
/// der Hinweis gehört. Null, wenn nichts zu tun war oder es gelang; sonst ein
/// Satz, warum nicht (die Brücke fände die App dann nicht).
String? appImageHinweisAktualisieren({EinrichtungsUmgebung? umgebung, String? einstellungen}) {
  final u = umgebung ?? EinrichtungsUmgebung();
  if (u.bruecke != null || !imAppImage(u.variablen)) return null;
  final ziel = brueckenOrt(umgebung: u.variablen, einstellungen: einstellungen);
  if (!File(ziel).existsSync()) return null;
  try {
    _appImageHinweisSchreiben(ziel, u.variablen);
    return null;
  } on FileSystemException {
    return 'Der Ort des AppImage ließ sich nicht neben der Brücke festhalten.';
  }
}
