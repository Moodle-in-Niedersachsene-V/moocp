// Profil-Zustandsmeldungen (`notifications/moocp/profil`) und Abgleich der
// Plugin-Sitzungen mit den Instanzprofilen (laufende_plugins.dart, E35, E42).

import 'dart:async';

import '../../mcp/werkzeugquelle.dart';
import '../../moodle/moodle_zugang.dart' show MoodleZugang;
import '../../profil.dart';
import '../app_adresse.dart';
import '../entwicklung.dart';
import '../plugins.dart';
import '../verbindung.dart';
import 'typen.dart';

/// Verwaltet die Zuordnung von Instanzprofilen zu laufenden Plugins und sendet
/// Zustandsmeldungen bei Anmeldung, Abmeldung, Ausschalten und Entfernen.
class PluginProfilMeldungen {
  PluginProfilMeldungen({
    this._profileQuelle,
    required this._pluginsQuelle,
    required this._angehaengtQuelle,
    required this._laufendePlugins,
    required this._offenAdresse,
    required this._werkzeugeMelden,
    required this._pluginBeenden,
  });

  Iterable<({Profil profil, AufrufKontext kontext})> Function()? _profileQuelle;
  final Plugins? Function() _pluginsQuelle;
  final AngehaengtesPlugin? Function() _angehaengtQuelle;
  final Iterable<LaufendesPlugin> Function() _laufendePlugins;
  final AppAdresse? Function() _offenAdresse;
  final void Function() _werkzeugeMelden;
  final Future<void> Function(PluginEintrag) _pluginBeenden;

  /// Merkt sich die Profile, in denen ein Plugin aktuell eingeschaltet ist, um
  /// beim Ausschalten gezielt `notifications/moocp/profil` (`ausgeschaltet`) zu
  /// senden.
  final _aktiveProfileJePlugin = <String, Set<String>>{};

  void profileSetzen(Iterable<({Profil profil, AufrufKontext kontext})> Function() quelle) {
    _profileQuelle = quelle;
  }

  void aktiveProfileMerken(PluginEintrag e) {
    final stand = _pluginsQuelle()?.stand(e);
    _aktiveProfileJePlugin[e.ordner] = stand == null ? <String>{} : Set<String>.from(stand.profile);
  }

  void aktiveProfileEntfernen(String ordner) {
    _aktiveProfileJePlugin.remove(ordner);
  }

  void leeren() {
    _aktiveProfileJePlugin.clear();
  }

  bool aktiv(PluginEintrag e, Profil profil) => _pluginsQuelle()?.stand(e).aktivIn(profil.kennung) ?? false;

  bool aktivNachKurzname(String kurzname, Profil profil) {
    if (_angehaengtQuelle()?.plugin.kurzname == kurzname) return true;
    final plugins = _pluginsQuelle();
    if (plugins == null) return false;
    final e = plugins.eintraege.where((x) => x.beschreibung?.kurzname == kurzname).firstOrNull;
    return e != null && aktiv(e, profil);
  }

  List<PluginProfil> pluginProfile() {
    final quelle = _profileQuelle;
    if (quelle == null) return const [];
    return [
      for (final (:profil, :kontext) in quelle())
        PluginProfil(
          profil: profil,
          kontext: kontext,
          aktiv: (kurzname) => aktivNachKurzname(kurzname, profil),
        ),
    ];
  }

  AufrufKontext? kontextFuerProfil(String profilKennung) {
    final quelle = _profileQuelle;
    if (quelle == null) return null;
    for (final (:profil, :kontext) in quelle()) {
      if (profil.kennung == profilKennung) return kontext;
    }
    return null;
  }

