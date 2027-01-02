# Changelog

## 0.16.0

### ⚠️ Nach dem Update beachten
- Plugins: Die Beschreibungsdatei `plugin.json` hat jetzt englische Feldnamen (Schnittstellenversion 3). Ein Plugin für eine frühere Version läuft erst wieder, wenn Sie eine neue Version davon mit „Plugin aus Datei installieren …“ installieren; der alte Plugin-Ordner wird dabei ersetzt.
- An bestehenden Aktivitäten ändert die KI nicht mehr, was Daten von Lernenden löschen würde oder sich nur beim Anlegen wählen lässt: „Kursmodule anzeigen“ der Fortschrittsliste, die Bewertung einer Befragung, Typ und Startseitentitel eines Wikis. Das stellen Sie in Moodle selbst ein.
- Der Skill „lernsituation“ heißt jetzt „bbs-niedersachsen“ und gehört zur Schulform „Berufsbildende Schulen“. Wählen Sie diese beim ersten Start aus, wenn Sie Lernsituationen planen.

### 🚀 Neu
- Erster Start: moocp fragt einmal nach Bundesland und Schulformen und richtet die passenden Skills ein; einzeln an- und abwählen müssen Sie nichts mehr. Ändern können Sie die Angaben in den Einstellungen.
- Plugins: Skills eines Plugins können zu einem Bundesland, zu Schulformen oder zu beidem gehören und kommen dann nur dazu, wenn Ihre Angaben passen.
- Unterricht planen: Neue Skills für Grundschule, Hauptschule, Realschule, Oberschule, Gymnasium und Gesamtschule in Niedersachsen, mit Begriffen, Regeln und Planungstabelle der Schulform.
- Unterricht planen: Die KI fragt von sich aus nach, was sie für einen guten Vorschlag wissen muss, mit höchstens drei Fragen auf einmal. Ein Stichwort brauchen Sie dafür nicht.
- Unterricht planen: Mit Ihrer Zustimmung merkt sich moocp auf Ihrem Rechner Ihre Fächer, Bildungsgänge, Arbeitsweise und Operatorenlisten. In den Einstellungen können Sie alles ansehen, ändern und löschen.
- Aufgaben und Testfragen: Die KI fragt nach der aktuellen Operatorenliste Ihres Fachs und hält sich an deren Zuordnung zu den Anforderungsbereichen, statt eine eigene zu verwenden. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Lernsituationen: Grundlage ist jetzt die niedersächsische Leitlinie SchuCu-BBS 2024; die SchuCu-Tabelle bleibt unverändert.
- Lernsituationen: Jeder Vorschlag sagt vorher, wie viele Blätter entstehen. Die Prüfung nennt Angaben, die Sie noch ergänzen müssen, und falsch umgerechnete Zeiten.
- Lernsituationen: Ein Entwurf kann eine Kialo-Diskussion als Übergabe vorsehen; bei der Übertragung legen Sie sie an der passenden Stelle in Moodle an. Die Prüfung meldet Fehler in geplanten Mootimeter-Seiten und Verteilungsthemen jetzt vor der Übertragung. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Notizen: Gemeinsame Notizboards anlegen und ihre statischen Einstellungen ändern; Beiträge und Stimmen bleiben in Moodle.
- Kialo: Die KI führt Sie beim Anlegen einer Kialo-Diskussion, mit Link zum Formular in Moodle und danach zur Diskussion. Anlegen und Auswählen bleibt bei Ihnen; Umbenennen, Sichtbarkeit, Verschieben und Löschen übernimmt die KI.
- Plugins: Bei zugestimmten Plugins stehen Zustand, Aktionen, Hinweise und die Auswahl der Moodle-Instanzen jetzt oben direkt unter den Kopfdaten; Beschreibung, Rechte und Skript-Vorlagen folgen darunter.
- Verborgene Abschnitte: Was die KI dort für Lernende anlegt oder kopiert, verbirgt sie nicht mehr einzeln. Sie schalten am Ende nur den Abschnitt sichtbar, und alles ist da; Lösungen, SchuCu-Tabelle, Lehrerhandreichung und Lehrerdateien bleiben verborgen. In älteren Abschnitten schaltet die KI auf Ihren Wunsch auch einzeln Verborgenes mit einer Freigabe sichtbar. Bis der Abschnitt sichtbar ist, sind die Aktivitäten über ihre Adresse erreichbar, und Fristen können im Kalender der Lernenden stehen. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Lernlandkarten: Kartenprototyp, Anlegen, Ändern und Sichtbarschalten warnen vor verknüpften Orten, die hinter geplanten oder verborgenen Vorgängern unerreichbar sind (mit Vorschlag für eine Umgehung), sowie vor verknüpften Aktivitäten ohne Abschlussbedingung.
- Lernlandkarten: Das Verknüpfen der Orte mit Aktivitäten fragt wie jedes andere Ändern, auf der Stufe „keine“ also nicht mehr.
- Anmeldung über einen Anbieter: Auf Wunsch hinterlegen Sie Benutzername und Passwort Ihres Anbieters, und moocp füllt sie im Anmelde-Browser aus, nur auf der Seite, die Sie einmal bestätigt haben. Absenden und zweiter Faktor bleiben bei Ihnen. Vorgabe aus.
- Anmeldung über einen Anbieter: Mit dem eigenen Haken „moocp meldet sich selbst an“ (Vorgabe aus) meldet moocp sich beim Start und nach Ablauf der Sitzung ohne Handgriff an: unsichtbarer Browser, Knopf Ihres Anbieters, Ausfüllen und Absenden. Das Passwort geht je Versuch höchstens einmal ab; kommt die Anmeldung nicht durch, ruht die Selbstanmeldung, bis Sie sich selbst angemeldet haben, und moocp bittet Sie um die Anmeldung im Browser. An einem echten Anbieter noch nicht geprüft.
- Plugins: Neue Plugins werden nach der Zustimmung ohne App-Neustart aktiv. Ein Update ersetzt das laufende Plugin sofort und startet es wieder; andere Plugins und die Moodle-Anmeldung bleiben bestehen. Gelingt das nicht, sagt ein Fenster warum, und das Update bleibt als ausstehend stehen. Gewählte Plugin-Skills werden synchronisiert.
- Einstellungen: Plugins stehen im Menü vor den KI-Werkzeugen; die zuletzt gewählte Kategorie bleibt erhalten.
- Konten mit Rechten für die ganze Moodle-Instanz: Meldet sich ein Website-Administrationskonto an, warnt moocp einmal und kennzeichnet das Profil violett; bei Konten, die Kursbereiche auf Systemebene verwalten dürfen, steht ein Hinweis beim Profil. Gesperrt wird nichts.
- Lernlandkarten: Die KI führt Sie im Gespräch von der Idee bis zur fertigen Karte. Sie probieren Varianten im Browser aus, verschieben dort Orte und Wege mit dem Karteneditor Ihrer Moodle-Instanz und wählen Aussehen, geplante Orte und Ziele; die Karte entsteht dann in einem Auftrag, beim Übertragen einer Lernsituation gleich verknüpft. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Lernlandkarten: Die KI ändert vorhandene Karten, auch in Moodle von Hand gebaute oder noch leere (Name, Bild, Orte, Wege, Aussehen, Ziele), und repariert Karten, die frühere Versionen fehlerhaft angelegt haben. Die Karte behält ihre Adresse, die Freigabe nennt jede Änderung.
- Abstimmungen: Die KI legt sie an und ändert sie, mit Antwortoptionen, Obergrenzen und Zeitraum. Antworten liest moocp nie; sobald jemand abgestimmt hat, entfernt oder leert es keine Option mehr.
- Gruppenwahlen: Die KI legt sie verborgen mit vorhandenen Kursgruppen und gewünschten Obergrenzen an. Am selben Kursmodul kann sie weitere Wahloptionen ergänzen und Obergrenzen pflegen; bestehende Wahloptionen entfernt sie nur an einer Gruppenwahl, die in derselben Sitzung einzeln verborgen angelegt und nie sichtbar geschaltet wurde, sonst bleibt das Entfernen gesperrt. Mitgliedschaften bleiben unberührt.
- Bildergalerien: Die KI legt sie verborgen mit Beschreibung und Anzeigeoptionen an (Kommentare, öffentlicher Zugriff und RSS sind aus, soweit angeboten) und pflegt Bilder, Beschriftungen, Sortierung (`sortby`) sowie den reinen Betrachtungsmodus mit `galerie_lesen` und `galerie_aendern` (ohne eigene Lösch-Operation; Bildliste nur bei frisch geprüftem `comments=0`).
- Gerechte Verteilung: Wahlverfahren, Fristen und Themen mit Kapazitäten für eine Themenwahl einrichten.
- Mootimeter: Echtzeitbefragungen (`poll`), Wortwolken (`wordcloud`) und Live-Quizze (`quiz`, mit richtiger Antwort) verborgen und anonym einrichten; Seitenfreigabe, Ergebnisanzeige und Auflösung bleiben bei der Lehrkraft in Moodle.
- Anwesenheit: Die KI legt die Aktivität verborgen mit allen Einstellungen (einschließlich Bewertung und IP-Bereich) an, nennt vor dem Anlegen von Aktivität und Termin die geltenden Vorgaben (abschaltbar), übernimmt vorhandene Termine auf Wunsch als Vorlage und setzt gemeinsame Termine sowie Gruppentermine mit allen Terminoptionen (auch Selbsteintragung, Termin-Kennwort als Wegwerfkennwort, QR-Code, rotierender QR-Code, automatische Markierung, IP-Bereich mit Proxy-Hinweis und IP-Teilung). Statussätze lassen sich vollständig pflegen (Kürzel, Beschreibung, Punkte, Verfügbarkeit, Nichtmarkierung, Sichtbarkeit) und ungenutzte Status nach Bestätigung auf jeder Freigabestufe löschen; Anwesenheitslisten, personenbezogene Einträge und Auswertungen bleiben gesperrt.
- Dringende Frage: Die KI legt die Aktivität an und pflegt den Aufgabentext in der Beschreibung. Optionen für anonyme Beiträge und ausgeblendete Autorennamen setzt sie auf Wunsch.
- Etherpad Lite: Die KI legt ein gemeinsames Pad verborgen an. Wird der Gruppenmodus an einem vorhandenen Pad abgeschaltet, warnt die App vor dem möglichen Verlust der Gruppen-Pads und fragt auf jeder Stufe nach.
- Collabora: Die KI legt ein gemeinsames Dokument verborgen mit einer Vorlagendatei an und prüft, ob Moodle sie unverändert gespeichert hat.
- Feedback (die Moodle-Aktivität): Die KI legt es an und ändert seine Einstellungen, auch die Seite nach der Abgabe. Sie liest die Fragen, legt neue an, ändert, ordnet und löscht sie. Eine Frage löschen oder ihre Auswahl ändern geht nur ohne Abgabe und ohne Seitenumbruch; sonst tun Sie das in Moodle. Antworten liest moocp nie.
- Foren: Die KI legt sie an und ändert ihre Einstellungen. Bei verbindlichem oder automatischem Abonnement sagt moocp, dass Moodle die Teilnehmenden abonniert; Beiträge liest es dabei nicht.
- Lektionen: Die KI legt sie an und ändert ihre Einstellungen, auch das Kennwort. Die KI liest ihre Seiten, legt neue an (auch Fragen und Verzweigungen), ändert Texte, Antworten, Punkte und Sprünge und ordnet sie. Seiten löschen oder Antworten entfernen geht nur an einer Lektion, die die KI gerade verborgen angelegt hat; sonst tun Sie das in Moodle. Versuche liest moocp nie.
- Workshops („Gegenseitige Beurteilung“): Die KI legt sie an und ändert Einstellungen, Anweisungen und Zeiträume. Phase und Beurteilungsbogen bleiben in Moodle; Einreichungen und Beurteilungen liest moocp nie.
- Datenbanken (die Moodle-Aktivität): Die KI legt sie an und ändert ihre Einstellungen; die Freigabe sagt etwa, dass beim Einschalten der Freigabepflicht auch ältere Einträge verborgen werden. Die KI legt Felder an und ändert sie, sortiert und schreibt die Vorlagen. Ein Feld löschen oder Optionen entfernen geht nur an einer Datenbank, die die KI gerade verborgen angelegt hat; sonst tun Sie das in Moodle. Einträge liest moocp nie.
- H5P: Die KI legt die Aktivität mit einer .h5p-Datei aus dem Arbeitsordner an, tauscht die Datei aus und ändert die Einstellungen. Versuche bleiben stehen und werden nie gelesen.
- Lernpakete (SCORM): Die KI legt sie mit einer ZIP-Datei aus dem Arbeitsordner an und ändert die Einstellungen. Weil ein Paket Code mitbringt, fragt moocp dabei mit der roten Codewarnung. Die Datei tauscht es nur an einer Aktivität aus, die es selbst seit der Anmeldung verborgen angelegt und nicht sichtbar geschaltet hat, weil Moodle beim Austausch Versuche löschen kann. Auch beim Einspielen einer fremden Sicherung mit Lernpaket kommt die Codewarnung; beim Übertragen zwischen eigenen Kursen nicht.
- Glossare: Die KI legt sie an und ändert ihre Einstellungen. Die Freigabe sagt etwa, dass beim sofortigen Freigeben auch wartende Einträge sichtbar werden; Einträge liest moocp nie.
- Glossare: Die KI spielt Ihre Begriffe mit Erklärung, Kategorien, Synonymen, Bildern und Dateien in ein vorhandenes Glossar ein.
- Die KI setzt jetzt auch die Zahl in Abschlussbedingungen wie „nach 5 Einträgen“, „nach 2 Beiträgen“ oder „nach 3 Versuchen“; bisher konnte sie dort nur den Haken setzen.
- Betrifft eine Einstellung Personen (etwa Fristen, Gruppenmodus, wer Ergebnisse sieht), sagt die Freigabe in einem Satz, was geschieht. Kann eine Änderung Daten von Lernenden löschen, fragt moocp auf jeder Freigabestufe.
- Die KI kennt die Einstellungen der unterstützten Aktivitäten besser und kann Sie dazu beraten. Hat noch niemand nachgesehen, was eine Einstellung bewirkt, sagen Freigabe und Antwort „Wirkung nicht geprüft“; von nicht nachgesehenen Auswahllisten und Freitexten erfährt die KI nur die Beschriftung.
- Die KI kann jede Aktivität umbenennen und ihren Gruppenmodus ändern, auch Forum, externes Tool und andere Arten, die moocp nicht kennt. Von deren übrigen Einstellungen, Texten und Dateien erfährt sie nur noch die Beschriftung; ändern tun Sie diese in Moodle.
- Plugins: Ein Plugin kann feste Skripte mitbringen (etwa ein Chatfenster), die die KI nach Ihrer einmaligen Zustimmung ohne Codewarnung in eine Aktivität setzt; bei jedem Einbau sehen Sie einen Hinweis. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Plugins: Skript-Vorlagen unterstützen Bild-Platzhalter (`image`); moocp prüft und verkleinert eine Bilddatei aus dem Arbeitsordner (PNG, JPEG oder WebP) und bettet sie direkt in das Skript ein.
- Plugins: Ein Plugin liest Moodle-Seiten jetzt bis 16 MB (bisher 2 MB), also auch Seiten mit mehreren Fragen oder Elementen, die eigenen Code einbetten. Große Seiten, große JSON-Antworten und die Datenschutzprüfung laufen jetzt auf einem eigenen Hintergrund-Isolate und deutlich schneller, sodass das Fenster dabei nicht mehr einfriert; außerdem starten Sicherungen, Wiederherstellungen, gesteuerter Browser, Plugins und die Brücke mit gestaffelten statt festen Wartezeiten.
- Avatare: Die Bildablage in den Einstellungen ist zurückgenommen; sie stand in keiner veröffentlichten Version.
- Anmeldung über einen Anbieter: Mit dem Haken „Anmeldung aufrechterhalten“ bleiben Sie auch nach Neustart und Update angemeldet, solange Moodle die Sitzung gelten lässt. Gespeichert werden nur die Sitzungscookies, verschlüsselt im Speicher des Systems; Abmelden oder Haken weg löscht sie.
- Aktivitäten: Gespeichert wird nur, was Sie freigegeben haben. Weicht unmittelbar vor dem Absenden mehr vom Formular in Moodle ab, sendet moocp nichts. Nach dem Speichern prüft moocp bei jeder Aktivitätsart auch alle übrigen Einstellungen und nennt, was sich mitgeändert hat.
- Forenbeiträge: Nach einem neuen Thema liest moocp Ihren eigenen Beitrag zurück und meldet, ob Betreff und Text so gespeichert sind oder was abweicht (etwa verlorene Sprungmarken); die KI erhält keine Forumsinhalte. Antworten werden weiterhin nicht zurückgelesen.
- Unterkurse (`mod_subcourse`) anlegen und ändern: Den Zielkurs nennt die KI mit Nummer und Name, die Freigabe zeigt ihn. Ist der bisherige Zielkurs nicht mehr wählbar, ändert moocp nichts.
- Fortschrittsbalken: Ist auf Ihrer Moodle-Instanz der Block „Abschlussfortschritt“ installiert, fügt die KI ihn in einen Kurs ein, zeigt ihn auf allen Seiten des Kurses, stellt ihn ein und entfernt ihn wieder. Was er über Lernende anzeigt, liest sie nicht.
- Linux: moocp aktualisiert sich nach einem Klick selbst (Installer und AppImage ohne weitere Rückfrage, das Debian-Paket mit der Passwortabfrage des Systems); installiert wird nur mit passender Prüfsumme.
- Die KI bietet nur noch an, was Ihre Moodle-Instanz kann: Fehlende Aktivitäten (etwa Board oder Lernlandkarte) und abgeschaltete Badges oder Abschlussverfolgung stellt moocp nach der Anmeldung fest; die zugehörigen Werkzeuge verschwinden, und `kurs_uebersicht` und `status` nennen, was fehlt. Die Skills schlagen es nicht vor. Nach dem Update „KI-Werkzeuge einrichten“ bestätigen.
- Plugins finden, ansehen und installieren: Die Einstellungen zeigen unter „Plugins“ die installierten Plugins und das Angebot des Marketplace nebeneinander, mit Suche und Zielgruppe. Vor dem Einschalten fragt moocp wie bisher um Ihre Zustimmung.
- Plugins aktuell halten: Je Plugin wählen Sie „benachrichtigen“ (Vorgabe), „automatisch“ (installiert ohne Klick, fragt aber immer bei geänderten Rechten) oder „nicht suchen“; eine abgeschaltete Suche bleibt abgeschaltet.
- Rückruf und „eingestellt“: Eine zurückgerufene Version startet nicht mehr, moocp nennt den Grund und bietet Update oder Deinstallation an; bei eingestellten Plugins fragt es, ob Sie sie entfernen möchten. Dafür sieht moocp bei installierten Plugins einmal täglich bei GitHub nach, auch ohne Ja zur Update-Suche (nicht mit `--kein-update`).
- Einstellungen: Das Menü links lässt sich ein- und ausklappen; bei „Plugins“ klappt es beim ersten Mal von selbst ein.
- KI-Werkzeuge einrichten: zwei Schritte ohne Scrollen (erst die Werkzeuge, dann Skills und Plugins); ein Klick richtet alle Instanzprofile auf einmal ein, und ein abgewählter Skill verschwindet aus allen KI-Werkzeugen.
- Plugins: Die Archive heißen jetzt `.moocp` (statt `.zip`), und ein Plugin kann ohne eigenes Programm auskommen und nur Skills mitbringen. Ein eigener Installer eines Plugins wird nicht mehr unterstützt.
- Datenschutz: Trägt der Name einer Gruppe oder Gruppierung einen Namensteil von Teilnehmenden des Kurses, bekommt die KI nur noch die Nummer mit „Name zurückgehalten“. Dafür liest moocp die Teilnehmendenliste selbst; die KI bekommt sie nie zu sehen. Lässt sie sich nicht lesen, werden alle Gruppennamen zurückgehalten.
- Datenschutz: Auch Plugins, mit und ohne Weg zur KI, bekommen beim Lesen von Moodle-Seiten keine Schlüssel und Kennwörter mehr, etwa eines externen Tools.
- Datenschutz: Schlüssel und Kennwörter, etwa eines externen Tools, gibt moocp der KI nicht mehr; sie erfährt höchstens, ob sie gesetzt sind, und kann sie nicht ändern. Kennwörter von Test, Safe Exam Browser und Lektion, die Sie den Lernenden selbst nennen, liest sie weiterhin.
- Fragenkategorien: Die KI kann eine leere Kategorie löschen (`kategorie_loeschen`), nach Ihrer Freigabe; mit Fragen (auch verborgenen oder Entwürfen) oder Unterkategorien darin bricht das Werkzeug ab. Dafür sichert die App die Sammlung vorher ohne Nutzerdaten.
- Fortschrittslisten: Aus Kursaktivitäten übernommene Einträge liest die KI jetzt mit (bisher fehlten sie); sie lassen sich aus der Liste aus- und einblenden, auch mehrere auf einmal, und als Pflicht oder optional setzen, ohne die Aktivität im Kurs oder die automatische Abschlussverknüpfung anzufassen.
- Befragungen (questionnaire): Die KI legt sie an (anonym, wenn Sie nichts anderes sagen), liest ihre Fragen und legt Fragen an, ändert, ordnet und löscht sie. Antworten liest moocp nie; gibt es schon welche, kommen nur noch neue Fragen dazu.
- Voraussetzungen („Zugriff einschränken“) lassen sich über moocp so frei einstellen wie im Browser: `voraussetzungen_lesen` zeigt sie in Worten samt dem, was die Instanz anbietet (Arten, Gruppen, Gruppierungen, Bewertungen, Profilfelder), `voraussetzungen_setzen` fügt einzelne Bedingungen hinzu, ändert oder entfernt sie, stellt UND, ODER, NICHT und die Anzeige ein, für Aktivitäten und Abschnitte. Vorhandene und unbekannte Bedingungen bleiben erhalten.
- Gruppenwahl in einen anderen Kurs übernehmen: Die KI wählt dort die gleichnamigen Gruppen aus und setzt die Obergrenzen wie in der Quelle; fehlt eine Gruppe, wird nichts gespeichert und die fehlenden werden genannt.
- `gruppierungen_lesen` nennt zu jeder Gruppe Moodles interne Nummer, auch zu Gruppen ohne Gruppierung. `aktivitaet_lesen` zeigt die eingestellte Gruppierung einer Aktivität (bei Aufgaben auch die der Gruppenabgabe) mit Name und Nummer. Mitglieder, ihre Zahl und das Freitextfeld „Gruppen-ID“ bleiben ungelesen.
- Bücher: Einzelne Kapitel verbergen und zeigen; verborgene Kapitel erscheinen beim Lesen, und Anlegen, Verschieben, Ordnen und Löschen gehen auch in Büchern mit verborgenen Kapiteln.
- Textfilter lassen sich je Kurs und je Aktivität lesen und auf an, aus oder Standard setzen (etwa die Glossar-Verlinkung auf einer Seite an und im Test aus), mit Freigabe und Rückleseprobe.
- Tests: Das Gesamtfeedback lässt sich in beliebig vielen Stufen lesen, anlegen und ändern, mit Grenzen in Prozent oder Punkten.
- Kursbadges: Die KI liest sie, legt sie an (auch viele auf einmal), ändert, kopiert, schaltet, archiviert und löscht sie nach Ihrer Freigabestufe (Löschen fragt immer) und schlägt Einsätze für den Unterricht vor. Wer welchen Badge hat, erfährt sie nicht; verliehen wird weiterhin nur in Moodle.
- Sicherung und Wiederherstellung: Kursbadges kommen mit dem ganzen Kurs mit (nicht mit einzelnen Aktivitäten oder einer Auswahl), auch Sicherungen mit Verleihungen von Hand werden angenommen. Aus eigenen Sicherungen entfernt die App diese Verleihungen nach dem Herunterladen.
- Notenstufen: Die KI liest die Notenstufen eines Kurses und legt sie nach Ihrer Freigabe fest, oder kehrt zum Standard der Website zurück.
- Tests: Einzelne Seitenumbrüche setzen und entfernen, Testabschnitte anlegen, umbenennen und löschen sowie festlegen, dass eine Frage erst nach der vorigen beantwortbar ist, mit Freigabe und Rückleseprobe.
- Tests: Safe Exam Browser: Werte, die im gewählten Modus ohne Wirkung wären, und eine Konfigurationsdatei außerhalb ihres Modus weist moocp jetzt ab, statt Erfolg zu melden; bei gesperrten Feldern (etwa nach Versuchen) sagt die Meldung, warum.
- Tests: Überschreibungen für Gruppen lassen sich lesen, anlegen, ändern und löschen (etwa mehr Zeit oder eigene Zeiten für eine Gruppe), mit Freigabe und Rückleseprobe. Überschreibungen für einzelne Personen bleiben aus Datenschutzgründen gesperrt.
- Planungsgespräch: Vor Vorschlägen für einen neuen Kurs, eine neue Lernsituation oder einen größeren Umbau klärt die KI kurz die offenen Punkte, auf „grill mich“ gründlich; Ziel, Gründe und Begriffe bleiben auf Wunsch im Kurs stehen.
- Fragen: Widersprechen sich Antworten und Rückmeldungen (etwa eine falsche Antwort mit „Richtig!“), nennt die KI die Stellen vor dem Schreiben im Plan.
- Interaktive Elemente (zur Erprobung): Abgeben direkt aus dem Element in der Aufgabe, mit Großansicht und Warnung vor ungespeichertem Stand.
- Abgeben aus Elementen: Die KI prüft und erneuert auf Wunsch alle Abgabebausteine eines Kurses, sagt, wo einer fehlt, und wenn Ihr Moodle damit nicht erprobt ist.

