# E3 Sperrliste und Positivliste, beide im Code

Status: gilt.

## Entscheidung

Die Positivliste (`lib/moodle/moodle_zugang.dart`) ist die eigentliche Grenze; die Sperrliste (`lib/moodle/sperrliste.dart`) greift davor, damit eine zu weit gefasste Positivregel nichts Personenbezogenes durchlässt. Die einzige Ausnahme der Sperrliste für die eingebauten Werkzeuge (Definition von Bewertungsschemata) hebt nur die Notenregel auf. Eine zweite gilt nur für einen eigenen Aufrufer der App, die Datenschutzprüfung der Plugins und der Gruppennamen (E36, E33): Er liest die Teilnehmendenseite eines Kurses in genau einer Form (`teilnehmendenseiteLesen`), die Sperrliste hebt dafür nur die Regel für Seiten zu Personen auf, und die Positivliste hat dafür eine Regel, die für keinen anderen Aufrufer gilt. Ein dritter eigener Aufrufer ist `voraussetzungen_setzen`: Nur er speichert das Formular einer bestehenden Aktivität jeder Art (`update`, kein `add`, Feld der Voraussetzungen), denn Voraussetzungen gibt es an allen Aktivitäten, die übrigen Schreibregeln dagegen nur für gemessene Arten. Eine Adresse kommt nur zusammen mit dem Werkzeug in die Positivliste, das sie braucht – nie eine Freigabe ohne Aufrufer. `test/sperrliste_test.dart` hält beide Listen gegeneinander.

Ändert sich eine der Listen (oder `lib/moodle/browserliste.dart`), zieht die Zusammenfassung „Sperrliste und Positivliste“ in der README im selben Zug nach.
