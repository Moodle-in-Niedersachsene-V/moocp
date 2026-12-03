# E40 Moodle in einem Unterordner

Status: gilt. Ergänzt [E7](0007-anmeldedaten.md); bezieht sich auf [E3](0003-sperrliste-und-positivliste.md), [E18](0018-bildschirmfotos.md), [E22](0022-interaktive-elemente.md), [E31](0031-mcp-server-je-instanz.md), [E36](0036-zugang-von-plugins-zu-moodle.md) und [E37](0037-unklarer-schreibausgang.md). Die Regeln dazu stehen im Index der [CLAUDE.md](../../CLAUDE.md).

## Entscheidung

**Begriffe.** Die **wwwroot** einer Moodle-Instanz ist die Adresse, unter der Moodle selbst sich kennt: Schema, Host, Port und Basispfad, so wie Moodle sie in `M.cfg.wwwroot` nennt. Der **Basispfad** ist leer, wenn Moodle auf der Wurzel des Rechners liegt, sonst `/<Ordner>` (auch mehrere Ordner) ohne Schrägstrich am Ende, etwa `/schule` in `https://moodle.schule.example/schule`. Ein Ordnername besteht nur aus Buchstaben A–Z und a–z, Ziffern und `.`, `_`, `~`, `-` und beginnt nicht mit einem Punkt; jeder andere Basispfad ist keine gültige Moodle-Adresse. Ein **Moodle-Pfad** ist Pfad samt Query relativ zur wwwroot, mit `/` am Anfang, so wie Moodle seine Skripte nennt (`/login/index.php`, `/course/view.php?id=12`). Bei leerem Basispfad ist die wwwroot genau die Adresse, die die App ohne Basispfad benutzt, bis in die Zeichenkette, aus der dauerhafte Prüfsummen gebildet werden (E37).

**Eine Abbildung, zwei Richtungen.** Innerhalb der App sind alle Pfade zu Moodle Moodle-Pfade. Ein Modul, `Instanzadresse` (`lib/moodle/instanzadresse.dart`), ist die einzige Stelle, die zwischen Moodle-Pfad und Adresse übersetzt:

- *Hinaus:* Aus einem Moodle-Pfad wird die absolute Adresse, indem der Basispfad davortritt (`/login/index.php` → `https://moodle.schule.example/schule/login/index.php`).
- *Herein:* Jede eingehende Adresse – Umleitung, Link, Formularziel, Stylesheet, Anfrage des Browsers für Bildschirmfotos, Pfad eines Plugins – wird auf einen Moodle-Pfad abgebildet oder abgelehnt. Sie gehört nur zur Instanz, wenn Schema, Host und Port gleich sind und ihr Pfad gleich dem Basispfad ist oder mit dem Basispfad und einem `/` beginnt. Sonst ist sie fremd: `/schule2` und `/schulen` liegen nicht unter `/schule`, die Wurzel desselben Rechners auch nicht.

Die Abbildung scheitert geschlossen: Was sie nicht sicher zuordnen kann, ist fremd, und Fremdes wird nicht angefragt, nicht als eigener Link gezählt und nicht abgeschickt. Ein Aufrufer, der kein Ergebnis bekommt, behandelt das als gesperrt, nie als Anlass, die Adresse anders zu lesen. In `lib/` setzt niemand sonst Adressen zusammen: kein `basis.resolve('/…')`, kein Anhängen eines Pfads an Herkunft oder wwwroot von Hand; ein Test sucht in `lib/` danach.

**Abgelehnt** wird eine eingehende Adresse,