### 🐛 Fehlerbehebungen
- Lernsituationen: Fachfehler im mitgelieferten Musterbeispiel zu VLANs behoben, an dem sich die KI beim Entwerfen orientiert.
- Plugins entwickeln: Ein angehängtes Entwicklungs-Plugin, das bei einem Aufruf länger rechnet, trennt moocp nicht mehr mitten im Aufruf. Einen schnellen Neustart des Plugins bemerkt moocp wieder und liest die Werkzeuge neu.
- Plugins entwickeln: Startet ein Entwicklungs-Plugin während eines Aufrufs neu, führt es den Aufruf nicht mehr doppelt aus.
- Bestätigungen: Steht die Auswahl auf „keine“, sind die anderen Stufen im geöffneten Menü wieder lesbar.
- Wiederherstellen und Übertragen: Gab es bei den geprüften Aktivitäten zusammen keine Bilder oder Anhänge zu vergleichen (etwa bei einem Wiki allein, dessen Bilder auf den Seiten liegen), meldet der Abschlussbericht „Anhänge und Bilder: keine Dateien zu vergleichen“ statt „verglichen, übereinstimmend“.
- Sichern, Wiederherstellen und Übertragen: Die Freigabe sagt jetzt, dass einem Glossar, einem Wiki und einer Datenbank ohne Nutzerdaten alle Einträge und Seiten fehlen, auch die der Lehrkraft. Der Hinweis steht auch beim Sichern einer einzelnen Aktivität und noch einmal im Abschlussbericht einer Wiederherstellung oder Übertragung, wenn die App den Zielkurs gegenlesen konnte.
- Datenschutz: Dateien aus Wikis liest ein Plugin nur noch, wenn es sie als Zusatzadresse angemeldet hat und Sie zugestimmt haben.
- Schmales Fenster: Anmeldung und Protokoll stehen untereinander statt gequetscht nebeneinander, und der Fenstertitel bleibt in der Kopfzeile sichtbar.
- Plugins unter Windows: Automatische Updates laufender Plugins nutzen jetzt die Windows-Prozessabfrage direkt statt wiederholter PowerShell-Aufrufe.
- Lernlandkarte: Beim Übertragen in andere Kurse werden Karten auch dann verknüpft, wenn die Aktivitäten im Quellkurs schon Abschlüsse von Lernenden haben.
- Parallele KI-Sitzungen im selben Kurs: Blockiert ein laufender oder offener Schreibvorgang einen zweiten Auftrag, sagt moocp jetzt klar, dass nichts gesendet wurde und nach Abschluss frisch gelesen sowie nur noch Fehlendes wiederholt werden darf; die Statusabfrage nennt das Ziel des Vorgangs.
- Datenschutz: Auch Dateibereiche mit Beiträgen und Anhängen von Lernenden in Glossaren, Blogs, Journalen, Boards und Kanban-Boards sind jetzt gesperrt; Beschreibungsbilder der Aktivitäten bleiben weiter lesbar.
- Tests: Beim Einschalten von Abschlussbedingungen meldet die Rückleseprobe jetzt Erfolg, auch wenn Moodle die Abschlussfelder danach sperrt.
- Hauptfenster: Ein Fehler beim Aufbau der Oberfläche führt nicht mehr zu einer Endlosschleife im Protokoll, durch die das Fenster einfriert.
- Große Schrift (200 %): Das Einstellungsmenü wächst mit der Schriftgröße, sodass Menüeinträge nicht mehr mitten im Wort umbrechen, und die Anmeldezeile „Anmeldedaten speichern“ läuft nicht mehr über.
- Plugins: Gefundene Updates bleiben sichtbar, auch nach dem Schmalziehen des Fensters oder dem Wechsel der Kategorie.
- Einstellungen: Behält Moodle beim Leeren oder Ändern einer Texteinstellung etwas anderes, meldet die KI das jetzt, statt die Änderung als bestätigt zu nennen.
- Lernlandkarte: Eine neu angelegte Karte zeigt jetzt ihr Hintergrundbild, ihre Farben und nach jedem Abschluss den Weg und den nächsten Ort (bisher nur ein Rechteck, und alle Wege waren von Anfang an sichtbar). Die Karte ist jetzt 800 breit und so hoch wie das Bild es vorgibt; Entwürfe im alten Format 1000 × 560 weist moocp ab. Früher angelegte Karten repariert die KI auf Wunsch.
- Windows: Auf einem frisch eingerichteten Rechner scheiterten die Update-Suche und gegebenenfalls die Anmeldung bei Moodle, weil ein Stammzertifikat noch fehlte. moocp lässt Windows es jetzt nachladen und versucht es einmal neu.
- Der Update-Dialog zeigte die Neuerungen mit den Zeichen der Markdown-Auszeichnung. Überschriften stehen jetzt fett da.
- Sammelfreigaben: „Freigeben“ ist auch bei langen Zeilen, kleinem Fenster und großer Schrift erreichbar.
- „Ersetzen“ beim Wiederherstellen und Übertragen bricht nicht mehr damit ab, dass Moodle die Einstellungen zum Behalten von Einschreibungen und Gruppen nicht anbietet.
- Freigaben: Beim Ersetzen eines Kurses und bei Forumsantworten sind Löschliste und Zielbeitrag sichtbar, wenn das Fenster Platz hat. Reicht er nicht, steht der Haken zum Löschen am Ende der Liste.
- Sicherung als neuen Kurs wiederherstellen: „verborgen“ wirkt jetzt. moocp findet den neuen Kurs über den Kurznamen, verbirgt seine Aktivitäten, liest sie zurück und nennt Kursnummer, Kategorie und Sichtbarkeit des Kurses. Ist der Kurs nicht eindeutig bestimmbar, sagt die Antwort, dass nichts verborgen wurde.
- Mehrere Moodle-Profile: moocp verwechselt nicht mehr die Kursnamen zweier Instanzen mit gleicher Kursnummer, weder in Freigaben noch bei der Namensprüfung vor Sichern und Wiederherstellen.
- Lernlandkarte: Orte lassen sich jetzt auch mit Aktivitäten verknüpfen, deren Texte Bilder oder Dateien enthalten; bisher brach das mit „Zielinhalt hat sich geändert“ ab.
- Plugins: Ein Plugin lädt über eine Zusatzadresse jetzt auch Dateien, deren Dateiname einen Namen enthalten könnte (etwa „Mustermann_Aufgabe1.docx“).
- Plugins: Lehnt Moodle das Schreiben eines Plugins ab (etwa mit HTTP 403) oder ist der Ausgang unklar, erfährt das Plugin das jetzt in einem eigenen Feld `ausgang`, statt nur „geschrieben“ zu lesen.
- Frage ersetzen: Bricht die Verbindung beim Import ab, sperrt moocp die Fragensammlung, damit ein zweiter Versuch die Frage nicht doppelt anlegt. Lehnt Moodle den Import ab, heißt es „nichts geändert“ mit Grund.
- Tests mit Versuchen: Was Moodle dann nicht mehr zulässt (Fragen hinzufügen, ersetzen, entfernen oder verschieben, Seiten neu aufteilen, neue Testabschnitte), lehnt moocp jetzt ab, bevor etwas gesendet wird, mit „nichts geändert“ und ohne den Test zu sperren. Punkte und beste Bewertung lassen sich weiter ändern.
- Code in Texten: Vor dem Schreiben, Wiederherstellen und Übertragen prüft moocp jeden Text nach der Art seines Felds; STACK-Fragen, die etwas von außen laden, nennt die Prüfung einer Sicherung.
- Board und Kanban-Board: Ändert ein Auftrag dasselbe mehrmals, prüft moocp den Endstand. Eine fehlende frühere Änderung an einer Karte wird genannt, und mehrfaches Verschieben gilt nicht mehr als Abweichung.
- Lehnt Moodle (oder ein Filter davor) eine Änderung mit HTTP 403 ab, meldet moocp „abgelehnt“ statt „Ausgang unklar“ und sperrt nichts, etwa bei Befragungen, Boards, Kanban-Boards, Kursblöcken, beim Sichern und beim Wiederherstellen. Bei einem Test mit Versuchen nennt die Meldung zum Entfernen einer Frage Moodles Grund als lesbaren Text.
- Linux: Wird moocp aus einem anderen AppImage heraus gestartet, hält es sich nicht mehr selbst für ein AppImage; die KI-Werkzeuge zeigen auf die richtige Brücke.
- Lernsituationen: Die Prüfung meldet das Verzeichnis „CLAUDE“ eines Abschnitts nicht mehr als nicht genannte Aktivität.
- KI-Werkzeuge: Muss moocp für einen Aufruf erst starten und ist nach 60 Sekunden noch nicht bereit, erfährt die KI das jetzt (bisher erst nach fünf Minuten).
- `status` wartet nicht mehr minutenlang: Die KI bekommt sofort, wie es um jedes Profil steht (angemeldet, wartet auf Anmeldung, wartet auf Dialog).
- Datenschutz: `aktivitaet_lesen`, `abschnitt_lesen` und `aendern` geben die Vergleichswerte persönlicher Profilfelder in Voraussetzungen (etwa eine E-Mail-Adresse) nicht mehr an die KI; `aendern` lässt einen verborgenen Wert in Moodle unverändert.
- Protokoll: Kennwörter eines Tests (auch das zum Beenden des Safe Exam Browsers), die die KI mitgibt, stehen nicht mehr in der Aufrufzeile des Protokolls.
- KI-Werkzeuge: Fragt ein KI-Werkzeug ein Profil an, das nicht angemeldet ist, zeigt moocp einen Hinweis im Fenster, bei welchem Profil die Anmeldung fehlt (bisher erfuhr das nur die KI).
- Sicherungen: moocp holt eine Sicherungsdatei jetzt auch, wenn Moodle ihre Größe nicht vorab nennt und sie in Stücken überträgt (bisher: „Moodle nennt die Größe der Datei nicht; nicht übernommen.“, Sichern und Übertragen waren auf solchen Servern nicht möglich). Eine abgebrochene Verbindung wird weiterhin erkannt; zusätzlich prüft moocp jetzt die Prüfsumme am Ende jeder Sicherungsdatei, damit eine abgeschnittene Datei nicht als geprüft gilt.
- Moodle im Unterordner: `status` nennt die vollständige Adresse der Moodle-Instanz samt Unterordner (bisher nur den Rechnernamen); Links auf Aktivitäten, die die KI daraus baut, führen damit zur richtigen Seite, und moocp erkennt sie beim Lesen als Verweis auf die Aktivität.
- Sicherungen: Führt Moodle eine Sicherung sofort statt im Hintergrund aus, erkennt moocp sie jetzt als fertig (bisher blieb sie bei 0 % stehen, und die Datei wurde nicht geholt); für die Wiederherstellung gilt dieselbe Regel. Eine Sicherung, die deshalb noch bei 0 % steht, schließt die nächste Statusabfrage ab, solange Moodle den Vorgang noch kennt und die Datei noch da ist.

