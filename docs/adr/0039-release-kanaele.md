# E39 Release-Kanäle: stabil und Nightly

Status: gilt. Ergänzt E12 (wie eine Version entsteht), E19 (Update-Prüfung) und E24 (Plattformen); wie Maintainer zusammenarbeiten, steht in [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Entscheidung

Es gibt zwei Kanäle: **Stabil** und **Nightly**. Wer Neues früh ausprobieren will, wählt in der App „Testversionen (Nightly)“; alle anderen bleiben auf „Stabil“. Damit tragen die Tester die Prüfung im Betrieb, und die Maintainer können ausliefern, ohne einander bei jedem Pull Request aufzuhalten. Die Sorgfalt geht dabei nicht verloren, sie liegt an anderer Stelle: im Review nach dem Merge, in der Bewährung bei Testern und in der gemeinsamen Freigabe stabiler Versionen.

### Woher eine Nightly kommt

Eine Nightly ist ein Stand von `main`. Gebaut und veröffentlicht wird sie von GitHub Actions, wenn ein Maintainer es von Hand startet; das darf jeder Maintainer allein und jederzeit – so kommt eine Korrektur, die schon getestet ist, ohne Warten zu den Testern. Einen Zeitplan gibt es nicht: Was zu den Testern geht, hat jemand entschieden. Der Name „Nightly“ sagt nichts über den Zeitpunkt. Einen eigenen Zweig für Nightlies gibt es nicht.

Der Tag heißt `v<kommende Version>-nightly.<JJJJMMTT>.<n>`, etwa `v0.13.0-nightly.20261120.1`; das Release ist bei GitHub als Vorabversion markiert. In der App, unter „Über“ und mit `--version` heißt eine Nightly auf jeder Plattform gleich, `0.13.0.20261120.1`, ohne „nightly“: macOS erlaubt in der Version einer App nur Ziffern und Punkte, und dass eine Lehrkraft auf jedem Rechner dieselbe Version sieht, ist wichtiger als das Wort. Erkennbar ist die Nightly am Datum dahinter, das eine stabile Version nicht hat. Die kommende Version ist die, die in `pubspec.yaml` auf `main` steht, und sie ist immer die nächste **Nebenversion** (0.13.0 nach 0.12.0): Die Fehlerversionen (0.12.**1**) bleiben den Hotfixes vorbehalten. Wirksam wird die Nummer erst, wenn daraus ein Release gebaut wird, und dort wird sie geprüft: Der Workflow veröffentlicht keine Nightly einer Fehlerversion, weil aus ihr nie eine stabile Version würde. Für den Vergleich gilt `0.13.0-nightly.…` < `0.13.0`, auch in der Form ohne „nightly“: Wer eine Nightly hat, bekommt die stabile Version derselben Nummer als Update. Als Text des Releases trägt die Nightly den Abschnitt der kommenden Version aus `CHANGELOG.md`, wie er auf diesem Stand steht; die Lehrkraft sieht deutsche Zeilen, keine englischen Titel von Pull Requests. Davor stellt ein Maintainer auf GitHub eine Einleitung mit Bildern; der Abschnitt bleibt darunter vollständig erhalten ([Release-Text](../agents/release-text.md)). Das gilt ebenso für stabile Versionen.

### Wie eine Nightly stabil wird

Im Regelfall wählt ein Maintainer eine veröffentlichte Nightly – nicht zwingend die letzte – und startet in GitHub Actions die stabile Version aus genau ihrem Commit. Gebaut wird also nur, was Tester schon in der Hand hatten, und `main` arbeitet daneben weiter. Die Schranke:

- die Nightly ist mindestens 14 Tage veröffentlicht (bei zwei Maintainern und in den Ferien kommt in kürzerer Zeit zu wenig Rückmeldung);
- kein offenes Issue mit den Labels `nightly` und `bug` betrifft diese oder eine frühere Nightly;
- der andere Maintainer bestätigt im GitHub-Environment `stable`, dass er die Nightly selbst lange genug benutzt hat; wer den Lauf gestartet hat, kann ihn dort nicht selbst bestätigen. Eine stabile Version braucht so immer beide.

**Gemeinsame Ausnahme.** Beide Maintainer können einen geprüften Stand von `main` direkt als stabile Nebenversion freigeben, auch ohne vorherige Nightly oder Mindestwartezeit. Der startende Maintainer wählt die Ausnahme ausdrücklich, nennt den vollständigen Commit-SHA und begründet sie im Lauf. Grüne technische Prüfungen und die Bug-Schranke bleiben Pflicht; bei der direkten Freigabe sperrt jedes offene Issue mit beiden Labels `nightly` und `bug`. Der andere Maintainer bestätigt im Environment `stable` den konkreten Stand und die Begründung; Selbstfreigabe bleibt ausgeschlossen. Vor der Veröffentlichung prüft der Workflow die Schranken erneut und hält SHA, Begründung, Antragsteller, Bestätigung und Lauf im Release fest. Die Ausnahme überspringt nur die Nightly-Veröffentlichung und Wartezeit, keine technische Prüfung oder zweite Zustimmung.

Die Versionsnummer allein bindet keinen Quellstand: Eine `0.15.0` darf zunächst als Nightly erscheinen und später aus demselben oder einem neueren geprüften `main`-Stand als Stable `0.15.0` freigegeben werden. Für den neueren Stand gilt entweder wieder der reguläre Nightly-Weg oder die gemeinsame Ausnahme.

Auf beiden Wegen wird die Version Tag `v<Version>` und Release wie in E12, und `main` springt auf die nächste Nebenversion (der Workflow schiebt den Zweig und öffnet ein Issue, den PR öffnet ein Maintainer, weil die Organisation PRs aus Actions verbietet); was nach dem gewählten Commit gemergt wurde, gehört zu ihr.

### Reviews: Ship, Show, Ask

Jeder Pull Request gehört zu einer von drei Arten (nach Rouan Wilsenach, „Ship / Show / Ask“):

- **Show** (Vorgabe): Wer ihn gestellt hat, merged selbst, sobald `flutter analyze` und `flutter test` grün sind; der andere Maintainer reviewt danach und setzt `post-reviewed`. Was er findet, wird ein Folge-Issue oder ein Folge-PR.
- **Ask**: für Hotfixes, weil sie ohne Nightly dazwischen zu den stabilen Nutzern gehen, für jede Änderung, die den Schutz der Personendaten, Freigaben, Zugangsdaten oder den Update-Weg lockert oder umbaut, weil ein Fehler dort den größten Schaden anrichtet, und für jede Änderung an den Regeln der Zusammenarbeit (`CONTRIBUTING.md`, `.github/CODEOWNERS`, `CLAUDE.md`, `AGENTS.md`, `docs/agents/`), weil sie bestimmen, wie alle arbeiten. Beide Maintainer dürfen nach den erforderlichen technischen Prüfungen selbst mergen, ohne vorherige Zustimmung des anderen. Der jeweils andere Maintainer prüft dringend nach und setzt `post-reviewed`. Der tägliche Projektbericht zeigt ausstehende Ask-Nachprüfungen im Cockpit rot, getrennt nach zuständigem Maintainer und mit direkten Diff-Links. Bedenken führen zur Diskussion, einem Revert oder einem Folge-PR.
- **Ship**: Tippfehler und reine Textkorrekturen, kein Review.

Ein Issue, ein Pull Request: Kleine Pull Requests lassen sich nach dem Merge einzeln ansehen, ein großer Sammel-PR macht daraus das Riesen-Review, das diese Regel vermeiden soll. Ein KI-Review läuft an jedem Pull Request mit; was davon übernommen wird, entscheidet ein Mensch. Wer unsicher ist, ob etwas vorher besprochen werden sollte, fragt vor dem Merge, bei Eile per Telefon; den PR eines Dritten merged ein Maintainer erst nach seinem Ja.

**Der Inhalt entscheidet, nicht die Datei.** Ob ein Pull Request Ask ist, richtet sich danach, was er bewirkt, nicht danach, welche Dateien er berührt. Post-Reviews bleiben sinnvoll, haben aber keine Frist vor einem Release und sperren weder Nightly noch stabile Versionen. Eine Nightly ist bewusst weniger geprüft; für die stabile Freigabe zählen die Bewährung im Betrieb, offene Fehler und die Bestätigung des anderen Maintainers.

### Hotfix: einen Fehler der stabilen Version beheben

Wird in der stabilen Version ein Fehler gefunden, während auf `main` schon Neues liegt, soll die Korrektur zu den Nutzern, ohne das Neue mitzunehmen. Dafür entsteht ein Release-Zweig, und zwar erst, wenn er gebraucht wird:

```
main           A ── B ── C ── F′ ── D     F′ = die Korrektur, zuerst hier
               │
               └── Tag v0.13.0
release/0.13   A ── F                     F = F′ per Cherry-Pick → Tag v0.13.1
```

1. Die Korrektur kommt wie jede Änderung per Pull Request nach `main` (F′), also auch in die nächste Nightly.
2. Aus dem Tag der stabilen Version entsteht `release/0.13`. Ein Cherry-Pick übernimmt genau den Commit der Korrektur auf diesen Zweig, sonst nichts von `main`; weil eine Korrektur klein ist, gibt es dabei selten Konflikte. Dieser Pull Request ist „Ask“.
3. Auf den Stand des Zweigs kommt der Tag `v0.13.1`, und daraus entsteht das Release wie bei jeder stabilen Version, ohne Wartezeit.

Stabile Nutzer bekommen 0.13.1; Nightly-Nutzer (0.14.0-nightly…) haben die Korrektur schon und bekommen es nicht angeboten. Ein Release-Zweig wird nie nach `main` gemergt und bleibt stehen; der nächste Hotfix derselben Version setzt dort fort.

### In der App

Die Einstellung „Update-Kanal“ steht bei der Update-Prüfung, voreingestellt „Stabil“; sie gilt für die ganze App, nicht je Instanzprofil, und nur für moocp, nicht für Plugins (deren Update-Quellen liefern weiter nur stabile Releases, E35). Wer auf Nightly wechselt, sieht einmal einen Hinweis: Nightlies können deutlich mehr Fehler enthalten, weil sie deutlich weniger geprüft sind; Datenschutz und Freigaben gelten unverändert; so geht es zurück. Im Kanal Nightly zählt die höchste Version aus stabilen Releases und Nightlies, im Kanal Stabil nur stabile Releases. Entwürfe zählen nie. Eine Vorabversion, deren Tag keiner der beiden Formen entspricht und die sich nicht als Nightly ausgibt (kein „nightly“ im Tag), etwa eine Sonderversion für eine Veranstaltung, übergeht die Suche mit einer Zeile im Protokoll; ihre Version wird nicht geraten. Unlesbare Tags voller Releases und missglückte Nightly-Tags meldet sie als Fehler, damit ein Fehler beim Veröffentlichen auffällt. Eine Liste nur aus solchen Sonderversionen gilt wie eine leere (E19). Die Adressen prüft dieselbe Positivliste wie bisher (E19).

Die Rückkehr zur stabilen Version geht jederzeit, auch wenn sie eine kleinere Nummer hat: Wer arbeiten muss, darf nicht an einer kaputten Nightly hängen. Dafür liest jede Version Einstellungen und gespeicherte Daten, die sie nicht kennt, ohne Fehler und lässt sie stehen, statt sie beim Speichern zu verwerfen. Eine neue Funktion bringt ohnehin neue Einträge und ändert keine alten; ändert eine Nightly doch ein Format so, dass die letzte stabile Version es nicht lesen kann, sagt die App vor der Rückkehr, was danach nicht mehr geht und wie es sich beheben lässt. Das ist die Ausnahme und ein Pflichtpunkt im Review.

Gesucht wird beim Start der App, höchstens einmal am Tag, und von Hand mit „Jetzt nach Updates suchen“ in den Einstellungen; ohne das Ja zum Nachsehen geht keine Anfrage hinaus (E19). Beide Kanäle fragen mit bedingten Anfragen (ETag), damit viele Rechner hinter einer IP-Adresse eines Schulnetzes nicht an die Grenze der GitHub-API stoßen. Eine neue Version zeigt die App in einem Dialog mit ihren Neuerungen, „Herunterladen und installieren“ und „Jetzt nicht“. Installiert wird nur nach diesem Klick, nie ungefragt; ob das Update angekommen ist, steht nach dem Neustart einmal im Protokoll.

Wo sich die App selbst ersetzen kann (Windows und Linux, beim .deb mit der Passwortabfrage des Systems), lädt und installiert „Herunterladen und installieren“ die Version; sonst heißt der Knopf „Update herunterladen“ und öffnet das Paket im Browser (E19). Auf dem Mac bleibt es dabei, bis die App signiert und beglaubigt ist.

Probleme mit einer Nightly melden Tester über die Issue-Vorlage „Problem in einer Nightly“ mit der genauen Version; sie trägt das Label `nightly`.

## Verworfen

- **Eine Nightly nach Zeitplan, jede Nacht bei neuen Commits:** Dann ginge jeder Stand von `main` zu den Testern, ohne dass jemand es entschieden hat, auch ein halb fertiger. Ein Zeitplan wäre eine eigene, spätere Entscheidung; der Name bleibt dafür offen.
- **Ein eigener Zweig `nightly` neben `main`:** Er läuft auseinander, Korrekturen müssten in beide Richtungen, und der Pull Request von `nightly` nach `main` wäre bei jeder Version ein Riesen-Review über alles, was Tester ohnehin schon hatten.
- **Pflicht-Review vor jedem Merge, wie bisher:** Zwei Maintainer halten sich gegenseitig auf, und wer warten muss, sammelt mehrere Issues in einem großen Pull Request – das Gegenteil dessen, was ein Review leisten kann.
- **Ask in GitHub erzwingen (Review der Code-Owner verpflichtend):** Beide Maintainer dürfen selbst mergen; ausstehende dringende Nachprüfungen werden stattdessen im Projektbericht sichtbar.
- **Was der andere ansehen soll, an einer Liste von Dateien festzumachen:** Sie trifft auch harmlose Änderungen in diesen Dateien und übersieht, was den Schutz an anderer Stelle lockert. Sie erkennt Fälle automatisch, aber nur grob; nach dem Inhalt muss jemand urteilen, im Zweifel ist es Ask.
- **Zustimmung des anderen vor dem Merge solcher Änderungen:** hält die Entwicklung auf. Als Ask bleiben sie mit dringender Nachprüfung sichtbar.
- **Post-Reviews als Release-Sperre:** Sie halten Veröffentlichungen auf und machen aus der Nachprüfung eine Fristaufgabe. Ihr Nutzen als Hinweis und gezielte Prüfung bleibt ohne diese Sperre erhalten.
- **Gar kein Review mehr, nur Tester:** Tester finden Fehler im Verhalten, nicht nachlassende Qualität im Code; ohne zweiten Blick zerfiele der Code nach und nach.
- **Ein Review des ganzen Unterschieds vor jeder stabilen Version:** bei einigen hunderttausend Zeichen nicht in vertretbarer Zeit zu leisten; kleine Pull Requests lassen sich unabhängig vom Release nachprüfen.
- **Ein eigener Hotfix-Kanal:** Eine Korrektur für Nightly-Nutzer ist eine Nightly von Hand, eine für stabile Nutzer eine Fehlerversion aus dem Release-Zweig; ein dritter Kanal brächte nichts.
- **Die stabile Version immer aus der letzten Nightly:** Dann dürfte bis zur Veröffentlichung nichts Neues nach `main`.
- **Rückkehr nur, bis die stabile Version die Nightly überholt:** Wer in einer kaputten Nightly arbeiten muss, wäre bis dahin aufgeschmissen.
- **Automatisch installieren ohne Klick:** Wer eine Version ungefragt ausgetauscht bekommt, fühlt sich bevormundet, und eine laufende KI-Sitzung verlöre die App mitten im Auftrag.
- **Nightlies auch für Plugins:** Ein Plugin ist ein eigenes Projekt mit eigenen Releases; ob es einen Testkanal anbietet, wäre eine Erweiterung der Schnittstelle (E35).
