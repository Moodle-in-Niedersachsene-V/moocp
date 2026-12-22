# E33 Gruppierungen lesen und anlegen; Fehlendes ist eine Rückfrage

Status: gilt. Ergänzt [E3](0003-sperrliste-und-positivliste.md) und [E29](0029-sicherungen-und-verzweigung.md).

## Entscheidung

1. **Eine Gruppierung, die im Zielkurs fehlt, bricht nie still ab.** Nennt `aendern` bei `groupingid` einen Namen, den das Formular nicht anbietet, kommt vor dem Schreiben eine Rückfrage an die Lehrkraft (E29, unabhängig von der Freigabestufe). Sie nennt die vorhandenen Gruppierungen und den Weg weiter. Das gilt für jede Aktivität, die `aendern` ändern darf.
2. **`gruppierungen_lesen`** zeigt Gruppierungen und ihre Gruppen, je Gruppe mit Moodles interner Nummer, dazu die Gruppen ohne Gruppierung. Die Gruppierung steht in ihrem Formular, die Gruppen darin auf der Zuordnungsseite; dort stehen auch alle übrigen Gruppen des Kurses zur Wahl, ihre Nummer im Wert der Option („5."). Hat der Kurs keine Gruppierung, kommen die Gruppen mit Nummer aus dem Angebot der Voraussetzungen im Formular „Aktivität anlegen" (`M.core_availability.form.init`). Das Freitextfeld „Gruppen-ID" (`idnumber`) wird nie gelesen oder gezeigt, ebenso wenig Mitglieder oder ihre Zahl; `group/index.php`, `members.php` und `overview.php` bleiben gesperrt (A1). Gruppennamen gehen an eine gemeinsame Stelle (`gruppen_ausgabe.dart`), an der eine Prüfung gegen Namen der Teilnehmenden (#569) ansetzen kann. Die Einstellungen `groupingid` und `teamsubmissiongroupingid` einer Aktivität zeigt `aktivitaet_lesen` mit Name und Nummer.
3. **`gruppierung_anlegen`** legt eine Gruppierung an, dazu die Gruppen, die es im Kurs noch nicht gibt, und ordnet sie zu. Das Zuordnen geht über die Zuordnungsseite. Die Freigabe gilt ab Stufe „alle“, weil Gruppen und Gruppierungen keine Sichtbarkeit haben und Lernende sie nur über Aktivitäten erreichen. Gibt es die Gruppierung schon (etwa nach einem Abbruch mitten im Anlegen), ergänzt das Werkzeug nur fehlende Gruppen; es entfernt und benennt nichts um. Ein zweiter Aufruf führt so einen abgebrochenen zu Ende.
4. **Die Positivliste nimmt vier Lesepfade und drei Schreibpfade auf:** Neue Gruppe und neue Gruppierung nur mit `id` 0, Zuordnen nur als Hinzufügen. Entfernen, Umbenennen, Löschen und das Ändern bestehender Gruppen gibt es nicht. Ob `id` bei einer neuen Gruppe leer oder 0 ist, hängt vom Formular ab; beides gilt als neu.
5. **Bei bestehenden Gruppenwahlen (`choicegroup`) ändert `aendern` Beschreibungstext und gemessene normale Optionen**, darunter Gruppenmodus und Gruppierung nur dort, wo das Formular sie anbietet, sowie `limitanswers` und die Voraussetzungen (`availabilityconditionsjson`). Die ausgewählten Gruppen stehen in `serializedselectedgroups`, individuelle Limits in `group_<id>_limit`; beides führt die App unverändert mit und prüft es vor dem Schreiben sowie beim Zurücklesen exakt. Limits ändern sich nur, wenn der Auftrag sie nennt: über die Einstellung `gruppenlimits`, eine ganze Zahl ab 0 für alle ausgewählten Gruppen oder je Gruppenname, nur für schon ausgewählte Gruppen; ein unbekannter oder doppelter Name bricht vor dem Schreiben ab. Das Feld `generallimitation` ist kein gespeichertes Feld, sondern nur ein Browser-Helfer, der die `group_<id>_limit`-Felder füllt; `aendern` lehnt es vor Freigabe und Schreiben ab und verweist auf `gruppenlimits`. Gruppenauswahl ändern, Dateien und Bilder bearbeiten sowie Anlegen sind nicht freigegeben. So erweitert die Formularbearbeitung weder Gruppenzuordnung noch Mitgliedschaften. Collabora bleibt auf Gruppenmodus, Gruppierung und Voraussetzungen beschränkt.
6. **Nach einer Wiederherstellung** bleibt die Zuordnung eine Handlung der Lehrkraft mit Werkzeugen: Gruppierungen der Quelle lesen, im Ziel `aendern` mit `groupingid`, bei Bedarf vorher anlegen. Die Rückmeldung der Wiederherstellung nennt diesen Weg.

## Verworfen

- **Gruppen und Gruppierungen mitsichern:** Das verlangte Nutzerdaten in der Sicherung (E29, A1).
- **Automatisch anlegen:** Eine Gruppierung ändert, wer eine Aktivität sieht oder bearbeitet. Die Lehrkraft entscheidet.
- **Gruppenübersicht lesen, um vorhandene Gruppen zu finden:** `group/overview.php` zeigt Mitglieder. Vorhandene Gruppen ergeben sich stattdessen aus der Zuordnungsseite einer bestehenden Gruppierung.

## Gemessen

- Die Zuordnungsseite hat eine leere `action`; die Nummer der Gruppierung steht nur in der Adresse der Seite. Gesendet wird deshalb an die Seitenadresse samt Query.
- Die Werte der Auswahl `addselect[]` sind keine reinen Zahlen; die Positivliste prüft nur eine kurze Kennung.
- Eine Textseite hat kein Feld `groupingid`; eine Aufgabe hat es.
- Löschen von Gruppen und Gruppierungen gibt es nicht; Proben bleiben im Testkurs stehen.
