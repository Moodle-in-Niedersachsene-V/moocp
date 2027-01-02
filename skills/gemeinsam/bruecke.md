/* Gemeinsamer Block der Skills moodle und bbs-niedersachsen: was aus dem
 * Material einer Unterrichtsplanung in Moodle wird, und wie die Aktivitäten
 * heißen und aufeinander verweisen. Hier steht nur, was für jede Schulform
 * gilt. Was für Lernsituationen dazukommt (SchuCu-Seite, Handlungssituation,
 * Phasen), steht im Skill bbs-niedersachsen hinter diesem Block; wie angelegt
 * wird, im Skill moodle (references/abschnitte.md). @@EINHEIT@@ füllt
 * build.py je Skill.
 */
## Die Brücke: Aus einer @@EINHEIT@@ wird ein Kursabschnitt

Wer plant, denkt in Blättern und Schritten, Moodle kennt Abschnitte und Aktivitäten. Damit beides zusammenpasst, gilt: **Eine @@EINHEIT@@ ist ein Kursabschnitt**, bei Bedarf mit Unterabschnitten, und **jedes Blatt ist eine eigene Aktivität**.

| Planung | Moodle (Kurs) | Sichtbar für Lernende |
|---|---|---|
| @@EINHEIT@@ | Abschnitt (section), Titel = Titel | ja |
| Phase oder Teil davon | Unterabschnitt (subsection) — nur bei Bedarf, wenn der Abschnitt sonst unübersichtlich wird; sonst die Reihenfolge im Abschnitt | ja |
| Planungstabelle, Lehrerhandreichung mit Ablaufplan | Textseite, bei einer langen Handreichung ein Buch — ganz vorn im Abschnitt | **verborgen** |
| Arbeitsblatt, Titel „Arbeitsblatt n: …" | Aufgabe (assign), wenn etwas abgegeben wird — Aufgabentext = Blatt; sonst Textseite | ja |
| Lösung, Titel „Lösung zu Arbeitsblatt n: …" | Textseite **direkt hinter ihrem Blatt** | **verborgen — nie stealth** |
| Zusatzblatt, Titel „Hilfe zu Arbeitsblatt n: …" / „Vertiefung zu Arbeitsblatt n: …" | Textseite oder Aufgabe, ggf. mit Zugriffsvoraussetzung | ja |
| Infoblatt, Titel „Infoblatt n: …" | Textseite | ja |
| Zeichnung (SVG) | Bild im Entwurfsbereich der Seite, die es einbindet | mit der Seite |
| Was die Lernenden abgeben | Abgabe der Aufgabe (assign) | ja |
| Test, zum Üben oder als Leistungsnachweis | Test (quiz) — Skill `moodle-fragen` | ja |
| Weitere Lernträger: Sammeln und Vergleichen, Planen in Arbeitspaketen, gemeinsames Produkt, Prüfliste oder Laufzettel, Üben, Material zum Weiterarbeiten | Board, Kanban-Board, Wiki, Fortschrittsliste, Befragung, Test, Verzeichnis, Datei, Link, Unterkurs — Name ohne Kennung, er sagt, wozu die Aktivität da ist | ja |
| Lernweg durch die Aktivitäten des Abschnitts: Stationen, Pflicht und Wahl, Verzweigung | Lernlandkarte (learningmap) — Name ohne Kennung; jeder Ort verweist auf eine andere Aktivität des Abschnitts, deshalb entsteht die Karte zuletzt, gleich mit ihren Zielen | ja |

