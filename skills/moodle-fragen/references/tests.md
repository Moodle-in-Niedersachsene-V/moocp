# Tests zusammenstellen und Punkte in Ordnung halten

## Einen Test anlegen

Ein Test ist eine gewöhnliche Kursaktivität (Skill `moodle`):

```
aktivitaet_anlegen(kurs, abschnitt_id, typ: "quiz", name: "Klassenarbeit LF 3",
                   einstellungen: { "timeopen": "…", "attempts": "1", … })
```

**Die App legt ihn verborgen an** (in einem verborgenen Abschnitt folgt er diesem und ist über seine Adresse schon erreichbar; eine Klassenarbeit legst du dort mit `sichtbar: false` an) — gut so, solange er noch keine Fragen hat.
Ein leerer, sichtbarer Test verwirrt die Klasse, und bei einem Test mit
Zeitfenster ist ein Versehen schnell folgenreich. Die Antwort nennt die cmid.

Einsortieren, Umbenennen, Verschieben und Sichtbarmachen: Skill `moodle`.

## Den Aufbau lesen

`test_lesen(cmid)`:

```
Test cmid 15449: 4 Plätze auf 2 Seite(n), Summe der Punkte 7, Beste Bewertung 7, 2 je Seite
Zeilen: Seite · slotid · Typ · „Name" · Punkte · questionid
  S.1 · 2911 · multichoice · „ZZ Wahl" · 2 P. · 14966
  S.1 · 2912 · truefalse · „ZZ Ja/Nein" · 1 P. · 14961
  S.2 · 2913 · random · „Zufällig (ZZ Probekategorie)" · 2 P.
  S.2 · 2914 · stack · „ZZ Ohm" · 2 P. · 14962
Fragen mischen: aus (Testabschnitt 812), ab Seite 1
Befunde:
  - …
```

**`slotid` und `questionid` sind verschiedene Dinge.** Die slotid bezeichnet
den Platz *in diesem Test*, die questionid die Frage in der Sammlung. Punkte
setzt man am Platz, Inhalte ändert man an der Frage.

Ein **Zufallsplatz** (`random`) hat keine questionid — die Frage steht erst
beim Versuch fest. Stell solche Plätze in der Übersicht ausdrücklich als
Zufallsplatz dar, sonst wirkt der Test bestimmter, als er ist.

Die **Befunde** sind ein Verdachtsraster: Beste Bewertung ungleich Summe, Test
ohne Fragen, Fragen mit 0 Punkten, die keine Beschreibung sind, von Hand
gesetzte Seitenumbrüche, **bereits Versuche**. Findet es etwas, sag es dem
Nutzer von selbst — die Punkte-Abweichung fällt sonst erst auf, wenn die Noten
schon im Notenbuch stehen.

## Ändern: `test_aendern`

Alle Aktionen eines Auftrags in **einem** Aufruf — eine Freigabe, danach
zurückgelesen:

```json
[
  { "art": "frage_hinzufuegen", "frage": 14966 },
  { "art": "frage_hinzufuegen", "frage": 14961 },
  { "art": "zufall_hinzufuegen", "kategorie": 1642, "anzahl": 2 },
  { "art": "punkte", "platz": 2912, "wert": 2 },
  { "art": "beste_bewertung", "wert": "summe" },
  { "art": "mischen", "an": true }
]
```

`test_aendern(cmid, name, aktionen)` — `name` wie in `kurs_uebersicht`.

### Fragen einfügen

`frage_hinzufuegen {frage, seite?}` — ohne `seite` auf die letzte Seite. Die
Fragen kommen in der Reihenfolge der Aktionen in den Test; **leg sie also
gleich in der gewünschten Reihenfolge an**. Beim Einfügen übernimmt Moodle die
Punkte der Frage als Punktzahl des Platzes.

### Zufallsfragen

Ein Zufallsplatz zieht beim Start des Versuchs eine zufällige Frage aus einer
Kategorie. Damit bekommt jede Person eine andere Zusammenstellung — sinnvoll,
sobald der Pool deutlich größer ist als die Zahl der gezogenen Fragen.

`zufall_hinzufuegen {kategorie (id), anzahl, unterkategorien?, seite?}`

- **Die Kategorie muss genug Fragen enthalten.** Werden 5 Zufallsfragen aus
  einer Kategorie mit 4 Fragen gezogen, bleibt ein Platz leer.
