# Regeln für den Code

Regeln für Dart, Flutter und die Struktur dieser App. Sie gelten für neue und geänderte Stellen; den Bestand bauen sie nicht um.

## Allgemein

- **Fachliches getrennt von Oberfläche und Moodle-Anfragen:** Was etwas entscheidet (prüfen, vergleichen, auswählen, zusammenstellen), steht in Klassen ohne Flutter und ohne eigene Anfragen an Moodle. Widgets zeigen Zustand an und reichen Eingaben weiter; der Moodle-Zugang holt und schickt. So lässt sich das Entscheidende ohne Oberfläche und ohne Instanz testen.
- **Kein auskommentierter Code, keine Änderungsnotizen** in Kommentaren („jetzt mit …“, „behoben …“, „früher …“). Der Verlauf steht in den Commits.
- **Was von außen kommt, wird an der Grenze geprüft:** Antworten von Moodle, gelesene Dateien, gespeicherte Einstellungen und Profile, Antworten von Plugins. Die Stelle, die es liest, prüft Form und Pflichtangaben; dahinter rechnet der Code mit geprüften Werten.
- **Nichts umformatieren, was die Änderung nicht berührt:** Eine Datei wird nicht als Ganzes neu formatiert oder umsortiert. Der Bestand folgt `dart format` nicht; eine Umformatierung im Vorbeigehen machte den Diff unlesbar.

## Tests

- **Feste Daten:** Nummern, Zeitpunkte und Startwerte stehen im Test fest. Ein Test hängt nicht von der Uhrzeit, der Reihenfolge anderer Tests oder dem Zustand des Rechners ab.
- **Nie abschwächen, damit es grün wird:** Ein roter Test wird nicht gelockert, übersprungen oder gelöscht, um durchzukommen. Entweder der Code wird repariert, oder die Person am Rechner entscheidet, dass sich die geprüfte Erwartung geändert hat.

## Dart

- **Kein `!`**, außer die Invariante ist an derselben Stelle offensichtlich (gerade geprüft, gerade gesetzt).
- **Jede Future wird abgewartet** (`await`) oder ausdrücklich losgelassen (`unawaited()`). Abonnements werden gekündigt, Streams geschlossen.
- **Unveränderliche Modelle:** Felder `final`, Änderungen über eine neue Instanz. Zustände und Ergebnisse als `sealed`-Klassen, ausgewertet mit `switch`, damit der Analyzer einen vergessenen Fall meldet.

## Flutter

- **Zustand mit Flutters Bordmitteln** (`setState`, `ChangeNotifier`, `ValueNotifier`). Ein Paket zur Zustandsverwaltung kommt nur nach Absprache dazu.
- **Widget-Klassen statt Methoden, die Widgets liefern**, und `const`-Konstruktoren, wo es geht.
- **Nach `await` erst `context.mounted` prüfen**, bevor der `BuildContext` wieder benutzt wird.
- **Freigeben, was man anlegt:** Controller, Fokusknoten, Timer und Abonnements in `dispose`.
- **Anordnung nach Fenstergröße** (`LayoutBuilder`, `MediaQuery.sizeOf`), nicht nach Plattform; nur Menüs, Fensterknöpfe, Dateidialoge und Tastenkürzel folgen dem Betriebssystem.
- **Widget-Tests** für nicht triviale Dialoge und Abläufe: was angezeigt wird und was ein Klick auslöst.
