# E27 Einzelstart auf dem Mac und unter Linux über einen Unix-Socket

Status: gilt.

## Entscheidung

Auf dem Mac und unter Linux sperrt ein Unix-Socket `moocp.sock` im Einstellungsordner (`lib/einzelstart.dart`) gegen einen zweiten Start. Der zweite Start verbindet sich mit dem Socket, holt das laufende Fenster nach vorn und beendet sich. Eine übrig gebliebene Socket-Datei aus einem Absturz wird beim Start ersetzt. Unter Windows bleibt es beim Mutex.

Gründe nach dem Kommentar in `lib/einzelstart.dart`: Eine zweite App würde Einstellungen und Arbeitsordner mit der ersten teilen; der Arbeitsordner wird bei Start und Ende geleert ([E5](0005-ergebnisse-als-dateien.md)). Stirbt die App, bleibt die Socket-Datei liegen; der nächste Start merkt das an der abgelehnten Verbindung und legt sie neu an, so dass keine Sperrdatei den Start blockiert.

## Zweite Instanz für den Testbetrieb (Linux)

Mit `MOOCP_INSTANZ=<name>` (bis zu 16 Kleinbuchstaben, Ziffern, Bindestriche) läuft unter Linux eine zweite App neben der normalen, etwa der Testbau neben der angemeldeten App. Einstellungen, Einzelstart-Socket, Protokoll, Plugins und Sicherungen liegen in `moocp-<name>` statt `moocp`, ebenso Arbeitsordner und MCP-Kanal im Laufzeitordner; die Brücke mit derselben Variable erreicht nur diese Instanz. Die Instanz richtet keine KI-Werkzeuge ein und trägt keine aus, speichert keine Anmeldung, benutzt den Schlüsselbund nicht und aktualisiert sich nicht. Schlüsselbund und `shared_preferences` hängen an der Programmkennung und wären sonst mit der normalen App geteilt.

**KI-Werkzeuge im Testbetrieb (#636).** Weil die Instanz selbst nichts einrichtet, legt `tool/linux_start.sh` Einträge und Skills in einem eigenen Arbeitsordner an (`tool/testlauf.py`, Vorgabe `~/.cache/moocp-testlauf/<name>`), nie in der Konfiguration des Benutzers; `tool/linux_ende.sh` beendet die Instanz und entfernt sie, Reste eines Absturzes der nächste Start. Ein Server heißt `<instanz>-<mcp-name>` und ruft die Brücke des Testbaus mit `MOOCP_INSTANZ` auf; gleicht der Name einem der normalen App, bricht der Start ab. Die Skills des Testbaus heißen `<instanz>-<skill>`, die Originale sind in Sitzungen dieses Ordners abgeschaltet. Gemessen mit Claude Code 2.1: Projekt-Einträge gelten nach Zustimmung in `.claude/settings.local.json`; bei gleichem Skillnamen gewinnt der Skill des Benutzers (darum das Präfix). Codex 0.179 lädt `.codex/config.toml` nur aus vertrauten Ordnern und schaltet Skills nicht über diese Datei ab; beides setzt `codex.sh` im Ordner je Aufruf. Antigravity wird nicht eingerichtet (keine projektbezogenen Einträge gemessen).

Verworfen: Einträge im Benutzerprofil anlegen und wieder entfernen: Andere Sitzungen sähen die Testserver, und ein Absturz ließe sie dort liegen.

Verworfen: nur `XDG_CONFIG_HOME` und `XDG_RUNTIME_DIR` umzubiegen. Ein anderer Laufzeitordner trennt Wayland von der Anzeige, die Brücke fiele auf den Kanal der normalen App zurück, und Schlüsselbund wie Einrichtung blieben geteilt. macOS und Windows sind offen.

## Verworfen

Ein `flock(2)`: Es hätte dasselbe geleistet, braucht aber einen Dateideskriptor, den Dart nicht herausgibt, und damit einen FFI-Aufruf von `open(2)` mit variadischem `mode`-Argument, das auf dem Mac anders übergeben wird.