- **Entwürfe zählen nicht mit.** Fragen im Status „Entwurf" werden nicht
  gezogen.
- Ein Zufallsplatz hat die Punktzahl, die beim Anlegen gesetzt wurde —
  unabhängig von der gezogenen Frage. Bei gemischten Punktwerten im Pool wird
  das leicht unfair; für Zufallsplätze Pools mit einheitlicher Punktzahl
  aufbauen.

### Plätze entfernen

`entfernen {platz}` nimmt den **Platz** aus dem Test, nicht die Frage aus der
Sammlung — die bleibt für andere Tests erhalten. Nenne dem Nutzer vorher, was
entfernt wird (Name aus `test_lesen`).

### Reihenfolge

`verschieben {platz, hinter, seite?}` — `hinter` ist die slotid des Vorgängers,
`0` heißt „ganz nach vorn". `reihenfolge {plaetze}` stellt eine komplette
Wunschreihenfolge her (alle slotids, jede genau einmal); bei mehreren
Testabschnitten geht nur `verschieben`.

**Die Seitenaufteilung ist der Haken dabei.** Drei gemessene Tatsachen:

1. Moodle nimmt beim Verschieben nur Zielseiten, die es gibt; die Seitenzahl
   ändert sich während des Umsortierens laufend.
2. Die App sortiert deshalb erst alles auf Seite 1 um und stellt eine
   **gleichmäßige** Aufteilung danach wieder her.
3. War die Aufteilung ungleichmäßig — von Hand gesetzt —, lässt sie sich nicht
   zurückrechnen. Dann **weigert sich die App** und ändert nichts. Sag das dem
   Nutzer; ist es ihm recht, geht es mit `seiten_egal: true` und danach
   `seiten`.

### Seiten neu aufteilen

`seiten {pro_seite}` — `0` heißt alles auf eine Seite. Das ordnet nur die
vorhandenen Plätze neu; die Testeinstellung „Neue Seite" (`questionsperpage`)
bleibt unberührt — **die Einstellung und die tatsächliche Aufteilung sind zwei
verschiedene Dinge** und widersprechen sich problemlos. Wer auch die Einstellung
ändern will, nimmt `aendern` am Test.

### Einzelne Seitenumbrüche

`seitenumbruch {platz, an}` setzt oder entfernt den Umbruch **hinter** dem Platz;
die übrige Aufteilung bleibt. Nicht hinter der letzten Frage, nicht entfernbar vor
einem Testabschnitt (er beginnt immer auf einer neuen Seite), nicht bei Versuchen.

### Testabschnitte

Gliederungsüberschriften **im Test**, nicht Kursabschnitte. `test_lesen` nennt je
Abschnitt Nummer, Überschrift, Mischen und erste Seite.

- `abschnitt_anlegen {seite, name}`: beginnt am Anfang der Seite, ab Seite 2. Soll
  er mitten auf einer Seite beginnen, zuerst `seitenumbruch` davor, im selben Aufruf.
- `abschnitt_umbenennen {abschnitt, name, neuer_name}`: `name` ist die jetzige
  Überschrift (ohne Überschrift `""`).
- `abschnitt_loeschen {abschnitt, name}`: nur die Überschrift geht, die Fragen
  bleiben und gehören zum Abschnitt davor; sein „Fragen mischen" entfällt. Der
  erste Abschnitt ist nicht löschbar.

### Bedingung zur vorigen Frage

`bedingung {platz, an}`: Die Frage ist erst beantwortbar, wenn die vorige
abgeschlossen ist. Wirkt nur, wenn die vorige Frage **während** des Versuchs
abschließbar ist (Frageverhalten mit sofortiger Rückmeldung oder mehreren
Versuchen, freie Navigation, ihr Testabschnitt nicht gemischt); sonst bricht die
App ab. Das Frageverhalten ist eine Testeinstellung (`aendern`).

### Fragen mischen — und was es nicht ist

Gemessen: „Fragen mischen" steht **nicht** in den Testeinstellungen, sondern
als Kästchen je Testabschnitt auf der Bearbeitungsseite des Tests. Vorgabe ist
**aus**. `test_lesen` zeigt den Stand, `mischen {an, abschnitt?}` schaltet —
`abschnitt` braucht es nur, wenn der Test mehrere Testabschnitte hat.

Nicht verwechseln:

