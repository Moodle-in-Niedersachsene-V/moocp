# Fragensammlungen, Kategorien, Fragenpools

## Was sich mit Moodle 5 geändert hat

Bis Moodle 4 hatte jeder Kurs **eine** Fragensammlung, verankert im
Kurskontext, erreichbar über `/question/edit.php?courseid=43`. Die Kategorien
darin waren die einzige Gliederung.

Ab Moodle 5 sind Fragensammlungen **Aktivitäten** — Plugin `mod_qbank`. Ein
Kurs kann beliebig viele haben. Die alte Kurssammlung wird beim Upgrade in eine
Aktivität umgewandelt; sie heißt dann typischerweise „<Kursname> geteilte
Fragensammlung" mit dem Hinweis „Diese Fragensammlung wurde automatisch
erstellt, als die Website aktualisiert wurde". Die alte Adresse leitet auf
`/question/banks.php?courseid=…` um.

## Die zwei Sorten Sammlung

`fragensammlungen(kurs)`:

```
2384 „Testkurs geteilte Fragensammlung" (geteilt)
15449 „ZZ Probetest" (eigene Sammlung eines Tests)
```

**Geteilt** — echte `mod_qbank`-Aktivitäten. Ihre Fragen sind in beliebigen
Tests dieses Kurses (und je nach Freigabe darüber hinaus) verwendbar. Das ist
der Ort für alles, was länger leben soll.

**Eigene Sammlung eines Tests** — Tests, die eine private Sammlung mitbringen.
Moodle sagt es selbst: *„Fragen in den Fragensammlungen dieser Aktivitäten
können nicht an anderer Stelle verwendet werden."*

Die praktische Folge: Wer eine Frage in der privaten Sammlung eines Tests
anlegt und sie ein halbes Jahr später im Nachschreibtest braucht, muss sie neu
anlegen. Deshalb **immer in eine geteilte Sammlung**, nie in die eines Tests,
und dem Nutzer sagen, wohin du es gelegt hast.

## Eine neue Fragensammlung anlegen

Eine Sammlung ist eine gewöhnliche Aktivität: `aktivitaet_anlegen(kurs, abschnitt_id, typ: "qbank", name)`. Das Werkzeug gehört zum Skill `moodle`, der Auftrag aber hierher — du rufst es selbst auf, statt den Nutzer weiterzuschicken.

