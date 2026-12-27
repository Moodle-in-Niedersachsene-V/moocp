# E26 Zugangsdaten auf dem Mac und unter Linux im Schlüsselbund des Benutzers

Status: gilt. Ergänzt [E7](0007-anmeldedaten.md) für macOS und Linux; unter Windows gilt E7 unverändert.

## Entscheidung

Auf dem Mac liegt das Passwort im Schlüsselbund des Benutzers, über `flutter_secure_storage` mit `usesDataProtectionKeychain: false` (`lib/plattform/mac_schluesselbund.dart`). Der Haken und der Benutzername liegen wie unter Windows in `shared_preferences`. Es gelten dieselben Grenzen wie in E7: das Moodle-Passwort wird nur nach einer erfolgreichen Anmeldung gespeichert (die Zugangsdaten der Ausfüllhilfe und Selbstanmeldung, sobald die Lehrkraft sie hinterlegt, E41), und das Passwort geht nie über MCP hinaus und nie ins Protokoll (A2). Die gespeicherte SSO-Sitzung ([E41](0041-sso-anmeldung-ueber-die-moodle-seite.md)) liegt im selben Speicher.

Eine zweite Instanz (`MOOCP_INSTANZ`, [E27](0027-einzelstart-mac.md)) hat auf dem Mac einen eigenen Dienstnamen im Schlüsselbund.

Gründe nach dem Kommentar in `lib/plattform/mac_schluesselbund.dart`: Die Datenschutz-Schlüsselbundgruppe verlangt eine Team-ID zum Signieren, und ein Bau ohne Konto hat keine – auch das ausgelieferte Disk-Image nicht (E24). Die Entscheidung gilt für den Entwicklerbau; ob sie für eine Veröffentlichung hält, ist nicht geprüft.

Unter Linux liegt es im Secret Service der Sitzung (libsecret, etwa GNOME Keyring oder KeePassXC), ebenfalls über `flutter_secure_storage`; Haken und Benutzername stehen wie unter Windows in `shared_preferences`. Gespeichert und gelesen wird nur, wenn der Standard-Schlüsselbund da und entsperrt ist; das prüft die App vorab über `gdbus` (`lib/plattform/linux_schluesselbund.dart`), und ein gesperrter Bund wird über `secret-tool` zum Entsperren aufgefordert, weil libsecret sonst bei einem gesperrten Bund einen Dialog öffnet und die ganze App anhält. Ohne benutzbaren Bund geht es ohne gespeichertes Passwort weiter, die Lehrkraft sieht den Grund im Fenster (nie ein stilles Scheitern), und das Passwort liegt nie an anderer Stelle (Einzelheiten in [E24](0024-plattformen.md)).

## Folgen

- Ein Release-Bau für den Mac braucht eine Prüfung, ob der alte Schlüsselbund dort ebenso gilt. Das steht in [Issue #9](https://github.com/topse/moocp/issues/9).

## Verworfen

Das Passwort als Datei im Einstellungsordner: Das wäre Klartext auf dem Datenträger, und die DPAPI-Schutzwirkung gäbe es dort nicht. Die Datenschutz-Schlüsselbundgruppe: Sie braucht eine Team-ID, die der Entwicklerbau nicht hat. Unter Linux ein eigener Secretstore oder eine Datei mit dem Passwort, falls kein Schlüsselbund läuft: Das wäre derselbe Klartext auf dem Datenträger.
