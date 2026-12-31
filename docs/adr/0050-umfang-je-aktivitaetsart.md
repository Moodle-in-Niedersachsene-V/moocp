# E50 Was moocp an einer Aktivität ändern darf, steht je Aktivitätsart fest

Status: gilt; die Umsetzung steht aus und folgt in einzelnen Pull Requests. Bis dahin gilt für jede Aktivitätsart, was der Code heute erlaubt. Ergänzt [E3](0003-sperrliste-und-positivliste.md) und [E20](0020-freigabestufen.md). Grundlage ist der Quelltext von Moodle 5.1; an einer Instanz ist nichts davon gemessen.

## Worum es geht

moocp soll möglichst alle Aktivitätsarten unterstützen. Naheliegend wäre, jedes Einstellungsformular speichern zu lassen und danach zurückzulesen, ob es stimmt. Bei neuen Fragen geht das ([E38](0038-rundlaufprobe-und-fragenversionen.md)), denn an einer neuen Frage hängt noch nichts. An einer bestehenden Aktivität können Daten von Lernenden hängen, und dort reicht das Zurücklesen nicht:

| Gefahr | Beispiel |
|---|---|
| Moodle löscht beim Speichern etwas, das moocp nicht sehen darf | Wird bei einer Abstimmung eine Antwortoption geleert, löscht Moodle die dazu abgegebenen Antworten. Das Formular stimmt danach, die Antworten sind weg, und lesen darf moocp sie nicht (A1). |
| Eine Einstellung wirkt sofort auf Personen | Stellt man ein Forum auf automatisches Abonnement um, abonniert Moodle es für alle. |
| Das Formular enthält Geheimes oder Namen | Externes Tool: Schlüssel. BigBlueButton: Die Formularseite liefert die Namen der Eingeschriebenen mit. |
| Felder füllt erst JavaScript im Browser | moocp führt kein JavaScript aus. Bei einem unbekannten Plugin könnte es solche Felder unbemerkt leer speichern. |

## Entscheidung

**Unbekannt oder beschrieben.** Für jede unterstützte Aktivitätsart gibt es eine **Artbeschreibung**: Sie sagt, was moocp an ihr lesen, anlegen und ändern kann und was eine Änderung bewirkt. Jede andere Aktivitätsart ist unbekannt.

| | Unbekannte Aktivitätsart | Beschriebene Aktivitätsart |
|---|---|---|
| Verschieben, Sichtbarkeit, Duplizieren, Löschen | ja | ja |
| Voraussetzungen | ja, über `voraussetzungen_setzen` (E3) | ja |
| Name und Gruppenmodus | ja, über Moodles eigene Aktionen, die nur diesen einen Wert ändern | ja |
| Weitere Einstellungen | nein | ja, außer gesperrten |
| Anlegen | nein | wenn die Artbeschreibung es vorsieht |

**Bei beschriebenen Aktivitätsarten berät der Skill, und die App sperrt nur, was schadet.** Der Skill sagt zu den Einstellungen, wofür sie da sind und worauf zu achten ist; wo Moodles Beschriftung für sich spricht, reicht sie. So weiß die KI, was sie tut, und kann die Lehrkraft beraten. Die Entscheidung trifft die Lehrkraft. Die App verhindert, was nachweislich Daten von Lernenden löscht: Einen Hinweis im Skill kann die KI übersehen, und gelöschte Daten sind weg.

**Steht eine Einstellung nicht in der Artbeschreibung,** etwa weil ein Moodle-Update sie neu mitbringt, bleibt sie änderbar. Freigabe und Antwort sagen dann „Wirkung nicht geprüft“. Eine Ausnahme gilt für Auswahllisten und Freitexte, die nicht beschrieben sind: Dort können Namen von Personen stehen (A1). moocp nennt nur ihre Beschriftung und ändert sie nicht, bis jemand nachgesehen hat, was sie enthalten.

**Nachgesehen wird beim Entwickeln,** nicht von der KI im Gespräch mit der Lehrkraft: zuerst am Moodle-Quelltext, dann im Testkurs. Die Artbeschreibung nennt den Beleg und was daran nicht belegt ist; so lässt es sich im Pull Request nachprüfen.

**Unbekannte Aktivitätsarten bleiben bei Name und Gruppenmodus.** Ihr Formular hat niemand angesehen; es zu speichern, hätte alle Gefahren von oben. Von ihren Feldern liest moocp nur, was Moodle bei jeder Aktivität gleich anbietet, etwa Name, Beschreibung und Gruppenmodus. Die übrigen nennt es mit ihrer Beschriftung als Lücke (A6), ohne Wert und Auswahlmöglichkeiten, auch in abgelegten Dateien.