- deren Schema oder Port von der wwwroot abweicht, auch auf demselben Host;
- die eine Benutzerkennung trägt (`https://lehrkraft@moodle.schule.example/…`);
- deren Pfad in irgendeiner Stufe der Prozentdekodierung nicht in Normalform ist: ein leeres Segment (`//`), ein Punktsegment (`.`, `..`, auch vor einem `;` wie `..;`, weil manche Server den Rest als Parameter des Segments lesen), ein Segment mit `/` oder `\`. Das gilt roh und kodiert, auch mehrfach kodiert (`%2F`, `%5C`, `%2e%2e`, `%2e%2e%3b`, `%252F`, `%252e%252e`); endet die Dekodierung nicht nach wenigen Stufen, ebenso. Eine solche Adresse wird abgelehnt, nie normalisiert und dann verwendet, denn ein Server kann sie anders lesen als die App (`/schule/%252e%252e/admin`). Die Prüfung ist dieselbe wie für die Pfade der Plugins (E36).

Die eingegebene Adresse eines Profils und der Wert aus `M.cfg.wwwroot` werden nach denselben Regeln gelesen: Punktsegmente, leere Segmente und kodierte Trenner darin werden abgelehnt, nicht aufgelöst; ebenso eine Benutzerkennung, ein anderes Schema als https und ein ungültiger Ordnername. Query und Fragment der Eingabe zählen nicht, ein Schrägstrich am Ende auch nicht.

**Listen.** Sperrliste, Positivliste, die Liste für den Browser der Bildschirmfotos (`lib/moodle/browserliste.dart`) und die Zusatzadressen der Plugins bleiben unverändert und sehen nur Moodle-Pfade. Ihre Regeln, auch die am Anfang verankerten wie `^/pluginfile\.php/\d+/user/`, behalten so unter jedem Basispfad genau ihre Bedeutung. Die Reihenfolge ist: erst die Abbildung auf den Moodle-Pfad, dann Sperrliste, dann Positivliste, für jede Anfrage und jedes Umleitungsziel. Der Basispfad steht in keiner Regel. Ein Plugin nennt Moodle-Pfade und erfährt den Basispfad nicht; die App setzt ihn davor. Das Protokoll nennt den Moodle-Pfad (A4). Die Content-Security-Policy der interaktiven Elemente (E22) erlaubt die Herkunft der Instanz, ihr Stylesheet kommt aus der wwwroot.

**wwwroot bestätigen, bevor ein Passwort hinausgeht.** Die Lehrkraft gibt die Adresse so ein, wie sie sie kennt, mit oder ohne Ordner, oft mit `/login` oder einer Seite dahinter. Beim Anmelden liest die App ohne Zugangsdaten die Anmeldeseite unter der eingegebenen Adresse, dann unter jedem übergeordneten Ordner bis zur Wurzel des Rechners. Weiter geht es nur nach einem 404; jede andere Antwort hält an, damit eine gestörte Instanz in einem Ordner nie zu einer anderen auf demselben Rechner führt. Die Anmeldeseite nennt die wwwroot in `M.cfg.wwwroot`. Sie gilt nur, wenn Schema, Host und Port zur Eingabe passen und der eingegebene Pfad gleich ihrem Basispfad ist oder mit ihm und einem `/` beginnt. Antwortete die Seite unter einem tieferen Ordner als der gemeldeten wwwroot, liest die App sie unter der wwwroot noch einmal, und sie muss dieselbe nennen. Fehlt `M.cfg`, ist der Wert nicht lesbar oder passt er nicht, bricht die Anmeldung ab, bevor das Passwort gesendet ist; das zählt nicht als Fehlversuch (E7). Erst die bestätigte wwwroot ist die Instanz der Sitzung.

**Zugangsdaten (ergänzt E7).** Gespeicherte Anmeldedaten hängen an der wwwroot, also auch am Basispfad. Profile ohne Basispfad binden wie bisher unter dem Schlüssel `anmeldung.herkunft`; nichts wird migriert. Profile mit Basispfad binden unter einem eigenen Schlüssel `anmeldung.wwwroot` und schreiben `anmeldung.herkunft` nicht, damit eine Version ohne Basispfad dort keine Bindung findet und kein Passwort an die Wurzel des Rechners schickt. Zwei Profile auf demselben Rechner mit verschiedenem Basispfad teilen nichts. Gelesen wird ein gespeichertes Passwort nur, wenn die Adresse des Profils zur gebundenen wwwroot gehört (gleiche Herkunft, Pfad am oder unter dem Basispfad); gesendet nur, wenn Moodle beim Anmelden genau die gebundene wwwroot bestätigt. Eine Bindung unter `anmeldung.herkunft` gilt dabei als Bindung an die Wurzel des Rechners. Gesetzt oder ersetzt wird eine Bindung nur nach erfolgreicher Anmeldung mit Haken, nie nach einer fehlgeschlagenen.

**Testbetrieb (A10, E31).** Die Bindung eines Testprofils vergleicht Herkunft und Basispfad. Ein Testprofil für `/schule` bindet weder `/schule2` noch die Wurzel desselben Rechners.

## Folgen für Installationen auf der Wurzel

Ohne Basispfad bleibt jede Adresse, jede Regel der Listen und jeder Schlüssel wie bisher. Strenger wird die Grenze der Instanz, weil dieselbe Abbildung auch dort gilt. Künftig abgelehnt werden:

- Adressen auf demselben Host mit anderem Port oder anderem Schema – beim Anfragen, im Browser für Bildschirmfotos, beim Setzen von Links und in der Auswertung von Inhalten (dort gelten sie als fremd);
- Adressen mit Benutzerkennung, auch als eingegebene Adresse eines Profils;
- Pfade, die roh oder in irgendeiner Stufe der Prozentdekodierung `//`, Punktsegmente (`.`, `..`), einen Backslash oder einen Schrägstrich innerhalb eines Segments enthalten;
- Formulare, deren Ziel nicht zur Instanz gehört: Sie werden nicht abgeschickt;
- eine eingegebene Adresse mit Punktsegmenten, statt sie aufzulösen.

