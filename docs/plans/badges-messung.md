# Messung Kursabzeichen (Issue #27)

Gemessen am 13.12.2026 auf einer Testinstanz mit **Moodle 5.1.10** (Quell- und Ziel-Testkurs, ohne Empfänger).

## Teil 1 – Sicherung und Wiederherstellung (`users=0`, `badges=1`)

- **`badges.xml` enthält:** Name, Beschreibung, `usercreated`/`usermodified` (nur Nummern), `issuername`, `issuerurl` (Instanzadresse), `issuercontact`, Nachricht, Betreff, Status, Sprache, `imagecaption`, Kriterien samt `module_<cmid>`, leeres `<manual_awards>`; dazu leere Blöcke für Ausrichtungen, verwandte Abzeichen und Schlagwörter.
- **Nicht enthalten:** keine Verleihungen (`badge_issued`), keine `users.xml`. Bilddateien enthalten weder Autor noch `userid`.
- **Unterschied Moodle 4.5 vs. 5.1:** `imageauthorname`, `imageauthoremail` und `imageauthorurl` existieren in 5.1 weder im Formular noch in `badges.xml` (im 4.5-Quelltext vorhanden).
- **Nachricht:** enthält neben `%badgelink%` einen festen Link `<Instanz>/badges/mybadges.php`.
- **Wiederherstellung (Verschmelzen Quell- → Ziel-Testkurs):** Abzeichen kommt **deaktiviert** an, Kriterium zeigt auf die wiederhergestellte Aktivität, 0 Empfänger.
- **Nicht live gemessen:** gefülltes `<manual_awards>` (`award.php` bleibt gesperrt). Laut 4.5-Quelltext stehen `recipientid`/`issuerid` unabhängig von `users` in `badges.xml`; die erweiterte Regel `<(manual_award|userid)\b` lehnt solche Archive ab (Unit-Test vorhanden).

## Teil 2 – Verwaltungsseiten unter `/badges/` (mit 0 Empfängern gemessen)

- **`index.php?type=2`:** Name, Status, Kriterien, Empfänger/innen (Zähler, verlinkt auf `recipients.php`), „An mich verliehen“, Aktionen. Keine Namen, keine `/user/`-Links. Laut 5.1-Quelltext bleibt die Spalte auch mit Empfängern ein Zähler.
- **`newbadge.php`:** in 5.1 veraltet, leitet per 303 auf `edit.php?courseid&action=new`.
- **`edit.php` (neu/Einstellungen/Mitteilung), `criteria.php`, `criteria_settings.php`:** keine Personennamen; Aktivitätsliste nennt Aktivitätsnamen. Navigation verlinkt `overview.php`, `recipients.php` (mit Zähler), `endorsement`, `related`, `alignment`.
- **`action.php`:** ohne `copy` leere Seite; laut 5.1-Quelltext nur für Kopieren → `edit.php` (keine Namensseite; Kopieren selbst nicht ausgeführt).
- **Getesteter Ablauf:** Anlegen (verborgen/deaktiviert), Kriterium „Aktivitätsabschluss“ setzen und Löschen über `index.php?…&delete&confirm&sesskey` funktionieren über die App-Sitzung.
- **Aktivieren:** läuft in 5.1 per JavaScript (`data-action=enablebadge`), nicht über `action.php` (Ajax-Dienst nicht gemessen).

## Offene Punkte für die Entscheidung

- `edit.php?id=` und `criteria*.php` unterscheiden per URL nicht zwischen Kurs- und Website-Abzeichen; das müsste die App selbst prüfen.
- Kriterium entfernen braucht zusätzlich `criteria_action.php` (bisher nicht freigegeben).
- Die Sperrregel `/badges/` blockiert auch Abzeichen-Bilder unter `pluginfile.php`.
- Noch nicht live gemessen: Seiten mit echten Empfängern, aktives Abzeichen, Moodle-4.5-Instanz, manuelle Verleihung.
