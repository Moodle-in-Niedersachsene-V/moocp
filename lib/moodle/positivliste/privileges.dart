// Positivliste, area account rights (#328): the one page that tells whether the
// account may manage course categories at system level. The other check is a
// service (dienste.dart).
import 'erlaubt.dart';

final List<Erlaubt> privilegeRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/course/editcategory\.php$',
    'Kontorechte: Formular für einen neuen Kursbereich auf Systemebene, nur ob es erscheint',
    parameter: (q) => q.length == 1 && q['parent'] == '0',
  ),
]);
