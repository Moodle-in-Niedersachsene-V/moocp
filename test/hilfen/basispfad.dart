// Sicherheitstests, die zweimal laufen: gegen ein Moodle auf der Wurzel seines
// Rechners und gegen eines in einem Unterordner (E40). Die Doppel antworten nur
// unter dem Basispfad; alles außerhalb ist ein 404, so fällt eine Anfrage auf,
// die den Basispfad verloren oder verdoppelt hat.
import 'dart:io';

/// Die Basispfade, gegen die jede so gebaute Gruppe läuft.
const basispfade = ['', '/schule'];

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
