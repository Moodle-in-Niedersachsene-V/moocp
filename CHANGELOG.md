# Changelog

## 0.13.0
- Linux: Ein Update mit dem Installer scheitert nicht mehr, wenn ein KI-Werkzeug die Verbindung zu moocp noch offen hält.
- Updates: Eine Sonderversion auf GitHub verhindert nicht mehr, dass Testversionen (Nightly) gefunden werden.
- Updates: Rückkehr von Nightly zu Stabil auch mit kleinerer Versionsnummer; nach Fehlern oder Abbruch erneut aus den Einstellungen versuchen.
- Updates: In den Einstellungen zwischen stabilen Versionen und Testversionen (Nightly) wählen; die vollständige Version lässt sich unter „Über moocp“ kopieren.
- Neu: moocp unterstützt Google Antigravity (Desktop-App, IDE und CLI) auf Windows, macOS und Linux.
- Mehrere Benutzerkonten auf einem Rechner: Die Verbindung zu den KI-Werkzeugen, der Browser für Bildschirmfotos sowie unter Linux der Arbeitsordner und die Downloads von Plugins sind nur für das eigene Konto erreichbar.
- KI-Werkzeuge: Claude Code, Codex und LM Studio verbinden sich über die Brücke von moocp, ohne Schlüssel in ihrer Konfiguration.
- Anmeldung: Gespeicherte Anmeldedaten gelten nur für die Moodle-Adresse, an der sie gespeichert wurden.
- Anmeldung und Zugriffe: moocp meldet sich erst an, wenn Moodle die eingegebene Adresse selbst bestätigt, und fragt nur noch Adressen genau dieser Moodle-Instanz an – nicht mehr denselben Rechner unter anderem Port, ohne https, mit Benutzerkennung oder mit verschleierten Pfaden; eine gespeicherte Moodle-Adresse mit Benutzerkennung, „..“ oder kodierten Zeichen im Pfad gilt jetzt als ungültig und muss neu eingegeben werden; ein Moodle in einem Unterordner lehnt die Anmeldung vorerst ab, ohne das Passwort zu senden.
- Einrichtung: Auf dem Mac findet moocp Codex auch, wenn es nur in der ChatGPT-App installiert ist, und nennt es „Codex (ChatGPT-App oder CLI)“.
- Neu: Testversionen (Nightlies) mit den neuesten Änderungen gibt es auf GitHub, für Windows, Linux und den Mac.
- Plugins: Bei einem möglichen Namen oder geschützten Pfad in einer Antwort entscheidet jetzt die Lehrkraft, und ein Plugin kann moocp Pfade nennen, die nicht an die KI gehören.
- Kurskonventionen: Das CLAUDE-Verzeichnis steht beim Schreiben am Anfang seines Abschnitts.
- Sicherungen: Die Datei, die eine Sicherung in Moodle zurücklässt, lässt sich nach Ihrer Freigabe löschen.
- Einstellungen: Beim Wechsel zwischen Versionen gehen unbekannte Einstellungen nicht mehr verloren.
- Entwicklerbau mit Testbetrieb: Das Fenster trägt oben einen roten Balken „DEBUG – TESTBETRIEB“ und einen roten Rahmen, damit er nicht mit der normalen App verwechselt wird.
- Freigaben: Ein Dialog mit einer Bestätigung zum Abhaken läuft unten nicht mehr über, sodass der Text vollständig lesbar ist.
- KI-Werkzeuge einrichten: Der Dialog sagt bei jedem Werkzeug, wo die Verbindung wirkt, etwa in Claude Desktop nur im Reiter „Code“.
- Lesen: Bricht ein Lesen ab oder schlägt fehl, bleibt der zuletzt gelesene Stand erhalten.
- Mehrere Seiten speichern: Wurde ein Ordner während der Freigabe neu gelesen, wird keine Seite des Stapels gespeichert.
- Tests: moocp zeigt, ob die Fragen eines Tests, auch einer Kopie, aus einer geteilten Fragensammlung stammen.
- Fragen: Fragenkategorien lassen sich umbenennen und verschieben, auch in eine andere Fragensammlung des Kurses.
- Fragen: Fragen lassen sich in eine andere Kategorie des Kurses verschieben.
- Fragen löschen: moocp fragt auf jeder Stufe, jede Frage einzeln, und sichert sie vorher als XML.
- Fragensammlungen löschen: moocp fragt auf jeder Stufe und sichert die Fragen vorher als XML.
- Entwicklung: Desktop-Bauten auf GitHub gezielt für Linux, Windows und macOS anfordern und geprüfte Linux-Bauten regulär installieren.
- Fragen: Jede importierte Frage und Version wird aus Moodle zurückgelesen und geprüft; fehlgeschlagene Prüfungen und zur manuellen Prüfung stehen gebliebene Versionen werden ausdrücklich gemeldet.
- Fragen: Bestehende Fragen lassen sich über ihr Moodle-XML als neue Version einspielen, mit Verlauf, Sachnummer und Plätzen in Tests – wo Moodle das Plugin „Import question as new version“ hat.
- Fragen: Jeder Fragetyp, den Ihr Moodle kennt, lässt sich anlegen, wenn er die Prüfung besteht; die KI liest und schreibt dazu Fragetyp-Notizen.
- Speichern: Eine Sperre nach unklarem Ausgang heben Sie jetzt selbst in den Einstellungen auf.
- Gruppenwahl und Bildergalerie: Beschreibungstext und normale Optionen bestehender Aktivitäten bearbeiten; Bild- und Dateiänderungen bleiben ausdrücklich gesperrt.
- Lesen von Aktivitäten: Hängende Bildabrufe enden mit einer Meldung; abgebrochene Formular- und Bildabrufe blockieren keine weiteren Leseaufrufe.
- Speichern: Nach einem Verbindungsabbruch bleibt der Ausgang auch bei Sammeländerungen ausdrücklich unklar; eine Statusabfrage prüft den Speicherstand, bevor weitere Änderungen möglich sind, und Sie können die Sperre in der App aufheben, wenn Sie in Moodle nachgesehen haben. Lehnt Moodle ein Formular ab oder weicht der Stand beim Zurücklesen ab, bleibt das Objekt nicht gesperrt.
- Kursstruktur: Aktivitäten lassen sich einrücken und ausrücken, beim Anlegen und beim Verschieben; die App prüft danach auch eine ausdrücklich gewünschte Einrückung 0.
- Wiederherstellung: Die App vergleicht Texte (auch Links, einschließlich bedeutenden Leerraums) und Anhänge mit der Sicherung und meldet, was ungeprüft bleibt; Einstellungen vergleicht sie weiterhin nicht; fehlende oder abweichende Bilder und Anhänge lassen sich auf Wunsch reparieren, und ersetzt wird eine abweichende Datei nur nach Ihrer ausdrücklichen Bestätigung.
- Lernsituation: Die Selbstprüfung der Entwürfe ist jetzt in moocp eingebaut und braucht kein Python mehr.
- Moodle-Profile: Beim Start meldet moocp alle Profile mit gespeicherten Anmeldedaten an, nicht nur das ausgewählte.
- Lernlandkarten: Die Übersicht einer Karte zeigt je Ort, ob er verknüpft, fehlend, fremd oder nicht prüfbar ist.
- Lernlandkarten und Einstellungen: Gleich benannte Auswahloptionen werden gemeldet statt erraten; Kartenkopien erkennen geänderte Formen und Beschriftungen unverknüpfter Orte.
- Neu: moocp für Linux (Debian 13), als Installer, AppImage und Debian-Paket (systemweit, mit Administratorrechten). Der Installer legt Startmenü-Eintrag und Verknüpfung an und lässt sich wieder entfernen.
- Neu: moocp für den Mac (ab macOS 12, Apple Silicon und Intel), als Disk-Image zum Ziehen auf „Programme“; wie man die App beim ersten Start freigibt, zeigt die README mit Bildern.
- Updates auf dem Mac und unter Linux: moocp meldet neue Versionen mit ihren Neuerungen und öffnet die passende Datei mit „Update herunterladen“ im Browser.