**Jede beschriebene Einstellung hat eine Wirkung**, nachgesehen im Quelltext der Aktivitätsart, vor allem in ihrer Funktion `<art>_update_instance`:

| Wirkung | Was moocp tut | Beispiel |
|---|---|---|
| frei | normale Freigabe | Anzeigeart einer Abstimmung |
| wirkt auf Personen | normale Freigabe mit einem Satz, was geschieht | automatisches Abonnement eines Forums |
| kann Daten löschen | fragt auf jeder Stufe (`ab: keine`, Eintrag in E20); zeigt das Formular, dass es schon Daten gibt, lehnt moocp ab | Antwortoption einer Abstimmung entfernen |
| gesperrt | ändert moocp nie | Schlüssel eines externen Tools, automatisches Löschen von Antworten |

Ob es schon Daten gibt, liest moocp nur am Formular ab, nie an den Daten selbst: Bei der Abstimmung friert Moodle „Mehrfachauswahl“ ein, sobald jemand geantwortet hat. Kennt eine Aktivitätsart kein solches Zeichen, bleibt die Einstellung gesperrt. Ausnahme ist der Austausch eines H5P-Pakets: Moodle kann dabei angefangene Zwischenstände zurücksetzen, Versuche und Bewertungen bleiben; moocp fragt auf jeder Stufe, lehnt aber nicht ab.

Beim bestehenden Etherpad darf die Lehrkraft den Gruppenmodus abschalten. Moodle kann dabei je nach Plugin-Konfiguration die Gruppen-Pads samt Texten löschen. Die App warnt davor und verlangt auf jeder Stufe eine Freigabe. Die Rückleseprobe prüft die Einstellung im Bearbeitungsformular.

Bei Gerechter Verteilung sind Themen über einen eigenen Zugang zur Themenverwaltung pflegbar. Er gleicht die Themennummer mit der Themenliste desselben Kursmoduls ab, weil das Plugin selbst diese Zugehörigkeit nicht prüft. Das Löschen fragt auf jeder Stufe. Die zusätzliche Bestätigung für den möglichen Verlust früherer Wahlen entfällt nur bei sicher zukünftigem Wahlbeginn oder einer in der aktuellen Sitzung neu angelegten, nie gezeigten Aktivität ([E20](0020-freigabestufen.md)). Die App lässt den Algorithmus beim Anlegen standardmäßig aus. Der voraussichtliche Veröffentlichungstermin ist eine Angabe für die Anzeige. Zugänge zu Einzelwahlen, zur Zuteilung, Gruppenbildung und Veröffentlichung bleiben gesperrt.

Bei Mootimeter (`mod_mootimeter`) umfasst das Einstellungsformular nur Name, Beschreibung und Standardfelder. Seiten werden über eigene Werkzeuge (`mootimeter_lesen`, `mootimeter_seite_setzen`) per AJAX-Diensten im Bearbeitungsmodus gepflegt. Neue Seiten bleiben verborgen (die App setzt `visible=0` unmittelbar nach dem Anlegen und liest zurück), anonyme Teilnahme ist Vorgabe (`anonymousmode=1`; nach der ersten Antwort friert das Plugin die Einstellung ein, die App lehnt Änderungen dann ab und prüft im Rücklesen), Ergebnisfreigabe und Auflösung bleiben aus. Seiten und Antwortoptionen werden nicht gelöscht; Antworten, Ergebnisse und Namen von Lernenden bleiben gesperrt.

