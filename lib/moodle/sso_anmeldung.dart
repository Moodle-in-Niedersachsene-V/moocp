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
import 'ausfuellhilfe.dart';
import 'instanzadresse.dart';
import 'moodle_antwort.dart' show MoodleFehler;
import 'selbstanmeldung.dart';

/// Was von einer SSO-Sitzung gespeichert wird (E41, anmeldedaten.dart): die
/// Cookies der Instanz und die Instanzadresse, an die allein sie gehen.
typedef SsoStand = ({String instanzadresse, Map<String, String> cookies});

/// Warum eine SSO-Anmeldung ohne Ergebnis endete.
enum SsoAbbruchGrund {
  browserGeschlossen('Browser geschlossen'),
  inDerApp('in der App abgebrochen'),
  zeit('Zeit abgelaufen'),
  uebergabe('an die Lehrkraft übergeben');

  const SsoAbbruchGrund(this.text);

  /// Der feste Text für Protokoll und Meldung.
  final String text;
}

/// Die Anmeldung endete, ohne dass sie gelang.
class SsoAbgebrochen extends MoodleFehler {
  SsoAbgebrochen(this.grund)
    : super(
        'Die Anmeldung im Browser wurde nicht abgeschlossen (${grund.text}).',
      );
  final SsoAbbruchGrund grund;
}

/// Ob [navigation] das Ende der Anmeldung ist: der erste Wechsel des Browsers
/// auf einen Pfad der Instanz [basis] außerhalb von `/login/`, `/auth/` und des
/// OAuth2-Rücksprungs. Davor liegt der Weg über den Anbieter, der der App
/// nichts angeht. Schema, Rechner, Port, Benutzerkennung, Basispfad und
/// Normalform prüft [Instanzadresse] (E40).
bool ssoAbgeschlossen(Uri navigation, Uri basis) {
  final instanz = Instanzadresse.ausEingabe('$basis', http: basis.scheme == 'http');
  if (instanz == null) return false;
  final pfad = instanz.relativ('$navigation')?.split('?').first;
  if (pfad == null) return false;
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
/// Die Adresse der Anmeldeseite ist die der Instanz. Mit [ausfuellen] trägt die
/// App die hinterlegten Zugangsdaten des Anbieters ein (ausfuellhilfe.dart);
/// geklickt und abgesendet wird von der Lehrkraft. Nur mit [selbst] tut die App
/// beides selbst (selbstanmeldung.dart).
Future<Map<String, String>> ssoBrowserAnmelden({
  required Uri basis,
  required AnmeldeBrowserStarter starter,
  Future<void>? abbruch,
  Duration frist = ssoFristStandard,
  AusfuellAuftrag? ausfuellen,
  SelbstAuftrag? selbst,
}) async {
  final instanz = Instanzadresse.ausEingabe('$basis', http: basis.scheme == 'http') ??
      (throw MoodleFehler('Ungültige Moodle-Adresse für die Anmeldung im Browser.'));
  final browser = await starter.oeffnen(Uri.parse(instanz.absolut('/login/index.php')));
  final ende = Completer<SsoAbbruchGrund?>();
  StreamSubscription<Uri>? abo;
  StreamSubscription<({String seite, String ziel})>? anforderungen;
  Timer? uhr;
  // Für den Anbieter-Knopf: ob die Anmeldeseite sich vor dem Anbieter gezeigt
  // hat (sonst leitet sie sofort weiter), und welcher Knopf angefordert wurde.
  var anbieterErreicht = false;
  var anmeldeseiteGesehen = false;
  String? knopf;
  bool anmeldeseite(String adresse) => instanz.relativ(adresse)?.split('?').first == '/login/index.php';
  try {
    abo = browser.navigationen.listen((u) {
      if (u.host.isNotEmpty && instanz.relativ('$u') == null) anbieterErreicht = true;
      if (!anbieterErreicht && anmeldeseite('$u')) anmeldeseiteGesehen = true;
      if (!ende.isCompleted && ssoAbgeschlossen(u, basis)) ende.complete(null);
    });
    anforderungen = browser.anforderungen.listen((a) {
      if (anmeldeseite(a.seite)) knopf = anbieterKnopf(a.ziel, instanz) ?? knopf;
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
    if (ausfuellen != null) {
      unawaited(ausfuellhilfe(browser, basis, ausfuellen, ende.future));
    }
    if (selbst != null) {
      unawaited(
        selbstAnmelden(browser, instanz, selbst, ende.future).then((aufgegeben) {
          if (aufgegeben && !ende.isCompleted) ende.complete(SsoAbbruchGrund.uebergabe);
        }),
      );
    }
    final grund = await ende.future;
    if (grund != null) throw SsoAbgebrochen(grund);
    final cookies = await browser.cookies(basis);
    if (cookies.isEmpty) {
      throw MoodleFehler(
        'Nach der Anmeldung hat der Browser kein Cookie der Moodle-Seite.',
      );
    }
    ausfuellen?.knopf = anmeldeseiteGesehen ? knopf : '';
    return cookies;
  } finally {
    // Auch nach einem Fehler endet die Ausfüllhilfe.
    if (!ende.isCompleted) ende.complete(SsoAbbruchGrund.inDerApp);
    uhr?.cancel();
    await abo?.cancel();
    await anforderungen?.cancel();
    await browser.schliessen();
  }
}