## 0.12.0
- Freigaben: Liegt eine Freigabe nach einem anderen Dialog wieder oben, nimmt sie erst nach der kurzen Wartezeit wieder Klicks an; ihre Knöpfe sind mit der Tastatur nicht mehr zu erreichen. Endet ein Werkzeug mit einem Fehler, erfährt die KI trotzdem, was davor ohne Ihre Freigabe geschrieben wurde.
- Moodle-Profile: Der MCP-Name eines neuen Profils ist höchstens 17 Zeichen lang.
- Neu: Plugins erweitern moocp um zusätzliche Werkzeuge und Skills.
- Lizenz: moocp steht jetzt unter der GNU AGPLv3 oder später statt unter MIT; Plugins dürfen eine eigene Lizenz haben.

## 0.10.2
- Updates: moocp findet neue Versionen auch, wenn das Projekt zum Verein Moodle in Niedersachsen e. V. umzieht; gibt es die hinterlegten Update-Adressen nicht mehr, warnt die App bei der täglichen Suche.
- Wiederherstellung: Eingebettete Bilder lösen keinen Fehlalarm mehr aus, auch wenn im Dateibereich alte, nicht mehr eingebundene Dateien liegen oder Moodle einen Zähler wie „ (1)“ im Namen vergeben hat.

