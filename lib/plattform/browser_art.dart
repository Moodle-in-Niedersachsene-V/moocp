// Eine Browserart an einer Stelle: Name, Protokoll der Fernsteuerung, Schalter,
// Richtlinie, wo das Programm je System liegt und ihr Rang in der Suche. Eine
// neue Art kommt hier dazu; wie ein System danach sucht, steht in
// browser_suche.dart, wie die App ein Protokoll spricht, in seinem Adapter
// (lib/moodle/cdp_adapter.dart).

import 'dart:io' show Platform;

/// Wie die App einen Browser fernsteuert. Je Protokoll gibt es einen Adapter
/// (lib/moodle/browser_adapter.dart).
enum BrowserProtokoll {
  /// DevTools-Protokoll über die Pipe des Browsers, nie über einen Port
  /// (E6, E18, E28).
  cdp,
}

/// Wofür ein Browser gestartet wird.
enum BrowserZweck {
  /// Bildschirmfotos (E18): immer ohne Fenster.
  aufnahme,

  /// SSO-Anmeldung (E41): sichtbar, die Lehrkraft arbeitet in dem Fenster.
  anmeldung,
}

/// Fenster eines Bildschirmfotos in CSS-Pixeln: Moodle zeigt dabei das Layout
/// eines Bildschirms, nicht das eines Telefons.
const int aufnahmeBreite = 1280, aufnahmeHoehe = 900;

/// Wo ein Browser unter Windows liegt: Name der exe (App Paths der
/// Registrierung), Ordner unter den Programmordnern und Schlüssel seiner
/// Richtlinien.
typedef WindowsOrt = ({String exe, List<String> ordner, String richtlinien});

/// Wo ein Browser unter macOS liegt: Name von Programmbündel und Programm, und
/// die Domäne seiner verwalteten Einstellungen.
typedef MacOrt = ({String app, String domaene});

/// Wo ein Browser unter Linux liegt: die Namen im Suchpfad und die Ordner mit
/// verwalteten Richtlinien.
typedef LinuxOrt = ({List<String> namen, List<String> richtlinien});

/// Die Richtlinien der Verwaltung, die den Proxy eines Browsers festlegen
/// (Chrome, Edge, Chromium). Sie überstimmen die Schalter der App, auch nur
/// für einzelne Adressen (PAC); ob der Proxy vom Schalter kommt, sagt die
/// Startprüfung (netzsperre.dart) erst nach dem Start, und der Browser baut
/// davor schon Verbindungen auf. Darum gilt jede dieser Richtlinien, mit jedem
/// Wert, als Grund, kein Bildschirmfoto zu machen (E28).
const proxyRichtlinien = [
  'ProxySettings',
  'ProxyMode',
  'ProxyServer',
  'ProxyPacUrl',
  'ProxyBypassList',
  'ProxyServerMode',
];

/// Ob [schalter] die Fernsteuerung anders öffnet als über die Pipe (ein Port
/// oder seine Adresse). Ein Port erreichte jedes Konto des Rechners (E18);
/// solche Schalter nimmt die App über keinen Weg an, auch nicht im Test.
bool fernsteuerungOhnePipe(String schalter) =>
    schalter.startsWith('--remote-debugging-') && schalter.split('=').first != '--remote-debugging-pipe';

/// Eine Browserart, mit der Bildschirmfotos und SSO-Anmeldung laufen. Die
/// Reihenfolge der Aufzählung ist der Rang in der Suche; eine weitere Art
/// kommt ans Ende.
enum BrowserArt {
  edge(
    anzeige: 'Microsoft Edge',
    protokoll: BrowserProtokoll.cdp,
    richtlinie: 'RemoteDebuggingAllowed',
    windows: (
      exe: 'msedge.exe',
      ordner: ['Microsoft', 'Edge', 'Application'],
      richtlinien: r'SOFTWARE\Policies\Microsoft\Edge',
    ),
    mac: (app: 'Microsoft Edge', domaene: 'com.microsoft.Edge'),
    linux: (
      namen: ['microsoft-edge', 'microsoft-edge-stable', 'msedge'],
      richtlinien: ['/etc/opt/edge/policies/managed'],
    ),
  ),
  chrome(
    anzeige: 'Google Chrome',
    protokoll: BrowserProtokoll.cdp,
    richtlinie: 'RemoteDebuggingAllowed',
    windows: (
      exe: 'chrome.exe',
      ordner: ['Google', 'Chrome', 'Application'],
      richtlinien: r'SOFTWARE\Policies\Google\Chrome',
    ),
    mac: (app: 'Google Chrome', domaene: 'com.google.Chrome'),
    linux: (
      namen: ['google-chrome', 'google-chrome-stable', 'chrome'],
      richtlinien: ['/etc/opt/chrome/policies/managed'],
    ),
  ),

