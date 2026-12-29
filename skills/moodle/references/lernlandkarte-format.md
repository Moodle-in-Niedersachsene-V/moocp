# Lernlandkarte: Kartenformat und Prototyp-Datei

Dasselbe Format gilt für `lernlandkarte.json` beim Anlegen, für den Stand aus `aktivitaet_lesen`, für `karte` in `lernlandkarte_aendern` und für die Datenblöcke im Prototyp.

## Kartenformat

`"breite": 800` ist Pflicht. Die Höhe folgt dem Seitenverhältnis des Bilds bei dieser Breite (1600 × 900 ergibt 450); in diesen Einheiten stehen alle Koordinaten. Ein Feld, das es hier nicht gibt, weist die App ab.

```json
{
  "breite": 800,
  "farben": {"ort": "#1f4e79", "besucht": "#2e7d32", "linie": "#222222", "text": "#222222"},
  "anzeige": {"beschriftung": true, "pulsieren": true},
  "alternativtext": {"titel": "Lernweg Netzwerk", "beschreibung": "Eine Insel mit vier Stationen"},
  "orte": [
    {"id": "p1", "x": 90, "y": 225, "startort": true, "ziel": {"cmid": 101, "name": "Einstieg ins Netzwerk"}},
    {"id": "p2", "x": 90, "y": 360, "titel": "Vorwissen", "startort": true},
    {"id": "p3", "x": 330, "y": 130, "titel": "Planen", "beschriftung": {"dx": -30, "dy": -20}},
    {"id": "p4", "x": 660, "y": 225, "titel": "Abschluss", "zielort": true}
  ],
  "wege": [
    {"von": "p1", "nach": "p3", "bogen": {"x": 180, "y": 120}},
    {"von": "p2", "nach": "p3"},
    {"von": "p3", "nach": "p4"}
  ]
}
```

- **Orte** (1 bis 64): `id` ist `p<Nummer>`, jede nur einmal, `x` 0 bis 800, `y` 0 bis Höhe. `titel` (beim Anlegen höchstens 80 Zeichen, eine Zeile) zählt für geplante Orte; ein verknüpfter Ort trägt den Namen seines Ziels.
- **`ziel`**: `{"cmid": …, "name": "…"}`, eine Aktivität desselben Kurses (keine Lernlandkarte) mit ihrem Namen, wie er jetzt in Moodle steht (`kurs_uebersicht`). Passt cmid oder Name nicht, legt die App nichts an. Ohne `ziel` ist der Ort geplant.
- **`beschriftung`**: `dx` und `dy`, der Abstand von der Mitte des Orts zum Anfang der Schrift (links unten), rechts und unten positiv; Vorgabe 15 und 15, immer beide angeben.
- **`startort`, `zielort`**: mehrere möglich. Nennt kein Ort `startort`, ist der erste der Start; steht überall `false`, sehen Lernende anfangs nichts (außer mit `alles_zeigen`). Zielorte sind gestrichelt umrandet und zählen für die Abschlussregel der Karte.
- **Wege** (höchstens 128): `von` und `nach` zwei verschiedene Orte, `von` mit der kleineren Nummer, keine doppelten. `bogen` ist der Punkt, durch den der Weg in seiner Mitte läuft.
- **`farben`** als `#rrggbb` für die ganze Karte: `ort` (Vorgabe rot), `besucht` (grün), `linie` (weiß; auch Umrandung und Häkchen), `text` (ohne Angabe wie `linie`).
- **`anzeige`** (true/false; Vorgabe nur `beschriftung` an): `beschriftung`, `alles_zeigen` (auch Unerreichtes, blass), `wege_verbergen`, `nebel` (nur der erreichte Teil des Bilds ist frei), `haekchen`, `pulsieren` (erreichbare offene Orte), `hervorheben` (beim Überfahren), `gegangener_weg` (in der Farbe `besucht`), `umrandung_verbergen`.
- **`alternativtext`**: `titel` (höchstens 200 Zeichen) und `beschreibung` (höchstens 1000) für Vorleseprogramme. Nicht die Beschreibung der Aktivität.

## Prototyp-Datei

Schreib eine HTML-Datei in den Arbeitsordner und das Bild daneben, dann `lernlandkarte_prototyp(datei, kurs)`; `kurs` nur, wenn ein Ort ein `ziel` nennt. Text und Gestaltung sind frei, die Datei läuft ohne Netz: Stil und Skript im HTML, Bilder daneben. Je Variante genau ein Element `data-moocp-variante`, darin **genau ein** Datenblock und **genau ein** leeres Element `data-moocp-karte`. Die Karte zeichnet und bedient die App dort selbst: Zeichne sie nicht nach und bau keine eigenen Knöpfe, Umschalter oder Ziehfunktionen.

Vollständiges Beispiel, Datei `karte.html`, daneben `insel.svg`:

```html
<!doctype html>
<meta charset="utf-8">
<title>Lernlandkarte: Varianten</title>
<style>body { font-family: sans-serif; max-width: 60em; margin: 1em auto; }</style>

<section data-moocp-variante="insel" data-moocp-titel="Inselpfad">
  <h2>Inselpfad</h2>
  <p>Ein Weg über die Insel. Start: Einstieg ins Netzwerk, dann Planen, Ziel: Abschluss (noch geplant).</p>
  <div data-moocp-karte></div>
  <script type="application/json" data-moocp-bild="insel.svg">
  {
    "breite": 800,
    "farben": {"linie": "#222222", "text": "#222222"},
    "orte": [
      {"id": "p1", "x": 120, "y": 300, "startort": true, "ziel": {"cmid": 101, "name": "Einstieg ins Netzwerk"}},
      {"id": "p2", "x": 380, "y": 160, "ziel": {"cmid": 102, "name": "Planen"}},
      {"id": "p3", "x": 620, "y": 300, "titel": "Abschluss", "zielort": true}
    ],
    "wege": [
      {"von": "p1", "nach": "p2", "bogen": {"x": 220, "y": 180}},
      {"von": "p2", "nach": "p3"}
    ]
  }
  </script>
</section>
```

Eine zweite Variante ist ein zweites `<section>` mit eigener `data-moocp-variante` (Buchstaben, Ziffern, `_`, `-`).

**Antwort des Werkzeugs.** Fehler verhindern die Datei: beheben und neu bauen. Hinweise (Beschriftung über dem Rand, `wege_verbergen`, unerreichbar, Lücke, mögliche Umgehung, verborgenes oder fehlendes Ziel, fehlende Abschlussverfolgung) verhindern nichts: Behebe zuerst, was an deinem Datenblock liegt (etwa ein fehlendes `ziel`), nenne den Rest und lass die Lehrkraft entscheiden; `wege_verbergen` bleibt, wenn die Lehrkraft es gewählt hat oder die Karte es schon hatte, nenne dann nur die Folgen. Gib ihr den Pfad von `<Name>.prototyp.html`; die fertige Datei liest du nicht. Ob dein Text zum Datenblock passt, prüft das Werkzeug nicht.

**Ohne eingebauten Editor** (Meldung „Ohne eingebauten Karteneditor“, Plugin-Version passt nicht): Durchspielen und „Stand kopieren“ gehen weiter. Bau nur für diesen Fall das Ziehen selbst einfach nach: ein Skript in deiner HTML-Datei, nach dem `load`-Ereignis über `window.moocpPrototype.variants[n]` (`state` im Kartenformat, `host` mit der Karte im `shadowRoot`, `setState(state)` zeichnet neu), und baue neu. Gib der Lehrkraft den Befundblock aus der Antwort für ein Issue.
