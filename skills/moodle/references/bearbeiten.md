# Anlegen und Bearbeiten von Aktivitäten

## Ablauf

**Neu anlegen:**

```
1. Ordner im Arbeitsordner anlegen, etwa  <Arbeitsordner>\ls3-auftrag\
2. Inhalt hineinschreiben (Datei-Werkzeug):  page.html / introeditor.html …,
   Bilder nach dateien\, Dateien nach bereiche\<feld>\
3. aktivitaet_anlegen(kurs, abschnitt_id, typ, name, ordner, einstellungen)
4. Antwort lesen: cmid, verborgen, Rückleseprobe
```

**Bestehendes ändern:**

```
1. aktivitaet_lesen(cmid)            -> <Arbeitsordner>\cm-<cmid>\
2. <feld>.html bearbeiten, dateien\ und bereiche\ anpassen
3. aendern(ordner, einstellungen)    -> Freigabe in der App, schreiben, zurücklesen
```

Der Ordner eines gelesenen Objekts weiß selbst, was er ist (`.stand/`); für
`aendern` genügt der Pfad. Jede Änderung beginnt mit frischem Lesen, auch wenn
der Ordner von früher in der Sitzung noch da ist: Maßgeblich ist, was in Moodle
steht, und die Lehrkraft kann inzwischen selbst gespeichert haben. Zeigt Moodle
beim Schreiben einen anderen Stand als beim Lesen, bricht `aendern` ab — dann
neu lesen und die Änderung am neuen Stand noch einmal anbringen.

## Was in den Ordner gehört

| Typ | Inhalt | Dateibereich |
|---|---|---|
| `page` Textseite | `page.html` — **der Seiteninhalt** (Pflicht); `introeditor.html` nur für die Beschreibung | — |
| `label` Textfeld | `introeditor.html` — der ganze Inhalt (Pflicht); zum Namen siehe unten | — |
| `assign` Aufgabe | `introeditor.html` Beschreibung, `activityeditor.html` Arbeitsanweisungen (erscheinen erst bei der Abgabe) | `bereiche/introattachments/` Zusätzliche Dateien |
| `folder` Verzeichnis | `introeditor.html` optional | `bereiche/files/` mit Unterordnern |
| `resource` Datei | `introeditor.html` optional | `bereiche/files/` — die eine Datei |
| `url` Link | `introeditor.html` optional | — (Adresse als Einstellung `externalurl`) |
| `subcourse` Unterkurs | `introeditor.html` optional | — (Zielkurs als Einstellung `refcourse`) |
| `stickynotes` Notizen | `introeditor.html` mit dem Sammelauftrag, optional | —; nur die statische Einrichtung, keine Beiträge oder Spalten |
| `subsection` Unterabschnitt | — (Beschreibung danach über `abschnitt_lesen`/`aendern`) | — |
| `learningmap` Lernlandkarte | `lernlandkarte.json` mit Orten und Wegen (`references/lernlandkarte.md`); `introeditor.html` optional | `bereiche/backgroundfile/` — das Hintergrundbild (Pflicht) |
| `book`, `quiz`, `qbank`, `checklist`, `questionnaire`, `wiki`, `board`, `kanban` | `introeditor.html` optional | — |
| `forum` Forum | `introeditor.html` die Beschreibung, optional | — |
| `glossary` Glossar | `introeditor.html` die Beschreibung, optional | — |
| `h5pactivity` H5P | `introeditor.html` die Beschreibung, optional | `bereiche/packagefile/` — genau eine `.h5p`-Datei (Pflicht) |
| `scorm` Lernpaket | `introeditor.html` die Beschreibung, optional | `bereiche/packagefile/` — genau eine `.zip`-Datei (SCORM, Pflicht; nur mit `code_ausnahme`) |
| `lesson` Lektion | `introeditor.html` die Beschreibung, optional | `bereiche/mediafile/` — höchstens eine verlinkte Datei |
| `workshop` Workshop | `introeditor.html`, `instructauthorseditor.html` (Anweisungen für die Einreichung), `instructreviewerseditor.html` (zur Beurteilung), `conclusioneditor.html`, alle optional | — |
| `data` Datenbank | `introeditor.html` die Beschreibung, optional | — |
| `choice` Abstimmung | `introeditor.html` die Frage, optional | — (Antwortoptionen als Einstellung `antwortoptionen`) |
| `feedback` Feedback | `introeditor.html`, `page_after_submit_editor.html` (Seite nach der Abgabe), beide optional | — |

Die häufigste Verwechslung: Der Inhalt einer Textseite gehört in `page.html`,
nicht in `introeditor.html`. Bilder liegen immer in `dateien/` und stehen im
Text als `@@PLUGINFILE@@/<name>`; die App lädt sie in den Entwurfsbereich des
Feldes, in dem sie vorkommen.

**Der Name eines Textfelds** ist sein „Titel im Kursindex", und der sagt, was das Textfeld ist: „Handlungssituation", „Hinweis zur Abgabe" — nicht der Textanfang. Ein kurzer Titel liest sich im Kursindex besser als ein abgeschnittener Satz, du findest das Textfeld damit in `kurs_uebersicht` wieder, und er bleibt stimmig, wenn sich der Text ändert. Das zählt, denn Moodle übernimmt beim Anlegen den mitgegebenen Namen und behält ihn beim Ändern, auch wenn sich der Text darunter ganz ändert (gemessen). Passt der Titel nach einer Änderung nicht mehr, gib in `aendern` einen neuen mit (`einstellungen: {"name": "…"}`); die Lehrkraft sieht ihn in der Freigabe. Heißt ein von Hand angelegtes Textfeld nach seinem alten Textanfang, schlag im Plan einen Titel vor. `name: ""` ließe Moodle den Namen aus dem jetzigen Textanfang bilden, aber nur einmal: Danach steht er fest wie jeder andere.

## Einstellungen setzen

Einstellungen gehen als Parameter `einstellungen` mit, Schlüssel wie in
`einstellungen.json`:

```json
{
  "duedate": "2026-10-15 23:55",
  "gradingduedate": "aus",
  "submissionplugins": { "Texteingabe online": "ja", "Dateiabgabe": "nein" },
  "grade": { "Maximalpunkte": "20" },
  "visible": "Auf der Kursseite verbergen"
}
```

| Art | Schreibweise |
|---|---|
| ein Steuerelement | der Wert als Text, wie er angezeigt wird: `"Nein"`, `"20"`, `"ja"` |
| Datum | `"JJJJ-MM-TT SS:MM"` oder `"aus"` |
| Optionsfelder mit demselben Namen | Beschriftung oder eindeutiger Wert aus `optionen`; deaktivierte Optionen sind nicht wählbar |
| mehrere Steuerelemente in einer Zeile | `{ "Beschriftung": "Wert" }` |

Unbekannte Schlüssel oder Werte brechen ab, **bevor** etwas geschrieben wird,
und die Meldung nennt die Möglichkeiten. Rate also nicht lange, sondern lies
die Meldung. Welche Schlüssel ein Typ hat, steht nach dem ersten Lesen in
`einstellungen.json`; beim Anlegen nennt Moodle fehlende Pflichtangaben mit
Feld und Beschriftung.

Passt der Text eines Auswahlfelds auf mehrere gleich benannte Optionen (Befund
beim Lesen, Abbruch beim Ändern), frag die Lehrkraft, welches Ziel gemeint ist,
und gib dann den Wert der Option statt ihres Textes an.

Den Namen setzt `aktivitaet_anlegen` selbst; beim Ändern ist er die
Einstellung `name`. Sichtbarkeit nie über `einstellungen`, sondern mit
`sichtbarkeit_setzen` — das geht über die Freigabe.

Berate die Lehrkraft mit den Tabellen unten; entscheiden tut sie. Die App
verhindert nur wenig:

- **Gesperrt** ist an einer bestehenden Aktivität, was beim Speichern Daten von
  Lernenden löscht oder sich nur beim Anlegen wählen lässt. Schlag es dort nicht
  vor; will die Lehrkraft es trotzdem, stellt sie es selbst in Moodle ein.
- Eine Einstellung, die noch niemand nachgesehen hat, etwa nach einem
  Moodle-Update, bleibt änderbar, wenn sie ein Schalter, eine Zahl oder eine
  Zeit ist. Freigabe und Antwort sagen dann „Wirkung nicht geprüft“; sag das
  auch der Lehrkraft.
- Von nicht nachgesehenen Auswahllisten und Freitexten steht in
  `einstellungen.json` nur die Beschriftung (`"ungeprueft": true`), und die App
  setzt sie nicht: Darin können Namen von Personen stehen.

### Notizen (`stickynotes`)

„Notizen“ ist ein eigenes Moodle-Plugin und nicht das Board (`board`). Ohne genannte Einstellungen übernimmt `aktivitaet_anlegen` die Moodle-Vorgaben. Mit `aktivitaet_lesen` und `aendern` pflegst du danach Name, Beschreibung und statische Einstellungen am selben Kursmodul; die Rückleseprobe vergleicht das Formular. Notizbeiträge, Stimmen, Spaltenverwaltung und Export gehören nicht zum Werkzeug.

`limitstickynotes` und `maxstickynotes` begrenzen neue Notizen pro Person; `votes`, `limitvotes` und `maxlimitvotes` regeln die Abstimmung und ihre Grenze. Bestehende Beiträge und Stimmen werden dadurch nicht gelöscht. `viewauthor` erlaubt berechtigten Lehrkräften die Autorenanzeige, `seeallnotes` unterscheidet gemeinsame Sicht und nur eigene Notizen, `moveallnotes` erlaubt Lernenden auch fremde Notizen zu verschieben. Kläre diese Wirkungen vor einer Änderung. `rotate` regelt die Drehung, `colors` die Farbwahl, `displaystickycaption` die Legende und `color1` bis `color6` samt `color1_meaning` bis `color6_meaning` die angebotenen Farben und ihre Bedeutung. Die konkreten Auswahlwerte stehen nach dem Lesen in `einstellungen.json`; schalte keine Option nur für eine vermeintlich sichere Vorgabe um.

