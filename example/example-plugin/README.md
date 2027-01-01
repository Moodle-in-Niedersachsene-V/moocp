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

Jedes Skript baut nur für das System, auf dem es läuft; ein Release für mehrere Systeme sammelt die Archive aller (das übernimmt auf Wunsch der [automatische Release-Bau](#automatischer-release-bau)). `plugin.json` ist überall dieselbe und nennt ein `program`, dessen Name auf jedem System passt (hier `beispiel.exe`). Installiert wird die `.moocp`-Datei in moocp mit „Plugin aus Datei installieren“. Ein eigener Installer ist kein unterstützter Weg mehr.

Schon installierte Versionen von moocp suchen `.zip`. Ein Plugin mit Nutzern liefert deshalb für eine Version beide Dateien: die `.moocp` und dasselbe Archiv als `.zip` samt `.zip.sha256`. Das geht nur bei Schnittstelle 2: Ältere moocp-Versionen erwarten neben `.zip` auch die alten deutschen Feldnamen in `plugin.json`, ein Archiv für Schnittstelle 3 funktioniert dort also auch als `.zip` nicht. Wer auf Schnittstelle 3 umsteigt, weist auf das Update von moocp hin (oder liefert eine eigene Version für Schnittstelle 2).

Ein Plugin, das nur einen Skill anbietet, braucht kein Programm: siehe [../example-skill-plugin/](../example-skill-plugin/README.md).

## Automatischer Release-Bau

Ein Angebot, keine Pflicht: `.github/workflows/release.yml` lässt GitHub Actions die Release-Dateien für Linux x64, Windows x64 und macOS arm64 bauen und veröffentlichen. GitHub führt nur Workflows aus dem Ordner `.github` an der Wurzel eines Repositorys aus; im Repository von moocp läuft er also nicht, sondern erst, wenn dieser Ordner als eigenes Repository angelegt ist. In einem privaten Repository verbraucht jeder Lauf Actions-Minuten, unter macOS und Windows mehr als unter Linux.

Jedes System baut aus demselben Stand: Pakete nach `pubspec.lock` holen (die Datei gehört deshalb ins Repository), `dart analyze`, `dart test` (nur mit einem Ordner `test/`), `paket.sh` oder `paket.ps1`, dann der Rauchtest `tool/smoke.dart` gegen das entpackte Archiv. Er startet das Programm wie moocp, prüft die in `plugin.json` genannten Skills und die Werkzeugliste und beendet es; moocp selbst ist dabei nicht da. Ein Aufruf eines eigenen Werkzeugs lässt sich an der markierten Stelle (`_ownCall`) ergänzen. Von Hand: `dart run tool/smoke.dart <entpackter Plugin-Ordner>`.

### Ein Release veröffentlichen

1. Die neue Version `x.y.z` (nur Zahlen) in `plugin.json` und `pubspec.yaml` eintragen. Beide müssen übereinstimmen.
2. Wahlweise in `CHANGELOG.md` einen Abschnitt `## x.y.z` schreiben (hinter der Version darf nach einem Leerzeichen etwa das Datum stehen). Er wird der Text des Releases; ohne ihn erzeugt GitHub den Text aus den Änderungen.
3. Committen, pushen, dann den Tag setzen und pushen: `git tag vx.y.z` und `git push origin vx.y.z`.

Erst wenn alle drei Systeme gelungen sind, legt der Workflow einen Entwurf an, lädt die sieben Dateien hoch und veröffentlicht ihn. Ein schon veröffentlichtes Release ändert er nie. Scheitert ein Lauf, ist nichts veröffentlicht: nach einer Störung den Lauf wiederholen, nach einer Korrektur den Tag löschen (`git push origin :vx.y.z`, `git tag -d vx.y.z`) und neu setzen.

**Probelauf.** Unter „Actions“ → „Release“ → „Run workflow“ wird gebaut und geprüft, aber nichts veröffentlicht; die Archive hängen als Artefakte am Lauf.

**Text des Releases.** Nach der Veröffentlichung lässt er sich auf GitHub mit „Edit release“ ändern. Wer ihn vorher selbst schreiben will, legt vor dem Tag einen Entwurf an („Draft a new release“, als Tag `vx.y.z`, Titel und Text, „Save draft“): Der Workflow lässt Titel und Text stehen, hängt die Dateien an und veröffentlicht. Nicht „Publish release“ drücken, bevor der Workflow gelaufen ist: Das Release wäre ohne Dateien veröffentlicht, und der Workflow lehnt es dann ab.

**Bild für den Marketplace.** Nennt `plugin.json` ein `image`, legen weder die Skripte noch der Workflow die Datei ins Release. moocp holt sie aus dem neuesten Release, sie gehört also an jedes: vor dem Tag den Entwurf wie oben anlegen und das Bild unter genau diesem Dateinamen anhängen. Der Workflow lässt vorhandene Dateien eines Entwurfs stehen und legt die sieben dazu.

### Nach dem Kopieren

- Den versteckten Ordner `.github` mitkopieren: `cp -r <Vorlage>/. <Ziel>/` nimmt ihn mit, `cp -r <Vorlage>/* <Ziel>/` nicht. Er muss an der Wurzel des Repositorys liegen.
- Kurzname und Version liest der Workflow aus `plugin.json`; dafür ist an ihm nichts anzupassen. Die Anpassungen an Skripten und `plugin.json` unter [„Ein eigenes Plugin daraus machen“](#ein-eigenes-plugin-daraus-machen) gelten wie sonst auch.
- Das Dart-SDK ist im Workflow auf eine Version festgelegt; bei Bedarf dort anheben.
- Ein Plugin mit einem Flutter-Fenster braucht zusätzlich die Einrichtung von Flutter im Workflow, dessen Bauschritte je System (unter Linux samt den Entwicklungspaketen dafür) und Paketskripte, die das Bauergebnis ins Archiv legen. Die Vorlage baut nur ein Dart-Programm.
- Nicht gewünscht: `.github/workflows/release.yml` und `tool/smoke.dart` löschen. `paket.sh` und `paket.ps1` arbeiten auch ohne sie.

## Entwickeln

Die Startskripte starten das Beispiel aus dem Quelltext und hängen es an moocp an, ohne es zu installieren:

```
powershell -ExecutionPolicy Bypass -File example\example-plugin\entwickeln.ps1 [-Moocp <Pfad zur moocp.exe>]
bash example/example-plugin/entwickeln.sh [<Pfad zum Programm von moocp>]
```

Was sie dabei tun und was moocp dann fragt, steht in der README von moocp, Abschnitt „Ein Plugin entwickeln“.

## Ein eigenes Plugin daraus machen

Den Ordner kopieren und in `plugin.json` Name, Kurzname, Version, Herkunft, Update-Quellen, Zusatzadressen und Skills ersetzen; in `pubspec.yaml` den Namen; in den Skripten `bin/beispiel.dart` und den Vorgabeordner `build/beispiel`. Die Werkzeuge beginnen mit dem neuen Kurznamen. Die Hilfsfunktionen `anMoocp` und `gleichInKonstanterZeit` lassen sich übernehmen; die Werkzeuge des Beispiels nicht, sie zeigen nur die Schnittstelle.

Das Beispiel-Plugin steht unter der MIT-Lizenz (`LICENSE`), nicht unter der AGPLv3 von moocp: Ein Plugin, das daraus entsteht, darf jede Lizenz haben. Deshalb nimmt es nur Pakete mit freizügiger Lizenz auf.
