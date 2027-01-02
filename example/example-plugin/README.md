# Beispiel-Plugin für moocp

Dieses Dart-Projekt ist das Beispiel-Plugin von moocp: eine Vorlage zum Ansehen und Kopieren für alle, die ein Plugin schreiben, und das Plugin, gegen das die Tests von moocp laufen. Es hat keine eigene Funktion; jedes seiner Werkzeuge zeigt einen Weg der Schnittstelle. Der Installer von moocp liefert es nicht mit.

Was ein Plugin ist, was die Beschreibungsdatei `plugin.json` enthält, was die Werkzeuge des Beispiels zeigen und wie moocp ein Plugin startet, steht in der README von moocp, Teil 4, Abschnitt „Plugins“. Der Quelltext in `bin/beispiel.dart` erklärt jeden Schritt.

## Voraussetzung

Das Dart-SDK, eigenständig oder als Teil des Flutter-SDK. Beim ersten Bauen oder Starten holt `dart` das Paket `mcp_dart` und seine Abhängigkeiten.

## Bauen

Die Bauskripte übersetzen das Programm und legen es mit `plugin.json` und `skills/` in einen fertigen Plugin-Ordner. Ohne Parameter ist das `build/beispiel` in diesem Projekt.

```
powershell -ExecutionPolicy Bypass -File example\example-plugin\bauen.ps1 [-Ziel <Zielordner>]
bash example/example-plugin/bauen.sh [<Zielordner>]
```

Installiert ist das Plugin, wenn der fertige Ordner als `plugins/beispiel` im Einstellungsordner von moocp liegt, unter Windows `%APPDATA%\moocp\plugins\beispiel`. Wer ihn dorthin legen will, nennt diesen Ordner als Zielordner; von sich aus schreibt das Skript dort nichts. moocp vorher beenden: Beim nächsten Start fragt moocp nach der Zustimmung zum geänderten Plugin. Ist der Zielordner nicht leer und enthält keine `plugin.json`, bricht das Skript ab, ohne etwas zu ändern.

## Release

`paket.sh` (Linux, macOS) und `paket.ps1` (Windows) bauen das Plugin und legen nach `release/`:

- `<kurzname>_<system>_<arch>_<version>.moocp`, ein Zip mit `plugin.json` an der Wurzel,
- dieselbe Datei mit `.sha256` dahinter,
- `plugin.json` einzeln.

```
bash example/example-plugin/paket.sh [<Zielordner>]
powershell -ExecutionPolicy Bypass -File example\example-plugin\paket.ps1 [-Ziel <Zielordner>]
```

Jedes Skript baut nur für das System, auf dem es läuft; ein Release für mehrere Systeme sammelt die Archive aller. `plugin.json` ist überall dieselbe und nennt ein `program`, dessen Name auf jedem System passt (hier `beispiel.exe`). Installiert wird die `.moocp`-Datei in moocp mit „Plugin aus Datei installieren“. Ein eigener Installer ist kein unterstützter Weg mehr.

Schon installierte Versionen von moocp suchen `.zip`. Ein Plugin mit Nutzern liefert deshalb für eine Version beide Dateien: die `.moocp` und dasselbe Archiv als `.zip` samt `.zip.sha256`. Das geht nur bei Schnittstelle 2: Ältere moocp-Versionen erwarten neben `.zip` auch die alten deutschen Feldnamen in `plugin.json`, ein Archiv für Schnittstelle 3 funktioniert dort also auch als `.zip` nicht. Wer auf Schnittstelle 3 umsteigt, weist auf das Update von moocp hin (oder liefert eine eigene Version für Schnittstelle 2).

Ein Plugin, das nur einen Skill anbietet, braucht kein Programm: siehe [../example-skill-plugin/](../example-skill-plugin/README.md).

## Entwickeln

Die Startskripte starten das Beispiel aus dem Quelltext und hängen es an moocp an, ohne es zu installieren:

```
powershell -ExecutionPolicy Bypass -File example\example-plugin\entwickeln.ps1 [-Moocp <Pfad zur moocp.exe>]
bash example/example-plugin/entwickeln.sh [<Pfad zum Programm von moocp>]
```

Was sie dabei tun und was moocp dann fragt, steht in der README von moocp, Abschnitt „Ein Plugin entwickeln“.

## Ein eigenes Plugin daraus machen

Den Ordner kopieren und in `plugin.json` Name, Kurzname, Version, Herkunft, Update-Quellen, Zusatzadressen und Skills ersetzen; in `pubspec.yaml` den Namen; in den Skripten `bin/beispiel.dart` und den Vorgabeordner `build/beispiel`. Die Werkzeuge beginnen mit dem neuen Kurznamen. Die Hilfsfunktionen `anMoocp` und `gleichInKonstanterZeit` lassen sich übernehmen; die Werkzeuge des Beispiels nicht, sie zeigen nur die Schnittstelle.

Wann ein Skill installiert wird, legt `plugin.json` je Skill fest: immer (`skills`), nur in einem Bundesland, nur an bestimmten Schulformen oder nur bei beidem (`regionalSkills`). Das Beispiel zeigt den ersten und den letzten Fall: `beispiel` kommt immer, `beispiel-vorlage` nur an berufsbildenden Schulen in Niedersachsen. Alle vier Möglichkeiten zum Kopieren stehen in der [Beschreibung der Schnittstelle](../../docs/plugins/schnittstelle-v2.md#wann-ein-skill-installiert-wird).

Das Beispiel-Plugin steht unter der MIT-Lizenz (`LICENSE`), nicht unter der AGPLv3 von moocp: Ein Plugin, das daraus entsteht, darf jede Lizenz haben. Deshalb nimmt es nur Pakete mit freizügiger Lizenz auf.
