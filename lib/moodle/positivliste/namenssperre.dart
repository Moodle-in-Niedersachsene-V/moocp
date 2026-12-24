// Positivliste, Bereich Datenschutzprüfung (E3, E36): nur für den einen Aufrufer,
// mit dem die App selbst die Namen der Teilnehmenden liest.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// So viele Teilnehmende zeigt die Teilnehmendenseite auf einmal: der Wert,
/// den Moodle selbst für „alle zeigen“ benutzt. Ein Kurs mit mehr
/// Teilnehmenden lässt sich für einen Lauf nicht vollständig lesen; dann
/// beginnt der Lauf nicht (plugin/lauf.dart).
const teilnehmendeHoechstens = 5000;

final List<Erlaubt> namenssperreRegeln = List.unmodifiable([
  // ---- Datenschutzprüfung (E36): die Namen der Teilnehmenden eines Kurses, nur
  // für die App selbst, wenn ein Plugin einen Lauf beginnt oder Gruppennamen
  // an die KI gehen (moodle/gruppen_ausgabe.dart)
  // (teilnehmende.dart). Genau diese vier Parameter: die Kursnummer, die
  // Seitengröße, mit der Moodle alle zeigt, und der Filter nach
  // Anfangsbuchstaben leer. Kein anderer Aufrufer bekommt diese Regel.
  Erlaubt(
    'GET',
    r'^/user/index\.php$',
    'Namen der Teilnehmenden eines Kurses für die Datenschutzprüfung',
    parameter: (q) =>
        q.length == 4 &&
        istZahl(q['id']) &&
        q['perpage'] == '$teilnehmendeHoechstens' &&
        q['tifirst'] == '' &&
        q['tilast'] == '',
    nurNamenssperre: true,
  ),
]);