## 0.15.0

### ⚠️ Nach dem Update beachten
- Plugins: Neue Plugin-Schnittstelle mit Knöpfen, eigenen Fenstern, Installation aus einer Datei und Schreiben nach Ihrer Freigabestufe; bisherige Plugins laufen erst wieder, wenn ihr Autor sie angepasst hat.
- Anmeldung: Wer ein Passwort gespeichert hat, gibt es nach dem Update einmal neu ein; es gilt danach nur für genau diese Moodle-Instanz samt Pfad.

### 🚀 Neu
- Protokoll: Große oder langsame Anfragen an Moodle nennen Dauer sowie gesendete und empfangene Byte; bricht eine Verbindung oder die Zeitgrenze einen Vorgang ab, nennt die Meldung, ob die Zeitgrenze der App oder Netz und Moodle-Server abgebrochen haben, oder dass die Schicht nicht ermittelbar ist.
- Linux: Wird Claude Code nicht gefunden, nennt die Einrichtung die Suchorte und empfiehlt die Installation der CLI.
- Wiki: Links auf Dateien anderer Moodle-Instanzen bleiben auch bei gleichen Ablagenummern erhalten.
- Wiki: Fremde Dateilinks bleiben beim Hochladen erhalten; die Rückleseprobe erkennt veränderte Zieladressen.
- Anmeldung: Teilweise Erkennung abgelaufener Sitzungen bei Weiterleitung zur Anmeldeseite.
- Anmeldung: Antwortet unter der eingegebenen Adresse kein Moodle (etwa bei einer Seite wie `/my` dahinter, oder die Seite eines anderen Servers) oder leitet sie auf eine andere Seite um, sagt moocp es direkt unter dem Adressfeld, sobald Sie es verlassen, statt erst nach dem Klick auf „Anmelden“ oder mit einer leeren Seite im Browser; die Anmeldung bleibt möglich. Bei Netz-, Schutzdienst- und Serverfehlern zeigt moocp keinen Hinweis.
- Plugins: Kommen Werkzeuge eines Plugins dazu oder fallen weg, erfährt das eine laufende Sitzung in Claude Code von selbst; in anderen KI-Werkzeugen sehen Sie sie nach dem Neuverbinden.
- Foren: Neue Themen und Antworten auf einen angegebenen Beitragslink veröffentlichen, ohne fremde Beiträge zu lesen; Inhalt und Mailversand bleiben ohne unabhängige Rückleseprobe nicht geprüft.
- Moodle-Instanzen: Moodle in einem Unterordner wird unterstützt, mit Benutzername und Passwort und mit der Anmeldung im Browser (auch wenn die Anmeldeseite dort sofort zu einem Anbieter weiterleitet). Die eingegebene Adresse gilt ohne Raten übergeordneter Ordner (nur `/login` und `/login/index.php` am Ende schneidet moocp ab); bei falscher oder weiterleitender Adresse nennt die Passwort-Anmeldung klar die Ursache, und ein gespeichertes Passwort gilt nur bei gleicher Adresse.
- Neu: Anmeldung über die Moodle-Seite im eigenen Browser für Konten, die es nur über einen Anbieter gibt (etwa IServ, Bildungscloud oder OpenID Connect): moocp schlägt sie vor, hält die Anmeldung auf Wunsch aufrecht, warnt vor dem Ablauf und bittet danach um die neue Anmeldung; „Abmelden“ beendet die Sitzung auch in Moodle.
- Interaktive Elemente, Code in Texten, Fragen, Wikis, Wiederherstellen und Plugins: Code ohne Abschottung (etwa ein Element mit Vollbild oder Herunterladen) lässt sich nach Ihrer Zustimmung in einem roten Warnfenster für einen einzelnen Vorgang schreiben.
- Wiki: Seiten mit Bildern und Dateien lassen sich schreiben; ersetzt eine Seite eine Datei, die andere Seiten einbinden, fragt moocp vorher. Rahmen (etwa Videos oder interaktive Elemente) entfernt Moodle in Wikiseiten, moocp weist sie ab; die Rückleseprobe meldet jetzt auch Bilder und Dateien, die Moodle weglässt.
- Druckaufbereitung: moocp bringt die Vorlage für ausgedruckte Moodle-Seiten (Kopf mit Kurs, Titel und Logo, Fuß mit Schule, Seite und Datum) mit, prüft nach der Anmeldung, ob und in welcher Version sie auf Ihrer Moodle-Instanz eingerichtet ist, und erzeugt in den Einstellungen die Snippets für die Moodle-Administration – mit Schulname, Logo (auch das Logo der Moodle-Seite in Originalauflösung) und Schriften.
- Fenster: moocp öffnet sich in der Größe und an der Stelle, an der es zuletzt geschlossen wurde.
- Plugins: Läuft ein frisch zugestimmtes Plugin erst nach einem Neustart, fragt moocp „Jetzt neu starten“ oder „Später“; bei „Später“ bleibt auf der Karte des Plugins der Knopf „moocp neu starten“, bis das Plugin läuft. Arbeitet moocp gerade oder wartet eine Freigabe, fragt es vor dem Neustart noch einmal.
- Plugins: Ein Plugin kann viele gleichartige Schreibvorgänge in einer einzigen Freigabe vorlegen, mit einer Zeile je Vorgang zum Durchlesen, statt Sie je Vorgang einzeln zu fragen.
- Fortschrittslisten: Fälligkeitsdaten werden mitgelesen und lassen sich beim Anlegen und Ändern setzen oder entfernen; ganze Blöcke lassen sich samt ihren eingerückten Einträgen in einem Schritt verschieben, ohne den Lernfortschritt zu verlieren.

