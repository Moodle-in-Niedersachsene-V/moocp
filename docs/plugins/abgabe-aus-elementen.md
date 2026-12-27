# Abgeben aus einem interaktiven Element

> Zur Erprobung eingebaut, die Entscheidung steht noch aus ([E52](../adr/0052-abgabebaustein.md)). Womit die Versionen des Bausteins erprobt sind, sagt moocp beim Einfügen und Tauschen.

Für alle, die interaktive Elemente bauen, von Hand, mit der KI oder in einem Plugin. Ein Element in der Beschreibung einer Aktivität Aufgabe kann seinen Stand über den **Abgabebaustein** ins Abgabefeld eintragen und bekommt den gespeicherten Stand beim nächsten Besuch zurück. Den Baustein schreibt moocp mit `abgabebaustein_setzen` in die Aufgabe; das Element spricht nur über Nachrichten mit ihm.

- [Ablauf](#ablauf)
- [Nachrichten, Version 1](#nachrichten-version-1)
- [Was das Element beachtet](#was-das-element-beachtet)
- [Form der Abgabe](#form-der-abgabe)

## Ablauf

1. Das Element meldet sich beim Laden an und wiederholt das, bis es eine Antwort bekommt (etwa alle 500 ms, höchstens zehnmal).
2. Der Baustein antwortet mit dem Stand und damit, ob die Person gerade abgeben kann. Erst dann zeigt das Element „Abgeben“. Ohne Antwort bleibt es beim Weg von Hand, ohne Fehlermeldung.
3. Nach „Abgeben“ schickt das Element seinen Stand. Der Baustein nimmt ihn nur unmittelbar nach einem Klick oder Tastendruck im Element an, öffnet Moodles Seite „Abgabe bearbeiten“ und trägt ihn dort ein. Das Element startet dort neu und bekommt diesen Stand zurück.
4. Der Baustein rollt zu Moodles Speichern-Knopf und sagt dort, dass er zu drücken ist. Außerdem legt er über das Element den Hinweis, dass noch nicht gespeichert ist; die Lernenden schließen ihn mit „Weiter bearbeiten“; er erscheint beim nächsten Abgeben wieder. Die Lernenden speichern und geben ab, mit den Knöpfen von Moodle; der Baustein drückt nie selbst. Bis zum Speichern fragt der Browser vor dem Verlassen nach. Wird die Seite trotzdem ohne Speichern verlassen, bietet die Aufgabenseite im selben Tab an, den Stand wieder einzutragen oder ihn zu verwerfen; gespeichert wird auch dann mit Moodles Knopf.

Über dem Rahmen setzt der Baustein außerdem den Knopf „Großansicht“: Der Rahmen füllt dann das Browserfenster unter einem schmalen Streifen der Seite. Das Element muss dafür nichts tun und lädt nicht neu; seine Anordnung sollte sich aber nach der Größe des Rahmens richten und ihn ausfüllen.

## Nachrichten, Version 1

Das Element sendet genau diese drei. Die Prüfung von moocp lässt sie am Wortlaut zu: diese Felder in dieser Reihenfolge, als `state` und `open` nur der Name einer Variablen oder bei `open` auch `true` und `false` (auch kurz `state` oder `open`), einfache oder doppelte Anführungszeichen, wahlweise `window.` davor. Für andere Formen gibt es keine Zusage; `parent.postMessage` mit anderem Inhalt weist die Prüfung als Zugriff auf die Moodle-Seite ab.

```js
parent.postMessage({ moocpSubmission: 1, type: 'register' }, '*');
parent.postMessage({ moocpSubmission: 1, type: 'submit', state: stand }, '*');
parent.postMessage({ moocpSubmission: 1, type: 'changes', open: offen }, '*');
```

`changes` ist freiwillig. Mit `open: true` meldet das Element Änderungen, die noch nicht abgegeben sind: Der Browser fragt dann nach, bevor die Seite verlassen wird (nur, wenn die Person abgeben kann; den Text der Rückfrage bestimmt der Browser). `open: false` nimmt das zurück. Sobald der Baustein einen Stand annimmt, gelten die gemeldeten Änderungen als mitgenommen; bis er gespeichert ist, fragt der Baustein von sich aus nach. Arbeitet die Person danach weiter, schickt das Element `changes` mit `open: true` erneut; der Baustein merkt sich keine Änderungen.

Verglichen wird mit dem zuletzt geladenen oder abgegebenen Stand; wurde nichts geladen und nichts abgegeben, mit dem Anfangsstand des Elements. Nach `submit` schickt das Element nichts: Um die Rückfrage kümmert sich dann der Baustein. Ein `open: false` des Elements nähme sie auch dann weg, wenn der Baustein den Stand nicht angenommen hat.

 Moodles eigene Rückfrage bei geänderten Formularen bleibt davon unberührt. Ein Element, das die Nachricht nie schickt, läuft wie bisher, und ein älterer Baustein beachtet sie nicht. Die Version des Kanals bleibt 1.

Der Baustein antwortet auf jede Anmeldung des Rahmens, der sich zuerst gemeldet hat. Meldet sich ein zweiter, bekommt dieser keine Antwort, und der erste erfährt mit `state: null` und `canSubmit: false`, dass nichts mehr eingetragen wird.

```js
{ moocpSubmission: 1, type: 'load', state: '…' /* oder null */, canSubmit: true }
```

| Feld | Bedeutung |
|---|---|
| `moocpSubmission` | Version des Kanals. Eine Nachricht mit einer anderen Zahl beachten beide Seiten nicht. |
| `state` | Auf der Aufgabenseite der zuletzt gespeicherte Stand, auf der Seite „Abgabe bearbeiten“ der eingetragene. Will die Person den Inhalt des Felds dort nicht ersetzen, ist es trotzdem der Stand, den das Element geschickt hat, nicht der Inhalt des Felds; das Feld bleibt unverändert. Text, höchstens 64 KiB in UTF-8, nicht leer. Was darin steht, bestimmt das Element, üblich ist JSON. `null`: Es gibt keinen lesbaren Stand. |
| `canSubmit` | Ob die Person jetzt abgeben kann. Nach der endgültigen Abgabe `false`, der Stand kommt trotzdem. `false` auch in Browsern, die `navigator.userActivation` nicht kennen. Eine spätere Nachricht kann den Wert ändern. |

## Was das Element beachtet

- Nachrichten nur annehmen, wenn `event.source === parent` ist und `moocpSubmission` und `type` stimmen. `state` prüfen wie eine geladene Datei: Er stammt aus einem Feld, das die Lernenden ändern können.
- `submit` direkt aus dem Klick auf „Abgeben“ schicken, nicht nach einer Wartezeit und nicht von selbst. Ohne frischen Klick beachtet der Baustein die Nachricht nicht.
- Einen Stand nur laden, solange das Element unberührt ist.
- Auf der Seite „Abgabe bearbeiten“ steht im Feld der zuletzt geschickte Stand. Wer danach im Element weiterarbeitet, drückt noch einmal „Abgeben“; das Element weist darauf hin, solange sich sein Stand vom geschickten unterscheidet. Wer die Seite ohne Speichern verlässt, findet im Element auf der Aufgabenseite wieder den gespeicherten Stand; den nicht gespeicherten bietet der Baustein daneben an.
- Nach jeder Änderung `changes` mit `open: true` schicken; `open: false`, wenn der Stand wieder dem abgegebenen, geladenen oder, ohne beides, dem anfänglichen entspricht; nicht beim Abgeben.
- Den Weg von Hand immer anbieten: den Stand anzeigen und kopieren lassen.
- Höchstens ein Element je Aufgabe gibt ab, und es steht in der Beschreibung selbst. Melden sich zwei an, nimmt der Baustein aus keinem etwas.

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

## Form der Abgabe

Im Online-Text steht ein lesbarer Satz und darunter der Stand in einem `<pre>`:

```text
MOOCP-STAND:1:<Prüfsumme>:<Base64>
```

| Teil | Bedeutung |
|---|---|
| `MOOCP-STAND` | Marke, an der ein Programm den Stand in einem kopierten Text findet |
| `1` | Version dieser Form |
| Prüfsumme | CRC-32 (wie in ZIP und PNG) über den Base64-Text, acht Hexadezimalziffern in Kleinbuchstaben |
| Base64 | der Stand in UTF-8, Standardalphabet mit Auffüllzeichen |

Wer eine Abgabe zurückliest, etwa über „Aus Zwischenablage laden“, prüft Marke, Version und Prüfsumme und lädt nur einen unbeschädigten Stand. Die Prüfsumme erkennt Schäden, keine absichtliche Änderung.
