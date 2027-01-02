part of '../plugin_verwaltung.dart';

// Die Karten der Liste: Aktionen, Zustand, Hinweise und Einzelheiten.
extension _PluginsBereichAnsicht on _PluginsBereichState {
  String? _aktionsSperrgrund(PluginStand s, LaufendePlugins? laufende, Profil? profil) {
    if (s.zustand != PluginZustand.zugestimmt) {
      return 'Aktionen sind erst verfügbar, wenn dem Plugin zugestimmt wurde.';
    }
    if (laufende == null || !laufende.laeuft(s.eintrag)) {
      return laufende == null
          ? 'Das Plugin läuft gerade nicht.'
          : (pluginLaufHinweis(laufende, s.eintrag)?.text ?? 'Das Plugin läuft gerade nicht.');
    }
    if (profil == null) return 'Kein Instanzprofil gewählt.';
    if (!s.aktivIn(profil.kennung)) {
      return 'Das Plugin ist im Profil „${profil.name}“ ausgeschaltet.';
    }
    return null;
  }

  Future<void> _aktionKlicken(PluginEintrag e, PluginAktion aktion, Profil profil) async =>
      widget.laufende?.aktionStarten(e, aktion.kennung, profil: profil);

  Widget _aktionenLeiste(PluginStand s, ThemeData theme) {
    final e = s.eintrag;
    final aktionen = e.beschreibung?.aktionen ?? const <PluginAktion>[];
    if (aktionen.isEmpty) return const SizedBox.shrink();
    final profil = _gewaehltesProfil;
    final sperrgrund = _aktionsSperrgrund(s, widget.laufende, profil);
    final fenster = aktionen.where((a) => a.istFenster).firstOrNull;
    final weitere = [for (final a in aktionen) if (!a.istFenster) a];
    final meldung = widget.laufende?.aktionsMeldung(e);
    final klein = theme.textTheme.bodySmall;

    Widget knopf(PluginAktion a, {required bool haupt}) {
      final laeuftGerade = widget.laufende?.aktionLaeuft(e, a.kennung) ?? false;
      final k = Key('plugin-aktion-${e.ordner}-${a.kennung}');
      final klick = sperrgrund != null || laeuftGerade || profil == null
          ? null
          : () => _aktionKlicken(e, a, profil);
      final button = haupt
          ? FilledButton(key: k, onPressed: klick, child: Text(a.text))
          : OutlinedButton(key: k, onPressed: klick, child: Text(a.text));
      return Tooltip(message: sperrgrund ?? a.text, child: button);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (fenster != null) knopf(fenster, haupt: true),
              for (final a in weitere) knopf(a, haupt: false),
            ],
          ),
          if (sperrgrund != null && s.zustand == PluginZustand.zugestimmt && (widget.laufende?.laeuft(e) ?? false))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(sperrgrund, style: klein),
            ),
          if (meldung != null && meldung.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                meldung.text,
                style: meldung.ok ? klein : TextStyle(color: theme.colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _problemBerichtZeigen(PluginEintrag e, PluginZustandsmeldung meldung) async {
    await showDialog<void>(
      context: context,
      builder: (_) => PluginProblemBerichtDialog(
        eintrag: e,
        meldung: meldung,
        jetzt: (widget.jetzt ?? DateTime.now)(),
        imBrowserOeffnen: widget.imBrowserOeffnen,
        kopieren: widget.kopieren,
      ),
    );
  }

  Widget _zustandsAnzeige(PluginEintrag e, PluginZustandsmeldung meldung, ThemeData theme) {
    final aktuell = (widget.jetzt ?? DateTime.now)();
    final abgelaufen = meldung.abgelaufen(aktuell);
    final (symbol, farbe) = switch (meldung.art) {
      PluginZustandsart.inOrdnung => (
        Icons.check_circle_outline,
        abgelaufen ? theme.colorScheme.outline : Colors.green.shade700,
      ),
      PluginZustandsart.hinweis => (
        Icons.info_outline,
        abgelaufen ? theme.colorScheme.outline : Colors.orange.shade800,
      ),
      PluginZustandsart.problem => (Icons.error_outline, theme.colorScheme.error),
    };
    final zusatz = abgelaufen
        ? ' (abgelaufen)'
        : meldung.bis != null
        ? ' (gültig bis ${zustandZeitpunktText(meldung.bis!, aktuell)})'
        : '';
    final istProblem = meldung.art == PluginZustandsart.problem;
    final inhalt = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: farbe.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(symbol, size: 18, color: farbe),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${meldung.art.anzeige}$zusatz',
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: farbe),
                ),
              ),
              if (istProblem)
                Text(
                  'Bericht …',
                  style: theme.textTheme.bodySmall?.copyWith(color: farbe, fontWeight: FontWeight.bold),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(meldung.text, style: theme.textTheme.bodySmall),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: istProblem
          ? InkWell(
              key: Key('plugin-zustand-${e.ordner}'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => _problemBerichtZeigen(e, meldung),
              child: inhalt,
            )
          : KeyedSubtree(key: Key('plugin-zustand-${e.ordner}'), child: inhalt),
    );
  }

  /// Rückruf und „eingestellt“ mit Grund und dem, was sich tun lässt.
  List<Widget> _vermerkHinweise(PluginStand s, ThemeData theme) {
    final e = s.eintrag;
    final rueckruf = widget.plugins.rueckrufGrund(e);
    final eingestellt = widget.plugins.eingestelltGrund(e);
    final neu = _funde[e.ordner]?.neu?.version;
    final kannSuchen = widget.einstellungen != null &&
        widget.updatefaehig &&
        widget.plugins.zugestimmtFuerStand(e) &&
        widget.plugins.updateQuellen(e).isNotEmpty;
    return [
      if (rueckruf != null) ...[
        Text(
          'Zurückgerufen: $rueckruf\nDiese Version startet nicht.',
          key: const Key('plugin-rueckruf'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
        if (neu != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FilledButton(
              key: const Key('plugin-rueckruf-aktualisieren'),
              onPressed: _laeuft.isEmpty && !_sucht && widget.pluginsOrdner != null
                  ? () => unawaited(_updatesEinspielen([e.ordner]))
                  : null,
              child: Text('Auf Version $neu aktualisieren'),
            ),
          )
        else if (kannSuchen)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              key: const Key('plugin-rueckruf-suchen'),
              onPressed: _sucht || _laeuft.isNotEmpty ? null : () => unawaited(_updatesSuchen(nur: e)),
              child: const Text('Nach neuer Version suchen'),
            ),
          ),
        const SizedBox(height: 8),
      ],
      if (eingestellt != null) ...[
        Text(
          'Dieses Plugin ist eingestellt: $eingestellt\n'
          '${rueckruf == null ? 'Es läuft weiter. ' : ''}Möchten Sie es deinstallieren?',
          key: const Key('plugin-eingestellt'),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _installiertDetails(PluginStand s, MarketplaceAngebot? angebot) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final mehrere = widget.profile.length > 1;
    final e = s.eintrag;
    final laufende = widget.laufende;
    final meldung = laufende?.zustand(e);
    final (zustand, farbe) = switch (s.zustand) {
      PluginZustand.zugestimmt => ('Zugestimmt', null),
      PluginZustand.abgelehnt => ('Abgelehnt', null),
      PluginZustand.offen => ('Noch nicht entschieden', theme.colorScheme.error),
      PluginZustand.nichtGeladen => ('Wird nicht geladen', theme.colorScheme.error),
      PluginZustand.zurueckgerufen => ('Zurückgerufen', theme.colorScheme.error),
    };
    final quellen = widget.plugins.updateQuellen(e);
    final repository = angebot?.eintrag.repository ?? quellen.firstOrNull;
    final update = s.zustand == PluginZustand.zurueckgerufen ? null : _funde[e.ordner]?.neu;
    final approved = s.zustand == PluginZustand.zugestimmt;
    final operational = <Widget>[
      ..._vermerkHinweise(s, theme),
      if (meldung != null) _zustandsAnzeige(e, meldung, theme),
      if (s.zustand != PluginZustand.zurueckgerufen && (e.beschreibung?.aktionen.isNotEmpty ?? false))
        _aktionenLeiste(s, theme),
      if (approved && laufende != null)
        if (pluginLaufHinweis(laufende, e) case final h?)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(h.text, style: h.fehler ? TextStyle(color: theme.colorScheme.error) : klein),
                if (pluginWartetAufStart(laufende, e))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: OutlinedButton.icon(
                      key: Key('plugin-starten-${e.ordner}'),
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text('Plugin aktivieren'),
                      onPressed: () => _neustartAnbieten(e),
                    ),
                  ),
                if (laufende.ausgefallen(e))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: OutlinedButton.icon(
                      key: Key('plugin-neustarten-${e.ordner}'),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Neu starten'),
                      onPressed: () => _neustarten(e),
                    ),
                  ),
              ],
            ),
          ),
      // Werkzeuge, deren Name mit einem langen Profilnamen davor zu lang
      // wäre, fehlen in diesem Profil (laufende_plugins.dart).
      for (final h in widget.laufende?.zuLangeWerkzeuge(e, widget.profile) ?? const <String>[])
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(h, style: TextStyle(color: theme.colorScheme.error)),
        ),
      switch (s.zustand) {
        PluginZustand.nichtGeladen => Text(e.fehler!, style: TextStyle(color: theme.colorScheme.error)),
        PluginZustand.zurueckgerufen => const SizedBox.shrink(),
        PluginZustand.abgelehnt => Text('moocp nutzt dieses Plugin nicht.', style: klein),
        PluginZustand.offen => Text('Über diesen Stand haben Sie noch nicht entschieden.', style: klein),
        PluginZustand.zugestimmt when !mehrere => Text('Eingeschaltet.', style: klein),
        PluginZustand.zugestimmt => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Eingeschaltet in:', style: klein),
              for (final profil in widget.profile)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: s.profile.contains(profil.kennung),
                  title: Text('${profil.name} (${profil.mcpName})'),
                  onChanged: (an) => _schalten(s, profil, an == true),
                ),
            ],
          ),
      },
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(e.anzeigename, style: theme.textTheme.titleLarge)),
              ),
              Text(zustand, style: TextStyle(fontWeight: FontWeight.bold, color: farbe)),
            ],
          ),
          if (e.beschreibung != null) ...[
            Text('Version ${e.beschreibung!.version}', style: klein),
            Text('Herkunft laut Plugin: ${e.beschreibung!.herkunft}', style: klein),
          ],
          Text('Installiert über: ${widget.plugins.herkunft(e).anzeige}', style: klein),
          Text('Ordner: ${e.ordner}', style: klein),
          if (e.ohneProgramm) Text('Ohne Programm: nur Skills.', style: klein),
          if (laufende?.pendingVersion(e.ordner) case final version?)
            Text('Update $version ausstehend', style: const TextStyle(fontWeight: FontWeight.bold)),
          if (laufende?.installationsHinweis(e) case final hinweis?) Text(hinweis, key: Key('plugin-installation-${e.ordner}')),
          if (laufende != null && laufende.installationWartet(e) && _laeuft.isEmpty)
            Wrap(children: [
              TextButton(onPressed: () => unawaited(_installPending(laufende, e)), child: const Text('Update jetzt einsetzen')),
              TextButton(onPressed: () async { await laufende.installationVerwerfen(e); }, child: const Text('Update verwerfen')),
            ]),
          if (update != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                key: Key('plugin-update-jetzt-${e.ordner}'),
                icon: const Icon(Icons.upgrade, size: 18),
                label: Text('Auf Version ${update.version} aktualisieren'),
                onPressed: _laeuft.contains('i:${e.ordner}') || widget.pluginsOrdner == null
                    ? null
                    : () => unawaited(_updatesEinspielen([e.ordner])),
              ),
            ),
          ?_readmeKnopf(repository),
          // Approved plugins put daily controls above static rights and script
          // templates; unapproved ones keep rights on top.
          if (approved) ...[
            const SizedBox(height: 12),
            ...operational,
            if (e.beschreibung case final b?) ...[
              const Divider(height: 16),
              ..._angaben(b, angebot),
            ],
          ] else ...[
            if (e.beschreibung case final b?) ..._angaben(b, angebot),
            const SizedBox(height: 12),
            ...operational,
          ],
          if (quellen.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Updates: '),
                DropdownButton<PluginUpdateStufe>(
                  key: Key('plugin-update-stufe-${e.ordner}'),
                  value: widget.plugins.updateStufe(e),
                  items: [
                    for (final stufe in PluginUpdateStufe.values)
                      DropdownMenuItem(value: stufe, child: Text(stufe.text)),
                  ],
                  onChanged: (stufe) {
                    if (stufe != null) unawaited(_stufeSetzen(e, stufe));
                  },
                ),
              ],
            ),
            Text(
              'Gesucht wird nur, solange Sie dem Plugin zugestimmt haben, und von selbst nur, wenn moocp täglich '
              'nach Updates sucht (Einstellungen, „Updates“). „automatisch“ installiert ohne Rückfrage; ändern '
              'sich die Rechte, fragt moocp. Gefragt wird bei GitHub: ${quellen.join(', ')}.',
              style: klein,
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (e.ladbar && s.zustand != PluginZustand.zurueckgerufen)
                  OutlinedButton(
                    onPressed: () => _entscheiden(s),
                    child: Text(s.zustand == PluginZustand.offen ? 'Entscheiden …' : 'Zustimmung ändern …'),
                  ),
                OutlinedButton(
                  onPressed: () => _deinstallieren(e),
                  child: const Text('Deinstallieren …'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// „README öffnen“ für das Repository; nur eine Herkunft aus der Liste oder
  /// der Beschreibungsdatei, als feste Adresse bei GitHub.
  Widget? _readmeKnopf(String? repository) {
    final oeffnen = widget.imBrowserOeffnen;
    if (repository == null || oeffnen == null || !herkunftGueltig(repository)) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        key: const Key('plugin-readme'),
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('README öffnen'),
        onPressed: () => unawaited(oeffnen(readmeAdresse(repository))),
      ),
    );
  }

  /// „Niedersachsen: Grundschule, Gymnasium“; what moocp does not know stays
  /// as the plugin wrote it.
  String _regionText(SkillRegion region) => '${federalStateNames[region.federalState] ?? region.federalState}: '
      '${region.schoolTypes.map((t) => schoolTypeNames[t] ?? t).join(', ')}';

  /// Was bei jedem Plugin gleich steht: Kurzbeschreibung, Bild, Enthaltenes,
  /// Rechte.
  List<Widget> _angaben(PluginBeschreibung b, MarketplaceAngebot? angebot) {
    final theme = Theme.of(context);
    final markt = widget.marketplace;
    final text = b.kurzbeschreibung ?? angebot?.beschreibung.kurzbeschreibung;
    final skills = [
      ...b.skills,
      for (final r in b.regionalSkills) '${r.name} (nur ${_regionText(r.region)})',
    ];
    return [
      if (text != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(text)),
      if (angebot != null && markt != null && angebot.beschreibung.bild != null)
        PluginBild(markt.bild(angebot), name: angebot.beschreibung.name),
      const SizedBox(height: 16),
      Text('Das gehört dazu', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      PluginMerkmale(programm: b.programm != null, skills: skills.isNotEmpty, fenster: b.aktionen.any((a) => a.istFenster)),
      const SizedBox(height: 16),
      Text('Rechte', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(b.werkzeuge ? 'Werkzeuge für die KI: ja.' : 'Werkzeuge für die KI: keine.'),
      if (skills.isNotEmpty) Text('Anleitungen (Skills) für Ihre KI-Werkzeuge: ${skills.join(', ')}.'),
      const SizedBox(height: 8),
      ZusatzadressenAbschnitt(b.zusatzadressen),
      ScriptTemplatesSection(b.scriptTemplates),
      if (b.aktionen.isNotEmpty) AktionenAbschnitt(b.aktionen),
      const SizedBox(height: 8),
      Text('Für jedes Plugin steht sein Autor ein.', style: theme.textTheme.bodySmall),
    ];
  }

  Widget _marktDetails(MarketplaceAngebot a) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final b = a.beschreibung;
    final grund = a.nichtInstallierbar;
    final zeile = 'm:${a.eintrag.kurzname}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(b.name, style: theme.textTheme.titleLarge)),
        Text('Version ${b.version}', style: klein),
        Text('Herkunft: Marketplace', style: klein),
        Text('Herkunft laut Plugin: ${b.herkunft}', style: klein),
        if (a.eintrag.zielgruppen.isNotEmpty)
          Text('Zielgruppe: ${zielgruppen.where(a.eintrag.zielgruppen.contains).join(', ')}', style: klein),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('plugin-installieren'),
              icon: const Icon(Icons.download, size: 18),
              label: Text(_laeuft.contains(zeile) ? 'Wird geladen …' : 'Installieren'),
              onPressed: grund != null || widget.pluginsOrdner == null || _laeuft.contains(zeile)
                  ? null
                  : () => unawaited(_ausMarketplaceInstallieren(a)),
            ),
          ],
        ),
        if (grund != null) Text(grund, style: TextStyle(color: theme.colorScheme.error)),
        ?_readmeKnopf(a.eintrag.repository),
        ..._angaben(b, a),
      ],
    );
  }

  String _installiertUnterzeile(PluginStand s, {required bool problem, String? update, String? pending}) {
    if (s.zustand == PluginZustand.offen) return 'Noch nicht entschieden';
    if (s.zustand == PluginZustand.zurueckgerufen) return 'Zurückgerufen';
    if (s.zustand == PluginZustand.nichtGeladen) return 'Wird nicht geladen';
    if (pending != null && update == null) return 'Update $pending ausstehend';
    if (problem) return 'Problem';
    if (widget.plugins.eingestelltGrund(s.eintrag) != null) return 'Eingestellt';
    if (update != null) return 'Update $update verfügbar';
    final version = s.eintrag.beschreibung?.version;
    return [
      if (version != null) 'Version $version',
      if (s.zustand == PluginZustand.abgelehnt) 'abgelehnt',
    ].join(' · ');
  }

  /// Ob ein zugestimmtes Plugin nicht läuft, obwohl es sollte, oder selbst ein
  /// Problem meldet.
  bool _hatProblem(PluginStand s) {
    final laufende = widget.laufende;
    if (laufende == null || s.zustand != PluginZustand.zugestimmt) return false;
    if (pluginLaufHinweis(laufende, s.eintrag)?.fehler ?? false) return true;
    return laufende.zustand(s.eintrag)?.art == PluginZustandsart.problem;
  }

  List<Widget> _hinweise(TextStyle? klein, {required bool nichtsGefiltert, required bool angebotLeer}) {
    final markt = widget.marketplace;
    final filter = _suche.text.trim().isNotEmpty || _zielgruppe != null;
    Widget zurueck() => TextButton(
          key: const Key('plugins-filter-zuruecksetzen'),
          onPressed: () {
            _suche.clear();
            unawaited(_zielgruppeWaehlen(null));
          },
          child: const Text('Filter zurücksetzen'),
        );
    Widget meldung(String text, {bool erneut = false}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(liveRegion: true, child: Text(text, style: klein)),
            if (erneut)
              TextButton(
                key: const Key('plugins-erneut'),
                onPressed: () => unawaited(markt!.laden()),
                child: const Text('Erneut versuchen'),
              ),
          ],
        );
    return [
      if (widget.plugins.staende.isEmpty) meldung('Es sind noch keine Plugins installiert.'),
      if (markt != null)
        ...switch (markt.stand) {
          MarketplaceStand.laedt => [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [meldung('Marketplace wird geladen …'), const LinearProgressIndicator()],
              ),
            ],
          MarketplaceStand.keineVerbindung => [
              meldung(
                'Keine Verbindung zum Marketplace. Deshalb fehlt das Angebot; Ihre installierten Plugins '
                'funktionieren weiter.',
                erneut: true,
              ),
            ],
          MarketplaceStand.unlesbar => [
              meldung(
                'Die Liste des Marketplace lässt sich nicht lesen. Deshalb fehlt das Angebot; Ihre '
                'installierten Plugins funktionieren weiter. Vielleicht hilft ein Update von moocp.',
                erneut: true,
              ),
            ],
          MarketplaceStand.geladen => [
              if (markt.angebote.isEmpty && markt.nichtLesbar == 0) meldung('Im Marketplace gibt es noch keine Plugins.'),
              if (markt.nichtLesbar > 0)
                meldung(
                  'Für ${markt.nichtLesbar == 1 ? 'ein Plugin' : '${markt.nichtLesbar} Plugins'} ließen sich die '
                  'Angaben nicht lesen.',
                  erneut: true,
                ),
            ],
        },
      if (filter && nichtsGefiltert && !angebotLeer)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [meldung('Nichts gefunden.'), zurueck()]),
    ];
  }
}