Bei Anwesenheit (`mod_attendance`) legt die App die Aktivität verborgen an und erlaubt alle Einstellungen des Aktivitätsformulars einschließlich `grade` und `subnet`. Gemeinsame Termine und Gruppentermine (im Modus „Getrennte Gruppen“ oder „Sichtbare Gruppen“, über Gruppennummern ohne Ausgabe von Gruppennamen aus der Terminliste, [E33](0033-gruppierungen.md)) werden über `anwesenheit_lesen` und `anwesenheit_termin_setzen` mit allen Terminoptionen (Kalender, Abwesenheitsbericht, Statussatz, Selbsteintragung, Statusänderung, Vorlauf, automatische Zuweisung, Termin-Kennwort als Wegwerfkennwort nach [E49](0049-wegwerfkennwoerter.md), Zufallspasswort, QR-Code, rotierender QR-Code, automatische Markierung, IP-Bereich und IP-Teilung) gepflegt; ein vorhandener Termin lässt sich als Vorlage (`vorlage_termin`) für einen neuen übernehmen (ohne Termin-Löschen). Terminserien (`addmultiply`) bietet moocp bewusst nicht an (#887): Moodle speichert keine Serienkennung, alle erzeugten Termine sind unabhängig, und die Terminliste bietet danach nur Sammel-Löschen und Sammel-Daueränderung, kein gemeinsames Bearbeiten einer Serie. Ohne Angabe bleiben Zusatzoptionen bei neuen Terminen aus und bei vorhandenen Terminen unverändert. Statussätze werden über `anwesenheit_status_setzen` geändert (Kürzel, Beschreibung, Punkte, Verfügbarkeit, Nichtmarkierung, Sichtbarkeit), ergänzt und gelöscht (Löschen und Ausblenden nur, solange keine Einträge daran hängen); das Löschen eines Status fragt immer auf jeder Stufe, Änderungen an bestehenden Status (und ein neuer Status mit neuem Höchstwert) an vorhandenen Aktivitäten fragen ebenfalls auf jeder Stufe und warnen vor der rückwirkenden Wirkung ([E20](0020-freigabestufen.md)). Anwesenheitslisten, personenbezogene Einträge und deren Auswertung bleiben gesperrt.

**Letzte Kontrolle vor dem Absenden.** Der Moodle-Zugang vergleicht, was gesendet werden soll, mit dem frisch geladenen Formular. Weicht mehr ab als die Einstellungen, die geändert werden sollen, sendet er nicht. Diese Kontrolle hängt nicht am Werkzeug und fängt deshalb auch Fehler in moocp selbst ab.

**Rückleseprobe für das ganze Formular.** Nach dem Speichern prüft moocp bei jeder Aktivitätsart auch, dass alle übrigen Einstellungen unverändert sind.

**Kennwortfelder** sind geheim, außer sie stehen in [E49](0049-wegwerfkennwoerter.md). Von geheimen erfährt die KI nur, ob sie gesetzt sind.

**Artbeschreibung und Positivliste bleiben getrennt.** Eine Artbeschreibung öffnet keine Adresse. Die Positivliste unterscheidet beim Speichern, ob ein Formular eine Aktivität anlegt oder eine bestehende ändert. Eine Aktivität wie die Gruppenwahl kann anlegbar sein und für Änderungen weiterhin einen begrenzten Umfang haben. Welche Seiten moocp anfragen darf, sagen weiter nur Sperrliste und Positivliste (E3). Ein Fehler in einer Artbeschreibung kann so keine gesperrte Seite freigeben, und Änderungen an den Listen bleiben als Kern-Dateien sichtbar.

**Unterstützt heißt weiterhin mehr als anlegbar.** Eine Artbeschreibung ersetzt weder den Abschnitt im Skill noch die Verwendbarkeit im Entwurf einer Lernsituation.

## Verworfen

- **Jedes Formular speichern, wenn das Zurücklesen stimmt:** Das Zurücklesen kann nicht zeigen, was Moodle an Daten von Lernenden gelöscht hat.
- **Bei unbekannten Aktivitätsarten auch die Beschreibung ändern:** Dafür müsste das ganze Formular gespeichert werden, mit allen Gefahren oben. Für Name und Gruppenmodus hat Moodle eigene Aktionen.
- **Bei beschriebenen Aktivitätsarten nur geprüfte Einstellungen zulassen:** Das nähme Lehrkräften harmlose Einstellungen, nur weil sie noch niemand eingetragen hat. Dafür ist in Kauf genommen, dass bei einer neuen, noch nicht nachgesehenen Einstellung nur der Hinweis „Wirkung nicht geprüft“ warnt.
- **Nur im Skill beraten und nichts sperren:** Ein Hinweis im Skill verhindert nicht, dass Antworten von Lernenden gelöscht werden.
- **Auch bei unbekannten Aktivitätsarten alle Einstellungen zulassen:** Dort warnt weder ein Skill noch eine Sperre.
- **Vor dem Ändern nachsehen, ob es Antworten gibt:** Das hieße, Daten von Lernenden zu lesen (A1).
- **Externes Tool und BigBlueButton gleich beschreiben:** Schlüssel und Namen im Formular brauchen erst eine eigene Lösung. Bis dahin gelten beide als unbekannt.
