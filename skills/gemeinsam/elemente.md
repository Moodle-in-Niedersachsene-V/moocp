/* Gemeinsamer Block der Skills moodle und bbs-niedersachsen: wie ein interaktives
 * Element gebaut wird. build.py setzt ihn in references/elemente.md beider
 * Skills. Wofür sich eins anbietet, steht in einsatz.md. Was die App erzwingt
 * (Rahmen, Kopf, Prüfungen) und warum, steht in lib/moodle/elemente.dart;
 * dieselben Prüfungen am Entwurf in lernsituation_pruefen
 * (lib/moodle/lernsituation_pruefung.dart: elementFehler, codeInDatei) -- wer eine ändert, ändert alle drei.
 */
# Interaktive Elemente bauen

Wann ein Element passt, steht in `references/einsatz.md`, „Interaktive Elemente". Hier steht, wie es gebaut wird. Wie es aussieht und was es tut, ist offen — ein Element kann sein, was sich im Browser bauen lässt und an der Stelle hilft. Bindend ist nur, was hier über Rahmen, Datei und Prüfen steht: Daran hängen Abschottung und Datenschutz.

## Wie ein Element in die Seite kommt

Ein Element ist eine eigene HTML-Datei in `dateien/` des Ordners, eingebunden wie ein Bild:

```html
<p>Verschiebe den Regler und beobachte, wie der Strom mit der Spannung steigt.</p>
<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/ohmsches-gesetz.html" title="Ohmsches Gesetz ausprobieren" class="w-100 border-0" height="220"></iframe>
```

- **`sandbox="allow-scripts"`, genau so.** Der Rahmen schottet das Element ab: kein Zugriff auf die Moodle-Seite, die Sitzung, Cookies oder den Speicher des Browsers. Ohne `sandbox`, mit weiteren Rechten oder mit `allow` bzw. `allowfullscreen` (Vollbild, Zwischenablage, Kamera …) weist die App das Schreiben ab, außer mit einer Codeausnahme (unten).
- **`title`** sagt Screenreadern, was das Element ist. **`height`** in Pixeln, fest: Der Rahmen passt sich nicht an. Am schmalen Bildschirm scrollt man im Element; plane es so, dass es auch schmal noch geht.
- **Der Satz davor** sagt, was man mit dem Element tut. Gedruckt bleibt nur er.

Elemente stehen in Textseite, Buchkapitel, Textfeld und den Beschreibungen von Abschnitten und Aktivitäten. In Fragen und Wikis nicht: Für Interaktives in einer Frage gibt es STACK mit Zeichnungen (Skill `moodle-fragen`); ein Element in einer Frage nur mit Codeausnahme (unten). In einer Wikiseite entfernt Moodle jeden Rahmen beim Anzeigen (auf der Testinstanz gemessen, 16.12.2026), deshalb weist die App dort jeden `<iframe>` ab; das Element kommt auf eine Textseite, und das Wiki verlinkt sie mit ihrem exakten Titel.

## Die Datei

Ein vollständiges Dokument mit `<head>`. **Den Anfang des Kopfs setzt die App**, beim Anlegen und immer, wenn sich die Datei ändert: eine Content-Security-Policy, die jedes Nachladen und Senden sperrt außer vom eigenen Moodle, einen Wächter, der die Datei anhält, wenn jemand sie außerhalb des Rahmens öffnet, das Stylesheet des Themes und die Meldung von Fehlern ans Bildschirmfoto. Du schreibst diesen Teil nicht und änderst ihn nicht; in einer gelesenen Datei steht er zwischen `<!-- moocp: … -->` und `<!-- /moocp -->` — lass ihn stehen.

```html
<!DOCTYPE html>
<html lang="de">
<head>
<title>Ohmsches Gesetz ausprobieren</title>
<style>
  body { margin: 0; padding: .5rem; background: transparent; }
  .zeile { display: grid; grid-template-columns: 9rem 1fr 6rem; gap: .5rem; align-items: center; }
</style>
</head>
<body>
<div class="zeile">
  <label for="u">Spannung U</label>
  <input id="u" type="range" class="form-range" min="1" max="24" step="0.5" value="12">
  <output id="u-wert" for="u"></output>
</div>
<div class="alert alert-info" id="ergebnis" role="status"></div>
<script>
(function () {
  var u = document.getElementById('u');
  function zahl(x, stellen) {
    return x.toLocaleString('de-DE', { minimumFractionDigits: stellen, maximumFractionDigits: stellen });
  }
  function rechnen() {
    var U = parseFloat(u.value), I = U / 220 * 1000;
    document.getElementById('u-wert').textContent = zahl(U, 1) + ' V';
    document.getElementById('ergebnis').textContent = 'Strom I = ' + zahl(I, 1) + ' mA';
  }
  u.addEventListener('input', rechnen);
  rechnen();
})();
</script>
</body>
</html>
```

