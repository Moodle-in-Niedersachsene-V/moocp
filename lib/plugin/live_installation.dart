part of 'laufende_plugins.dart';

class _InstallationWartet implements Exception {}

extension PluginLiveInstallationen on LaufendePlugins {
  String? installationsHinweis(PluginEintrag e) =>
      installationsHinweisFuerOrdner(e.ordner);

  String? installationsHinweisFuerOrdner(String ordner) =>
      _installationsFehler[ordner] ??
      (_installationen.containsKey(ordner)
          ? 'Update vorbereitet. Das Plugin arbeitet weiter. Die Installation wartet, bis seine bekannten Programme beendet sind; offene Fenster und Hintergrundarbeit werden nicht unterbrochen.'
          : null);

  bool installationWartet(PluginEintrag e) =>
      _installationen.containsKey(e.ordner);

  Future<void> installationFortsetzen(PluginEintrag e) async {
    final wurzel = _installationsWurzel;
    if (wurzel == null || !_installationen.containsKey(e.ordner)) return;
    _installationsFehler.remove(e.ordner);
    if (await _installationAnwenden(e.ordner, wurzel)) {
      await zugestimmteStarten();
    }
    zustaende.benachrichtigen();
  }

  /// Liest dauerhaft vorbereitete Aufträge vor dem normalen Plugin-Start.
  Future<void> installationenLaden(
    Plugins plugins,
    Directory pluginsOrdner,
  ) async {
    _plugins = plugins;
    _installationsWurzel = pluginsOrdner;
    _installationsablage ??= PluginInstallationsablage(
      Directory('${pluginsOrdner.path}.wartend'),
    );
    for (final a in await _installationsablage!.lesen()) {
      _installationen[a.ziel] = a;
    }
    _installationsTimerStarten();
    for (final ziel in _installationen.keys.toList()) {
      if (!_bekannt(ziel)) {
        await _installationAnwenden(ziel, pluginsOrdner);
      }
    }
  }

  /// Startet neu zugestimmte Plugins mit denselben Namensregeln wie beim
  /// App-Start. Bereits laufende Prozesse bleiben erhalten.
  Future<void> _zugestimmteStarten() async {
    final plugins = _plugins;
    if (plugins != null && !_beendet) {
      await starten(plugins, eingebaut: _eingebaut);
    }
  }

  /// Bereitet ein Archiv vor und setzt es nur ein, wenn kein Programm des
  /// Plugins läuft oder startet. Die Schnittstelle belegt keine Ruhe von
  /// Hintergrundarbeit; ein laufendes Programm bleibt deshalb unangetastet.
  /// true: eingesetzt; false: dauerhaft vorgemerkt.
  Future<bool> archivInstallieren(
    File datei, {
    required Plugins plugins,
    required Directory pluginsOrdner,
    required PluginInstallationsherkunft herkunft,
    PluginEintrag? update,
    bool automatisch = false,
    String? system,
    String? arch,
  }) async {
    _plugins = plugins;
    _installationsWurzel = pluginsOrdner;
    _installationsablage ??= PluginInstallationsablage(
      Directory('${pluginsOrdner.path}.wartend'),
    );
    final name = PluginArchivName.ausDateiname(datei.uri.pathSegments.last);
    if (name == null) throw const PluginFehler('Ungültiger Plugin-Archivname.');
    final ziel = update?.ordner ?? name.kurzname;
    if (_installationen.containsKey(ziel)) {
      throw const PluginFehler(
        'Für dieses Plugin ist bereits eine Installation vorbereitet.',
      );
    }
    String? vorher;
    if (update != null) vorher = await pluginPruefsumme(Directory(update.pfad));
    // Erst vollständig prüfen und entpacken; der vorhandene Stand bleibt bis
    // zur Übergabe an die Warteschlange unverändert.
    try {
      await pluginAusArchivInstallieren(
        datei,
        pluginsOrdner: pluginsOrdner,
        zielOrdnerName: ziel,
        system: system,
        arch: arch,
        pruefen: (b) => _installationsRechtePruefen(b, ziel, automatisch),
        vorEinsetzen: (_) async => throw _InstallationWartet(),
      );
    } on _InstallationWartet {
      // Das Archiv hat alle Prüfungen bestanden, ist aber noch nicht eingesetzt.
    }
    final prozess = _laufend[ziel]?.prozess;
    final familie = prozess == null
        ? <int>{}
        : await _pluginProzessFamilie(prozess.pid);
    if (familie == null) {
      throw const PluginFehler(
        'Die laufenden Programme dieses Plugins konnten nicht sicher ermittelt werden. Die Installation bleibt aus.',
      );
    }
    final a = await _installationsablage!.vormerken(
      datei,
      ziel: ziel,
      geprueft: update != null,
      vorher: vorher,
      herkunft: herkunft.schluessel,
      automatisch: automatisch,
      prozessIds: familie,
      system: system,
      arch: arch,
    );
    _installationen[ziel] = a;
    _installationsTimerStarten();
    zustaende.benachrichtigen();
    if (_bekannt(ziel) &&
        (_laufend.containsKey(ziel) ||
            _neustart.containsKey(ziel) ||
            _startOrdner.contains(ziel))) {
      return false;
    }
    return _installationAnwenden(ziel, pluginsOrdner);
  }

