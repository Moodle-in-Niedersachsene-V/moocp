// Allgemeiner Low-Level-Formular-Transport für Moodle-Schreibwerkzeuge (E2, E37).
//
// Kapselt das Formular-Datenmodell, Abrufen, Nachfordern wiederholter Felder
// (`repeat_elements`), Hochladen in Entwurfsbereiche, Setzen von Editorfeldern
// und Dateibereichen, Absenden (einschließlich `mod_subcourse`-Schutz nach E2
// und SCORM-Schutz), Senden einzelner Formulare/Dienste (ehemals `senden.dart`),
// Zurücklesen (`Probe`, `zuruecklesen`), `FormularAbgelehnt` (E37) sowie
// Pfad- und Editor-Helfer.
//
// Frei von den großen Werkzeug-Abläufen (Aktivität anlegen, Ordner ändern,
// E34-Übergabe) und frei von `formular_lesen.dart`, sodass Fachmodule azyklisch
// allein auf diesem Transport aufsetzen können.

export 'formular.dart' show istEntwurfsId;
export 'moodle_antwort.dart' show FormularAbgelehnt, aktionsPfad, linkPfad;
export 'schreibdatensatz.dart' show normalisiert;
export 'formular_transport/helfer.dart' hide istDatei, pfadName;
export 'formular_transport/transport.dart';
export 'formular_transport/probe_und_fuellen.dart';
