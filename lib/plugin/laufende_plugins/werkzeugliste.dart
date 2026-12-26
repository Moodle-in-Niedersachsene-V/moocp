// Werkzeugliste, 64-Zeichen-Prüfung, Änderungsmeldungen und Skript-Angebote
// der laufenden Plugins (laufende_plugins.dart, E35, E51).

import 'package:flutter/foundation.dart' show Listenable;

import '../../mcp/werkzeugquelle.dart';
import '../../moodle/script_template.dart';
import '../../profil.dart';
import '../../protokoll.dart';
import '../entwicklung.dart';
import '../plugins.dart';
import '../verbindung.dart';
import 'typen.dart';

/// Stellt die Werkzeugliste je Profil, die Prüfung auf zu lange Werkzeugnamen,
/// die vergebenen Werkzeugnamen und die Skript-Angebote zusammen.
class PluginWerkzeugliste {
  PluginWerkzeugliste({
    required this._protokoll,
    required this._alleWerkzeuge,
    required this._istAktiv,
    required this._pluginsQuelle,
    required this._angehaengtQuelle,
    required this._istBeendet,
  });

  final Protokoll _protokoll;
  final Iterable<(PluginEintrag, List<WerkzeugBeschreibung>)> Function() _alleWerkzeuge;
  final bool Function(PluginEintrag, Profil) _istAktiv;
  final Plugins? Function() _pluginsQuelle;
  final AngehaengtesPlugin? Function() _angehaengtQuelle;
  final bool Function() _istBeendet;

  final _werkzeugAenderung = PluginAenderungsMelder();

  /// Was das Protokoll über zu lange Werkzeugnamen schon gesagt hat
  /// ([werkzeuge]).
  final _zuLangGemeldet = <String>{};

  /// Meldet jedes Mal, wenn sich die Werkzeuge ändern könnten, die [werkzeuge]
  /// nennt.
  Listenable get werkzeugAenderung => _werkzeugAenderung;

  void melden() {
    if (!_istBeendet()) _werkzeugAenderung.melden();
  }

  /// Die Werkzeugnamen der eingebauten Werkzeuge und aller anderen Plugins,
  /// auch der ausgefallenen: Deren Werkzeuge bleiben in der Liste. Für das
  /// Entwicklungs-Plugin selbst ist [ohne] leer; seine eigenen Werkzeuge
  /// zählen dann nicht, für jedes andere Plugin schon.
  Set<String> vergeben({required String ohne, required Set<String> eingebaut}) => {
    ...eingebaut,
    for (final (e, liste) in _alleWerkzeuge())
      if (e.ordner != ohne) ...liste.map((w) => w.name),
    if (ohne.isNotEmpty) ...?_angehaengtQuelle()?.werkzeuge.map((w) => w.name),
  };

  /// Die Werkzeuge der Plugins, die in [profil] eingeschaltet sind, ohne
  /// die, deren Name mit `mcp__<Profil>__` davor länger als 64 Zeichen wäre
  /// (verbindung.dart, werkzeugnameZuLang): Claude Code nähme sie nicht an.
  List<WerkzeugBeschreibung> werkzeuge(Profil profil) {
    final ergebnis = <WerkzeugBeschreibung>[];
    void dazu(String plugin, List<WerkzeugBeschreibung> liste) {
      final zuLang = [
        for (final w in liste)
          if (werkzeugnameZuLang(profil.mcpName, w.name)) w.name,
      ];
      ergebnis.addAll(zuLang.isEmpty ? liste : liste.where((w) => !zuLang.contains(w.name)));
      if (zuLang.isNotEmpty && _zuLangGemeldet.add('${profil.kennung}\n$plugin\n${zuLang.join('\n')}')) {
        _protokoll.eintrag(
          Art.info,
          'Plugin „$plugin“: ${_werkzeugeText(zuLang.length)} fehlen im Profil „${profil.name}“ (${profil.mcpName}); '
          'mit mcp__${profil.mcpName}__ davor wären ihre Namen länger als $mcpWerkzeugnameHoechstens Zeichen.',
        );
      }
    }

    for (final (e, liste) in _alleWerkzeuge()) {
      if (_istAktiv(e, profil)) dazu(e.anzeigename, liste);
    }
    // Ein Entwicklungs-Plugin ist in jedem Profil eingeschaltet.
    if (_angehaengtQuelle() case final a?) dazu(a.plugin.name, a.werkzeuge);
    return ergebnis;
  }

  /// Für den Dialog „Plugins“: je Profil aus [profile], in dem [e]
  /// eingeschaltet ist und Werkzeuge fehlen, weil ihr Name dort zu lang wäre
  /// ([werkzeuge]), ein Satz; leer, wenn nichts fehlt.
  List<String> zuLangeWerkzeuge(PluginEintrag e, List<Profil> profile) {
    final liste = [
      for (final (x, l) in _alleWerkzeuge())
        if (x.ordner == e.ordner) ...l,
    ];
    return [
      for (final profil in profile)
        if (_istAktiv(e, profil))
          if (liste.where((w) => werkzeugnameZuLang(profil.mcpName, w.name)).length case final n when n > 0)
            'Im Profil „${profil.name}“ fehlen ${_werkzeugeText(n)}: Mit dem technischen Namen des Profils '
                '(${profil.mcpName}) davor wären ihre Namen länger als $mcpWerkzeugnameHoechstens Zeichen, mehr '
                'nimmt Claude Code nicht an. In einem Profil mit kürzerem Namen sind sie da.',
    ];
  }

  /// The script templates of the plugins that are allowed and switched on in
  /// the profile [profilKennung], plus those of the attached development plugin
  /// (E51). Also without a running program.
  List<ScriptOffer> scriptOffers(String profilKennung) => [
    for (final s in _pluginsQuelle()?.staende ?? const <PluginStand>[])
      if (s.aktivIn(profilKennung))
        for (final t in s.eintrag.beschreibung!.scriptTemplates)
          (plugin: s.eintrag.beschreibung!.kurzname, pluginName: s.eintrag.anzeigename, template: t),
    if (_angehaengtQuelle() case final a?)
      for (final t in a.plugin.beschreibung.scriptTemplates)
        (plugin: a.plugin.kurzname, pluginName: a.plugin.name, template: t),
  ];

  /// Das Plugin, zu dem das Werkzeug [werkzeug] gehört; null, wenn keines.
  PluginEintrag? besitzer(String werkzeug) {
    for (final (e, liste) in _alleWerkzeuge()) {
      if (liste.any((w) => w.name == werkzeug)) return e;
    }
    return null;
  }

  static String _werkzeugeText(int n) => n == 1 ? '1 Werkzeug' : '$n Werkzeuge';
}
