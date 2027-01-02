# E53 Skills nach Bundesland und Schulform

Status: gilt.

## Entscheidung

Welche Skills zu einer Lehrkraft gehören, folgt aus ihrem Bundesland und ihren Schulformen, nicht aus einem Haken je Skill. Ein Skill ist entweder allgemein und immer dabei, oder er gehört zu einem Bundesland und Schulformen und ist nur dabei, wenn das Land und mindestens eine Schulform passen. Was nicht passt, entfernt die Einrichtung (für Ordner, die nicht von moocp stammen, gilt E35). Die Regel steht ohne Oberfläche in `lib/einrichtung/school_selection.dart`, auch die Zuordnung der Skills der App (`<schulform>-niedersachsen`).

**Gefragt wird als Allererstes**, solange es keine Antwort gibt, vor der Updatefrage und vor „KI-Werkzeuge einrichten“: erst das Bundesland, dann die Schulformen, mehrere möglich. Schulformen, die noch fehlen, stehen ausgegraut dabei. „Mein Bundesland fehlt“ und „Meine Schulform fehlt“ sind gültige Antworten: moocp läuft dann ohne den zugehörigen Schulform-Skill und weist auf GitHub als Ort für die Anregung hin. Eine Instanz, die keine KI-Werkzeuge einrichtet (E27), fragt nicht. Ein gebundenes Testprofil (E20) meldet sich zuerst an; die Frage kommt dann mit der Einrichtung. Die Antwort lässt sich dort und in den Einstellungen ändern.

**Gespeichert** werden `federalState` und `schoolTypes`. Das frühere Feld `wahlSkills` steuert nichts, bleibt aber unverändert in der Datei, damit eine frühere Version, zu der jemand zurückkehrt (E39), ihre Wahl wiederfindet.

**Der Skill `lernsituation` heißt `bbs-niedersachsen`.** Wer ihn installiert oder gewählt hatte, hat auf der Abfrageseite Niedersachsen und Berufsbildende Schulen angekreuzt. Die Einrichtung und die Deinstallation entfernen den alten Ordner, aber nur, wenn seine `SKILL.md` noch den Namen und den Anfang der Beschreibung trägt, mit dem moocp ihn ausgeliefert hat: Über die eigenen Skills führt die App kein Verzeichnis, und eine eigene Anleitung der Lehrkraft kann so heißen (E35).

**Plugins** nennen Skills für ein Land und Schulformen unter `regionalSkills`; ein unbekanntes Land oder eine unbekannte Schulform ist kein Fehler, der Skill passt dann nirgends. Ein nicht passender Skill zählt wie einer, den das Plugin nicht nennt, und wird wie ein verwaister entfernt. `optionalSkills` ist veraltet und gilt wie `skills`; die Version der Plugin-Schnittstelle bleibt.

## Verworfen

Ein Haken je Skill (die Lehrkraft müsste die Skillnamen deuten, und jeder weitere Skill wäre eine weitere Frage). Alle Skills für alle installieren (die KI lädt dann Anleitungen fremder Schulformen und Länder). Das Bundesland aus der Moodle-Adresse raten (A9). Jeden Ordner `lernsituation` entfernen (träfe eine eigene Anleitung). `optionalSkills` abweisen (vorhandene Plugins lüden nicht mehr).