### Aufgabe (`assign`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `allowsubmissionsfromdate`, `duedate`, `cutoffdate` | Abgabebeginn, Fälligkeit, letzte Abgabemöglichkeit. Nach `cutoffdate` kann niemand mehr abgeben; zwischen Fälligkeit und da gilt die Abgabe als verspätet |
| `gradingduedate` | Erinnerung an die Bewertung (Falle siehe unten) |
| `timelimit` | Bearbeitungszeit ab dem Öffnen, für Prüfungssituationen |
| `alwaysshowdescription` | Aufgabenstellung schon vor dem Abgabebeginn zeigen; aus, wenn sie nicht vorher bekannt sein soll |
| `submissionattachments` | zusätzliche Dateien nur während der Abgabe zeigen |
| `submissionplugins` | Abgabetypen: `{ "Texteingabe online": "ja", "Dateiabgabe": "ja" }`. Ändert, was Lernende abgeben können |
| `feedbackplugins` | Rückmeldearten (Kommentar, Datei, Bewertungstabelle) |
| `submissiondrafts` | Abgabe muss erst eingereicht werden; sinnvoll, wenn Entwürfe noch nicht bewertet werden sollen. Gesperrt, sobald es Abgaben gibt |
| `requiresubmissionstatement` | Eigenständigkeitserklärung vor der Abgabe |
| `maxattempts`, `attemptreopenmethod` | wie oft nachgebessert werden darf und wer das öffnet |
| `teamsubmission`, `teamsubmissiongroupingid`, `preventsubmissionnotingroup`, `requireallteammemberssubmit` | Gruppenabgabe: wer gemeinsam abgibt, ob es ohne Gruppe geht und ob alle einreichen müssen. Vorher klären, ob die Gruppen stehen |
| `sendnotifications`, `sendlatenotifications`, `sendstudentnotifications` | wer E-Mails zu Abgaben und Bewertungen bekommt; die letzte benachrichtigt Lernende |
| `blindmarking` | anonyme Bewertung: Bewertende sehen keine Namen; gesperrt, sobald es Abgaben gibt |
| `markinganonymous` | gibt bei anonymer Bewertung einzelne Bewertungen schon frei, bevor alle fertig sind; anonymisiert selbst nichts. Nur mit `blindmarking` und `markingworkflow` |
| `hidegrader` | Lernende sehen nicht, wer bewertet hat |
| `markingworkflow`, `markingallocation` | Bewertungsablauf mit Freigabestufen und Zuteilung: Lernende sehen Bewertungen erst nach der Freigabe; ohne Ablauf entfällt die Zuteilung |
| `grade` | Bewertung: `{ "Typ": "Punkt", "Maximalpunkte": "20" }`. Schon vergebene Noten können umgerechnet werden |
| `recalculatepenalty`, `gradepenalty` | Abzug bei verspäteter Abgabe; `recalculatepenalty` rechnet vergebene Noten neu |
| `advancedgradingmethod_submissions` | Bewertungsmethode: einfache direkte Bewertung, Bewertungsrichtlinie, Rubrik |

**Die Falle mit `gradingduedate`:** Moodle setzt die Erinnerung an die
Bewertung beim Anlegen auf einen Termin nahe heute. Schiebt man nur `duedate`
in die Zukunft, liegt die Erinnerung davor, und das Formular wird mit „Der
Erinnerungstermin zur Bewertung kann nicht früher liegen als das
Fälligkeitsdatum" abgewiesen. Also immer mitbehandeln — `"aus"` oder ein
Datum nach der Frist.

Fristen an bestehenden Aufgaben zu ändern trifft Lernende unmittelbar; die
Freigabe zeigt es, sag es trotzdem vorher im Chat.

### Gerechte Verteilung (`ratingallocate`)

- Plane das Wahlverfahren (`strategy`, als Schlüssel wie `strategy_order` oder
  `strategy_yesno`), Beginn (`accesstimestart`) und Ende
  (`accesstimestop`), Thema und Kapazität je Angebot. Lass
  dir die automatische Zuteilung (`runalgorithmbycron`) ausdrücklich bestätigen.
  Schlage als Vorgabe „aus“ vor. `publishdate` ist ein voraussichtlicher Termin
  für die Anzeige.
- `aktivitaet_lesen` und `aendern` lesen und ändern die Einstellungen. Richte
  dich nach den angebotenen Feldern. Moodle kann das Verfahren nach der ersten
  Wahl sperren.
- `verteilung_themen_lesen` liefert die Themennummern. Mit `thema` erhältst
  du auch die ausgewählten und verfügbaren Gruppennummern. `verteilung_thema_setzen`
  braucht für ein bestehendes Thema `thema` und `bisheriger_titel`.
  `aktiv: false` blendet das Thema für die Verteilung aus, auch wenn es schon
  gewählt wurde. `gruppen: []` hebt eine Gruppenbeschränkung auf.
- Beim Löschen fragt die App immer. Bei möglichen früheren Wahlen muss die
  Lehrkraft den unwiederbringlichen Verlust zusätzlich bestätigen.
- Die Lehrkraft startet die Verteilung manuell, wenn die Automatik aus ist,
  und veröffentlicht das Ergebnis in Moodle. Einzelwahlen und persönliche
  Zuteilungen sind für die KI gesperrt. Themenanhänge pflegt die Lehrkraft in
  Moodle unter „Themen“ beim jeweiligen Thema.

### Mootimeter (`mootimeter`)

- Biete Mootimeter an, wenn die Lehrkraft nach Mootimeter, Mentimeter,
  Echtzeitbefragung, Live-Umfrage, schneller Umfrage, Wortwolke (Begriffe
  sammeln, Assoziationen) oder Live-Quiz / Livequiz / Quiz fragt (sofern auf
  der Instanz verfügbar). Bei Anfragen nach Mootimeter oder Mentimeter gib eine
  gemeinsame Übersicht über alle drei Modi (`poll`, `wordcloud`, `quiz`); bei
  Anfragen nach Quiz oder Test bleibt der Moodle-Test weiterhin als Option.
  Berate zu den verfügbaren Visualisierungen (`saeulen`, `balken`, `torte` für
  `poll`/`quiz`; `max_eingaben` und `doppelte_erlaubt` für `wordcloud`) und zur
  Teilnahmeoption: anonyme Teilnahme (`anonym: true`) ist Vorgabe;
  nicht-anonyme Teilnahme nur auf ausdrücklichen Wunsch.
- Lege die Aktivität mit `aktivitaet_anlegen` (Name, optionale Beschreibung) an.
  Seiten liest du mit `mootimeter_lesen` und richtest sie mit
  `mootimeter_seite_setzen` ein:
  - `modus: "poll"`: `frage`, mindestens 2 `optionen` als `[{"text": "…"}]`,
    optional `darstellung` und `max_antworten` (`0` = unbegrenzt).
  - `modus: "wordcloud"`: `frage`, optional `max_eingaben` (`0` = unbegrenzt)
    und `doppelte_erlaubt` (`true`/`false`).
  - `modus: "quiz"`: `frage`, mindestens 2 `optionen` als
    `[{"text": "…", "richtig": true|false}]` (mindestens eine `richtig: true`),
    optional `darstellung` und `max_antworten` (`0` = unbegrenzt).
- Neue Seiten bleiben immer verborgen, Ergebnisfreigabe und Auflösung bleiben
  aus: die Lehrkraft schaltet jede Seite, die Ergebnisse und die gemeinsame
  Auflösung live im Unterricht in Moodle frei.
- Nach der ersten abgegebenen Antwort sperrt das Plugin den Anonymmodus
  (`anonym_gesperrt: true`); Änderungen an Frage oder Optionen wirken dann auf
  bestehende Antworten. Antwortoptionen und Seiten löscht die App nicht.
  Antworten, Ergebnisse und Namen von Lernenden bleiben gesperrt.

### Dringende Frage (`hotquestion`)

Lege die Aktivität mit `aktivitaet_anlegen` an. Der Aufgabentext steht in
`introeditor.html`. Anonyme Beiträge und das Ausblenden von Autorennamen
schlägst du im Plan nur auf ausdrücklichen Wunsch der Lehrkraft vor. Das sind
zwei Entscheidungen. `anonymouspost` erlaubt anonyme neue Beiträge, `authorhide`
ändert die Anzeige der Namen für Lernende auch bei vorhandenen Beiträgen.
`viewaftertimeclose` entscheidet, ob die Fragen nach dem Ende lesbar sind. Bei der
Anlage sind beide ausgeschaltet, sofern die Lehrkraft nichts anderes wünscht.
Lies für Änderungen zuerst mit `aktivitaet_lesen` frisch und speichere mit
`aendern`. Die App liest die Einrichtung aus dem Formular zurück. Die Lehrkraft
prüft die Namensanzeige vor dem Einsatz in Moodle und sieht Fragen und
Reaktionen dort.

### Etherpad Lite (`etherpadlite`)

