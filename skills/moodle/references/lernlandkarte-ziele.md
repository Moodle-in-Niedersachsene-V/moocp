# Lernlandkarte: Ziele ändern und verteilen

Einstieg und Grenzen: `references/lernlandkarte.md`.

## Ein Ziel ändern

Eine Zielzuordnung ist eine fachliche Entscheidung der Lehrkraft. Lies den
Kurs und die Karte frisch; ordne ein Ziel nur anhand seiner eindeutigen cmid
zu. Namen helfen beim Erklären, aber nie beim Auswählen. Nenne in deinem Plan
für jeden betroffenen Ort seine Kennung, das bisherige Ziel und das
vorgeschlagene Ziel. Warte auf ein Ja.

Nach dem Ja rufe `lernlandkarte_verknuepfungen_setzen` mit Karten-cmid,
Kartenname und den einzeln entschiedenen Ortszuordnungen auf. `aktuell` ist
die bisherige Ziel-cmid, `ziel` die neue Ziel-cmid; jeweils bedeutet `0`
„keine Verknüpfung". Die App prüft den Kartenname, den aktuellen Stand, die
Ortskennung und eine vorhandene Aktivität im selben Kurs. Die Freigabe nennt
jede Änderung; sie kommt wie bei jedem Ändern je nach Stufe, die `status`
nennt. Nach dem Speichern meldet das Werkzeug, ob der Stand zurückgelesen und
verifiziert wurde; berichte diesen Wert wörtlich.

## Vorhandene Ziele fachlich auswählen

Suche nach vorhandenen Aktivitäten, wenn ein Ortsziel nicht mitkopiert wurde,
fehlt oder mehrere Zuordnungen plausibel sind. Lies die Zielkursübersicht und
mit `lernlandkarte_zielkontext` den betroffenen Ort samt Quellziel und
Kandidaten. Bei einer kopierten Karte gib die ursprüngliche Quellkarte an,
wenn sie auf derselben Instanz lesbar ist. Die App bindet den Kontext an
Profil, Instanz, Kartenkurs und die tatsächlich gelesenen Aktivitätsnummern.
Die Suche ist abgeschlossen, wenn für jeden vorgeschlagenen Kandidaten
seine eindeutige Identität und der relevante Inhalt aus den Arbeitsdateien
vorliegen. Ein unlesbarer Kandidat bleibt eine Prüflücke.

Vergleiche Lerngegenstand, Arbeitsauftrag, Voraussetzungen und Funktion im
Lernweg. Lege der Lehrkraft pro Vorschlag die Quellbelege, die passenden
Zielinhalte und verbleibende Unterschiede vor. Titelgleichheit trägt keine
Zuordnung. Bei mehreren plausiblen Kandidaten erkläre die Unterschiede und
empfiehl mit Grund einen davon. Ohne passenden Kandidaten berichte das offene
Ziel; einen zusätzlichen Kopierauftrag schlägst du getrennt mit Umfang und
Grund vor und wartest auf die Entscheidung.

Nach der Entscheidung übergib den gelesenen Kontext mit deiner Begründung an
`lernlandkarte_verknuepfungen_setzen`. Die App prüft Quelle, Karte und
gewählten Kandidaten vor dem Schreiben erneut; eine Freigabe zeigt den
konkreten Vorschlag. Ein veränderter Stand verlangt einen neuen Vorschlag und
eine neue Entscheidung. Eine Ablehnung bleibt offen.
Berichte getrennt, was du vorgeschlagen hast, was bestätigt wurde und welche
Ortszuordnung tatsächlich geschrieben und zurückgelesen wurde. Der Aufruf
verifiziert nur die beauftragten Orte; andere offene Ziele und Prüflücken des
Übertragungsberichts bleiben bestehen. Nach App-Neustart oder abgelaufenem
Kontext lies neu.

Bei geänderten, doppelten oder fehlenden Ortskennungen, einem inzwischen
veränderten Ziel oder einem unklaren Ziel stoppst du und liest neu. Wähle
niemals durch Titelvergleich und kopiere oder erzeuge kein Ziel automatisch.
Ein Ziel außerhalb des Kurses, ein nicht prüfbares Ziel oder ein Ziel, das
mehrdeutig wirkt, bleibt ungeklärt, bis die Lehrkraft es festlegt.

