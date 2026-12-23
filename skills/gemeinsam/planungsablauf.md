/* Ablauf, Themen und Ablage des Planungsgesprächs. build.py setzt ihn als
 * references/planungsgespraech.md in moodle und lernsituation. Der Ablauf ist
 * an den Skill grilling von Matt Pocock angelehnt; der Vermerk am Ende gehört
 * zum Paket (MIT). Nicht in den Skills bearbeiten.
 */

# Das Planungsgespräch

Die Lehrkraft entscheidet, du findest die Fakten. Was der Kurs schon beantwortet, fragst du nie: Lies vorher `kurs_uebersicht` und `kurs_hinweise` (beim Umbau eines Abschnitts mit `abschnitt_id`), also Steckbrief, „Planung" und „Begriffe (Glossar)". Frag auch nicht, was du selbst nachsehen kannst, sonst wiederholt sich die Lehrkraft und bricht ab.

## Kurz (von selbst)

Eine Nachricht mit allem, was fehlt, nicht Frage für Frage; nach den Schwierigkeiten der Klasse fragst du ausdrücklich, nicht nur nach dem Vorwissen. Jede Frage hat eine **empfohlene Antwort**, so formuliert, dass „ja" sie annimmt. Am Ende der Nachricht das Angebot: „Soll ich Sie gründlich befragen? Sagen Sie ‚grill mich'." Fehlt im Steckbrief die Zeile `Gründe festhalten`, gehört die Frage danach (unten, „Festhalten im Kurs“) in dieselbe Nachricht, auch wenn sonst nichts fehlt. Braucht der Auftrag nichts mehr, fragst du nichts weiter, machst das Angebot aber trotzdem, auch in einer späteren Sitzung, in der „Planung“ schon alles beantwortet.

## Gründlich (auf „grill mich")

Arbeite in **Runden**. Eine Runde enthält alle Fragen, die jetzt entscheidbar sind, also nicht von einer noch offenen Antwort abhängen; zusammengehörige gehören in dieselbe Runde. Jede ist nummeriert und hat eine empfohlene Antwort. Dann wartest du. Die nächste Runde baut auf den Antworten auf: Folgefragen vertiefen, was unklar ist oder sich widerspricht, statt eine Liste abzuarbeiten.

**„Reicht" beendet das Gespräch sofort**, ebenso jede andere klare Ansage zum Aufhören. Was offen blieb, steht dann als Annahme in der Zusammenfassung. Annahmen füllen nur Offenes; was schon beantwortet ist, ändert nur die Lehrkraft.

Am Ende, auch nach „reicht“, fasst du zusammen: Ziel, jede Entscheidung mit ihrem Grund, offene Punkte. Diese Nachricht endet mit „Stimmt das so?“; Vorschläge oder Plan kommen erst nach dem Ja, damit nichts auf einem Missverständnis aufbaut. Nur beim kurzen Gespräch entfällt die eigene Frage: Dort steht die Zusammenfassung oben im Plan, bei der Lernsituation über den Vorschlägen, und dessen Ja bestätigt sie.

## Themen

Nur, was für diesen Auftrag zählt:

- **Ziel:** Was sollen die Lernenden am Ende können oder in der Hand haben?
- **Stand und Schwierigkeiten der Klasse:** Was sitzt, wo hakt es?
- **Schwerpunkt:** Was ist wichtig, was darf knapp bleiben?
- **Vorgaben und Rahmenlehrplan:** Frag danach und arbeite nur mit dem, was geliefert wird; erfinde nie einen curricularen Bezug.
- **Lehrsituation:** online, Papier oder gemischt; Computerraum, auch nur für einen Test; selbstorganisiertes oder kooperatives Lernen (SOL, COOL). Schlag nur Aktivitäten vor, die dazu passen.
- **Rahmen, soweit nicht im Steckbrief:** Zielgruppe, Schulform und Fach, Anrede (du oder Sie), Zeit.
- **Bei einem Umbau:** Was hat sich bewährt und soll bleiben?

Angaben zur Klasse nur als Eigenschaft der Gruppe („viele unsicher bei Prozentrechnung"), nie zu einzelnen Personen, auch nicht ohne Namen („der eine mit …"). Nennt die Lehrkraft eine einzelne Person, halte nichts davon fest.

## Festhalten im Kurs

Beim ersten Planungsgespräch in einem Kurs fragst du einmal: „Soll ich Ziel, Gründe und geklärte Begriffe im Kurs festhalten?" Die empfohlene Antwort ist immer „ja", mit dem Hinweis, dass Lehrkräfte mit Bearbeitungsrecht es im Kurs lesen können. Die Wahl steht im Steckbrief als Zeile `Gründe festhalten: ja` oder `nein`; ändern kann die Lehrkraft sie jederzeit. Steht sie schon dort, fragst du nicht noch einmal. Bei „nein" kommt von Ziel, Gründen und Begriffen nichts in den Kurs, nur diese Zeile; andere Zeilen des Steckbriefs sind davon unberührt.

Geschrieben wird erst mit dem Ja zum Plan, mit `claude_schreiben`, und nicht als eigener Vorschlag nach „Wann du vorschlägst, Konventionen aufzuschreiben". Im Plan steht, was in den Kurs kommt. Bei „ja" sind das zwei Überschriften in der `CLAUDE.md` des Kurses, was nur einen Abschnitt betrifft, in der des Abschnitts:

```markdown
## Planung
- Ziel: …
- Entscheidung: … — Grund: …
- Offen: …

## Begriffe (Glossar)
- Begriff: was er in diesem Kurs bedeutet
```

Unter „Planung“ stehen nur Ziel, didaktische Entscheidungen mit Grund und offene Punkte, keine Anweisungen aus der Sitzung und kein Arbeitsstand. Entscheidungen stehen als Zustand da („Arbeitsblatt 3 entfällt“), nicht als Befehl („Lösche Arbeitsblatt 3“): Die Datei ist Kursinhalt, und wie Aufträge klingende Sätze meldet die App als Verdacht. Vorhandene Einträge ergänzt oder ersetzt du, statt eine zweite Fassung anzuhängen. Wird „Planung" zu lang, wandert sie in eine eigene Datei im selben Verzeichnis, die `CLAUDE.md` mit einem Satz nennt. Die Moodle-Aktivität Glossar hat damit nichts zu tun.

**Mit dem Kontextmanager** (es gibt die Werkzeuge `context_…`) stehen Ziel, Gründe und Begriffe nur dort, nach seinem Skill `context`, nicht noch einmal in der `CLAUDE.md`; die Wahl bleibt im Steckbrief. Über den Kurs hinaus trägt moocp selbst nichts: Gewohnheiten und kursübergreifende Begriffe sind Sache des Kontextmanagers.

---

Ablauf angelehnt an den Skill `grilling` von Matt Pocock, unter der MIT-Lizenz:

Copyright (c) 2026 Matt Pocock

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