Lege das Pad mit `aktivitaet_anlegen` verborgen an. Die Beschreibung steht bei
Bedarf in `introeditor.html`. Einen gewünschten Gruppenmodus gibst du im Plan
an. Für den Rest gelten Moodle-Vorgaben. Lies bei Änderungen zuerst die
Einrichtung mit `aktivitaet_lesen` frisch und ändere Name, Beschreibung oder
Gruppenmodus mit `aendern`. Kündige im Plan vor dem Abschalten des Gruppenmodus
an, dass Moodle je nach Konfiguration die Gruppen-Pads samt Texten löscht. Die
App verlangt dafür auf jeder Freigabestufe eine Bestätigung. Sie prüft die
Einrichtung am Bearbeitungsformular. Die Lehrkraft prüft vor dem Einsatz, ob
sich das Pad in Moodle öffnen lässt, und bearbeitet Pad-Texte dort.

### Anwesenheit (`attendance`)

**Vorgaben vor dem Anlegen nennen (abschaltbar):** Bevor du eine Anwesenheit oder einen Termin anlegst, nenne der Lehrkraft knapp die geltenden Vorgaben und frage, ob sie so passen:
- *Aktivität (`aktivitaet_anlegen`)*: verborgen, Bewertung (`grade`), Gruppenmodus (`groupmode`) und IP-Bereich (`subnet`) nach Moodle-Vorgabe (setzt die Instanz einen Standard-IP-Bereich, übernimmt Moodle ihn beim Anlegen; für garantiert ohne IP-Bereich `subnet: ""` mitgeben oder danach in `einstellungen.json` prüfen).
- *Termin (`anwesenheit_termin_setzen`)*: gemeinsamer Termin, Kalender/Abwesenheitsbericht nach Moodle-Vorgabe, Selbsteintragung, Passwort, QR-Code, automatische Markierung, IP-Bereich und IP-Teilung aus (oder: Übernahme aus `vorlage_termin`).
- Sagt die Lehrkraft, dass sie diese Nachfrage nicht mehr möchte (z. B. „nicht mehr fragen“ oder „künftig direkt mit Vorgaben“), verzichte im laufenden Gespräch darauf und biete an, diese Gewohnheit im Kontextbereich (falls vorhanden) oder auf der Kursseite `CLAUDE.md` als Konvention festzuhalten.

**Aktivität & Lesen:** Lege die Aktivität mit `aktivitaet_anlegen` verborgen an (`introeditor.html` optional; alle Einstellungen einschließlich `grade` und `subnet` sind setzbar und über `aendern` änderbar). Lies Termine und Statussatz mit `anwesenheit_lesen`; mit `termin` erhältst du alle Einstellungen dieses Termins (einschließlich Passwort als Wegwerfkennwort, QR-Code, automatischer Markierung, IP-Bereich und Statusoptionen), auch um ihn als Vorlage zu nutzen.

- **Termine, Gruppentermine & Vorlage (`anwesenheit_termin_setzen`):**
- Gemeinsame Termine und Gruppentermine anlegen (`datum` als `JJJJ-MM-TT`, `beginn` als `HH:MM`, `dauer_minuten`, optionale HTML-`beschreibung`) oder bestehende mit `termin` ändern. Für Gruppentermine (im Modus „Getrennte Gruppen“ Pflicht, bei „Sichtbare Gruppen“ optional) gibst du `gruppen` als Liste von Gruppennummern aus `gruppierungen_lesen` an; Moodle legt je Gruppe einen Termin an, die Gruppe eines bestehenden Termins lässt sich danach nicht mehr wechseln. Mit `vorlage_termin` übernimmt ein neuer Termin Uhrzeit, Dauer, Beschreibung und alle Optionen eines vorhandenen Termins derselben Aktivität (ausdrücklich mitgegebene Parameter überschreiben die Vorlage; nur `datum` ist dann Pflicht).
- Alle Moodle-Terminoptionen sind setzbar: `statussatz` (nur beim Anlegen), `kalender`, `abwesenheitsbericht`, `selbsteintragung`, `status_aenderbar`, `vorlauf_minuten`, `automatische_zuweisung`, `passwort` (Wegwerfkennwort nach E49), `zufallspasswort` (nur beim Anlegen), `qr_code`, `qr_code_rotierend` (z. B. für Konferenzen; erzeugt Passwort selbst und ist nicht mit `passwort`/`zufallspasswort`/`qr_code` kombinierbar), `automatische_markierung` (`aus`, `ja`, `unmarkiert`, `abschluss` + `automatische_markierung_aktivitaet`), `standard_subnet`, `subnet`, `ip_teilung` (`aus`, `minuten` + `ip_teilung_minuten`, `dauerhaft`).
- **Achtung IP-Bereich (`subnet`) und IP-Teilung (`ip_teilung`):** Am Termin lässt `anwesenheit_termin_setzen` beide standardmäßig aus; auf Aktivitätsebene nur auf ausdrücklichen Wunsch setzen (und falls die Instanz einen Standard-IP-Bereich vorgibt, ggf. ausdrücklich mit `subnet: ""` leeren). Weise die Lehrkraft vorher klar darauf hin, dass viele zentrale Landes- und Schul-Moodle-Instanzen hinter einem Proxy (Reverse-Proxy) laufen: Moodle sieht dort nicht die echte IP-Adresse der Endgeräte, sondern nur eine interne Serveradresse – eine IP-Beschränkung schlägt dann fehl oder sperrt alle Teilnehmenden aus. Nur nutzen, wenn die Umgebung das nachweislich unterstützt, und unbedingt vorher testen.
- **Keine Terminserien:** Moodle legt Serien nur als unabhängige Einzeltermine ohne Serienkennung an und bietet danach kein gemeinsames Bearbeiten (nur Sammel-Löschen und Sammel-Daueränderung). Mehrere Termine entstehen deshalb über einzelne Aufrufe mit `vorlage_termin`; Termine löscht die App nicht.

**Statussätze (`anwesenheit_status_setzen`):**
- `aendern` ändert Kürzel (1–2 Zeichen), Beschreibung (1–30 Zeichen), Punkte, `verfuegbarkeit` (`immer`, `nie`, `minuten` + `verfuegbar_minuten`), `vor_termin_verfuegbar`, `automatisch_unmarkiert` (nötig für automatische Markierung) und `sichtbar` (Ausblenden nur ohne erfasste Einträge).
- `hinzufuegen` ergänzt einen neuen Status, `loeschen` löscht einen ungenutzten Status (`loeschbar: true` in `anwesenheit_lesen`). Das Löschen fragt in der App auf jeder Freigabestufe.
- Weise im Plan darauf hin, dass Änderungen an bestehenden Status rückwirkend auf bereits erfasste Einträge wirken; an vorhandenen Aktivitäten fragt die App dafür auf jeder Freigabestufe. Das Erfassen der Anwesenheit und alle Auswertungen bleiben bei der Lehrkraft in Moodle.

### Collabora (`collabora`)

Lege die Aktivität mit `aktivitaet_anlegen` verborgen an. In ihrem Ordner im
Arbeitsordner liegt genau eine Vorlagendatei unter `bereiche/initialfile_filemanager/`.
Verwende die von der Lehrkraft bereitgestellte Datei. Fehlt sie, stimme Inhalt
und Dateiformat im Dialog ab und erstelle sie mit einem passenden Skill oder
Werkzeug deiner KI-Umgebung. Die Beschreibung in `introeditor.html` ist optional.
Die App wählt den Upload im Moodle-Formular und vergleicht nach dem Speichern
Dateinamen und Bytes der Vorlage. Die Lehrkraft prüft vor dem Einsatz, ob sich
das Dokument in Collabora öffnen lässt und die vorgesehenen Gruppen Zugriff haben.
Bei `verified: false` kann die Aktivität schon angelegt sein. Prüfe den gemeldeten
Stand mit der Lehrkraft, bevor du über einen weiteren Anlegeversuch entscheidest.

Bei bestehenden Collabora-Aktivitäten ändert `aendern` ausschließlich Gruppenmodus
und Gruppierung; Voraussetzungen ändert `voraussetzungen_setzen`. Lies die Aktivität frisch und verwende die angebotenen Optionen
aus dem Formular; eine Gruppierungsnummer aus einem anderen Kurs ist kein Beleg.
Texte, Dateien, Name, andere Einstellungen und unverändertes Neuspeichern bleiben
gesperrt. Die App öffnet die Collabora-Dokumentansicht nie. Meldet das Zurücklesen
`verified: false` mit „übrige Felder unverändert“, hat Moodle beim Speichern noch
etwas anderes verändert. Sag es der Lehrkraft und lies die Aktivität neu.

### Gruppenwahl und Bildergalerie

Bei bestehenden Gruppenwahlen (`choicegroup`) und Bildergalerien (`lightboxgallery`) kannst du Beschreibungstext und normale Optionen mit `aendern` bearbeiten, Voraussetzungen mit `voraussetzungen_setzen`. Lies zuerst frisch und nutze die angebotenen Optionen. Die App prüft den Stand und liest jede Änderung zurück.

#### Gruppenwahl (`choicegroup`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `multipleenrollmentspossible`, `maxenrollments`, `minenrollments` | ob man in mehrere Gruppen darf und in wie viele |
| `allowupdate` | Wahl nachträglich ändern; aus, wenn die Einteilung verbindlich sein soll |
| `limitanswers` | Obergrenzen je Gruppe einschalten (`gruppenlimits`) |
| `gruppenauswahl`, `gruppenlimits` | welche Gruppen zur Wahl stehen und wie viele hineindürfen |
| `showresults`, `publish`, `showunanswered`, `onlyactive` | was Lernende über die Wahl der anderen sehen; `publish` entscheidet, ob Namen dabeistehen. Vor dem Umstellen auf namentlich die Lehrkraft fragen |
| `timerestrict`, `timeopen`, `timeclose` | Zeitraum der Wahl |
| `sortgroupsby`, `defaultgroupdescriptionstate` | Darstellung der Liste |

