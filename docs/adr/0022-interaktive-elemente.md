# E22 Interaktive Elemente nur als Datei im abgeschotteten Rahmen

Status: gilt. Für genau einen Vorgang lässt sich jede Regel hier mit einer Codeausnahme aufheben, die ein Werkzeug oder Plugin mit Begründung anfordert und die Lehrkraft in einer roten Codewarnung bestätigt ([E43](0043-codeausnahme-im-einzelfall.md)); ohne sie gelten die Regeln unverändert.

## Entscheidung

Kleine HTML-Anwendungen zum Ausprobieren und Üben, ohne Bewertung und ohne Gedächtnis, als Ersatz für H5P. Ein Element ist eine eigene HTML-Datei im Dateibereich des Editorfelds, eingebunden mit `<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/….html">` – nie mit `allow-same-origin`, ohne `allow` und `allowfullscreen`; den Anfang ihres Kopfs setzt die App (`lib/moodle/elemente.dart`): eine Content-Security-Policy, die jedes Nachladen sperrt außer Stylesheet, Schriften und Bildern des eigenen Moodle, und einen Wächter, der die Datei anhält, wenn sie außerhalb des Rahmens läuft.

Der Schutz liegt im Browser, nicht in einer Prüfung am Text: Ohne `allow-same-origin` kommt das Element nicht an Seite, Sitzung, Cookies und Speicher (gemessen), und verschleierter Code ändert daran nichts; die Prüfung am Text meldet nur früh, was ohnehin gesperrt wäre. Nur die Navigation des Rahmens selbst sperrt keine Policy; eine fremde Adresse im Element fängt deshalb die Prüfung am Text ab, und an Seite und Sitzung käme das Element auch dann nicht.

Neuen Code direkt im Text (`<script>`, `on…`, `javascript:`, `srcdoc`), neue Rahmen ohne genau diese Abschottung und neue HTML-, SVG- oder XML-Dateien mit Code, die kein Element sind, weist die App beim Schreiben ab – Moodle liefert solche Dateien direkt aus, und über einen Link oder in einem neuen Tab geöffnet liefe ihr Code ohne Rahmen; was schon in Moodle steht, bleibt und erscheint als Befund (E17). Elemente gibt es in Kursinhalten, nicht in Fragen und Wikis; in einer Frage nur mit Codeausnahme (E43), im Wiki gar nicht, weil dieser Weg keine eingebundenen Dateien schreibt.

Die KI schlägt sie vor, wo sie an einer Stelle mehr bringen als Text und Bild. Der Skill beschreibt die Möglichkeit offen, ohne Katalog von Arten, im Gleichanteil `einsatz.md`, den `moodle` und `lernsituation` ohnehin laden; das Wissen zum Bauen steht in `references/elemente.md`. Messungen, Policy und ihre Grenzen: Kopfkommentar von `elemente.dart`.

## Verworfen

Skripte direkt im Text (liefen in der Sitzung jedes Betrachters, auch der Lehrkraft, an der Sperrliste vorbei); `<iframe srcdoc>` (der Moodle-Editor löscht `srcdoc` beim nächsten Speichern, und ein Filter vor manchen Instanzen weist Formulare mit `srcdoc` oder `<script>` ab, auf der Testinstanz bei Abschnitt und Buchkapitel); diesen Filter mit `data:`-Adressen oder einer Kodierung zu umgehen (nie – er ist eine Schutzmaßnahme des Betreibers, das Hochladen einer Datei dagegen eine gewöhnliche Moodle-Funktion); Elemente in Fragen (die bewertet werden, und für Interaktives dort gibt es STACK mit JSXGraph); ein eigener Skill (lädt nur, wenn jemand nach ihm fragt, und wer die Möglichkeit nicht kennt, fragt nicht); eine Höhe, die sich dem Inhalt anpasst (bräuchte ein Skript auf der Seite selbst).
