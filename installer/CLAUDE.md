# CLAUDE.md – Installer

Gilt für alles unter `installer/`, `lib/installer/`, `create_installer.bat`, `tool/mac_dmg.sh`, `tool/linux_installer.sh`, `tool/linux_deb.sh` und `tool/linux_appimage.sh`. Überblick und Regeln des Projekts: [../CLAUDE.md](../CLAUDE.md).

Die Entscheidung zum Installer (je Benutzer, Deinstallieren räumt alles ab, Umgang mit der Brücke) steht in [ADR 0015](../docs/adr/0015-installer.md).

- **Den Installer auf dem Entwicklungsrechner nicht deinstallieren, ohne zu fragen:** Er teilt die Datenordner mit der Entwicklerversion.
- **`create_installer.bat` nie mit `sed -i` oder einem anderen Werkzeug bearbeiten, das Zeilenenden normalisiert.** Sie braucht CRLF (cmd liest Sprungmarken in Dateien mit LF nicht zuverlässig und setzt mitten in Zeilen auf). Weil `.gitattributes` Batch-Dateien normalisiert, zeigt `git status` den Schaden nicht an – er fällt erst beim Ausführen auf. Nach jeder Änderung daran prüfen: `tr -cd '\r' < create_installer.bat | wc -c` muss so viele CR zählen, wie die Datei Zeilen hat. Sie ist aus einer echten Eingabeaufforderung zu starten (PowerShell), nicht aus Git Bash: Dort erbt sie den Unix-`find` und bricht ab.
- **Der Hinweis zur Nutzung** steht an drei Stellen: am Anfang der [README](../README.md), auf der ersten Seite des Windows-Installers (`HinweisSeite` in `moocp.nsi`) und auf der des Linux-Installers (`_hinweis` in `lib/installer/installer_seiten.dart`); die Regel, alle drei gemeinsam nachzuziehen, steht in der [CLAUDE.md des Projekts](../CLAUDE.md) („Pflegepflichten und Coding Standards“).
- **Das Beispiel-Plugin (`example/example-plugin/`) gehört nicht in den Installer.** Der Installer packt nur den Bau unter `build/windows/x64/runner/Release`; das Beispiel steht nicht unter den Assets in `pubspec.yaml` und darf dort auch nicht hinein.

## Mac

Für den Mac gibt es keinen Installer mit Seiten, sondern ein Disk-Image: `tool/mac_dmg.sh` baut `installer/moocp_<Version>_macos.dmg` aus der Release-App, Fenster und Hintergrund liegen in `installer/macos/` (Entscheidung: [ADR 0024](../docs/adr/0024-plattformen.md), Abschnitt macOS).

- **Fenster und Hintergrund gehören zusammen:** Die Lagen in `icon_locations` (`dmg_einstellungen.py`) sind die Mitten der Symbole und müssen zu Pfeil und Text in `hintergrund.svg` passen; nach einer Änderung am SVG beide PNGs neu erzeugen (Befehle im Kopf des SVG) und die DMG auf einem Mac öffnen.
- **dmgbuild** steht mit Version und Prüfsummen im Skript; wer die Version hebt, trägt alle drei neu ein und prüft, dass sie noch mit dem Python 3.9 von Apple läuft.
- **Tests:** `bash tool/mac_dmg_test.sh` (ohne Mac, Bau und dmgbuild ersetzt).

## Linux

Der Installer für Linux liegt nicht in diesem Ordner, sondern in der App (`lib/installer/`, Schalter `--installieren` und `--deinstallieren`); `tool/linux_installer.sh` paketiert ihn zu `installer/moocp_setup_<Version>.run` (Entscheidung: [ADR 0024](../docs/adr/0024-plattformen.md), Abschnitt Linux).

- **Gleich halten mit Windows:** Seiten, Texte und Wartezeit des Hinweises, Ziel ohne Administratorrechte, nur die eigenen Dateien hinlegen und wegnehmen, nie eine laufende App beenden, Deinstallation räumt alles ab (E15). Eine Änderung an einem der beiden Installer prüfen auf den anderen.
- **Tests:** `test/linux_installer_test.dart` (Logik in einem eigenen Heimatordner, Seiten als Widget-Test). Die Deinstallation löscht gespeicherte Passwörter im echten Schlüsselbund: Ein Durchlauf auf dem Entwicklungsrechner gehört deshalb in einen eigenen `HOME` und ohne `DBUS_SESSION_BUS_ADDRESS` (`env -i`).
- **AppImage und .deb:** `tool/linux_appimage.sh` und `tool/linux_deb.sh` packen dieselbe Release-App; alle drei Pakete hängen an jedem Release (E24). Das .deb ist nur systemweit (Rechte 755/644, Besitzer root, Abhängigkeiten in `control`); im AppImage kopiert `--installieren` die App aus dem Einhängeort, deshalb liegt `moocp.png` neben dem Programm. Die Prüfsumme von appimagetool steht im Skript; wer die Version hebt, trägt die neue ein.
- **Nicht** mit `--still` ohne Anzeige aufrufen: Flutters GTK-Läufer öffnet die Anzeige beim Start.
