// Was moocp über Rückrufe und „eingestellt“ weiß (E46), je Kurzname. Eigener
// gemerkter Stand neben der Liste: Ein Eintrag, der in einer neueren Liste
// fehlt, behält seinen Vermerk, damit eine leere oder fehlerhafte Liste nichts
// aufhebt. Steht er ohne Vermerk darin, ist der Vermerk aufgehoben.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../protokoll.dart';
import 'liste.dart';

/// Der Name der Datei im Einstellungsordner.
const pluginVermerkeDatei = 'marketplace-vermerke.json';

class PluginVermerke extends ChangeNotifier {
  PluginVermerke._(this._datei, this._eintraege);

  /// Liest den gemerkten Stand; eine fehlende oder kaputte Datei ist keiner,
  /// die kaputte steht im [protokoll].
  factory PluginVermerke.laden(File datei, [Protokoll? protokoll]) {
    var eintraege = <MarketplaceEintrag>[];
    try {
      if (datei.existsSync()) eintraege = MarketplaceListe.ausText(datei.readAsStringSync()).eintraege;
    } catch (e) {
      // Der nächste Abruf der Liste schreibt sie neu.
      protokoll?.eintrag(Art.fehler, 'Marketplace: gemerkte Rückrufe nicht lesbar (${e.runtimeType})');
    }
    return PluginVermerke._(datei, {for (final e in eintraege) e.kurzname: e});
  }

  /// Die Vermerke neben der Datei [nachbar] im selben Ordner.
  factory PluginVermerke.neben(File nachbar, [Protokoll? protokoll]) =>
      PluginVermerke.laden(File(p.join(nachbar.parent.path, pluginVermerkeDatei)), protokoll);

  final File _datei;
  Map<String, MarketplaceEintrag> _eintraege;

  /// Die zuletzt gelesene Liste; der Marketplace setzt das.
  MarketplaceListe? Function()? liste;

  /// Das Repository, unter dem die Liste den Kurznamen führt, sonst das des
  /// gemerkten Vermerks; null, wenn keines bekannt ist.
  String? repository(String kurzname) =>
      liste?.call()?.eintrag(kurzname)?.repository ?? _eintraege[kurzname]?.repository;

  /// Der Grund, wenn diese Version des Plugins zurückgerufen ist.
  String? rueckruf(String kurzname, String version) => _eintraege[kurzname]?.rueckrufFuer(version)?.grund;

  /// Der Grund, wenn das Plugin nicht mehr angeboten wird.
  String? eingestellt(String kurzname) => _eintraege[kurzname]?.eingestellt;

  /// Übernimmt eine gelesene Liste. Wirft, wenn sich der Stand nicht speichern
  /// lässt; er gilt dann für diesen Lauf.
  Future<void> uebernehmen(MarketplaceListe liste) async {
    final neu = {..._eintraege};
    for (final e in liste.eintraege) {
      if (e.eingestellt == null && e.rueckrufe.isEmpty) {
        neu.remove(e.kurzname);
      } else {
        neu[e.kurzname] = e;
      }
    }
    final text = _text(neu.values);
    if (text == _text(_eintraege.values)) return;
    _eintraege = neu;
    // Erst schreiben, dann melden: Die Liste für die Brücke liest die Datei.
    try {
      await _datei.parent.create(recursive: true);
      final temp = File('${_datei.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(_datei.path);
    } finally {
      notifyListeners();
    }
  }

  static String _text(Iterable<MarketplaceEintrag> eintraege) => jsonEncode({
    'format': 1,
    'plugins': [
      for (final e in eintraege)
        {
          'shortName': e.kurzname,
          'repository': e.repository,
          if (e.eingestellt != null) 'discontinued': {'reason': e.eingestellt},
          if (e.rueckrufe.isNotEmpty)
            'recalls': [
              for (final r in e.rueckrufe) {if (r.versionen.isNotEmpty) 'versions': r.versionen, 'reason': r.grund},
            ],
        },
    ],
  });
}
