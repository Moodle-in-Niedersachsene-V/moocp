// Allowlist, glossary (E3): only the import of the teacher's own entries
// (import.php). View, export and edit pages show entries and names (A1) and
// stay closed.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> glossarRegeln = List.unmodifiable([
  Erlaubt(
    'GET', r'^/mod/glossary/import\.php$', 'Begriffe einspielen: leeres Formular',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
  ),
  // Always into the existing glossary: "newglossary" would create a visible one.
  Erlaubt(
    'POST', r'^/mod/glossary/import\.php$', 'Begriffe in das Glossar einspielen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        wertIn(f, '_qf__mod_glossary_import_form') == '1' &&
        istNummer(wertIn(f, 'id')) &&
        istZahl(wertIn(f, 'file')) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        f.where((e) => e.key == 'dest').map((e) => e.value).join() == 'current' &&
        wertIn(f, 'cancel') == null,
  ),
]);
