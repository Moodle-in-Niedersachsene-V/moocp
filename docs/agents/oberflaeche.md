# Regeln für die Oberfläche

Wie Fenster und Dialoge der App aufgebaut sind und sich bedienen lassen; für die Seiten des Installers gilt [installer/CLAUDE.md](../../installer/CLAUDE.md). Die Regeln gelten für neue und geänderte Oberflächen. Wo eine ADR oder A1–A11 für ein Fenster oder einen Dialog etwas festlegt (was er zeigt, ob er eine Vorgabe hat oder sich etwas merkt, wie entschieden wird, was gesperrt ist), gilt das; diese Regeln gelten für das Übrige.

## Aufbau

- **Nach Aufgaben der Lehrkraft, nicht nach Teilen der App:** Die Oberfläche folgt dem, was die Lehrkraft erreichen will (anmelden, ein KI-Werkzeug einrichten, eine Freigabe entscheiden), nicht dem Aufbau des Codes dahinter.
- **Häufiges zuerst:** Die häufigste Aufgabe braucht die wenigsten Schritte; Seltenes und Einstellungen für Fortgeschrittene dürfen tiefer liegen.
- **Eine Hauptaktion je Fenster oder Dialog:** deutlich erkennbar, alles andere sichtbar nachrangig.
- **Vorhersehbare Wege:** Die Lehrkraft sieht, wo sie ist, wie sie dorthin kam und wie sie zurückkommt.
- **Einzelheiten erst bei Bedarf:** Gezeigt wird, was der aktuelle Schritt braucht; Weiteres lässt sich aufklappen.

## Bedienung

- **Sinnvolle Vorgaben:** vorausfüllen, was bekannt ist oder sich ermitteln lässt; nicht fragen, was die App selbst herausfinden kann; zuletzt Gewähltes merken.
- **Wiedererkennen statt erinnern:** Auswahl, zuletzt Benutztes und den Zusammenhang zeigen, statt die Lehrkraft etwas aus dem Gedächtnis eingeben zu lassen.
- **Am Gegenstand handeln:** Aktionen sitzen an dem, worauf sie wirken (am Profil, am Plugin, am Eintrag), nicht in einem getrennten Formular.
- **Fehler verhindern statt melden:** Eingaben begrenzen, beim Tippen prüfen, und bei einer nicht verfügbaren Aktion sagen, warum sie nicht geht.
- **Fehlermeldungen helfen weiter:** was geschehen ist und was die Lehrkraft tun kann, in ihren Worten, neben der Ursache (am Feld, am Eintrag).
- **Sofortige Rückmeldung:** Jede Aktion hat eine sichtbare Antwort. Lange Vorgänge zeigen ihren Fortschritt und laufen im Hintergrund, ohne anderes zu blockieren. Abbrechen bietet die Oberfläche nur an, wo der Vorgang wirklich anhält.
- **Jeden Zustand gestalten:** erster Start (mit einem Weg zum Anfang), Laden, Fehler, ohne Verbindung, leer, sehr viele Einträge.
- **Keine Eingaben verlieren:** Was die Lehrkraft eingegeben hat, bleibt beim Wechsel zwischen Bereichen und nach einer Fehlermeldung erhalten; ein Passwort nicht.
- **Einheitlich:** Dasselbe steht an derselben Stelle und verhält sich gleich.
- **Keine Technik zeigen, die niemand braucht:** keine internen Bezeichner, Nummern oder technischen Zustände in der Oberfläche.

## Tastatur und Maus

- **Alles geht über die Tastatur:** sinnvolle Reihenfolge der Tab-Taste, sichtbarer Fokus, die üblichen Tastenkürzel (Kopieren, Einfügen, Suchen), Kürzel für häufige Aktionen in Menüs und Tooltips genannt.
- **Maus:** Rückmeldung beim Überfahren, Tooltips an Knöpfen, die nur ein Symbol zeigen, Kontextmenüs als Abkürzung (nie als einziger Weg), Mehrfachauswahl mit den Zusatztasten des Systems (Umschalt, dazu Strg oder auf dem Mac die Befehlstaste).
- **Den Platz nutzen:** Übersichten (Tabellen, Liste mit Einzelheiten daneben, Seitenleisten) statt hintereinander gestapelter Seiten wie auf dem Telefon.
- **Fenster in jeder Größe:** Die Anordnung richtet sich nach der Fenstergröße (`LayoutBuilder`, `MediaQuery.sizeOf`), nicht nach der Plattform, und funktioniert vom kleinen bis zum großen Fenster.
- **Die Konventionen des Betriebssystems** für Menüs, Fensterknöpfe, Dateidialoge und Tastenkürzel, auf Windows, macOS und Linux jeweils die eigenen.

## Barrierefreiheit

Mit Hilfstechnik bedienbar: Bedienelemente mit Beschriftung für Bildschirmleser, Fokusreihenfolge wie die Leserichtung, die Anordnung hält 200 % Schriftgröße aus, ausreichender Kontrast, nie Farbe allein als Bedeutung.

## Beim Entwurf

Jede Hauptaufgabe im Entwurf durchgehen wie eine Lehrkraft beim ersten Mal: Schritte zählen, Sackgassen und unklare nächste Schritte suchen.
