# E51 Abgabebaustein für Elemente in der Aktivität Aufgabe

Status: Vorschlag, noch nicht entschieden. Bis zur Entscheidung gelten [E22](0022-interaktive-elemente.md) und [E43](0043-codeausnahme-im-einzelfall.md) ohne die Regel hier. Grundlage ist der Quelltext von Moodle 4.5 und 5.1; an einer Instanz ist nichts davon gemessen.

## Worum es geht

Wer in einem Element der Aufgabenbeschreibung arbeitet, soll genau diesen Stand abgeben und beim nächsten Besuch dort weiterarbeiten können, ohne eine Datei zu speichern, wiederzufinden und hochzuladen. Der Rahmen eines Elements kommt nicht an die Moodle-Seite, und das bleibt so. Moodle bietet einer Seite auch keine Schnittstelle zum Abgeben an; es gibt nur das Formular „Abgabe bearbeiten“. Etwas auf der Seite selbst muss also zwischen Element und Formular vermitteln.

## Entscheidung

**Ein einziges, festes Skript darf in der Beschreibung einer Aufgabe stehen: der Abgabebaustein, den moocp liefert.** Der Wortlaut jeder gelieferten Fassung steht in `lib/moodle/submission_block_script.dart`. Der Baustein antwortet dem Element, dass es ihn gibt, trägt dessen Stand ins Online-Text-Feld ein und gibt ihm den gespeicherten Stand der angemeldeten Person zurück. Sonst kann er nichts.

**Die Abschottung des Elements ändert sich nicht.** Es bleibt bei genau `sandbox="allow-scripts"`, beim Kopf der App und bei allen Regeln für den Inhalt.

**Die Lehrkraft entscheidet jedes Mal.** Jeder Schreibvorgang, der den Baustein in eine Beschreibung bringt, einfügt oder tauscht, geht durch die Codewarnung aus E43, auf jeder Stufe, und danach durch die gewöhnliche Freigabe. Neu ist nur, dass die Warnung ihn beim Namen nennt: „Abgabebaustein von moocp, Fassung n, unverändert: trägt den Stand des Elements ins Abgabefeld ein und liest den gespeicherten Stand der angemeldeten Person“. So nennt sie ihn nur, wenn

- das Feld die Beschreibung (`introeditor`) einer Aufgabe ist,
- darin genau ein Baustein steht,
- sein `<script>` kein Attribut trägt und
- sein Text Zeichen für Zeichen eine gelieferte Fassung ist, abgesehen von Leerraum am Rand.

Alles andere ist freier Code und fällt unter E22 und E43, auch ein Baustein mit einem geänderten Zeichen, ein zweiter Baustein oder derselbe Text in einer Textseite, Frage oder Wikiseite.

**Auflagen an den Baustein:**

- Er sendet kein Formular, stellt keine Anfrage, setzt keine Erklärung zur Eigenständigkeit und rührt den Sitzungsschlüssel nicht an. Gespeichert und abgegeben wird mit den Knöpfen von Moodle.
- Er hat keine Parameter. Die Nummern von Aufgabe und Person nimmt er aus der Seite, damit er Kurskopie, Sicherung und Übertragen übersteht.
- Er hört nur auf den ersten Rahmen mit genau der Abschottung, der sich meldet, nie auf einen in einer Abgabe oder einem Formular. Er begrenzt die Größe, prüft Marke und Prüfsumme und behandelt den Stand als reinen Text.
- Steht im Feld etwas anderes, fragt er, bevor er es ersetzt.
- Erkennt er Feld, Tabelle oder Person nicht oder steht der Stand nach wenigen Sekunden nicht mehr im Feld, sagt er das einmal deutlich und nennt den Weg von Hand. Er erkennt Moodle an Feldnamen und Klassen, nie an Texten oder der Version.
- Einen Stand auf dem Weg zum Formular merkt er sich nur im Tab, gebunden an Aufgabe und Person, und löscht ihn, sobald er gespeichert ist.
- Er enthält keine Zeichenfolge, auf die Textfilter reagieren.

