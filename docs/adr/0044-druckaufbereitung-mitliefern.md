# E44 moocp liefert die Druckaufbereitung mit und prüft ihre Version

Status: gilt. Ergänzt [E16](0016-druckaufbereitung-erkennen.md) (erkennen) und [E19](0019-updates.md) (Update-Suche mit Anlass). Die Arbeitsregeln für die Vorlage selbst stehen in `docs/druckaufbereitung.md`.

## Entscheidung

**Quelle.** Die Vorlagen der Druckaufbereitung (ein Skript für „Zusätzliches HTML“, ein Stylesheet für das Theme) liegen in diesem Repository unter `assets/druckaufbereitung/quelle/` und sind die einzige Quelle. moocp liefert die ohne Kommentare und Einrückung erzeugten Dateien mit (`assets/druckaufbereitung/druckaufbereitung.js` und `.css`). Gekürzt wird mit einem eigenen kleinen Zerleger in Dart (`lib/print_preparation/source_strip.dart`), der Zeichenketten, Regex-Literale und `url(...)` unberührt lässt und bei allem Unbekannten laut abbricht (Backtick, offener Kommentar). Einen Minifier gibt es nicht: Er hieße Node im Bau, und es kommt auf den Umfang nicht an. Zum Maßstab: Das Skript ist ohne Kommentare 26,8 KB groß (gzip 8,2 KB), weit unter dem, was ein Moodle-Textfeld fasst.

**Version.** Die Vorlage trägt eine ganze Zahl. Die Formatzeilen sind eine feste Zusage an alle Instanzen, die je ein Snippet eingefügt haben; sie ändern sich nie:

- im Skript genau eine Zeile `var AB_VERSION = n;`
- im Stylesheet genau eine Zeile `--ab-version: n;` in `:root`
- die Marken `BEGINN moocp-Druckaufbereitung, Version n` und `ENDE moocp-Druckaufbereitung, Version n` (HTML-Kommentar im Snippet, Kommentar im CSS), damit die Administration beim Ersetzen weiß, welcher Bereich es ist
- die Platzhalter der Vorlage: `__SCHULE__`, `__THEMA_MIT_ABSCHNITT__`, `__AUSRICHTUNG_FRAGEN__`, `__LOGO__`, je genau einmal

`printPreparationVersion` (`lib/print_preparation/version.dart`) ist die Version, die diese moocp mitbringt. Sie steigt, wenn sich die Vorlagen in diesem Repository ändern, und nur dann; Schulname, Logo und die zwei Schalter eines Snippets ändern sie nicht. Ein Test hält Version und erzeugte Dateien zusammen (Fingerabdruck je Version).

**Prüfung.** Nach einer ausdrücklichen Anmeldung der Lehrkraft (E7, E41; nicht bei einer stillen Neuanmeldung) liest moocp aus der Anmeldeseite, die es dabei ohnehin erhält, das Skript (`var AB_VERSION`, Schulname, Schalter) und fragt danach genau einmal das Stylesheet des Themes der Anmeldeseite ab, um dort `--ab-version` und `--ab-logo` zu lesen. Die Positivliste (E3) hat dafür eine eigene Regel: `GET /theme/styles.php/<theme>/<rev>/all` (auch `all-rtl`), ohne Parameter, nur zur Versionsprüfung der Druckaufbereitung. Die Regel gilt nicht für Plugins (kein `lesend`). Die Sperrliste geht wie immer vor, die Anfrage steht im Protokoll (A4), und gelesen wird höchstens bis zu einer festen Größe. Das Stylesheet ist eine öffentliche Seite des Themes ohne Personendaten (A1). Geprüft wird das Theme der Anmeldeseite, weil moocp nur dieses kennt; ein Kurs mit anderem Theme kann ein anderes Stylesheet laden, die Versionsprüfung ist deshalb ein Hinweis, kein Beweis. Das Lesen setzt den Stand der Instanz; „Erneut prüfen“ in den Einstellungen liest Anmeldeseite und Stylesheet neu.

**Zustände.** Aus Skript-Version, Stylesheet-Version und erwarteter Version folgt, in dieser Rangfolge:

1. irgendeine gefundene Version ist größer als die erwartete: **neuer**
2. beide fehlen: **nicht eingerichtet**
3. beide gleich der erwarteten: **eingerichtet** (aktuell)
4. beide gleich und kleiner: **veraltet**
5. sonst **unvollständig**: nur eines von beiden da, zwei verschiedene Versionen, oder das Skript mehrfach eingefügt (zwei verschiedene `AB_VERSION`-Werte)