## Verworfen

- **Den Pfad der Eingabe ungeprüft als Basispfad übernehmen.** Profile, deren Adresse `/login` oder eine Seite dahinter trägt, funktionieren nur, weil der Pfad nicht als Basispfad gilt; sie würden brechen.
- **Feste Endungen abschneiden** (`/login/index.php`, `/login`, `/my/`). Das ist Raten: Es trifft nicht jede Seite, und ein Ordner, der zufällig so heißt, würde falsch gekürzt. Moodle sagt selbst, wo es liegt.
- **Bei jedem Fehler unter dem Ordner zur Wurzel weitergehen.** Eine vorübergehend gestörte Instanz unter `/schule` führte zu einer anderen auf der Wurzel desselben Rechners, und ein gespeichertes Passwort ginge dorthin.
- **Der Host als Grenze der Instanz.** Eine zweite Instanz auf demselben Rechner, unter anderem Ordner oder anderem Port, bekäme Sitzungscookie und Passwort.
- **Verdächtige Pfade normalisieren statt ablehnen.** Was die App auflöst, kann der Server anders auflösen; die Prüfung sähe dann einen anderen Pfad als Moodle.
- **Den Basispfad in die Regeln der Listen schreiben.** Jede Regel gäbe es doppelt, ihre Bedeutung hinge an der Installation, und eine vergessene verankerte Regel ließe unter dem Ordner durch, was sie an der Wurzel sperrt.
- **Die bestehende Bindung unter `anmeldung.herkunft` um den Pfad erweitern.** Eine Version ohne Basispfad verwürfe den Pfad, läse die Bindung als Herkunft und meldete an der Wurzel des Rechners an; bei einer zweiten Instanz dort ginge das Passwort an sie.
- **Bestehende Bindungen migrieren.** Ohne Basispfad ändert sich nichts an der Bindung; eine Migration brächte nur ein Format, das eine ältere Version nicht liest (E39).
