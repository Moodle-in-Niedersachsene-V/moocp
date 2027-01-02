# CLAUDE.md – Skill `moodle`

Entwicklungsnotizen; nicht Teil des Pakets. Allgemeines zur Pflege der
Skills: [../CLAUDE.md](../CLAUDE.md).

Dieser Skill ist für jede Schulform immer installiert. Was nur an einer
Schulform gilt (Begriffe wie Lernsituation und Lernfeld, SchuCu-Tabelle),
steht im Skill dieser Schulform; hier bleibt, was alle brauchen, in allgemeinen
Worten. Zwei Bezeichner der App heißen trotzdem nach der Lernsituation: die
Datei `lernsituation.json` eines Entwurfs und die Klasse `lernsituation`.

## Einen weiteren Aktivitätstyp aufnehmen

Anlegbar ist ein Typ erst, wenn sein Formular gemessen ist: im Testkurs
eine Probe `ZZ …` von Hand anlegen, mit `aktivitaet_lesen` lesen, die
Pflichtfelder und Dateibereiche notieren, mit der App eine eigene Probe
anlegen, zurücklesen, ändern, löschen. Danach eine Artbeschreibung anlegen und
den Modulnamen in der Positivliste freigeben (README, „Eine Aktivitätsart
aufnehmen“), dazu in die Liste „Welche Arten
die App anlegt" im SKILL.md und – mit den wichtigen Einstellungen – in
`references/bearbeiten.md`. Im selben Zug bekommt er seinen Abschnitt in `gemeinsam/einsatz.md` und kommt in den Entwurf des Skills `bbs-niedersachsen` ([../CLAUDE.md](../CLAUDE.md), „Einsatz"). Auf der Instanz installiert und bisher nicht
gemessen: `grouptool`, `serlo`, `margic`.
