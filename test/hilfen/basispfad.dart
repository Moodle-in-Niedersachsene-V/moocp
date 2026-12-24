// Sicherheitstests, die zweimal laufen: gegen ein Moodle auf der Wurzel seines
// Rechners und gegen eines in einem Unterordner (E40). Die Doppel antworten nur
// unter dem Basispfad; alles außerhalb ist ein 404, so fällt eine Anfrage auf,
// die den Basispfad verloren oder verdoppelt hat.
import 'dart:io';

import 'package:moocp/moodle/instanzadresse.dart';

/// Die Basispfade, gegen die jede so gebaute Gruppe läuft.
const basispfade = ['', '/schule'];

/// Der Basispfad für die Tests der einzelnen Werkzeuge: nur der strengere Fall
/// im Unterordner. Dort fällt ein verlorener wie ein doppelter Basispfad auf; dass
/// dieselben Wege auf der Wurzel gehen, halten die Tests mit [basispfade].
const werkzeugBasispfade = ['/schule'];

/// Der Rechner der Instanz in Tests mit Adressen aus Inhalten.
const rechner = 'https://moodle.example';

/// Die Instanz unter [basispfad], auf [von] statt [rechner], etwa mit Port.
Instanzadresse instanzUnter(String basispfad, {String von = rechner}) =>
    Instanzadresse.ausEingabe('$von$basispfad')!;

/// Die Formen einer Adresse auf den Moodle-Pfad [pfad] unter dem Basispfad [b]:
/// A ganze Adresse, W ab der Wurzel des Rechners mit Basispfad, F ab der Wurzel
/// ohne Basispfad, G ohne Schema, H ohne Schema auf anderem Rechner, X anderer
/// Rechner, S Nachbarordner, O ganze Adresse des Rechners ohne Basispfad.
Map<String, String> adressformen(String b, String pfad) => {
      'A': '$rechner$b$pfad',
      'W': '$b$pfad',
      'F': pfad,
      'G': '//moodle.example$b$pfad',
      'H': '//fremd.example$b$pfad',
      'X': 'https://fremd.example$b$pfad',
      'S': '/schule2$pfad',
      'O': '$rechner$pfad',
      'Schema groß': 'HTTPS://moodle.example$b$pfad',
      'Port': 'https://moodle.example:8443$b$pfad',
      'Standardport': 'https://moodle.example:443$b$pfad',
      'Schema falsch': 'http://moodle.example$b$pfad',
      'Benutzerkennung': 'https://lehrkraft@moodle.example$b$pfad',
      'Anker': '$rechner$b$pfad#teil',
    };

/// Die Formen, die unter jedem Basispfad zur Instanz gehören.
const eigeneFormen = ['A', 'W', 'G', 'Schema groß', 'Standardport', 'Anker'];

/// Die Formen, die unter dem Basispfad [b] nicht zur Instanz gehören. Auf der
/// Wurzel sind F und S eigene Pfade und O ist A. O ist unter einem Basispfad
/// die Form, die eine Prüfung nur auf Rechner und `/pluginfile.php/` sammelt.
List<String> fremdeFormen(String b) =>
    ['X', 'H', 'Port', 'Schema falsch', 'Benutzerkennung', if (b.isNotEmpty) ...['F', 'S', 'O']];

/// Der Name der Gruppe für [basispfad].
String unterBasispfad(String basispfad) =>
    basispfad.isEmpty ? 'Moodle auf der Wurzel' : 'Moodle unter $basispfad';

/// Der Moodle-Pfad samt Query einer Anfrage [req] an ein Doppel unter
/// [basispfad], oder null, wenn sie außerhalb liegt.
String? moodleAdresseVon(HttpRequest req, String basispfad) {
  var pfad = req.uri.path;
  if (basispfad.isNotEmpty) {
    if (pfad == basispfad) {
      pfad = '/';
    } else if (pfad.startsWith('$basispfad/')) {
      pfad = pfad.substring(basispfad.length);
    } else {
      return null;
    }
  }
  return req.uri.hasQuery ? '$pfad?${req.uri.query}' : pfad;
}