**Ein Nachrichtenkanal, offen im Code.** Die Prüfung eines Elements lässt genau zwei Nachrichten an die Seite zu, Anmelden und Stand senden, im Wortlaut der [Beschreibung des Kanals](../plugins/abgabe-aus-elementen.md). Jeder andere Zugriff auf `parent`, `top` oder `opener` bleibt ein Befund. Eine Nachricht verlässt die Abschottung nicht: Der Browser stellt sie zu, und ohne Baustein hört niemand hin.

**Der Stand steht als Online-Text in der Abgabe**, ein lesbarer Satz und darunter `<pre>MOOCP-STAND:1:Prüfsumme:Base64</pre>`. Base64 übersteht Moodles Bereinigung und Textfilter. Die Prüfsumme (CRC-32) erkennt einen beschädigten Stand; vor absichtlichem Ändern schützt sie nicht, und das könnte auch keine andere, weil Skript und Verfahren für alle lesbar sind.

**Einfügen und Tauschen ist ein Werkzeug ohne Code in der Hand der KI.** `abgabebaustein_setzen` bekommt nur die Aufgabe. Es liest die Beschreibung selbst, findet den Baustein an seinen Marken und schreibt die aktuelle Fassung. Findet es beim Tauschen keinen, mehrere oder unvollständige Marken, ändert es nichts. Die feste Begründung in der Codewarnung kann keinen anderen Code tragen: Bringt der neue Text irgendeinen weiteren Befund mit, bricht das Werkzeug ab.

**Die Einstellungen der Aufgabe gehören dazu.** Ohne die Abgabetaste wäre Speichern schon die endgültige Abgabe; Gruppenabgabe, Zeitbegrenzung und Wortgrenze passen nicht zum Ablauf. Das Werkzeug setzt sie im selben Schreibvorgang oder lehnt mit Grund ab. Hat Moodle Abgabetaste oder Gruppenabgabe nach den ersten Abgaben festgeschrieben, lehnt es das Einfügen ab, weil das Formular den Wert dann nicht mehr hergibt. Beim Tauschen sagt es nur, dass es sie nicht nachprüfen konnte: Sie wurden beim Einfügen geprüft, und gerade eine Aufgabe mit Abgaben braucht den Tausch.

## Risiken

- **Ein Skript in der Sitzung aller Besucher** ist der Kern der Entscheidung, siehe die Auflagen. Lehrkräften zeigt Moodle weder das Formular noch die eigene Statustabelle; dort tut der Baustein nichts.
- **Kein Vertrag mit Moodle.** Feldnamen und Klassen können sich ändern. Der schlimmste Fall ist der Weg von Hand, mit einer sichtbaren Warnung.
- **Das Rücklesen sieht nur den gespeicherten Text.** Entfernt eine Instanz Skripte erst beim Anzeigen, bestätigt das Werkzeug den Baustein, und im Unterricht fehlt der Knopf. moocp ruft die Aufgabenseite dafür nicht auf, weil dort Abgaben stehen können (A1).
- **Der Moodle-Editor** kann das Skript beim Speichern einfassen oder verändern. Dann ist es freier Code; der Tausch stellt es wieder her.
- **Filter vor manchen Instanzen** weisen Formulare mit `<script>` ab. Diese Schutzmaßnahme umgeht moocp nie (E22).

## Verworfen

- **`allow-same-origin` für den Rahmen:** gäbe der ganzen Elementdatei die Sitzung.
- **Das Formular im Hintergrund senden:** umginge, was die Lernenden sehen, und hinge an weiteren Interna.
- **Abgabe als Datei:** bräuchte mehr Interna und zum Wiederherstellen eine zweite Anfrage.
- **Ein Moodle-Plugin** auf dem Server ([E23](0023-kein-moodle-plugin.md)).
- **Der Baustein ohne Codewarnung**, weil moocp ihn liefert: Er läuft in der Sitzung anderer, und das entscheidet die Lehrkraft.
- **Den Baustein am Marker allein erkennen:** Dann trüge der Name fremden Code.
- **Bausteine von Plugins:** Welcher Code so heißen darf, muss in moocp selbst stehen.
- **Beliebige Nachrichten an die Seite zulassen:** Die Prüfung könnte dann nicht mehr sagen, was ein Element mit der Seite austauscht.
- **SHA-256 statt CRC-32:** legte einen Schutz nahe, den es nicht gibt, und der Browser bietet es nur in gesicherten Seiten und nur asynchron.
