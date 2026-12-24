// Positivliste, Bereich Board und Kanban (E3). Ihre Dienste stehen in dienste.dart.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> boardKanbanRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/board/view\.php$',
    'Board: die Board-ID',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/kanban/view\.php$',
    'Kanban: die Board-ID',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
  ),
  Erlaubt(
    'POST',
    r'^/mod/board/column_(create|update)_ajax\.php$',
    'Board: Spalte anlegen oder umbenennen',
    parameter: (q) =>
        q.length == 1 && (istZahl(q['boardid']) || istZahl(q['id'])),
  ),
  Erlaubt(
    'POST',
    r'^/mod/board/note_(create|update)_ajax\.php$',
    'Board: eigene Notiz anlegen oder ändern',
    parameter: (q) =>
        (q.length == 1 && istZahl(q['id'])) ||
        (q.length == 3 &&
            istZahl(q['columnid']) &&
            q['ownerid'] == '0' &&
            istZahl(q['groupid'])),
  ),
]);