  void _installationsRechtePruefen(
    PluginBeschreibung b,
    String ziel,
    bool automatisch,
  ) {
    final plugins = _plugins;
    if (plugins?.vermerke?.rueckruf(b.kurzname, b.version) != null) {
      throw const PluginFehler('Diese Plugin-Version wurde zurückgerufen.');
    }
    if (automatisch) {
      final alt = plugins?.zugestimmteRechte(ziel);
      if (alt == null ||
          alt.vergleichenMit(PluginRechte.ausBeschreibung(b)) ==
              PluginRechteVergleich.erweitert) {
        throw const PluginFehler(
          'Das Update ändert die Rechte; bitte selbst aktualisieren.',
        );
      }
    }
  }

  Future<bool> _installationAnwenden(
    String ziel,
    Directory pluginsOrdner,
  ) async {
    final a = _installationen[ziel];
    final plugins = _plugins;
    if (a == null ||
        plugins == null ||
        _beendet ||
        !_installiertGerade.add(ziel)) {
      return false;
    }
    try {
      if (a.prozessIds.isNotEmpty) {
        final tabelle = await _pluginProzessTabelle();
        if (tabelle == null || a.prozessIds.any(tabelle.containsKey)) {
          return false;
        }
      }
      String? vorher;
      if (a.geprueft) {
        try {
          vorher = await pluginPruefsumme(
            Directory('${pluginsOrdner.path}${Platform.pathSeparator}$ziel'),
          );
        } on FileSystemException {
          // Ohne belegten Ausgangsstand wird keine Zustimmung übernommen.
        }
      }
      if (vorher != a.vorher) vorher = null;
      final ergebnis = await pluginAusArchivInstallieren(
        a.archiv,
        pluginsOrdner: pluginsOrdner,
        zielOrdnerName: ziel,
        system: a.system,
        arch: a.arch,
        pruefen: (b) => _installationsRechtePruefen(b, ziel, a.automatisch),
        vorEinsetzen: (_) async {
          if (_laufend.containsKey(ziel) || _startOrdner.contains(ziel)) {
            throw _InstallationWartet();
          }
        },
      );
      if (a.herkunft case final h?) {
        final herkunft = PluginInstallationsherkunft.ausJson(h);
        if (herkunft != null) await plugins.herkunftSetzen(ziel, herkunft);
      }
      await plugins.neuLaden(pluginsOrdner);
      if (a.geprueft) {
        await pluginUpdatesUebernehmen(plugins, {
          ziel: PluginGepruefteInstallation(
            vorher: vorher,
            nachher: ergebnis.pruefsumme,
            automatisch: a.automatisch,
          ),
        });
      }
      _fehler.remove(ziel);
      _ausgefallen.remove(ziel);
      _seitNeustart.remove(ziel);
      _installationen.remove(ziel);
      _installationsFehler.remove(ziel);
      await _installationsablage!.entfernen(a);
      if (await skillsSynchronisieren?.call() == false) {
        _installationsFehler[ziel] = 'Die gewählten Plugin-Skills konnten nicht vollständig synchronisiert werden.';
      }
      _protokoll.eintrag(
        Art.info,
        'Plugin-Installation abgeschlossen (Ordner „$ziel“)',
      );
      zustaende.benachrichtigen();
      return true;
    } on _InstallationWartet {
      return false;
    } catch (x) {
      _installationsFehler[ziel] =
          'Die vorbereitete Installation ist fehlgeschlagen (${x.runtimeType}). Der Auftrag bleibt erhalten.';
      _protokoll.eintrag(
        Art.fehler,
        'Vorbereitete Plugin-Installation fehlgeschlagen (${x.runtimeType})',
      );
      zustaende.benachrichtigen();
      return false;
    } finally {
      _installiertGerade.remove(ziel);
    }
  }

