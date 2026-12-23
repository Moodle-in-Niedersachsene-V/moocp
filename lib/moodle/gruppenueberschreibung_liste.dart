// Die Liste der Gruppenüberschreibungen eines Tests
// (mod/quiz/overrides.php?mode=group, #567). Am Moodle-Quelltext geprüft: Die
// Seite nennt im Gruppenmodus nur Gruppennamen, keine Personen.
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// Eine Zeile der Liste: Moodles Nummer der Überschreibung und der Gruppe, der
/// Gruppenname und die überschriebenen Einstellungen, so wie Moodle sie zeigt.
typedef GruppenListenZeile = ({int id, int gruppe, String name, List<(String, String)> werte});

String _text(dom.Element e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim();

Uri? _ziel(dom.Element a) => Uri.tryParse(a.attributes['href'] ?? '');

/// Liest die Liste aus [html]. Nur Zeilen, deren erste Zelle auf eine Gruppe
/// verweist, zählen: Zeigte Moodle doch die Liste der Personen, bricht es ab,
/// ohne etwas daraus zu übernehmen. Wirft [FormatException] mit dem Grund.
List<GruppenListenZeile> gruppenListeAus(String html) {
  // Nur das div: Die Auswahl „Nutzer-/Gruppenüberschreibungen" darüber ist ein
  // Formular mit derselben id (url_select in overrides_actions).
  final bereich = html_parser.parse(html).querySelector('div#quizoverrides');
  if (bereich == null) throw const FormatException('Die Seite zeigt keine Liste der Überschreibungen.');
  if (bereich.querySelectorAll('a[href]').any((a) => _ziel(a)?.path.endsWith('/user/view.php') ?? false)) {
    throw const FormatException('Die Seite zeigt Personen statt Gruppen; nichts übernommen.');
  }
  final aus = <GruppenListenZeile>[];
  for (final zeile in bereich.querySelectorAll('tbody tr')) {
    final zellen = zeile.children.where((c) => c.localName == 'td' || c.localName == 'th').toList();
    final links = zeile.querySelectorAll('a[href]').map(_ziel).nonNulls.toList();
    final gruppenLink = zellen.isEmpty
        ? null
        : zellen.first
            .querySelectorAll('a[href]')
            .where((a) => _ziel(a)?.path.endsWith('/group/overview.php') ?? false)
            .firstOrNull;
    var ab = 0;
    if (gruppenLink != null) {
      final gruppe = int.tryParse(_ziel(gruppenLink)!.queryParameters['group'] ?? '');
      final id = links
          .where((u) => u.path.endsWith('/overrideedit.php') && !u.queryParameters.containsKey('action'))
          .map((u) => int.tryParse(u.queryParameters['id'] ?? ''))
          .nonNulls
          .firstOrNull;
      if (gruppe == null || id == null) {
        throw const FormatException(
            'Eine Gruppenüberschreibung ohne Gruppennummer oder Bearbeiten-Verweis '
            '(fehlt dem Konto das Recht, Überschreibungen zu bearbeiten?).');
      }
      aus.add((id: id, gruppe: gruppe, name: _text(gruppenLink), werte: <(String, String)>[]));
      ab = 1;
    } else if (aus.isEmpty) {
      continue;
    }
    if (zellen.length >= ab + 2) aus.last.werte.add((_text(zellen[ab]), _text(zellen[ab + 1])));
  }
  return aus;
}
