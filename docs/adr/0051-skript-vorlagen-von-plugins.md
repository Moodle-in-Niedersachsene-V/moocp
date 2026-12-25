# E51 Skript-Vorlagen von Plugins

Status: gilt. Ausnahme von [E43](0043-codeausnahme-im-einzelfall.md) und [E22](0022-interaktive-elemente.md) für Skript-Vorlagen zugelassener Plugins: Dort gilt E43 „Nichts wird gemerkt“ und „Verworfen: Vorlagen eines Plugins mit Prüfsumme“ nicht. Für jeden anderen Code bleiben E22 und E43 unverändert.

## Entscheidung

**Ein Plugin darf feste Skripte mitbringen.** Sie stehen mit Platzhaltern in seiner `plugin.json` (`scriptTemplates`): Kennung, Name, was das Skript tut, von welchen Servern es lädt, die Platzhalter und der Programmcode. Der Code ist der des Plugins, nicht der KI.

**Die Lehrkraft stimmt einmal zu, beim Zulassen des Plugins.** Der Dialog zeigt jede Vorlage rot, mit Servern und vollem Programmcode, und sagt, dass die KI sie danach ohne Codewarnung einsetzen kann. Ändert sich eine Vorlage, ändert sich die Prüfsumme des Plugins (E35); bei einem Update, das moocp selbst installiert, zählt eine neue oder geänderte Vorlage als neues Recht (E42). Eine Zustimmung, bei der moocp die Vorlage nicht gezeigt hat, deckt sie nicht: moocp fragt neu.

**Beim Einbau liefert die KI nur Vorlagenname und Werte** (`skript_einbauen`). Die App setzt sie ein: Platzhalter stehen nur in Attributwerten in Anführungszeichen (sonst lädt das Plugin nicht), jeder Wert wird maskiert, eine Adresse ist `https:` und liegt auf einem Server der Vorlage. Die KI liefert nie Code, und nur der eben gebaute Block kommt an der Code-Schranke vorbei; dieselben Zeilen über `aendern` sind ein Befund wie jeder neue Code. Zu einem Skript gehören seine Attribute: Ändert ein Schreibvorgang den Link oder einen Wert darin, ist das neuer Code. Ein früherer Block derselben Vorlage wird ersetzt.

**Bilder als Platzhalter (`type: "image"`).** Ein Bild-Platzhalter steht als ganzer Wert in einem `data-*`-Attribut. Beim Einbau nennt die KI eine Bilddatei im Arbeitsordner (etwa eine zuvor aus demselben Kurs gelesene Datei); moocp prüft sie anhand der Datei-Signatur (nur PNG, JPEG oder WebP, kein SVG), verkleinert sie proportional auf höchstens 192 Pixel je Seite und 100 KB als PNG und bettet sie als `data:image/png;base64,…` direkt in den Skript-Block ein (bei `optional: true` ohne Wert leer). moocp führt keine eigene Bildablage und greift nicht in das Lesen oder Schreiben anderer Editorfelder ein. Eine gemeinsame Bildquelle über Kurse hinweg bleibt offen (#702).

**Keine zusätzliche Rückfrage, aber bei jedem Einbau ein Hinweis**, auf jeder Stufe: in der App, in der Antwort an die KI und im Protokoll. Er nennt Plugin, Vorlage, Aktivität, was das Skript laut Plugin tut, die Server und dass deren Betreiber das Geladene später ändern kann. Die Freigabe nach der Stufe (E20) gilt für die Änderung wie bei `aendern`; sie zeigt statt des Programmcodes, welche Vorlage mit welchen Werten hineinkommt.

**Rücklesen und Filter.** Gelesen, geschrieben und geprüft wird wie mit `aktivitaet_lesen` und `aendern` (A3). Weist ein Filter vor der Instanz das Formular mit dem Skript ab, sagt die App das und umgeht ihn nicht.

## Warum

Ein Widget, das eine Lehrkraft in vielen Aktivitäten braucht, führte sonst zu Handarbeit im Quellcode oder zu einer Codewarnung bei jedem Einbau, die nach dem dritten Mal niemand mehr liest. Ein fester Text, der vor dem ersten Einsatz einmal vorliegt und an eine Prüfsumme gebunden ist, lässt sich beurteilen; Code der KI ist jedes Mal ein anderer.

Die Grenze: moocp prüft weder, was das Skript tut, noch, ob die Angaben des Plugins zu Zweck und Servern stimmen. Dafür steht sein Autor ein (E35).

## Verworfen

Das Skript aus einem Snippet des Moodle-Editors zu lesen (braucht eine Einstellung der Administration; für Snippets, die die Administration anlegt, bleibt der Weg offen). Die Vorlage als HTML von der KI schreiben zu lassen und nur zu vergleichen (die KI sähe und liefert Code). Adressen auf beliebige Server zuzulassen (die KI, auch eine durch Kursinhalte beeinflusste, bestimmte dann, was im Kurs geladen wird).
