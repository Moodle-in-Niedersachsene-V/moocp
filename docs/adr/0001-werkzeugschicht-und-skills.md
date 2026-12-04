# E1 Die App ist die Werkzeugschicht, die Skills sind die Wissensschicht

Status: gilt.

## Entscheidung

Die App spricht Moodle über HTTP mit einer eigenen Sitzung und bietet Werkzeuge über MCP an; die Skills tragen Didaktik, Regeln und Ablauf. Nie: einen Inhaltsfilter vor der Instanz umgehen (er schützt Sitzungsdaten), die Chrome-Erweiterung oder Downloads als Werkzeugschicht benutzen, Web-Service-Token oder ein eigenes Moodle-Plugin voraussetzen ([E23](0023-kein-moodle-plugin.md)).

## Verworfen

Die Chrome-Erweiterung als Werkzeugschicht (Rückgaben je Textfeld nach 1000 Zeichen abgeschnitten, ein nicht vorhersagbarer Inhaltsfilter – vollständiges Lesen zum Bearbeiten war nicht zuverlässig möglich); Umweg über Downloads (Freigabe je Seite, alle Schwächen der Erweiterung bleiben); den Filter umgehen (nie – er schützt Sitzungsdaten); Web-Service-Token oder eigenes Moodle-Plugin (setzt Administratorhandeln auf dem Server voraus, siehe [E23](0023-kein-moodle-plugin.md)).
