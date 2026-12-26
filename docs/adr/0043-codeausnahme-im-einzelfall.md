# E43 Codeausnahme im Einzelfall

Status: gilt. Ergänzt [E22](0022-interaktive-elemente.md), dessen Regeln der Standard bleiben, und [E20](0020-freigabestufen.md) (fragt auf jeder Stufe). Die Gestaltung folgt der Datenschutzwarnung aus [E36](0036-zugang-von-plugins-zu-moodle.md). Ausnahme für feste Skript-Vorlagen zugelassener Plugins: [E51](0051-skript-vorlagen-von-plugins.md). Zur Erprobung eingebaut, die Entscheidung steht noch aus: Die Codewarnung nennt den Abgabebaustein von moocp beim Namen, und `abgabebaustein_setzen` sowie `abgabebausteine_im_kurs_tauschen` fordern sie mit einer Begründung an, die moocp aus dem Titel des Elements und dem Namen der Aufgabe baut ([E52](0052-abgabebaustein.md)).

## Entscheidung

**Der Standard bleibt hart.** Alle Regeln aus E22 gelten unverändert: ein Element nur im Rahmen mit genau `sandbox="allow-scripts"`, ohne `allow` und `allowfullscreen`, kein Code direkt im Text, die Regeln für den Inhalt eines Elements, keine Datei mit Code, die kein Element ist, und keine Sicherung mit Code am Rahmen vorbei. Ohne ausdrückliche Anforderung bricht jeder Schreibvorgang mit einer Fehlermeldung ab. Ein Fehler der KI löst so keine Rückfrage aus, die die Lehrkraft aus Gewohnheit bestätigt.

**Eine Ausnahme gibt es nur auf Anforderung mit Begründung, für genau einen Vorgang.** Die Werkzeuge, die Inhalte in Moodle schreiben, nehmen einen Parameter `code_ausnahme` an, eine Begründung als Text (nicht leer, höchstens 500 Zeichen; wie lang sie sein muss, entscheidet der Aufrufer): `aendern`, `aendern_mehrere`, `aktivitaet_anlegen`, `abschnitt_anlegen`, `buchkapitel_anlegen`, `wikiseite_schreiben`, `fragen_importieren`, `frage_ersetzen`, `fragen_version_importieren`, `wiederherstellen_datei` und `uebertragen`. Ein Plugin, das ein eingebautes Werkzeug über `/v1/werkzeug` aufruft, gibt ihn in den Argumenten mit; schreibt es über eine Zusatzadresse, gibt es ihn mit dem Feld `code_ausnahme` bei `/v1/moodle/zusatz/freigabe` an. Eine ungültige Begründung lehnt die App auf beiden Wegen vorab ab, auch wenn sie ohne Befund nichts bewirkte. Es ist ein Weg für alle, ohne Sonderweg für Plugins und ohne Vorlagen, die die App kennen müsste. Bekannte Grenze: Werkzeuge, die den Parameter nicht anbieten (etwa `stack_xml`, `coderunner_xml`, `anhaenge_reparieren`), brechen bei jedem Befund hart ab, und ihre Meldung nennt `code_ausnahme` nicht; eine Datei mit Code, die eine Wiederherstellung mit Codeausnahme gebracht hat, trägt `anhaenge_reparieren` deshalb nicht nach, das macht die Lehrkraft in Moodle.

**Die Fakten ermittelt die App selbst.** Mit der Anforderung bricht die App nicht ab, sondern sammelt alle Befunde des Vorgangs, bevor etwas an Moodle geht, und fragt die Lehrkraft in der **Codewarnung**. Abgedeckt sind:

- erweiterte Rechte eines Rahmens;
- Code direkt im Text (`<script>`, `on…`, `javascript:`, `srcdoc`);
- ein Element, das eine Regel für seinen Inhalt nicht einhält;
- eine HTML-, SVG- oder XML-Datei mit Code, die kein Element ist;
- eine neue oder geänderte Elementdatei hinter einem Rahmen, der schon ohne volle Abschottung in Moodle steht, und in einer Frage hinter jedem Rahmen: eine frühere Zustimmung galt der früheren Datei;
- Elemente und Code in Fragen;
- das Paket eines Lernpakets (SCORM), beim Anlegen, beim Austauschen und in einer fremden Sicherung ([E22](0022-interaktive-elemente.md)): Sein Code läuft im Player auf Moodles Herkunft, und die App prüft es nicht;
- beim Wiederherstellen und Übertragen jeder Befund der Prüfung einer Sicherung außer einer Datei, die die App nicht lesen und deshalb nicht auf Code prüfen konnte: Was sie nicht kennt, kann die Lehrkraft in der Codewarnung nicht beurteilen, also bleibt es ein harter Abbruch.

Beim Schreiben über eine Zusatzadresse prüft die App die Formularwerte auf Code im Text und offene Rahmen. Andere Inhalte fremder Formulare kennt sie nicht.