Eine Gruppenwahl legt `aktivitaet_anlegen` verborgen an. Gib in `einstellungen.gruppenauswahl` mindestens eine vorhandene Kursgruppe mit ihrem Namen an, etwa `["Gruppe A", "Gruppe B"]`. Fehlende oder mehrdeutige Namen meldet die App vor dem Speichern. Kläre sie mit der Lehrkraft.

Übernimm Obergrenzen nur aus dem bestätigten Plan. `gruppenlimits` nimmt einzelne Grenzen wie `{"Gruppe A": 4}` oder eine Zahl für alle ausgewählten Gruppen. Die Grenzen wirken mit `limitanswers` auf „Aktivieren“. Bei aktiver Begrenzung verhindert die Obergrenze `0` einen neuen Beitritt zur Gruppe. Kläre deshalb die Grenze für jede Gruppe, bevor du die Begrenzung einschaltest. `generallimitation` ist eine Ausfüllhilfe im Browser.

Für die Pflege am selben Kursmodul liest du die Gruppenwahl frisch und benutzt `aendern`. Die App lässt Mitgliedschaften unberührt. Für eine Ergänzung enthält `gruppenauswahl` alle bisherigen und die neuen Optionen. Das Formular verrät nicht, ob eine Gruppe bereits gewählt wurde. Deshalb entfernt die App eine bisherige Option nur an einer Gruppenwahl, die in derselben Sitzung einzeln verborgen angelegt und nie sichtbar geschaltet wurde. Auswahl und Obergrenzen liest sie zurück.

**Gruppenwahl in einen anderen Kurs übernehmen:**

1. Quelle mit `aktivitaet_lesen`: „Gruppenauswahl“, „Gruppenlimits“ und `limitanswers` notieren.
2. Aktivität übertragen (`uebertragen`), die neue Aktivität im Zielkurs frisch lesen.
3. Ein `aendern` mit `gruppenauswahl`, `gruppenlimits` (je Gruppenname) und `limitanswers` wie in der Quelle. „ohne Wert“ lässt du bei `gruppenlimits` weg.
4. Fehlen Gruppen, speichert `aendern` nichts und nennt sie. Frage die Lehrkraft, ob sie angelegt werden sollen (in Moodle von Hand oder mit `gruppierung_anlegen`, das Gruppen nur zusammen mit einer Gruppierung anlegt). Lass keine fehlende Gruppe stillschweigend weg.
5. Enthält die übertragene Gruppenwahl im Ziel eine zusätzliche Wahloption, bricht `aendern` ab. Soll die Option entfallen, entfernt die Lehrkraft sie im Bearbeitungsformular in Moodle.

#### Bildergalerie (`lightboxgallery`)

`aktivitaet_anlegen` legt die Galerie verborgen an, mit Beschreibung aus `introeditor.html` und den gewünschten Anzeigeoptionen. Welche Einstellungen und Werte möglich sind, entscheidet das Formular der Instanz. Die App setzt Kommentare, öffentlichen Zugriff und RSS beim Anlegen auf „Nein“, soweit das Formular die Schalter anbietet, und liest die gesetzten Werte zurück. Lass diese drei Schalter beim Anlegen in `einstellungen` weg. Beim Anlegen sind weder `dateien/` für Bilder in der Beschreibung noch `bereiche/` für Galeriebilder vorgesehen.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `perpage`, `perrow`, `captionfull`, `captionpos`, `sortby`, `autoresizegroup`, `resize`, `extinfo` | Darstellung der Bilder; die Beschriftungen in Moodle genügen. `sortby` legt die Sortierung fest (Dateiname, Beschriftung oder natürlich); das Plugin kennt keine freie Einzelreihenfolge |
| `comments` | ob Teilnehmende Bilder kommentieren |
| `ispublic` | macht die Bilder ohne Anmeldung abrufbar; nur auf ausdrücklichen Wunsch und bei freien Bildern |
| `rss` | Bilder als Nachrichtenfeed abrufbar |

**Bilder, Beschriftungen, Sortierung und reiner Betrachtungsmodus (`galerie_lesen`, `galerie_aendern`):**

- **Datenschutz (A1):** `galerie_lesen` und Bildaktionen in `galerie_aendern` laden die Galerieansicht (`view.php`) nur nach frisch geprüftem `comments=0`. Sind Kommentare eingeschaltet, bleibt die Bildliste gesperrt; schalte zuerst Kommentare aus (über `galerie_aendern` mit Aktion `betrachtungsmodus` oder über `aendern`).
- **Reiner Betrachtungsmodus:** Leite ihn ausschließlich aus dem frisch gelesenen Stand ab (`comments` aus, `ispublic` aus, `rss` aus oder nicht angeboten). Behaupte nie etwas über frühere Beiträge oder Zugriffsprotokolle.
- **Bilder hinzufügen (`hinzufuegen`):** Nur Bilddateien aus dem Arbeitsordner (PNG, JPG, GIF, SVG; kein ZIP). Gleiche Dateinamen lehnt die App vorab ab, weil Moodle sie beim Hochladen still überspringt.
- **Bilder ersetzen (`ersetzen`):** Im Plugin nur als Löschen und Neu-Hochladen möglich. Die neue Datei braucht dieselbe Dateiendung wie das Zielbild; die App sichert das bisherige Bild vor dem Löschen im Arbeitsordner und nennt den Pfad im Fehlerfall. Die Freigabe fragt immer ab Stufe „mittel“ (wie Löschen) und warnt, dass bisherige Beschriftung und Schlagwörter verloren gehen; die Beschriftung setzt die App nach Möglichkeit wieder oder auf den neuen Text. Eine eigene Lösch-Operation ohne Ersatz bietet die App nicht an; einzelne Bilder löscht die Lehrkraft in Moodle.
- **Beschriftungen (`beschriftung`)** sind reiner Text ohne HTML. **Reihenfolge (`sortierung`)** ändert ausschließlich `sortby` (Dateiname, Beschriftung oder natürlich) – versprich nie eine freie Sortierung.
- **Nicht aus Sicht von Lernenden gemessen:** Anlegen, Bild-Upload, Ersetzen, Beschriftungen, `sortby` und der reine Betrachtungsmodus sind auf einer Testinstanz geprüft; Darstellung und Zugriff prüft die Lehrkraft vor dem Einsatz in Moodle.

### Gruppierungen nach der Wiederherstellung

Sicherungen ohne Nutzerdaten nehmen keine Gruppen und Gruppierungen mit. Auch
vorhandene Gruppen und „Getrennte Gruppen“ ersetzen die gewählte Gruppierung
nicht. Wer eine Aktivität mit Gruppierung wiederherstellt, ordnet sie danach zu:

1. Im Quellkurs `gruppierungen_lesen` und die Gruppierung der Aktivität
   (`aktivitaet_lesen`, Einstellung `groupingid`).
2. Im Zielkurs `aendern` mit `groupingid` auf den Namen aus der Quelle.
3. Meldet `aendern` eine **Rückfrage**, weil es die Gruppierung im Zielkurs nicht
   gibt: Stelle sie der Lehrkraft in diesen Worten -- „Soll die Gruppierung
   ‚…‘ mit den Gruppen … angelegt werden?" --, nenne die Gruppen aus der Quelle,
   und rufe erst nach ihrem Ja `gruppierung_anlegen` auf, danach `aendern` noch
   einmal. Ohne Ja bleibt die Aktivität ohne Gruppierung; sag ausdrücklich,
   dass sie fehlt. Lass sie nie stillschweigend weg.

Bestätige das Rückleseergebnis (`verified`), statt eine Übernahme zu behaupten.

### Textseite, Textfeld, Datei, Link, Buch (`page`, `label`, `resource`, `url`, `book`)

Hier geht es fast nur um die Darstellung, und Moodles Beschriftungen genügen.
Verzeichnisse stehen in `references/verzeichnisse.md`, das Buch in
`references/aktivitaeten.md`. Beim Link ist `externalurl` die Adresse; mit den
URL-Parametern (`parameter_…`, `variable_…`) hängt Moodle Angaben an die
Adresse an, auch solche über die aufrufende Person. Setze sie nur, wenn die
Lehrkraft genau das will, und sag, welche Angaben an wen gehen.

### Wiki (`wiki`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `wikimode` | gemeinsam oder persönlich, nur beim Anlegen wählbar. **Nur das gemeinsame** bearbeitet die App; das persönliche besteht aus Nutzerdaten. Ein Wiki im Gruppenmodus (`groupmode`) liest und schreibt die App nicht, auch solange der Kurs keine Gruppen hat: Mit Gruppen hat jede Gruppe eigene Seiten |
| `firstpagetitle` | Titel der Startseite, nur beim Anlegen wählbar — die erste Seite muss genau so heißen |
| `defaultformat` | Standardformat; die App schreibt HTML |
| `forceformat` | Format festlegen |

Die Seiten selbst entstehen mit `wikiseite_schreiben`.

### Board (`board`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `templateid` | Board-Vorlage (Exit Ticket, SWOT, Project Kanban board …); bringt Spalten mit. Die Wirkung auf ein bestehendes Board ist nicht belegt |
| `addrating` | wer Beiträge bewerten darf und ob Sterne sichtbar sind: nein, Teilnehmer/innen, Trainer/innen, alle |
| `hideheaders` | Spaltentitel vor Teilnehmer/innen verbergen |
| `sortby` | Sortierung: keine, Erstellungsdatum, Bewertung |
| `singleusermode` | Einzelnutzermodus: aus, privat, öffentlich; ändert, wer wessen Notizen sieht. Bei privat und öffentlich arbeitet die App nicht auf den Boards |
| `postbyenabled`, `postby` | Beiträge nur bis zu einem Datum |
| `userscanedit` | Teilnehmer/innen dürfen eigene Beiträge verschieben |
| `embed`, `hidename` | Board in die Kursseite einbetten, Namen dabei verbergen |
| `background_color` | Hintergrundfarbe |
| `completionnotes` | Abschluss nach n Beiträgen |

