# Beispiel-Plugin „Merkblatt“: nur ein Skill

Eine Vorlage für ein Plugin ohne Programm: `plugin.json` ohne `programm` und ein Skill unter `skills/`. moocp startet nichts, es richtet den Skill in den KI-Werkzeugen ein. Ein Plugin mit Programm zeigt [../example-plugin/](../example-plugin/README.md).

## Release

`paket.sh` (Linux, macOS) und `paket.ps1` (Windows) legen nach `release/`:

- `<kurzname>_alle_<version>.moocp`, ein Archiv für alle Systeme (innen ein Zip),
- dieselbe Datei mit `.sha256` dahinter,
- `plugin.json` einzeln.

```
bash example/example-skill-plugin/paket.sh [<Zielordner>]
powershell -ExecutionPolicy Bypass -File example\example-skill-plugin\paket.ps1 [-Ziel <Zielordner>]
```

Installiert wird die `.moocp`-Datei in moocp mit „Plugin aus Datei installieren“; die `.sha256` muss daneben liegen.

## Ein eigenes Plugin daraus machen

Den Ordner kopieren; in `plugin.json` Name, Kurzname, Version, Herkunft, Kurzbeschreibung, Update-Quellen und Skills ersetzen. Jeder Skill liegt unter `skills/<name>/`; sein Name ist der Kurzname oder beginnt mit `<kurzname>-`.

Diese Vorlage steht unter der MIT-Lizenz (`LICENSE`), nicht unter der AGPLv3 von moocp.
