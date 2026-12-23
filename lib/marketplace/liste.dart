// Die Liste des Marketplace, `moocp-plugins.json` (E46), ohne Netz und ohne
// Oberfläche: lesen, an der Grenze prüfen, Zielgruppen und Suche.
//
// Ein unbrauchbarer Eintrag fällt allein weg; eine Datei, die sich nicht lesen
// lässt (kaputtes JSON, unbekanntes `format`), ist gar kein Stand. An
// installierten Plugins ändert beides nichts. Unbekannte Felder werden
// überlesen.

import 'dart:convert';

import '../update/updateliste.dart' show herkunftGueltig;

/// Die Zielgruppen, in der Reihenfolge der Auswahl.
const List<String> zielgruppen = ['Grundschule', 'Sek I', 'Gymnasium', 'Sek II', 'BBS'];

final RegExp _kurzname = RegExp(r'^[a-z][a-z0-9]{0,11}$');

/// Ein Rückruf; ohne [versionen] gilt er für das ganze Plugin.
class Rueckruf {
  const Rueckruf({required this.grund, this.versionen = const []});

  final String grund;
  final List<String> versionen;
}

/// Ein Eintrag der Liste.
class MarketplaceEintrag {
  const MarketplaceEintrag({
    required this.kurzname,
    required this.repository,
    this.zielgruppen = const {},
    this.eingestellt,
    this.rueckrufe = const [],
  });

  final String kurzname;

  /// `Besitzer/Name` bei GitHub.
  final String repository;

  /// Leer heißt: für alle.
  final Set<String> zielgruppen;

  /// Der Grund, wenn das Plugin nicht mehr angeboten wird.
  final String? eingestellt;
  final List<Rueckruf> rueckrufe;

  bool get ganzZurueckgerufen => rueckrufe.any((r) => r.versionen.isEmpty);

  Rueckruf? rueckrufFuer(String version) =>
      rueckrufe.where((r) => r.versionen.isEmpty || r.versionen.contains(version)).firstOrNull;
}

/// Der gelesene Stand der Liste.
class MarketplaceListe {
  const MarketplaceListe(this.eintraege);

  final List<MarketplaceEintrag> eintraege;

  MarketplaceEintrag? eintrag(String kurzname) => eintraege.where((e) => e.kurzname == kurzname).firstOrNull;

  /// Wirft [FormatException], wenn [text] keine Liste im Format 1 ist.
  static MarketplaceListe ausText(String text) {
    final json = jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text);
    if (json is! Map || json['format'] != 1 || json['plugins'] is! List) {
      throw const FormatException('Keine Plugin-Liste im Format 1.');
    }
    final eintraege = <MarketplaceEintrag>[];
    final kurznamen = <String>{};
    for (final roh in json['plugins'] as List) {
      final e = _eintrag(roh);
      if (e != null && kurznamen.add(e.kurzname)) eintraege.add(e);
    }
    return MarketplaceListe(eintraege);
  }

  static MarketplaceEintrag? _eintrag(Object? w) {
    if (w is! Map) return null;
    final kurzname = w['kurzname'];
    final repository = w['repository'];
    if (kurzname is! String || !_kurzname.hasMatch(kurzname)) return null;
    if (repository is! String || !herkunftGueltig(repository)) return null;
    final gruppen = w['zielgruppen'];
    final eingestellt = w['eingestellt'];
    final rueckrufe = w['rueckrufe'];
    return MarketplaceEintrag(
      kurzname: kurzname,
      repository: repository,
      zielgruppen: gruppen is List ? gruppen.whereType<String>().where(zielgruppen.contains).toSet() : const {},
      eingestellt: eingestellt is Map ? _grund(eingestellt) : null,
      rueckrufe: [
        if (rueckrufe is List)
          for (final r in rueckrufe.whereType<Map>())
            // Ein Rückruf mit unbrauchbaren Versionen gilt lieber nicht für
            // das ganze Plugin.
            if (r['versionen'] == null || r['versionen'] is List)
              if (r['versionen'] == null || (r['versionen'] as List).whereType<String>().isNotEmpty)
                Rueckruf(
                  grund: _grund(r),
                  versionen: (r['versionen'] as List?)?.whereType<String>().toList() ?? const [],
                ),
      ],
    );
  }

  /// Ohne Steuerzeichen und gekürzt: Der Text kommt von außen und steht in der
  /// Oberfläche.
  static String _grund(Map j) {
    final g = j['grund'];
    if (g is! String) return 'Ohne Angabe eines Grundes.';
    final t = g.replaceAll(RegExp(r'[\x00-\x1F\x7F-\x9F\u200B-\u200F\u2028-\u202E\u2066-\u2069]'), ' ').trim();
    return t.length > 500 ? '${t.substring(0, 500)} …' : t;
  }
}

/// Ob ein Plugin mit diesen Zielgruppen bei der Auswahl [gewaehlt] (null:
/// alle) angezeigt wird. Ohne Zielgruppe immer.
bool zielgruppePasst(Set<String> plugin, String? gewaehlt) =>
    gewaehlt == null || plugin.isEmpty || plugin.contains(gewaehlt);

/// Ob [suche] in einem der [texte] vorkommt, ohne Groß- und Kleinschreibung.
bool suchePasst(String suche, List<String?> texte) {
  final s = suche.trim().toLowerCase();
  return s.isEmpty || texte.any((t) => t?.toLowerCase().contains(s) ?? false);
}
