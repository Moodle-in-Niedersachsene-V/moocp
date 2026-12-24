// Positivliste, Bereich Anmelden und Abmelden (E3, E41).
import 'erlaubt.dart';

final List<Erlaubt> anmeldungRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/login/index\.php$',
    'Anmeldeseite',
    parameter: (q) => nurSchluessel(q, {'testsession'}),
  ),
  Erlaubt(
    'POST',
    r'^/login/index\.php$',
    'Anmeldeformular',
    parameter: (q) => q.isEmpty,
  ),
  // Abmelden einer SSO-Sitzung (E41): Moodle beendet die Sitzung nur mit
  // dem sesskey. Das Ziel der Umleitung (bei SSO bisweilen der Anbieter)
  // folgt die App nie.
  Erlaubt(
    'GET',
    r'^/login/logout\.php$',
    'Abmelden',
    parameter: (q) => q.length == 1 && (q['sesskey'] ?? '').isNotEmpty,
  ),
]);
