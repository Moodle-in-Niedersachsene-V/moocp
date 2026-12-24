// Positivliste, Bereich Forum (E3): die zwei Schreibschritte eines neuen Themas.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> forumRegeln = List.unmodifiable([
  Erlaubt(
    'GET', r'^/mod/forum/post\.php$', 'Neues Forumsthema: leeres Formular',
    parameter: (q) => q.length == 1 && istZahl(q['forum']),
  ),
  Erlaubt(
    'POST', r'^/mod/forum/post\.php$', 'Neues Forumsthema absenden',
    parameter: (q) => q.isEmpty,
    formular: (f) => wertIn(f, '_qf__mod_forum_post_form') == '1' &&
        istZahl(wertIn(f, 'forum')) && wertIn(f, 'reply') == '0' &&
        wertIn(f, 'edit') == '0' && wertIn(f, 'parent') == '0' &&
        wertIn(f, 'discussion') == '0' && wertIn(f, 'mailnow') == '0' &&
        !f.any((e) => const {'delete', 'prune', 'posttomygroups'}.contains(e.key)),
  ),
]);
