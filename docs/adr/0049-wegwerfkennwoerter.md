# E49 Wegwerfkennwörter darf die KI kennen

Status: gilt. Konkretisiert A2; das Protokoll regelt A4.

## Entscheidung

Ein **Wegwerfkennwort** ist ein Kennwort, das die Lehrkraft den Lernenden selbst nennt, damit sie in eine Aktivität hinein- oder wieder herauskommen. Die KI darf es lesen, nennen, vorschlagen und setzen. Das ist Absicht, keine Lücke, und in Reviews kein Befund.

| Wegwerfkennwort | Feld in Moodle |
|---|---|
| Kennwort eines Tests | `quizpassword`, bei einer Gruppenüberschreibung `password` |
| Kennwort zum Beenden des Safe Exam Browser | `seb_quitpassword` |
| Kennwort einer Lektion | `password` von `mod_lesson` |
| Termin-Kennwort einer Anwesenheit | `studentpassword` von `mod_attendance` |

**Warum das in Ordnung ist:**

- Es ist nicht geheim: Eine ganze Lerngruppe bekommt es gesagt, benutzt es einmal, und danach denkt sich die Lehrkraft ein neues aus.
- Es öffnet nur diese eine Aktivität, kein Konto.
- Die KI arbeitet für die Lehrkraft und hat keinen Kontakt zu den Lernenden, kann es ihnen also nicht vorab verraten.
- Die Lehrkraft braucht es im Gespräch, etwa um es auf ein Aufgabenblatt zu setzen oder nachzufragen, welches gerade gilt.

**Was davon nicht erfasst ist:**

- **Zugangsdaten eines Moodle-Kontos.** Für sie gilt A2 ohne Abstriche.
- **Schlüssel zu fremden Diensten**, etwa Schlüssel und gemeinsames Kennwort eines externen Tools (`resourcekey` und `password` von `mod_lti`). Sie sind geheim, gelten lange und werden Lernenden nie genannt. Die KI soll nur erfahren, ob sie gesetzt sind ([E50](0050-umfang-je-aktivitaetsart.md)).

Der Name des Felds entscheidet also nicht: `password` ist bei der Lektion ein Wegwerfkennwort und beim externen Tool ein Schlüssel. Es zählt, ob die Lehrkraft es den Lernenden nennt. Im Zweifel gilt ein Feld als geheim, bis es hier steht.

**Plugins** bekommen die Werte geheimer Felder auch nicht: Die App nimmt sie aus jeder HTML-Antwort an ein Plugin, mit und ohne Weg zur KI (`textFuerPlugin`, dieselbe Regel `geheimnisseEntfernen` wie für abgelegte Kopien). Ein Plugin mit Weg zur KI könnte sie sonst weiterreichen.

Im Protokoll der App stehen auch Wegwerfkennwörter nicht (A4). Dort braucht sie niemand, und eine Regel für alle Kennwortfelder kann keines vergessen.

## Verworfen

- **Alle Kennwortfelder vor der KI verbergen:** schützt nichts, was geheim ist, und nimmt der Lehrkraft die Auskunft, welches Kennwort gerade gilt.
- **Alle Kennwortfelder zeigen:** gäbe auch Schlüssel zu fremden Diensten preis.