### Kanban-Board (`kanban`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `userboards` | Persönliche Boards: keine, zusätzlich, ausschließlich; ändert, wer ein eigenes Board hat. **Die App arbeitet nur auf dem Kursboard** |
| `history` | Protokoll der Karten führen |
| `showauthors` | Kartenersteller/in anzeigen: alle sehen dann, wer eine Karte angelegt hat |
| `usenumbers`, `linknumbers` | Kartennummern verwenden, verlinken |
| `completioncreate`, `completioncomplete` | Abschluss nach n erstellten bzw. abgeschlossenen Karten |

### Unterkurs (`subcourse`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `refcourse` | Zielkurs (Pflicht), als `{"kurs": 12, "name": "Kursname"}`: die Nummer und der Name, wie er in `meine_kurse` steht; beide müssen zu derselben Auswahl im Formular passen. Die Noten kommen aus diesem Kurs und ersetzen die bisherigen |
| `refcoursecurrent` | behält den bisherigen Zielkurs, solange er angehakt ist |
| `fetchpercentage` | Bewertungen als Originalwerte oder Prozentwerte übernehmen |
| `instantredirect`, `blankwindow` | gleich in den Zielkurs weiterleiten, in neuem Fenster öffnen |
| `coursepageprintprogress`, `coursepageprintgrade` | Fortschritt und Ergebnis auf der Kursseite zeigen |
| `completioncourse` | Abschluss erst, wenn der Zielkurs abgeschlossen ist |

Nach dem Zielkurs fragen und ihn im Plan mit Nummer und Name nennen; nie selbst einen wählen. Ist der bisherige Zielkurs eines vorhandenen Unterkurses nicht mehr wählbar, ändert die App nichts an ihm: Das macht die Lehrkraft in Moodle.

### Fortschrittsliste (`checklist`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `teacheredit` | Aktualisiert von: nur Teilnehmer/in, nur Trainer/in, beide; ändert, wer abhakt und welche Häkchen zählen |
| `autopopulate` | Kursmodule anzeigen: nein, aktueller Abschnitt, ganzer Kurs. Nur beim Anlegen: An einer bestehenden Liste setzt die App es nicht an, weil Abschalten die übernommenen Punkte samt Häkchen löscht |
| `autoupdate` | Abhaken bei Abschluss: nein, ja (nicht übergehbar), ja (übergehbar) |
| `useritemsallowed` | Teilnehmer/in darf eigene Einträge hinzufügen |
| `studentcomments`, `teachercomments` | Kommentare |
| `lockteachermarks` | Kennzeichnungen von Trainer/innen sperren |
| `duedatesoncalendar` | Fälligkeiten in den Kalender der Lernenden |
| `emailoncomplete` | wer bei Abschluss eine E-Mail bekommt |
| `maxgrade` | Beste Bewertung; Moodle rechnet die Noten neu |

### Befragung (`questionnaire`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `respondenttype` | `anonymous` (Vorgabe der App beim Anlegen) oder `fullname`: bei `fullname` steht an jeder Antwort, von wem sie ist |
| `qtype` | wie oft beantwortet werden darf |
| `respview` | wann Lernende die Ergebnisse sehen |
| `notifications` | wer bei neuen Antworten benachrichtigt wird |
| `opendate`, `closedate` | Zeitraum |
| `resume`, `navigate`, `autonum`, `progressbar` | Zwischenspeichern, Verzweigen, Nummerierung, Fortschrittsanzeige |
| `grade` | Bewertung der Teilnahme, nur beim Anlegen: An einer bestehenden Befragung setzt die App es nicht an, weil „Keine Bewertung" die Spalte samt Noten löscht |

Vorlagen (`create`) und `removeafter` (löscht alte Antworten) setzt die App nicht. Die Fragen stehen nicht im Formular: `references/aktivitaeten.md`.

### Abstimmung (`choice`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `antwortoptionen` | die Optionen (beim Anlegen Pflicht) als Liste: `["Ja", "Nein"]`, mit Obergrenze `{"text": "Station A", "obergrenze": 4}`. Ändern: `{"id": 12, "text": "…", "obergrenze": 4}` mit der `id` aus `einstellungen.json`; ein Text ohne `id` kommt dazu, `{"id": 12, "entfernen": true}` entfernt; nicht Genanntes bleibt. **Entfernen oder Leeren löscht in Moodle die Antworten darauf:** Die App fragt dann auf jeder Stufe und lehnt ab, sobald abgestimmt wurde. Umsortieren geht nicht, und Texte zu tauschen vertauschte die Antworten. Ein geänderter Text behält die abgegebenen Antworten; nach dem ersten Abstimmen nur berichtigen, nicht umdeuten |
| `limitanswers` | schaltet die Obergrenzen ein; Obergrenze 0 heißt dann, niemand kann die Option wählen |
| `showavailable` | zeigt die freien Plätze |
| `allowupdate` | Lernende dürfen ihre Wahl ändern |
| `allowmultiple` | mehrere Optionen wählbar; eingefroren, sobald abgestimmt wurde |
| `timeopen`, `timeclose`, `showpreview` | Zeitraum; Optionen schon vorher zeigen |
| `showresults` | ob und wann Lernende die Ergebnisse sehen |
| `publish` | Ergebnisse anonym oder mit Namen: Ein Wechsel gilt auch für schon Abgestimmtes, vorher ansprechen |
| `showunanswered`, `includeinactive` | wer noch nicht gewählt hat; inaktiv Eingeschriebene in den Ergebnissen |
| `display` | Optionen neben- oder untereinander |
| `completionsubmit` | Abschluss durch Abstimmen |

### Feedback (`feedback`)

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `timeopen`, `timeclose` | Zeitraum zum Ausfüllen |
| `anonymous` | anonym (Vorgabe) oder mit Namen: Ein Wechsel gilt für neue Abgaben; schon Begonnenes und Abgegebenes bleibt, wie es begonnen wurde, auch wenn die Seite dann „anonym“ zeigt. Darum vor dem Start entscheiden. Mit Namen zeigt Moodle der Lehrkraft auch, wer noch fehlt, anonyme Abgaben eingerechnet. Mit Namen nur auf ausdrücklichen Wunsch |
| `multiple_submit` | mehrmals ausfüllen. Friert Moodle das Feld nach Abgaben ein, lehnt die App die Änderung ab; dass es änderbar ist, heißt nicht, dass es noch keine Abgaben gibt |
| `email_notification` | Lehrkräfte bei jeder Abgabe benachrichtigen |
| `autonumbering` | Fragen nummerieren |
| `publish_stats` | Lernende sehen nach der Abgabe die Auswertung, auch über schon Abgegebenes; vorher ansprechen |
| `site_after_submit` | Adresse, zu der der Weiter-Knopf nach der Abgabe führt; leer: zum Kurs |
| `completionsubmit` | Abschluss durch Abgeben |

Die Fragen stehen nicht im Formular: `feedback_lesen` und `feedback_aendern` (`references/aktivitaeten.md`).

### Forum (`forum`)

Beiträge schreibt nicht `aendern`, sondern `forum_thema_anlegen` und `forum_antworten`. Die App liest dabei weder Beiträge noch Themenliste.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `type` | Forumstyp: `general` Standardforum, `eachuser` jede Person ein Thema, `qanda` Fragen und Antworten (erst selbst schreiben, dann lesen), `blog`, `single` eine einzelne Diskussion. Ein bestehendes Forum auf „eine einzelne Diskussion“ stellt die App nicht um: Moodle überschriebe einen Beitrag. Ist es schon eins, setzt Moodle bei jedem Speichern den ersten Beitrag auf Name und Beschreibung des Forums und das angemeldete Konto als Verfasser: im Plan nennen |
| `forcesubscribe` | Abonnement: bei „verbindlich“ und „automatisch“ abonniert Moodle die Teilnehmenden, und sie bekommen Mails; im Plan ansprechen |
| `trackingtype` | ob ungelesene Beiträge markiert werden |
| `duedate`, `cutoffdate` | Fälligkeit; nach dem letzten Termin sind keine Beiträge mehr möglich |
| `maxbytes`, `maxattachments` | Anhänge an Beiträgen |
| `lockdiscussionafter` | sperrt Themen ohne neue Beiträge |
| `blockperiod`, `blockafter`, `warnafter` | begrenzt, wie viel eine Person in einem Zeitraum schreibt |
| `rsstype`, `rssarticles` | RSS-Feed des Forums, wo die Instanz ihn anbietet |
| `assessed`, `scale`, `ratingtime`, `assesstimestart`, `assesstimefinish` | Beiträge einzeln bewerten |
| `grade_forum`, `grade_forum_notify`, `gradecat_forum`, `gradepass_forum` | das Forum als Ganzes bewerten |
| `displaywordcount` | Wortzahl unter Beiträgen |
| `completionpostsgroup`, `completiondiscussionsgroup`, `completionrepliesgroup` | Abschluss nach so vielen Beiträgen, Themen oder Antworten: Kästchen mit seiner Beschriftung aus `einstellungen.json`, die Zahl als `completionposts`, `completiondiscussions`, `completionreplies`; dazu `completion` auf `2` |

### Glossar (`glossary`)