## 0.10.0
- Einrichtung: Claude Code aus aktuellen Versionen von Claude Desktop wird wieder gefunden; die App startet nur ein Claude Code, das von Anthropic signiert ist.
- Datenschutz: Soll die KI an moocp vorbei mit Moodle arbeiten, etwa in einem eigenen Browser oder mit Ihrem Passwort, lehnt sie ab und warnt Sie.
- Neu: Abschnitte und Aktivitäten sichern und in einen oder mehrere Kurse übertragen, Lernlandkarten anlegen und ihre Orte verknüpfen, Gruppierungen lesen und anlegen, bei Collabora und Gruppenwahl Gruppenmodus und Gruppierung ändern, Optionsfelder in Einstellungen setzen. Ob Sie in denselben Kurs wiederherstellen oder einen Kurs ersetzen dürfen, entscheidet Ihre Moodle-Instanz; die App sagt Ihnen, welcher Weg Ihnen offensteht.
- Sicherungen wiederherstellen: Die Freigabe sagt im Titel, ob eingefügt, ersetzt oder ein neuer Kurs angelegt wird. Die KI fragt Sie, ob die wiederhergestellten Inhalte sichtbar bleiben oder verborgen werden, statt es selbst zu entscheiden. Beim Ersetzen eines Kurses sehen Sie vorher jede Aktivität, die gelöscht wird, mit Link, bestätigen ausdrücklich, und Einschreibungen und Gruppen bleiben bestehen – auf jeder Stufe der Bestätigungen.
- Mehrere Moodle-Instanzen: Wer nur eine nutzt, sieht keine Profile; eine weitere verbinden Sie unter dem Zahnrad. Jede Instanz hat einen eigenen Zugangsschlüssel, und ein Profil ohne Rückfragen („keine") ist in der Profilauswahl rot.
- Anmeldung: Ein gespeichertes Passwort, das Moodle ablehnt, wird verworfen, statt bei jedem Start und Profilwechsel einen weiteren Fehlversuch zu erzeugen; hält ein Schutzdienst erst den letzten Anmeldeschritt an, bleiben Ihre Zugangsdaten.
- Sichtbarkeit: „Verfügbar ohne Link“ bleibt erhalten, wo Moodle diesen Zustand anbietet – wer eine solche Aktivität verbirgt und später wieder sichtbar macht, bekommt den Zustand zurück, solange die App läuft; die Freigabe sagt es vorher, und weicht das Ergebnis ab, meldet die App es.
- Sicherungen: Die App prüft jede heruntergeladene Sicherung auf Nutzerdaten und löscht sie, wenn welche darin sind; die Freigabe sagt nur noch, was geprüft ist und was nicht. Eine Datei, die die App nicht selbst gesichert hat, fragt vor dem Wiederherstellen immer nach, und Sicherungen mit Skripten im Text oder in Dateien werden nicht wiederhergestellt.
- Sicherungen als Lehrkraft: Hat Ihr Konto keine Berechtigung für Nutzerdaten, bietet Moodle das Feld „Nutzerdaten" auf den Sicherungsseiten nicht an. Die App sichert dann trotzdem ohne Nutzerdaten, solange keine Nutzerdaten-Option eingeschaltet ist, und prüft die fertige Datei wie bisher; ist eine Option an oder hat das Feld einen anderen Wert, bricht sie ab.
- Übertragung: Steht ein Ziel nach einem Abbruch auf „unklar“, nennt die App die Nummer des Vorgangs, damit sich der Stand mit der Statusabfrage klären lässt.
- Speichern: Hält ein Schutzdienst vor Moodle das Speichern an oder weist es ab, sagt die App es klar und übergibt es an Sie, damit Sie selbst im Browser speichern – beim Ändern, bei mehreren Seiten auf einmal, beim Setzen von Links und beim Anlegen, auch mit neuen Bildern und Dateien. Die App meldet nur dann „verified", wenn Moodle danach den übergebenen Stand zeigt.
- Speichern im Browser: Der Inhalt lässt sich unter Windows in der gewöhnlichen Editoransicht einfügen, mit Kästen, Tabellen, Bildern und Code-Blöcken; auf dem Mac liegt er als Text in der Zwischenablage. Die Schritte gehen der Reihe nach, und zeigt Moodle den neuen Stand noch nicht, lässt sich so oft neu prüfen, wie Sie wollen.
- Anmeldung: Hält ein Schutzdienst vor Moodle die Anmeldung an, gilt das nicht als falsches Passwort; Ihre Zugangsdaten bleiben, und das Protokoll nennt die Ray-ID für den Betreiber.
- Neu angelegte Textfelder: Die Rückleseprobe prüft keinen Namen mehr, den ein Textfeld gar nicht hat.
- Ändern: Wer unverändert neu speichert, bekommt „verified" nicht mehr ohne eine einzige Prüfung; eine Frage ohne neue Version wird als Abweichung gemeldet.

## 0.9.32
- Fragen: Muss eine Frage neu angelegt werden, etwa weil sich ihr Aufbau ändert, tauscht die KI sie in einem Schritt und mit einer Freigabe aus – die neue steht im Test an derselben Stelle mit denselben Punkten, und die alte wird auf Wunsch gelöscht.
- Aufträge mit Quelle: Kann die KI eine genannte Seite nicht lesen, etwa über den Link auf eine einzelne Wikiseite, fragt sie nach, statt ohne die Quelle weiterzuarbeiten.

## 0.9.30
- Boards, Kanban-Boards, Fortschrittslisten und Tests: Die App bestätigt nach dem Ändern selbst, dass alles angekommen ist, und die KI liest nach dem Schreiben nicht mehr eigens nach – das spart Zeit und Kontext.

## 0.9.28
- Speichern: Weist ein Schutzdienst vor Moodle das Speichern gleich ab („Sorry, you have been blocked"), sagt die App es klar und übergibt es an Sie wie bei seiner Prüfung; das Protokoll nennt die Ray-ID für den Betreiber.
- Programmcode in Seiten und Fragen: Weist ein Schutzdienst HTML-Code im Text ab, versucht die KI nicht mehr, betroffene Seiten und Fragen zu ändern, sondern lässt sie stehen und nennt sie Ihnen; neue Fragen mit solchem Code prüft sie vor dem Anlegen vollständig.

## 0.9.26
- Freigaben: Ein Return, eine Leertaste oder ein Klick, der beim Aufgehen des Dialogs noch einem anderen Fenster galt, gibt nichts mehr frei.
- Speichern: Hält ein Schutzdienst vor Moodle das Speichern an, sagt die App es klar und übergibt es an Sie, damit Sie selbst im Browser speichern – beim Ändern, bei mehreren Seiten auf einmal, beim Setzen von Links und beim Anlegen, auch mit neuen Bildern und Dateien; die KI schreibt Programmbeispiele möglichst so, dass es gar nicht dazu kommt.
- Speichern im Browser: Der Inhalt lässt sich in der gewöhnlichen Editoransicht einfügen, ohne Quelltextansicht und mit Kästen, Tabellen, Bildern und Code-Blöcken; die Schritte gehen der Reihe nach, und zeigt Moodle den neuen Stand noch nicht, lässt sich so oft neu prüfen, wie Sie wollen.
- STACK: Varianten lassen sich wieder einsetzen, die Prüfung meldet jeden Testfall statt nur jeden zweiten, und eine Frage mit Zufallswerten ohne Aufgabenhinweis wird gar nicht erst angelegt.
- Programmcode in Seiten und Fragen: Die KI schreibt ihn im Format des Editors mit Syntaxhervorhebung, und Lückenfragen mit Lücken im Code bleiben lösbar.

## 0.9.24
- Freigaben: In Claude Code und Codex verschwindet der Dialog nicht mehr nach einer Minute, und längere Vorgänge wie das Setzen vieler Links laufen zu Ende, statt für die KI scheinbar zu scheitern.
- Lernsituationen: Infoblätter tragen keine Rückverweise auf die Arbeitsblätter mehr, und die Materialübersicht der Handreichung führt Zeichnungen nicht mehr als eigene Zeilen.

## 0.9.22
- Freigaben: Warten weitere Anfragen hinter der offenen, zeigt der Dialog, wie viele, und das Protokoll nennt jede, die sich einreiht.
- Freigaben: Ein abgelaufener Dialog bleibt nicht mehr stehen, wenn schon die nächste Anfrage wartet, und die 30 Minuten zählen ab der Anfrage, auch während sie wartet.

## 0.9.21
- import_from_github.sh hinzugefügt

## 0.9.20
- Dateien: Eine verlinkte HTML-Seite, eine SVG-Zeichnung oder eine Datei in einem Verzeichnis schreibt die KI nur ohne Code; was schon dasteht, nennt sie beim Lesen.
- Interaktive Elemente: Zum Ziehen baut die KI sie so, dass es auch am Handy geht, und Text im Element, der nach Code klingt, bricht das Schreiben nicht mehr ab.
- Abschnitte: Reißt beim Anlegen die Verbindung ab, erfährt die KI auch dann, dass der Abschnitt schon im Kurs steht.
- STACK: Wählt eine neue Frage zufällig einen von mehreren Fällen, kommen alle gleich oft vor.

## 0.9.18
- Neu: interaktive Elemente – kleine Anwendungen zum Ausprobieren und Üben mitten in einer Seite, abgeschottet vom Rest von Moodle; die KI schlägt sie vor, wo sie passen, und Bildschirmfotos zeigen sie samt Fehlern im Skript.
- Seiten: Code direkt im Text schreibt die KI nicht mehr; was schon dasteht, bleibt und wird beim Lesen genannt.
- Abschnitte: Weist Moodle beim Anlegen Name oder Beschreibung ab, erfährt die KI, dass der Abschnitt trotzdem ohne Namen im Kurs steht, und legt keinen zweiten an.

## 0.9.16
- STACK: Rechnungen vorab im CAS ausprobieren geht jetzt auch ohne Administratorrechte; eine Frage ohne Fragetests gilt bei der Prüfung als „ohne Testfälle", nicht mehr als „nicht bestanden".
- STACK: Neue Fragen prüfen auf Wunsch, ob ein Bruch gekürzt oder wie abgezählt angegeben ist, zeigen Geldbeträge mit festen Nachkommastellen (1,50 €) und erkennen ein verrutschtes Komma; Zufallswerte baut die KI so, dass keine trivialen Aufgaben entstehen.
- Blätter übernehmen: Einen fachlichen Fehler im Material nennt die KI im Plan, mit einer Korrektur als Vorschlag.

## 0.9.14
- Neu: Die KI schlägt vor, welche Aktivität und welcher Fragetyp sich wofür anbietet – auch Board, Kanban-Board, Wiki, Fortschrittsliste und Übungstest, am Gerät, auf Papier oder gemischt, etwa ein Schritt im Computerraum oder ein abfotografiertes Blatt als Abgabe.
- Neu: Steckbrief des Kurses – Schulform, Anrede, Arbeitsweise und Ausstattung fragt die KI einmal und hält sie nach Ihrem Ja in den Konventionen des Kurses fest; auch für Lernsituationen.
- Tests: Die KI klärt zuerst, wozu ein Test dient – Übung, Selbstkontrolle, Diagnose oder Leistungsfeststellung – und schlägt die Einstellungen danach vor.
- Konventionen des Kurses: kein Fehlalarm mehr, nur weil darin von Bewertung, Abgabe oder Noten die Rede ist.
- Freigaben: Was die KI gerade verborgen angelegt hat, füllt sie bei „mittel" ohne Rückfrage – etwa die Spalten eines neuen Boards oder die Links zwischen den Blättern einer neuen Lernsituation.
- Fortschrittslisten: Neue Einträge entstehen auf Wunsch gleich als Überschrift oder optional.
- Lernsituationen: Neben den Blättern gehört jetzt jede Aktivität dazu, die die KI anlegt – Board, Kanban-Board, Wiki, Fortschrittsliste, Test mit Fragen, Verzeichnis, Datei, Link –, und die Blätter verlinken sie mit ihrem Namen.
- Fragen: Neue Fragen kommen in eine eigene Fragensammlung je Lernsituation oder Thema, nicht mehr in die Sammlung des ganzen Kurses.

## 0.9.12
- Zeichnungen in STACK-Fragen: Eingaben mit Großbuchstaben im Namen (etwa „ansG") lassen sich an die Zeichnung binden; Regler zeigen die Einheit hinter dem Wert.

## 0.9.10
- STACK: Neu angelegte Fragen mit Auswahlliste lassen sich nachträglich ändern.
- Neu: Zeichnungen in STACK-Fragen (JSXGraph) – aus den Zufallswerten gezeichnet oder zum Ziehen, mit Hinweisen, wann sie sich lohnen; geladen wird nur, was von Ihrem Moodle kommt.
- Bildschirmfotos: zeigen auch Zeichnungen in STACK-Fragen; eingebettete Rahmen laden nichts mehr an der App vorbei.
- STACK: In neuen Fragen mit mehreren Teilen meldet ein unbearbeiteter Teil „nicht bearbeitet – 0 Punkte", ohne Punktabzug.
- Fragen mit Zahlenergebnis: Neue Fragen nennen Einheit und Rundung im Text und werten danach – jede richtig gerundete Antwort zählt. In STACK lassen sich Zahl und Einheit eintippen, wie man sie schreibt („66,7 mA"), und andere Vorsätze werden umgerechnet.

## 0.9.8
- Neu: moocp arbeitet außer mit Claude Code auch mit Codex CLI und LM Studio – eingerichtet im Dialog „KI-Werkzeuge einrichten", jedes Werkzeug lässt sich dort abwählen; das Protokoll zeigt, welches sich verbunden hat. Mit LM Studio startet moocp bei Bedarf von selbst.
- Neu: Der Installer zeigt vor der Installation den Hinweis zur Nutzung – eigene Verantwortung, und was vorher mit Schulleitung, Datenschutz und Moodle-Betreiber zu klären ist; „Weiter" wird dort nach zehn Sekunden aktiv.
- Installer: Die Lizenz zeigt Sonderzeichen wieder richtig an.
- Neu: Oben im Fenster stellen Sie ein, wie oft die App vor einer Änderung fragt – alle, mittel oder keine Bestätigungen.
- Freigaben: Wartet das KI-Werkzeug nicht mehr auf die Antwort, schließt sich der Dialog, und es wird nichts geschrieben.
- Neu: Konventionen und Arbeitsdateien der KI liegen im verborgenen Verzeichnis „CLAUDE" statt auf einer Kursseite – je Kurs und je Abschnitt.
- Die KI liest die Konventionen eines Kurses von selbst und schlägt vor, welche festzuhalten sind.
- Verzeichnisse: Bessere Darstellung der Änderungen vor der Freigabe.
- Drucken: Eine Seite, die im Wesentlichen aus einer breiten Zeichnung besteht, kann quer gedruckt werden.
- Bildschirmfotos: Lange Seiten werden zwischen den Zeilen geteilt statt mitten hindurch; klarere Meldungen bei zu knappem Grund und zu dem, was der Browser nicht geladen hat.
- Arbeitsordner: keine eigene Vorschau gelesener Seiten mehr – wie eine Seite aussieht, zeigt Moodle.
- Wikis: Ein Wiki im Gruppenmodus liest und schreibt die KI nicht mehr, auch solange es leer ist oder der Kurs keine Gruppen hat.

## 0.9.7
- Add Quickstart

## 0.9.6
- Kleinere Korrekturen an der Update-Suche.

## 0.9.4
- Neu: automatische Updates über GitHub, auf Wunsch und nach Rückfrage.
- Neuer Dialog „Einstellungen", in dem jetzt auch „Claude einrichten" steckt.

## 0.9.2
- Fragensammlungen: Probleme beim Anlegen, Melden und Löschen behoben.
- STACK: Problem mit Testeingaben behoben.
- Freigaben: Eine Freigabe wirkt nicht mehr, wenn sich das Objekt inzwischen geändert hat.

## 0.9.0
- erste Veröffentlichung
