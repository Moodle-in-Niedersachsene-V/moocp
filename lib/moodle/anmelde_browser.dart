// Der Browser der SSO-Anmeldung (E41): Die App startet ihn selbst, sichtbar
// und mit einem frischen Wegwerf-Profil, öffnet die Anmeldeseite der Instanz,
// und die Lehrkraft meldet sich darin an -- sie klickt den Knopf ihres
// Anbieters selbst. Die App sieht nur, wohin der Browser oben im Fenster
// navigiert, und liest am Ende die Cookies der Instanz.
//
// Die Schnittstelle ist unabhängig vom Hersteller ([AnmeldeBrowser]) und
// beschreibt, was die Anmeldung vom Browser braucht. Umgesetzt ist sie auf dem
// gesteuerten Browser (anmelde_browser_gesteuert.dart), wie die
// Bildschirmfotos: gleiche Wahl, gleicher Start, über die Pipe, nie über einen
// Port (E18, E28). Ein anderer Browser (Firefox) braucht keine zweite
// Anmeldung, sondern einen Adapter (browser_adapter.dart).
//
// Anders als bei den Bildschirmfotos hält die App hier keine Anfrage an: Wohin
// die Seiten des Anbieters laden, ist vorab nicht bekannt, und der Browser
// gehört der Lehrkraft für diese eine Anmeldung. Dafür gilt:
//   - Der Browser bekommt nie ein Cookie von der App; er legt die Sitzung
//     selbst an.
//   - Die App liest Cookies nur für den einen Rechner der Instanz, nie die
//     des Anbieters.
//   - Kein Fenster-Trick, kein Klick, kein Absenden: Die App schreibt nichts in
//     den Browser außer der Startadresse. Einzige Ausnahme ist die
//     Ausfüllhilfe (ausfuellhilfe.dart), wenn die Lehrkraft Zugangsdaten
//     hinterlegt hat.
//   - Das Profil ist ein Wegwerf-Ordner; Browser und Ordner verschwinden nach
//     jeder Anmeldung, auch bei Fehler und Abbruch.

/// Ein laufender Anmelde-Browser.
abstract interface class AnmeldeBrowser {
  /// Jede Navigation des obersten Rahmens (nicht eingebetteter Rahmen), mit der
  /// Adresse, die der Browser dann zeigt. Der Strom puffert, bis jemand
  /// zuhört: Eine Navigation vor dem Zuhören geht nicht verloren.
  Stream<Uri> get navigationen;

  /// Erfüllt sich, wenn der Browser oder sein Fenster zu ist, ohne dass die
  /// App es verlangt hat (die Lehrkraft hat ihn geschlossen).
  Future<void> get geschlossenVonLehrkraft;

  /// Die Cookies, die der Browser an [instanz] sendet, als Name und Wert --
  /// nur für diesen einen Rechner, nie die eines Anbieters.
  Future<Map<String, String>> cookies(Uri instanz);

  /// Der Wert des Skripts [js] in der Seite; nur für die Ausfüllhilfe.
  Future<Object?> auswerten(String js);

  /// Beendet den Browser und löscht sein Profil. Mehrfach aufrufbar.
  Future<void> schliessen();
}

/// Öffnet einen [AnmeldeBrowser].
abstract interface class AnmeldeBrowserStarter {
  /// Startet den Browser sichtbar und lässt ihn [adresse] laden. Scheitert mit
  /// [MoodleFehler], wenn es keinen passenden Browser gibt (keiner da, oder die
  /// Verwaltung hat die Fernsteuerung abgeschaltet) oder er nicht startet;
  /// einen Ersatzweg gibt es nicht. Dann ist nichts mehr zu schließen.
  Future<AnmeldeBrowser> oeffnen(Uri adresse);
}