### 🔒 Sicherheit und Datenschutz
- Fragen ersetzen: Gesperrte Tests verhindern das Ersetzen; bei unklarem Ausgang eines Platztauschs bleibt der betroffene Test gesperrt.
- Bildschirmfotos: Der Browser erreicht nur noch die App. Verbindungen, die er am Abfangen der Anfragen vorbei aufbauen wollte (etwa zur Vorbereitung, aus fremden Rahmen, per WebSocket oder WebRTC), und sein Hintergrundverkehr enden an einem gesperrten Proxy der App und stehen im Protokoll; Rechnernamen löst er nicht mehr auf. Popups, die eine Richtlinie der Schule erlaubt, schließt moocp sofort, bevor ihre Seite etwas ausführt. Nur MathJax läuft über einen Tunnel der App. Vor jedem Bild prüft die App, dass der Browser den Proxy benutzt, sonst gibt es kein Bild. Legt die Verwaltung des Rechners per Richtlinie einen Proxy für den Browser fest, nimmt moocp diesen Browser für Bildschirmfotos nicht und nennt Browser und Richtlinie in der Meldung.
- Dateien im Quelltext: Ein Dateiname mit Pfad (etwa `..%2F..%2Fx`) lässt keine Datei von außerhalb des Ordners dateien/ mehr einlesen und hochladen; moocp bricht vorher ab. Beim Lesen aus Moodle und beim Reparieren aus einer Sicherung speichert moocp Dateien mit solchen Namen nicht mehr außerhalb des Arbeitsordners.
- Plugins: Code ohne Abschottung, den ein Plugin über eine Zusatzadresse in ein Formular schreiben will, sendet moocp nur noch nach Ihrer Zustimmung.
- Plugins: Schreibt ein Plugin über eine seiner Zusatzadressen in Moodle, fragt moocp auf den Stufen „mittel“ und „alle“ immer; ein Plugin kann die Frage nicht mehr auf „alle“ verschieben.
- Interaktive Elemente: Ein neuer Rahmen, der dem Element zusätzliche Rechte gibt (etwa Vollbild, Zwischenablage oder Kamera), wird nicht mehr geschrieben; auch eine Sicherung mit einem solchen Rahmen stellt moocp nicht wieder her.
- Anmeldung: Beim Wechsel auf die Anmeldung im Browser bleiben keine gespeicherten Anmeldedaten mehr zurück; lassen sie sich nicht löschen, sagt moocp das und wechselt nicht.
- Wiki, Bücher, Boards, Kanban-Boards, Gruppierungen, STACK-Varianten, Fortschrittslisten, Bewertungsschemata und Tests: Ändert sich der betroffene Stand in Moodle während der Freigabe, wird nichts geschrieben.
- Wiki, Bücher, Boards, Kanban-Boards, Gruppierungen, STACK-Varianten, Fortschrittslisten, Bewertungsschemata und Tests: Bleibt der Ausgang einer Änderung unklar, sperrt moocp weitere Änderungen daran, bis Sie die Sperre aufheben. Fortschrittslisten und Bewertungsschemata bleiben bei eindeutiger Ablehnung ohne vorherige Änderung bearbeitbar.
- Aktivitäten anlegen und Kurshinweise (CLAUDE.md): Ändert sich der Stand während der Freigabe, wird nichts geschrieben; bleibt der Ausgang unklar, sperrt moocp den ganzen Kurs für weitere Schreibvorgänge (Anlegen, Verschieben, Duplizieren, Abschnitte anlegen, Kurshinweise), bis Sie die Sperre in der App aufheben.
- Fragenkategorien anlegen: Ändert sich der Stand der Fragensammlung während der Freigabe, wird nichts angelegt; bleibt der Ausgang unklar, sperrt moocp weitere Änderungen am Inhalt der Fragensammlung, bis Sie die Sperre aufheben.
- Fragen verschieben, neue Fragenversionen und Rundlaufprobe: Offene Sperren halten den Auftrag schon vor der Freigabe an; ändert sich während der Freigabe eine der betroffenen Fragen, wird nichts geschrieben, und ein unklarer Ausgang beim Verschieben oder Zurücklesen sperrt die Frage, bis Sie die Sperre aufheben (meldet Moodle beim Verschieben einen Fehler, bleibt die Frage auch dann gesperrt, wenn sie danach im Ziel steht).
- Fragen importieren und löschen: Offene Sperren halten den Auftrag schon vor der Freigabe an; ändert sich während der Freigabe die Zielkategorie beim Import, wird nichts importiert, und ein unklarer Ausgang beim Importieren oder Löschen sperrt weitere Änderungen an der Fragensammlung bzw. an der betroffenen Frage, bis Sie die Sperre aufheben (eindeutige Ablehnungen durch Moodle sperren nicht).
- Sichtbarkeit setzen und Verschieben: Offene Sperren halten den Auftrag schon vor der Freigabe an; ändert sich während der Freigabe der betroffene Stand in Moodle, wird nichts geschrieben, und ein unklarer Ausgang sperrt weitere Änderungen an der Aktivität bzw. am Abschnitt (Sichtbarkeit) oder an der Kursstruktur (Verschieben), bis Sie die Sperre aufheben (eindeutige Ablehnungen durch Moodle sperren nicht).
- Duplizieren, Abschnitte anlegen und Löschen: Offene Sperren halten den Auftrag schon vor der Freigabe an; ändert sich während der Freigabe der betroffene Stand in Moodle, wird nichts geschrieben, und ein unklarer Ausgang sperrt weitere Änderungen an der Kursstruktur (Duplizieren, Abschnitte anlegen) bzw. an der Aktivität oder am Abschnitt (Löschen), bis Sie die Sperre aufheben (eindeutige Ablehnungen durch Moodle sperren nicht).
- Lernlandkarten-Ziele ändern: Offene Sperren halten den Auftrag schon vor der Freigabe an; ändert sich während der Freigabe der Stand der Karte oder eines beteiligten Ziels in Moodle, wird nichts geschrieben, und ein unklarer Ausgang beim Speichern oder Zurücklesen sperrt weitere Änderungen an der Karte, bis Sie die Sperre aufheben (eindeutige Ablehnungen durch Moodle sperren nicht). Die Frage nach der Freigabe bleibt auf jeder Stufe.
- Anmeldung: moocp sendet das Passwort erst, wenn Moodle seine Adresse bestätigt, und fragt nur noch Adressen genau dieser Instanz an.
- Anmeldung: Gespeicherte Adressen mit Benutzerkennung, „..“ oder unzulässig kodierten Zeichen im Pfad gelten als ungültig.
- Anmeldung: Ein von Moodle abgelehntes gespeichertes Passwort geht nicht noch einmal hinaus, auch nicht beim Profilwechsel kurz nach dem Start, nach „Anmelden“ im Anschluss an „nicht erreichbar“ oder nach einer abgelehnten Neuanmeldung im Hintergrund; ein Profilwechsel während der Anmeldung beim Start sendet keine fremden Eingaben mehr an dieses Moodle.

