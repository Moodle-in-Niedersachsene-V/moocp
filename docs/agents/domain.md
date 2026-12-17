# Domain-Doku

Wie Skills und Sitzungen die Fachsprache und die Entscheidungen dieses Projekts lesen.

## Vor dem Arbeiten lesen

- **`GLOSSARY.md`** im Wurzelverzeichnis: Begriffe der Arbeit an Moodle-Kursen und ihrer Sicherung. Die dortigen Wörter in Issues, Tests, Plänen und Vorschlägen verwenden; was dort unter _Vermeiden_ steht, nicht benutzen.
- **`docs/adr/`**: die Entscheidung zum betroffenen Bereich lesen, bevor etwas vorgeschlagen wird, was sie berührt. Die Nummer einer ADR ist die E-Nummer in Verweisen und Kommentaren des Quelltexts (z. B. E21 = `0021-…`).

Ein Kontext, keine `GLOSSARY-MAP.md`.

## Aufbau

```
/
├── CLAUDE.md             Anforderungen (A1–A11), Aufgaben-Auslöser, Pflegepflichten
├── AGENTS.md             reiner Verweis auf CLAUDE.md
├── GLOSSARY.md           Fachsprache
├── installer/CLAUDE.md   Regeln für den Installer (Windows, macOS, Linux)
├── skills/CLAUDE.md      Regeln für die Pflege der Skills
├── docs/adr/             Entscheidungen (eine Datei je Entscheidung; E30 ist als 0030-entfallen.md vermerkt)
└── docs/agents/          Arbeitsregeln: Dokumentation, Code, Oberfläche, Testen, Issue-Tracker, Triage-Labels, Domain
```

## Neue Entscheidung

Neue Entscheidungen bekommen die nächste freie Nummer in `docs/adr/` (Nummer 30 bleibt mit `0030-entfallen.md` unbesetzt) und einen zeitlosen thematischen Dateinamen, im Aufbau der vorhandenen ADRs: Kopf mit Status, **Entscheidung**, **Verworfen**. Der Kopf enthält keine Angaben zum Verlauf (Version, Datum), nur „Status: gilt“ oder „ersetzt durch …“ und Querverweise; auch sonst gelten die Regeln in [documentation.md](documentation.md) (kein Verlaufsprotokoll, nur was gilt und warum). Jede ADR trägt ihre eigenen verbindlichen Regeln samt Begründung, Messungen und Verworfenem – es gibt keine handgepflegte Vollübersicht in der `CLAUDE.md`; neue oder für einen Bereich wesentliche ADRs werden dort in der Tabelle „Aufgaben-Auslöser“ verlinkt. Eine ADR, die eine frühere ersetzt, nennt sie und setzt deren Status auf „ersetzt durch …“.

## ADR-Konflikte melden

Widerspricht ein Vorschlag einer ADR oder einer Anforderung, das offen benennen statt still zu überschreiben.