Was darin gilt:

- **Nichts von außen.** Kein `fetch`, keine Bibliothek, keine Schrift, kein Bild und kein Video von einem anderen Rechner: Jeder Aufruf verriete die IP-Adresse der Lernenden, und die Policy im Kopf sperrt es ohnehin. Bilder zeichnest du als SVG im Element (Stil wie in `references/zeichnungen.md`), Daten stehen im Skript. Ein Verweis gehört in den Text der Seite, nicht ins Element. Die App prüft das vor dem Schreiben und bricht mit einer Meldung ab, damit kein Element still scheitert.
- **Nichts merken.** Kein `localStorage`, keine Cookies: Der Rahmen sperrt sie, und ein Element ist zum Ausprobieren da, nicht zum Sichern. Nur in einer Aufgabe kann es seinen Stand abgeben und zurückbekommen (unten, „Abgeben in der Aufgabe“).
- **Aussehen vom Theme.** Das Stylesheet des Moodle liegt im Element, also gelten die Klassen der Seite: Knöpfe mit `btn btn-primary` oder `btn btn-secondary`, Felder mit `form-control`, Regler mit `form-range`, Rückmeldungen in Kästen mit `alert` (`references/html.md`). Ein `<style>`-Block im Element trägt nur die Anordnung — Raster, Zeichenfläche, Abstände —, keine Farben und Schriften für Knöpfe, Felder und Text. Die Ausnahme ist eine Zeichnung: Sie bringt Palette und Schrift im eigenen `<style>` mit, wie der Hausstil in `references/zeichnungen.md` es vorgibt. Die Regel „keine `style`-Attribute" gilt für die Seite; das Element ist ein eigenes Dokument, und ohne Gerüst ginge keine Zeichenfläche.
- **Deutsch rechnen.** Zahlen mit Komma annehmen und anzeigen: `parseFloat("1,5")` ergibt 1, also vor dem Rechnen das Komma durch einen Punkt ersetzen und zur Anzeige `toLocaleString('de-DE')` nehmen. Zahlenfelder bekommen `inputmode="decimal"`, damit das Handy die Zifferntastatur zeigt.
- **Maus, Finger, Tastatur.** Ziehen mit Pointer-Ereignissen (`pointerdown`, `pointermove`, `pointerup`), die Maus und Finger gleich behandeln. Die Fläche, auf der gezogen wird, bekommt im `<style>`-Block `touch-action: none`: Sonst übernimmt am Handy der Browser die Fingerbewegung zum Scrollen, und das Ziehen bricht ab. Beim `pointerdown` hält `setPointerCapture` den Zeiger fest, auch wenn der Finger über den Rand rutscht. Punkte in einer SVG rechnest du mit `new DOMPoint(e.clientX, e.clientY).matrixTransform(svg.getScreenCTM().inverse())` in ihre Koordinaten um, denn die Breite des Rahmens wechselt mit dem Bildschirm. Bedienbares ist ein `<button>` oder Formularfeld, damit es auch mit der Tastatur geht.
- **Vom Ergebnis her bauen.** Würfelt das Element Aufgaben, würfle zuerst das Ergebnis und baue die Aufgabe daraus, statt zu würfeln, bis es passt, und schließe triviale Fälle aus (Faktor 1, Ergebnis 0, ein Bruch, der schon gekürzt ist, wenn Kürzen geübt werden soll). Geh alle möglichen Würfe einmal durch, bevor das Element in den Kurs kommt; seltene Fälle fallen sonst erst im Unterricht auf.
- **Gerecht prüfen.** Antworten wertgleich annehmen (0,5 und 1/2), das Kürzen nur verlangen, wenn es Lernziel ist — dann drei Rückmeldungen: richtig, richtig aber nicht gekürzt, falsch. Wo mehrere Lösungen richtig sind, prüfe die geforderte Eigenschaft, nicht eine Musterlösung.
- **Nicht vorwegnehmen.** Was das Element live anzeigt, löst die Aufgabe nicht schon: Beim Zeichnen eines Rechtecks zeigt es die Seitenlängen, nicht die gesuchte Fläche.

