# Regeln für die Oberfläche

Wie Fenster und Dialoge der App aufgebaut sind und sich bedienen lassen. Erst die Abläufe entwerfen, dann die Fenster. Gilt für neue und geänderte Oberflächen.

## Aufbau

- **Nach Aufgaben der Lehrkraft, nicht nach Teilen der App:** Die Oberfläche folgt dem, was die Lehrkraft erreichen will (anmelden, ein KI-Werkzeug einrichten, eine Freigabe entscheiden), nicht den Klassen und Modulen dahinter.
- **Häufiges zuerst:** Die häufigste Aufgabe braucht die wenigsten Schritte; Seltenes und Einstellungen für Fortgeschrittene dürfen tiefer liegen.
- **Eine Hauptaktion je Fenster oder Dialog:** deutlich erkennbar, alles andere sichtbar nachrangig.
- **Vorhersehbare Wege:** Die Lehrkraft sieht, wo sie ist, wie sie dorthin kam und wie sie zurückkommt.
- **Einzelheiten erst bei Bedarf:** Gezeigt wird, was der aktuelle Schritt braucht; Weiteres lässt sich aufklappen.

## Bedienung

- **Sinnvolle Vorgaben:** vorausfüllen, was bekannt ist oder sich ermitteln lässt; nicht fragen, was die App selbst herausfinden kann; zuletzt Gewähltes merken. Ausgenommen sind Entscheidungen, die eine ADR bewusst ohne Vorgabe verlangt, etwa ein Häkchen in einer Freigabe.
- **Wiedererkennen statt erinnern:** Auswahl, zuletzt Benutztes und den Zusammenhang zeigen, statt die Lehrkraft etwas aus dem Gedächtnis eingeben zu lassen.
- **Am Gegenstand handeln:** Aktionen sitzen an dem, worauf sie wirken (am Profil, am Plugin, am Eintrag), nicht in einem getrennten Formular.
- **Fehler verhindern statt melden:** Eingaben begrenzen, beim Tippen prüfen, und bei einer nicht verfügbaren Aktion sagen, warum sie nicht geht.
- **Fehlermeldungen helfen weiter:** was geschehen ist und was die Lehrkraft tun kann, in ihren Worten, neben der Ursache (am Feld, am Eintrag).
- **Sofortige Rückmeldung:** Jede Aktion hat eine sichtbare Antwort. Lange Vorgänge zeigen ihren Fortschritt, lassen sich abbrechen und laufen im Hintergrund, ohne anderes zu blockieren.
- **Jeden Zustand gestalten:** erster Start (mit einem Weg zum Anfang), Laden, Fehler, ohne Verbindung, leer, sehr viele Einträge.
- **Keine Eingaben verlieren:** Was die Lehrkraft eingegeben hat, bleibt beim Wechsel zwischen Bereichen und nach einer Fehlermeldung erhalten.
- **Einheitlich:** Dasselbe heißt gleich, steht an derselben Stelle und verhält sich gleich.
- **Keine Technik zeigen, die niemand braucht:** keine internen Bezeichner, Nummern oder technischen Zustände in der Oberfläche. Gewollt technisch sind das Protokoll (A4), der Quelltext vorher und nachher in einer Freigabe (E4) und die Version zum Kopieren.

## Tastatur und Maus

- **Alles geht über die Tastatur:** sinnvolle Reihenfolge der Tab-Taste, sichtbarer Fokus, die üblichen Tastenkürzel (Kopieren, Einfügen, Suchen), Kürzel für häufige Aktionen in Menüs und Tooltips genannt. Ausgenommen sind die Knöpfe, mit denen nach [E4](../adr/0004-freigabe-in-der-app.md) nur mit der Maus entschieden wird.
- **Maus:** Rückmeldung beim Überfahren, Tooltips an Knöpfen, die nur ein Symbol zeigen, Kontextmenüs als Abkürzung (nie als einziger Weg), Ziehen und Ablegen, wo es naheliegt, Mehrfachauswahl mit Umschalt und Strg.
- **Den Platz nutzen:** Übersichten (Tabellen, Liste mit Einzelheiten daneben, Seitenleisten) statt hintereinander gestapelter Seiten wie auf dem Telefon.
- **Fenster in jeder Größe:** Die Anordnung funktioniert vom kleinen bis zum großen Fenster; Größe, Lage und Aufteilung des Fensters bleiben über einen Neustart erhalten.
- **Die Konventionen des Betriebssystems** für Menüs, Fensterknöpfe, Dateidialoge und Tastenkürzel, auf Windows, macOS und Linux jeweils die eigenen.

## Barrierefreiheit

Mit Hilfstechnik bedienbar: Bedienelemente mit Beschriftung für Bildschirmleser, Fokusreihenfolge wie die Leserichtung, die Anordnung hält 200 % Schriftgröße aus, ausreichender Kontrast, nie Farbe allein als Bedeutung.

## Vor „fertig“

Jede Hauptaufgabe einmal durchgehen wie eine Lehrkraft beim ersten Mal: Schritte zählen, Sackgassen und unklare nächste Schritte suchen.
