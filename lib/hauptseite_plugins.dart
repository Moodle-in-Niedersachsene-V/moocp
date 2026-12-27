part of 'hauptseite.dart';

// Die Schritte des Starts, die Plugins betreffen: suchen, prüfen, zustimmen, starten.
extension _HauptseitePlugins on _HauptseiteState {
  /// Sucht die Plugins und prüft je Plugin Schnittstelle und Update
  /// (plugin/plugin_update.dart). Ist der Installer eines Plugins gelaufen,
  /// liest die App die Plugins neu und prüft die aktualisierten noch einmal;
  /// die Zustimmung danach fragt nach ihrem neuen Stand. Liefert true, wenn
  /// der Installer von moocp läuft. Ohne Plugin im Ordner -- und ohne Suche,
  /// wenn die App keine einsetzt -- geschieht nichts, auch kein Eintrag im
  /// Protokoll. Nichts davon startet ein Plugin.
  Future<bool> _pluginPruefSchritt() async {
    final laden = widget.pluginsLaden;
    if (laden == null) return false;
    Future<Plugins?> lesen() async {
      try {
        final geladen = await laden();
        // Ein- und Ausschalten und Zustimmen ändert die Werkzeuge, die die
        // Brücke anbietet (E35, E21).
        geladen.geaendert = _listeAblegen;
        // Ein bekannter Rückruf gilt ohne Verbindung und mit --kein-update.
        geladen.vermerke = _marketplace.vermerke;
        return geladen;
      } catch (e) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Plugins nicht gelesen (${e.runtimeType})',
        );
        return null;
      }
    }

    final plugins = _plugins = await lesen();
    if (plugins == null || plugins.eintraege.isEmpty || !mounted) return false;
    // Vor der Update-Suche und vor jedem Start: Rückrufe.
    if (widget.marketplaceTaeglich) await marketplaceBeimStart(_marketplace, widget.einstellungen);
    if (!mounted) return false;
    // Pending updates come before the search: otherwise it would offer them
    // again, and an older one would later replace what it installed.
    final laufende = widget.laufendePlugins;
    if (laufende != null) {
      laufende.skillsSynchronisieren = _pluginSkillsSynchronisieren;
      await laufende.installationenLaden(plugins, Directory(pluginsOrdner));
      if (!mounted) return false;
    }
    final settled = {
      for (final e in plugins.eintraege)
        if (laufende?.pendingVersion(e.ordner) == null) e.ordner,
    };
    Future<PluginPruefErgebnis> pruefen(Plugins p, {Set<String>? nur}) =>
        pluginsPruefen(
          plugins: p,
          einstellungen: widget.einstellungen,
          protokoll: widget.protokoll,
          updatefaehig: widget.pluginUpdatefaehig,
          moocpUpdateMoeglich: widget.updatefaehig && _version.isNotEmpty,
          appVersion: _version,
          dialoge: PluginPruefDialogeUi(
            context,
            einstellungen: widget.einstellungen,
            protokoll: widget.protokoll,
            eigene: _version,
            deinstallieren: (e) => pluginDeinstallieren(
              context,
              plugins: p,
              e: e,
              ablage: widget.laufendePlugins?.ablage,
              protokoll: widget.protokoll,
            ),
          ),
          nur: nur,
          weiter: () => mounted,
        );
    final ergebnis = await pruefen(plugins, nur: settled);
    if (ergebnis.beenden) return true;
    if (ergebnis.aktualisiert.isEmpty || !mounted) return false;
    final neu = _plugins = await lesen();
    if (neu == null || !mounted) return false;
    // Den Tag der Suche haben die aktualisierten schon: Gesucht wird nicht
    // noch einmal, nur die Schnittstelle des neuen Stands geprüft.
    if ((await pruefen(neu, nur: ergebnis.aktualisiert.keys.toSet())).beenden) return true;
    if (!mounted) return false;
    final hinweise = await pluginUpdatesUebernehmen(neu, ergebnis.aktualisiert);
    if (mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      for (final h in hinweise) {
        messenger?.showSnackBar(SnackBar(content: Text(h.text)));
      }
    }
    return false;
  }

  /// Fragt die Lehrkraft nach den Plugins, über deren jetzigen Stand noch
  /// nicht entschieden ist (plugin_verwaltung.dart, pluginSchritt); gesucht
  /// hat sie schon _pluginPruefSchritt. Nichts davon startet ein Plugin.
  ///
  /// Mit `--plugin-entwicklung` kommt davor die Frage nach dem
  /// Entwicklungs-Plugin (plugin_verwaltung.dart, entwicklungSchritt); hängt
  /// die Lehrkraft es an, fragt der Schritt nicht nach einem installierten mit
  /// demselben Kurznamen.
  Future<void> _pluginSchritt() async {
    final vorbereiten = widget.entwicklungVorbereiten;
    if (vorbereiten != null && mounted) {
      _entwicklung = await entwicklungSchritt(
        context,
        vorbereiten: vorbereiten,
        protokoll: widget.protokoll,
      );
    }
    final plugins = _plugins;
    if (plugins != null && mounted) {
      await pluginSchritt(
        context,
        plugins: plugins,
        profile: _alleProfile,
        ohneKurzname: _entwicklung?.kurzname,
        laufende: widget.laufendePlugins,
        ablage: widget.laufendePlugins?.ablage,
        protokoll: widget.protokoll,
      );
    }
    final ablage = widget.laufendePlugins?.ablage;
    final vorhandene = vorhandeneKurznamenFuerAblage(plugins, entwicklungKurzname: _entwicklung?.kurzname);
    if (ablage != null && vorhandene != null && mounted) {
      await verwaisteAblagenSchritt(
        context,
        ablage: ablage,
        vorhandene: vorhandene,
        protokoll: widget.protokoll,
      );
    }
  }

  void _listeAblegen() {
    final profile = _alleProfile.toList();
    _listeKette = _listeKette.then(
      (_) => werkzeuglisteAblegen(widget.protokoll, profile, ort: widget.werkzeuglisteOrt),
    );
  }

  /// Startet die Plugins, denen die Lehrkraft zugestimmt hat
  /// (plugin/laufende_plugins.dart), einmal je App. Was nicht startet, steht
  /// mit dem Grund im Protokoll und im Dialog „Plugins“. Ein angenommenes
  /// Entwicklungs-Plugin hängt sie davor an.
  Future<void> _pluginsStarten() async {
    final plugins = _plugins;
    final laufende = widget.laufendePlugins;
    final entwicklung = _entwicklung;
    if (laufende == null || (plugins == null && entwicklung == null)) return;
    laufende.skillsSynchronisieren = _pluginSkillsSynchronisieren;
    if (plugins != null) await laufende.installationenLaden(plugins, Directory(pluginsOrdner));
    final eingebaut = await widget.dienst.eingebauteWerkzeugnamen();
    if (entwicklung != null) {
      await laufende.anhaengen(entwicklung, eingebaut: eingebaut);
    }
    if (plugins != null) await laufende.starten(plugins, eingebaut: eingebaut);
    // Die Werkzeuge der Plugins stehen jetzt in den Einstellungen.
    _listeAblegen();
  }
}
