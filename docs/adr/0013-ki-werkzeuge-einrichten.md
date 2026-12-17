# E13 Die App richtet die KI-Werkzeuge ein, nach Rückfrage

Status: gilt.

## Entscheidung

Beim Start prüft sie in jedem gefundenen KI-Werkzeug (E21) den MCP-Eintrag „moodle“ und die Skills; passt etwas nicht, zeigt sie den Dialog „KI-Werkzeuge einrichten“ mit je Werkzeug einem Haken und je einer Zeile für Verbindung und Skills, geschrieben wird erst nach „Installieren“. Jederzeit steht derselbe Inhalt in den Einstellungen unter „KI-Werkzeuge“, dort ohne „Beenden“ und „Weiter“: „Installieren“ bleibt aus, solange kein Werkzeug einen Haken hat, und wer die Einstellungen schließt, während kein Werkzeug eingerichtet ist, bekommt den Dialog wie beim Start. Die Skills bringt die App als Assets mit (`skills/dist/`), so gehören App und Skills immer zur selben Version – ändert sich ein Werkzeug, kommt der passende Skill mit.

Eingetragen wird über die Kommandozeile des KI-Werkzeugs, wo sie es kann, sonst nur der eigene Eintrag in seiner Konfigurationsdatei (E21) – in Claude Code also nie durch Schreiben in `.claude.json`; ebenso ausgetragen, wenn die Deinstallation die App mit `--claude-entfernen` aufruft (E15; der Name bleibt, damit auch die Deinstallation einer älteren Version wirkt).

Die App läuft nur, wenn mindestens ein Werkzeug eingerichtet ist: Der Dialog hat „Installieren“ (steht schon etwas von der App in einem KI-Werkzeug, heißt derselbe Knopf „Aktualisieren“: er bringt dann auf Stand oder entfernt, statt zum ersten Mal einzurichten), „Nochmal versuchen“ oder „Nochmal prüfen“ und „Beenden“, kein „Abbrechen“ (in den Einstellungen sichern die gesperrte Schaltfläche und der Dialog beim Schließen dasselbe) – einen Zustand „die App läuft, aber kein KI-Werkzeug kann mit ihr arbeiten“ gibt es nicht. Deshalb die feste Reihenfolge beim Start: einrichten, anmelden, dann erst der MCP-Server – die KI erreicht die Werkzeuge erst, wenn Skills und Sitzung stehen. Das gilt ohne Ausnahme, auch mit eingeschalteten Plugins (E35): moocp ist ein Werkzeug für Moodle und unternimmt nichts, bevor die Lehrkraft bei Moodle angemeldet ist. Einmal gestartet, bleibt er an, auch nach dem Abmelden; ein Stopp risse laufenden Sitzungen die Verbindung ab. Der Dialog bleibt auch im Testbetrieb erforderlich: Er richtet weder Verbindungen noch Skills automatisch ein.

Gewählt ist jedes gefundene Werkzeug, das die Lehrkraft nicht abgewählt hat; gespeichert wird das Abgewählte (`werkzeugeAbgewaehlt`), damit ein später installiertes Werkzeug von selbst angeboten wird. Bei den Skills gibt es Haken nur für wählbare (`wahlSkills` in `lib/einstellungen.dart` bzw. `appWahlSkills` in `lib/einrichtung.dart`, derzeit `lernsituation`): voreingestellt aus, außer der Skill ist in einem Werkzeug schon installiert; die Wahl gilt für alle Werkzeuge. Abgewähltes – Werkzeug oder Skill – entfernt „Installieren“.

## Auf dem Mac

Dialog, Reihenfolge und Haken gelten unverändert. Gefunden werden Claude Code und Codex im `PATH` sowie unter `~/.local/bin`, `/opt/homebrew/bin` und `/usr/local/bin` (`_macVerzeichnisse` in `lib/einrichtung.dart`). LM Studio wird nicht angeboten ([E24](0024-plattformen.md)). Ein Entfernen der Einträge gibt es auf dem Mac nicht, weil es keinen Installer gibt; die Einträge bleiben bis zur Löschung von Hand. Das steht in [Issue #9](https://github.com/topse/moocp/issues/9).

## Verworfen

Je Schulform oder Schule ein eigener Installer (welchen man braucht, sieht am Dateinamen niemand); stilles Installieren beim Start (überschriebe beim Entwickeln halbfertige Stände ungefragt), ein „nie wieder fragen“ oder Weiterlaufen ohne Einrichtung (ein Skill, der nicht zur App passt, ruft Werkzeuge falsch auf), ein Befehl zum Kopieren oder `build.py --installieren` als zweiter Weg daneben.
