# E42 Lesemodus und Rollen

Status: gilt. Ergänzt [E2](0002-schreiben-ueber-formulare.md), [E3](0003-sperrliste-und-positivliste.md) und [E17](0017-moodle-ist-massgeblich.md).

## Entscheidung

Normale Moodle-Rollen und angepasste Rollen wie KI-Prüfer oder KI-Autor funktionieren ohne besondere Einrichtung in moocp. Maßgeblich sind die tatsächlich verfügbaren Rechte am jeweiligen Objekt. Rollennamen sind frei wählbar; zusätzliche Zuweisungen und Überschreibungen können die Rechte verändern. Eine Rolle wird nur benannt, wenn Moodle sie zuverlässig und ohne Zugriff auf geschützte Personen- oder Verwaltungsseiten liefert. Unbekannte Rechte gelten nicht als geprüft oder unbedenklich.

Ist das Bearbeitungsformular zugänglich, bleibt es die Quelle für das Bearbeiten. Andernfalls darf ein eigener Leseweg einen ausdrücklich gekennzeichneten Nur-Lese-Stand liefern. Dieser enthält Anzeigeinhalt, keinen Bearbeitungsquelltext, und ist vom Zurückschreiben ausgeschlossen. Ein abgelehnter Formularabruf beweist weder eine bestimmte Rolle noch fehlende Schreibrechte im gesamten Kurs. Fehler der Anmeldung, des Schutzdienstes oder der Verbindung werden nicht durch einen solchen Leseweg verdeckt.

Jede Aktivitätsart braucht eine geprüfte Inhaltsquelle. Für Aktivitäten mit Beiträgen oder Einträgen von Lernenden kommt ausschließlich die getrennt gelieferte Aktivitätsbeschreibung infrage. Eine ganze Beitragsseite laden und anschließend Namen herausfiltern genügt nicht. Nicht gelesene Inhalte und Einstellungen sowie Grenzen der Vollständigkeit werden ausdrücklich genannt. Die serverseitige Einschränkung durch eine Rolle ergänzt die Datensperre der App; sie ersetzt sie nicht.

Die App weist Administrator- oder Managerrechte nicht automatisch nach. Moodles normale Sitzungsdaten enthalten dafür keine eindeutige Eigenschaft; ein Verwaltungslink ist weder ein exklusiver Beleg für Site-Administratoren noch auf jedem Theme sichtbar. Die fehlende Nachweismöglichkeit wird nicht durch einen Testschalter oder eine scheinbar sichere Rollenheuristik ersetzt.

Bei Links wird auch die Zieladresse nicht aus der Anzeige gelesen: Moodle kann frei benannte URL-Parameter mit Namen, E-Mail-Adressen oder weiteren persönlichen Angaben des angemeldeten Kontos füllen. Ohne Bearbeitungsformular steht deshalb nur die auf der Kursseite angezeigte Beschreibung zur Verfügung. Dem Linkziel wird nicht gefolgt.

## Verworfen

- Rollen aus dem Namen, einem Bearbeitungslink oder einem HTTP-Fehler ableiten: Das verwechselt eine Zuweisung mit den wirksamen Rechten.
- Eine KI-Sonderrolle voraussetzen: Der Lesemodus soll auch mit Trainer/in ohne Bearbeitungsrecht auskommen.
- Anzeigeinhalt wie gespeicherten Quelltext zurückschreiben: Moodle-Filter und umgeschriebene Adressen könnten den Inhalt unbemerkt verändern.
- Administratorkonten sperren: Die bewusste Nutzung entscheidet die Lehrkraft selbst. Eine Warnung erfordert zunächst einen belastbaren Nachweis der Rechte.