### 🔧 Verbesserungen
- Über moocp: Copyright- und Lizenzhinweis auf Moodle in Niedersachsen e. V., die Hauptbetreuer und weitere Mitwirkende aktualisiert.
- Anmeldung mit Passwort: Antwortet Moodle vorübergehend mit einem Serverfehler oder zu vielen Anfragen (429, 5xx), meldet moocp die Störung mit Statusnummer statt „unter dieser Adresse antwortet kein Moodle“.
- Moodle-Profile: „Profil löschen“ (rot, mit Rückfrage) steht jetzt im Dialog „Profil bearbeiten“; jedes Profil lässt sich löschen, auch das erste und das einzige, und „Profil bearbeiten“ gibt es auch mit nur einem Profil.
- Einstellungen: öffnen sich als ganze Seite mit den Kategorien links und ihrem Inhalt rechts; KI-Werkzeuge, Plugins und offene Sperren stehen direkt dort statt in eigenen Dialogen, eine Zahl zeigt, was auf Sie wartet, und „Über moocp“ ist eine der Kategorien.
- Wiki, Bücher, Boards, Kanban-Boards, Gruppierungen, Fortschrittslisten und Tests: Scheitert einer von mehreren Schreibschritten, nennt die Antwort, was ausgeführt wurde und was jetzt in Moodle steht. Bei Fortschrittslisten stoppt der Auftrag bei der ersten Abweichung.
- Sammeländerungen und Links setzen: Scheitert eine von mehreren Seiten, liest moocp trotzdem zurück und nennt je Seite den Stand (ausgeführt, gescheitert, unklar oder nicht versucht).
- Fragenkategorien: Scheitert beim gleichzeitigen Verschieben und Umbenennen ein Schritt, nennt die Antwort je Schritt den Stand (ausgeführt, gescheitert, unklar oder nicht versucht); Abweichungen nach einem angenommenen Formular sperren die Kategorie nicht mehr, da der Stand aus der Rückleseprobe bekannt ist.
- Fragen verschieben und neue Fragenversionen: Scheitert bei mehreren Fragen ein Schritt, nennt die Antwort je Frage den Stand (ausgeführt, gescheitert, unklar oder nicht versucht).
- Fragen importieren, neue Fragenversionen und Fragen löschen: Bleibt der Ausgang unklar (etwa Serverfehler oder Verbindungsabbruch), liest moocp trotzdem zurück und nennt, was Moodle jetzt zeigt; die Sperre bleibt bestehen.
- Fragen löschen: Scheitert bei mehreren Fragen eine Löschung, nennt die Antwort je Frage den Stand (ausgeführt, gescheitert, unklar oder nicht versucht) und bricht für die übrigen Fragen ab.
- Sichtbarkeit setzen und Verschieben: Scheitert bei mehreren Schritten einer (Abschnitt sichtbar machen samt Wiederherstellen von „ohne Link“ oder Verschieben samt Einrückung), nennt die Antwort je Schritt den Stand (ausgeführt, gescheitert, unklar oder nicht versucht).
- Duplizieren, Abschnitte anlegen und Löschen: Scheitert bei mehreren Schritten einer (Duplizieren samt Verbergen, Abschnitt anlegen samt Verbergen und Benennen oder Löschen eines Unterabschnitts samt verwaistem Abschnitt), nennt die Antwort je Schritt den Stand (ausgeführt, gescheitert, unklar oder nicht versucht) und liest das Ergebnis zurück.
- Kurse, Aktivitäten, Fragen und Tests: Verweigert Moodle dem in moocp angemeldeten Konto den Zugriff, nennt die Meldung jetzt das als Grund, mit dem Hinweis auf ein anderes Konto im Browser, statt einer falschen Ursache.
- Sichtbarkeit, Fragen und Aktivitäten anlegen: Klarere Meldungen bei Aktivitäten in verborgenen Abschnitten, bei Auswahlfeldern mit Groß-/Kleinschreibung in Fragen und bei fehlenden Moodle-Plugins.
- Fragen: Beim Planen von Rechenaufgaben fragt Claude, ob Ergebnisse mit Vorsilbe (mA statt 0,07 A) stehen und ob Sie die Rundung vorschreiben oder Claude sie vorschlägt.
- Skills: In Plänen, Rückfragen und Berichten schreibt Claude „Aktivität Aufgabe“, wenn die Moodle-Aktivität gemeint ist, und „Arbeitsauftrag“ oder „Aufgabentext“ für den Inhalt, statt „Aufgabe“ allein.
- Bedienung: Scrollbare Bereiche in App und Installer zeigen ihre Bildlaufleisten dauerhaft an.
- Sicherungen: Bricht die Sicherung eines ganzen Kurses ab, weil Moodle andere Aktivitäten zur Auswahl stellt als die Kursübersicht, nennt die Meldung die abweichenden Aktivitäten.

