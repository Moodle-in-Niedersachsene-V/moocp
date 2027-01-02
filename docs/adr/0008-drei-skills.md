# E8 Skills, getrennt nach Aufgabe und Schulform

Status: gilt.

## Entscheidung

Zwei allgemeine Skills und je Schulform einer:

- `moodle` (Kurs) und `moodle-fragen` (Fragen und Tests) gelten für alle und sind immer installiert.
- `grundschule-`, `hauptschule-`, `realschule-`, `oberschule-`, `gymnasium-`, `gesamtschule-` und `bbs-niedersachsen` planen Unterricht: Begriffe, Regeln und Planungstabelle ihrer Schulform. Wann einer installiert wird, steht in [E53](0053-skills-nach-bundesland-und-schulform.md).

**Der Skill der Schulform plant, `moodle` setzt um.** In `moodle` steht nichts, was nur an einer Schulform gilt; was alle brauchen, steht dort in allgemeinen Worten („Unterrichtseinheit“). Ohne Skill für die Schulform plant `moodle` nach dem allgemeinen Ablauf. `bbs-niedersachsen` schreibt zusätzlich einen vollständigen Entwurf (Lernsituation mit SchuCu-Tabelle, [E10](0010-schucu-tabelle.md)), lässt ihn prüfen und bringt ihn über `moodle` in den Kurs ([E17](0017-moodle-ist-massgeblich.md)).

Getrennt, weil die Beschreibung eines Skills trennscharf sein muss, der geladene Kontext klein bleiben soll und niemand Vorschläge einer fremden Schulform bekommen darf. Die Skills gehören zu diesem Projekt (`skills/`); Gleichanteile werden nur in `skills/gemeinsam/` gepflegt und von `skills/build.py` eingesetzt. Wo sie nur im Wort für das Geplante auseinandergehen, füllt `build.py` einen Platzhalter.

Das Planungsgespräch ist kein eigener Skill, sondern ein Gleichanteil von `moodle` und jedem Skill einer Schulform: kurzer Kern im Skill, Ablauf und Themen in `references/planungsgespraech.md`, das nur beim Planen geladen wird. So gibt es eine Quelle und keinen Aufruf zwischen Skills. Die KI beginnt es selbst, sobald jemand Unterricht planen will, und fragt in Runden mit höchstens drei Fragen: Lehrkräfte ohne KI-Erfahrung kennen weder ein Kommando noch wissen sie, was die KI wissen muss, und eine lange Liste auf einmal beantwortet niemand ganz. Der Ablauf ist an den Skill `grilling` von Matt Pocock (MIT) angelehnt; Vermerk und Lizenztext stehen in der Referenz.