## Abgeben in der Aufgabe

In der Beschreibung einer Aktivität Aufgabe kann ein Element seinen Stand als Abgabe eintragen und ihn beim nächsten Besuch zurückbekommen. Dazwischen steht der **Abgabebaustein**, ein festes Skript von moocp in derselben Beschreibung. Du schreibst, liest und änderst dieses Skript nie: `abgabebaustein_setzen` (im Skill `moodle`) fügt es ein und setzt die Einstellungen der Aufgabe, die es braucht. Lass es stehen, wenn du die Beschreibung änderst; schon ein geändertes Zeichen macht daraus Code, den die App abweist. Gespeichert und abgegeben wird mit den Knöpfen von Moodle, nie vom Element. Schlag es vor, wo Lernende im Element etwas erarbeiten, das die Lehrkraft sehen soll, und sag im Plan dazu, dass dafür ein Skript auf der Aufgabenseite läuft, dem sie in einem roten Fenster zustimmt. Höchstens ein Element je Aufgabe gibt ab. Über dem Element bietet der Baustein „Großansicht“ an: Sein Rahmen füllt dann das Browserfenster. Richte die Anordnung deshalb nach der Größe des Rahmens, sodass das Element ihn ausfüllt; für mehr Platz in einer Aufgabe braucht es kein zusätzliches Recht wie `allowfullscreen`. Ob der Baustein mit dieser Moodle-Version und diesem Theme erprobt ist, sagt die Antwort des Werkzeugs: Bitte die Lehrkraft, ihn vor dem Einsatz einmal mit einer Testlernenden oder einem Testlernenden durchzuspielen, vom Abgeben bis zum Wiederkommen.

Mit dem Baustein spricht das Element über genau drei Nachrichten. Die App erkennt sie am Wortlaut und sagt für andere Formen nichts zu, deshalb übernimm sie so; hinter `state:` und `open:` steht nur der Name einer Variablen, bei `open:` auch `true` oder `false`:

```js
var beruehrt = false, versuche = 0, beantwortet = false;
// Bei jeder Änderung durch die Lernenden aufrufen, auch beim Ziehen und Klicken.
function beruehren() { beruehrt = true; melden(true); }
// Ob es Änderungen gibt, die noch nicht abgegeben sind; dann fragt der Browser vor dem Verlassen nach.
function melden(offen) { parent.postMessage({ moocpSubmission: 1, type: 'changes', open: offen }, '*'); }
document.addEventListener('input', beruehren);
addEventListener('message', function (e) {
  var d = e.data;
  if (e.source !== parent || !d || d.moocpSubmission !== 1 || d.type !== 'load') return;
  beantwortet = true;
  abgebenKnopf.hidden = d.canSubmit !== true;
  if (typeof d.state === 'string' && !beruehrt) standLaden(d.state);
});
(function anmelden() {
  if (beantwortet || versuche++ === 10) return;
  parent.postMessage({ moocpSubmission: 1, type: 'register' }, '*');
  setTimeout(anmelden, 500);
})();
abgebenKnopf.addEventListener('click', function () {
  var stand = JSON.stringify(aktuellerStand());
  parent.postMessage({ moocpSubmission: 1, type: 'submit', state: stand }, '*');
});
```

- **Der Knopf „Abgeben“ ist anfangs verborgen** und erscheint erst mit der Antwort. Ohne Baustein, in der Moodle-App oder nach der endgültigen Abgabe bleibt er weg, ohne Fehlermeldung.
- **Der Weg von Hand bleibt:** Das Element zeigt seinen Stand auf Wunsch als Text zum Kopieren. Auf ihn verweist der Baustein, wenn das Abgeben einmal nicht geht.
- **Einen Stand prüfst du wie eine fremde Datei**, bevor du ihn lädst: Lernende können das Feld ändern. Geladen wird nur, solange das Element unberührt ist. Der Stand ist Text, höchstens 64 KiB.
- **`changes` meldet offene Arbeit** (`open: true`), damit der Browser vor dem Verlassen der Seite nachfragt; passt der Stand wieder zum abgegebenen, geladenen oder anfänglichen, `open: false`; nicht beim Abgeben.
- **`submit` nur direkt aus dem Klick auf „Abgeben“**; ohne frischen Klick beachtet der Baustein die Nachricht nicht.
- **Nach dem Abgeben** öffnet sich Moodles Seite „Abgabe bearbeiten“, und das Element startet dort mit diesem Stand neu. Wer weiterarbeitet, drückt noch einmal „Abgeben“; weise darauf hin, solange sich der Stand vom geschickten unterscheidet.

