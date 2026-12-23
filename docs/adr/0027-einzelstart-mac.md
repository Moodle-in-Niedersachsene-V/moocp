# E27 Einzelstart auf dem Mac und unter Linux über einen Unix-Socket

Status: gilt.

## Entscheidung

Auf dem Mac und unter Linux sperrt ein Unix-Socket `moocp.sock` im Einstellungsordner (`lib/einzelstart.dart`) gegen einen zweiten Start. Der zweite Start verbindet sich mit dem Socket, holt das laufende Fenster nach vorn und beendet sich. Eine übrig gebliebene Socket-Datei aus einem Absturz wird beim Start ersetzt. Unter Windows bleibt es beim Mutex.

Gründe nach dem Kommentar in `lib/einzelstart.dart`: Eine zweite App würde Einstellungen und Arbeitsordner mit der ersten teilen; der Arbeitsordner wird bei Start und Ende geleert ([E5](0005-ergebnisse-als-dateien.md)). Stirbt die App, bleibt die Socket-Datei liegen; der nächste Start merkt das an der abgelehnten Verbindung und legt sie neu an, so dass keine Sperrdatei den Start blockiert.

## Zweite Instanz für den Testbetrieb (Linux)

Mit `MOOCP_INSTANZ=<name>` (bis zu 16 Kleinbuchstaben, Ziffern, Bindestriche) läuft unter Linux eine zweite App neben der normalen, etwa der Testbau neben der angemeldeten App. Einstellungen, Einzelstart-Socket, Protokoll, Plugins und Sicherungen liegen in `moocp-<name>` statt `moocp`, ebenso Arbeitsordner und MCP-Kanal im Laufzeitordner; die Brücke mit derselben Variable erreicht nur diese Instanz. Die Instanz richtet keine KI-Werkzeuge ein und trägt keine aus, speichert keine Anmeldung, benutzt den Schlüsselbund nicht und aktualisiert sich nicht. Schlüsselbund und `shared_preferences` hängen an der Programmkennung und wären sonst mit der normalen App geteilt.

Verworfen: nur `XDG_CONFIG_HOME` und `XDG_RUNTIME_DIR` umzubiegen. Ein anderer Laufzeitordner trennt Wayland von der Anzeige, die Brücke fiele auf den Kanal der normalen App zurück, und Schlüsselbund wie Einrichtung blieben geteilt. macOS und Windows sind offen.

## Verworfen

Ein `flock(2)`: Es hätte dasselbe geleistet, braucht aber einen Dateideskriptor, den Dart nicht herausgibt, und damit einen FFI-Aufruf von `open(2)` mit variadischem `mode`-Argument, das auf dem Mac anders übergeben wird.
