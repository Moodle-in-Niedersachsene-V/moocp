# Umbau-Leitfaden: Plugin von Version 1 auf Version 2

Die Feldnamen hier sind die englischen der [Version 3](schnittstelle-v2.md#grundsatz).

> Die vollständige Beschreibung steht in [schnittstelle-v2.md](schnittstelle-v2.md), die Entscheidungen in [E42](../adr/0042-plugin-schnittstelle-version-2.md).

Ein Plugin der Version 1 läuft in moocp mit Version 2 nicht. Alles, was Version 1 bietet, gibt es auch in Version 2.

## Pflicht

1. **`"apiVersion": 3`** in `plugin.json`, dazu **`"tools": true`**, wenn das Plugin Werkzeuge für die KI meldet (sonst lädt moocp es nicht).
2. **Schreiben über Zusatzadressen:** Version 1 fragt die Lehrkraft immer, Version 2 nach ihrer Freigabestufe.
   - Soll weiter auf jeder Stufe gefragt werden: `"ab": "keine"` an `/v1/moodle/zusatz/freigabe` mitgeben.
   - Sonst `ohneFrage` in der Antwort beachten. Die Kennung braucht es in beiden Fällen.
   - Zurücklesen bleibt Sache des Plugins; ohne Dialog ist es die einzige Kontrolle.
3. **Zeitgrenzen:** Dauert ein Werkzeug länger als 5 Minuten, seine Zeitgrenze in `_meta` `moocp/zeitgrenze` angeben, bei einer Aktion in `timeout` (höchstens 60 Minuten). Längeres in mehrere Aufrufe teilen oder in eine Plugin-Sitzung legen.
4. **Ausliefern:** Je System ein Archiv mit `.sha256` in jedes Release ([Namensschema](schnittstelle-v2.md#installation-marketplace-und-updates): `<kurzname>_<system>_<arch>_<version>.moocp`, dazu `plugin.json` einzeln). Die Update-Suche von moocp findet nur diese Archive. Ein eigener Installer ist kein unterstützter Weg mehr. Zum Übergang von `.zip` siehe [Ein Programm anbieten](schnittstelle-v2.md#ein-programm-anbieten): Ältere moocp-Versionen (Schnittstelle 2) erwarten auch die alten deutschen Feldnamen, ein Archiv für Schnittstelle 3 funktioniert dort also auch als `.zip` nicht.
5. **Lebenszyklus:** Eigene Fenster bei `notifications/moocp/ende` schließen, bei `notifications/moocp/profil` die des betroffenen Profils; weiter enden, wenn die Standardeingabe endet.

## Möglich und oft einfacher

| Bisher | Jetzt |
|---|---|
| Ein KI-Werkzeug öffnet Einstellungen oder stößt etwas an | [Aktion](schnittstelle-v2.md#aktionen), mit `forAi` nur, wenn die KI sie braucht |
| Eigenes Fenster liest Moodle nur während eines KI-Aufrufs | [Plugin-Sitzung](schnittstelle-v2.md#plugin-sitzung) |
| Daten an selbst gewähltem Ort oder gar nicht | [Datenordner](schnittstelle-v2.md#ablage); vorhandene Daten einmal dorthin übernehmen |
| Einstellungen selbst gespeichert | Einstellungen in moocp (Angebot) |
| Geheimnisse selbst verwahrt | Geheimnisspeicher von moocp (Angebot) |
| App-Bundle als Archiv, vor jedem Start außerhalb entpackt | Bundle mit Verknüpfungen direkt im Plugin-Ordner |
| Plugin ohne Bezug zur KI mit Werkzeugen als Behelf | [Keine Werkzeuge melden](schnittstelle-v2.md#plugins-ohne-weg-zur-ki): ohne Weg zur KI, Lesen ohne Lauf |
| Eigenes Fenster über ein Werkzeug geöffnet | [Aktion `fenster`](schnittstelle-v2.md#die-aktion-fenster), Hauptknopf in moocp |
| Zusatzadressen im Adminbereich verboten | erlaubt, hervorgehoben, Schreiben fragt immer |

## Was weiter geht

| Version 1 | Version 2 |
|---|---|
| `additionalAddresses`, `skills`, `optionalSkills` (veraltet, siehe `regionalSkills`), `updateSources`, `developmentPort` | gleich; Releases tragen die [Archive](schnittstelle-v2.md#installation-marketplace-und-updates) samt `.sha256` |
| `/v1/protokoll`, `/v1/arbeitsordner` | gleich; ohne Weg zur KI kein Arbeitsordner und kein eigener Text im Protokoll |
| `/v1/werkzeug` | gleich |
| `/v1/dialog/…`, `/v1/freigabe` mit `ab` | gleich; ohne `ab` gilt `mittel` |
| `/v1/moodle/lesen`, `/datei` | gleich |
| `/v1/moodle/zusatz/…`, `/v1/moodle/lauf/…` | gleich; Schreiben nach Freigabestufe |
| `/v1/namen`, `/v1/pfade`, Ordner für Downloads, Datenschutzwarnung | gleich; Warnung nur an der Grenze zur KI |
| Zustimmung je Version und Stand | neue Zustimmung bei Updates nur, wenn sich Rechte ändern |
| Entwicklungs-Plugin, Testbetrieb | gleich |

## Prüfen

- Mit `--plugin-entwicklung <Ordner>` anhängen und jedes Werkzeug und jede Aktion auslösen, auch aus einer Plugin-Sitzung.
- Nach Abmelden eines Profils: Das Token der Sitzung gilt nicht mehr, Fenster sind geschlossen.
- Antworten an die KI enthalten keine Namen; dass keine hinausgehen, dafür steht zuerst das Plugin ein.
