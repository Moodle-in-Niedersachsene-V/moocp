# E52 Abgabebaustein für Elemente in der Aktivität Aufgabe

Status: zur Erprobung eingebaut, die Entscheidung steht noch aus. Die Zustimmung des zweiten Maintainers (#670) fehlt; sie kann die Regel ändern oder zurücknehmen. Bis dahin gilt für den Abgabebaustein, was hier steht, sonst bleiben [E22](0022-interaktive-elemente.md) und [E43](0043-codeausnahme-im-einzelfall.md) unverändert. Grundlage ist der Quelltext von Moodle 4.5 und 5.1. Womit die Versionen des Bausteins an einer Instanz durchgespielt sind, steht in `submissionBlockTestedWith` (`lib/moodle/submission_block_script.dart`).

## Worum es geht

Wer in einem Element der Aufgabenbeschreibung arbeitet, soll genau diesen Stand abgeben und beim nächsten Besuch dort weiterarbeiten können, ohne eine Datei zu speichern, wiederzufinden und hochzuladen. Der Rahmen eines Elements kommt nicht an die Moodle-Seite, und das bleibt so. Moodle bietet einer Seite auch keine Schnittstelle zum Abgeben an; es gibt nur das Formular „Abgabe bearbeiten“. Etwas auf der Seite selbst muss also zwischen Element und Formular vermitteln.

## Entscheidung

**Ein einziges, festes Skript darf in der Beschreibung einer Aufgabe stehen: der Abgabebaustein, den moocp liefert.** Der Wortlaut jeder gelieferten Version steht in `lib/moodle/submission_block_script.dart`. Der Baustein antwortet dem Element, dass es ihn gibt, trägt dessen Stand ins Online-Text-Feld ein und gibt ihm den gespeicherten Stand der angemeldeten Person zurück. Sonst kann er nichts.

**Die Abschottung des Elements ändert sich nicht.** Es bleibt bei genau `sandbox="allow-scripts"`, beim Kopf der App und bei allen Regeln für den Inhalt.

**Die Lehrkraft entscheidet jedes Mal.** Jeder Schreibvorgang, der den Baustein in eine Beschreibung bringt, einfügt oder tauscht, geht durch die Codewarnung aus E43, auf jeder Stufe, und danach durch die gewöhnliche Freigabe. Als Begründung steht dort in Alltagssprache, welches Element (Titel seines Rahmens, sonst Dateiname) in welcher Aufgabe seinen Stand als Abgabe speichern können soll; beides kommt aus der Seite und wird als Text gekürzt gezeigt. Neu ist nur, dass die Warnung ihn beim Namen nennt: „Abgabebaustein von moocp, Version n, unverändert: trägt den Stand des Elements ins Abgabefeld ein und liest den gespeicherten Stand der angemeldeten Person“. So nennt sie ihn nur, wenn

- das Feld die Beschreibung (`introeditor`) einer Aufgabe ist,
- darin genau ein Baustein steht,
- sein `<script>` kein Attribut trägt und
- sein Text Zeichen für Zeichen eine gelieferte Version ist, abgesehen von Leerraum am Rand.

Alles andere ist freier Code und fällt unter E22 und E43, auch ein Baustein mit einem geänderten Zeichen, ein zweiter Baustein oder derselbe Text in einer Textseite, Frage oder Wikiseite.

**Auflagen an den Baustein:**

- Er sendet kein Formular, stellt keine Anfrage, setzt keine Erklärung zur Eigenständigkeit und rührt den Sitzungsschlüssel nicht an. Gespeichert und abgegeben wird mit den Knöpfen von Moodle.
- Er hat keine Parameter. Die Nummern von Aufgabe und Person nimmt er aus der Seite, damit er Kurskopie, Sicherung und Übertragen übersteht.
- Solange das Element offene Änderungen meldet und die Person abgeben kann, lässt er den Browser vor dem Verlassen der Seite nachfragen, mit einem eigenen `beforeunload`-Empfänger neben Moodles Prüfung auf geänderte Formulare. Er nimmt ihn weg, wenn er den Stand einträgt, auch bevor er selbst zur Seite „Abgabe bearbeiten“ wechselt. Steht die Seite nach einigen Sekunden noch da, weil der Wechsel abgebrochen wurde, nimmt er wieder Nachrichten an und fragt wie zuvor; eine nur langsam ladende Seite hat die Rückfrage da schon hinter sich. Ohne `navigator.userActivation` fragt er nie.
- Nach dem Eintragen rollt er zum Speichern-Knopf des Formulars (`submitbutton`) und zeigt seinen Hinweis direkt davor, mit der Beschriftung des Knopfes, die je nach Sprache und Version anders lautet. Er ersetzt damit den Hinweis über dem Element, damit dasselbe nicht zweimal und weit weg vom Handgriff steht; findet er den Knopf nicht, bleibt der Hinweis über dem Element. Er drückt den Knopf nie und gibt ihm auch nicht den Fokus, damit ein Tastendruck nichts speichert. Die erste Bewegung der Person oder das Verlassen des Fensters beendet das Nachrollen, und es läuft nur eines.
- Zusätzlich legt er nach dem Eintragen einen Hinweis über den Rahmen des Elements, für alle, die wieder nach oben rollen: noch nicht gespeichert, mit der Beschriftung des Knopfes, einem Weg dorthin („Nach unten zum Speichern“, ohne ihn zu drücken) und „Weiter bearbeiten“, das ihn schließt, bis wieder aus dem Element abgegeben wird. Der Hinweis gehört zur Seite und liegt neben dem Rahmen, nicht darin; der Rahmen wird weder verschoben noch eingepackt, weil er dabei neu lüde. Texte stehen nur als Text darin, nichts davon kommt aus dem Element. Ohne erkannten Speichern-Knopf, ohne eingetragenen Stand und auf der Aufgabenseite gibt es ihn nicht; steht der Stand nach wenigen Sekunden nicht mehr im Feld, nimmt er ihn zurück. Der Hinweis am Knopf bleibt, weil der über dem Element beim Speichern außer Sicht ist. Er hält nur die Maus ab: Mit der Tastatur bleibt das Element erreichbar.
- Er trägt nur unmittelbar nach einem Klick oder Tastendruck der Person etwas ein (`navigator.userActivation`). Ein Klick im abgeschotteten Rahmen zählt nach dem HTML-Standard auch für die Seite darüber; ein eigener Knopf auf der Seite ist deshalb nicht nötig. Ein Element allein löst nichts aus. Kennt ein Browser die Abfrage nicht, meldet der Baustein, dass Abgeben nicht geht.
- Er hört nur auf Rahmen in derselben Beschreibung, deren `sandbox` wie bei der Prüfung durch moocp genau `allow-scripts` enthält. Melden sich dort zwei, trägt er aus keinem etwas ein und warnt sichtbar. Er begrenzt die Größe, prüft Marke und Prüfsumme und behandelt den Stand als reinen Text; in der Statustabelle liest er nur den Online-Text.
- Auf der Aufgabenseite gibt er nur den gespeicherten Stand zurück, nie einen eingetragenen und nicht gespeicherten. Sonst zeigte das Element etwas anderes, als Moodle beim Abgeben nimmt.
- Gehört das Formular einer anderen Person, tut er nichts. Er liest das an der Adresse und am Formular selbst ab.
- Steht im Feld etwas anderes, fragt er, bevor er es ersetzt. Ein Nein gilt für diesen Stand, solange etwas im Feld steht und die Seite nicht neu geladen wird.
- Erkennt er Feld, Tabelle, Bearbeiten-Knopf oder Person nicht oder steht der Stand nach wenigen Sekunden nicht mehr im Feld, sagt er das einmal deutlich und nennt den Weg von Hand. Er erkennt Moodle an Feldnamen und Klassen, nie an Texten oder der Version.
- Einen Stand auf dem Weg zum Formular merkt er sich nur im Tab, gebunden an Aufgabe und Person, und löscht ihn auf der Aufgabenseite.
- Er enthält keine Zeichenfolge, auf die Textfilter reagieren.

**Ein Baustein mit Varianten darin, nicht einer je Moodle-Version.** Eine Aufgabe überlebt ein Moodle-Update, eine Kurskopie und die Wiederherstellung auf einer anderen Instanz; der Text in ihrer Beschreibung wird dabei nicht neu geschrieben. Ein Baustein für „4.5“ stünde danach unverändert in einem Moodle 5.1. Deshalb erkennt das eine Skript auf der Seite, welches Formular es vor sich hat, und entscheidet allein daran, nie an einer Versionsangabe.

**Womit erprobt.** `submissionBlockTestedWith` hält bei den gelieferten Versionen fest, mit welchem Moodle-Zweig (`5.1`, nie das Punkt-Release) und welchem Theme jede durchgespielt ist. Beim Einfügen, Tauschen und Prüfen vergleicht moocp die Instanz damit und sagt „nicht geprüft“, lehnt aber nie ab. Beides liest die App selbst von der Bearbeitungsseite der Aufgabe, die sie ohnehin braucht: das Theme aus `M.cfg.theme`, den Zweig aus dem Verweis auf die Dokumentation dieser Seite (`<docroot>/501/de/mod/assign/mod`, `get_docs_url`). Fehlt der Verweis (Konto ohne dieses Recht, leere Dokumentationsadresse, Theme ohne ihn), vergleicht sie nur das Theme und sagt das. Gelesen wird je Aufgabe, nicht einmal je Anmeldung, weil das Theme je Kurs oder Kategorie ein anderes sein kann.

**Ein Nachrichtenkanal, offen im Code.** Die Prüfung eines Elements lässt genau drei Nachrichten an die Seite zu, Anmelden, Stand senden und „es gibt offene Änderungen“, im Wortlaut der [Beschreibung des Kanals](../plugins/abgabe-aus-elementen.md). Für alles andere gilt die Prüfung aus E22 unverändert. Sie ist hier nicht vollständig: Über Umwege wie `self.parent`, einen Zweitnamen oder `window['parent']` kommt ein Element auch heute an der Prüfung vorbei zu einer Nachricht. Mehr als Nachrichten erreicht es damit nicht, weil die Abschottung den Zugriff auf die Seite verhindert. Eine Nachricht verlässt die Abschottung nicht: Der Browser stellt sie zu, und ohne Baustein hört auf diesen Kanal niemand.

**Der Stand steht als Online-Text in der Abgabe**, ein lesbarer Satz und darunter `<pre>MOOCP-STAND:1:Prüfsumme:Base64</pre>`. Base64 übersteht Moodles Bereinigung und Textfilter. Die Prüfsumme (CRC-32) erkennt einen beschädigten Stand; vor absichtlichem Ändern schützt sie nicht, und das könnte auch keine andere, weil Skript und Verfahren für alle lesbar sind.

**Einfügen und Tauschen ist ein Werkzeug ohne Code in der Hand der KI.** `abgabebaustein_setzen` bekommt nur die Aufgabe. Es liest die Beschreibung selbst, findet den Baustein an seinen Marken und schreibt die aktuelle Version. Findet es beim Tauschen keinen, mehrere oder unvollständige Marken, oder einen neueren, als diese moocp-Version kennt, ändert es nichts. Die feste Begründung in der Codewarnung kann keinen anderen Code tragen: Bringt der neue Text irgendeinen weiteren Befund mit, bricht das Werkzeug ab.

**Alle Aufgaben eines Kurses in einem Zug.** `abgabebausteine_im_kurs_tauschen` bekommt nur den Kurs, sucht die Aufgaben mit Baustein, meldet je Aufgabe Version, Stand und Befunde und tauscht veraltete. Gegen die Sammlung spricht, dass jede Aufgabe ihr eigenes Formular, ihre Einstellungen und ihre Zustimmung hat. Formular und Einstellungen bleiben je Aufgabe: eigenes Lesen, eigene Prüfung, eigenes Zurücklesen; ein Fehler bei einer wird für sie gemeldet, hält die anderen nicht auf und nimmt nichts zurück. Gebündelt ist allein die Zustimmung, und das trägt nur, weil der Inhalt nicht wählbar ist: Jede Aufgabe bekommt Zeichen für Zeichen denselben gelieferten Text, dazu die festen Einstellungen. Codewarnung und Freigabe nennen jede betroffene Aufgabe beim Namen. Die Einstellungen, die dabei mitgesetzt werden, stehen je Aufgabe im Bericht und in den Zeilen der Codewarnung, dem einzigen Dialog, den jede Freigabestufe zeigt. Antwortet Moodle nicht, ist die Sitzung weg oder lehnt die Lehrkraft die Übergabe im Browser ab, hört der Stapel auf, statt bei jeder weiteren Aufgabe zu warten oder zu fragen. Ein Ausgang „unklar“ sperrt nur diese Aufgabe, beendet den Stapel aber ebenfalls: Läuft das Speichern in die Zeitgrenze, während Lesen noch geht, wartete sonst jede weitere Aufgabe und bliebe gesperrt zurück. Getauscht wird nur ein unveränderter älterer Baustein; ein veränderter oder mehrfacher kann jemandes Arbeit sein und wird einzeln entschieden. Die Grenze von `aendern_mehrere` auf einen Abschnitt gilt hier nicht: Sie hält Inhalte der KI überschaubar, und hier schreibt die KI keinen. Ein eigenes Werkzeug statt eines weiteren Parameters von `abgabebaustein_setzen`, dessen Pflichtangaben (Aufgabe, Name, Aktion) sonst alle wahlweise wären.

**Ein fehlender Baustein fällt auf.** Ein Element, das den Kanal benutzt, zeigt ohne Baustein einfach keinen Knopf. Liest, ändert oder legt moocp eine solche Aufgabe an (`aktivitaet_lesen`, `aendern`, `aendern_mehrere`, `aktivitaet_anlegen`), sagt die Antwort das und nennt `abgabebaustein_setzen`, nach einem Schreiben nur, wenn wirklich geschrieben wurde; eingefügt wird er deshalb nie von selbst.

**Die Einstellungen der Aufgabe gehören dazu.** Ohne die Abgabetaste wäre Speichern schon die endgültige Abgabe; Zeitbegrenzung und Wortgrenze passen nicht zum Ablauf. Das Werkzeug setzt sie im selben Schreibvorgang oder lehnt mit Grund ab. Die Gruppenabgabe bleibt, wie die Lehrkraft sie gesetzt hat: Die Gruppe hat eine Abgabe, und der Baustein liest und trägt deren Stand ein. Arbeiten mehrere gleichzeitig, gilt der zuletzt gespeicherte Stand; das sagt die Antwort des Werkzeugs, und das Urteil bleibt bei der Lehrkraft. Moodle schreibt die Abgabetaste nach den ersten Abgaben fest; das Formular zeigt ihren Wert weiter, aber ändern lässt er sich nicht mehr. Passt er nicht, nennt die Ablehnung diese Ursache.

**Dieselbe Regel gilt für jedes Schreiben an einer Aufgabe mit Baustein**, auch für `aendern` und `aktivitaet_anlegen`: Wird die Beschreibung oder eine Einstellung geschrieben, müssen die Einstellungen passen, und genau ein Element der Beschreibung gibt ab. Sonst lehnt moocp ab. Wer den Baustein herausnimmt, ist frei.

## Risiken

- **Ein Skript in der Sitzung aller Besucher** ist der Kern der Entscheidung, siehe die Auflagen. Lehrkräften zeigt Moodle weder das Formular noch die eigene Statustabelle; dort tut der Baustein nichts.
- **Das Element kennt den Stand der angemeldeten Person.** Es bekommt nur diesen einen Text, könnte ihn aber hinausschicken, indem es seinen eigenen Rahmen auf eine fremde Adresse lenkt. Dagegen stehen die Prüfung fremder Adressen und die Freigabe der Elementdatei, nicht die Abschottung.
- **Gemeinsam benutzte Rechner.** Ein eingetragener, nicht gespeicherter Stand bleibt im Tab, bis die Person die Aufgabenseite öffnet oder den Tab schließt. Meldet sich im selben Tab jemand anderes an, löscht ihn der Baustein beim nächsten Besuch einer Aufgabe mit Baustein; bis dahin liegt er lesbar im Tab.
- **Nicht gespeichert ist verloren.** Wer die Seite „Abgabe bearbeiten“ verlässt, ohne zu speichern, und zur Aufgabe zurückkehrt, findet dort den zuletzt gespeicherten Stand. Der Hinweis am Speichern-Knopf sagt, dass noch nicht gespeichert ist. Vor dem Verlassen fragt der Browser nur bei Änderungen, die das Element meldet und die noch nicht eingetragen sind, nicht bei einem eingetragenen, ungespeicherten Stand.
- **Entwurfsspeicher von TinyMCE.** Der Editor stellt eigene Entwürfe wieder her und könnte den eingetragenen Stand ersetzen. Das ist bei der Abnahme auszuprobieren; bis dahin fängt es nur die Prüfung nach wenigen Sekunden ab.
- **Kein Vertrag mit Moodle.** Feldnamen und Klassen können sich ändern. Der schlimmste Fall ist der Weg von Hand, mit einer sichtbaren Warnung.
- **Das Rücklesen sieht nur den gespeicherten Text.** Entfernt eine Instanz Skripte erst beim Anzeigen, bestätigt das Werkzeug den Baustein, und im Unterricht fehlt der Knopf. moocp ruft die Aufgabenseite dafür nicht auf, weil dort Abgaben stehen können (A1).
- **Der Moodle-Editor** kann das Skript beim Speichern einfassen oder verändern. Dann ist es freier Code; der Tausch stellt es wieder her.
- **Filter vor manchen Instanzen** weisen Formulare mit `<script>` ab. Diese Schutzmaßnahme umgeht moocp nie (E22).

## Nicht enthalten

- Den Baustein in den Warnungen beim Wiederherstellen und Übertragen beim Namen nennen. Dort ist er weiter Code im Text und braucht eine Codeausnahme.
- Die Browsertests des Skripts laufen nicht in der automatischen Prüfung, weil dort kein Browser angegeben ist (`MOOCP_BROWSER_PIPE`). Wer das Skript ändert, lässt sie von Hand laufen.

## Verworfen

- **Den Stand in der Einzelansicht einer Abgabe für Lehrkräfte ins Element laden:** Dort stünden Abgaben anderer Personen in einem Element, und der Baustein läse mehr als den eigenen Stand. Lehrkräfte kopieren den Text und laden ihn im Element.
- **Ein eigener Abgeben-Knopf des Bausteins auf der Seite:** nicht nötig, weil ein Klick im Rahmen für die Seite mitzählt. Er stünde getrennt vom Element und bräuchte dessen Stand auf Nachfrage.
- **Den nicht gespeicherten Stand auch auf der Aufgabenseite zeigen:** Dann stünde im Element ein anderer Stand, als Moodle abgibt.
- **`allow-same-origin` für den Rahmen:** gäbe der ganzen Elementdatei die Sitzung.
- **Das Formular im Hintergrund senden:** umginge, was die Lernenden sehen, und hinge an weiteren Interna.
- **Abgabe als Datei:** bräuchte mehr Interna und zum Wiederherstellen eine zweite Anfrage.
- **Ein Moodle-Plugin** auf dem Server ([E23](0023-kein-moodle-plugin.md)).
- **Der Baustein ohne Codewarnung**, weil moocp ihn liefert: Er läuft in der Sitzung anderer, und das entscheidet die Lehrkraft.
- **Den Baustein am Marker allein erkennen:** Dann trüge der Name fremden Code.
- **Bausteine von Plugins:** Welcher Code so heißen darf, muss in moocp selbst stehen.
- **Die Moodle-Version anders ermitteln:** `M.cfg` nennt sie nicht (nur Revisionsnummern der Caches); `core_webservice_get_site_info` darf eine Browsersitzung nicht aufrufen, `tool_mobile_get_public_config` nennt sie nicht; Adminbereich, eine eigens erstellte Sicherung und statische Dateien von Moodle wären ein neuer Zugriff für einen Hinweistext.
- **Beliebige Nachrichten an die Seite zulassen:** Die Prüfung könnte dann nicht mehr sagen, was ein Element mit der Seite austauscht.
- **SHA-256 statt CRC-32:** legte einen Schutz nahe, den es nicht gibt, und der Browser bietet es nur in gesicherten Seiten und nur asynchron.
