// Die Naht zu einem Protokoll der Fernsteuerung: Ein Adapter übersetzt die
// Verben des gesteuerten Browsers (gesteuerter_browser.dart) in sein
// Protokoll. Ablauf, Start, Aufräumen und jede Entscheidung liegen davor; ein
// weiteres Protokoll braucht nur einen Adapter. Heute gibt es einen:
// cdp_adapter.dart für Edge, Chrome und Chromium. Tests setzen einen
// nachgebauten ein.

import 'dart:typed_data';

import '../plattform/browser_start.dart';
import 'browser_entscheidung.dart';
import 'netzsperre.dart';

/// Was ein Adapter kann. Die Abläufe entscheiden danach, nie nach dem Namen
/// des Browsers.
class BrowserFaehigkeiten {
  const BrowserFaehigkeiten({
    required this.druckEmulation,
    required this.anfrageRumpf,
    required this.cookieZugriff,
    required this.abgeschotteteRahmen,
  });

  /// Das Druckmedium lässt sich vortäuschen („wie gedruckt“).
  final bool druckEmulation;

  /// Der Browser nennt den Inhalt einer angehaltenen Anfrage. Ohne das ist er
  /// unbekannt, und die Anfrage wird gesperrt (browser_entscheidung.dart).
  final bool anfrageRumpf;

  /// Die Cookies eines Rechners lassen sich lesen (SSO-Anmeldung).
  final bool cookieZugriff;

  /// Angehalten werden auch die Anfragen abgeschotteter Rahmen. Ohne das gibt
  /// es keine Bildschirmfotos (A1).
  final bool abgeschotteteRahmen;
}

/// Ein Bereich der Seite in CSS-Pixeln.
typedef Ausschnitt = ({double x, double y, double breite, double hoehe});

/// Ein Cookie des Browsers.
typedef BrowserCookie = ({String name, String wert, String domain});

/// Eine angehaltene Anfrage und der Weg, sie zu beantworten.
class GehalteneAnfrage {
  const GehalteneAnfrage(this.anfrage, this.beantworten);
  final BrowserAnfrage anfrage;

  /// Setzt [BrowserEntscheidung] im Browser um; scheitert mit MoodleFehler,
  /// wenn er die Antwort nicht annimmt.
  final Future<void> Function(BrowserEntscheidung entscheidung) beantworten;
}

/// Die Fernsteuerung eines laufenden Browsers. Befehle scheitern als
/// MoodleFehler.
abstract interface class BrowserAdapter {
  BrowserFaehigkeiten get faehigkeiten;

  /// Baut den Steuerkanal auf, prüft ihn und hängt sich an die eine Seite des
  /// Browsers [name]. Kommt der Kanal nicht binnen [grenze] zustande,
  /// scheitert der Aufruf, ohne etwas zu laden; einen zweiten Weg gibt es
  /// nicht.
  Future<void> verbinden(String name, Duration grenze);

  /// Erfüllt sich, wenn der Steuerkanal endet.
  Future<void> get verbindungBeendet;

  /// Schließt, was am Abfangen vorbeigeht und die Startschalter nicht schon
  /// schließen (WebRTC), und prüft über [sperre], dass die Netzanfragen des
  /// Browsers den gesperrten Proxy der App erreichen. Scheitert die Prüfung,
  /// scheitert der Aufruf binnen [grenze], ohne etwas von Moodle zu laden (fail
  /// closed). Nur für Bildschirmfotos.
  Future<void> netzAbriegeln(Netzsperre sperre, {required Duration grenze});

  /// Hält ab jetzt jede Anfrage des Browsers an, auch die abgeschotteter
  /// Rahmen ([BrowserFaehigkeiten.abgeschotteteRahmen]), und gibt sie an
  /// [abnehmer].
  Future<void> anfragenHalten(void Function(GehalteneAnfrage g) abnehmer);

  Future<void> fensterSetzen(int breite, int hoehe);

  /// [skript] läuft in jeder Seite, bevor ihre eigenen Skripte laufen.
  Future<void> vorJederSeite(String skript);

  /// Lässt die Seite [adresse] laden, ohne auf das Ende zu warten.
  Future<void> navigieren(String adresse);

  /// Meldet jedes Ende des Ladens der Seite.
  Stream<void> get seiteGeladen;

  /// Der Wert des Skripts [js] in der Seite; ein Versprechen wird abgewartet.
  Future<Object?> auswerten(String js);

  /// Der Bereich [a] der Seite als PNG.
  Future<Uint8List> aufnehmen(Ausschnitt a);

  Future<void> druckEmulieren();

  /// Beginnt, [navigationen] und [seiteGeschlossen] zu melden.
  Future<void> navigationenVerfolgen();

  /// Jede Navigation des obersten Rahmens; der Strom puffert, bis jemand
  /// zuhört.
  Stream<Uri> get navigationen;

  /// Jede Navigation, die eine Seite im obersten Rahmen anfordert (ein Klick,
  /// ein Formular, ein Skript), auch eine, die gleich weiterleitet und deshalb
  /// nie in [navigationen] steht: die Adresse der Seite und das Ziel, roh.
  Stream<({String seite, String ziel})> get anforderungen;

  /// Erfüllt sich, wenn die Seite oder der Browser zu ist.
  Future<void> get seiteGeschlossen;

  /// Die Cookies, die der Browser an [adresse] sendet.
  Future<List<BrowserCookie>> cookies(Uri adresse);

  /// Bittet den Browser, sich zu beenden, und schließt den Steuerkanal. Wirft
  /// nie; den Prozess und das Profil räumt der gesteuerte Browser auf.
  Future<void> beenden();
}

/// Baut den Adapter zu einem gestarteten Browser.
typedef BrowserAdapterBau = BrowserAdapter Function(BrowserProzess prozess);
