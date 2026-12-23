# E47 Die KI bietet nur an, was die Instanz kann

Status: gilt. Konkretisiert A9. Am Moodle-Quelltext (4.5 und 5.1) geprüft und lesend auf Testinstanzen gemessen: `core_course_get_course_content_items`, `badges/index.php` und `course/edit.php` antworten je mit HTTP 200; fehlende Aktivitäten fallen aus Werkzeugliste und Auswahlwerten und stehen in der Ausschlussliste. Nicht an einer Instanz geprüft ist der Fall „Badges oder Abschlussverfolgung abgeschaltet“.

## Entscheidung

Auf vielen Instanzen fehlen Aktivitäten, oder die Administration hat Funktionen wie Badges, Aktivitätsabschluss oder Kompetenzen abgeschaltet. Eine Lehrkraft kann das nicht ändern; ein Vorschlag, der hier nicht geht, kostet sie Zeit und die KI Kontext.

**Ermitteln nach der Anmeldung.** Nach der Anmeldung ermittelt moocp je Instanz, welche der Aktivitäten und Funktionen fehlen, die es unterstützt. Als fehlend gilt nur, was sicher festgestellt ist; im Zweifel bleibt es sichtbar. Was nur in einem Kurs mangels Rechten nicht geht, fehlt nicht auf der Instanz. Den Adminbereich betritt moocp dafür nicht (A9).

**Womit moocp das feststellt** (`lib/moodle/instance_offer.dart`), je Instanzprofil ([E31](0031-mcp-server-je-instanz.md)) nach jeder Anmeldung, nur lesend:

- **Aktivitäten:** die Aktivitätsauswahl (`core_course_get_course_content_items`) in höchstens acht eigenen Kursen, bis drei mit Bearbeitungsrecht geantwortet haben (ohne das Recht ist die Antwort leer). Fehlend ist, was in keinem davon steht, und nur, wenn mindestens zwei geantwortet haben: In einem einzelnen Kurs kann eine Art auch an einer Rolle oder am Kursformat fehlen. `subsection` und `qbank` führt Moodle dort nie auf; sie werden nicht beurteilt. Moodle 5.1 führt den Dienst als veraltet (entfällt mit 6.0); ohne ihn ist nichts als fehlend bekannt.
- **Badges:** die Badge-Übersicht eines Kurses; nur die Fehlercodes `badgesdisabled` und `coursebadgesdisabled` zählen.
- **Abschlussverfolgung:** das Einstellungsformular eines Kurses: Ist sie auf der Website abgeschaltet, steht `enablecompletion` darin als verstecktes Feld statt als Auswahl.
- **Welcher Kurs:** Badge-Übersicht und Einstellungsformular merkt sich Moodle als Kursbesuch. moocp ruft sie deshalb in einem zuletzt besuchten Kurs mit Bearbeitungsrecht auf; ist keiner darunter, in einem anderen eigenen Kurs, der dann in Moodle unter „Zuletzt besucht“ erscheint.
- **Kompetenzen** prüft moocp nicht: Kein Werkzeug unterstützt sie.

Die Werkzeugliste einer Sitzung wartet bis zu vier Sekunden auf das Ergebnis; kommt es später, meldet moocp `notifications/tools/list_changed`. Ein KI-Werkzeug, das die Meldung nicht auswertet, sieht die kürzere Liste erst nach dem Neuverbinden; die Ausschlussliste in `kurs_uebersicht` erreicht es trotzdem.

**Was dann geschieht.** Werkzeuge, die nur für Fehlendes da sind, stehen auf dieser Instanz nicht in der Werkzeugliste, und Fehlendes fällt aus den Auswahlwerten der übrigen. Die KI bekommt eine kurze Ausschlussliste, mit `kurs_uebersicht` ohne eigenen Aufruf und jederzeit über `status`.

**Was die KI sagt.** Was auf der Ausschlussliste steht, schlägt sie nie vor und erwähnt es nicht von sich aus. Fragt die Lehrkraft ausdrücklich danach, sagt sie, dass es das in Moodle gibt, diese Instanz es aber nicht anbietet.

**Skills bleiben gleich.** Sie gelten für alle Instanzen zugleich und werden vor der Anmeldung eingerichtet (E13, E31); je Instanz lassen sie sich nicht kürzen. Deshalb trägt die Ausschlussliste den Unterschied.

## Verworfen

Die Lehrkraft auswählen zu lassen, was ihre Instanz kann (sie weiß es oft nicht, und moocp kann es feststellen). Fehlendes erst beim Anlegen zu melden (der Vorschlag ist dann schon besprochen). Werkzeuge ohne Ausschlussliste wegzulassen (die KI könnte auf Nachfrage nicht erklären, warum etwas nicht geht).
