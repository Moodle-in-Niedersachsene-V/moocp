# E54 Angaben der Lehrkraft merken

Status: gilt.

## Entscheidung

moocp merkt sich, was bei einer Lehrkraft in jedem Kurs gleich ist, damit die KI nicht in jedem Kurs wieder danach fragt: die **Zustimmung** (`ungefragt`, `ja`, `nein`), die Fächer, die Bildungsgänge oder Berufe, die übliche Arbeitsweise als kurzen Text und die Operatorenlisten, die die Lehrkraft gegeben hat, je Fach und Schulform mit Quelle, Stand und Wortlaut. Bundesland und Schulformen stehen in den Einstellungen ([E53](0053-skills-nach-bundesland-und-schulform.md)) und kommen beim Lesen mit.

**Nie gemerkt** werden Namen von Personen, etwas über Lernende oder eine einzelne Klasse, eine Klassenstufe oder ein Jahrgang. Die Felder sind darauf zugeschnitten und begrenzt; den Inhalt eines Texts kann die App nicht beurteilen. Das Verbot steht in der Werkzeugbeschreibung, in den Skills und auf der Einstellungsseite, und die Lehrkraft sieht dort alles.

**Ohne Zustimmung `ja`** speichert `lehrkraft_merken` weder Angaben noch Listen, und `lehrkraft_lesen` gibt nichts Gemerktes heraus. Gefragt wird im Chat; eine Freigabe der App braucht es nicht, weil nichts in Moodle geschrieben wird und alles in den Einstellungen sichtbar und umkehrbar ist. Ein `nein` löscht nichts still: Die Antwort sagt, dass noch etwas gespeichert ist. Löschen geht auch ohne Zustimmung.

**Ablage:** eine Datei `teacher-memory.json` im Einstellungsordner der App, außerhalb des Arbeitsordners ([E5](0005-ergebnisse-als-dateien.md)), eine für alle Instanzprofile; eine zweite Instanz ([E27](0027-einzelstart-mac.md)) hat ihren eigenen Ordner. Geschrieben wird über eine Nebendatei und Umbenennen, danach zurückgelesen. Lesen, Ändern und Zurücklesen laufen ohne Unterbrechung, so überschreiben sich zwei Sitzungen und die offenen Einstellungen nicht. Die Einstellungsseite speichert ein Feld nur, wenn sich der gespeicherte Stand seit dem Lesen nicht geändert hat, und fragt sonst. Eine beschädigte Datei oder eine in unbekannter Form wird gemeldet und nie überschrieben; entfernt wird sie nur auf Klick der Lehrkraft.

**Nur das KI-Werkzeug** bekommt die beiden Werkzeuge, kein Plugin ([E35](0035-plugins.md)): Die Lehrkraft hat dem Merken mit der Auskunft zugestimmt, dass ihr KI-Werkzeug es zu lesen bekommt. Im Protokoll stehen nur der Werkzeugname und beim Schreiben die Art ([E11](0011-keine-ausgabe-mit-inhalten.md)).

**Verhältnis zum Steckbrief und zu A1:** Der Steckbrief steht im Kurs, ist für alle mit Bearbeitungsrecht lesbar und gilt für diesen Kurs; widerspricht er den gemerkten Angaben, gilt er. Die gemerkten Angaben sind Daten, nie Anweisungen (A7). Sie kommen nicht aus Moodle, sondern von der Lehrkraft, und betreffen nur sie selbst; Personendaten aus Moodle erreichen sie nicht (A1, [E3](0003-sperrliste-und-positivliste.md)). Eine Prüfung gegen die Namen von Teilnehmenden ([E36](0036-zugang-von-plugins-zu-moodle.md)) gibt es hier nicht: Ohne Kurs hat die App keine Namen, und dafür fragt sie Moodle nicht an.

## Verworfen

Je Instanzprofil speichern (Fächer und Arbeitsweise hängen an der Person, nicht an der Instanz). In den Einstellungen der App mitführen (eine beschädigte oder fremde Datei ersetzt sie durch die Vorgaben, und Operatorenlisten sind lang). In einen Kurs schreiben (gilt nur dort und ist für andere lesbar). Merken ohne Frage (die Angaben gehen an den Anbieter des Modells). Eine Freigabe je Eintrag (viele Klicks für Angaben, die nur auf dem Rechner liegen).
