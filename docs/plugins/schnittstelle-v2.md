# Plugin-Schnittstelle Version 3

> Was noch nicht gebaut ist, ist als **offen** markiert: der [Anmeldebrowser](#anmeldebrowser-offen).

Für Plugin-Entwickler. Wer ein Plugin von Version 1 umbaut, liest zuerst den [Umbau-Leitfaden](umbau-v1-v2.md). Fachwörter: [GLOSSARY.md](../../GLOSSARY.md). Die Entscheidungen dahinter: [E42](../adr/0042-plugin-schnittstelle-version-2.md).

- [Grundsatz](#grundsatz)
- [Wann die Version steigt](#wann-die-version-steigt)
- [Was unverändert bleibt](#was-unverändert-bleibt)
- [Beschreibungsdatei](#beschreibungsdatei)
  - [Wann ein Skill installiert wird](#wann-ein-skill-installiert-wird): immer, nach Bundesland, nach Schulform oder nach beidem
- [Verbindung und Nachrichten](#verbindung-und-nachrichten)
- [Plugin-Sitzung](#plugin-sitzung)
- [Aktionen](#aktionen)
- [Plugins ohne Weg zur KI](#plugins-ohne-weg-zur-ki)
- [Moodle: Lesen und Schreiben](#moodle-lesen-und-schreiben)
- [Abgeben aus Elementen](#abgeben-aus-elementen)
- [Datenschutzprüfung](#datenschutzprüfung)
- [Fenster und Dialoge](#fenster-und-dialoge)
- [Ablage](#ablage)
- [Lebenszyklus und Ausfall](#lebenszyklus-und-ausfall)
- [Zeitgrenzen](#zeitgrenzen)
- [Zustand eines Plugins](#zustand-eines-plugins)
- [Anmeldebrowser (offen)](#anmeldebrowser-offen)
- [Installation, Marketplace und Updates](#installation-marketplace-und-updates)
- [Nur einen Skill anbieten](#nur-einen-skill-anbieten)
- [Ein Programm anbieten](#ein-programm-anbieten)
- [Grenzen](#grenzen)

## Grundsatz

Die Schnittstelle setzt technische Grenzen: was ein Plugin über moocp erreicht und was die KI erfährt. Sie schreibt nicht vor, wie ein Plugin arbeitet oder wie seine Oberfläche aussieht. moocp nimmt Plugins Arbeit ab (Ablage, Geheimnisspeicher, Knöpfe, Installation), ohne eigene Lösungen zu verbieten.

Ein Plugin bleibt ein eigenes Programm neben der App, in jeder Sprache, oder bringt [ohne Programm nur Skills](#nur-einen-skill-anbieten) mit. Es bekommt nie Sitzungscookie, Passwort oder `sesskey`; jede Anfrage an Moodle stellt moocp und protokolliert sie.

Version 3 ist nicht abwärtskompatibel: Die Felder der `plugin.json` heißen englisch, und ein Plugin für eine frühere Version läuft nicht. Umzubenennen ist: `kurzname` → `shortName`, `schnittstelle` → `apiVersion`, `programm` → `program`, `herkunft` → `publisher`, `werkzeuge` → `tools`, `aktionen` → `actions`, `kennung` → `id`, `fuerKi` → `forAi`, `zeitgrenze` → `timeout`, `updateQuellen` → `updateSources`, `zusatzadressen` → `additionalAddresses`, `muster` → `pattern`, `art` → `access`, `grund` → `reason`, `wahlSkills` → `optionalSkills`, `entwicklungsPort` → `developmentPort`. Werte bleiben, wie sie sind, ebenso die Nachrichten zwischen Plugin und moocp.

## Wann die Version steigt

`apiVersion` sagt moocp, ob ein Plugin passt. Maßstab ist das letzte stabile Release von moocp ([E42](../adr/0042-plugin-schnittstelle-version-2.md)):

- Ändert sich etwas, auf das sich ein Plugin verlassen kann, auch ein neues freiwilliges Feld der `plugin.json`, steigt die Zahl um eins, höchstens einmal je stabilem Release. Bis dahin gehören alle Änderungen zur selben neuen Zahl; eine Nightly kann sie schon nennen und noch nicht alles davon können. Maßgeblich ist der Stand, aus dem das stabile Release gebaut wird; was darin fehlt, gehört zur nächsten Zahl.
- Keine neue Zahl brauchen ein weiteres Bundesland oder eine weitere Schulform (ein älteres moocp installiert den Skill dann nicht) und Änderungen an den eingebauten Werkzeugen von moocp, die ein Plugin aufruft; sie ändern sich mit moocp.
- Kommt nur etwas dazu, bietet moocp die vorige Version weiter an, und Plugins dafür laufen unverändert. Fällt etwas weg oder ändert es seine Bedeutung, kann die vorige Version entfallen.
- Ein Plugin nennt die kleinste Version, die alles enthält, was es braucht. Ein Feld aus einer späteren Version überliest ein älteres moocp ohne Hinweis; die passende Zahl sorgt dafür, dass die Lehrkraft stattdessen vom nötigen Update erfährt.

Version 3 erscheint mit moocp 0.16.0.

## Was unverändert bleibt

Wo diese Datei nichts anderes sagt, gilt die Beschreibung in der README, Teil 4, „Plugins“, mit denselben Regeln für:

- Plugin-Ordner, Prüfsumme und Zustimmung je Instanzprofil;
- Start mit `--port`, Schlüssel in `MOOCP_PLUGIN_SCHLUESSEL`, MCP über Streamable HTTP unter `/mcp`, `moocp/profil` und `moocp/aufruf` in `_meta`, Ende der Standardeingabe;
- Werkzeugnamen und Werkzeugliste, nur Text an die KI;
- Skills (`skills`, `regionalSkills`, veraltet `optionalSkills`);
- Adressmuster und gesperrte Bereiche;
- Entwicklungs-Plugin (`--plugin-entwicklung`, `developmentPort`) und Testbetrieb.

## Beschreibungsdatei

`plugin.json` im Plugin-Ordner. moocp liest sie, ohne Code des Plugins auszuführen; unbekannte Felder werden überlesen. Für alle Texte gelten die Regeln zu Zeichen und Längen aus der [README, Teil 4, „Plugins“](../../README.md#plugins-1).

Die formalen Regeln stehen auch als JSON Schema in [plugin.schema.json](plugin.schema.json). Editoren prüfen damit beim Schreiben, wenn die Datei `"$schema": "https://raw.githubusercontent.com/Moodle-in-Niedersachsene-V/moocp/main/docs/plugins/plugin.schema.json"` nennt.

| Feld | Pflicht | Bedeutung |
|---|---|---|
| `name` | ja | Anzeigename, höchstens 60 Zeichen. |
| `shortName` | ja | Kleinbuchstaben und Ziffern, beginnt mit einem Buchstaben, höchstens 12 Zeichen. |
| `version` | ja | Version des Plugins, höchstens 30 Zeichen. |
| `apiVersion` | ja | `3`. |
| `program` | nein | Programm relativ zum Plugin-Ordner. Fehlt es oder ist es `null`, startet moocp nichts; dann braucht das Plugin [mindestens einen Skill](#nur-einen-skill-anbieten). |
| `arguments` | nein | Liste von Startargumenten vor `--port <Port>`, nur mit `program`; höchstens 20, je 1 bis 200 Zeichen. |
| `description` | nein | Kurzbeschreibung für den Marketplace, höchstens 300 Zeichen. |
| `image` | nein | Dateiname eines Bildes für den Marketplace, ohne Pfad: `.png`, `.jpg`, `.jpeg` oder `.webp`, höchstens 100 Zeichen aus Buchstaben, Ziffern, `.`, `_` und `-`. |
| `publisher` | ja | Wer das Plugin herausgibt, höchstens 100 Zeichen; ungeprüft. |
| `updateSources` | nein | GitHub-Repositorys `Besitzer/Name` in fester Reihenfolge. |
| `additionalAddresses` | nein | Liste von `{ "pattern", "access": "lesen" \| "schreiben", "reason" }`. |
| `skills` | nein | Skills des Plugins, die immer installiert werden; die Alternativen stehen unter [Wann ein Skill installiert wird](#wann-ein-skill-installiert-wird). |
| `regionalSkills` | nein | Liste von `{ "name", "federalState", "schoolTypes": [...] }`: Skills, die nur installiert werden, wenn sie zur Lehrkraft passen. `federalState` oder `schoolTypes` darf fehlen und ist dann egal; stehen beide da, müssen das Bundesland und mindestens eine Schulform passen ([Beispiele](#wann-ein-skill-installiert-wird)). |
| `optionalSkills` | nein | Veraltet; die Namen gelten wie `skills`. |
| `developmentPort` | nein | Fester Port für die Entwicklung. |
| `scriptTemplates` | nein | Feste Skripte mit Platzhaltern, die die KI in Aktivitäten setzen kann ([E51](../adr/0051-skript-vorlagen-von-plugins.md); Regeln in der README, „Skript-Vorlagen“). |
| `tools` | nein | `true`, wenn das Plugin Werkzeuge für die KI meldet. Vorgabe `false`: dann [ohne Weg zur KI](#plugins-ohne-weg-zur-ki), sofern keine Aktion außer `fenster` `forAi` hat. |
| `actions` | nein | Liste [benannter Aktionen](#aktionen). |

```json
{
  "name": "Beispiel",
  "shortName": "beispiel",
  "version": "2.0.0",
  "apiVersion": 3,
  "tools": true,
  "program": "beispiel.exe",
  "publisher": "Beispiel-Plugin",
  "updateSources": ["beispiel-org/beispiel-plugin"],
  "additionalAddresses": [
    { "pattern": "/mod/beispiel/bericht.php", "access": "lesen", "reason": "Liest den Bericht einer Aktivität." }
  ],
  "actions": [
    { "id": "fenster", "text": "Übersicht öffnen", "forAi": true },
    { "id": "einstellungen", "text": "Einstellungen …" },
    { "id": "abgleich", "text": "Jetzt abgleichen", "forAi": true, "timeout": 900 }
  ]
}
```

### Wann ein Skill installiert wird

Jeder Skill hat seine eigene Regel; moocp prüft die eigenen Skills genauso ([E53](../adr/0053-skills-nach-bundesland-und-schulform.md)).

```json
"skills": ["beispiel"],
"regionalSkills": [
  { "name": "beispiel-ni", "federalState": "niedersachsen" },
  { "name": "beispiel-gym", "schoolTypes": ["gymnasium", "gesamtschule"] },
  { "name": "beispiel-bbs-ni", "federalState": "niedersachsen", "schoolTypes": ["bbs"] }
]
```

| Der Skill kommt … | Feld | im Beispiel |
|---|---|---|
| immer | `skills` | `beispiel` |
| nach Bundesland | `regionalSkills` mit `federalState` | `beispiel-ni` |
| nach Schulform (eine passende genügt) | `regionalSkills` mit `schoolTypes` | `beispiel-gym` |
| nach Bundesland und Schulform | `regionalSkills` mit beidem | `beispiel-bbs-ni` |

Jeder Name ist der Kurzname des Plugins (`shortName`, hier `beispiel`) oder beginnt mit ihm und einem Bindestrich, und der Skill liegt unter `skills/<name>/` mit `SKILL.md`. Einen falschen Namen oder fehlenden Ordner meldet moocp nur bei Skills, die zur eingestellten Auswahl passen: Zum Testen Bundesland und Schulform in den Einstellungen unter „KI-Werkzeuge“ umstellen.

Mögliche Werte sind für `federalState` zurzeit `niedersachsen`, für `schoolTypes` `grundschule`, `hauptschule`, `realschule`, `oberschule`, `gymnasium`, `gesamtschule` und `bbs`. Ein anderer Wert ist erlaubt, passt aber erst, wenn moocp ihn zur Auswahl stellt.

Wer „Meine Schulform fehlt“ oder „Mein Bundesland fehlt“ angibt, bekommt Skills, die diese Angabe offen lassen. Jeder Name steht nur einmal da: Gilt ein Skill für mehrere Kombinationen, die ein Eintrag nicht fasst, gehört er unter mehreren Namen ins Plugin.

## Verbindung und Nachrichten

**moocp → Plugin** läuft über die MCP-Verbindung. Beim `initialize` steht unter `capabilities.experimental.moocp`: `{"schnittstelle": 3, "adresse": "http://127.0.0.1:<Port>"}`.

**Plugin → moocp** läuft über die Adresse der App: HTTP auf `127.0.0.1`, `POST` mit JSON-Objekt, Kopf `Authorization: Bearer <Schlüssel>`. Jede Funktion braucht außer dem Schlüssel einen **Kontext**, der Instanzprofil und Grenze zur KI bestimmt:

| Kontext | Kopf | Entsteht durch | Gilt bis |
|---|---|---|---|
| Aufruf | `Moocp-Aufruf: <Token>` | KI ruft ein Werkzeug oder eine Aktion auf | Ende oder Abbruch des Aufrufs |
| Aktion | `Moocp-Aufruf: <Token>` | Lehrkraft klickt eine Aktion | Ende der Aktion |
| Plugin-Sitzung | `Moocp-Sitzung: <Token>` | Plugin beginnt sie selbst | siehe [Plugin-Sitzung](#plugin-sitzung) |

### Funktionen der Adresse der App

| Pfad | Kontext | Ohne Weg zur KI | Zweck |
|---|---|---|---|
| `/v1/profile` | keiner nötig | ja | **neu:** Instanzprofile, in denen das Plugin eingeschaltet ist |
| `/v1/sitzung/beginnen`, `/beenden` | keiner nötig | ja | **neu:** Plugin-Sitzung |
| `/v1/datenordner` | keiner nötig | ja | **neu:** Datenordner des Plugins |
| `/v1/geheimnis/setzen`, `/lesen`, `/loeschen` | keiner nötig | ja | **neu:** Geheimnisspeicher |
| `/v1/einstellungen/setzen`, `/lesen` | keiner nötig | ja | **neu:** gespeicherte Einstellungen |
| `/v1/zustand` | keiner nötig | ja | **neu:** Zustand des Plugins für die Lehrkraft |
| `/v1/protokoll` | freiwillig | **nein** | Zeile ins Protokoll |
| `/v1/arbeitsordner` | ja | **nein** | Unterordner `plugin-<Kurzname>` im Arbeitsordner |
| `/v1/werkzeug` | ja | ja | eingebautes Werkzeug aufrufen; ohne Weg zur KI fragt jedes Werkzeug, das nicht nur liest, die Lehrkraft vorher auf jeder Stufe |
| `/v1/dialog/auswahl`, `/eingabe`, `/pfad`, `/hinweis` | ja | ja | Dialog eines Plugins |
| `/v1/freigabe` | ja | ja | um eine Freigabe bitten |
| `/v1/moodle/lesen`, `/datei` | ja | ja | Lesen im lesenden Teil der Positivliste |
| `/v1/moodle/zusatz/freigabe`, `/sammelfreigabe`, `/schreiben` | ja | ja | Schreiben über eine Zusatzadresse; die Sammelfreigabe bittet für mehrere Vorgänge in einem Dialog |
| `/v1/moodle/lauf/beginnen`, `/beenden` | ja | nicht nötig | Lauf |
| `/v1/moodle/zusatz/lesen`, `/datei` | ja | ja, ohne Lauf | Lesen über eine Zusatzadresse |
| `/v1/namen`, `/v1/pfade` | ja | nicht nötig | Namen und Pfade für die Datenschutzprüfung |

Inhalt, Antworten, Größen und Fehlerstatus der Funktionen ohne „neu“ stehen in der [README, Teil 4, „Die Adresse der App für Plugins“](../../README.md#die-adresse-der-app-für-plugins). „Aufruf-Token“ heißt dort dann: Token eines gültigen Kontexts. Antworten dürfen unbekannte Felder tragen; ein Plugin überliest sie.

`/v1/profile` antwortet mit `{"profile": [{"profil": "moodle", "kennung": "…", "name": "Moodle", "angemeldet": true}]}`. `profil` ist der technische Name wie in `moocp/profil`.

## Plugin-Sitzung

Mit einer Plugin-Sitzung erreicht ein Plugin Moodle ohne KI-Aufruf, etwa aus seinem eigenen Fenster.

`/v1/sitzung/beginnen` nennt `{"profil": "moodle"}` und bekommt `{"token": "…"}`. Voraussetzung: Das Plugin ist in dem Profil eingeschaltet und das Profil ist angemeldet (sonst 403 bzw. 503). Eine Sitzung gehört zu genau einem Plugin und einem Instanzprofil. moocp meldet für ein Plugin nie selbst an.

Sie endet mit `/v1/sitzung/beenden` (nimmt das Token im Kopf `Moocp-Sitzung` oder als `{"token": "…"}` und antwortet mit `{}`), mit dem Ende der App, mit dem Abmelden oder Entfernen des Profils, mit dem Ausschalten des Plugins dort und mit dem Ende oder Neustart des Plugins. Danach gilt das Token nicht mehr (403). Eine Zeitgrenze hat sie nicht. Das Token ist geheim wie der Schlüssel.

In einer Sitzung gilt alles wie in einem Aufruf: Positivliste, Sperrliste, Zusatzadressen, Freigaben nach der Stufe des Profils, Protokoll. Der einzige Unterschied: Was das Plugin liest, geht nicht an die KI, also kommt keine Datenschutzwarnung. Läuft in einer Sitzung ein Lauf länger als zehn Minuten, lädt moocp beim nächsten Lesen oder Herunterladen über eine Zusatzadresse die Teilnehmendennamen des Kurses neu.

## Aktionen

Ein Plugin nennt in `actions` seine Knöpfe. moocp zeigt sie von selbst an (wie und wo, gestaltet moocp) und übermittelt den Klick ohne KI. So erreicht die Lehrkraft etwa Einstellungen oder „Anmelden“, ohne dass ein Plugin dafür ein Fenster offen halten muss. Läuft das Plugin nicht oder ist es im Profil ausgeschaltet, ist die Aktion nicht auslösbar.

| Feld | Pflicht | Bedeutung |
|---|---|---|
| `id` | ja | technische Kennung, je Plugin eindeutig: Kleinbuchstaben, Ziffern und `_`; `<kurzname>_<kennung>` höchstens 40 Zeichen und kein Name eines Werkzeugs |
| `text` | ja | Anzeigetext, höchstens 60 Zeichen |
| `forAi` | nein | `true`: Auch die KI darf die Aktion auslösen. Vorgabe `false`. |
| `timeout` | nein | ganze Zahl ab 1 in Sekunden (siehe [Zeitgrenzen](#zeitgrenzen)); Werte über 3600 gelten als 3600 |

Nur eine Aktion mit `forAi` erscheint bei der KI als Werkzeug. Die Lehrkraft sieht bei der Zustimmung die Aktionen und welche davon die KI auslösen darf.

- moocp sendet die MCP-Anfrage `moocp/aktion` mit `{"kennung": "abgleich"}` und `_meta` wie bei `tools/call` (`moocp/profil`, `moocp/aufruf`). Das Plugin antwortet mit `{}` oder mit `{"text": "…", "isError": false|true}` (beide Felder freiwillig; ohne `isError` gilt `false`).
- Ein Klick in der Liste „Plugins“ gilt für das in moocp gerade gewählte Instanzprofil und läuft im Kontext „Aktion“ (das Token in `moocp/aufruf` gilt im Kopf `Moocp-Aufruf` bis zum Ende der Aktion).
- Für `forAi` bietet moocp der KI selbst das Werkzeug `<kurzname>_<kennung>` ohne Parameter an; das Plugin bekommt dieselbe Anfrage `moocp/aktion`. Kollidiert `<kurzname>_<kennung>` einer Aktion mit einem Werkzeugnamen aus `tools/list` (oder bei `forAi` mit einem schon vergebenen Namen), lädt moocp das Plugin nicht.

Kommt die Aktion von der KI, ist sie ein Aufruf: Die Antwort geht durch die Datenschutzprüfung. Kommt sie von der Lehrkraft, erreicht nichts davon die KI.

### Die Aktion `fenster`

Die Kennung `fenster` ist fest: Sie öffnet das eigene Fenster des Plugins. moocp zeigt sie als Hauptknopf des Plugins. Fehlt sie, kann das Plugin kein Fenster öffnen; eine eigene Angabe dafür gibt es nicht. Mit `forAi` darf auch die KI das Fenster öffnen, was in der Regel sinnvoll ist. Dann antwortet moocp der KI selbst mit einem festen Satz, ob das Fenster aufging; eine Antwort des Plugins erreicht die KI dabei nicht. `fenster` mit `forAi` ist deshalb kein Weg zur KI.

## Plugins ohne Weg zur KI

Ein Plugin meldet beliebig viele Werkzeuge an, auch keines; eine eigene Art „Plugin ohne KI“ und eine Angabe dafür gibt es nicht. Ein Plugin kann etwa nur Skills liefern oder nur ein Fenster haben. Weder moocp noch ein Plugin ruft je selbst die KI auf.

Meldet ein Plugin keine Werkzeuge und keine Aktion mit `forAi` außer `fenster`, hat es **keinen Weg zur KI**. Ob es Werkzeuge hat, sagt `"tools": true` in der Beschreibungsdatei; so weiß moocp es vor dem Start, und die Lehrkraft sieht es bei der Zustimmung. Meldet ein Plugin ohne diese Angabe trotzdem Werkzeuge in `tools/list`, lädt moocp es nicht. Die Angabe sagt, ob es Werkzeuge gibt; eine Erklärung „ohne KI“ ist sie nicht. Dann gilt:

- Es gibt keinen Unterordner im Arbeitsordner, in dem die KI liest.
- Lesen und Herunterladen über Zusatzadressen gehen ohne Lauf: keine Bindung an Kurs und Aktivität, keine Teilnehmendenliste, keine Namensprüfung.
- Positivliste, Sperrliste außerhalb der angemeldeten Zusatzadressen, gesperrte Bereiche, Freigaben und Protokoll gelten unverändert.
- Eigenen Text schreibt ein solches Plugin nicht ins Protokoll von moocp (`/v1/protokoll` lehnt ab): Eine KI kann das Protokoll lesen, und ohne Namensliste erkennt moocp darin keine Namen. Die Anfragen an Moodle stehen dort wie immer. Eigene Logs führt das Plugin in seinem Datenordner.
- Skills ändern daran nichts: Sie liegen im geprüften Plugin-Ordner und tragen keine Daten aus Moodle.

Die Lehrkraft sieht bei der Zustimmung, ob das Plugin Werkzeuge für die KI hat. Ein Plugin mit Werkzeugen liest über Zusatzadressen weiter nur in einem Lauf, auch in einer Plugin-Sitzung.

Für ein Plugin ohne Weg zur KI legt `/v1/moodle/datei` Dateien in den Datenordner; Downloads über Zusatzadressen bleiben im Ordner für Downloads und werden mit dem Ende der Sitzung, Aktion oder App gelöscht.

## Moodle: Lesen und Schreiben

Lesen und Zusatzadressen arbeiten wie in Version 1, zusätzlich aus Plugin-Sitzung und Aktion. Die Zustimmung zu den Zusatzadressen gibt die Lehrkraft einmal bei der Installation; zur Laufzeit fragt moocp nicht, ob eine Adresse erlaubt ist, sondern lehnt Unbekanntes ab.

Ein Lauf hängt am Kontext, in dem er beginnt, und endet spätestens mit ihm.

**Schreiben über eine Zusatzadresse folgt der Freigabestufe.** Es bleibt bei zwei Schritten: `/v1/moodle/zusatz/freigabe` liefert die Kennung, `/schreiben` sendet damit. Die Kennung ist wie bisher an den Kontext, die Methode, die Adresse samt Parametern und die Formularfelder gebunden und gilt einmal, auch wenn die Stufe die Frage auslässt. Die Antwort sagt dann `"ohneFrage": true`, und das Protokoll vermerkt, dass ohne Freigabe geschrieben wurde. Zurücklesen und prüfen bleibt Sache des Plugins; geht die Antwort an die KI, sagt moocp ihr, dass das Plugin geprüft hat und nicht moocp.

**Ausgang auswerten.** `/schreiben` antwortet mit `"geschrieben": true`, sobald der `POST` gesendet ist, auch wenn Moodle ihn abgelehnt hat. Ob er ankam, sagt `"ausgang"`: `"angenommen"` (2xx, 3xx), `"abgelehnt"` (4xx außer 404, 408 und 429, etwa 403) oder `"unklar"` (404, 408, 429, 5xx, sonstiger Status, Verbindungsabbruch nach dem Senden; dann in der Fehlerantwort 502), siehe [E42](../adr/0042-plugin-schnittstelle-version-2.md). Ein moocp, das älter ist, liefert das Feld nicht; dann bleibt `status`.

**Platzhalter „…“ nicht zurückschreiben.** Aus jeder HTML-Antwort an ein Plugin nimmt moocp die Werte geheimer Felder (etwa Schlüssel und Kennwort eines externen Tools) und setzt „…“ ein, ebenso für den `sesskey`. Ein Plugin, das ein gelesenes Formular zurückschreibt, darf diese Platzhalter nicht ungeprüft mitsenden, sonst überschreibt es das echte Geheimnis in Moodle.

**Mehrere Schreibvorgänge in einer Freigabe.** Für viele gleichartige Vorgänge gibt es neben `/v1/moodle/zusatz/freigabe` den Pfad `/v1/moodle/zusatz/sammelfreigabe`. Die Anfrage nennt `titel`, `zusammenfassung`, wahlweise `ab` und `vorgaenge`, eine Liste von höchstens 200 Vorgängen mit je `methode` (nur `"POST"`), `pfad`, `felder` wie bei der Einzelfreigabe und `zeile`, einer einzelnen Zeile Text (1 bis 200 Zeichen), die sagt, was dieser Vorgang tut. Abgelehnt wird eine Zeile mit Zeichen der Unicode-Kategorien `Cc` (Steuerzeichen, auch Tabulator und Zeilenwechsel), `Cf` (Formatzeichen: Richtungs- und Nullbreitenzeichen, weicher Trennstrich, ZWJ), `Co`, `Cn`, `Cs`, `Zl` und `Zp`, mit leer aussehenden Buchstaben und Symbolen (U+115F, U+1160, U+3164, U+FFA0, U+2800), mit mehr als zwei kombinierenden Zeichen (`M`) hintereinander, ohne ein Zeichen aus `L`, `N`, `P` oder `S` und mit „moocp:“ (gleich in welcher Schreibweise, auch mit Leerraum vor dem Doppelpunkt; so kennzeichnet der Dialog, was moocp selbst ermittelt hat). Deutsche Texte, Umlaute (auch zerlegt), Satzzeichen und Emoji gehen durch, auch mit Variantenwähler (U+FE0F); Emoji-Folgen mit ZWJ werden abgelehnt. Höchstens 100 verschiedene Formen von Feldnamen über alle Vorgänge und höchstens 100 verschiedene Feldnamen in einem Vorgang; die Form eines Feldnamens ist der Name, in dem jede Folge von Ziffern durch `#` ersetzt ist (`feld12_wert` und `feld13_wert` haben dieselbe Form `feld#_wert`), ein echtes `#` oder `\` steht dort als `\#` und `\\`. Was darüber liegt, lehnt moocp ab, es kürzt nichts. Die Lehrkraft entscheidet in einem Dialog: Titel und Zusammenfassung, oben eine von moocp gerechnete Kennzeile (Zahl der Vorgänge, der verschiedenen Adressen und Feldsätze, bei Zahlen in Feldnamen mit dem Zusatz „(Nummern in Feldnamen nicht mitgezählt)“, Zahl der Abweichungen vom häufigsten). Darunter liegt ein Bildlauf: zuerst, was moocp selbst weiß (jede verschiedene Adresse bis zum Skriptnamen mit den Namen der Parameter, die Feldnamen nach ihrer Form, jede einmal und ungekürzt, Gründe der Zusatzadressen, nie Werte), dann die Zusammenfassung als Text des Plugins und als Letztes eine nummerierte Liste, in der jede Zeile die von moocp ermittelte Adresse und die Feldnamen ihres Vorgangs und darunter die Zeile des Plugins trägt (diese als vom Plugin gekennzeichnet und von moocp nicht geprüft; abweichende Vorgänge sind als „weicht ab“ benannt). Wartezeit, nur Maus, Frist und Protokoll (mit der Zahl der Vorgänge) gelten wie bei jeder Freigabe; „Freigeben“ geht außerdem erst, wenn das Ende der Liste zu sehen war; passt alles ohne Scrollen, sofort. Nach der Entscheidung kann das Plugin bis zu 200 Antworten von `/v1/moodle/zusatz/schreiben` bekommen; für jede gelten die Regeln je Antwort unverändert.

Die Antwort bei „freigegeben“ ist `{"ausgang": "freigegeben", "kennungen": ["…", …]}`, eine Kennung je Vorgang in der Reihenfolge der Anfrage, dazu `"ohneFrage": true`, wenn die Stufe die Frage ausgelassen hat; bei `abgelehnt` und `abgebrochen` gibt es keine Kennung. Jede Kennung ist, was sie bei der Einzelfreigabe ist: einmalig, an den Kontext, die Methode, den Pfad Zeichen für Zeichen und die Summe über die Felder ihres eigenen Vorgangs gebunden, verfallen mit dem Aufruf, der Aktion oder der Plugin-Sitzung. Die Kennung eines Vorgangs mit Pfad oder Feldern eines anderen lehnt `/schreiben` ab, und sie ist danach verbraucht; `/schreiben` selbst bleibt unverändert, das Plugin schreibt jeden Vorgang mit seiner Kennung einzeln und liest selbst zurück. Eine Vorab-Erlaubnis ohne Bindung an den Inhalt gibt es nicht.

Vor dem Dialog prüft moocp jeden Vorgang genau wie eine Einzelfreigabe (Zusatzadresse mit Art „schreiben“, Sperren, Felder, Datenschutzprüfung der Namen, Code im Text). Besteht einer nicht, lehnt moocp die ganze Anfrage ohne Dialog ab, und die Fehlermeldung beginnt mit „Vorgang N:“, N ist die Stelle in der Liste, gezählt ab 1. Code im Text lässt die ganze Anfrage scheitern; eine `code_ausnahme` gibt es in der Sammelfreigabe nicht (das Feld wird nicht gelesen), dafür bleibt die Einzelfreigabe. `ab`, der Adminbereich und der Testbetrieb gelten wie bei der Einzelfreigabe: gefragt wird ab `ab` (Vorgabe `mittel`, `alle` ist 400), im Adminbereich immer, schon wenn nur ein Vorgang dort liegt; der Testbetrieb gibt nur frei, wenn er jeden einzelnen Vorgang auch einzeln freigäbe (die Bindung an Kurs und Aktivität des Laufs ist wie bei der Einzelfreigabe eine Bedingung dieser Freigabe, keine Prüfung vor dem Dialog), und die Kennungen gelten dann nur in diesem Lauf. Die Schnittstellenversion bleibt 2: Ein Plugin erkennt ein moocp ohne Sammelfreigabe am Status 404 und bittet dann je Vorgang einzeln um Freigabe.

**Wann gefragt wird:** Ein Plugin nennt mit `ab`, ab welcher Freigabestufe der Lehrkraft moocp fragt. Bei `/v1/freigabe` (schreibt nicht in Moodle) sind `mittel`, `alle` und `keine` erlaubt. Bei `/v1/moodle/zusatz/freigabe` legt moocp die Stufe fest, denn ein `POST` kann vom Anlegen bis zum Löschen alles sein: moocp fragt auf „mittel“ und „alle“ immer, das Plugin kann mit `keine` nur strenger werden, und `ab: alle` lehnt moocp mit 400 ab. Ohne `ab` gilt `mittel`, wie bei den Schreibvorgängen der eingebauten Werkzeuge. Mit `ab: keine` fragt moocp immer, auf jeder Stufe und in jedem Instanzprofil gleich. So kann ein Plugin, das über mehrere Profile arbeitet, überall gleich fragen lassen. Eine Einstellung dafür hält das Plugin selbst; moocp hat keine je Plugin.

**Zusatzadressen im Adminbereich** sind erlaubt (siehe [Grenzen](#grenzen)). Schreiben über eine solche Adresse fragt immer, wie mit `ab: keine`, gleich was das Plugin nennt.

## Abgeben aus Elementen

Liefert ein Plugin ein interaktives Element, mit dem Lernende eine Aufgabe lösen, kann das Element seinen Stand als Lösung in die Moodle-Aufgabe geben und ihn beim nächsten Öffnen zurückbekommen. Dafür ist keine Anfrage des Plugins nötig: Das Element spricht per `postMessage` mit dem Abgabebaustein in der Aufgabenbeschreibung. Nachrichten, Grenzen und ein Beispiel stehen in [abgabe-aus-elementen.md](abgabe-aus-elementen.md).

## Datenschutzprüfung

Die Zusage gilt unverändert: Personenbezogene Daten erreichen nie die KI. Es gibt keinen Weg an der Prüfung vorbei; bei jeder Datenschutzwarnung entscheidet die Lehrkraft.

Neu ist nur, wo sie greift: **an der Grenze zur KI.** Antworten eines Plugins an die KI werden geprüft wie bisher, gegen alle Namen und Pfade, die seit dem Start von moocp für das Plugin geladen sind, gleich in welchem Kontext. Lesen und Anzeigen im eigenen Fenster lösen nie eine Warnung aus. Wie in Version 1 ersetzt moocp außerdem Protokollzeilen mit Treffer durch einen Platzhalter und lehnt Anfragen an die Adresse der App ab, deren Namen und Pfade ins Protokoll kämen (422). Beim Download über eine Zusatzadresse (`/v1/moodle/zusatz/datei`) kommt vom Pfad höchstens der Teil bis zum Skriptnamen ins Protokoll; ein Name dahinter, etwa im Dateinamen einer Abgabe, sperrt den Download deshalb nicht.

Was ein Plugin in seinen Unterordner im Arbeitsordner legt, kann die KI lesen; moocp prüft keine Dateien.

## Fenster und Dialoge

Ein Plugin darf eigene Fenster öffnen; es muss nicht. Die Dialoge von moocp (Auswahl, Eingabe, Ordner- oder Dateiwahl, Hinweis) und die Freigabe stehen in jedem Kontext zur Verfügung. Je Kontext ist höchstens ein Dialog oder eine Freigabe zugleich offen. Ein Fenster des Plugins ersetzt nie eine Freigabe oder Datenschutzwarnung.

## Ablage

| Ort | Zweck | Lebensdauer |
|---|---|---|
| Plugin-Ordner | Programm, Skills; das Plugin schreibt nichts hinein | bis Update oder Deinstallation |
| Datenordner | Einstellungen und Daten des Plugins | über Neustarts und Updates |
| Unterordner im Arbeitsordner | Dateien für die KI | bis moocp ihn leert |
| Ordner für Downloads | Downloads über Zusatzadressen | kurz |

**Datenordner.** moocp stellt je Plugin einen bereit (`/v1/datenordner` → `{"pfad": "…"}`), ohne Kontext (nur Schlüssel), unter `<Einstellungsordner>/plugin-daten/<kurzname>/`. Unterordner je Instanzprofil legt das Plugin an, wenn es sie braucht (nach dessen `kennung`). Der Pfad des Datenordners zählt in der Datenschutzprüfung wie der Ordner für Downloads. Bei der Deinstallation fragt moocp, ob Datenordner, Einstellungen und Geheimnisse gelöscht werden; wurde ein Plugin mit eigenem Installer deinstalliert, fragt moocp beim nächsten Start. Datenordner, Einstellungen und Geheimnisse hängen am Kurznamen; wer nach „Behalten“ ein anderes Plugin mit demselben Kurznamen installiert, übernimmt sie.

**Einstellungen.** moocp bietet an, Einstellungen je Plugin zu speichern, wahlweise je Instanzprofil, ohne Kontext (nur Schlüssel): `/v1/einstellungen/setzen` `{"werte": {…}, "profil"?}` → `{}` und `/v1/einstellungen/lesen` `{"profil"?}` → `{"werte": {…}}` (ein JSON-Objekt je Plugin bzw. Profil, getrennt vom Datenordner und vom Geheimnisspeicher). Eigene Ablagen bleiben erlaubt. Die Oberfläche dafür liefert das Plugin, geöffnet etwa über eine Aktion.

**Geheimnisspeicher.** moocp bietet an, Geheimnisse eines Plugins im Schlüsselbund des Betriebssystems zu halten, je Plugin (und wahlweise Profil) getrennt, ohne Kontext (nur Schlüssel): `/v1/geheimnis/setzen` `{"name", "wert", "profil"?}` → `{}`, `/v1/geheimnis/lesen` `{"name", "profil"?}` → `{"wert"}` (404 ohne Eintrag) und `/v1/geheimnis/loeschen` `{"name", "profil"?}` → `{}` (404 ohne Eintrag). Der Eingabedialog `/v1/dialog/eingabe` unterstützt `"art": "geheim"` mit verdeckter Eingabe. Die Frage beim Deinstallieren löscht auf Wunsch auch die Geheimnisse. Eigene Lösungen sind erlaubt. Ein Geheimnis gehört nie in eine Antwort an die KI, ins Protokoll oder in den Arbeitsordner: Jeden Wert ab 8 Zeichen, den ein Plugin über `/v1/geheimnis/setzen` speichert oder über `/v1/geheimnis/lesen` abruft, merkt sich moocp für die Laufzeit im Arbeitsspeicher und ersetzt ihn in Zeilen an `/v1/protokoll` und in Antworten des Plugins an die KI ohne Rückfrage durch `[Geheimnis entfernt]`.

## Lebenszyklus und Ausfall

moocp meldet dem Plugin das Ende der App und Zustandsänderungen eines Instanzprofils über MCP-Benachrichtigungen:

- `notifications/moocp/ende` (ohne Parameter): Die App endet (oder das Plugin wird beendet). Das Plugin schließt seine Fenster und beendet sich.
- `notifications/moocp/profil` mit `{"profil": "moodle", "zustand": "angemeldet" | "abgemeldet" | "ausgeschaltet" | "entfernt"}`: Zustand des Profils (technischer Name wie in `moocp/profil`). Geht nur an laufende Plugins, die in diesem Profil eingeschaltet sind (bei `ausgeschaltet` und `entfernt` nach dem Stand unmittelbar davor).

Wie in Version 1 endet das Plugin außerdem, sobald seine Standardeingabe endet. Läuft es nach `notifications/moocp/ende` und dem Ende der Standardeingabe weiter, beendet moocp es nach **drei Sekunden** hart (unter Windows samt Kindprozessen).

**Absturz.** moocp zeigt den Status und „Neu starten“. Alle Plugin-Sitzungen und Kennungen enden; ein laufender Aufruf bekommt einen Fehler und wird nicht wiederholt. Nach dem Neustart gelten neuer Port und neuer Schlüssel. Die Regel der Version 1 für wiederholte Abstürze bleibt: moocp startet selbst neu, gibt aber bei einem erneuten Absturz binnen einer Minute auf.

## Zeitgrenzen

Jedes Werkzeug und jede Aktion hat eine Zeitgrenze in Sekunden (ganze Zahl ab 1): Ohne Angabe gelten 5 Minuten (300 s), höchstens sind 60 Minuten (3600 s) möglich; ein Wert über 3600 gilt als 3600.

- **Aktionen:** Feld `timeout` in `plugin.json`.
- **Werkzeuge:** Feld `moocp/zeitgrenze` im `_meta`-Objekt des Eintrags in `tools/list`. Ungültige Angaben (keine ganze Zahl ab 1) verhindern das Laden des Plugins.

Die Zeit, in der eine Freigabe, eine Datenschutzwarnung oder ein Dialog des Plugins auf die Lehrkraft wartet, zählt nicht mit: moocp hält die Uhr für diese Zeit an. Dafür gilt die eigene Frist des Dialogs bzw. der Freigabe von 30 Minuten. Nach Ablauf der Zeitgrenze bricht moocp den Aufruf ab (`notifications/cancelled`), das Token gilt nicht mehr (403), jede noch ungenutzte Freigabekennung des Aufrufs verfällt (403), und die KI bekommt einen festen Fehlertext (ohne Inhalt aus dem Plugin). Ein abgebrochener Schreibvorgang kann schon gesendet sein.

**Zeitlimit des KI-Werkzeugs.** KI-Werkzeuge haben ein eigenes Zeitlimit je MCP-Werkzeugaufruf (ohne Angabe typischerweise 60 s bei Claude Code, Codex CLI und LM Studio/Bionic sowie 180 s bei Antigravity). Bei der Einrichtung trägt moocp überall **65 Minuten (3900 s)** ein (`clientZeitlimit`, höchste Zeitgrenze 3600 s + 5 Minuten Puffer):

- **Claude Code:** `timeout` in ms im JSON von `claude mcp add-json` (`3900000`). Hinweis: Claude Code kennt daneben Umgebungsvariablen wie `MCP_TOOL_TIMEOUT` (harte Wanduhr-Obergrenze) und `CLAUDE_CODE_MCP_TOOL_IDLE_TIMEOUT` (Leerlauf-Limit, für stdio-Server dokumentiert standardmäßig 30 Minuten), die moocp nicht setzt.
- **Codex CLI:** `tool_timeout_sec = 3900` im Block `[mcp_servers.<Profil>]` der `config.toml`.
- **LM Studio (Bionic):** `connection.timeoutMs = 3900000` in `ng-mcp.json`.
- **Antigravity:** `timeoutSeconds = 3900` in `mcp_config.json`.

Bricht ein KI-Werkzeug dennoch früher ab (etwa bei einem noch nicht aktualisierten Eintrag, einem anderen MCP-Client, einem langen Dialog zusätzlich zu einer langen Laufzeit oder dem 30-Minuten-Leerlauf-Limit in Claude Code), reicht die Brücke das `notifications/cancelled` des Clients an moocp und weiter an das Plugin; offene Dialoge schließen sich, Token und ungenutzte Freigaben verfallen. Sehr lange Arbeiten gehören deshalb in eine [Plugin-Sitzung](#plugin-sitzung) (ohne Zeitgrenze) statt in einen einzelnen KI-Aufruf.

## Zustand eines Plugins

Ein Plugin meldet, solange es läuft, jederzeit seinen Zustand über `POST /v1/zustand`, auch ohne Kontext (nur Schlüssel): `{"zustand": "in_ordnung" | "hinweis" | "problem", "text": "…", "bis"?: "<ISO-8601>"}`. Der Text hat höchstens 500 Zeichen (längere Texte kürzt moocp, Steuer- und Richtungszeichen fallen weg); wahlweise nennt `bis` einen Zeitpunkt im Format ISO-8601, bis zu dem der Zustand gilt („angemeldet bis 15:30“). moocp zeigt ihn in der Liste der Plugins; nach `bis` erscheint er als abgelaufen, mit dem Ende des Plugins verfällt er. Bei `problem` zeigt ein Klick den Bericht mit „Kopieren“ und einem Link zum Issue-Tracker aus der ersten Update-Quelle (`https://github.com/<Besitzer>/<Name>/issues`); moocp verschickt nichts. Der Text geht nur an die Lehrkraft, nie an die KI und nicht ins Protokoll, und braucht deshalb keine Datenschutzprüfung.

## Anmeldebrowser (offen)

Braucht ein Plugin eine Sitzung bei einem fremden Dienst mit Anmeldung über einen Anbieter (SSO), öffnet moocp auf einen Klick der Lehrkraft ein Anmeldefenster nach dem Muster von [E41](../adr/0041-sso-anmeldung-ueber-die-moodle-seite.md): sichtbarer Browser, Wegwerfprofil, Ende, sobald eine angemeldete Adresse erreicht ist. Das Plugin bekommt nur die Cookies des Rechners, den es in der Beschreibungsdatei angemeldet hat; die Lehrkraft sieht ihn bei der Zustimmung wie die Zusatzadressen. Die eigene Moodle-Instanz ist als Rechner gesperrt. Die KI kann den Dienst nie auslösen, er läuft nur im Kontext einer Aktion. Der Dienst kommt nach dem Übrigen der Version 2; ein Plugin, das ihn nicht nutzt, merkt davon nichts.

**Offen:** Nicht gebaut; moocp kennt weder das Feld noch den Pfad. Vorgeschlagen ist in der Beschreibungsdatei `anmeldung: [{"rechner": "dienst.example", "ziel": "/start", "grund": "…"}]`; `/v1/anmeldebrowser` `{"rechner": "dienst.example"}` → `{"cookies": [...]}` oder „abgebrochen“.

## Installation, Marketplace und Updates

**Archiv.** Ein Plugin erscheint als Archiv mit fester Benennung, daneben seine Prüfsumme. Die Datei endet auf `.moocp` und ist innen ein Zip:

- **Läuft der Inhalt auf allen Systemen** (kein Programm oder eines, das überall läuft, etwa in Node oder Python), genügt ein Archiv: `<kurzname>_<version>.moocp` und `<…>.moocp.sha256`. Die Version beginnt dann mit einer Ziffer.
- **Sonst je System eines:** `<kurzname>_<system>_<arch>_<version>.moocp` und `<…>.moocp.sha256`; `system` ist `windows`, `macos` oder `linux`, `arch` ist `x64` oder `arm64`.
- moocp nimmt das Archiv für das eigene System, sonst das für alle.
- `plugin.json` liegt an der Wurzel des Archivs. Die `.sha256` hat die Form `<64 Hexziffern>  <Dateiname>`.
- Die Version im Namen besteht aus Buchstaben, Ziffern, `.`, `_` und `-`, höchstens 30 Zeichen.
- moocp erhält beim Entpacken Ausführungsrechte und Verknüpfungen und lehnt Einträge ab, die aus dem Ordner führen. Relative Verknüpfungen im Archiv legt moocp unter macOS und Linux als symbolische Links an; unter Windows legt moocp Verknüpfungen, deren Ziel ein Ordner im Plugin-Ordner ist, als Junction an (Verknüpfungen auf Dateien lehnt moocp unter Windows ab).

**Release.** Jedes Release enthält die Archive mit ihren `.sha256` und zusätzlich einmal `plugin.json` als einzelne Datei.

**Verknüpfungen** im Plugin-Ordner sind erlaubt, wenn ihr Ziel im Ordner liegt: unter macOS und Linux symbolische Links, unter Windows Junctions (Verknüpfungen auf Ordner ohne Adminrechte). Symbolische Links müssen relativ sein; absolute Ziele lehnt moocp ab. Symbolische Links unter Windows sind nicht erlaubt; sie brauchen Adminrechte oder den Entwicklermodus. So lässt sich etwa ein App-Bundle unter macOS unverändert ausliefern. Die Prüfsumme erfasst jede Verknüpfung über ihr Ziel. moocp prüft bei der Zustimmung und vor jedem Start, dass jede Verknüpfung in den Ordner zeigt. Führt eine hinaus, ist ihr Ziel verschwunden oder ein anderes als bei der Zustimmung, startet moocp das Plugin nicht und meldet den Zustand `problem` mit dem Grund; es weicht nicht still auf etwas anderes aus.

**Installationswege:**

1. Aus dem Marketplace, per Knopf in moocp.
2. „Plugin aus Datei installieren“ in moocp, mit demselben Benennungsschema.

Ein eigener Installer ist kein unterstützter Weg mehr. Was trotzdem von Hand oder durch ein Programm im Plugin-Ordner landet, lädt moocp weiter und fragt neu; die Zustimmung nennt dann „eigener Installer“.

Die Zustimmung nennt die Herkunft: Marketplace, Datei oder eigener Installer. „Geprüft“ steht dort nie: Vor der Aufnahme wird eine Version angesehen, nicht jede, und für jedes Plugin steht sein Autor ein. Jeder Weg endet in der Zustimmung der Lehrkraft.

**Marketplace.** Entschieden in [E46](../adr/0046-plugin-marketplace.md). Aufnahme und Format der Liste stehen im Repository `Moodle-in-Niedersachsene-V/moocp-plugins`; als Name des eigenen Repositorys wird `moocp-<kurzname>` empfohlen. Angeboten wird die neueste Version aus `releases/latest/download/`.

**Rückruf und „eingestellt“.** Ein Rückruf in der Liste gilt je Kurzname, gleich woher das Plugin kommt: moocp startet Zurückgerufenes nicht und bietet seine Skills nicht an; `plugin.json` muss dafür nichts tun. Eine nicht zurückgerufene Version aus den `updateSources` installiert die Lehrkraft mit einem Klick. „Eingestellt“ lässt das Plugin weiterlaufen und nennt den Grund.

**Updates.** Die Lehrkraft wählt je Plugin „benachrichtigen“ (Vorgabe), „automatisch“ (ohne Klick, sofern sich die Rechte nicht ändern) oder „nicht suchen“. Die Releases der `updateSources` tragen dieselben Archive wie oben (`<kurzname>_<system>_<arch>_<version>.moocp` oder `<kurzname>_<version>.moocp`, je samt `.sha256`; gibt es beide, nimmt moocp das für das System); die Version kommt wie bisher aus dem Tag. Eine neue Zustimmung braucht ein über moocp mit geprüfter Prüfsumme installiertes Update nur, wenn sich Rechte erweitern oder ändern: ob ein Programm dazukommt, die Zusatzadressen (`pattern` oder `access`, auch ein neuer Eintrag; nicht allein der `reason`), ob es Werkzeuge für die KI hat (`tools`), die Aktionen mit `forAi: true` (deren Kennung) oder die `updateSources` (jede Änderung; sonst könnte ein Update die Quelle aller künftigen Updates umbiegen). Auch jeder Wechsel zwischen „mit Weg zur KI“ und „ohne Weg zur KI“ ist eine Rechteänderung, ebenso wenn dafür nur `tools` oder die letzte Aktion mit `forAi` (außer `fenster`) wegfällt: Ohne Weg zur KI darf ein Plugin in Moodle mehr (Lesen über Zusatzadressen ohne Lauf, Adminbereich). Bleiben die Rechte gleich oder fallen Rechte weg, ohne dass der Weg zur KI wechselt, übernimmt moocp das Update ohne neue Zustimmung und weist die Lehrkraft darauf hin (bei fehlenden gespeicherten Rechten aus einer älteren Zustimmung fragt moocp einmal neu). Wechselt ein Plugin ohne Weg zur KI auf einen Weg zur KI (z. B. `tools: true`) und liegt bereits eine Ablage (Datenordner, Einstellungen oder Geheimnisse) vor, weist die neue Zustimmung darauf hin und bietet an, die Ablage zu löschen (Kontrollkästchen, Vorgabe aus). Ein geprüftes Update ist nur das aus einer der `updateSources` geladene, und nur, wenn dem Stand vor dem Einsetzen zugestimmt war und der neue Stand genau das geprüfte Archiv ist. Ändern sich Dateien auf anderem Weg („Plugin aus Datei installieren“ – die `.sha256` daneben kann jeder erzeugen –, eigener Installer, Austausch von Hand), fragt moocp neu, wie in Version 1.

## Nur einen Skill anbieten

Ein Plugin ohne `program` bringt nur Skills mit: moocp startet nichts, und es gibt keinen Weg zur KI außer den Skills. Vorlage: [`example/example-skill-plugin/`](../../example/example-skill-plugin/).

1. `plugin.json` mit `name`, `shortName`, `version`, `apiVersion: 3`, `publisher` und mindestens einem Eintrag in `skills` oder `regionalSkills` ([welches Feld wofür](#wann-ein-skill-installiert-wird)); wahlweise `description`, `image`, `updateSources`. `tools`, `actions`, `additionalAddresses`, `arguments` und `developmentPort` gibt es ohne `program` nicht; moocp lädt das Plugin dann nicht.
2. Je Skill ein Ordner `skills/<name>/` mit `SKILL.md`. Der Name ist der Kurzname oder beginnt mit `<kurzname>-`.
3. `paket.sh` (macOS, Linux) oder `paket.ps1` (Windows) aus der Vorlage baut `<kurzname>_<version>.moocp`, die `.sha256` und `plugin.json`.
4. Die drei Dateien an ein GitHub-Release hängen; Tag `v<version>`.

Nach der Zustimmung bietet moocp an, die Skills in den KI-Werkzeugen einzurichten; beim Deinstallieren bietet es an, sie wieder zu entfernen.

## Ein Programm anbieten

Vorlage: [`example/example-plugin/`](../../example/example-plugin/).

1. `plugin.json` mit den Pflichtfeldern und `program`; wahlweise `arguments`, `tools`, `actions`, `additionalAddresses`, Skills ([immer, nach Bundesland oder nach Schulform](#wann-ein-skill-installiert-wird)).
2. Das Programm spricht die Schnittstelle dieser Datei: Start mit `--port`, Schlüssel aus der Umgebung, MCP unter `/mcp`.
3. Je System ein Plugin-Ordner und daraus ein Archiv `<kurzname>_<system>_<arch>_<version>.moocp` (läuft das Programm überall, genügt ein Archiv `<kurzname>_<version>.moocp`); `paket.sh` und `paket.ps1` der Vorlage zeigen es. Braucht das Programm eine Laufzeit (etwa Node oder Python), nennt `program` sie im Plugin-Ordner und `arguments` das Skript.
4. Archive, `.sha256` und `plugin.json` an ein GitHub-Release hängen; Tag `v<version>`.

**Übergang von `.zip`:** Schon installierte moocp-Versionen suchen `.zip`. Ein Plugin mit Nutzern liefert deshalb für eine Version beide Dateien: dasselbe Archiv als `.zip` und als `.moocp`, je mit eigener `.sha256`. Das geht nur, solange das Plugin bei Schnittstelle 2 bleibt: Versionen von moocp mit Schnittstelle 2 erwarten neben `.zip` auch die alten deutschen Feldnamen in `plugin.json`, ein Archiv für Schnittstelle 3 funktioniert dort also auch als `.zip` nicht. Wer auf Schnittstelle 3 und `.moocp` umsteigt, weist seine Nutzer auf das Update von moocp hin (oder liefert zusätzlich eine eigene Version für Schnittstelle 2 als `.zip`).

## Grenzen

- Für jedes Plugin gesperrt: Anmeldung (`/login/`), Anmeldeverfahren (`/auth/`), Web-Services (`/webservice/`), die Seite für Zugangsschlüssel (`/user/managetoken.php`), Konto- und Passwortbearbeitung (`/user/editadvanced.php`), die Zugangsdaten-, Anmelde-, Web-Service- und Querschnittsbereiche im Adminbereich (`/admin/webservice/`, `/admin/auth.php`, `/admin/oauth2callback.php`, `/admin/tool/oauth2/`, `/admin/tool/mfa/`, `/admin/tool/mobile/`, `/admin/tool/uploaduser/`, `/admin/user/user_bulk_forcepasswordchange.php`, `/admin/search.php`, `/admin/category.php`, `/admin/upgradesettings.php`), `/admin/settings.php` ohne `section` oder mit zugangsdatenbezogener `section` (`auth*`, `manageauths`, `externalservices`, `webservice*`, `mobile*`, `outgoingmailconfig`, `managemfa`, `mfa*`, `factor_*` in Query oder Formularfeldern) sowie Dateien unter `/pluginfile.php/<Kontext>/user/`.
- Nur über eine Zusatzadresse: Dateien aus Wikis unter `/pluginfile.php/<Kontext>/mod_wiki/attachments/`, denn an der Adresse ist nicht zu erkennen, ob das Wiki einer Person oder Gruppe gehört.
- **Neu:** Der übrige Adminbereich (`/admin/`) ist nicht mehr gesperrt, aber nur über konkrete angemeldete Zusatzadressen erreichbar (breite Muster wie `/admin/*` oder `/admin/tool/*` bleiben wegen der gesperrten Bereiche darunter abgewiesen), nie über die Positivliste. Die Zustimmung hebt solche Adressen hervor und warnt, dass sie die ganze Instanz betreffen. Schreiben dort fragt immer (`ab: keine` erzwungen, auch im Testbetrieb nie automatisch). Lesen im Adminbereich (einschließlich Downloads, Umleitungen und Antwortinhalt nach dem Schreiben) ist nur für ein Plugin ohne Weg zur KI erlaubt; für ein Plugin mit Weg zur KI lehnt moocp Admin-Seiten beim Lesen ab, auch in einem Lauf.
- Lesen nur im lesenden Teil der Positivliste oder über eigene Zusatzadressen; die Positivliste wird für kein Plugin weiter.
- Schreiben nur über die eingebauten Werkzeuge oder eigene Zusatzadressen mit `access: "schreiben"`; kein Hochladen über Zusatzadressen.
- Kein Werkzeug und kein Weg, mit dem die KI ein Plugin installiert, annimmt oder einschaltet.
- Werkzeugnamen beginnen mit `<kurzname>_` und haben höchstens 40 Zeichen.
- Anfragen an die Adresse der App höchstens 1 MB, Antworten als Text 16 MB, Downloads 200 MB.
- Vorlagen von Plugins in Interaktiven Elementen gehören nicht zu Version 2 ([#388](https://github.com/Moodle-in-Niedersachsene-V/moocp/issues/388)). Was ein Element mit der Aufgabe austauschen darf, in der es steht: [Abgeben aus einem interaktiven Element](abgabe-aus-elementen.md).

Für Fehler, Schäden und eigene Datenwege eines Plugins steht sein Autor ein; die Zusagen von moocp gelten für moocp und für alles, was durch moocp zu Moodle geht.