**Fragensammlungen sind die oberste Gliederung der Fragen.** Schlag eine eigene Sammlung je Thema oder Unterrichtseinheit vor, benannt nach ihr; Kategorien gliedern darin weiter, wo es etwas trägt (unten). Die Sammlung, die Moodle beim Upgrade für den ganzen Kurs angelegt hat („… geteilte Fragensammlung"), lässt du, wie sie ist: Neue Fragen kommen dort nur hinein, wenn die Lehrkraft es will oder die Konventionen des Kurses es sagen. Eine Sammlung je Thema kostet auf der Kursseite nichts — Sammlungen stehen dort nicht, nur in der Liste der Fragensammlungen —, sie findet sich unter ihrem Namen wieder, und ihre Kategorien bleiben überschaubar. Das ist eine Anregung: Will die Lehrkraft eine Sammlung je Fachgebiet oder Jahrgang, ist das ebenso gut.

**Erst nachsehen, dann anlegen.** `fragensammlungen(kurs)` zeigt, was es gibt. Gibt es schon eine Sammlung für das Thema, kommen die Fragen dorthin, statt eine zweite daneben zu legen.

**Der Name gehört in den Plan, der Abschnitt nicht:** Moodle legt jede Fragensammlung im allgemeinen Abschnitt ab, einerlei welche `abschnitt_id` du mitgibst (das Werkzeug verlangt sie trotzdem, weil jede andere Aktivität sie braucht). Der Name sagt, worum es geht — der Titel der Unterrichtseinheit oder das Thema („VLAN-Segmentierung") —, damit man die Sammlung in der Liste wiederfindet, auch wenn die Unterrichtseinheit längst überarbeitet ist.

**Was mit einer Sammlung nicht geht:** Sie steht nicht in der Kursstruktur, also zeigt `kurs_uebersicht` sie nicht, und verbergen, verschieben und duplizieren gibt es für sie nicht. `loeschen(kurs, cmid, name)` geht — mit Freigabe, mit Namensprüfung und mit allen Kategorien und Fragen darin.

**Nicht verwechseln mit der Kategorie.** Sagt der Nutzer „Fragensammlung", „Fragenpool" oder „Fragenkatalog", meint er diese Aktivität. Eine Kategorie anzulegen und das als erledigt zu melden, ist kein Ersatz: Er sucht die Sammlung später in der Liste seiner Fragensammlungen und findet sie nicht. Hältst du die Kategorie für den besseren Weg, schlag sie vor und begründe es — entscheiden tut er.

## Kategorien: die Gliederung innerhalb einer Sammlung

Kategorien sind der Ort für die thematische Ordnung. Sie sind **beliebig
schachtelbar**. `fragen_lesen(sammlung)` nennt sie mit id, Name und Anzahl —
die Anzahl ist nützlich, um nach einem Import nachzuzählen (die App tut das
ohnehin).

```
kategorie_anlegen(sammlung, name: "Kapitel 3 – Schutzmaßnahmen",
                  eltern: <Kategorie-id oder Name, optional>,
                  beschreibung: "<p>Fragen zu Kapitel 3.</p>" (optional))
```

Ohne `eltern` kommt sie auf die oberste Ebene der Sammlung. Die Antwort nennt
die neue id — die brauchst du für den Import und für Zufallsfragen.

**Umbenennen und verschieben** (`kategorie_aendern`): Erst der Plan im Chat — welche Kategorie (`fragen_lesen`: id und Name), neuer Name, neuer Elternteil und, bei einem Wechsel der Sammlung, welche; die Lehrkraft sagt Ja. Nichts wird gelöscht, Unterkategorien und Fragen ziehen mit.

```
kategorie_aendern(kurs, sammlung, kategorie: <id>, name: "<jetziger Name>",
                  neuer_name: "…" (optional),
                  ziel_sammlung: <cmid> (optional), ziel_eltern: <id oder Name> (optional))
```

Mit `ziel_sammlung` ohne `ziel_eltern` kommt die Kategorie auf die oberste Ebene dieser Sammlung. Das Werkzeug bricht ab, bevor etwas geschieht, bei der obersten Kategorie, einem Ziel in der eigenen Teilstruktur, dem einzigen Kind der obersten Ebene (das geht nur umzubenennen), einem gleichen Namen unter dem Ziel und einer Sachnummer, die im Ziel schon vergeben ist; sag der Lehrkraft den Grund und schlag eine Lösung vor. Hängt ein Test mit Zufallsfragen an einer der Kategorien, sieh vorher mit `test_lesen` nach und sag es: Ob der Zufallsplatz beim Verschieben mitzieht, prüft die App nicht (die Antwort sagt „nicht geprüft“). `verified: true` genügt; lies nicht selbst nach.

**Wann eine Kategorie etwas trägt:** wenn Zufallsfragen aus ihr ziehen sollen — dann je Teilthema eine, damit ein Test „zwei Fragen zu Tagging, zwei zu Trunks" ziehen kann —, und wenn Übungsfragen und Fragen zur Leistungsfeststellung getrennt bleiben sollen, damit niemand die Klassenarbeit aus der Übung kennt. Für eine Handvoll Fragen ohne Zufall braucht es keine; eine Kategorie je Frage oder je Fragetyp gliedert nichts.

## Fragen thematisch sortieren

Der saubere Weg ist, **Fragen gleich in der richtigen Kategorie anzulegen**.
Beim Import gibst du die Zielkategorie mit; es entsteht kein Zwischenzustand,
der später aufgeräumt werden müsste.

Für eine Neuordnung von Grund auf: Kategorien anlegen, dann die Fragen je
Kategorie als eigenes XML importieren. Das hat den Vorteil, dass du die
Struktur vorher mit dem Nutzer abstimmen kannst.

### Nachträgliches Verschieben: `fragen_verschieben`

```
fragen_verschieben(kurs, sammlung, fragen: [{id, name}, …],
                   ziel_sammlung, ziel_kategorie)
```

Das Werkzeug verschiebt Fragen mit allen Versionen in eine andere Kategorie
desselben Kurses, auch in eine andere Sammlung (`fragensammlungen`). Tests
behalten die Fragen: Ihre Plätze zeigen auf die Frage, nicht auf die Kategorie.
Das Werkzeug prüft vorher Namen, ob die Fragen in der Quellsammlung stehen und
ob die Sachnummer im Ziel frei ist (sonst bricht es ab, ohne etwas zu
schreiben), fragt in der App und liest danach je Frage zurück. Zufallsplätze von
Tests hängen an der Kategorie: Wer aus einer Kategorie verschiebt, aus der ein
Zufallsplatz zieht, verkleinert dessen Auswahl.

Eine Kategorie selbst umbenennen oder verschieben geht mit `kategorie_aendern`
(Abschnitt „Umbenennen und verschieben“ oben).

**Leere Kategorie löschen** (`kategorie_loeschen(kurs, sammlung, kategorie: <id>, name: "<jetziger Name>")`): Erst der Plan im Chat — welche Kategorie, und dass sie leer ist (`fragen_lesen`: Fragenzahl 0, keine Unterkategorien); die Lehrkraft sagt Ja, die App fragt zusätzlich. Das Werkzeug bricht bei der obersten Kategorie, bei Unterkategorien und bei Fragen ab; Fragen erst mit `fragen_verschieben` wegbringen oder mit `fragen_loeschen` löschen. Verborgene Fragen und Entwürfe zählen auch: Die App sichert die Sammlung vor dem Löschen ohne Nutzerdaten und bricht ab, wenn darin eine Frage steht (sie nennt Zahl und Namen) oder wenn sich das nicht sicher feststellen lässt. Die Kopie dieser Prüfsicherung bleibt im Sicherungsbereich in Moodle; die Antwort nennt den Namen für `sicherung_loeschen`.

**Kein Ausweg ist Export-und-Neuimport für bestehende Fragen**, die schon in
Tests stecken: Dabei entstehen neue Fragen mit neuen ids. Tests, die auf die
alten verweisen, zeigen weiter die alten — und am Ende hat man alles doppelt.

## Fragen-Versionen

Ab Moodle 4 sind Fragen **versioniert**. Beim Bearbeiten entsteht eine neue
Version; die alte bleibt erhalten. Ein Testplatz verweist entweder auf „Immer
die neueste" (die Vorgabe) oder auf eine feste Version.

Das ist der Grund, warum das Ändern einer benutzten Frage weniger gefährlich
ist als früher: Bereits abgelegte Versuche behalten die Version, mit der sie
gerechnet wurden. Trotzdem gilt: Ist ein Test schon gelaufen, vorher fragen.

Der Verlauf einer Frage zeigt auch, **wer** eine Version angelegt hat — die
App liest ihn deshalb nicht.

## Status „Bereit" und „Entwurf"

Jede Frage hat einen Status. Entwürfe erscheinen nicht in Zufallsauswahlen.
Für halbfertige Fragen ist das der richtige Platz — besser, als sie fertig
aussehen zu lassen. Den Status setzt die Lehrkraft in Moodle.
