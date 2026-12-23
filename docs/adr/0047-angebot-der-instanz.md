# E47 Die KI bietet nur an, was die Instanz kann

Status: gilt; noch nicht gebaut. Konkretisiert A9.

## Entscheidung

Auf vielen Instanzen fehlen Aktivitäten, oder die Administration hat Funktionen wie Badges, Aktivitätsabschluss oder Kompetenzen abgeschaltet. Eine Lehrkraft kann das nicht ändern; ein Vorschlag, der hier nicht geht, kostet sie Zeit und die KI Kontext.

**Ermitteln nach der Anmeldung.** Nach der Anmeldung ermittelt moocp je Instanz, welche der Aktivitäten und Funktionen fehlen, die es unterstützt. Als fehlend gilt nur, was sicher festgestellt ist; im Zweifel bleibt es sichtbar. Was nur in einem Kurs mangels Rechten nicht geht, fehlt nicht auf der Instanz. Mit welchen Anfragen das geht, wird im Testkurs gemessen; den Adminbereich betritt moocp dafür nicht (A9).

**Was dann geschieht.** Werkzeuge, die nur für Fehlendes da sind, stehen auf dieser Instanz nicht in der Werkzeugliste, und Fehlendes fällt aus den Auswahlwerten der übrigen. Die KI bekommt eine kurze Ausschlussliste, mit `kurs_uebersicht` ohne eigenen Aufruf und jederzeit über `status`.

**Was die KI sagt.** Was auf der Ausschlussliste steht, schlägt sie nie vor und erwähnt es nicht von sich aus. Fragt die Lehrkraft ausdrücklich danach, sagt sie, dass es das in Moodle gibt, diese Instanz es aber nicht anbietet.

**Skills bleiben gleich.** Sie gelten für alle Instanzen zugleich und werden vor der Anmeldung eingerichtet (E13, E31); je Instanz lassen sie sich nicht kürzen. Deshalb trägt die Ausschlussliste den Unterschied.

## Verworfen

Die Lehrkraft auswählen zu lassen, was ihre Instanz kann (sie weiß es oft nicht, und moocp kann es feststellen). Fehlendes erst beim Anlegen zu melden (der Vorschlag ist dann schon besprochen). Werkzeuge ohne Ausschlussliste wegzulassen (die KI könnte auf Nachfrage nicht erklären, warum etwas nicht geht).
