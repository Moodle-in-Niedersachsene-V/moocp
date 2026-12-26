// Gestaffelte Abfrageabstände (progressive Polling-Stufen) für interne
// Warteschleifen, die kein absichtlicher Fehlklick-Schutz sind: schnelle
// Vorgänge enden ohne unnötige feste Pause, lange Vorgänge schonen Server
// und System mit demselben Höchstabstand wie bisher.

/// Liefert die Wartezeit für Versuch [schritt] (ab 0), höchstens [maximum].
/// Ist [maximum] kleiner als die Stufe (etwa `Duration.zero` in Tests),
/// gilt [maximum].
Duration naechsterTakt(int schritt, Duration maximum, {required List<Duration> stufen}) {
  if (stufen.isEmpty || maximum <= Duration.zero) return maximum;
  final idx = schritt < 0
      ? 0
      : schritt < stufen.length
      ? schritt
      : stufen.length - 1;
  final stufe = stufen[idx];
  return stufe < maximum ? stufe : maximum;
}

/// Stufen für Moodle-Hintergrundvorgänge (Sicherung, Wiederherstellung).
const moodleAbfrageStufen = <Duration>[
  Duration(milliseconds: 200),
  Duration(milliseconds: 400),
  Duration(milliseconds: 800),
  Duration(milliseconds: 1500),
  Duration(seconds: 3),
];

/// Stufen für schnelle lokale Verbindungen (CDP-Ziel, Plugin-Start).
const lokalSchnellStufen = <Duration>[
  Duration(milliseconds: 15),
  Duration(milliseconds: 30),
  Duration(milliseconds: 60),
  Duration(milliseconds: 100),
];

/// Stufen für lokale Bereitschaftsprüfungen (Brücke wartet auf App).
const lokalBereitStufen = <Duration>[
  Duration(milliseconds: 50),
  Duration(milliseconds: 100),
  Duration(milliseconds: 200),
  Duration(milliseconds: 500),
];

/// Stufen für Dateisperren beim Aufräumen (Browser-Profil löschen).
const dateiSperreStufen = <Duration>[
  Duration(milliseconds: 25),
  Duration(milliseconds: 50),
  Duration(milliseconds: 100),
  Duration(milliseconds: 200),
  Duration(milliseconds: 500),
];