| Einstellung | Wo | Wirkung |
|---|---|---|
| **Fragen mischen** | `test_aendern`, Aktion `mischen` | Reihenfolge der Fragen |
| **Antworten mischen** (`shuffleanswers`) | Testeinstellungen, Vorgabe Ja | Auswahl innerhalb einer Frage |

Beide zusammen ergeben für jede Person eine andere Testansicht. Wer darüber
hinaus will, dass nicht einmal dieselben Fragen erscheinen, braucht
Zufallsfragen oder Fragen mit variierenden Zahlenwerten (`calculatedsimple`,
`calculatedmulti`, STACK).

## Die drei Punktzahlen

Der häufigste Fehler in Moodle-Tests, und er fällt fast immer zu spät auf.

| Zahl | Wo sie steht | Was sie bedeutet |
|---|---|---|
| Punkte der Frage (`defaultgrade`) | an der Frage in der Sammlung | Vorgabe beim Einfügen in einen Test |
| Punkte des Platzes | am Platz im Test | Was die Frage **in diesem Test** zählt |
| „Beste Bewertung" | am Test | Was der Test **im Notenbuch** zählt |

1. **Die Punkte einer Frage nachträglich zu ändern wirkt nicht
   rückwirkend.** Tests, die die Frage schon enthalten, behalten ihre
   Platzpunkte.
2. **„Beste Bewertung" folgt der Summe nicht von selbst.** Fügt man Fragen
   hinzu, steigt die Summe, die Beste Bewertung bleibt stehen. Moodle rechnet
   dann alle Ergebnisse auf den alten Wert herunter.
3. Die Anzeige „Summe der Punkte" ist die Summe der Platzpunkte, nicht die
   Beste Bewertung. Beide Zahlen stehen dicht beieinander und werden ständig
   verwechselt.

`punkte {platz, wert}` setzt die Punkte eines Platzes; die Antwort nennt die
neue Summe gleich mit. `beste_bewertung {wert: "summe"}` gleicht an.

**Ob das Angleichen gewollt ist, entscheidet der Nutzer.** Es gibt gute Gründe
für eine abweichende Beste Bewertung — etwa einen Test über 37 Rohpunkte, der
im Notenbuch auf 100 skalieren soll. Frag, wenn die Abweichung nach Absicht
aussieht (glatte Zielzahl wie 10, 20 oder 100), und weise nur darauf hin,
statt ungefragt zu ändern.

## Vor jeder Änderung: gibt es schon Versuche?

`test_lesen` meldet es als Befund, und die Freigabe der App zeigt es mit
„ACHTUNG" an. Hat jemand den Test bereits geschrieben, verschieben Änderungen an
Punkten oder Fragen rückwirkend die Bewertungen. Dann **anhalten und
nachfragen**, auch wenn der Auftrag eindeutig klang.

Bei Versuchen weist `test_aendern` den ganzen Aufruf ab, bevor etwas geschieht,
wenn er eines davon enthält: `frage_hinzufuegen`, `zufall_hinzufuegen`,
`entfernen`, `verschieben`, `reihenfolge`, `seiten`, `seitenumbruch`,
`abschnitt_anlegen`, `bedingung`. Auch `frage_ersetzen` weist ab, sobald einer
der genannten Tests bereits Versuche hat (bei demselben Fragetyp stattdessen
eine neue Fragenversion über `fragen_version_importieren` oder `aendern`
anlegen). Nicht wiederholen; in `test_aendern` gehen `punkte` und
`beste_bewertung` weiter.

Die Zahl der Versuche ist eine Aggregatgröße und als Warnung erlaubt. **Wer**
geschrieben hat und **wie** — das ist tabu; die App fragt die Ergebnisseiten
gar nicht erst an.

## Überschreibungen für Gruppen

Mehr Zeit, andere Zeiten, mehr Versuche oder ein eigenes Kennwort für eine
**Gruppe**: `test_ueberschreibungen_lesen(cmid)` zeigt, was es gibt und welche
Gruppen zur Wahl stehen; `test_ueberschreibung_setzen` legt an oder ändert
(nur die angegebenen Werte), `test_ueberschreibung_loeschen` entfernt.
Zeitbegrenzung in Minuten.