Die App legt das Glossar an, stellt es ein und spielt Begriffe ein. Vorhandene Einträge und Kommentare bekommst du nie zu sehen; Einträge ändert oder löscht die App nicht. Die Einträge einer Unterrichtsvorlage legt `glossar_exportieren` als Datei ab ([Sichern](sicherung.md), „Glossar-Einträge mitnehmen“).

**Einträge:** `glossar_einspielen` mit `cmid`, `name` und `eintraege`, je `{"begriff": "…", "erklaerung": "<p>…</p>", "synonyme": […], "kategorien": […], "anhaenge": […]}` (nur `begriff` und `erklaerung` sind Pflicht; die Erklärung ist HTML oder reiner Text). Bilder stehen als `@@PLUGINFILE@@/<name>` in der Erklärung und liegen wie Anhänge in `<ordner>/dateien/`; `ordner` nennt den Ordner im Arbeitsordner. Die App baut die Importdatei selbst, liefere keine XML. Kein Code, keine interaktiven Elemente. Ein neues Glossar entsteht vorher mit `aktivitaet_anlegen`.

- Der Plan nennt Glossar und Begriffe mit Erklärung. Alle eingespielten Einträge sind **sofort freigegeben**, auch wenn `defaultapproval` aus ist: in einem sichtbaren Glossar sehen Lernende sie gleich.
- Ob Moodle gleichnamige vorhandene Begriffe ablehnt oder doppelt anlegt, hängt an `allowduplicatedentries`; die Freigabe sagt es. Zweimal derselbe Begriff in einem Aufruf ist nicht erlaubt.
- Die Antwort heißt „Angenommen“ mit Moodles Zahlen und je Begriff „eingespielt“ oder „abgelehnt“, `verified: false`: Der Inhalt ist nicht geprüft, sag das und bitte die Lehrkraft, im Glossar nachzusehen. Nicht deshalb erneut einspielen; bei unklarem Ausgang hält E37 weitere Einträge in diesem Glossar an.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `mainglossary` | `1` Hauptglossar, `0` Nebenglossar. Je Kurs gibt es höchstens ein Hauptglossar; es kann Begriffe aus den Nebenglossaren übernehmen. Gibt es schon eines, sperrt Moodle die Wahl |
| `globalglossary` | ja: Moodle verlinkt die Begriffe auch in anderen Kursen der Website; nur mit dem Recht dazu vorhanden. Vorher ansprechen |
| `defaultapproval` | `1`: neue Einträge sind sofort für alle sichtbar, und beim Speichern gibt Moodle auch alle wartenden frei. `0`: erst nach Freigabe durch die Lehrkraft |
| `editalways` | ob Lernende eigene Einträge jederzeit ändern und löschen, sonst nur kurz nach dem Schreiben |
| `allowduplicatedentries` | ob derselbe Begriff mehrfach vorkommen darf |
| `allowcomments` | ob Lernende Einträge kommentieren |
| `usedynalink` | Begriffe in Texten automatisch verlinken (wirkt nur mit dem Filter `glossary`) |
| `displayformat`, `approvaldisplayformat` | Anzeige der Einträge und der Freigabeliste, etwa `dictionary`, `encyclopedia`, `faq`, `fullwithauthor`, `fullwithoutauthor`; je nach Format mit Namen der Verfasser |
| `entbypage`, `showalphabet`, `showall`, `showspecial`, `allowprintview` | Einträge je Seite, Register zum Blättern, Druckansicht |
| `rsstype`, `rssarticles` | RSS-Feed, wo die Instanz ihn anbietet |
| `assessed`, `scale`, `ratingtime`, `assesstimestart`, `assesstimefinish` | Einträge bewerten |
| `completionentriesgroup` | Abschluss erst nach so vielen Einträgen: `{"Einträge anlegen:": "ja", "completionentries": "5"}`, dazu `completion` auf `2` |

### H5P (`h5pactivity`)

Die App legt die Aktivität mit einer `.h5p`-Datei aus dem Arbeitsordner an und tauscht sie aus, indem du die Datei in `bereiche/packagefile/` ersetzt. Versuche und Berichte liest sie nie. Das Paket bringt interaktiven Inhalt mit; Moodle installiert daraus Bibliotheken, wenn das Konto das darf. Ob Moodle den Inhalt abspielt (fehlender Inhaltstyp), sieht man erst beim Öffnen: Bitte die Lehrkraft, die Aktivität anzusehen.

Ein Austausch lässt Versuche und Bewertungen stehen; angefangene Zwischenstände kann Moodle beim nächsten Öffnen zurücksetzen. Läuft die Aktivität gerade im Unterricht, sag das vorher.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `enabletracking` | `1`: Moodle speichert Versuche. `0`: keine, und die berechneten Bewertungen verschwinden aus der Bewertungsübersicht |
| `grademethod` | welcher Versuch zählt (bester, Durchschnitt, letzter, erster oder keine Berechnung); Moodle rechnet die Bewertungen neu |
| `reviewmode` | `1`: Lernende sehen eigene Versuche nach Abschluss, `0` nie |
| `grade` | Höchstpunktzahl oder Skala |
| `displayopt[export]`, `displayopt[embed]`, `displayopt[copyright]` | Schaltflächen unter dem Inhalt: Herunterladen, Einbetten, Urheberrecht. Sind alle abgewählt, setzt Moodle die Vorgabe |

### Lernpaket (`scorm`)

Die App legt die Aktivität mit einem SCORM-Paket (`.zip`) aus dem Arbeitsordner an. Versuche und Berichte liest sie nie; ob Moodle das Paket abspielt, sieht die Lehrkraft erst beim Öffnen. Meldet Moodle beim Speichern einen Fehler am Paket (etwa fehlende `imsmanifest.xml`), steht er in der Antwort.

Das Paket bringt Code mit, der in der Moodle-Sitzung der Betrachter läuft. Anlegen und Austauschen gehen nur mit `code_ausnahme` (Begründung) und zeigen die Codewarnung. Fordere sie nur an, wenn die Lehrkraft genau dieses Paket aus vertrauenswürdiger Quelle will, und nenne das im Plan. Nur hochgeladene Pakete: keine externe Adresse, kein AICC, kein Nachladen; Pakete von außen speichert die App gar nicht.

**Austauschen** (Datei in `bereiche/packagefile/` ersetzen) geht nur an einer Aktivität, die du seit der Anmeldung mit `sichtbar: false` angelegt und nicht sichtbar geschaltet hast: Moodle löscht beim Austausch die Versuchsdaten aller Teile, die im neuen Paket fehlen. Frag vorher, ob sie zwischendurch in Moodle selbst sichtbar war; das sieht die App nicht. Sonst lege eine neue Aktivität an (die alte verbergen) oder die Lehrkraft tauscht in Moodle.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `popup`, `width`, `height`, `winoptgrp` | im aktuellen oder neuen Fenster; Größe und Fensterschaltflächen |
| `skipview`, `displaycoursestructure`, `hidetoc`, `nav`, `navpositionleft`, `navpositiontop`, `displayattemptstatus` | Übersichtsseite, Inhaltsverzeichnis, Navigation, Anzeige der Versuche |
| `auto`, `autocommit` | selbst weiterschalten; Stand laufend speichern |
| `hidebrowse` | `1`: kein Vorschaumodus ohne Wertung |
| `timeopen`, `timeclose` | Zeitraum der Bearbeitung |
| `grademethod` | Lernobjekte, höchste, durchschnittliche oder Summe der Bewertung; Moodle rechnet neu |
| `maxgrade`, `whatgrade` | Höchstpunktzahl; welcher Versuch zählt; Moodle rechnet neu |
| `maxattempt` | Zahl der Versuche (`0` unbegrenzt). Moodle rechnet neu: Beim Senken zählen vorhandene Versuche über der Höchstzahl nicht mehr |
| `forcenewattempt` | ob beim Öffnen von selbst ein neuer Versuch beginnt |
| `lastattemptlock` | nach dem letzten Versuch gesperrt |
| `forcecompleted` | Stand mit Punktzahl gilt als abgeschlossen (SCORM 1.2) |
| `masteryoverride` | die Bestehensgrenze des Pakets überschreibt den Status |
| `completionstatusrequired[2]`, `completionstatusrequired[4]`, `completionscoregroup`, `completionstatusallscos` | Abschluss bei „bestanden“ (`[2]`), „abgeschlossen“ (`[4]`), Mindestpunktzahl, für alle Lernobjekte; dazu `completion` auf `2` |

### Lektion (`lesson`)

Die App legt die Lektion an und ändert ihre Einstellungen; die Seiten stehen nicht im Formular: `lektion_lesen` und `lektion_aendern`. Ohne Seiten ist die Lektion leer. Versuche, Antworten der Lernenden und Berichte liest die App nie.

**Seiten.** Typen: `inhaltsseite` (Text mit Schaltflächen), `multiple_choice`, `wahr_falsch`, `kurzantwort`, `numerisch`, `zuordnung`, `freitext`, dazu `zweigende`, `cluster`, `clusterende`. `antworten` mit `sprung` (`nächste`, `diese`, `vorherige`, `ende`, `zufallszweig` …, eine Seiten-id oder `@verweis` auf eine neue Seite desselben Aufrufs); ohne `sprung` führen die Schaltfläche einer Inhaltsseite und die erste Antwort zur nächsten Seite, weitere Antworten bleiben auf der Seite. `punkte` nur mit `custom` = 1, sonst gilt als richtig, was zu einer späteren Seite führt. Schalter der Seiten sind `true`/`false`: `mehrere_antworten`, `regulaere_ausdruecke` (Kurzantwort; ohne ihn zählt Groß/Klein nicht, `*` ist Platzhalter), `waagerecht`, `im_menue`. Neue Seiten in einem Aufruf anlegen, die Sprünge gleich mitgeben. Im Plan stehen jede Seite mit Typ, Text, Antworten und Sprung. `zweigende` schließt einen Zweig ab und springt normalerweise zur Inhaltsseite zurück, an der er begann; `cluster` … `clusterende` fassen Fragen zusammen, aus denen Moodle per Sprung `cluster` eine zufällig zieht.

