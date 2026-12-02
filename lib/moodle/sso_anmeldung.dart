// Der Ablauf der SSO-Anmeldung (E41), unabhängig vom Browserhersteller: Die
// App öffnet die Anmeldeseite der Instanz in ihrem Anmelde-Browser
// (anmelde_browser.dart), die Lehrkraft meldet sich dort an, und sobald der
// Browser wieder auf einer Moodle-Seite der Instanz steht, nimmt die App die
// Cookies der Instanz, schließt den Browser und löscht sein Profil.
//
// Hier steht nur die Entscheidung, wann die Anmeldung fertig ist, und das
// Aufräumen. Die Prüfung der Sitzung mit einer eigenen Anfrage und das
// Protokoll stehen in MoodleZugang.ssoAnmelden.

import 'dart:async';

import 'anmelde_browser.dart';
import 'moodle_zugang.dart' show MoodleFehler;

/// Warum eine SSO-Anmeldung ohne Ergebnis endete.
enum SsoAbbruchGrund {
  browserGeschlossen('Browser geschlossen'),
  inDerApp('in der App abgebrochen'),
  zeit('Zeit abgelaufen');

  const SsoAbbruchGrund(this.text);

  /// Der feste Text für Protokoll und Meldung.
  final String text;
}

/// Die Lehrkraft hat die Anmeldung beendet, ohne dass sie gelang.
class SsoAbgebrochen extends MoodleFehler {
  SsoAbgebrochen(this.grund)
    : super(
        'Die Anmeldung über die Moodle-Seite wurde nicht abgeschlossen (${grund.text}).',
      );
  final SsoAbbruchGrund grund;
}

/// Ob [navigation] das Ende der Anmeldung ist: der erste Wechsel des Browsers
/// auf einen Pfad der Instanz [basis] außerhalb von `/login/`, `/auth/` und des
/// OAuth2-Rücksprungs. Davor liegt der Weg über den Anbieter, der der App
/// nichts angeht. Gleiches Schema, gleicher Rechner und gleicher Port;
/// Benutzerkennung in der Adresse zählt nie.
bool ssoAbgeschlossen(Uri navigation, Uri basis) {
  if (navigation.scheme != basis.scheme ||
      navigation.host.toLowerCase() != basis.host.toLowerCase() ||
      navigation.port != basis.port ||
      navigation.userInfo.isNotEmpty) {
    return false;
  }
  final pfad = navigation.path.isEmpty ? '/' : navigation.path;
  return !(pfad.startsWith('/login/') ||
      pfad.startsWith('/auth/') ||
      pfad == '/admin/oauth2callback.php');
}

/// So lange darf eine Anmeldung dauern (Anbieter mit zweitem Faktor, Suche nach
/// dem Schlüssel); danach gilt sie als abgebrochen und der Browser geht zu.
const ssoFristStandard = Duration(minutes: 15);

/// Führt die Anmeldung im Browser aus und gibt die Cookies der Instanz zurück.
/// Der Browser ist danach zu und sein Profil gelöscht, in jedem Fall: bei
/// Erfolg, Fehler, Schließen durch die Lehrkraft und [abbruch]. Wirft
/// [SsoAbgebrochen], wenn die Lehrkraft aufgibt oder die [frist] abläuft, sonst
/// [MoodleFehler].
///
/// Die Adresse der Anmeldeseite ist die der Instanz; ihr Ziel öffnet die App nie
/// selbst, und geklickt wird nur von der Lehrkraft.
Future<Map<String, String>> ssoBrowserAnmelden({
  required Uri basis,
  required AnmeldeBrowserStarter starter,
  Future<void>? abbruch,
  Duration frist = ssoFristStandard,
}) async {
  final browser = await starter.oeffnen(basis.resolve('/login/index.php'));
  final ende = Completer<SsoAbbruchGrund?>();
  StreamSubscription<Uri>? abo;
  Timer? uhr;
  try {
    abo = browser.navigationen.listen((u) {
      if (!ende.isCompleted && ssoAbgeschlossen(u, basis)) ende.complete(null);
    });
    unawaited(
      browser.geschlossenVonLehrkraft.then((_) {
        if (!ende.isCompleted) {
          ende.complete(SsoAbbruchGrund.browserGeschlossen);
        }
      }),
    );
    if (abbruch != null) {
      unawaited(
        abbruch.then((_) {
          if (!ende.isCompleted) ende.complete(SsoAbbruchGrund.inDerApp);
        }),
      );
    }
    uhr = Timer(frist, () {
      if (!ende.isCompleted) ende.complete(SsoAbbruchGrund.zeit);
    });
    final grund = await ende.future;
    if (grund != null) throw SsoAbgebrochen(grund);
    final cookies = await browser.cookies(basis);
    if (cookies.isEmpty) {
      throw MoodleFehler(
        'Nach der Anmeldung hat der Browser kein Cookie der Moodle-Seite.',
      );
    }
    return cookies;
  } finally {
    uhr?.cancel();
    await abo?.cancel();
    await browser.schliessen();
  }
}
