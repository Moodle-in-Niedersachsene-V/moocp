# E15 Installer mit NSIS, je Benutzer, Deinstallieren räumt alles ab

Status: gilt.

## Entscheidung

Ohne Administratorrechte nach `%LOCALAPPDATA%\Programs\moocp`, weil Daten und die Einrichtung der KI-Werkzeuge ohnehin je Benutzer liegen. Die VC++-Laufzeit liegt neben der exe statt `vc_redist` (bräuchte Administratorrechte). Die Version steht nur in `pubspec.yaml`; der Installer liest sie aus der gebauten exe. Deinstallieren entfernt Programm, Einstellungen, Protokoll, gespeicherte Anmeldedaten, Arbeitsordner und die Einrichtung in allen KI-Werkzeugen, damit nichts von der Lehrkraft zurückbleibt; ein Update behält Daten und Einrichtung. Eine laufende App wird nie beendet, sondern die Lehrkraft gebeten, sie zu schließen – nur das reguläre Beenden leert den Arbeitsordner. Die Brücke (E21) hält dagegen keinen Zustand: Läuft sie beim Update, benennt der Installer sie um und legt die neue daneben – ein laufendes Programm lässt sich nicht ersetzen, aber umbenennen, und laufende Clients arbeiten mit der alten weiter, bis sie neu verbinden –; beim Deinstallieren beendet er sie, nachdem ihr Eintrag ausgetragen ist.

Unter Linux aktualisiert sich die App nach dem Klick selbst (E24): Der Installer läuft dann mit `--still` erst, wenn die App sich regulär beendet hat; an der Weigerung bei laufender App ändert sich nichts.

Den Installer auf dem Entwicklungsrechner nicht deinstallieren, ohne zu fragen: Er teilt die Datenordner mit der Entwicklerversion.

Arbeitsregeln für den Ordner `installer/` und `create_installer.bat`: [installer/CLAUDE.md](../../installer/CLAUDE.md).

## Verworfen

Ersetzen beim Neustart des Rechners (geht ohne Administratorrechte nicht) und die Bitte, Bionic zu schließen (ein Schritt mehr für die Lehrkraft, und unnötig).
