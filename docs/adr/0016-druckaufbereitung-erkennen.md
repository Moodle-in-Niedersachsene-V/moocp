# E16 Die Druckaufbereitung wird erkannt, nicht eingestellt

Status: gilt, ergänzt durch [E44](0044-druckaufbereitung-mitliefern.md) (moocp liefert die Vorlage mit, prüft ihre Version und erzeugt die Snippets; die Prüfung ersetzt das reine Erkennen am Quelltext der Anmeldeseite).

## Entscheidung

Ob eine Instanz die Druckaufbereitung „Aufgabenblatt-Druck“ hat (Skript unter „Zusätzliches HTML“, CSS im Theme), sieht die App beim Anmelden am Quelltext der Anmeldeseite, ohne eigene Anfrage; `status` meldet es, und der Skill `moodle` richtet sich danach (`references/drucken.md`). Das Wissen darüber steht anonymisiert im Skill und bleibt ungenutzt, wo es die Druckaufbereitung nicht gibt.

## Verworfen

Ein Haken in der App (A9: ermitteln statt voraussetzen) und private Profile, die Dateien über die Skills legen (Doppelungen, die niemand mitpflegt).