Meldet die Lehrkraft, dass das Abgeben aus dem Element nicht mehr geht, tausche den Baustein mit `abgabebaustein_setzen` (aktion `tauschen`); dafür brauchst du Nummer und genauen Namen der Aufgabe, das Skript liest die App selbst. Geht es danach immer noch nicht, passt diese Moodle-Instanz nicht dazu, und es bleibt der Weg von Hand.

## Skript-Vorlagen eines Plugins

Bringt ein zugelassenes Plugin ein festes Skript mit (sein Skill nennt die Vorlage), setzt du es mit `skript_einbauen` (cmid, vorlage, werte) – nie selbst abschreiben und nie mit `code_ausnahme`. Die Lehrkraft hat dem Code beim Zulassen zugestimmt. Nenne die Aktivität und die Werte im Plan, und gib ihr danach den Hinweis aus der Antwort weiter.

## Codeausnahme

Manchmal braucht ein Element bewusst mehr, als der Rahmen erlaubt – Vollbild für einen Editor, der Fläche braucht (`allowfullscreen`), das Speichern eines Stands als Datei (`sandbox="allow-scripts allow-downloads"`) – oder eine Seite soll bewusst ein Skript tragen, etwa einen bereitgestellten Chatbot. Dafür nehmen die schreibenden Werkzeuge den Parameter `code_ausnahme` an: eine Begründung in einem Satz, warum genau hier eine Regel nicht gelten soll. Die App bricht dann nicht ab, sondern zeigt der Lehrkraft ein rotes Fenster mit jeder Fundstelle, was sie darf, und deiner Begründung, auf jeder Stufe der Bestätigungen. Nur ihr „Trotzdem ausführen“ gibt diesen einen Vorgang frei; beim nächsten Schreiben fragt die App wieder.

Fordere sie nur an, wenn die Lehrkraft genau das ausdrücklich will, und nenne sie im Plan (A5) mit dem Recht, das gebraucht wird, und was es erlaubt. Nie als Ausweg nach einer Fehlermeldung: Meldet die App Code ohne Abschottung, den du nicht bewusst eingebaut hast, ist das ein Fehler im Entwurf, und den behebst du. Erweitere einen Rahmen nur um das eine Recht, das gebraucht wird; `allow-same-origin` hebt die Abschottung ganz auf und gehört nicht dazu. Den Kopf der App bekommt das Element auch so: Nachladen bleibt gesperrt, und außerhalb des Rahmens hält es an. In einer Frage geht ein Element nur mit Codeausnahme, im Wiki gar nicht. Ein Filter vor manchen Instanzen weist Formulare mit `<script>` trotzdem ab – das ist eine Schutzmaßnahme des Betreibers, die du nie umgehst.

## Prüfen und übergeben

Steht das Element auf einer Textseite oder in einem Buchkapitel, nimm vor dem Sichtbarschalten ein `bildschirmfoto` auf: Es zeigt das Element im Anfangszustand, prüft, dass `height` reicht, und meldet Fehler im Skript als „Fehler im Element: …". Klicken kann es nicht. Was die Lehrkraft einmal ausprobieren sollte — die Knöpfe, einen Grenzfall —, sagst du im Bericht in einem Satz. Für ein Element in einem Textfeld oder einer Beschreibung gibt es kein Bildschirmfoto; dort sieht die Lehrkraft nach, und du sagst ihr, worauf.

## Lesen und ändern

Ein Element kommt mit seiner Seite: Das Lesewerkzeug legt die Datei in `dateien/`, und die Übersicht nennt sie „als interaktives Element eingebunden". Geändert wird die Datei dort, dann `aendern`; die Freigabe zeigt ihre Zeilen wie die einer Seite. Bearbeitet die Lehrkraft die Seite im Moodle-Editor, bleibt das Element erhalten.

Nennt die Übersicht einen **leeren Rahmen** oder einen Rahmen **mit `srcdoc`**, ist ein Element verloren oder geht beim nächsten Bearbeiten im Editor verloren; der Neubau als Element gehört in den Plan.
