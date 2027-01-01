# Release-Text auf GitHub

Form des Textes, den Nightly und stabile Version auf GitHub tragen (E39). Der Release-Workflow setzt den Abschnitt aus `CHANGELOG.md` ein; ein Maintainer stellt danach die Einleitung mit Bildern davor. Was Vorrang hat, legt er für jedes Release fest und sieht vor dem Veröffentlichen einen Entwurf.

## Aufbau

1. Einleitung: das eine Hauptthema dieses Releases in zwei bis drei Sätzen.
2. Kasten „Nach dem Update“ (`> [!IMPORTANT]`): nur, was jemand selbst tun muss. Grenzen und Sperren gehören nicht hinein.
3. Hauptthema mit großem Bild und wenigen Stichpunkten.
4. „Neu im Marketplace“: seit der letzten stabilen Version aufgenommene Plugins, je eine Spalte mit Name, Bild, Zweck, Systemen und, wo das Plugin ihn nennt, Autor. Ein Plugin wird nur mit Einverständnis seines Anbieters genannt.
5. Ein bis zwei weitere Höhepunkte mit Bildern.
6. Neue Aktivitäten, falls es welche gibt: eine Tabelle nach Zweck.
7. „Auch wichtig im Kursalltag“: Stichpunkte, je ein bis zwei Sätze.
8. „Alle Änderungen und Fehlerbehebungen“: der unveränderte Abschnitt aus `CHANGELOG.md`, eingeklappt mit `<details>`.

## Sprache

- Die Leserin und den Leser duzen („du“, „ihr“). Der eingeklappte CHANGELOG bleibt, wie er ist.
- Sagen, was sich ändert. Kein Werbespruch, keine Vorführung, keine Chatverläufe.
- Was nicht geprüft ist, heißt so.

## Bilder

- Echte Bildschirmfotos mit erfundenen Daten (A11), dazu Fotos und Karten unter CC0 oder gemeinfrei mit nachgesehener Lizenz und ohne Wasserzeichen. Keine Comic-Zeichnungen.
- Bildschirmfotos der App: das gebaute Paket mit eigenem `HOME` und eigenen XDG-Ordnern auf einem eigenen Bildschirm starten, nie die Instanz, mit der jemand arbeitet.
- Bilder als Anhänge an das Release hängen (`gh release upload`) und über die Download-Adresse einbinden. Nichts davon kommt ins Repository.

## Vorlage

````markdown
**moocp X.Y bringt …** (Hauptthema)

> [!IMPORTANT]
> **Nach dem Update:** …

## Hauptthema
![Was man sieht](https://github.com/<owner>/<repo>/releases/download/<tag>/bild.png)
- **Stichwort:** …

## Neu im Marketplace
| Plugin A | Plugin B |
|:--|:--|
| ![Plugin A](…) | ![Plugin B](…) |
| Zweck | Zweck |
| Systeme | Systeme |

## Viele neue Aktivitäten
| Lernen und Üben | Austausch und Rückmeldung | Organisieren |
|:--|:--|:--|
| … | … | … |

## Auch wichtig im Kursalltag
- **Bereich:** …

<details>
<summary>Alle Änderungen und Fehlerbehebungen</summary>

(Text, den der Workflow gesetzt hat)

</details>
````

## Einsetzen

Den gesetzten Text holen (`gh release view <tag> --json body -q .body`), in die Vorlage einfügen, mit `gh release edit <tag> --notes-file <datei>` ersetzen und prüfen, dass jedes Bild abrufbar ist. Der Update-Dialog der App zeigt Bild-Links, Tabellen und HTML-Auszeichnung als Text (#899); die ersten Absätze müssen deshalb auch als reiner Text verständlich sein.