**Angelegt wird in der Reihenfolge des Unterrichts**, das Material der Lehrkraft davor, jede Lösung direkt hinter ihrem Blatt: Was für die Lehrkraft allein ist, steht vorn, damit sie es sofort sieht; die Lösung steht beim Blatt, weil sie sie dort bei Bedarf für die Lernenden freigibt. Planungstabelle, Handreichung und Lösungen sind einzeln verborgen: Leg sie mit `sichtbar: false` an. Bei allem für Lernende lässt du `sichtbar` weg, dann folgt es dem verborgenen Abschnitt und erscheint mit ihm. Ausnahme: Bildergalerie und Collabora legt die App immer einzeln verborgen an; nimm sie in den Plan für `sichtbarkeit_setzen` auf. So muss am Ende neben diesen nur der Abschnitt sichtbar geschaltet werden, und in der Kursübersicht erkennt man am „verborgen", was für die Lehrkraft ist. Weil neue Aktivitäten ans Ende des Abschnitts kommen, entsteht die Reihenfolge beim Anlegen von selbst — ohne Verschieben und ohne Freigabe. Nummeriert der Kurs seine Aktivitäten, bleibt das Material der Lehrkraft außerhalb der Zählung, eine Lösung nennt im Namen ihr Blatt. Darüber hinaus führst du keine eigene Nummerierung ein. Vor der Übergabe `kurs_uebersicht` — es warnt, wenn etwas erreichbar ist, das nach Lösung klingt; die Lösungen sind der klassische Unfall, und „verfügbar ohne Link" (stealth) schützt sie nicht.

**Maßgeblich ist, was in Moodle steht.** Ein Entwurf im Arbeitsordner ist nur der Weg dorthin: Er wird gleich in den Kurs gebracht; danach braucht ihn niemand mehr, und die App leert den Arbeitsordner beim Beenden. Die Lehrkraft sieht sich alles in Moodle an und ändert dort, auch von Hand. Jede spätere Änderung beginnt deshalb mit frischem Lesen aus Moodle und ändert den gelesenen Quelltext. Nie wird eine Seite aus dem Entwurf, einer älteren Datei oder dem Gedächtnis neu erzeugt: Ein alter Stand überschriebe, was die Lehrkraft inzwischen geändert hat, und im Zeilenvergleich der Freigabe geht das leicht unter.

**Der Name jeder Aktivität ist der Titel ihres Blatts**, samt Kennung: „Arbeitsblatt 2: Umsetzung und Prüfung", „Infoblatt 1: VLAN-Grundlagen", „Hilfe zu Arbeitsblatt 1: Die Aufteilung planen". Mit genau dieser Kennung verweisen die Blätter aufeinander („Infoblatt 1, Abschnitt 2", „Abb. 1 auf Arbeitsblatt 1") — so findet man in der Kursübersicht jedes Blatt, das ein anderes nennt. Wer ein Blatt in Moodle umbenennt oder teilt, zieht die Verweise auf den anderen Seiten nach.

**Weitere Aktivitäten tragen keine Kennung** — online zeigt das Icon, was sie sind. Ihr Name sagt, wozu sie da sind („Unsere VLAN-Aufteilung", „Prüfliste zum VLAN-Konzept"), und Blätter, Ablaufplan und Handreichung nennen sie mit diesem vollen Namen in Anführungszeichen: „Heftet eure Entscheidung an die Pinnwand „Unsere VLAN-Aufteilung"." Gedruckt findet man sie so auf der Kursseite wieder; in Moodle wird die Nennung in Anführungszeichen ein Link, wie die Kennung eines Blatts. Auch sie stehen im Ablaufplan, wenn es einen gibt, sonst benutzt sie im Unterricht niemand.

**In Moodle ist jeder Verweis auf ein anderes Blatt ein Link auf dessen Aktivität** — in den Blättern wie in der Handreichung. Linktext ist die Kennung, so wie sie im Satz steht (in „Lies: Infoblatt 1, Abschnitt 4" ist „Infoblatt 1" verlinkt); nur die Materialübersicht der Handreichung verlinkt mit dem ganzen Namen, weil dort die Namen der Inhalt sind. Online führt der Link mit einem Klick hin, gedruckt trägt der Text allein, weil jedes Blatt mit seiner Kennung beginnt. Eine für Lernende sichtbare Seite verlinkt keine Lösung. Im Entwurf stehen die Verweise als Text; nach dem Anlegen setzt die App die Links mit `links_setzen`, wenn jede Aktivität ihre Nummer hat.
