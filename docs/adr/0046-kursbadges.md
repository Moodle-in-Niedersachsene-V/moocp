# E46 Kursbadges: eng geöffnete Sperre, Kurszugehörigkeit, ja oder nein

Status: gilt. Umgesetzt: das Lesen (`kursbadges_lesen`). Anlegen, Ändern, Schalten, Archivieren und Löschen sind entschieden, aber noch nicht gebaut.

## Entscheidung

moocp unterstützt Kursbadges, nicht Website-Badges. Verleihen, Entziehen und Empfänger bleiben außen vor.

**Sperr-Ausnahme (E3).** Die Regel für `/badges/` bleibt in der allgemeinen Sperrliste und in der allgemeinen Positivliste gesperrt. Offen ist sie nur für einen eigenen Aufrufer der App (`sperrregelFuerKursbadge`, Regeln mit `nurKursbadge`), lesend für die Badge-Übersicht eines Kurses (`index.php?type=2&id=<Kurs>`, mit `page`), Einstellungen und Benachrichtigung eines Badges (`edit.php?id=<Badge>&action=badge|message`) und seine Kriterien (`criteria.php?id=<Badge>`). Empfänger, Verleihung, eigene und einzelne verliehene Badges, Rucksäcke, Website-Badges, `overview.php` und die Badge-Bilder unter `pluginfile.php` bleiben gesperrt. Die eingebaute Ausnahme gilt nicht für Plugins und nicht für den Browser der Bildschirmfotos. Zusatzadressen eines Plugins (E36, E42) sind davon unberührt und verhalten sich wie bisher.

**Kurszugehörigkeit.** Die Seiten eines Badges nennen nur seine Nummer, und eine Nummer sagt nicht, ob der Badge zum genannten Kurs oder zur Website gehört. Deshalb erreicht der Aufrufer diese Seiten nur über ein `CourseBadge`: einen Wert mit privatem Konstruktor, der nur beim Lesen der Übersicht des Kurses entsteht (Muster wie bei den Gruppenüberschreibungen, #567). Die KI nennt eine Nummer, die App sucht sie in der frisch gelesenen Liste; steht sie dort nicht, wird keine Seite dieses Badges geöffnet.

**Zu Verleihungen nur ja oder nein.** Die KI erfährt, ob ein Badge schon verliehen wurde (`schon_verliehen`), nicht wie oft und an wen. Die Übersicht zeigt eine Zahl mit Link auf die Empfänger; die App folgt dem Link nie, und die Zahl wird sofort zu ja oder nein. Die Angaben zur ausstellenden Stelle (`issuer*`) werden nicht gelesen. Was die KI bekommt, setzt die App aus benannten Feldern zusammen, nie aus dem Text ganzer Seiten.

**Freigaben (E20), für die Schreibwerkzeuge:** Anlegen und Kopieren fragen auf „alle“; Ändern, Ein- und Ausschalten und Archivieren auf „mittel“ und „alle“; Löschen fragt auf jeder Stufe. Gelöscht wird nur ein nie verliehener, ausgeschalteter Badge, sonst archiviert. Neu Angelegtes ist ausgeschaltet.

**Sicherung (E29)** nimmt Kursbadges ohne Nutzerdaten mit; die Einzelheiten stehen dort.

## Folgen

Ob Badges auf der Instanz oder für Kurse abgeschaltet sind und ob das Konto die Rechte hat, ermittelt die App zur Laufzeit (A9) und sagt es. Die Seiten sind am Moodle-Quelltext geprüft; Seiten eines verliehenen Badges und Moodle 4.5 sind nicht an einer Instanz gemessen.
