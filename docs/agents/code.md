# Regeln für den Code

Regeln für Dart, Flutter und die Struktur dieser App. Sie gelten für neue und geänderte Stellen; den Bestand bauen sie nicht um.

## Allgemein

- **Fachliches getrennt von Oberfläche und Moodle-Anfragen:** Was etwas entscheidet (prüfen, vergleichen, auswählen, zusammenstellen), steht in Klassen ohne Flutter und ohne eigene Anfragen an Moodle. Widgets zeigen Zustand an und reichen Eingaben weiter; der Moodle-Zugang holt und schickt. So lässt sich das Entscheidende ohne Oberfläche und ohne Instanz testen.
- **Was von außen kommt, wird an der Grenze geprüft:** Antworten von Moodle, gelesene Dateien, gespeicherte Einstellungen und Profile, Antworten von Plugins. Die Stelle, die es liest, prüft Form und Pflichtangaben; dahinter rechnet der Code mit geprüften Werten.
- **Code sinnvoll gliedern:** Jede Datei, Klasse und Funktion hat eine klar benennbare Aufgabe. Funktionen sind so kurz, dass man sie beim Lesen überblickt; Klassen sind so geschnitten, dass sich ihr Code wiederverwenden lässt und nichts doppelt steht. Geteilt wird, wenn sich Aufgaben trennen lassen, nicht wegen der Länge; was zusammengehört, bleibt zusammen. Ob das gelungen ist, beurteilt das Review.

## Tests

- **Wenige, aussagekräftige Tests:** Was automatisierte Tests prüfen und was nicht (Schutzgrenzen, Fachlogik, Regressionen, Vertragstests, Basispfad), regelt [docs/agents/testing.md](testing.md) („Was automatisierte Tests prüfen“).
- **Feste Daten:** Nummern, Zeitpunkte und Startwerte stehen im Test fest. Ein Test hängt nicht von der Uhrzeit, der Reihenfolge anderer Tests oder dem Zustand des Rechners ab.

## Dart

- **Kein `!`**, außer die Invariante ist an derselben Stelle offensichtlich (gerade geprüft, gerade gesetzt).
- **Auch in gewöhnlichen Funktionen keine Future stillschweigend verwerfen** (etwa in `onPressed`; der Analyzer meldet es, `discarded_futures`): die Funktion `async` machen und abwarten oder ausdrücklich `unawaited()`.
- **Unveränderliche Modelle:** Felder `final`, Änderungen über eine neue Instanz. Zustände und Ergebnisse als `sealed`-Klassen, ausgewertet mit `switch`, damit der Analyzer einen vergessenen Fall meldet.

## Flutter

- **Widget-Klassen statt Methoden, die Widgets liefern.**
- **Freigeben, was man anlegt:** Controller, Fokusknoten, Timer und Abonnements in `dispose`.