  void _installationsTimerStarten() {
    _installationsTimer ??= Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_wartendeInstallationenPruefen()),
    );
  }

  Future<void> _wartendeInstallationenPruefen() async {
    if (_beendet || _prueftInstallationen) return;
    _prueftInstallationen = true;
    try {
      for (final ziel in _installationen.keys.toList()) {
        if (_beendet ||
            _laufend.containsKey(ziel) ||
            _startOrdner.contains(ziel) ||
            _neustart.containsKey(ziel)) {
          continue;
        }
        final a = _installationen[ziel];
        if (a == null) continue;
        final wurzel = _installationsWurzel;
        if (wurzel == null || _installationsFehler.containsKey(ziel)) continue;
        if (await _installationAnwenden(ziel, wurzel)) {
          await zugestimmteStarten();
          final e = _plugins?.eintraege
              .where((e) => e.ordner == ziel)
              .firstOrNull;
          if (e != null) {
            _installationsFehler[ziel] = laeuft(e) || e.ohneProgramm
                ? 'Plugin aktiv. Falls neue Werkzeuge oder Skills im laufenden Chat fehlen, verbinden Sie das KI-Werkzeug neu oder starten Sie einen neuen Chat.'
                : 'Update installiert. Bitte prüfen Sie die Zustimmung und den Startstatus beim Plugin.';
            zustaende.benachrichtigen();
          }
        }
      }
    } finally {
      _prueftInstallationen = false;
      if (_installationen.isEmpty) {
        _installationsTimer?.cancel();
        _installationsTimer = null;
      }
    }
  }

  Future<void> _nachPluginEndeInstallieren(_Laufend l) async {
    final ziel = l.eintrag.ordner;
    await l.verbindung.schliessen();
    final angewandt = await _installationAnwenden(
      ziel,
      Directory(l.eintrag.pfad).parent,
    );
    _neustart.remove(ziel);
    if (!angewandt || _beendet) return;
    final e = _plugins?.eintraege.where((e) => e.ordner == ziel).firstOrNull;
    if (e != null &&
        _plugins?.stand(e).zustand == PluginZustand.zugestimmt &&
        !e.ohneProgramm) {
      await neustarten(e);
      final skillHinweis = _installationsFehler[ziel];
      _installationsFehler[ziel] = laeuft(e)
          ? 'Plugin aktiv. ${skillHinweis == null ? '' : '$skillHinweis '}Falls neue Werkzeuge oder Skills im laufenden Chat fehlen, verbinden Sie das KI-Werkzeug neu oder starten Sie einen neuen Chat.'
          : 'Das Update ist installiert, aber das Plugin konnte nicht gestartet werden.';
    }
    if (e != null && _plugins?.stand(e).zustand != PluginZustand.zugestimmt) {
      _installationsFehler[ziel] = 'Update installiert. Bitte stimmen Sie den geänderten Rechten unter Plugins zu, bevor es aktiv wird.';
    }
    zustaende.benachrichtigen();
  }
}