Das Werkzeug ändert nur die genannten Zielzuordnungen. SVG, Wege, Farben, Ortspositionen und alle nicht genannten Kartendaten bleiben bestehen. Es legt keine Lernlandkarte an (das tut `aktivitaet_anlegen`, `references/lernlandkarte.md`) und bearbeitet keine übrigen Kartenbestandteile.

## Ein Thema in mehrere Durchführungskurse verteilen

Plane Quellauswahl, jeden Durchführungskurs und die Karten ausdrücklich mit der
Lehrkraft. Für Ziele auf derselben Instanz nutze `uebertragen` ohne `datei`:
Die App erfasst vor dem Kopieren die ausgewählten Aktivitäten und alle
Verweisziele der Karten. Eine geänderte Quelle oder gleiche Namen derselben
Aktivitätsart in der Auswahl stoppen den Auftrag, bevor ein Ziel kopiert wird.

Je Durchführungskurs läuft zuerst die Wiederherstellung des Themas. Moodle kann die Karte dabei nur zusammen mit den übrigen Aktivitäten anlegen. Die Sichtbarkeit der Kopien gibst du mit `sichtbarkeit` an, wie in `references/sicherung.md` beschrieben: Du fragst die Lehrkraft und nennst die Wahl im Plan. Mit `wie_quelle` erhält die App Sichtbarkeit und Voraussetzungen der Quelle, mit `verborgen` verbirgt sie eindeutig belegte Kopien danach. Sie ordnet die neuen Aktivitäten anhand des Kopiervorgangs zu und verknüpft die Karte erst danach abschließend. Nummern aus
der Quelle, anderen Durchführungskursen oder vorhandene gleichnamige Aktivitäten
sind kein Nachweis. Je Kartenänderung kommt abhängig von der Freigabestufe eine
weitere Freigabe; SVG, Geometrie und nicht beauftragte Kartendaten bleiben erhalten.

Lies das Ergebnis für jeden Durchführungskurs getrennt: „fertig“ bezeichnet den
Kopiervorgang; die Karten stehen zusätzlich auf „verknüpft“, „offen“ oder
„unklar“. Nur „verknüpft“ bestätigt die zurückgelesenen Ortszuordnungen. Andere
Prüflücken des Wiederherstellungsberichts bleiben bestehen. Bei unbelegten Kopien
ist auch ihre Sichtbarkeit ungeklärt: frisch lesen und der Lehrkraft sagen.

Fehlende, kursfremde oder nicht mitkopierte Verweisziele bleiben mit Ortskennung
und Grund ungelöst. Es wird kein zusätzlicher Inhalt kopiert. Lies mögliche
Zielaktivitäten nach „Vorhandene Ziele fachlich auswählen“ und kläre die
betroffene Karte gezielt. Die Neuverknüpfung ändert die Sichtbarkeit der Karte
nicht. Sichtbarkeit und Voraussetzungen der Quelle sind im Wiederherstellungsbericht
nicht gegengeprüft; gib diese Grenze auch bei verifizierten Ortszuordnungen weiter.
Eine spätere Änderung der Sichtbarkeit ist ein eigener Auftrag.

Nach Teilfehler, Zeitlimit oder Neustart den Vorgang mit der ausgegebenen Nummer
prüfen. Den Verteilungsauftrag nicht blind erneut senden: Erfolgreiche und unklare
Ziele sind gegen einen erneuten Import gesperrt; das repariert keine Karte. Eine offene Kartenphase wird im
Übertragungsprotokoll festgehalten, bevor die Verknüpfung beginnt. Repariere die
Karte statt den ganzen Zielkurs erneut zu importieren.

Mit einer vorhandenen `datei` und beim Wechsel auf eine andere Instanz fehlt
diese Quellerfassung; die App verknüpft Karten dann nicht automatisch. Plane dort
das getrennte Sichern, Wiederherstellen und die ausdrücklich entschiedene
Zielzuordnung. Behaupte keine vollständige Kartenprüfung aus dem Importergebnis.
