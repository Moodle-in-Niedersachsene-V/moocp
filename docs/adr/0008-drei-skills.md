# E8 Drei Skills, getrennt nach Aufgabe

Status: gilt.

## Entscheidung

Drei Skills, getrennt nach Aufgabe: `moodle` (Kurs), `moodle-fragen` (Fragen und Tests), `bbs-niedersachsen` (didaktischer Entwurf, geprüft und dann über `moodle` in den Kurs; [E17](0017-moodle-ist-massgeblich.md)). Getrennt, weil die Beschreibung eines Skills trennscharf sein muss und der geladene Kontext klein bleiben soll. Die Skills gehören zu diesem Projekt (`skills/`); Gleichanteile werden nur in `skills/gemeinsam/` gepflegt und von `skills/build.py` eingesetzt. `bbs-niedersachsen` ist für berufsbildende Schulen gebaut und deshalb wählbar ([E13](0013-ki-werkzeuge-einrichten.md)).

Das Planungsgespräch („Grilling“) ist kein vierter Skill, sondern ein Gleichanteil von `moodle` und `bbs-niedersachsen`: kurzer Kern im Skill, Ablauf und Themen in `references/planungsgespraech.md`, das nur beim Planen geladen wird. So gibt es eine Quelle und keinen Aufruf zwischen Skills; der Preis ist, dass es keinen eigenen Befehl dafür gibt. Der Ablauf ist an den Skill `grilling` von Matt Pocock (MIT) angelehnt; Vermerk und Lizenztext stehen in der Referenz.
