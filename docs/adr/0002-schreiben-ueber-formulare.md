# E2 Schreiben über die Formulare, so wie ein Browser sendet

Status: gilt.

## Entscheidung

Geschrieben wird über die Formulare, so wie ein Browser sendet: kein Plugin, kein Token. Die Rechteprüfung bleibt Moodles eigene; die App darf genau das, was die angemeldete Lehrkraft darf. Warum kein Plugin und kein Token: [E23](0023-kein-moodle-plugin.md).

## Auswahl eines fremden Kurses (Unterkurs)

Der Unterkurs (`mod_subcourse`) verweist über eine Auswahl auf einen anderen Kurs. Ein Formular, das diese Auswahl verliert, speichert ohne Meldung einen anderen Stand. Deshalb gilt:

- Der Zielkurs wird mit Kursnummer **und** Kursname verlangt; beide müssen zu derselben angebotenen Auswahl passen.
- Bietet Moodle an, den bisherigen Zielkurs nur noch zu behalten (er ist nicht mehr wählbar), speichert moocp den Unterkurs gar nicht. Ebenso ohne Zielkurs. Die Regel steht beim Absenden und gilt damit für jeden Speicherweg.
- Die Rückleseprobe vergleicht den Zielkurs mit seiner Nummer.
- Die Ansichtsseite der Aktivität steht nicht auf der Positivliste; sie zeigt Ergebnisse von Lernenden.

