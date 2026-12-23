# E32 Ein Fenster für mehrere Moodle-Instanzprofile

Status: gilt. Ergänzt [E27](0027-einzelstart-mac.md) und [E31](0031-mcp-server-je-instanz.md), ersetzt keine von beiden.

## Entscheidung

Mehrere Moodle-Instanzen werden in einem moocp-Fenster über einen Profilauswähler bedient. Anmeldung, gespeicherte Anmeldedaten, Freigabestufe und MCP-Server gehören jeweils zum ausgewählten Profil.

Sichtbar ist das nur ab zwei Profilen. Mit einem sieht die App fast aus wie ohne Profile (nur „Profil bearbeiten“ gibt es auch dann): keine Auswahl, kein Profil- und MCP-Name in Titelzeile, Dialogen und Protokoll. Erst ab dem zweiten erscheinen die Auswahl und die Namen in der Fenstertitelzeile und in Freigabe- und Einstellungsdialogen; „KI-Werkzeuge einrichten“ nennt alle Profile (E13). Eine weitere Instanz verbindet man über die Einstellungen (Kategorie „Moodle-Instanzen“, unten in der Liste, „Weitere Moodle-Instanz verbinden …“; ab zwei Profilen zeigt sie die Profile zum Ansehen, gewählt und bearbeitet wird im Hauptfenster); löscht man zurück auf eines, verschwindet alles wieder. Steht ein Profil auf „keine“ (E20), zeigt die Profilauswahl es rot, auch wenn gerade ein anderes aktiv ist, und das Protokoll nennt es beim Start.

Profile lassen sich in der Oberfläche hinzufügen, bearbeiten und löschen. Das Löschen erfordert eine Bestätigung, entfernt Anmeldung und gespeicherte Anmeldedaten, stoppt den MCP-Server und trägt den Eintrag des Profils aus Claude Code, Codex und LM Studio aus. Bleibt ein Eintrag stehen, nennt die App Werkzeug und Namen, damit die Lehrkraft ihn von Hand entfernt. Die Deinstallation entfernt die Einträge aller gespeicherten Profile. Jedes Profil lässt sich löschen, auch das erste (Standardprofil) und das einzige: Der Knopf „Profil löschen“ steht im Dialog „Moodle-Profil bearbeiten“ und in den Einstellungen; löscht man das einzige, startet die App wie beim ersten Mal mit einem leeren Profil `moodle`. Den Dialog erreicht man auch mit einem Profil („Profil bearbeiten“ im Hauptfenster; eine Auswahl gibt es erst ab zwei). Ein neues Profil bekommt einen eigenen Port, einen eindeutigen MCP-Namen und einen eigenen Arbeitsordner. Die KI-Werkzeuge werden mit dem technischen Namen des Profils über die Brücke eingerichtet ([E21](0021-drei-ki-werkzeuge.md), [E31](0031-mcp-server-je-instanz.md)). Skills bleiben gemeinsam, da sie keine Instanzdaten enthalten.

## Gründe

E27 sperrt einen zweiten Prozess aus, weil Einstellungen, Protokoll und Arbeitsordner gemeinsam gehören und beim Beenden geleert werden. Getrennte Fenster je Profil würden diese gemeinsam genutzten Dateien, die Einzelstartsperre und die Bereinigung voneinander entkoppeln müssen. Ein Profilwähler hält den Besitz beim einen Prozess; die schon getrennten Moodle-Zugänge und MCP-Dienste bleiben voneinander isoliert.

## Folgen

- Gespeicherte Anmeldedaten gelten je Profil. Lehnt Moodle das gespeicherte Passwort beim Start oder beim Profilwechsel ab (E7), verwirft die App es, und ein Wechsel meldet nicht noch einmal damit an, bis ein neues eingegeben ist; sonst erzeugte jeder Wechsel einen weiteren Fehlversuch. Der Testzugang des Testbetriebs schreibt und löscht keine gemeinsamen Anmeldedaten.
- Beim Start meldet die App jedes Profil mit gespeicherten Anmeldedaten an, nicht nur das sichtbare, je Profil mit einem Versuch (E7); sonst fehlte der MCP-Server eines Profils, bis die Lehrkraft es einmal ausgewählt hat.
- Wechseln des Profils ändert die sichtbare Anmeldung und Freigabestufe. Bereits angemeldete Profile und ihre MCP-Server bleiben aktiv.
- Ein neu angelegtes Profil bekommt seine MCP-Verbindung über „KI-Werkzeuge einrichten“, das alle Profile in einem Durchgang einrichtet (E13). Der Server startet nach der Anmeldung dieses Profils.
- Das Protokoll und die Einstellungsdatei bleiben gemeinsam und werden nur von diesem Prozess beschrieben. Der Arbeitsordner bleibt ein Prozessordner; bei mehreren Profilen liegen neue Arbeitsdateien in Kennungs-Unterordnern.
- E27s Unix-Socket und Windows-Mutex bleiben pro moocp-Prozess und werden nicht nach Profil aufgeteilt.

## Verworfen

- **Ein Fenster je Profil:** kollidiert mit E27 und würde die gemeinsamen Einstellungen, das Protokoll und die Bereinigung in mehrere Prozesse teilen.
- **Ein MCP-Server für alle Profile mit Instanzparameter:** widerspricht E31 und macht eine ausgelassene Instanzangabe zur Verwechslungsquelle.
