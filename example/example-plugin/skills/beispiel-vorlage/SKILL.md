---
name: beispiel-vorlage
description: "Vorlage für einen Skill eines Plugins von moocp, der zu Bundesland und Schulform gehört. Verwenden, wenn ausdrücklich nach der Vorlage des Beispiel-Plugins gefragt wird."
---

# Vorlage für einen Skill nach Bundesland und Schulform

Dieser Skill gehört zum Beispiel-Plugin von moocp. Er steht in `plugin.json` unter `regionalSkills` und wird nur installiert, wenn die Lehrkraft in Niedersachsen an einer berufsbildenden Schule unterrichtet. Ein Eintrag dort darf auch nur ein Bundesland oder nur Schulformen nennen; was fehlt, ist egal.

Ein Skill darf weitere Dateien mitbringen; sie liegen in seinem Ordner, etwa unter `references/`. Diese Vorlage hat eine: [references/hinweis.md](references/hinweis.md).
