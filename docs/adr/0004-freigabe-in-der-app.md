# E4 Freigabe in der App statt im Chat

Status: gilt.

## Entscheidung

Ändern, Verschieben, Sichtbarkeit und Löschen brauchen eine Freigabe in der App (Dialog mit Änderungsübersicht und Zeilenvergleich), nicht im Chat; ohne Entscheidung binnen 30 Minuten wird nichts geschrieben, ebenso, wenn der Client nicht mehr auf das Werkzeug wartet (Abbruch, etwa nach dem Zeitlimit des Clients, E21): Dann schließt sich der Dialog, sonst schriebe eine späte Freigabe, während die KI den Vorgang für gescheitert hält.

Mehrere Aktionen an einem Objekt (Test, Fortschrittsliste, Board) gehen durch eine Freigabe, ebenso Änderungen an Inhalten mehrerer Seiten eines Abschnitts (`aendern_mehrere`, `links_setzen`) – der Dialog zeigt jede Seite mit Namen und Zeilenvergleich, und die Grenze ist der Abschnitt. Ausnahme: `abgabebausteine_im_kurs_tauschen` bündelt Aufgaben eines ganzen Kurses in einer Freigabe, weil dort jede denselben von moocp festgelegten Text bekommt ([E52](0052-abgabebaustein.md)). Die Links einer Lernsituation setzt die App selbst (`links_setzen`), nicht die KI von Hand: Das ist mechanisch, spart das Lesen und Bearbeiten jeder Seite, und die App sichert zu, dass sich am sichtbaren Text nichts ändert. Der Plan im Chat (A5) bleibt davor; eine Planungsebene im Code gibt es nicht. Wie viele dieser Dialoge kommen, stellt die Lehrkraft ein (E20).

Entschieden wird nur mit der Maus: Return, Enter und Leertaste nehmen nichts an, die Knöpfe sind nicht über die Tastatur zu erreichen, und sie nehmen erst 1,5 Sekunden nach dem Aufgehen Klicks an (Sperrzeit). Die Sperrzeit beginnt neu, sobald der Dialog wieder der oberste ist: Die Dialoge der App liegen übereinander (Freigaben mehrerer Profile, Dialoge eines Plugins, Warnungen), und schließt sich einer über einer offenen Freigabe, träfe der zweite Klick eines Doppelklicks sonst sie. Der Dialog holt sich nach vorn, während die Lehrkraft woanders tippt oder klickt, und ein Return oder Klick, der noch unterwegs war, gab sonst frei, ohne dass sie den Dialog gesehen hatte.

## Verworfen

Eine Liste freigegebener „Schreibkurse“ – die Lehrkraft soll in allen eigenen Kursen arbeiten können; die Sicherheit kommt aus Freigabe und Namensprüfung.
