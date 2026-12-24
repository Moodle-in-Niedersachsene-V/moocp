// Positivliste, Bereich Gruppen und Gruppierungen (E3, E33).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// Das versteckte Feld `id` eines Moodle-Formulars: leer oder 0 heißt, das
/// Objekt wird neu angelegt; jede andere Nummer ändert ein bestehendes.
bool _neuesObjekt(String? id) => id != null && (id.isEmpty || id == '0');

final List<Erlaubt> gruppierungRegeln = List.unmodifiable([
  // Gruppierungen (E33): lesen nur Namen; die Seiten index, members und
  // overview zeigen Mitglieder und bleiben gesperrt. Geschrieben wird nur
  // Neues (id 0) und das Zuordnen von Gruppen -- nie Entfernen, Umbenennen
  // oder Löschen.
  Erlaubt(
    'GET',
    r'^/group/groupings\.php$',
    'Gruppierungen eines Kurses (nur Namen)',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/group/grouping\.php$',
    'Gruppierung: Formular lesen',
    parameter: (q) => q.length == 1 && (istZahl(q['id']) || istZahl(q['courseid'])),
  ),
  Erlaubt(
    'GET',
    r'^/group/group\.php$',
    'Neue Gruppe: Formular lesen',
    parameter: (q) => q.length == 1 && istZahl(q['courseid']),
  ),
  Erlaubt(
    'GET',
    r'^/group/assign\.php$',
    'Gruppen einer Gruppierung (nur Namen)',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'POST',
    r'^/group/grouping\.php$',
    'Neue Gruppierung speichern',
    parameter: (q) => nurSchluessel(q, {'courseid', 'id'}),
    formular: (f) =>
        wertIn(f, '_qf__grouping_form') != null &&
        _neuesObjekt(wertIn(f, 'id')) &&
        istZahl(wertIn(f, 'courseid')),
  ),
  Erlaubt(
    'POST',
    r'^/group/group\.php$',
    'Neue Gruppe speichern',
    parameter: (q) => nurSchluessel(q, {'courseid', 'id'}),
    formular: (f) =>
        wertIn(f, '_qf__group_form') != null &&
        _neuesObjekt(wertIn(f, 'id')) &&
        istZahl(wertIn(f, 'courseid')),
  ),
  Erlaubt(
    'POST',
    r'^/group/assign\.php$',
    'Gruppen einer Gruppierung zuordnen (nur Hinzufügen)',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    formular: (f) =>
        istGesetzt(wertIn(f, 'sesskey')) &&
        wertIn(f, 'add') != null &&
        wertIn(f, 'remove') == null &&
        // Die Werte der Auswahl stammen aus der Seite und sind keine reinen Zahlen
        // (gemessen: vier Zeichen, gemischt); hier nur eine kurze Kennung.
        f.where((e) => e.key == 'addselect[]').every((e) => RegExp(r'^[\w.-]{1,40}$').hasMatch(e.value)) &&
        f.every((e) => e.key != 'removeselect[]'),
  ),
]);