**Die Abschottung bleibt, wo es geht.** Auch ein Element mit erweitertem Rahmen oder abweichendem Inhalt bekommt den Kopf der App (Content-Security-Policy und Wächter), in Fragen ebenso wie in Kursinhalten. Ein Element im Wiki bleibt ausgeschlossen, weil Moodle jeden Rahmen beim Anzeigen einer Wikiseite entfernt; die App weist jeden `<iframe>` in einer Wikiseite ab, auch mit der Ausnahme. Code im Text eines Wikis geht mit der Ausnahme. Die Regel, dass in einem STACK-Block nichts von außen lädt, ist keine Regel aus E22 und bleibt beim Schreiben hart; in einer Sicherung ist ein solcher Block ein Befund für die Codewarnung, sonst ließe sich ein Kurs mit einer vorhandenen Frage dieser Art gar nicht übertragen.

**Die Codewarnung fragt auf jeder Stufe.** Sie läuft durch `Freigaben.anfragen` mit `ab: keine` und erbt von dort alles:

- eine Anfrage nach der anderen;
- Entscheidung nur mit der Maus und erst nach der Wartezeit;
- die Frist;
- das Schließen beim Abbruch des Clients.

Der Testbetrieb erteilt sie nie: Sie entscheidet nicht über eine Änderung, sondern darüber, ob Code mit der Sitzung anderer läuft. Gestaltet ist sie wie die Datenschutzwarnung (roter Rahmen, Warnzeichen). Sie zeigt den Aufrufer, das Werkzeug und jeden Befund mit Ort, Fundstelle und Risiko in Klartext. Beim Schreiben sind das etwa 80 Zeichen, bei einer Sicherung nur Pfad, Art und Anzahl, nie Text aus der Datei. Bei einem Rahmen nennt sie jedes zusätzliche Recht einzeln, etwa „darf Dateien auf den Rechner der Betrachter herunterladen“ oder „hebt zusammen mit allow-scripts die Abschottung ganz auf“. Dazu kommen die Begründung, als ungeprüft gekennzeichnet, und der Hinweis, wer so etwas öfter brauche, möge dazu ein Issue anlegen. „Abbrechen“ ist der ruhige Hauptknopf, „Trotzdem ausführen“ ist rot und abgesetzt. Ohne Entscheidung, nach der Frist und beim Abbruch des Clients wird nichts geschrieben.

**Nichts wird gemerkt.** Eine Zustimmung gilt für den einen Werkzeugaufruf und die Befunde, die die Lehrkraft gesehen hat. Ein Aufruf fragt einmal für alle Befunde seines Schreibwegs, bei `aendern_mehrere` einmal für alle Ordner. Dieselbe Befundliste fragt innerhalb des Aufrufs nur einmal, und eine Ablehnung gilt ebenso für den ganzen Aufruf: Beim Übertragen trägt jedes Ziel dieselbe Sicherung; die Entscheidung ist an die Prüfsumme der geprüften Sicherung gebunden, und ein anderes Archiv mit denselben Befundzeilen fragt neu. Es gibt keine Ausnahmeliste und kein „immer erlauben“. Der nächste Aufruf fragt wieder, auch für denselben Code: Ein Text ist jedes Mal für sich zu beurteilen, und eine alte Zustimmung darf keinen später geänderten Code tragen. Was nach der Zustimmung geschrieben wird, prüft die App wie jeden Schreibvorgang (A3). Zuerst kommt die Codewarnung, danach die Freigabe nach der Stufe. Bei einem Plugin ohne Weg zur KI kommt dessen Freigabe vor dem Werkzeug, weil sie entscheidet, ob der Aufruf überhaupt läuft; sie nennt die angeforderte Codeausnahme, und die Codewarnung folgt danach mit allen Befunden, ablehnen kann die Lehrkraft dort weiterhin. Beim Übertragen entstehen die Befunde erst mit der Sicherung, die die App dafür in Moodle anlegt; die Codewarnung kommt deshalb nach dem Sichern und vor dem ersten Wiederherstellen.

**Protokoll und Antwort.** Das Protokoll hält fest, dass eine Codeausnahme angefragt, erteilt oder abgelehnt wurde oder verfallen ist, mit Werkzeug sowie Art und Anzahl der Befunde, ohne Fundstelle und ohne Begründung (E11); auch die Meldung nach einer Ablehnung nennt nur Art und Anzahl. Die Antwort an die KI sagt, dass die Lehrkraft zugestimmt hat und dass das nur für diesen Vorgang gilt.

## Verworfen

- **Ausnahmen vorab zentral kuratieren** oder Vorlagen eines Plugins mit Prüfsumme freigeben: Das bräuchte eine Liste, die gepflegt werden muss, und einen Sonderweg je Plugin. Eingebaute Werkzeuge und Plugins sollen denselben Regeln folgen.
- **Einzelne Rechte des Rahmens dauerhaft freigeben** (etwa `allow-downloads` für alle): Ein Recht, das jedes Element im Kurs ohne Rückfrage hat, ist kein Einzelfall mehr.
- **Die Codewarnung ohne Anforderung zeigen**, sobald eine Regel verletzt ist: Dann stünde vor jedem Fehler der KI eine rote Rückfrage, und die Warnung verlöre ihre Wirkung.
- **Eine gemerkte Zustimmung**, je Element oder je Kurs: Sie trüge auch geänderten Code und wäre eine Ausnahmeliste.
- **Die Ausnahme in der Freigabestufe**: Die Stufe entscheidet, wie oft die Lehrkraft Änderungen bestätigt, nicht, ob Code an der Abschottung vorbei läuft.