  /// Unter Windows nicht gesucht.
  chromium(
    anzeige: 'Chromium',
    protokoll: BrowserProtokoll.cdp,
    richtlinie: 'RemoteDebuggingAllowed',
    windows: null,
    mac: (app: 'Chromium', domaene: 'org.chromium.Chromium'),
    linux: (
      namen: ['chromium', 'chromium-browser'],
      richtlinien: ['/etc/chromium/policies/managed'],
    ),
  );

  const BrowserArt({
    required this.anzeige,
    required this.protokoll,
    required this.richtlinie,
    required this.windows,
    required this.mac,
    required this.linux,
  });

  /// Der Name, wie ihn die Lehrkraft in Meldungen liest.
  final String anzeige;
  final BrowserProtokoll protokoll;

  /// Name der Richtlinie, mit der die Verwaltung die Fernsteuerung abschaltet.
  final String richtlinie;

  /// null: Auf diesem System gibt es die Art nicht.
  final WindowsOrt? windows;
  final MacOrt? mac;
  final LinuxOrt? linux;

  /// Die Schalter, mit denen die Art für [zweck] startet, mit dem Wegwerf-Profil
  /// im Ordner [profil]. Nie ein Port: Die Steuerung läuft über die Pipe
  /// (`--remote-debugging-pipe`, fd 3 und 4). Der Browser startet mit
  /// about:blank: Die Steuerung steht, bevor eine Seite geladen wird.
  /// [ohneFenster] gilt nur für die Anmeldung und nur für die Selbstanmeldung
  /// (E41); ein Bildschirmfoto hat nie ein Fenster.
  ///
  /// Ein Bildschirmfoto braucht [proxy], die Adresse des gesperrten Proxys der
  /// App (netzsperre.dart): Alles, was der Browser am Abfangen vorbei aufbauen
  /// will, landet dort und wird abgewiesen (E28); nur was die App erlaubt, geht
  /// weiter (MathJax, netzsperre.dart). Die Anmeldung nimmt ihn nicht: Dort
  /// lädt die Lehrkraft echte Seiten (E41).
  ///
  /// [macos] (Vorgabe: dieses System) ergänzt für das Bildschirmfoto den
  /// Schalter gegen die Schlüsselbund-Abfrage „Safe Storage“: Das Wegwerf-Profil
  /// speichert nichts, die Abfrage hielte nur den Start auf (#544). Auf Linux
  /// und Windows bleiben die Schalter unverändert.
  List<String> schalter(
    BrowserZweck zweck, {
    required String profil,
    bool ohneFenster = false,
    String? proxy,
    bool? macos,
  }) => switch (protokoll) {
    BrowserProtokoll.cdp => [
      if (zweck == BrowserZweck.aufnahme || ohneFenster) '--headless=new',
      '--remote-debugging-pipe',
      '--user-data-dir=$profil',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-extensions',
      '--disable-sync',
      '--disable-default-apps',
      '--disable-component-update',
      ...switch (zweck) {
        BrowserZweck.aufnahme => [
          '--disable-background-networking',
          '--mute-audio',
          if (macos ?? Platform.isMacOS) ...['--use-mock-keychain', '--password-store=basic'],
          '--hide-scrollbars',
          '--window-size=$aufnahmeBreite,$aufnahmeHoehe',
          ..._netzSchalter(proxy),
        ],
        BrowserZweck.anmeldung => const [
          '--password-store=basic',
          '--window-size=1000,900',
        ],
      },
      'about:blank',
    ],
  };
}

/// Die Schalter, die den Browser eines Bildschirmfotos vom Netz abschneiden:
/// ein Proxy, der nichts weiterleitet (auch nicht zu 127.0.0.1: `<-loopback>`
/// nimmt die Ausnahme für diesen Rechner zurück), keine Namensauflösung im
/// Browser (Namen löst der Proxy der App auf, wenn er etwas erlaubt), kein DNS
/// über HTTPS an einen Dritten, kein UDP außerhalb des Proxys für WebRTC und
/// keine abgeschotteten Rahmen in eigenem Prozess (`IsolateSandboxedIframes`:
/// Deren Skript startet, bevor die App ihnen WebRTC nehmen kann,
/// cdp_adapter.dart). Ohne [proxy] gibt es keine Aufnahme.
List<String> _netzSchalter(String? proxy) {
  if (proxy == null) {
    throw ArgumentError('Ein Bildschirmfoto braucht den gesperrten Proxy der App (E28).');
  }
  return [
    '--proxy-server=$proxy',
    '--proxy-bypass-list=<-loopback>',
    '--force-webrtc-ip-handling-policy=disable_non_proxied_udp',
    '--disable-features=DnsOverHttps,IsolateSandboxedIframes',
    // Auch ein Rechnername ist eine Anfrage (DNS), selbst wenn die Verbindung am
    // Proxy endet und der Name dort nichts nützt.
    '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
  ];
}
