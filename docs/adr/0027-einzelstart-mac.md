# E27 Einzelstart auf dem Mac und unter Linux über einen Unix-Socket

Status: gilt.

## Entscheidung

Auf dem Mac und unter Linux sperrt ein Unix-Socket `moocp.sock` im Einstellungsordner (`lib/einzelstart.dart`) gegen einen zweiten Start. Der zweite Start verbindet sich mit dem Socket, holt das laufende Fenster nach vorn und beendet sich. Eine übrig gebliebene Socket-Datei aus einem Absturz wird beim Start ersetzt. Unter Windows bleibt es beim Mutex.

Gründe nach dem Kommentar in `lib/einzelstart.dart`: Eine zweite App würde Einstellungen und Arbeitsordner mit der ersten teilen; der Arbeitsordner wird bei Start und Ende geleert ([E5](0005-ergebnisse-als-dateien.md)). Stirbt die App, bleibt die Socket-Datei liegen; der nächste Start merkt das an der abgelehnten Verbindung und legt sie neu an, so dass keine Sperrdatei den Start blockiert.

## Zweite Instanz für den Testbetrieb

Mit `MOOCP_INSTANZ=<name>` (bis zu 16 Kleinbuchstaben, Ziffern, Bindestriche) läuft auf allen drei Systemen eine zweite App neben der normalen, etwa der Testbau neben der angemeldeten App. Einstellungen, Einzelstart-Socket, Protokoll, Plugins und Sicherungen liegen in `moocp-<name>` statt `moocp`, ebenso Arbeitsordner und MCP-Kanal im Laufzeitordner; die Brücke mit derselben Variable erreicht nur diese Instanz. Die Instanz richtet keine KI-Werkzeuge ein und trägt keine aus, speichert keine Anmeldung und aktualisiert sich nicht. Schlüsselbund und `shared_preferences` hängen an der Programmkennung und wären sonst mit der normalen App geteilt. Unter Linux benutzt sie den Schlüsselbund deshalb gar nicht.

**Windows** (#826). Mutex und Fenstertitel (`windows/runner/main.cpp`), Einstellungsordner `%APPDATA%\moocp-<name>`, Pipe der Brücke (`moocp.<name>-…`), Arbeitsordner und Plugin-Downloads tragen den Namen. Den sicheren Speicher benutzt die Instanz wie unter Linux nicht, `shared_preferences` schreibt sie nicht. In einer Windows-VM geprüft: beide Instanzen nebeneinander und der erfundene Marketplace; ohne Moodle-Anmeldung.

**Mac.** Einstellungsordner, Sperre und Kanal liegen unter `~/Library/Application Support/moocp-<name>`, der Ausweichkanal in `/tmp/moocp-<uid>-<name>`. Arbeitsordner und Plugin-Downloads liegen im Temp-Ordner, den alle Instanzen teilen, und tragen dort den Anhang `-<name>`. Im Schlüsselbund hat die Instanz einen eigenen Dienstnamen (`lib/plattform/mac_schluesselbund.dart`): Geheimnisse von Plugins lassen sich dort speichern, ohne die der normalen App zu erreichen ([E26](0026-schluesselbund-mac.md)); Anmeldungen speichert sie trotzdem nicht. `tool/mac_start.sh` startet mit Testbetrieb die Instanz `test` und beendet nur Prozesse dieser Instanz, ohne Instanz nie eine benannte. Als Ganzes auf einem Mac noch nicht geprüft.

**KI-Werkzeuge im Testbetrieb (#636, nur Linux).** Weil die Instanz selbst nichts einrichtet, legt `tool/linux_start.sh` Einträge und Skills in einem eigenen Arbeitsordner an (`tool/testlauf.py`, Vorgabe `~/.cache/moocp-testlauf/<name>`), nie in der Konfiguration des Benutzers; `tool/linux_ende.sh` beendet die Instanz und entfernt sie, Reste eines Absturzes der nächste Start. Ein Server heißt `<instanz>-<mcp-name>` und ruft die Brücke des Testbaus mit `MOOCP_INSTANZ` auf; gleicht der Name einem der normalen App, bricht der Start ab. Die Skills des Testbaus heißen `<instanz>-<skill>`, die Originale sind in Sitzungen dieses Ordners abgeschaltet. Gemessen mit Claude Code 2.1: Projekt-Einträge gelten nach Zustimmung in `.claude/settings.local.json`; bei gleichem Skillnamen gewinnt der Skill des Benutzers (darum das Präfix). Codex 0.179 lädt `.codex/config.toml` nur aus vertrauten Ordnern und schaltet Skills nicht über diese Datei ab; beides setzt `codex.sh` im Ordner je Aufruf. Antigravity wird nicht eingerichtet (keine projektbezogenen Einträge gemessen).

Verworfen: Einträge im Benutzerprofil anlegen und wieder entfernen: Andere Sitzungen sähen die Testserver, und ein Absturz ließe sie dort liegen.

Verworfen: nur `XDG_CONFIG_HOME` und `XDG_RUNTIME_DIR` umzubiegen. Ein anderer Laufzeitordner trennt Wayland von der Anzeige, die Brücke fiele auf den Kanal der normalen App zurück, und Schlüsselbund wie Einrichtung blieben geteilt.

## Verworfen

Ein `flock(2)`: Es hätte dasselbe geleistet, braucht aber einen Dateideskriptor, den Dart nicht herausgibt, und damit einen FFI-Aufruf von `open(2)` mit variadischem `mode`-Argument, das auf dem Mac anders übergeben wird.