- **Für einzelne Personen geht das nicht** (Datenschutz): Frag nicht nach
  Namen oder Nutzernummern, nimm auch keine entgegen. Die Lehrkraft macht es
  in Moodle: Test → „Überschreibungen" → „Nutzerüberschreibungen". Braucht eine
  Person etwa mehr Zeit, kann die Lehrkraft stattdessen in Moodle eine Gruppe
  anlegen und sie selbst zuordnen.
- Moodle speichert nur, was von der Testeinstellung abweicht; ein Wert gleich
  der Testeinstellung entfernt die Abweichung.
- **„Keine" geht nicht gegen eine Testeinstellung:** Hat der Test eine
  Öffnungs- oder Schließzeit, eine Zeitbegrenzung oder ein Kennwort, lässt
  sich das für eine Gruppe nicht abschalten (`aus`, 0 Minuten, leeres
  Kennwort bricht ab). Stattdessen einen großzügigen Wert vorschlagen, etwa
  mehr Minuten oder eine spätere Schließzeit. `attempts: 0` (unbegrenzt) geht.
- Gruppennamen können Namen von Lernenden sein: nicht in Inhalte übernehmen. Steht statt des Namens „(Name zurückgehalten)“, die Gruppe mit ihrer Nummer angeben.

## Testeinstellungen

`aktivitaet_lesen(cmid)` legt alle rund 160 Einstellungen nach
`cm-<cmid>/einstellungen.json`; `aendern(ordner, einstellungen)` setzt sie.
Für Klassenarbeiten die wichtigen:

| Schlüssel | Wofür, was geschieht | Werte |
|---|---|---|
| `timeopen`, `timeclose` | Öffnet und schließt; wirkt auch auf begonnene Versuche | `JJJJ-MM-TT SS:MM` oder `aus` |
| `timelimit` | Zeitbegrenzung je Versuch | Zahl und Einheit, wie angezeigt |
| `overduehandling`, `graceperiod` | Wenn die Zeit abgelaufen ist, und die Nachfrist | automatisch abgeben, Nachfrist, verwerfen |
| `attempts` | Erlaubte Versuche | unbegrenzt, 1–10 |
| `grademethod` | Bewertungsmethode; ein Wechsel rechnet alle Testnoten neu | bester, Durchschnitt, erster, letzter Versuch |
| `gradepass` | Bestehensgrenze | Zahl |
| `questionsperpagegrp` | Neue Seite; neu umbrochen wird nur ohne Versuche | nie, jede Frage, … |
| `navmethod` | Navigation; sequenziell verhindert das Zurückspringen | frei, sequenziell |
| `shuffleanswers` | Antworten mischen | ja, nein |
| `preferredbehaviour`, `canredoquestions`, `attemptonlast` | Frageverhalten, Neubearbeitung, auf dem letzten Versuch aufbauen | spätere Auswertung (Standard bei Klausuren), direkte Auswertung, interaktiv, adaptiv … |
| `duringoptionsgrp`, `immediatelyoptionsgrp`, `openoptionsgrp`, `closedoptionsgrp` | was Lernende während, direkt nach, später und nach dem Schließen sehen; bei Klausuren richtige Antworten erst nach dem Schließen | Kästchen je Angabe |
| `quizpassword`, `subnet`, `delay1`, `delay2` | wer wann beginnen darf: Kennwort, Netzbereich, Wartezeiten zwischen Versuchen | Text, Dauer |
| `browsersecurity`, `seb_quitpassword` | Browsersicherheit, Kennwort zum Beenden des Safe Exam Browsers | keine, Popup mit JavaScript-Sicherheit; Text |
| `precreateattempts` | Moodle legt Versuche schon vor dem Öffnen an | wie angezeigt |
| `gesamtfeedback_grenzen` | Gesamtfeedback in Stufen (unten) | Liste |

Die Werte stehen in `einstellungen.json` so, wie Moodle sie anzeigt; genau so
schreibst du sie zurück. Passt ein Wert nicht, nennt die App die
Möglichkeiten.

### Safe Exam Browser

Bietet die Instanz ihn an, stehen seine Einstellungen (`seb_…`) in
`einstellungen.json` und lassen sich über `aktivitaet_anlegen` und `aendern`
setzen. Für echte Klausuren wird danach gefragt; ob und wie er verlangt wird,
entscheidet die Lehrkraft, nicht du.

Zuerst der Modus `seb_requiresafeexambrowser`; die abhängigen Felder wirken nur
in ihm (im selben Aufruf setzen ist möglich, sonst bricht die App ab):

