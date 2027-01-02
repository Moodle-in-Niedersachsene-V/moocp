// Allowlist, glossary (E3): the import of the teacher's own entries
// (import.php) and, only for the caller bound to one glossary, its XML export
// ([glossaryExportAllowed]). View and edit pages show entries and names (A1)
// and stay closed.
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

/// The address of the XML export of the glossary with the module context
/// [context], as Moodle's own export page names it (mod/glossary/export.php):
/// item 0, all categories, fixed file name.
String glossaryExportAddress(int context) =>
    '/pluginfile.php/$context/mod_glossary/export/0/0/export.xml?forcedownload=1';

/// Whether [uri] is exactly the export of the glossary with the context
/// [context]. Compared as sent, so a further, repeated or reordered parameter
/// does not pass.
bool isGlossaryExport(Uri uri, int context) =>
    context > 0 && (uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path) == glossaryExportAddress(context);

/// The allowlist of the one caller that exports a glossary (E3, E29). General
/// tools and plugins are kept out by the blocklist: The general rule for files
/// (dateien.dart) would match this address.
bool glossaryExportAllowed(String method, Uri uri, {required int context}) =>
    method == 'GET' && isGlossaryExport(uri, context);
