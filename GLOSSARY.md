# moocp

Begriffe für die Arbeit an Moodle-Kursen sowie deren Sicherung und Wiederherstellung.

Jeder Begriff nennt unter _Englisch_ das Wort, das in Issues, Pull Requests und Commits gilt; dort wird englisch geschrieben ([CONTRIBUTING.md](CONTRIBUTING.md)).

- [Sprache](#sprache)
- [Werkzeuge, Freigabe und Einrichtung](#werkzeuge-freigabe-und-einrichtung)
- [Versionen und Updates](#versionen-und-updates)

## Sprache

**Aktivität**:
Ein konkretes Element in einem Moodle-Kurs, etwa eine bestimmte Textseite, Aufgabe oder ein Test.
_Englisch_: activity

**Aktivitätsart**:
Die Art einer Aktivität, etwa Textseite, Aufgabe oder Test.
_Englisch_: activity type
_Vermeiden_: Aktivitätstyp

**Artbeschreibung**:
Die Angaben zu einer unterstützten Aktivitätsart: was moocp an ihr lesen, anlegen und ändern kann und was eine Änderung bewirkt. Eine Aktivitätsart ohne Artbeschreibung heißt unbekannt ([E50](docs/adr/0050-umfang-je-aktivitaetsart.md)).
_Englisch_: activity type description
_Nicht zu verwechseln mit_: der Beschreibung einer Aktivität (ihr Text in Moodle).

**Wegwerfkennwort**:
Ein Kennwort, das die Lehrkraft den Lernenden selbst nennt, damit sie in eine Aktivität hinein- oder wieder herauskommen, etwa bei Test, Lektion oder Safe Exam Browser. Es ist nicht geheim; die KI darf es kennen ([E49](docs/adr/0049-wegwerfkennwoerter.md)).
_Englisch_: throwaway password
_Nicht zu verwechseln mit_: den Zugangsdaten eines Moodle-Kontos.

**Unterkurs**:
Eine Aktivität, die von einem Kurs in einen anderen, eigenständigen Kurs führt, den Zielkurs.
_Englisch_: subcourse
_Nicht zu verwechseln mit_: Unterabschnitt (ein Abschnitt innerhalb eines Abschnitts desselben Kurses).

**Gruppierung**:
Eine benannte Zusammenstellung von Gruppen eines Kurses. Eine Aktivität kann auf eine Gruppierung beschränkt sein. Sicherungen ohne Nutzerdaten enthalten weder Gruppen noch Gruppierungen; die App liest nur Namen, nie Mitglieder.
_Englisch_: grouping

**Gruppenwahl**:
Eine Moodle-Aktivität (`choicegroup`), über die Lernende einer der angebotenen Kursgruppen beitreten können. Die Einstellungen regeln, ob mehrere Gruppen gewählt werden dürfen und ob Obergrenzen gelten.
_Englisch_: group choice

**Wahloption**:
Eine Kursgruppe, die in einer Gruppenwahl zur Wahl steht, mit ihrem gespeicherten Wert für die Obergrenze.
_Englisch_: choice option

**Schutzdienst**:
Ein Dienst vor einer Moodle-Instanz (etwa Cloudflare), der Anfragen prüft oder abweist, bevor Moodle sie sieht. Er verlangt eine Prüfung, die nur ein Mensch im Browser besteht, oder weist die Anfrage gleich ab. Die App umgeht ihn nie.
_Englisch_: protection service

**Übergabe**:
Hält ein Schutzdienst das Speichern an, speichert die Lehrkraft selbst im Browser; die App führt sie durch die Schritte und liest danach zurück, ob Moodle den Stand zeigt. Keine Freigabe: Sie kommt auf jeder Stufe.
_Englisch_: handover

**Sichern**:
Ausgewählte Kursinhalte über Moodles Sicherungsfunktion in eine Sicherungsdatei ausgeben. „Exportieren“ ist dafür eine verständliche Formulierung im Gespräch.
_Englisch_: back up

**Sicherungsdatei**:
Eine von Moodle erzeugte `.mbz`-Datei mit den ausgewählten Kursinhalten. Sie kann aufbewahrt und unabhängig von ihrer Erstellung wiederhergestellt werden.
_Englisch_: backup file
_Vermeiden_: Aktivitäts-XML als Bezeichnung für eine vollständige Sicherungsdatei

**Sicherungsordner**:
Der dauerhafte Ordner der App für Sicherungsdateien, außerhalb des Arbeitsordners. Die App leert ihn nicht.
_Englisch_: backup folder
_Nicht zu verwechseln mit_: Arbeitsordner.

**Wiederherstellen**:
Inhalte einer Sicherungsdatei über Moodles Wiederherstellungsfunktion in einen neuen oder bestehenden Kurs übernehmen. „Importieren“ ist dafür eine verständliche Formulierung im Gespräch.
_Englisch_: restore

**Kursimport**:
Moodles gesonderte Übernahme von Inhalten aus einem anderen Kurs derselben Instanz.
_Englisch_: course import
_Vermeiden_: Kursimport als Bezeichnung für die Wiederherstellung einer Datei aus einer anderen Instanz

**Unterrichtsverteilung**:
Die Übertragung bereitgestellter Unterrichtsinhalte aus einem Quellkurs in einen oder mehrere Durchführungskurse. Die Lehrkraft erstellt die Inhalte zentral; sie selbst oder andere Lehrkräfte führen den Unterricht damit durch.
_Englisch_: content distribution

**Quellkurs**:
Der Kurs, aus dem die ausgewählten Unterrichtsinhalte gesichert werden.
_Englisch_: source course

**Durchführungskurs**:
Ein Zielkurs, in dem bereitgestellte Unterrichtsinhalte mit einer Lerngruppe genutzt werden. Zu einem Quellkurs können mehrere Durchführungskurse auf derselben Zielinstanz gehören.
_Englisch_: delivery course

**Textfilter**:
Moodles Umformung von Text beim Anzeigen, etwa Formelsatz (MathJax) oder Verlinkung von Glossarbegriffen. Je Kurs und je Aktivität steht ein Filter auf An, Aus oder Standard (von oben übernommen).
_Englisch_: text filter
_Vermeiden_: Plugin als Bezeichnung für einen Textfilter

**Kursblock**:
Ein Kasten neben den Inhalten eines Kurses, den Moodle oder ein Plugin füllt; er erscheint je nach Einstellung nur auf der Kursseite oder auf allen Seiten des Kurses. Die App kennt bisher nur den Block „Abschlussfortschritt“.
_Englisch_: course block

**Notenstufen**:
Die Einrichtung eines Kurses, die Prozentbereichen Bezeichnungen zuordnet. Ein Kurs hat eigene Stufen oder übernimmt den Standard der Website.
_Englisch_: grade letters

**Kursbadge**:
Eine Auszeichnung, die zu einem Kurs gehört, mit Kriterien, bei deren Erfüllung Moodle sie verleiht. Website-Badges gehören nicht dazu. Die App erfährt zu Verleihungen nur, ob es welche gab.
_Englisch_: course badge
_Vermeiden_: Abzeichen

## Werkzeuge, Freigabe und Einrichtung

**MCP-Server**
Der Dienst, den die App selbst anbietet: je Instanzprofil ein Kanal, den nur das eigene Benutzerkonto auf dem Rechner öffnen kann. KI-Werkzeuge erreichen ihn über die Brücke.
_Englisch_: MCP server
_Nicht zu verwechseln mit_: Brücke.

**Brücke**
Ein kleines Zusatzprogramm, das jedes KI-Werkzeug als lokalen Befehl startet (`moocp-bruecke --profil <MCP-Name>`). Es nimmt die Aufrufe entgegen, prüft den Kanal und die Gegenseite und reicht die Aufrufe an den MCP-Server weiter.
_Englisch_: bridge
_Nicht zu verwechseln mit_: MCP-Server.

**KI-Werkzeug**
Ein Programm, das die Werkzeuge der App für eine KI nutzbar macht; welche KI-Werkzeuge unterstützt werden, regelt [E21](docs/adr/0021-drei-ki-werkzeuge.md).
_Englisch_: AI tool

**Freigabe**
Der Dialog in der App, in dem die Lehrkraft einen Schreibvorgang in Moodle bestätigt. Wie viele Freigaben kommen, stellt die Lehrkraft ein. Auch ein Plugin kann um eine Freigabe bitten; Titel und Beschreibung stammen dann vom Plugin, alle Regeln einer Freigabe gelten.
_Englisch_: approval
_Nicht zu verwechseln mit_: Bestätigungen (die Einstellung, die bestimmt, wie oft der Dialog erscheint).

**Sammelfreigabe (eines Plugins)**
Eine einzige Freigabe, mit der ein Plugin mehrere Schreibvorgänge über Zusatzadressen vorlegt (`/v1/moodle/zusatz/sammelfreigabe`, [E45](docs/adr/0045-sammelfreigabe.md)): ein Dialog mit einer Zeile je Vorgang, aber je Vorgang eine eigene Kennung.
_Englisch_: collective approval
_Nicht zu verwechseln mit_: der Sammelfreigabe der eingebauten Werkzeuge, die einen Schreibvorgang über mehrere Objekte (etwa einen Abschnitt samt Unterabschnitten) auf einmal freigibt.

**Bestätigungen**
Das Feld in der Titelzeile der App, in dem die Lehrkraft die Stufe der Freigaben einstellt: „alle", „mittel" (Voreinstellung) oder „keine".
_Englisch_: approval level
_Nicht zu verwechseln mit_: Freigabe (der einzelne Dialog).

**Schreibvorgang**
Der Ablauf, den ein einzelnes Schreiben in Moodle durchläuft, von der Namensprüfung bis zur Antwort an die KI: Freigabe, erneutes Lesen, Senden, Einordnen eines Fehlers und Zurücklesen. Bleibt der Ausgang unklar, sperrt er weitere Änderungen am selben Objekt.
_Englisch_: write operation
_Nicht zu verwechseln mit_: Freigabe (nur die Entscheidung der Lehrkraft darin).

**Rückfrage**
Eine Klärung vor dem Schreiben, wenn der Auftrag unklar ist (Ziel unklar, Wiederherstellung in einen bestehenden Kurs, Dateien mit möglichen Nutzerdaten, eine fehlende Gruppierung). Sie kommt auf jeder Stufe und ist keine Freigabe.
_Englisch_: clarification
_Nicht zu verwechseln mit_: Freigabe.

**Instanzprofil**
Eine angebundene Moodle-Instanz mit eigenem Anzeigenamen, Instanzadresse, MCP-Server samt Kanal, Anmeldung und Freigabestufe. Das Standardprofil heißt „Moodle"; weitere Profile tragen eigene Namen und sind erst ab dem zweiten in der Oberfläche zu sehen.
_Englisch_: instance profile

**Instanzadresse**
Die Basis-URI einer Moodle-Instanz im Sinn von RFC 3986: Schema (`https`), Authority (Rechner und Port, ohne Benutzerkennung) und Pfad, etwa `https://moodle.schule.example/schule`. Der Pfad gehört immer dazu; liegt Moodle auf der Wurzel des Rechners, ist er leer (`https://moodle.schule.example`). Query und Fragment gibt es nicht. Jedes Instanzprofil hat genau eine; bei jeder Anmeldung, mit Passwort wie über die Moodle-Seite, ist es die eingegebene Adresse ohne ein `/login` oder `/login/index.php` am Ende. Was nicht unter ihr liegt, ist fremd, auch auf demselben Rechner. Ein gespeichertes Passwort gehört zu genau einer Instanzadresse und geht nur dorthin.
_Englisch_: instance address (base URI: scheme, authority, path)
_Vermeiden_: Herkunft, Bindung; wwwroot für die Adresse eines Profils
_Nicht zu verwechseln mit_: der eingegebenen Adresse eines Instanzprofils (sie kann auf eine Seite unter der Instanzadresse zeigen, und die App liest sie bei der Anmeldung nur um die festen Anmeldeadressen bereinigt).

**Basispfad**
Der Pfad der Instanzadresse, etwa `/schule`; leer, wenn Moodle auf der Wurzel liegt. Er ist ein gewöhnlicher Bestandteil der Basis-URI, kein Sonderfall. Er steht nur vor den Adressen, die hinausgehen, nie in einer Regel der Listen.
_Englisch_: base path (path der Basis-URI)
_Vermeiden_: Unterverzeichnis, Präfix

**Moodle-Pfad**
Pfad samt Query, so wie Moodle seine Skripte nennt, mit „/“ am Anfang (`/login/index.php`, `/course/view.php?id=12`). Die App hängt ihn an den Basispfad der Instanzadresse an (`/schule` + `/login/index.php`). Sie löst ihn nicht als Referenz nach RFC 3986, Abschnitt 5, auf: Dort ersetzte ein Pfad mit „/“ am Anfang den Pfad der Basis-URI, und der Basispfad ginge verloren. Sperrliste, Positivliste, Protokoll und Plugins sehen nur Moodle-Pfade.
_Englisch_: Moodle path
_Nicht zu verwechseln mit_: Instanzadresse (mit Schema, Authority und Basispfad).

**wwwroot**
Moodles Konfigurationswert `$CFG->wwwroot`, in der Anmeldeseite als `M.cfg.wwwroot`. Die App liest ihn bei keiner Anmeldung; die Instanzadresse ist die eingegebene. Im Projekt nur für diesen Wert verwenden.
_Nicht zu verwechseln mit_: `$CFG->dirroot` (der Pfad auf der Festplatte des Servers). `wwwroot` ist die Webadresse der Instanz.
_Englisch_: wwwroot

**Arbeitsordner**
Der feste Ordner der App, in dem gelesene Kursinhalte, Bildschirmfotos und Entwürfe liegen. Die App leert ihn beim Start und beim Beenden.
_Englisch_: working folder
_Nicht zu verwechseln mit_: Arbeitsbereich (der Abschnitt oder die Seite, an der die KI gerade arbeitet).

**Arbeitsbereich**
Was die Lehrkraft zuletzt genannt hat, innerhalb des Kurses: ein Abschnitt, eine Lernsituation oder eine einzelne Seite.
_Englisch_: working area
_Nicht zu verwechseln mit_: Arbeitsordner.

**Sperrliste**
Die Liste im Code, die Adressen und Inhalte mit personenbezogenen Daten von jedem Zugriff ausschließt, auch wenn eine Positivregel sie erfasst.
_Englisch_: block-list
_Nicht zu verwechseln mit_: Positivliste.

**Positivliste**
Die Liste im Code, die festlegt, welche Moodle-Adressen die App überhaupt anfragen darf. Sie ist die eigentliche Grenze für den Zugriff auf Moodle.
_Englisch_: allow-list
_Nicht zu verwechseln mit_: Sperrliste.

**Lesender Teil der Positivliste**
Die Regeln der Positivliste, die eine Seite oder Datei zeigen, ohne in Moodle etwas zu ändern, und kein Schritt eines Schreibvorgangs sind. Nur sie gelten für ein Plugin, das Moodle über die Adresse der App liest. Schreiben kann ein Plugin, was die Positivliste erlaubt, nur über die eingebauten Werkzeuge; was darüber hinausgeht, nur über eine Zusatzadresse der Art „schreiben“, mit einer Freigabe nach der Freigabestufe.
_Englisch_: read-only part of the allow-list
_Nicht zu verwechseln mit_: Zusatzadresse (geht über die Positivliste hinaus und braucht die Zustimmung der Lehrkraft).

**Mitgelieferte Personendaten**
Personenbezogene Angaben, die ein zulässiger Moodle-Dienst technisch unvermeidbar zusammen mit einem Inhalt oder einer Rückleseantwort mitliefert. Die App kapselt sie im Code (verwirft sie an der Transportgrenze oder bereinigt sie ausschließlich app-intern nach eigener ADR); sie erreichen nie die KI, kein Protokoll und keine für die KI lesbare Datei ([E3](docs/adr/0003-sperrliste-und-positivliste.md)).
_Englisch_: incidental personal data
_Nicht zu verwechseln mit_: Zusatzadresse (ein bewusster Zugriff eines Plugins mit Zustimmung der Lehrkraft).

**Protokoll**
Der Verlauf in der App, in dem jede Anfrage an Moodle mit Methode, Pfad und Status steht, ohne Formularwerte und ohne Zugangsdaten.
_Englisch_: log

**Bildschirmfoto**
Eine Aufnahme nur des Inhalts einer Seite, wie sie im Browser aussieht, als Bilddatei im Arbeitsordner. Jedes Bild braucht eine eigene Freigabe.
_Englisch_: screenshot
_Nicht zu verwechseln mit_: einem Bildschirmfoto des ganzen Rechners oder der App.

**Gesteuerter Browser**
Ein Browser, den die App selbst mit einem Wegwerf-Profil startet, fernsteuert und danach samt Profil wieder beseitigt, für Bildschirmfotos und für die SSO-Anmeldung. Die Browserart (etwa Edge, Chrome, Chromium) bestimmt Programm, Schalter und Protokoll der Fernsteuerung.
_Englisch_: controlled browser
_Nicht zu verwechseln mit_: dem Browser, in dem die Lehrkraft sonst arbeitet, oder einem, den ein KI-Werkzeug mitbringt.

**Einrichtung**
Der Vorgang, mit dem die App die KI-Werkzeuge für Moodle einrichtet: Verbindung und Skills. Er läuft beim Start, wenn etwas fehlt, und lässt sich über die Titelzeile erneut öffnen.
_Englisch_: setup
_Nicht zu verwechseln mit_: Anmeldung (bei Moodle).

**Skill**
Ein Paket aus Anleitungen und Regeln, das ein KI-Werkzeug bei Bedarf lädt. Die App bringt die allgemeinen Skills `moodle` und `moodle-fragen` mit, dazu Skills nach Bundesland, Schulform oder beidem wie `bbs-niedersachsen`.
_Englisch_: skill
_Nicht zu verwechseln mit_: Werkzeug (eine Funktion der App, die die KI aufruft).

**Bundesland und Schulform**
Die Antwort der Lehrkraft, nach der sich richtet, welche Skills sie bekommt: ein Bundesland und eine oder mehrere Schulformen, auch „fehlt“.
_Englisch_: federal state, school type
_Vermeiden_: Schulart, wählbarer Skill.

**Gemerkte Angaben**
Was moocp sich über die Lehrkraft merkt, über alle Kurse und Instanzprofile: Fächer, Bildungsgänge oder Berufe, die übliche Arbeitsweise und Operatorenlisten, nur auf dem Rechner und nur mit Zustimmung zum Merken ([E54](docs/adr/0054-angaben-der-lehrkraft-merken.md)). Nie Namen, Lernende, einzelne Klassen oder Klassenstufen.
_Englisch_: teacher memory
_Nicht zu verwechseln mit_: dem Steckbrief eines Kurses (steht im Kurs und gilt nur dort).

**Zustimmung zum Merken**
Die Antwort der Lehrkraft, ob moocp sich Angaben merken darf: ungefragt, ja oder nein.
_Englisch_: memory consent
_Nicht zu verwechseln mit_: Zustimmung (zu einem Plugin).

**Operatorenliste**
Die Liste, die für ein Fach festlegt, was ein Operator wie „nennen“ oder „erläutern“ verlangt und zu welchem Anforderungsbereich er gehört. Sie kommt von der Lehrkraft; moocp liefert keine mit.
_Englisch_: operator list

**Werkzeug**
Eine Funktion der App, die ein KI-Werkzeug über den MCP-Server aufruft, etwa zum Lesen oder Ändern eines Kurses.
_Englisch_: tool
_Nicht zu verwechseln mit_: Skill.

**Plugin**
Eine zusätzlich installierbare Erweiterung der App aus einem eigenen Projekt, die eigene Werkzeuge und Skills mitbringt, mit eigenem Programm oder ohne (dann nur Skills). Die App nutzt ein Plugin erst, nachdem die Lehrkraft genau diesem Stand zugestimmt hat (Zustimmung).
_Englisch_: plugin
_Nicht zu verwechseln mit_: Moodle-Plugin (eine Erweiterung der Moodle-Instanz; die App setzt keines voraus).
_Vermeiden_: internes Plugin, Modul als Bezeichnung für Teile der App selbst; „Plugin“ allein, wo auch ein Moodle-Plugin gemeint sein kann (dann „moocp-Plugin“ oder „Moodle-Plugin“)

**Zustimmung**
Das Annehmen eines Plugins durch die Lehrkraft, für seine Rechte und einen Stand der Dateien (ein von der App geprüftes Update ohne neue Rechte übernimmt sie), mit der Wahl der Instanzprofile, in denen es eingeschaltet ist. Eine Zustimmung gibt nur die Lehrkraft in der App.
_Englisch_: consent
_Nicht zu verwechseln mit_: Freigabe (nur der Schreibvorgang in Moodle).
_Vermeiden_: Freigabe für ein Plugin, Installieren für das Annehmen

**Entwicklungs-Plugin**
Ein Plugin, das sein Entwickler selbst gestartet hat und das die App mit `--plugin-entwicklung <Ordner>` anhängt, statt es zu starten. Statt einer Zustimmung fragt bei jedem Start der App ein eigener Dialog; die Antwort wird nicht gespeichert.
_Englisch_: development plugin
_Nicht zu verwechseln mit_: ein installiertes Plugin, dem die Lehrkraft zugestimmt hat.

**Beschreibungsdatei**
Die Datei `plugin.json` im Ordner eines Plugins: Name, Kurzname, Version, Zusatzadressen und weitere Angaben, die die App vor jeder Zustimmung liest, ohne Code des Plugins auszuführen.
_Englisch_: plugin manifest

**Zusatzadresse**
Eine Seite der Moodle-Instanz, die ein Plugin über die Sperrliste der App hinaus braucht: ein Adressmuster, die Angabe „lesen“ oder „schreiben“ und ein Grund in einem Satz. Die Lehrkraft stimmt der Liste mit dem Plugin zu. Sie hebt die Sperrliste nur für dieses Plugin auf; über eine Zusatzadresse mit „schreiben“ schreibt es nur mit einer Freigabe nach der Freigabestufe (im Adminbereich immer gefragt), über eine mit „lesen“ liest ein Plugin mit Weg zur KI nur in einem Lauf.
_Englisch_: additional address

**Lauf**
Die Zeit, in der ein Plugin während eines Aufrufs, einer Aktion oder einer Plugin-Sitzung über seine Zusatzadressen mit „lesen“ liest oder herunterlädt, angemeldet mit der Aktivität, um die es geht. Die App ermittelt den Kurs selbst, lädt die Namen seiner Teilnehmenden für die Datenschutzprüfung und lehnt jede Anfrage ab, die nicht zu Kurs und Aktivität passt. Er endet mit seinem Beenden oder spätestens mit dem Kontext, in dem er begann, und löscht dann, was er in den Ordner für Downloads geladen hat; die Namen bleiben gesperrt, bis die App endet.
_Englisch_: plugin run
_Nicht zu verwechseln mit_: der Aufruf eines Werkzeugs (ein Lauf liegt in einem Aufruf, einer Aktion oder einer Plugin-Sitzung, je höchstens einer zugleich).

**Ordner für Downloads**
Der Ordner im Temp-Verzeichnis, in den die App legt, was ein Plugin in einem Lauf über eine Zusatzadresse herunterlädt, je Plugin und Instanzprofil getrennt. Die App leert ihn beim Start und beim Beenden; sein Pfad geht nie an die KI und steht in keinem Protokoll.
_Englisch_: downloads folder
_Nicht zu verwechseln mit_: Arbeitsordner (dort liest die KI) und dem Unterordner `plugin-<Kurzname>` darin.

**Adresse der App (für Plugins)**
Die lokale Adresse, unter der ein Plugin die App erreicht, getrennt vom MCP-Server der KI-Werkzeuge: Protokollzeile, Arbeitsordner, eingebaute Werkzeuge, Dialoge, Freigaben, Lesen in Moodle und Schreiben über eine Zusatzadresse. Das Plugin meldet sich mit seinem Schlüssel an und nennt, wo die Funktion es verlangt, das Token des Aufrufs, der Aktion oder der Plugin-Sitzung, in der es gerade arbeitet.
_Englisch_: app endpoint (for plugins)
_Nicht zu verwechseln mit_: Zusatzadresse (eine Seite der Moodle-Instanz).
_Vermeiden_: Host-Schnittstelle, Callback-Server

**Dialog eines Plugins**
Ein Dialog, den ein Plugin über die Adresse der App beschreibt und die App zeigt, mit dem Plugin als Absender: Auswahl, Eingabe, Ordner- oder Dateiwahl, Hinweis. Er liefert die Antwort oder „abgebrochen“.
_Englisch_: plugin dialog
_Nicht zu verwechseln mit_: Freigabe (bestätigt einen Schreibvorgang; ein Dialog eines Plugins tut das nie).
_Nicht zu verwechseln mit_: eigenes Fenster eines Plugins (ein Programm des Plugins, das die App weder zeigt noch kennt).

**Aufruf-Token**
Ein zufälliges Geheimnis, das die App einem Plugin bei jedem Aufruf eines seiner Werkzeuge und bei jeder Aktion mitgibt. Es wählt das Instanzprofil und gilt an der Adresse der App nur für dieses Plugin und nur, solange der Aufruf läuft.
_Englisch_: call token
_Nicht zu verwechseln mit_: Schlüssel (gilt für das Plugin, solange sein Programm läuft).

**Kennung einer Freigabe**
Ein zufälliges Geheimnis, das ein Plugin bekommt, wenn ein Schreibvorgang über eine seiner Zusatzadressen freigegeben ist, durch die Lehrkraft oder weil ihre Freigabestufe nicht fragt. Es gilt für genau diesen Schreibvorgang (Methode, Adresse mit Parametern, Formularfelder), einmal und nur im selben Aufruf, derselben Aktion oder derselben Plugin-Sitzung.
_Englisch_: approval token
_Nicht zu verwechseln mit_: Aufruf-Token (gilt für alles, was das Plugin während eines Aufrufs tut), Kennung eines Instanzprofils.

**Datenschutzwarnung**
Das Fenster, das die App zeigt, wenn eine Antwort eines Plugins an die KI ein Wort enthält, das der Name einer Person sein könnte, oder den Pfad eines Ordners, in dem Daten von Personen liegen können. Es zeigt Plugin, Werkzeug, Herkunft und jeden Treffer in seiner Umgebung; die Lehrkraft entscheidet einmal für diese Antwort. Nichts wird gemerkt.
_Englisch_: privacy warning
_Nicht zu verwechseln mit_: Freigabe (sie betrifft einen Schreibvorgang in Moodle), Sperrliste (sperrt Adressen in Moodle).
_Vermeiden_: Namensfilter, Schwärzen (geschwärzt wird nichts)

**Datenschutzsperre**
Das Ergebnis, wenn die Lehrkraft in der Datenschutzwarnung „Sperren“ wählt oder nicht entscheidet: Die Antwort geht nicht an die KI, auch nicht in Teilen; die KI erfährt nur, dass gesperrt wurde. Wählt die Lehrkraft „Kein Name – trotzdem an die KI geben“, gibt es keine Datenschutzsperre. Ohne Rückfrage gilt sie auch für den Aufruf eines eingebauten Werkzeugs und eine Anfrage an Moodle, in denen ein Treffer steht (Antwort 422), und für eine Protokollzeile eines Plugins (Platzhalter).
_Englisch_: privacy block

**Skript-Vorlage**
Fester Programmcode eines Plugins mit Platzhaltern. Die Lehrkraft sieht ihn beim Zulassen des Plugins; danach setzt die App ihn auf Wunsch der KI mit deren Werten in eine Aktivität, ohne Codewarnung, mit einem Hinweis bei jedem Einbau (E51).
_Englisch_: script template
_Nicht zu verwechseln mit_: Element (abgeschottet, von der KI geschrieben), Snippet (im Moodle-Editor von der Administration angelegt).

**Codeausnahme**
Die Bitte eines Werkzeugs oder Plugins, eine Regel für Code und Elemente für genau einen Vorgang nicht anzuwenden, mit Begründung (Parameter `code_ausnahme`). Ohne sie bricht ein Schreibvorgang mit Code an der Abschottung vorbei ab; mit ihr fragt die App die Lehrkraft in der Codewarnung. Sie gilt nur für diesen einen Aufruf, nichts wird gemerkt.
_Englisch_: code exception
_Nicht zu verwechseln mit_: Freigabestufe (sie regelt, wie oft die Lehrkraft Änderungen bestätigt).
_Vermeiden_: Override, Ausnahmeliste, Whitelist

**Abgabebaustein**
Das kleine, feste Skript von moocp in der Beschreibung einer Aufgabe, das den Stand eines interaktiven Elements in das Abgabefeld einträgt und den gespeicherten Stand der angemeldeten Person zurückgibt. Gespeichert und abgegeben wird mit den Knöpfen von Moodle. Jede gelieferte Version trägt eine Nummer. Zur Erprobung eingebaut, die Entscheidung steht noch aus ([E52](docs/adr/0052-abgabebaustein.md)).
_Englisch_: submission block
_Nicht zu verwechseln mit_: Codeausnahme (die Zustimmung zu Code im Einzelfall; der Abgabebaustein braucht sie bei jedem Schreiben).

**Codewarnung**
Das rote Fenster, in dem die Lehrkraft über eine Codeausnahme entscheidet. Es zeigt Aufrufer, Werkzeug, jeden Befund mit Fundstelle und Risiko in Klartext und die ungeprüfte Begründung, fragt auf jeder Stufe und nimmt die Entscheidung nur mit der Maus nach einer Wartezeit an. „Abbrechen“ ist die Vorgabe; ohne Entscheidung wird nichts geschrieben.
_Englisch_: code warning
_Nicht zu verwechseln mit_: Datenschutzwarnung (betrifft, was die KI erfährt), Freigabe (betrifft einen Schreibvorgang nach der Stufe).

**Plugin-Sitzung**
Die Zeit, in der ein Plugin die App für ein Instanzprofil ohne Aufruf der KI anspricht, etwa aus seinem eigenen Fenster. Es gelten dieselben Grenzen wie in einem Aufruf.
_Englisch_: plugin session
_Nicht zu verwechseln mit_: Aufruf (die KI ruft ein Werkzeug auf), Lauf (Lesen über Zusatzadressen für eine Aktivität).

**Aktion eines Plugins**
Ein benannter Eintrag, den ein Plugin anmeldet und den die App ohne Zutun des Plugins anzeigt, etwa „Übersicht öffnen“. Ein Klick der Lehrkraft geht ohne KI an das Plugin; ob auch die KI die Aktion auslösen darf, legt das Plugin je Aktion fest. Die Aktion `fenster` öffnet das eigene Fenster des Plugins.
_Englisch_: plugin action
_Nicht zu verwechseln mit_: Werkzeug (ruft die KI auf), Dialog eines Plugins (das Plugin fragt die Lehrkraft).

**Marketplace**
Das Verzeichnis der Plugins, die ihre Autoren anbieten und die nach einer Prüfung durch einen Menschen aufgenommen sind; die App zeigt es und installiert daraus. Plugins außerhalb des Marketplace lassen sich aus einer Datei installieren. Angesehen wird eine Version, nicht jede; die Zustimmung nennt deshalb nur die Herkunft, nicht „geprüft“.
_Englisch_: marketplace
_Vermeiden_: Plugin-Katalog, Store

**Rückruf**
Die Entscheidung des Marketplace, dass ein Plugin oder bestimmte Versionen wegen einer ernsten Gefahr nicht mehr laufen dürfen, mit einer Begründung. Die Lehrkraft kann aktualisieren oder deinstallieren, den Rückruf aber nicht übergehen.
_Englisch_: recall
_Nicht zu verwechseln mit_: Datenschutzsperre (betrifft eine Antwort an die KI), Sperrliste (sperrt Adressen in Moodle), eingestellt.
_Vermeiden_: Sperre, Sperrung eines Plugins

**Eingestellt (Plugin)**
Der Zustand eines Plugins, das im Marketplace nicht mehr angeboten wird, ohne dass eine Gefahr besteht. Wo es installiert ist, läuft es weiter.
_Englisch_: discontinued
_Nicht zu verwechseln mit_: Rückruf (das Plugin läuft nicht mehr).

**Ausschlussliste**
Was eine Instanz nicht anbietet, obwohl die App es unterstützt, etwa eine fehlende Aktivität oder abgeschaltete Badges. Die KI schlägt nichts davon vor.
_Englisch_: exclusion list
_Nicht zu verwechseln mit_: Sperrliste (Adressen, die die App aus Datenschutzgründen nie anfragt).

**Fragensammlung**
Die Moodle-Aktivität, in der Fragen und ihre Kategorien liegen. Der Test verweist auf sie.
_Englisch_: question bank

**Fragenversion**
Ein Stand einer Frage. Wer eine Frage ändert, legt eine neue Version an; die alten bleiben erhalten, und ein Test zieht die neueste, die bereit ist. Die Sachnummer bleibt über alle Versionen dieselbe.
_Englisch_: question version
_Vermeiden_: Kopie (eine Kopie ist eine neue Frage ohne gemeinsamen Verlauf)

**Rundlaufprobe**
Der Nachweis nach dem Import einer Frage, dass Moodle sie so gespeichert hat, wie sie eingegeben wurde, und dass sie sich bearbeiten und anzeigen lässt. Sie fällt im Werkzeug, nicht in der KI.
_Englisch_: round-trip check
_Nicht zu verwechseln mit_: Lauf (die Zeit, in der ein Plugin liest)

**Fragetyp-Notiz**
Das Wissen über einen Fragetyp: ein geprüftes Minimalbeispiel, was die Frage braucht und welche Stolpersteine es gibt. Notizen kommen mit dem Skill; eine Lehrkraft kann für ihre Instanz eigene haben, die dann gelten.
_Englisch_: question type note
_Vermeiden_: Lerndatei (klingt nach Lernenden)

**Lernlandkarte**
Eine Moodle-Aktivität, die Aktivitäten eines Kurses als Orte auf einem Hintergrundbild zeigt, durch Wege verbunden. Sie zeigt an, was erreicht ist, und sperrt keinen Zugang.
_Englisch_: learning map

**Ort**
Ein Punkt der Lernlandkarte, der auf eine Aktivität desselben Kurses verweist.
_Englisch_: place

**Geplanter Ort**
Ein Ort der Lernlandkarte mit Namen, dessen Aktivität noch fehlt. Er bleibt gespeichert, Lernende sehen ihn nicht.
_Englisch_: planned place

**Weg**
Die Verbindung zweier Orte einer Lernlandkarte. Ist eine der beiden Aktivitäten abgeschlossen, erscheinen der Weg und der Ort am anderen Ende.
_Englisch_: path

**Kartenprototyp**
Eine HTML-Datei, in der die Lehrkraft Darstellungen einer Lernlandkarte vergleicht und als Lernende durchspielt, bevor etwas in Moodle steht. Sie wird danach verworfen.
_Englisch_: map prototype
_Nicht zu verwechseln mit_: CodeRunner-Prototyp (eine Frage, von der andere Fragen erben).

**Variante**
Eine der Darstellungen der Lernlandkarte im Kartenprototyp.
_Englisch_: variant

**Umgehung**
Ein zusätzlicher Weg, der an einem Ort vorbeiführt, etwa an einem geplanten Ort, damit Lernende weiterkommen.
_Englisch_: bypass

**Fortschrittsliste**
Eine Moodle-Aktivität mit Einträgen, die man abhaken kann. Die App liest nur die Einträge, nie, wer sie abgehakt hat.
_Englisch_: checklist

**Befragung**
Eine Moodle-Aktivität mit Fragen für Rückmeldung zum Unterricht und Organisatorisches. Die App liest nur die Fragen, nie Antworten.
_Englisch_: questionnaire
_Nicht zu verwechseln mit_: Test.

**Board**
Eine Moodle-Aktivität mit Spalten und eigenen Notizen, die jede Person für sich führt. Nicht im Einzelnutzermodus.
_Englisch_: board
_Nicht zu verwechseln mit_: Kanban-Board.

**Kanban-Board**
Eine Moodle-Aktivität mit Spalten und Karten, die alle Teilnehmenden gemeinsam nutzen.
_Englisch_: Kanban board
_Nicht zu verwechseln mit_: Board.

**Lernsituation**
Ein didaktischer Entwurf für berufsbildende Schulen, der in Moodle genau einem Kursabschnitt entspricht.
_Englisch_: learning situation
_Nicht zu verwechseln mit_: Abschnitt (der Moodle-Gliederungsteil des Kurses, ohne Didaktik).

**Entwurf**
Der Zwischenstand einer Lernsituation im Arbeitsordner, bevor sie in den Kurs übertragen ist. Maßgeblich ist danach, was in Moodle steht.
_Englisch_: draft
_Nicht zu verwechseln mit_: Entwurfsbereich (der Moodle-Ablageort für Dateien eines Felds).

**Planungsgespräch**
Das Gespräch mit der Lehrkraft vor den Vorschlägen für einen Kurs, eine Unterrichtseinheit oder einen größeren Umbau. Die KI beginnt es selbst, sobald jemand Unterricht planen will, und fragt in Runden mit höchstens drei Fragen.
_Englisch_: planning interview
_Nicht zu verwechseln mit_: Plan (der Vorschlag vor dem Schreiben, dem die Lehrkraft zustimmt).

**Interaktives Element**
Eine kleine HTML-Anwendung zum Ausprobieren oder Üben, die in einem abgeschotteten Rahmen eines Textes läuft. Keine Bewertung, kein Gedächtnis; nur in einer Aufgabe mit Abgabebaustein kommt der gespeicherte Stand zurück.
_Englisch_: interactive element
_Nicht zu verwechseln mit_: Aktivität (eine Moodle-Aktivität wie Test oder Board).

**Verborgen / sichtbar**
Die Moodle-Sichtbarkeit einer Aktivität oder eines Abschnitts. Verborgenes erscheint für Lernende nicht auf der Kursseite; Voraussetzungen können den Zugang zusätzlich einschränken. Eine Aktivität ist **einzeln verborgen** oder **folgt dem Abschnitt**: Dann ist nur ihr Abschnitt verborgen, und sie erscheint mit ihm.
_Englisch_: hidden / visible

**Sichtbarkeitswahl bei Wiederherstellungen**
Ob wiederhergestellte Inhalte ihre Sichtbarkeit aus der Quelle behalten („wie Quelle“) oder die neuen Aktivitäten nachträglich verborgen werden („verborgen“). Die Voraussetzungen der Quelle bleiben in beiden Fällen erhalten. Eine Vorgabe gibt es nicht: Fehlt die Angabe, fragt das Werkzeug zurück, und die Lehrkraft entscheidet.
_Englisch_: restore visibility choice
_Code_: `WiederherstellungsSichtbarkeit`

**Druckaufbereitung**
Die Funktion einer Moodle-Instanz, die eine ausgedruckte Moodle-Seite wie ein Arbeitsblatt aussehen lässt: oben Kurs, Titel und Logo, unten Schule, Seitenzahl und Datum. Sie besteht aus einem Skript und einem Stylesheet, die die Moodle-Administration einträgt. moocp liefert die Vorlage mit, prüft nach der Anmeldung, in welcher Version sie auf der Instanz eingerichtet ist, und erzeugt die Snippets; selbst schreibt es nie in Moodle.
_Englisch_: print preparation
_Code_: `PrintPreparation`

**Snippet**
Ein fertiger Textbaustein, den die Moodle-Administration kopiert und in ein Feld von Moodle einfügt. Die Druckaufbereitung hat zwei: das HTML-Snippet (Skript, kommt unter „Zusätzliches HTML“) und das CSS-Snippet (Stylesheet, kommt ins Theme). moocp erzeugt sie in den Einstellungen aus der Vorlage, dem Schulnamen, dem Logo und den Schriften.
_Englisch_: snippet

**SchuCu**
Das „Schulische Curriculum Berufsbildende Schulen“, eine Leitlinie für die BBS. Die SchuCu-Tabelle einer Lernsituation stützt sich darauf und weist ihre Fachbezüge aus. Das Gymnasium und die IGS haben ihr eigenes schulinternes Curriculum, das hier nicht gemeint ist.
_Englisch_: SchuCu (school curriculum)

**KI-Sitzung**
Die Verbindung eines KI-Werkzeugs zur App über den MCP-Server.
_Englisch_: AI session
_Nicht zu verwechseln mit_: Moodle-Sitzung.

**Moodle-Sitzung**
Die Anmeldung bei Moodle, die die App über ein Sitzungscookie hält. Läuft sie ab, meldet sich die App mit Benutzername und Passwort neu an; nach einer SSO-Anmeldung muss sich die Lehrkraft selbst neu anmelden.
_Englisch_: Moodle session
_Nicht zu verwechseln mit_: KI-Sitzung.

**Anmeldeart**
Wie sich ein Instanzprofil bei Moodle anmeldet: mit Benutzername und Passwort in der App oder per SSO-Anmeldung über die Moodle-Seite.
_Englisch_: sign-in method

**SSO-Anmeldung**
Die Anmeldung über einen Knopf auf der Anmeldeseite von Moodle, der zu einem anderen Anbieter führt (etwa IServ, Bildungscloud oder ein anderer OpenID-Connect-Anbieter). Die Lehrkraft meldet sich in einem Browser an, den die App startet und danach schließt; den Knopf drückt sie selbst, außer bei der Selbstanmeldung. Ein Passwort kennt die App dabei nur, wenn die Lehrkraft es für die Ausfüllhilfe hinterlegt hat.
_Englisch_: SSO sign-in
_Vermeiden_: OIDC-Login, Webanmeldung

**Ausfüllhilfe**
Die freiwillige Hilfe bei der SSO-Anmeldung: Die Lehrkraft hinterlegt Benutzername und Passwort ihres Anbieters, und die App trägt sie im gesteuerten Browser nur auf der von ihr bestätigten Anbieterseite ein. Absenden muss die Lehrkraft selbst.
_Englisch_: autofill
_Vermeiden_: automatische Anmeldung, Passwortmanager
_Nicht zu verwechseln mit_: Anmeldedaten speichern (Benutzername und Passwort für Moodle selbst).

**Selbstanmeldung**
Die freiwillige Stufe über der Ausfüllhilfe: Mit ihrem Haken klickt die App beim Start und nach Ablauf der Sitzung in einem unsichtbaren Browser den gemerkten Anbieter-Knopf, füllt aus und sendet selbst ab. Sie ruht, wenn ein abgesendetes Passwort keine Anmeldung brachte.
_Englisch_: automatic sign-in
_Vermeiden_: Auto-Login, Vollautomatik
_Nicht zu verwechseln mit_: Ausfüllhilfe (nur ausfüllen), Anmeldung aufrechterhalten (nur die Sitzung halten).

**Anmeldung aufrechterhalten**
Die Wahl der Lehrkraft, dass die App eine Moodle-Sitzung nach SSO-Anmeldung am Leben hält und sie über Neustart und Update hinweg behält. Dafür speichert die App nur die Sitzungscookies der Instanz im sicheren Speicher des Systems; ist die Sitzung bei Moodle inzwischen abgelaufen, meldet sich die Lehrkraft neu an (oder die Selbstanmeldung).
_Englisch_: keep session alive
_Nicht zu verwechseln mit_: Anmeldedaten speichern (bei Benutzername und Passwort).

## Versionen und Updates

**Kanal**:
Die Reihe von Versionen, aus der eine installierte App ihre Updates bekommt: „Stabil“ oder „Nightly“. Die Lehrkraft wählt ihn; er gilt für die App, nicht je Instanzprofil.
_Englisch_: update channel
_Vermeiden_: Zweig (für den Kanal), Ring

**Stabile Version**:
Eine als stabil veröffentlichte Version: regulär aus einer bewährten Nightly oder als begründete gemeinsame Ausnahme beider Maintainer aus einem geprüften Stand von `main` (E39). Nur sie bekommt, wer den Kanal „Stabil“ gewählt hat.
_Englisch_: stable release
_Vermeiden_: Release (allein, für die stabile Version)

**Nightly**:
Eine Version aus dem aktuellen Stand von `main`, zum Testen, gebaut und veröffentlicht, wenn ein Maintainer es anstößt; jeder darf das allein. Der Name sagt nichts über den Zeitpunkt. Ihre Änderungen sind vor der Veröffentlichung nicht unbedingt vom zweiten Maintainer gesehen. In der App heißt sie „Testversion (Nightly)“.
_Englisch_: nightly
_Vermeiden_: Lightning, Beta, Vorabversion (das ist nur das Feld bei GitHub)

**Hotfix**:
Eine Fehlerbehebung für die zuletzt veröffentlichte stabile Version, die ohne die neuen Funktionen aus `main` als eigene Fehlerversion erscheint.
_Englisch_: hotfix

**Rückkehr zur stabilen Version**:
Der Wechsel einer App von einer Nightly auf die letzte stabile Version, auch wenn diese eine kleinere Versionsnummer hat.
_Englisch_: return to stable
_Vermeiden_: Downgrade (im Text für Lehrkräfte)