Beispiel einer Verzweigung: `[{"art": "seite_neu", "typ": "inhaltsseite", "titel": "Start", "text": "…", "antworten": [{"text": "Zur Frage", "sprung": "@frage"}]}, {"art": "seite_neu", "typ": "multiple_choice", "verweis": "frage", "titel": "Frage 1", "text": "…", "antworten": [{"text": "richtig", "sprung": "ende"}, {"text": "falsch", "rueckmeldung": "…", "sprung": "@hilfe"}]}, {"art": "seite_neu", "typ": "inhaltsseite", "verweis": "hilfe", "titel": "Hilfe", "text": "…", "antworten": [{"text": "Noch einmal", "sprung": "@frage"}]}]`

**Grenzen:** Seiten löschen (außer `zweigende`, `cluster`, `clusterende`), Antworten entfernen und Seiten mit `andere_antworten` ändern geht nur an einer Lektion, die du in dieser Sitzung mit `sichtbar: false` angelegt hast und die nie sichtbar war (Moodle zeigt nicht, ob jemand geantwortet hat; auch eine, die nur dem verborgenen Abschnitt folgt, war über ihre Adresse erreichbar): **baue die Seiten fertig, bevor du sie sichtbar machst.** Bilder und Dateien auf Seiten lädt die App nicht hoch, Import und Duplizieren gibt es nicht.
 Frag zuerst, ob ein Test oder ein Buch den Zweck erfüllt (`einsatz.md`, „Lektion“). Die Schalter der Einstellungen stehen als `1` (Ja) und `0` (Nein).

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `practice` | `1`: Übungslektion ohne Note; sie fehlt in der Bewertungsübersicht, die Versuche bleiben |
| `grade` | Höchstpunktzahl oder Skala; Moodle rechnet die Bewertungen neu |
| `custom`, `minquestions` | eigene Punkte je Antwort; Mindestzahl Fragen, nach der bewertet wird: wirkt auf die Punkte neuer Versuche |
| `retake`, `usemaxgrade` | ob wiederholt werden darf und ob der Mittelwert (`0`) oder der beste Versuch (`1`) zählt; Moodle rechnet neu |
| `maxattempts`, `review` | Versuche je Frage; `review`: nach falscher Antwort noch einmal |
| `modattempts` | Lernende dürfen die Lektion nach dem Ende noch einmal durchgehen; neue Antworten zählen nicht |
| `nextpagedefault`, `maxpages` | welche Seite nach einer richtigen Antwort kommt und wie viele Karteikarten gezeigt werden |
| `timelimit`, `available`, `deadline` | Zeitbegrenzung (`{"timelimit": {"Zeit": "20", "Aktivieren": "ja"}}`) und Zeitraum; wirkt auch auf begonnene Versuche. `deadline` darf nicht vor `available` liegen |
| `usepassword`, `password` | Kennwortschutz; ein Wegwerfkennwort, das du lesen und setzen darfst. Beides zusammen setzen. Ein leeres Kennwort speichert Moodle nicht; zum Abschalten `usepassword` auf `0` |
| `dependency`, `timespent`, `completed`, `gradebetterthan` | Voraussetzung: eine andere Lektion. Moodle bietet sie nur an, wo schon eine eingetragen ist; für Neues `voraussetzungen_setzen` |
| `displayleft`, `displayleftif` | Menü mit den Inhaltsseiten, ab welcher Bewertung: Lernende können damit springen |
| `ongoing`, `feedback` | laufender Punktestand; Standardrückmeldung, wo eine Antwort keine eigene hat |
| `allowofflineattempts` | Bearbeiten in der Moodle-App ohne Netz; nur wo Moodle das anbietet |
| `progressbar`, `slideshow`, `maxanswers`, `activitylink` | Fortschrittsbalken, Diaschau, Zahl der Antwortfelder beim Bearbeiten einer Seite, Link zur nächsten Aktivität am Ende |

### Workshop (`workshop`)

In deutschem Moodle heißt er meist „Gegenseitige Beurteilung“. Die App legt den Workshop an und ändert Einstellungen, Zeiträume und die Anweisungen: `instructauthorseditor.html` (Einreichung), `instructreviewerseditor.html` (Beurteilung), `conclusioneditor.html` (Abschluss). **Zwei Dinge bleiben in Moodle**, sag sie im Plan: die **Phase wechseln** (Seite des Workshops, je Phase „In … wechseln“) und den **Beurteilungsbogen einrichten** (dieselbe Seite, „Beurteilungsbogen bearbeiten“). Ohne ihn lässt sich nicht beurteilen. Einreichungen, Beurteilungen und die Seite des Workshops liest die App nie. Frag zuerst, ob eine Aufgabe oder ein Board reicht (`einsatz.md`, „Workshop“).

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `strategy` | Beurteilungsmethode; nach einem Wechsel ist der Beurteilungsbogen neu einzurichten, abgegebene Beurteilungen passen nicht dazu. Moodle löscht nichts |
| `submissiongradegroup`, `gradinggradegroup` | Höchstpunktzahl (`{"grade": "80"}` bzw. `{"gradinggrade": "20"}`) und Kategorie; Kursnoten ändern sich, bei der Kategorie sofort, die Workshop-Noten überträgt Moodle erst beim Schließen |
| `submissiongradepass`, `gradinggradepass`, `gradedecimals` | Bestehensgrenzen und Nachkommastellen |
| `submissiontypes` | `{"Online-Texteingabe verfügbar": "ja", "Online-Texteingabe Erforderlich": "nein"}`, ebenso `Dateianhang …`; Beschriftungen aus `einstellungen.json`; mindestens eine Art. **Warnung:** Schaltest du den Online-Text ab und Lernende speichern danach erneut, geht ihr Text verloren; frag, ob es schon Einreichungen gibt |
| `nattachments`, `maxbytes`, `submissionfiletypes` | Anhänge der Einreichung. **Warnung:** Werden es weniger oder kleinere und Lernende speichern danach erneut, gehen überzählige Dateien verloren, auch Bilder im Text; frag, ob es schon Einreichungen gibt |
| `latesubmissions` | Abgabe auch nach dem Ende |
| `useselfassessment` | die eigene Einreichung beurteilen |
| `overallfeedbackmode`, `overallfeedbackfiles`, `overallfeedbackmaxbytes`, `overallfeedbackfiletypes` | Gesamtrückmeldung aus (`0`), freiwillig (`1`), Pflicht (`2`), Anhänge dazu. **Warnung:** Bei weniger (außer `0`) oder kleineren Anhängen gehen überzählige verloren, wenn Lernende ihre Rückmeldung danach erneut speichern |
| `useexamples`, `examplesmode` | Beispiele vorab beurteilen lassen; die Beispiele selbst legt die Lehrkraft in Moodle an |
| `submissionstart`, `submissionend`, `assessmentstart`, `assessmentend` | Zeiträume; Ende nach Beginn, Beurteilung nicht vor dem Abgabeende |
| `phaseswitchassessment` | nach dem Abgabeende automatisch in die Beurteilungsphase; liegt es schon zurück, schaltet Moodle beim nächsten Durchlauf |

### Datenbank (`data`)

Die App legt die Datenbank an und ändert ihre Einstellungen; Felder und Vorlagen stehen nicht im Formular: `datenbank_lesen` und `datenbank_aendern`. Ohne Felder kann niemand etwas eintragen, und erst mit dem ersten Feld gibt es Vorlagen. Einträge liest die App nie, auch nicht über eine Ansicht oder Vorschau. Schalter stehen als `1` (Ja) und `0` (Nein).

**Felder.** Typen: `text`, `textarea` (mehrzeilig; `param2` Spalten, `param3` Zeilen), `number`, `date`, `menu` (Auswahlliste), `radiobutton`, `checkbox`, `multimenu` (diese vier mit `optionen`), `url`, `picture`, `file`, `latlong`; angeboten wird, was die Instanz hat (`datenbank_lesen` nennt es). `parameter` heißen wie in Moodles Formular `param1` …, ihre Werte zeigt `datenbank_lesen`. Der Typ eines Feldes lässt sich nicht ändern.

**Vorlagen.** `vorlage` ist `liste` (mit `liste_kopf`, `liste_fuss`), `einzel`, `suche`, `eingabe`, `rss` (mit `rss_titel`). Platzhalter: `[[Feldname]]`, `[[Feldname#name]]`, `##user##`, `##timeadded##`, `##edit##`, `##delete##` und die übrigen, die Moodles Vorlagenseite anbietet. Ohne eigene Vorlage erzeugt Moodle eine Standardvorlage mit allen Feldern, **meist reicht sie**: schreibe nur, wenn die Anordnung etwas erklärt. In der Eingabevorlage steht jedes Feld höchstens einmal, und was dort fehlt, kann niemand ausfüllen. HTML wie in anderen Texten: kein Code, keine `style`-Attribute, Bootstrap-Klassen; Bilder und Dateien lädt die App nicht hoch. Die CSS-Vorlage liest die App nur, die JavaScript-Vorlage gar nicht; Vorlagensätze nutzt die Lehrkraft in Moodle. Legt Moodle zu einer eigenen Vorlage ein neues Feld an, hängt es dessen Platzhalter hinten an die Einzel-, Eingabe- und RSS-Vorlage.