### 🐛 Fehlerbehebungen
- KI-Werkzeuge: Läuft moocp schon, ein Profil ist aber nicht angemeldet (etwa nach einem Neustart bei der Anmeldung im Browser), antwortet die Brücke sofort „Profil … ist nicht angemeldet“, statt fünf Minuten still zu warten; `status` hängt dann ebenfalls nicht mehr.
- Bildschirmfotos unter macOS: Chrome fragt nicht mehr nach dem Schlüsselbund („Chrome Safe Storage“); die Aufnahme braucht ihn nicht und startet ohne Wartezeit.
- Bildschirmfotos: Die App wartet, bis das Layout der Seite steht, und prüft nach der Aufnahme, dass der Inhalt nicht verrutscht ist; sonst gibt es keinen abgeschnittenen Ausschnitt mehr (Textanfänge links fehlten).
- Sicherungen und Plugins: Lässt sich eine heruntergeladene Datei nicht speichern (etwa weil der Ordner fehlt, die Platte voll ist oder Rechte fehlen), sagt moocp das, statt einen Abbruch der Verbindung zu Moodle zu melden.
- Lernsituationen: Die SchuCu-Tabelle sieht auf jeder Moodle-Instanz gleich aus, auch ohne zusätzliches CSS für ihre Klassen.
- Anmeldung: Lehnt Moodle das gespeicherte Passwort ab und lässt es sich nicht löschen (etwa bei gesperrtem Schlüsselbund), sendet die App es auch nach einem Neustart nicht wieder; die Zuordnung zur Instanzadresse wird zuerst entfernt. Lässt sich gar nichts entfernen, sagt das Fenster das, auch für Profile im Hintergrund.
- Anmeldung: Fehlt das gespeicherte Passwort, sagt das Fenster das, statt „Adresse geändert oder Zuordnung unbekannt“; hat Moodle es in diesem Lauf abgelehnt, sagt das Fenster auch das.
- Anmeldung: „Anmelden“ lässt sich erst klicken, wenn Moodle-Adresse, Benutzername und Passwort eingetragen sind; eine ungültige Adresse markiert moocp rot und erklärt sie direkt am Feld, auch eine gespeicherte und auch für die Anmeldung im Browser.
- Anmeldung: Meldungen stehen oben in der Karte „Moodle-Anmeldung“, mit Farbe und Symbol nach Art, und bleiben auch in einem niedrigen Fenster sichtbar; sie lassen sich schließen. Leert moocp das Passwortfeld, weil die Adresse geändert wurde, sagt das Feld warum.
- Profile: „Moodle-Profil hinzufügen“ und „Moodle-Profil bearbeiten“ nehmen nur noch eine Moodle-Adresse an, mit der sich anmelden lässt (mit https://, wie im Browser); eine ungültige markiert das Fenster rot, mit demselben Hinweis wie die Anmeldung, und „Hinzufügen“ bzw. „Übernehmen“ bleibt gesperrt.
- Anmeldung: Lässt sich der Haken „Anmeldedaten speichern“ nicht speichern, zeigt er weiter den gespeicherten Stand, und das Fenster nennt den Grund; während einer Anmeldung lässt er sich nicht mehr umschalten.
- Wiederherstellung: Bei Moodle unter einem Unterordner meldet die Textprüfung Bilder und Dateien der eigenen Instanz nicht mehr fälschlich als Abweichung von der Quelle.
- Bildschirmfotos und Anmeldung im Browser: Unter Windows startet Microsoft Edge wieder, auch wenn Claude Code die App gestartet hat.
- Bewertungsschemata: Der Hinweis zum Umstellen der Methode passt jetzt zur eigenen Moodle-Instanz; abgelehnte neue Schemata melden keine Kriterien mehr als gelesen, und mehrere Moodle-Meldungen stehen getrennt.
- Fortschrittslisten: Links werden beim Anlegen und Ändern wie in Moodle normalisiert zurückgelesen und geprüft; Abweichungen bei Link oder „In neuem Fenster öffnen“ werden einzeln gemeldet.
- Sichern und Übertragen: Die Auswahl bricht in Abschnitten mit Unterabschnitten nicht mehr ab; ein gewählter Unterabschnitt kommt samt Inhalt mit.
- Fragen: „Ändern“ aus einem veralteten Stand überschreibt keine inzwischen gespeicherte neuere Version mehr, sondern bricht ab.
- Fragen: Ein abschließender Zeilenumbruch im bearbeiteten Fragetext führt beim Ändern nicht mehr zu einer falschen Abweichungsmeldung.
- Boards: Wird an einer Notiz nur der Titel oder nur der Inhalt geändert, bleiben das andere Feld und der Anhang erhalten.
- Fragen: Die Rundlaufprobe meldet nach dem Import weniger falsche Abweichungen, besonders bei STACK.
- Sichern: Fragensammlungen lassen sich sichern, allein oder in einer Auswahl, und Kurse mit Fragensammlung lassen sich wieder ganz sichern.
- Bildergalerien, Gruppenwahlen und Collabora: Voraussetzungen bestehender Aktivitäten lassen sich setzen, ändern und entfernen.
- Linux: Unter GNOME mit Wayland zeigt die laufende App im Dock wieder das moocp-Symbol.
- Bücher: In einem Buch mit verborgenen Kapiteln legt moocp kein Kapitel mehr an und löscht, verschiebt und ordnet keines. Verschieben gilt nur als bestätigt, wenn Reihenfolge und Ebenen stimmen.
- Bücher: Hält der Schutzdienst das Anlegen an, führt die Übergabe sicher zum selbst angelegten Kapitel.
- Gruppierungen, STACK-Varianten und Fortschrittslisten: Eine Seite, die sich in Moodle nicht laden lässt, wird beim Lesen und Schreiben als Fehler gemeldet statt als „keine“.
- STACK: Kommen weniger Varianten dazu als verlangt oder nicht die verlangte, gilt das nicht mehr als bestätigt.
- Tests: Abweichende Punkte oder Seitenaufteilungen werden nicht mehr als bestätigt gemeldet.
- Wiki: Eine Löschung gilt erst nach Prüfung der Seitenliste als bestätigt. Eine eindeutige Ablehnung durch Moodle sperrt das Wiki nicht.
- Wiki: Neue Seiten in einem Wiki mit festem Format werden angelegt, statt „Kein Erstellformular“ zu melden; die Seite entsteht erst nach Ihrer Freigabe.
- Fragensammlungen: Weist Moodle das Umbenennen oder Verschieben einer Kategorie ab, oder wurde es gar nicht erst abgeschickt, bleibt die Kategorie nicht mehr gesperrt.
- Fragen verschieben und Rundlaufprobe: Weist Moodle das Verschieben einer Frage oder das Entwurf-Speichern eindeutig ab (etwa fehlende Rechte oder abgelaufene Anmeldung), bleibt die Frage nicht mehr gesperrt.
- Sperren: Nach dem Aufheben einer Sperre meldet der Status nicht mehr fälschlich „nicht gespeichert“.
- Plugins: Die Werkzeuge eines Entwicklungs-Plugins kommen wieder bei den KI-Werkzeugen an.
- Gruppenwahl: Beschreibungstexte bestehender Aktivitäten lassen sich wieder ändern; Obergrenzen lassen sich je Gruppe oder für alle ausgewählten Gruppen setzen.
- Aktivitäten lesen: Bilder und Dateien mit wurzelrelativen Moodle-Adressen werden jetzt im Arbeitsordner abgelegt und in der Übersicht als eigene Dateien und Verweise erkannt.
- Wiederherstellung: Verweist ein Text auf eine Datei eines anderen Servers oder eines anderen Moodle-Ordners, liest die Anhangsprüfung nicht mehr die gleichnamige eigene Datei und meldet die Prüfung nicht mehr als vollständig.
- Aktivitäten lesen: Bilder mit groß geschriebenem `SRC` oder ohne Anführungszeichen werden im Arbeitsordner abgelegt; Adressen in `data-src` gelten nicht mehr als Dateien des Texts.
- Übertragen, Wiederherstellen und Anhänge reparieren: Neue Auswahlen aus demselben Quellkurs werden nicht mehr abgewiesen, Hinweise und Beschreibungen passen zum Ablauf, und neu entstandene leere Abschnitte im Zielkurs stehen im Bericht.

## 0.13.0

### ⚠️ Nach dem Update beachten
- Updates: Das ist eine stabile Version, und moocp bleibt bei stabilen Versionen. Wer die neuesten Änderungen früher möchte, muss das selbst einschalten: Einstellungen (⚙️ Zahnrad) → „Update-Kanal“ → „Testversionen (Nightly)“. Nightlies sind deutlich weniger geprüft; zurück geht es an derselben Stelle.
- KI-Werkzeuge: moocp bietet an, die Einträge zu erneuern. Bitte „Aktualisieren“ wählen und das KI-Werkzeug neu starten.
- Anmeldung: Sie müssen sich einmal von Hand anmelden, danach wird das Passwort wieder gespeichert.

### 🚀 Neu
- Plattformen: moocp für Linux (Debian 13; Installer, AppImage, Debian-Paket) und für den Mac (ab macOS 12, Apple Silicon und Intel); wie man die App auf dem Mac beim ersten Start freigibt, zeigt die README.
- KI-Werkzeuge: Google Antigravity (Desktop-App, IDE und CLI) wird unterstützt.
- Updates: Wahl zwischen stabilen Versionen und Testversionen (Nightly), mit Rückweg zu Stabil.
- Fragen: Bestehende Fragen als neue Version einspielen, wo Moodle das Plugin „Import question as new version“ hat.
- Fragen: Jeden Fragetyp Ihres Moodle anlegen, wenn er die Prüfung besteht, mit Fragetyp-Notizen.
- Fragensammlungen: Fragen und Kategorien verschieben, Kategorien umbenennen.
- Fragen und Fragensammlungen löschen, immer mit Freigabe und vorheriger XML-Sicherung.
- Kursstruktur: Aktivitäten ein- und ausrücken.
- Sicherungen: Zurückgebliebene Sicherungsdateien in Moodle löschen.
- Wiederherstellung: Fehlende oder abweichende Bilder und Anhänge reparieren.
- Gruppenwahl und Bildergalerie: Beschreibungstext und normale Optionen bearbeiten; Bild- und Dateiänderungen bleiben gesperrt.

### 🔒 Sicherheit und Datenschutz
- Mehrere Benutzerkonten auf einem Rechner: Verbindung zu den KI-Werkzeugen, Browser für Bildschirmfotos sowie unter Linux Arbeitsordner und Plugin-Downloads sind nur für das eigene Konto erreichbar.
- KI-Werkzeuge: Verbindung ohne Schlüssel in deren Konfiguration.
- Anmeldung: Gespeicherte Anmeldedaten gelten nur für die Moodle-Adresse, an der sie gespeichert wurden.
- Plugins: Bei einem möglichen Namen oder geschützten Pfad in einer Antwort entscheiden Sie.

### 🔧 Verbesserungen
- Fragen: Jeder Import wird aus Moodle zurückgelesen und geprüft.
- Tests: Anzeige, ob Fragen aus einer geteilten Fragensammlung stammen.
- Wiederherstellung: Texte, Links und Anhänge werden mit der Sicherung verglichen.
- Speichern: Klare Meldung bei unklarem Ausgang; die Sperre heben Sie selbst in der App auf.
- Lernsituation: Selbstprüfung ohne Python.
- Lernlandkarten: Status je Ort in der Übersicht; gleich benannte Optionen und geänderte Kartenkopien werden erkannt.
- Moodle-Profile: Beim Start Anmeldung aller Profile mit gespeicherten Anmeldedaten.
- Kurskonventionen: Das CLAUDE-Verzeichnis steht am Anfang seines Abschnitts.
- KI-Werkzeuge einrichten: Der Dialog sagt, wo die Verbindung wirkt.
- Über moocp: Die vollständige Version lässt sich kopieren.

### 🐛 Fehlerbehebungen
- Lesen: Abgebrochene oder hängende Abrufe blockieren nichts mehr, der zuletzt gelesene Stand bleibt erhalten.
- Speichern: Wurde während der Freigabe neu gelesen, wird keine Seite des Stapels gespeichert.
- Freigaben: Dialoge mit Haken sind vollständig lesbar.
- Einrichtung (Mac): Codex wird auch gefunden, wenn es nur in der ChatGPT-App installiert ist.
- Einstellungen: Beim Versionswechsel geht nichts verloren.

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