Fehlt ein Skript ohne `AB_VERSION`, aber mit `ab-print-root`, gilt es als Version 0. Lässt sich das Stylesheet nicht prüfen (Fehler, zu groß, gesperrt, vorläufiges Stylesheet ohne Zwischenspeicher), entscheidet das Skript allein, mit dem Vermerk „Stylesheet nicht prüfbar“ im Protokoll und in den Einstellungen; für das Stylesheet gibt es dann keinen Hinweis. Ein Stylesheet, dem die Marken fehlen und das nicht zwischenspeicherbar ist (`Cache-Control: no-cache`/`no-store`, kein `ETag`), ist vorläufig und zählt als nicht prüfbar, weil es nach dem Zwischenspeichern anders aussehen kann. Das Protokoll bekommt genau eine Zeile je Prüfung. `status` meldet den Zustand; die Skills richten sich bei jeder erkannten Version nach den Klassen der Vorlage (`references/drucken.md`).

**Hinweis.** Nach einer Anmeldung zeigt moocp einmal einen Hinweis, wenn der Zustand nicht „eingerichtet“ ist: bei nicht eingerichtet, veraltet und unvollständig als Dialog mit „Einstellungen öffnen“ und „OK“. Der Hinweis erscheint nie zweimal für denselben Schlüssel je Profil (`Zustand|Skriptversion|Stylesheet-Version oder ?|erwartete Version`; das Gesehene steht in den Einstellungen) und nie über einem anderen Dialog; für ein Profil im Hintergrund kommt er erst, wenn es gewählt wird, und beim Start erst nach dem Startablauf. Ändert die Administration etwas, ändert sich der Schlüssel, und der nächste Hinweis ist wieder neu.

**Neuer als moocp (ergänzt E19).** Findet moocp eine Version, die es nicht kennt, ist vermutlich diese moocp zu alt. Dann sucht sie nach einer neueren moocp-Version, aber nur mit Zustimmung wie überall in E19: Hat die Lehrkraft „täglich suchen“ an, sucht sie sofort, wie eine Suche von Hand, ohne Tagesvermerk. Sonst fragt der Hinweis „Jetzt bei GitHub nach einer neuen moocp-Version suchen?“; „Jetzt suchen“ gilt als Ja für diese eine Suche, „OK“ lässt es. Kann diese moocp nicht suchen (Entwicklerbau, `--kein-update`, nicht aus dem Paket), sagt der Hinweis nur „Bitte moocp aktualisieren“. Der Update-Dialog nennt als Grund die gefundene und die bekannte Version; gibt es nichts Neueres, sagt moocp das. Lehnt die Lehrkraft das Update ab, ist das so: Eine abweichende Version der Druckaufbereitung bringt moocp nicht zum Absturz, und der Ausdruck in Moodle ist davon nicht betroffen. Bei „neuer“ zeigt die Kategorie keine Snippets (sie wären älter als das, was läuft) und bietet „Nach Updates suchen“ an.

**Snippets.** In den Einstellungen („Druckaufbereitung“) erzeugt moocp für die Administration ein HTML-Snippet und ein CSS-Snippet; beides sind fertige Texte zum Kopieren, mit Anleitung, wo sie in Moodle hingehören. moocp schreibt nie selbst in Moodle (A9, Adminbereich).

