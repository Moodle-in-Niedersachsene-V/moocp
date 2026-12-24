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

**Unbekannt oder beschrieben.** Für jede unterstützte Aktivitätsart gibt es eine **Artbeschreibung**: Sie sagt, was moocp an ihr lesen, anlegen und ändern darf. Jede andere Aktivitätsart ist unbekannt.

| | Unbekannte Aktivitätsart | Beschriebene Aktivitätsart |
|---|---|---|
| Verschieben, Sichtbarkeit, Duplizieren, Löschen | ja | ja |
| Voraussetzungen | ja, über `voraussetzungen_setzen` (E3) | ja |
| Name und Gruppenmodus | ja, über Moodles eigene Aktionen, die nur diesen einen Wert ändern | ja |
| Weitere Einstellungen | nein | nur die in der Artbeschreibung genannten |
| Anlegen | nein | wenn die Artbeschreibung es vorsieht |

**Angeboten wird kuratiert.** Die Artbeschreibung ist eine geprüfte Liste: Nur was darin steht, lässt sich ändern. Alles andere lehnt die App ab und nennt, wo es in Moodle zu finden ist (A6). Das gilt für neue Aktivitätsarten ebenso wie für die schon unterstützten.

- **Geprüft wird beim Entwickeln,** bevor moocp eine Einstellung anbietet, nicht von der KI im Gespräch mit der Lehrkraft: zuerst am Moodle-Quelltext, dann im Testkurs. Die Artbeschreibung nennt den Beleg und was daran nicht belegt ist; so lässt es sich im Pull Request nachprüfen.
- **Der Skill berät.** Er sagt zu den angebotenen Einstellungen, wofür sie da sind und worauf zu achten ist. Wo Moodles Beschriftung für sich spricht, reicht sie. Eine Einstellung, die die App ablehnt, schlägt der Skill nicht vor.
- **Der Skill ersetzt die Liste in der App nicht.** Dass Moodle beim Speichern nebenbei etwas löscht, muss die App verhindern, auch wenn die KI den Hinweis im Skill übersieht.

**Was nicht genannt ist, bleibt zu.** Bringt ein Moodle-Update ein neues Feld mit, nennt moocp der KI nur dessen Beschriftung als Lücke (A6). Wert und Auswahlmöglichkeiten gibt es nicht aus, auch nicht in abgelegten Dateien, denn dort können Namen von Personen stehen (A1). Lesen und ändern lässt sich das Feld erst, wenn jemand geprüft hat, was es enthält und bewirkt, und es in der Artbeschreibung steht. Bei unbekannten Aktivitätsarten gilt das für alle Felder außer denen, die Moodle bei jeder Aktivität gleich anbietet, etwa Name, Beschreibung und Gruppenmodus. So bleibt die Regel auch bei künftigen Moodle-Versionen und Plugins sicher.

**Jede Einstellung hat eine Wirkung**, nachgesehen im Quelltext der Aktivitätsart, vor allem in ihrer Funktion `<art>_update_instance`:

| Wirkung | Was moocp tut | Beispiel |
|---|---|---|
| frei | normale Freigabe | Anzeigeart einer Abstimmung |
| wirkt auf Personen | normale Freigabe mit einem Satz, was geschieht | automatisches Abonnement eines Forums |
| kann Daten löschen | fragt auf jeder Stufe (`ab: keine`, Eintrag in E20); zeigt das Formular, dass es schon Daten gibt, lehnt moocp ab | Antwortoption einer Abstimmung entfernen |
| gesperrt | ändert moocp nie | Schlüssel eines externen Tools, automatisches Löschen von Antworten |

Ob es schon Daten gibt, liest moocp nur am Formular ab, nie an den Daten selbst: Bei der Abstimmung friert Moodle „Mehrfachauswahl“ ein, sobald jemand geantwortet hat. Kennt eine Aktivitätsart kein solches Zeichen, bleibt die Einstellung gesperrt.

**Letzte Kontrolle vor dem Absenden.** Der Moodle-Zugang vergleicht, was gesendet werden soll, mit dem frisch geladenen Formular. Weicht mehr ab als die freigegebenen Einstellungen, sendet er nicht. Diese Kontrolle hängt nicht am Werkzeug und fängt deshalb auch Fehler in moocp selbst ab.

**Rückleseprobe für das ganze Formular.** Nach dem Speichern prüft moocp bei jeder Aktivitätsart auch, dass alle übrigen Einstellungen unverändert sind.

**Kennwortfelder** sind geheim, außer sie stehen in [E49](0049-wegwerfkennwoerter.md). Von geheimen erfährt die KI nur, ob sie gesetzt sind.

**Artbeschreibung und Positivliste bleiben getrennt.** Eine Artbeschreibung öffnet keine Adresse. Welche Seiten moocp anfragen darf, sagen weiter nur Sperrliste und Positivliste (E3). Ein Fehler in einer Artbeschreibung kann so keine gesperrte Seite freigeben, und Änderungen an den Listen bleiben als Kern-Dateien sichtbar.

**Unterstützt heißt weiterhin mehr als anlegbar.** Eine Artbeschreibung ersetzt weder den Abschnitt im Skill noch die Verwendbarkeit im Entwurf einer Lernsituation.

## Verworfen

- **Jedes Formular speichern, wenn das Zurücklesen stimmt:** Das Zurücklesen kann nicht zeigen, was Moodle an Daten von Lernenden gelöscht hat.
- **Bei unbekannten Aktivitätsarten auch die Beschreibung ändern:** Dafür müsste das ganze Formular gespeichert werden, mit allen Gefahren oben. Für Name und Gruppenmodus hat Moodle eigene Aktionen.
- **Alles erlauben und nur im Skill beraten:** Ein Hinweis im Skill verhindert nichts, und zu Einstellungen, die dort fehlen, gäbe es keinen.
- **Alles erlauben und nur Gefährliches sperren:** Eine Sperrliste kennt nur, was schon jemand geprüft hat. Ein neues Feld wäre offen, bis es Schaden anrichtet.
- **Vor dem Ändern nachsehen, ob es Antworten gibt:** Das hieße, Daten von Lernenden zu lesen (A1).
- **Externes Tool und BigBlueButton gleich beschreiben:** Schlüssel und Namen im Formular brauchen erst eine eigene Lösung. Bis dahin gelten beide als unbekannt.