| Modus | Felder |
|---|---|
| 0 nein | keine |
| 1 manuell | `seb_showsebdownloadlink`, `seb_linkquitseb`, `seb_userconfirmquit`, `seb_allowuserquitseb` (dann `seb_quitpassword`), `seb_allowreloadinexam`, `seb_showsebtaskbar` (dann `seb_showreloadbutton`, `seb_showtime`, `seb_showkeyboardlayout`, `seb_showwificontrol`), `seb_enableaudiocontrol` (dann `seb_muteonstartup`), `seb_allowcapturecamera`, `seb_allowcapturemicrophone`, `seb_allowspellchecking`, `seb_activateurlfiltering` (dann `seb_filterembeddedcontent`, `seb_expressionsallowed`, `seb_regexallowed`, `seb_expressionsblocked`, `seb_regexblocked`) |
| 2 Vorlage | `seb_templateid`, `seb_showsebdownloadlink`, `seb_allowuserquitseb`, `seb_quitpassword` |
| 3 Konfigurationsdatei | die Datei, `seb_showsebdownloadlink`, `seb_allowedbrowserexamkeys` |
| 4 Client-Konfiguration | `seb_showsebdownloadlink`, `seb_allowedbrowserexamkeys` |

- **Welche Modi es gibt**, hängt von Rechten und Vorlagen der Instanz ab; die App
  nennt die möglichen Werte, wenn einer nicht passt.
- **Konfigurationsdatei:** die `.seb`-Datei nach
  `bereiche/filemanager_sebconfigfile/` im Ordner legen (höchstens eine, eine
  vorhandene vorher entfernen), Modus 3 setzen. Ein anderer Modus löscht sie in
  Moodle.
- **Verlangt die Instanz bei SEB ein Testkennwort**, setze `quizpassword` mit.
- **Hat der Test Versuche**, sind alle SEB-Felder gesperrt.
- **Kennwörter** (`quizpassword`, `seb_quitpassword`) stehen nicht im Protokoll,
  aber in `einstellungen.json` und in der Freigabe.

Zwei Einstellungen mit besonderer Wirkung:

- **Zeitfenster** (`timeopen` / `timeclose`): Ein Test mit gesetztem Fenster ist
  für Lernende außerhalb nicht erreichbar. Beim Anlegen einer Klausur immer
  ausdrücklich mit dem Nutzer klären.
- **Fragen mischen** zusammen mit Zufallsfragen ergibt sehr unterschiedliche
  Testexemplare — gewollt bei Klausuren, störend, wenn Aufgaben aufeinander
  aufbauen.

## Gesamtfeedback in Stufen

Moodle zeigt nach dem Versuch den Text der erreichten Stufe. Damit lässt sich
ein Lernpfad direkt am Test führen: bestanden → Link zum nächsten Schritt,
nicht bestanden → Link zurück oder zu einer Zusatzaufgabe. Ein anderer Einsatz
mit Grund ist willkommen.

- **Lesen:** `aktivitaet_lesen` nennt die Grenzen in `einstellungen.json` unter
  `gesamtfeedback_grenzen` („80% · 50%" oder „keine") und legt je Stufe eine
  Datei an: `feedbacktext[0].html` ist die beste, die letzte die unterste.
- **Ändern:** Grenzen als Liste von oben nach unten setzen, in Prozent
  (`["80%", "50%"]`) oder in Punkten (`[8, 5]`); Moodle zeigt danach immer
  Prozent. Zu n Grenzen gehören n + 1 Texte; neue Stufen sind neue Dateien im
  gelesenen Ordner.
- **Beim Anlegen** geht dasselbe: `aktivitaet_anlegen(…, typ: "quiz", ordner,
  einstellungen: {"gesamtfeedback_grenzen": […]})`.
- **Die Dateien gehören zur Position, nicht zum Text.** Wer eine Stufe mitten
  herausnimmt oder einschiebt, schreibt die Texte aller Stufen darunter neu.
  Entfallen Stufen am Ende, nennt die Freigabe sie.
- Jede Grenze liegt über 0 und unter der Bestbewertung, jede kleiner als die
  darüber. Ohne Bestbewertung gibt es nur eine Stufe.
- Links auf Aktivitäten mit Voraussetzungen sind **nicht geprüft**: ob der Link
  für Lernende wie erwartet funktioniert, prüft die Lehrkraft vor dem Einsatz.