- **Zustandslos.** Die Eingaben (Schulname, Logo, die zwei Schalter) werden nicht gespeichert, nur beim Öffnen der Kategorie aus dem gelesenen Stand vorbelegt: Schulname und Schalter aus dem Skript der Anmeldeseite, das Logo aus dem Stylesheet. Das Snippet auf der Instanz ist die einzige Wahrheit; eine zweite Kopie in moocp könnte abweichen. Ohne gelesenen Wert bleibt das Feld leer (Schalter an).
- **Pflichtfelder.** Ohne Schulname und gültiges Logo erzeugt moocp keines von beiden Snippets: Das Logo steht im CSS, der Name im Skript, und beide gehören zusammen.
- **Schulname** höchstens 80 Zeichen, steht unten links auf jedem Blatt. Im Skript steht er als JavaScript-Zeichenkette; alles außer ASCII 0x20–0x7E sowie `"`, `\`, `<` und Steuerzeichen als `\uXXXX`.
- **ASCII.** Beide Snippets bestehen nur aus ASCII, weil Moodles Eingabefelder die Kodierung sonst zerlegen können; im CSS wird Nicht-ASCII als `\00XXXX` geschrieben.
- **Logo** ist entweder eine Bilddatei (PNG, JPEG, SVG; Wahl über den Dateidialog, erkannt an den ersten Bytes, nicht an der Endung) oder eine https-Adresse. Eine Datei wird als Daten-URI ins CSS eingebettet: Warnung ab 50 KB, Ablehnung über 1 MB, Hinweis bei einem Rasterbild unter 200 px Höhe (gedruckt 1,7 cm, bei 300 dpi rund 200 px). Eine Adresse nimmt moocp nur als https mit Rechner, ohne Benutzerkennung, Leerraum, `"` und `\` an und lädt sie nie selbst (A2, A9: kein Abruf, den die Positivliste nicht kennt). Liegt sie auf einem fremden Rechner, warnt die Kategorie vor dem Datenschutz: Jeder Browser, der den Ausdruck aufbaut, ruft das Logo dort ab, und der Betreiber erfährt die IP-Adresse der druckenden Person.
- **Rücklesen.** Was moocp erzeugt, liest dieselbe Logik wieder (Rundlauf im Test); so erkennt es auch von Hand veränderte oder verkürzte Snippets, soweit die Formatzeilen stehen. Das Stylesheet kann Moodle beim Zusammenfassen umschreiben (Minifier: Leerzeichen und Anführungszeichen um `url(...)` fehlen); die Leselogik verträgt das.

**Einfügeorte** nennt moocp wörtlich, damit niemand raten muss: HTML unter „Website-Administration > Darstellung > Zusätzliches HTML > Vor dem Schließen des BODY-Tags“; CSS bei den Themes Boost und Classic unter „Website-Administration > Darstellung > Designs > <Theme> > Erweiterte Einstellungen > Raw SCSS“, bei anderen Themes im Feld für eigenes SCSS oder CSS in den Einstellungen des Themes. Dazu: Den bisherigen Bereich von BEGINN bis ENDE ersetzen, sonst ans Ende anhängen; speichern.

**Datenschutz und Zugang.** Kein Personenbezug (A1): Weder Skript noch Stylesheet noch Anmeldeseite enthalten welchen. Die Anmeldeseite wird nicht zusätzlich angefragt; zusätzlich kommt nur das Stylesheet des Themes dazu. Nichts davon läuft über die KI.

## Verworfen

- **Die Version in einem Kommentar des Skripts oder Stylesheets.** Moodles Minifier und Theme-Zusammenfassung entfernen Kommentare; ein Kommentar überlebt nicht, eine Variable (`--ab-version`) und eine Zuweisung im Skript schon. Die Marken BEGINN und ENDE sind Kommentare, aber nur Hilfe für Menschen beim Ersetzen, nie Träger der Version.
- **Das Logo der Moodle-Seite verwenden** (das Theme kennt es schon). Es hat meist eine kleine Auflösung und ist für den Druck nicht gedacht; die Kategorie nimmt eine Datei oder Adresse.
- **Das Logo nur von der eigenen Instanz zulassen.** Viele Schulen haben es auf der Homepage der Schule; die Datenschutzwarnung ersetzt den Zwang.
- **Eingaben speichern** (Schulname, Logo, Schalter je Profil). Eine Kopie neben dem Snippet auf der Instanz würde abweichen, ohne dass es jemand merkt.
- **Dass moocp in den Moodle-Adminbereich schreibt** und das Snippet selbst einträgt (A9). Auch mit Zustimmung nicht: Es wäre ein Schreiben in die Konfiguration der ganzen Instanz mit Rechten, die ein Lehrkonto nicht hat.
- **Ein Minifier, Node oder eine zweite Werkzeugkette** im Bau. Ein kleiner Zerleger in Dart genügt; die Kürzung betrifft nur Kommentare und Einrückung, nicht Namen.
- **Die Quelle bei einer Schule** zu lassen, statt im Repository. Das Repository ist öffentlich (A11): Die mitgelieferte Vorlage enthält keinen Namen und kein Logo einer Schule, beides setzt die Administration beim Erzeugen des Snippets ein.
- **Eine Vorlagenwahl** (mehrere Druckvorlagen zur Auswahl): zurückgestellt, die Überlegungen stehen in `docs/druckaufbereitung.md`.