Beispiel, Felder und Eingabevorlage in einem Aufruf (Feld-Aktionen zuerst):

```json
[
  {"art": "feld_neu", "typ": "text", "name": "Werkzeug", "beschreibung": "Bezeichnung", "pflicht": true},
  {"art": "feld_neu", "typ": "menu", "name": "Zustand", "optionen": ["einsatzbereit", "prüfen", "defekt"]},
  {"art": "feld_neu", "typ": "textarea", "name": "Hinweis", "parameter": {"param3": "6"}},
  {"art": "vorlage_speichern", "vorlage": "eingabe", "text": "<h3>Werkzeug eintragen</h3>\n<p>[[Werkzeug#name]]</p>[[Werkzeug]]\n<p>[[Zustand#name]]</p>[[Zustand]]\n<p>Was ist beim Benutzen zu beachten?</p>[[Hinweis]]"},
  {"art": "sortierung", "feld": "Werkzeug"}
]
```

**Grenzen:** Ein Feld löschen und Optionen entfernen oder umbenennen geht nur an einer Datenbank, die du in dieser Sitzung mit `sichtbar: false` angelegt hast und die nie sichtbar war (auch in einem verborgenen Abschnitt); Moodle zeigt nicht, ob es Einträge gibt. Sonst macht das die Lehrkraft in Moodle unter „Felder“. Umbenennen ersetzt die Platzhalter in Liste, Einzel, Suche, Eingabe und RSS, nicht in Listenkopf und -fuß. Zurücksetzen ersetzt die eigene Vorlage durch Moodles Standard; sag im Plan, was dabei verloren geht.

**Einstellungen.** Sie ändern oder löschen keine Einträge.

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `approval` | `1`: ein Eintrag wird erst nach Freigabe für andere sichtbar. Warnung beim Einschalten an einer laufenden Datenbank: auch alle bisher von Lernenden angelegten Einträge verschwinden für andere, bis die Lehrkraft sie freigibt. `0`: alle sind sichtbar, auch nie freigegebene |
| `manageapproved` | nur mit `approval`: ob Lernende eigene freigegebene Einträge noch bearbeiten und löschen dürfen (`1`, Vorgabe) |
| `comments` | Kommentare zu Einträgen; ausgeschaltet bleiben vorhandene gespeichert, aber unsichtbar. Sind Kommentare auf der Website aus, ist die Einstellung gesperrt |
| `requiredentriestoview` | so viele eigene Einträge braucht man, um die der anderen zu sehen |
| `maxentries` | Höchstzahl je Person, `0` keine Grenze; vorhandene bleiben |
| `requiredentries` | alte Einstellung, nur sichtbar, wo schon ein Wert steht: zeigt einen Hinweis. Für den Abschluss gilt `completionentriesgroup`. Auf `0` gesetzt verschwindet die Zeile, die App kann das dann nicht zurücklesen |
| `timeavailablefrom`, `timeavailableto` | wann Lernende die Datenbank benutzen können; außerhalb sehen sie auch vorhandene Einträge nicht. Das Ende darf nicht vor dem Beginn liegen |
| `timeviewfrom`, `timeviewto` | Zeitraum „nur lesen“: ansehen ja, anlegen, ändern, löschen nein. Ebenso: Ende nicht vor Beginn |
| `assessed`, `scale`, `ratingtime`, `assesstimestart`, `assesstimefinish` | Bewertung der Einträge (Aggregationstyp und Skala oder Punkte, optional nur in einem Zeitraum). Ohne Bewertung fehlt sie in der Bewertungsübersicht, vergebene Bewertungen bleiben gespeichert; Moodle rechnet sie beim Speichern nicht neu |
| `completionentriesgroup` | Abschluss erst nach so vielen Einträgen: `{"Einträge hinzufügen": "ja", "completionentries": "5"}`, dazu `completion` auf `2` |
| `rssarticles` | Zahl der Einträge im RSS-Feed; nur wo die Website RSS anbietet |

Eine Einstellung zur Benachrichtigung gibt es im Formular nicht.

### Test (`quiz`)

Die Einstellungen eines Tests — Zeitfenster, Versuche, Bewertungsmethode,
Frageverhalten — stehen im Skill `moodle-fragen`, `references/tests.md`.

### Überall

| Schlüssel | Wofür, wann, was geschieht |
|---|---|
| `visible` | nur über `sichtbarkeit_setzen`: Lernende sehen die Aktivität oder nicht |
| `groupmode`, `groupingid` | ändern, wer wessen Beiträge sieht; `groupingid` braucht eine vorhandene Gruppierung |
| `availabilityconditionsjson` | wer die Aktivität öffnen kann; nur über `voraussetzungen_setzen` |
| `completion…`, `conditionsgroup`, `completionexpected` | Abschlussverfolgung: Moodle rechnet die Stände neu; sind sie eingefroren, gibt es schon welche. `completionexpected` steht im Kalender der Lernenden |
| `gradecat`, `gradepass` | Bewertungskategorie und Bestehensgrenze: ändern Kursnoten und wer als bestanden gilt |
| `enableaitools` | KI-Funktionen in der Aktivität |
| `competencies`, `competency_rule` | welche Kompetenzen die Aktivität nachweist und was ihr Abschluss dort bewirkt; nur wo Moodle Kompetenzen eingeschaltet hat |
| `coursecontentnotification` | Moodle benachrichtigt alle Teilnehmenden über die Änderung; nur auf Wunsch |
| `name`, `cmidnumber`, `lang`, `tags`, `showdescription`, `downloadcontent` | die Beschriftungen genügen |

Voraussetzungen setzt du nur, wenn der
Nutzer sie ausdrücklich vorgibt, und sagst, was du gesetzt hast. Dafür gibt es
eigene Werkzeuge (nächster Abschnitt), kein rohes JSON.

### Voraussetzungen („Zugriff einschränken")

1. `voraussetzungen_lesen` (Aktivität: `cmid`, Abschnitt: `abschnitt_id`): zeigt die Bedingungen in Worten, jede mit
   ihrer **Stelle** (`1`, `2.1`), und was das Formular dieser Instanz anbietet:
   die Arten, die Nummern und Namen von Gruppen, Gruppierungen, Bewertungen und
   Aktivitäten mit Abschluss, die Profilfelder. Gruppennamen können Namen von
   Lernenden enthalten; nicht weitergeben. Steht „Name zurückgehalten“ statt
   eines Namens, nimm die Nummer (auch für `groupingid`) und rate den Namen
   nicht; braucht die Lehrkraft ihn, sieht sie ihn in Moodle.
2. `voraussetzungen_setzen` mit `operationen`, der Reihe nach: `hinzufuegen`,
   `aendern` (die ganze neue Bedingung), `entfernen`, `verknuepfung` (und, oder,
   nicht_und, nicht_oder) und `anzeige` (grau = ausgegraut mit Hinweis,
   verborgen = ganz unsichtbar). Namen aus dem Angebot genügen; ist einer nicht
   eindeutig, nimm die Nummer. Was du nicht nennst, bleibt, auch Bedingungen
   aus Plugins. Eine Bedingung „irgendeine Gruppe" ist `gruppe` ohne Angabe.
3. Die Anzeige gilt bei UND und NICHT ODER je Bedingung (nur oberste Ebene), bei
   ODER und NICHT UND für alle zugleich. Wechselst du die Verknüpfung und die
   bisherigen Anzeigen sind verschieden, verlangt die App eine Angabe.
4. Ein Datum braucht eine Zeitzone (`2026-12-24T08:00:00+01:00`) oder eine
   Unix-Zeit; die App rät sie nicht. Bei Bewertungen sind Mindest- und
   Höchstwert Prozentwerte (0 bis 100), keine Punkte.
5. Bestätige `verified`, statt die Änderung zu behaupten; die Antwort zeigt den
   zurückgelesenen Baum.

## HTML

Wie der Inhalt geschrieben wird — keine `style`-Attribute, Überschriften ab `<h3>`, Tabellen, Kästen, Bilder, Links, Platz zum Ausfüllen —, steht für alle Skills gleich in **`references/html.md`**.

## Bestehende Inhalte ändern

Der häufigste Fall im Alltag — und der mit dem größten Schadenspotenzial, weil
hier vorhandene Arbeit auf dem Spiel steht. Bewährtes Muster: lesen, prüfen,
**ergänzen statt ersetzen**.

- Bearbeite die gelesene `<feld>.html` gezielt an der Stelle, um die es geht.
  Schreib sie nicht aus dem Gedächtnis neu — dabei gehen Verweise, Bilder und
  Formatierungen verloren, die niemand vermisst, bis sie fehlen.
- Wirkt ein Feld unerwartet leer, halt an und klär, warum.
- Die Freigabe zeigt der Lehrkraft einen Zeilenvergleich. Ein Vergleich, in dem
  viel mehr rot ist als geplant, ist ein Grund, abzulehnen und neu anzusetzen.
- Nach dem Schreiben liest die App zurück (`verified`) und zieht den Ordner auf den neuen Stand. `true` heißt: angekommen, kein eigenes Nachlesen nötig, auch nicht vor der nächsten Änderung. `false` heißt: Nicht alles ist angekommen, und die Antwort nennt, was abweicht.

## Mehrere Aktivitäten hintereinander

Lege Inhalte in der Reihenfolge an, in der sie im Abschnitt stehen sollen —
neue Aktivitäten kommen ans Ende des Abschnitts. Das erspart das nachträgliche
Verschieben, das eine Freigabe je Schritt kostet. Ein Ordner je Aktivität; er
ist nur Zwischenstand und wird mit dem Arbeitsordner geleert.
