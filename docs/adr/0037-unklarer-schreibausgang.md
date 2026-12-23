# E37 Unklaren Schreibausgang klären

Status: gilt. Ergänzt [E17](0017-moodle-ist-massgeblich.md).

## Entscheidung

Vor dem Absenden einer Änderung hält die App Ziel, Ausgangsstand und erwarteten Zielstand als Prüfsummen in einem dauerhaften Vorgang fest. Zugangsdaten, Formularwerte und Dateiinhalte stehen nicht darin. Die Ablage gehört zur Instanz und zum Zielobjekt, unabhängig vom Namen des Profils und vom Arbeitsordner. Jeder Schreibvorgang hat eine eigene Nummer; spätere Vorgänge ersetzen weder seine Nummer noch seinen Status. Die Objektsperre verweist auf den aktuellen Vorgang.

Ein Abbruch beim Absenden oder Rücklesen ohne Antwort bedeutet „Ausgang unklar“. Solange der Vorgang offen ist, sendet die App keine weitere Änderung an dasselbe Objekt. Ein lesender Folgeaufruf vergleicht den aktuellen Stand mit Ausgangs- und Zielstand. Nur ein eindeutig bestätigter, vom Ausgangsstand verschiedener Zielstand schließt den Vorgang ab. Der unveränderte Ausgangsstand erlaubt keine Wiederholung: Moodle könnte den ursprünglichen Auftrag noch verarbeiten. Abweichungen und nicht prüfbare Ziele bleiben gesperrt. Die App wiederholt keinen POST automatisch nach einem Transportfehler.

Nicht jeder Fehler ist ein unklarer Ausgang. Lehnt Moodle das Formular mit einer Antwort ab (Prüffehler im Formular, 403 von Moodle oder einem Filter davor, Schutzdienst, abgelaufene Sitzung) oder hat die App die Anfrage gar nicht gesendet (Sperrliste, nicht angemeldet), steht fest, dass nichts gespeichert ist: Der Vorgang ist „nicht gespeichert“ und sperrt nicht. Findet die Rückleseprobe nach einem angenommenen Formular Abweichungen, kennt die App den Stand in Moodle: Der Vorgang ist „zurückgelesen“, sperrt nicht, und vor der nächsten Änderung wird ohnehin frisch gelesen (E17). Eine Antwort ab HTTP 500 bleibt unklar, weil der Server vorher gespeichert haben kann.

Ein Ausweg aus einer echten Sperre ist die Entscheidung der Lehrkraft, nie der KI: `aendern_status` mit `sperre_aufheben` fragt sie in der App, auf jeder Stufe (`ab: keine`), nur mit der Maus, nach Wartezeit, mit dem Befund des lesenden Vergleichs und mit ausdrücklichem Abhaken, dass sie in Moodle nachgesehen hat. Das ist der Weg, wenn die Anfrage nie ankam, die Lehrkraft das Objekt von Hand in Ordnung gebracht hat oder der Stand nicht prüfbar ist (Fragen). Die Frage räumt ein, dass eine noch laufende Anfrage später oder doppelt wirken kann; das Aufheben bestätigt nichts und meldet `verified: false`. Abgeschlossene Vorgänge löscht die App nach 30 Tagen und beim Löschen des Profils ihrer Instanz; offene bleiben, weil sie sperren.

Alternativ hebt die Lehrkraft eine Sperre in den Einstellungen unter „Offene Sperren“ auf; die Liste dort zählt die offenen Sperren der gewählten Instanz. Auch dort verlangt das Aufheben einen Mausklick nach Wartezeit und das ausdrückliche Abhaken, dass sie in Moodle nachgesehen hat. Das Aufheben steht im Protokoll, bestätigt keinen Speichererfolg und verlangt danach frisches Lesen. Eine Chat-Antwort allein hebt keine Sperre auf.

### Forumsschreiben: Rückleseprobe nur der eigenen Beiträge

Für die enge Ausnahme aus A3 (`forum_thema_anlegen`, `forum_antworten`) lädt die App weder Forumsübersicht noch Diskussionsseiten.

Nach einem neuen Thema liest sie den eigenen Beitrag über `mod_forum_get_discussion_posts_by_userid` mit der eigenen Nutzer-ID zurück. Vor dem Schreiben merkt sie sich die Nummern der eigenen Beiträge, danach muss genau eine neue Nummer ohne Elternbeitrag den gesendeten Betreff tragen. Der Dienst liefert auch Elternbeiträge und Namen; davon bleibt nichts, weder in der App noch im Protokoll noch bei der KI. „Stimmt“ schließt den Vorgang als „bestätigt“ ab, „weicht ab“ als „zurückgelesen“ (kein Nachbessern), beides sperrt nicht. Verglichen wird die Anzeige, die Moodle aus dem Gespeicherten erzeugt: Filterhüllen, automatische Links, `rel` an Links mit `target` und die Schreibweise von `style` zählen nicht, entfernte Elemente, Attribute und Sprungmarken zählen.

Ohne Fund oder bei einem Fehler beim Lesen beendet die eindeutige Schreibantwort den Vorgang als „angenommen“, `verified` bleibt false. Bei neuen Themen gilt nur die erwartete Weiterleitung zur Forumsübersicht als Antwort; ihr wird nicht gefolgt. Antworten werden nicht zurückgelesen, weil der Dienst die cmid verlangt und weder die Schreibantwort noch ein erlaubter Weg sie liefert; bei ihnen zählen die eigene neue Beitrags-ID und ihre Zuordnung zum angegebenen Elternbeitrag und Thema, der Vorgang ist „angenommen“. Der Mailversand bleibt immer nicht geprüft. Bei Transportfehlern, HTTP 500 oder nicht eindeutig zuordenbarer Antwort bleibt die Sperre bestehen; weder ein Zeitablauf noch `verified: false` erlaubt eine Wiederholung. `aendern_status` liest keine Forumsinhalte und hebt die Sperre nicht automatisch auf; die Lehrkraft prüft selbst in Moodle und entscheidet in der App.

Verworfen: die Forumsübersicht oder die Diskussionsseite laden (fremde Beiträge und Namen), das Gegenlesen durch die KI (der Inhalt ginge an sie).

## Verworfen

Ein höheres Zeitlimit oder eine automatische Wiederholung ersetzt keinen Zustandsnachweis und könnte einen bereits ausgeführten Vorgang doppelt ausführen. Eine Sperre nur im Arbeitsordner ginge beim erneuten Lesen oder Neustarten verloren. Eine Sperre ohne Ausweg (jeder Fehler nach dem Beginn des Vorgangs) sperrte Objekte nach gewöhnlichen Prüffehlern auf Dauer. Ein Zeitablauf, der die Sperre von selbst löst, wäre ein Nachweis ohne Nachweis: Moodle könnte den Auftrag danach noch ausführen.