  /// Beendet jede laufende Plugin-Sitzung, deren Profil fehlt, nicht mehr
  /// angemeldet ist oder in dem das Plugin ausgeschaltet wurde, und meldet
  /// betroffenen laufenden Plugins `notifications/moocp/profil` (`ausgeschaltet`).
  void sitzungenAbgleichen() {
    _werkzeugeMelden();
    _offenAdresse()?.sitzungenAbgleichen();
    final quelle = _profileQuelle;
    final nachKennung = quelle == null
        ? const <String, Profil>{}
        : {for (final p in quelle()) p.profil.kennung: p.profil};
    final plugins = _pluginsQuelle();
    for (final l in _laufendePlugins().toList()) {
      final ordner = l.eintrag.ordner;
      final vorher = _aktiveProfileJePlugin[ordner] ?? const <String>{};
      final jetztAktiv = plugins?.stand(l.eintrag).profile ?? const <String>{};
      for (final kennung in vorher) {
        if (!jetztAktiv.contains(kennung)) {
          final profil = nachKennung[kennung];
          if (profil != null) {
            unawaited(l.verbindung.profilMelden(profil.mcpName, PluginProfilZustand.ausgeschaltet));
          }
        }
      }
      _aktiveProfileJePlugin[ordner] = Set<String>.from(jetztAktiv);
      // Ein Rückruf, der während des Laufs bekannt wird, beendet das Plugin.
      if (plugins?.rueckrufGrund(l.eintrag) != null) unawaited(_pluginBeenden(l.eintrag));
    }
  }

  /// Meldet jedem in [profil] eingeschalteten laufenden Plugin, dass sich
  /// [profil] angemeldet hat (`notifications/moocp/profil`, `angemeldet`, E42).
  Future<void> profilAngemeldet(Profil profil) =>
      _profilMeldenAn(profil.mcpName, PluginProfilZustand.angemeldet, [
        for (final l in _laufendePlugins())
          if (aktiv(l.eintrag, profil)) l,
      ]);

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen von [profil] und
  /// meldet jedem in [profil] eingeschalteten laufenden Plugin
  /// `notifications/moocp/profil` (`abgemeldet`).
  Future<void> profilAbgemeldet(Profil profil) async {
    _offenAdresse()?.sitzungenFuerProfilBeenden(profil.kennung);
    await _profilMeldenAn(profil.mcpName, PluginProfilZustand.abgemeldet, [
      for (final l in _laufendePlugins())
        if (aktiv(l.eintrag, profil)) l,
    ]);
  }

  /// Bindet die An- und Abmelde-Hörer von [moodle] an [profilAngemeldet] und
  /// [profilAbgemeldet] und merkt sich den zuletzt gemeldeten Zustand.
  void Function() profilAnmeldungBinden(Profil Function() profil, MoodleZugang moodle) {
    var gemeldetAngemeldet = moodle.anmeldungBesteht;
    void an() {
      gemeldetAngemeldet = true;
      unawaited(profilAngemeldet(profil()));
    }

    void ab() {
      if (!gemeldetAngemeldet) return;
      gemeldetAngemeldet = false;
      unawaited(profilAbgemeldet(profil()));
    }

    moodle.anmeldeHoererHinzufuegen(an);
    moodle.abmeldeHoererHinzufuegen(ab);
    return () {
      moodle.anmeldeHoererEntfernen(an);
      moodle.abmeldeHoererEntfernen(ab);
    };
  }

  /// Beendet alle laufenden Plugin-Sitzungen des entfernten Profils und meldet
  /// jedem laufenden Plugin, das vor dem Entfernen in diesem Profil eingeschaltet
  /// war, `notifications/moocp/profil` (`entfernt`).
  Future<void> profilEntfernt(String profilKennung, {String? mcpName}) async {
    final name = mcpName ?? _profilMcpName(profilKennung);
    final betroffen = [
      for (final l in _laufendePlugins())
        if (_aktiveProfileJePlugin[l.eintrag.ordner]?.contains(profilKennung) == true) l,
    ];
    _offenAdresse()?.sitzungenFuerProfilBeenden(profilKennung);
    for (final s in _aktiveProfileJePlugin.values) {
      s.remove(profilKennung);
    }
    if (name != null) await _profilMeldenAn(name, PluginProfilZustand.entfernt, betroffen);
  }

  String? _profilMcpName(String profilKennung) {
    final quelle = _profileQuelle;
    if (quelle == null) return null;
    for (final (:profil, kontext: _) in quelle()) {
      if (profil.kennung == profilKennung) return profil.mcpName;
    }
    return null;
  }

  Future<void> _profilMeldenAn(String mcpName, PluginProfilZustand zustand, List<LaufendesPlugin> ziele) async {
    await Future.wait([
      if (_angehaengtQuelle() case final a?) a.profilMelden(mcpName, zustand),
      for (final l in ziele) l.verbindung.profilMelden(mcpName, zustand),
    ]);
  }
}
