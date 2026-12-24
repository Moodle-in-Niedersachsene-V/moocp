# Druckaufbereitung: Vorlage pflegen

Für Entwickler. Die Entscheidung dahinter steht in [E44](adr/0044-druckaufbereitung-mitliefern.md), das Erkennen in [E16](adr/0016-druckaufbereitung-erkennen.md). Die Nutzung für die Administration (Snippets erzeugen, Schriften wählen, einfügen) steht in der [README](../README.md), Teil „Druckaufbereitung einrichten“.

Die Druckaufbereitung lässt ausgedruckte Moodle-Seiten wie ein Arbeitsblatt aussehen: oben Kurs, Titel und Logo, unten Schule, „Seite x/y“ und Datum, Umbrüche an sinnvollen Stellen. Sie besteht aus einem Skript (Moodle-Feld „Zusätzliches HTML“) und einem Stylesheet (Theme). moocp liefert beide als Vorlage mit und erzeugt daraus die Snippets für eine Schule.

## Inhalt

- [Arbeitsregeln](#arbeitsregeln)
- [Dateien und Bau](#dateien-und-bau)
- [Die Version erhöhen](#die-version-erhöhen)
- [Funktionsweise](#funktionsweise)
- [Schriften](#schriften)
- [Fallstricke](#fallstricke)
- [Prüfen](#prüfen)
- [Zurückgestellt: Vorlagenwahl](#zurückgestellt-vorlagenwahl)

## Arbeitsregeln

- **Der Ausdruck darf nie ausfallen.** Wer auf Drucken klickt, steht vielleicht in zehn Minuten vor einer Klasse und braucht dreißig Blätter. Ein Ausdruck, der Inhalt verliert, abschneidet oder leere Blätter wirft, ist ein Totalausfall, schlimmer als ein Layout, das die Vorlage nicht ganz trifft. In jeder Entscheidung gilt die Rangfolge:
  1. **Nichts geht verloren.** Kein abgeschnittener Satz, keine verschluckte Tabelle, keine Zeichnung in Stücken, keine leere Seite.
  2. **Es ist benutzbar.** Umbrüche an sinnvollen Stellen, Kopf- und Fußzeile, „Seite x/y“ stimmt, Nummerierungen laufen durch.
  3. **Es ist schön.** Die Vorlage, gefüllte Blätter, keine Lücken.

  Wo 3 nicht zu erreichen ist, gilt 2; wo 2 nicht zu erreichen ist, bleibt 1 unverhandelbar. Lieber ein Blatt mehr, ein schlichterer Umbruch oder ein Hinweis vor dem Druck als ein Satz, der auf dem Papier fehlt. Ein stiller Verlust ist der einzige unentschuldbare Fehler: Man merkt ihn erst mit dem Stapel im Klassenraum.
- **Keine externen Ressourcen.** Kein CDN, keine nachgeladenen Bibliotheken, keine Schriften von fremden Servern und keine eingebundenen Schriften; alles läuft lokal im Browser. An einer Schule wäre alles andere ein Datenschutzproblem (A1, A11). Das Logo einer Schule ist die einzige Ausnahme, und sie setzt die Administration bewusst (E44).
- **Die erzeugten Dateien sind ASCII.** Moodles Eingabefelder können die Kodierung sonst zerlegen. In der Vorlage stehen Umlaute und ß im JavaScript als `\u00DF`, im CSS als `\0000DF`. Der Test `test/print_preparation_templates_test.dart` prüft es.
- **Das Verhalten ändert nur, wer es messen kann.** Die Vorlage ist Bestand mit deutschen Bezeichnern und Kommentaren; neue Zeilen sind Englisch (documentation.md, Regel 6).

## Dateien und Bau

| Datei | Zweck |
|---|---|
| `assets/druckaufbereitung/quelle/druckaufbereitung.js` | **Quelle** des Skripts, nur JavaScript ohne `<script>`. Hier wird editiert. |
| `assets/druckaufbereitung/quelle/druckaufbereitung.css` | **Quelle** des Stylesheets. |
| `assets/druckaufbereitung/druckaufbereitung.js`, `.css` | Erzeugt, ohne Kommentare und Einrückung; als Asset in der App. **Nicht von Hand ändern.** |
| `lib/print_preparation/source_strip.dart` | Der Zerleger, der die Kommentare entfernt (`stripJs`, `stripCss`). |
| `lib/print_preparation/version.dart` | `printPreparationVersion`, die Version, die diese moocp mitbringt. |
| `lib/print_preparation/format.dart` | Die Formatzeilen (`AB_VERSION`, `SCHULE`, die Schalter, `--ab-version`, `--ab-logo`, die Schriftzeilen) und das Muster des Theme-Stylesheets an einer Stelle: Schreiben (`snippets.dart`) und Lesen (`state.dart`) benutzen dieselben Muster. |
| `lib/print_preparation/state.dart`, `snippets.dart`, `logo.dart`, `fonts.dart` | Zustand lesen (`scriptFindingIn`, `cssFindingIn`, `evaluate`, `logLine`, `noticeKey`), Snippets erzeugen (`htmlSnippet`, `cssSnippet`), Logo prüfen (`checkLogoFile`, `checkLogoUrl`), das Moodle-Logo in Originalauflösung erkennen und prüfen (`moodleLogoIn`, `moodleLogoOf`, `checkMoodleLogoImage`), Schriftketten bauen und prüfen (`buildFontChain`, `fontChainError`). |
| `lib/plattform/schriften.dart` | Naht zu den Schriften dieses Rechners (`installedFonts`), ohne Paket; im Test ersetzbar. |
| `lib/print_preparation_section.dart`, `lib/print_preparation_notice.dart` | Die Kategorie „Druckaufbereitung“ der Einstellungen und der Hinweis nach der Anmeldung. |
| `lib/moodle/moodle_zugang.dart` | Die Prüfung nach der Anmeldung: `checkPrintPreparation`, `printPreparationState`. Die Positivlistenregel (`themeStylesheetPattern`) steht in `lib/moodle/positivliste/dateien.dart`. |
| `tool/print_preparation_build.dart` | Bau der erzeugten Dateien und der Testseiten. |
| `tool/print_preparation_testserver.dart` | Lokaler Server für die Testseiten. |
| `test/druckaufbereitung/hochkant.html`, `quer.html`, `umbruch.html` | Testseiten: bilden die Moodle-Struktur nach, Skript und Stylesheet eingebettet. |
| `test/druckaufbereitung/buchdruck.html` | Attrappe der Seite, die Moodles „Buch drucken“ ausgibt. |
| `test/druckaufbereitung/muster-logo.svg` | Neutrales Platzhalterlogo der Testseiten. |

Nach jeder Änderung an einer Quelle:

```bash
dart run tool/print_preparation_build.dart
```

Das schreibt die erzeugten Dateien und frischt die drei Testseiten auf. Von Hand geändert wird an den Testseiten nur der Rumpf zwischen `<!-- AB-RUMPF -->` und `<!-- /AB-RUMPF -->`; alles darum wird aus den erzeugten Dateien neu gesetzt, damit eine Testseite nie etwas anderes zeigt als das, was in Moodle steht. Der Test vergleicht die Testseiten mit einem frischen Bau.

Der Bau setzt für die Testseiten den Schulnamen „Muster-Schule Großstadt – Außenstelle“ ein (er prüft damit die `\uXXXX`-Escapes) und das Muster-Logo neben den Seiten.

Der Zerleger behält Zeilenumbrüche (Semikolon-Einfügung von JavaScript) und verbindet nie Zeilen. Er wirft bei Backtick, bei Zeilenfortsetzung in einer Zeichenkette und bei einem offenen Kommentar oder Literal am Dateiende; wer Schablonenzeichenketten braucht, erweitert zuerst den Zerleger samt Test. Das erzeugte CSS enthält außerhalb von Zeichenketten kein `//`, weil SCSS es als Kommentar läse.

## Die Version erhöhen

Ändert sich eine Vorlage, ändert sich die Version, und zwar in einem Zug:

1. `var AB_VERSION = n;` in der Skript-Quelle und `--ab-version: n;` in der CSS-Quelle auf dieselbe neue Zahl setzen.
2. `printPreparationVersion` in `lib/print_preparation/version.dart` auf diese Zahl setzen.
3. `dart run tool/print_preparation_build.dart`.
4. Den Fingerabdruck der neuen erzeugten Dateien in `fingerprints` in `test/print_preparation_templates_test.dart` eintragen (Schlüssel lückenlos 1 bis n). Der Test nennt ihn, wenn er nicht passt: „Vorlage geändert: Version erhöhen und Fingerabdruck eintragen“. Alte Einträge bleiben stehen.
5. `CHANGELOG.md`, falls eine Lehrkraft die Änderung merkt.

Nicht erhöht wird für Schulname, Logo, Schriften und die zwei Schalter: Das sind Werte des Snippets, nicht der Vorlage. Die Formatzeilen (`var AB_VERSION = n;`, `--ab-version: n;`, die Marken BEGINN und ENDE, die Platzhalter, die zwei Schriftzeilen) ändern sich nie; E44 sagt sie allen zu, die schon ein Snippet eingefügt haben.

## Funktionsweise

Das Skript baut beim Drucken einen Container `#ab-print-root` mit echten Seiten (`.ab-page`, 17 × 25,6 cm: die Fläche, die die `@page`-Ränder lassen; die obersten 0,6 cm sind ein Streifen nur für das Logo). Jede Seite trägt eigene Kopf- und Fußzeile, deshalb stimmt „Seite x/y“. Der Aufbau ist vollständig synchron, nur so läuft er in `beforeprint`; ein asynchroner Umbruch wie bei paged.js käme zu spät, der Druckdialog öffnet vorher.

- **Auslöser:** das Druckersymbol in `#usernavigation` (wo es das Element gibt; im Quiz-Layout `pagelayout-secure` nicht), abgefangenes Strg+P und `beforeprint` für den Druck aus dem Browsermenü und „Als PDF speichern“.
- **Querformat:** Eine Seite mit einem leeren `<div class="ab-quer"></div>` im Inhalt. Der Marker gilt für die ganze Seite; `@page` lässt sich nicht über eine Klasse umschalten, also hängt das Skript ein Stylesheet mit `size: A4 landscape` ein und räumt es wieder weg. Die Seitenhöhe steht nirgends als Zahl, das Skript misst sie.
- **Ausrichtung erfragen:** Ist `AUSRICHTUNG_FRAGEN` an, fragen Druckersymbol und Strg+P vor dem Aufbau nach Hochkant oder Quer, vorgeschlagen ist die Angabe der Seite. Im Druckdialog des Browsers wäre es zu spät: Die Blattmaße stehen dann schon im CSS.
- **Kopfzeile:** Thema ist der Kurs, ergänzt um den Abschnitt, wenn er etwas Neues beiträgt (`THEMA_MIT_ABSCHNITT`); erkannt am Linkziel im Breadcrumb (`/course/view.php`, `/course/section.php`), nicht an der Position. Titel ist die `h1`. Rechts steht das Logo (`--ab-logo`). Fußzeile: Schulname (`SCHULE`), „Seite x/y“, Druckdatum. Die Schriften kommen aus `--ab-font-body` (Text, auch Kopf- und Fußzeile über `--ab-font-meta`) und `--ab-font-head` (Überschriften).
- **Zeilenweises Trennen:** Ein Absatz, Listenpunkt oder eine Tabellenzeile, die höher ist als ein Blatt, wird wie in einer Textverarbeitung umbrochen. Wo die Zeilen liegen, sagt der Browser: Ein `Range` vom Textanfang bis zum n-ten Zeichen endet unten an der Zeile, in der er aufhört; per Halbierungssuche findet das Skript die größte Zeichenzahl, die noch passt. Mindestens zwei Zeilen bleiben stehen; die Fortsetzung trägt `ab-fortsetzung` und ist kein neuer Listenpunkt; eine Tabellenzeile wird zellenweise an derselben Höhe getrennt, vorher werden die Spaltenbreiten festgeschrieben.
- **Was sich nicht umbrechen lässt, wird verkleinert:** Bilder und eingebettete SVG-Zeichnungen (`--ab-bildhoehe`); eine SVG ist unteilbar.
- **Hausklassen für Inhalte:** `ab-loesungsplatz` (Schreiblinie) und `ab-loesungsplatz-2` (Karofeld, 2 cm, 0,5-cm-Kästchen), immer als leeres `div`, nie `span` (der Editor entfernt leere `span`) und nie mit Text darin; `ab-nur-drucken` (am Bildschirm unsichtbar, im Blatt sichtbar, mit `d-none d-print-block` als Rückfall ohne die Druckaufbereitung) und `ab-nicht-drucken`.
- **Medien:** Video, Audio und `iframe`/`object`/`embed` ersetzt das Skript durch einen kursiven Hinweis.
- **„Buch drucken“:** Moodle gibt für das Layout `embedded` das „Zusätzliche HTML“ nie aus; dort läuft das Skript also nicht. Deshalb fängt es auf der Buchseite den Klick auf „Buch drucken“ und „Kapitel drucken“ ab, holt die Druckseite per `fetch` vom selben Server, wartet auf die Bilder und baut die Kapitel auf. Schlägt etwas fehl, öffnet es Moodles eigene Druckseite.
- **Ohne Skript** greift ein schlichter Druck aus dem Stylesheet (Abschnitt 2 des Druckblocks, jede Regel mit `body:not(.ab-printing)`), der Moodle-Reste ausblendet; er bildet die Vorlage bewusst nicht nach und kann ersatzlos gelöscht werden.

## Schriften

Die Vorlage hat zwei Werte, `--ab-font-body` und `--ab-font-head`; die Schrift von Kopf- und Fußzeile ist kein eigener Wert, die Vorlage setzt `--ab-font-meta: var(--ab-font-body);`. Beide Zeilen stehen mit Platzhaltern (`__FONT_BODY__`, `__FONT_HEAD__`, je einmal) in der Quelle; der Wert steht erst im Snippet.

- **Keine eingebundenen Schriften.** Weder Daten-URI noch Webfont noch ein fremder Server. Eine Schrift muss auf dem druckenden Rechner installiert sein, sonst nimmt der Browser die Ersatzschrift der Kette. Jede Kette endet in einer allgemeinen Familie (`sans-serif`, `serif`) oder im Theme-Ausdruck.
- **Vorgabe** ist die Schrift des Moodle-Themes, `themeFontChain` in `lib/print_preparation/fonts.dart` (`var(--bs-body-font-family, var(--font-family-sans-serif, sans-serif))`: Bootstrap 5 und 4). Ob sie auf einer Instanz die richtige Schrift trifft, ist nicht gemessen. Die Futura-Ketten (`futuraBodyChain`, `futuraHeadChain`: die frühere Kette der Vorlage für Text und Überschriften) sind ein Vorschlag, „Futura-Stil“.
- **Die Kette ist Eingabe in ein Stylesheet** und deshalb streng geprüft (`fontChainError`): Schriftnamen in `"…"` oder `'…'` aus Buchstaben, Ziffern, Leerzeichen und `- _ .`, allgemeine Familien, Kommas und genau der Theme-Ausdruck; höchstens 400 Zeichen; `;`, `{`, `}`, `<`, `>`, `\`, `url(`, `//`, `/*` und Zeilenumbrüche sind verboten. `cssSnippet` prüft noch einmal und schreibt Nicht-ASCII als `\00XXXX` mit einem Leerzeichen dahinter (CSS verschluckt nach einem solchen Ausdruck genau ein Leerzeichen; ohne das eigene würde ein folgendes Leerzeichen verschwinden). Wer eine Regel lockert, bedenkt SCSS: ein `//` oder `;` verschluckt oder beendet mehr als die Zeile.
- **Die Kette baut `buildFontChain`:** der Name in Anführungszeichen, eine maßgleiche Ersatzschrift, wo bekannt (`fontSuggestions`: Arial, Calibri, Cambria, Times New Roman, Helvetica, Courier New und einige mehr), dann die allgemeine Familie; bei einer unbekannten Schrift entscheidet die Wahl „mit“ oder „ohne Serifen“.
- **Die Schriften des Rechners** liefert `installedFonts` in `lib/plattform/schriften.dart`: `reg query` auf die Schriftenschlüssel von HKCU und HKLM unter Windows (über PowerShell mit UTF-8-Ausgabe; eine Pipe liefert sonst die OEM-Codepage der Konsole, und Umlaute in Familiennamen kämen zerlegt an; Familiennamen werden nur um Zusätze wie „Bold“, „Italic“, „Regular“ gekürzt, nicht um „Black“, „Narrow“, „Medium“ oder „Light“, die eigene Familien sind), `system_profiler SPFontsDataType -json` auf dem Mac, `fc-list : family` unter Linux, jeweils über `kindprozess.dart`. Das Lesen der Ausgabe sind reine Funktionen, die der Test mit festen Beispielen prüft. Scheitert die Frage, ist die Liste leer.
- **Rücklesen:** `cssFindingIn` liest beide Werte, tolerant gegen den Minifier (ohne Leerzeichen, andere Anführungszeichen). Ein altes Stylesheet mit der Futura-Kette wird so zurückgelesen.

## Fallstricke

- **Die `.ab-page`-Stile stehen außerhalb von `@media print`.** Das Skript misst im normalen Kontext; stünden die Maße nur im Druckblock, wären alle Höhen 0, es entstünde nie ein Umbruch, und der Inhalt liefe über die Fußzeile.
- **Kein „leer“ über `textContent`.** Ein wiederholter Tabellenkopf macht eine Seite textlich nicht leer: Wechsel, neuer Kopf, Wechsel, Endlosschleife. Statt dessen ein Merker (`frisch`); `MAX_SEITEN` ist die Notbremse.
- **Ein Block kann das sichtbare Element selbst sein.** Eine Tabelle aus leeren Zellen, ein `hr` oder ein `input` auf oberster Ebene hat keinen Text; wer nur Nachkommen prüft, verschluckt ihn. `istLeer()` prüft das Element und seine Nachkommen, und die Liste `SICHTBAR_OHNE_TEXT` gilt an beiden Stellen (Blockschleife und Leerseiten-Entfernung).
- **Nicht nur das erste `.no-overflow`.** Zeigt eine Aktivität ihre Beschreibung im Kopf, steht dort schon eines; der Seiteninhalt folgt erst später. Das Skript sammelt alle äußersten `.no-overflow` in `#region-main`.
- **Nicht jede Überschrift ist ein `<hN>`.** Manche Komponenten setzen die Überschrift mit einem Zusatz in ein `div`. `istUeberschrift()` erkennt auch Hüllen, die im Kern eine Überschrift sind, ohne Klassennamen. Sie misst `offsetHeight`, also nur im eingehängten Zustand aufrufen.
- **Keep-with-next hat zwei Fälle:** Der folgende Block wird verschoben (die Überschriften wandern mit) oder zerlegt (dann darf die Überschrift nicht allein zurückbleiben; die Hüllen merken sich ihre Überschriften).
- **Nicht alles ist zerlegbar:** `TR/TD/TH` nie (sonst landen Zellen auf eigenen Blättern), `P`, `H1-6`, `PRE` nicht (sonst wird ein Absatz an einem `<strong>` zerrissen), eine eingebettete SVG nicht (ihre Kinder sind einzeln sinnlos).
- **Das Rechteck einer Tabellenzelle lügt.** Eine Zelle wird auf die Höhe ihrer Zeile gestreckt; ihre Unterkante liegt weit unter dem Text. Die Schnittgrenze kommt aus dem Text, nicht aus dem Rechteck.
- **Erst messen, dann umbrechen.** Passt ein Element auch auf ein leeres Blatt nicht, wird sofort zerlegt; ist mehr als ein Viertel der Seite frei, wird zerlegt statt verschoben.
- **Ein Bild kann höher sein als ein Blatt.** `--ab-bildhoehe` begrenzt jedes Bild schon vor der Messung, `bilderEinpassen()` verkleinert den Rest in mehreren Anläufen; nur die Höhe wird begrenzt, das Seitenverhältnis bleibt.
- **Der Zerleger und SCSS:** `//` außerhalb von Zeichenketten im CSS macht SCSS zum Kommentar und verschluckt den Rest der Zeile. Moodle kann beim Zusammenfassen Anführungszeichen und Leerzeichen um `url(...)` entfernen; die Leselogik (`cssFindingIn`) verträgt das.
- **Kodierung beim Schreiben von Dateien:** UTF-8 ohne BOM; Werkzeuge, die ein BOM voranstellen oder als Windows-1252 lesen, zerstören die Umlaute der Kommentare.

## Prüfen

Die Vorlage hat Tests (`test/print_preparation_*_test.dart`) für Zerleger, Zustand, Snippets und die Dateien; sie prüfen nicht, wie gedruckt wird. Das Aussehen und den Umbruch prüft man an den Testseiten.

**Testserver.** Von einer `file://`-Seite läuft in vielen Vorschaufenstern kein Skript; über http läuft das echte Skript:

```bash
dart run tool/print_preparation_testserver.dart [port]
```

Dann `http://127.0.0.1:8732/hochkant.html` (auch `quer.html`, `umbruch.html`) im Browser öffnen. Der Server liefert die Dateien aus `test/druckaufbereitung/`, dazu zwei Attrappen: `/mod/book/tool/print/index.php` (die Seite, die „Buch drucken“ abfängt) und erzeugte Bilder, die nie im Zwischenspeicher liegen, damit das Warten auf Bilder wirklich läuft.

**Die Testseiten:**

| Seite | Prüft |
|---|---|
| `hochkant.html` | der Normalfall: mehrere Blätter, Tabellen, Listen, Bilder, Karofelder |
| `quer.html` | den Marker `.ab-quer`: breite Zeichnung, eine Tabelle, die eine zweite Seite erzwingt |
| `umbruch.html` | einen Absatz, einen Listenpunkt und eine Tabellenzeile, jeder höher als ein Blatt: zeilenweises Trennen, durchlaufende Nummerierung, festgeschriebene Spaltenbreiten |

Mit Strg+P (oder dem Druckersymbol) in der Vorschau prüft man Kopf, Fuß, Umbrüche und das Logo.

**Ohne Druckdialog, mit Edge headless.** Ein PDF aus der Testseite zeigt, was gedruckt würde:

```bash
msedge --headless=new --disable-gpu --user-data-dir=<temp> --no-pdf-header-footer --print-to-pdf=<aus.pdf> http://127.0.0.1:8732/hochkant.html
```

Nicht mit `--virtual-time-budget`: Das Skript wartet auf echte Zeit (Bilder, Zeitgrenzen), und die virtuelle Zeit liefert dann nicht den Ablauf, den ein Browser beim Drucken hat. Drei Messwerte sagen das Wesentliche, und alle drei sind Beweise, kein Augenmaß:

1. **Überhang je Blatt:** größer als 0 heißt, dass gedruckt etwas abgeschnitten wird.
2. **Vollständigkeit:** Jedes Wort der Seite muss im Ausdruck mindestens so oft vorkommen, auf Wortebene (eine getrennte Tabellenzeile vertauscht die Leserichtung zwangsläufig, eine Teilfolgenprüfung meldete dann einen Verlust, den es nicht gibt).
3. **Füllgrad je Blatt:** 80 bis 100 % ist gut; ein Blatt mit 30 % hat einen unnötigen Umbruch davor. Die Zahl der Fortsetzungen gehört dazu: Ist sie 0, hat die Trennlogik gar nicht gefeuert, und die Messung sagt über sie nichts.

Prüfen gegen mehrere Seitentypen, sie unterscheiden sich stark: Textseite, Aufgabenliste (ein einziges `ol`), Buch (Kapitel-`h2` neben dem Inhalt), Wiki, Aufgabe, ein Bild höher als das Blatt, ein Buch mit Videos, Antworttabellen aus leeren Zellen, eine Lektion, ein Quiz.

Der tatsächliche Ausdruck bleibt eine Sichtprüfung: Ob ein Browser Änderungen am DOM aus `beforeprint` in die Vorschau übernimmt, lässt sich von außen nicht erzwingen.

## Zurückgestellt: Vorlagenwahl

Mehrere Vorlagen zur Auswahl (etwa ein Blatt mit und eines ohne Feld „Name/Datum“) sind nicht umgesetzt. Was für den nächsten Anlauf gilt:

- **Drei Wege, auf denen gedruckt wird.** Das Druckersymbol und Strg+P gehören dem Skript: Es kann vorher eine Auswahl zeigen und dann `window.print()` rufen (Strg+P per `keydown` mit `preventDefault()`). Der Druck aus dem Browsermenü, per Rechtsklick oder über „Teilen“ meldet nur `beforeprint`, das sich nicht abbrechen oder anhalten lässt; dort kann kein Dialog mehr erscheinen. Hat ein fremder `iframe` den Fokus, erreicht Strg+P das Skript nicht (bei Moodles eigenem H5P mit gleicher Herkunft ließe sich ein Listener ins `iframe` hängen).
- **Die Lücke im Menüdruck.** Eine stille Voreinstellung wäre eine Lücke, die sich nicht selbst erklärt. Besser eine Hinweisseite: Beim Menüdruck zeigt die Vorschau statt des Inhalts „So wird diese Seite nicht gedruckt. Brechen Sie ab und drucken Sie über das Druck-Symbol oder mit Strg+P.“ Das geht umgekehrt zum heutigen Verhalten: Das Skript legt die Hinweisseite beim Laden unsichtbar an und setzt eine Klasse am `body`; das CSS zeigt beim Druck ohne `ab-printing` nur sie; Symbol und Strg+P bauen das Layout, setzen `ab-printing` und rufen `window.print()`; `beforeprint` baut nichts mehr. Wo das Skript nicht läuft, bleibt es beim bisherigen Verhalten.
- **Zu beachten:** Seiten ohne Symbol (Quiz-Layout) dürfen nur Strg+P nennen; der Hinweis braucht den Satz „Klicken Sie zuerst auf eine freie Stelle der Seite“ für den Fokus im fremden `iframe`; wer blind druckt, bekommt ein Blatt mit dem Hinweis; wer bisher über das Menü druckt, muss umlernen; `window.print()` nach dem Klick im Auswahldialog läuft mit Nutzeraktivierung, Chrome drosselt sonst wiederholte Aufrufe.
- **Eine neue Vorlage ist eine Änderung der Vorlage:** Jede ist eine Änderung der Vorlage und hebt die Version (siehe oben); was in den Snippets für die Administration als Wahl erscheint, wäre eine weitere Platzhalterzeile in der festen Form.
