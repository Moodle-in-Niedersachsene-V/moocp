part of '../laufende_plugins.dart';

class _InstallationWartet implements Exception {}

const _replaceMaxAttempts = 10;
const _replaceMaxDelay = Duration(milliseconds: 300);
const _replaceBackoffSteps = <Duration>[
  Duration(milliseconds: 25),
  Duration(milliseconds: 50),
  Duration(milliseconds: 100),
  Duration(milliseconds: 200),
  Duration(milliseconds: 300),
];

extension PluginLiveInstallationen on LaufendePlugins {
  Future<T> _installationSerialisiert<T>(Future<T> Function() f) {
    final lauf = _installationsKette.then((_) => f());
    _installationsKette = lauf.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return lauf;
  }

  String? installationsHinweis(PluginEintrag e) => installationsHinweisFuerOrdner(e.ordner);

  String? installationsHinweisFuerOrdner(String ordner) {
    final fehler = _installationsFehler[ordner];
    if (fehler != null) return fehler;
    if (_installationen.containsKey(ordner)) {
      return 'Update vorbereitet. Programme, die das Plugin geöffnet hat, laufen noch. '
          'Schließen Sie sie; moocp setzt das Update dann von selbst ein und startet das Plugin.';
    }
    return _installationsInfo[ordner];
  }

  Future<bool> installationVerwerfen(PluginEintrag e) =>
      _installationSerialisiert(() => _installationVerwerfenSerial(e, wiederherstellen: true)).catchError((Object x) {
        _installationsFehler[e.ordner] =
            'Das vorbereitete Update konnte nicht verworfen werden (${x.runtimeType}). Bitte versuchen Sie es erneut.';
        zustaende.benachrichtigen();
        return false;
      });

  Future<bool> _installationVerwerfenSerial(PluginEintrag e, {required bool wiederherstellen}) async {
    final a = _installationen[e.ordner];
    if (a == null) return true;
    if (wiederherstellen &&
        !(_prozesse.laufendFuer(e.ordner) != null) &&
        !await _pluginFamilieBeendet(a.prozesse, reader: _processTable)) {
      _installationsFehler[e.ordner] = 'Bekannte Programme dieses Plugins laufen noch. Beenden Sie diese regulär und verwerfen Sie das vorbereitete Update danach erneut.';
      zustaende.benachrichtigen();
      return false;
    }
    await _installationsablage!.entfernen(a);
    _installationen.remove(e.ordner);
    _installationsTimerPflegen();
    _installationsFehler.remove(e.ordner);
    _installationsInfo.remove(e.ordner);
    _installationsSkillFehler.remove(e.ordner);
    if (wiederherstellen && !_beendet) {
      if (!(_prozesse.laufendFuer(e.ordner) != null)) {
        await _alteVersionWiederherstellen(e);
      }
      _installationsInfo[e.ordner] = laeuft(e)
          ? 'Vorbereitetes Update verworfen. Die bisherige Plugin-Version ist aktiv.'
          : 'Vorbereitetes Update verworfen. Das Plugin ist noch nicht aktiv; bitte prüfen Sie seine Zustimmung und den Startstatus.';
    }
    zustaende.benachrichtigen();
    return true;
  }

  Future<void> _alteVersionWiederherstellen(PluginEintrag e) async {
    if (_beendet ||
        e.ohneProgramm ||
        _prozesse.startet(e.ordner) ||
        (_prozesse.neustartFuer(e.ordner) != null) ||
        (_prozesse.laufendFuer(e.ordner) != null)) {
      return;
    }
    final plugins = _plugins;
    if (plugins == null || plugins.stand(e).zustand != PluginZustand.zugestimmt) {
      return;
    }
    try {
      if (await pluginPruefsumme(Directory(e.pfad)) != e.pruefsumme) return;
      await neustarten(e);
    } on FileSystemException catch (x) {
      _protokoll.eintrag(Art.fehler, 'Bisheriges Plugin nicht wieder gestartet (${x.runtimeType})');
    } on PluginFehler catch (x) {
      _protokoll.eintrag(Art.fehler, 'Bisheriges Plugin nicht wieder gestartet (${x.runtimeType})');
    }
  }

  /// Verwirft vor dem Beenden und Entfernen jeden vorbereiteten Auftrag.
  /// Der gemeinsame Installationskanal verhindert eine Neuinstallation durch
  /// einen gleichzeitig laufenden Timer.
  Future<void> deinstallieren(Plugins plugins, PluginEintrag e) async {
    await _installationSerialisiert(() async {
      await _installationVerwerfenSerial(e, wiederherstellen: false);
      // Sperrt neue Starts, solange das Plugin entfernt wird.
      _installiertGerade.add(e.ordner);
    });
    try {
      // Außerhalb der Installationskette: Ein Neustart kann auf sie warten.
      await _prozesse.startAbwarten(e.ordner);
      await pluginBeenden(e);
      await plugins.deinstallieren(e);
    } finally {
      _installiertGerade.remove(e.ordner);
    }
  }

  /// Whether the prepared installation in [folder] failed, rather than waiting
  /// for programs the plugin has opened.
  bool installationFailed(String folder) => _installationsFehler.containsKey(folder);

  bool installationWartet(PluginEintrag e) => _installationen.containsKey(e.ordner);

  /// The version waiting to be installed for [folder]; null if none is.
  String? pendingVersion(String folder) {
    final order = _installationen[folder];
    return order == null ? null : PluginArchivName.ausDateiname(order.archiv.uri.pathSegments.last)?.version;
  }

  /// Installs the waiting update of [e] now and starts the plugin. Returns
  /// whether the new version is in place.
  Future<bool> installationFortsetzen(PluginEintrag e) async {
    final wurzel = _installationsWurzel;
    if (wurzel == null || !_installationen.containsKey(e.ordner)) return false;
    _installationsFehler.remove(e.ordner);
    final installed = await _replaceRunning(e.ordner, wurzel);
    if (installed) {
      await zugestimmteStarten();
      _installationsBereitschaftMelden(e.ordner);
    }
    zustaende.benachrichtigen();
    return installed;
  }

  /// Ends the running plugin in [folder] and installs its waiting order. If
  /// that fails, the previous version runs again and the order stays.
  Future<bool> _replaceRunning(String folder, Directory pluginsOrdner) async {
    _replacingFolders.add(folder);
    _installationsTimerPflegen();
    try {
      // Outside the installation chain: a restart may be waiting for it.
      await _prozesse.startAbwarten(folder);
      if (_prozesse.laufendFuer(folder) case final running?) {
        await _prozesse.pluginBeenden(running.eintrag, forUpdate: true);
      }
      // Child programs end a moment after the plugin; poll with short
      // progressive backoff instead of a fixed delay.
      for (var attempt = 0; attempt < _replaceMaxAttempts; attempt++) {
        await _installationAnwenden(folder, pluginsOrdner);
        if (_beendet || !_installationen.containsKey(folder) || _installationsFehler.containsKey(folder)) break;
        if (attempt + 1 < _replaceMaxAttempts) {
          await _replaceDelay(naechsterTakt(attempt, _replaceMaxDelay, stufen: _replaceBackoffSteps));
        }
      }
      if (!_installationen.containsKey(folder)) return true;
      if (_installationsFehler.containsKey(folder)) {
        final previous = _plugins?.eintraege.where((e) => e.ordner == folder).firstOrNull;
        if (previous != null) await _alteVersionWiederherstellen(previous);
      }
      return false;
    } finally {
      _replacingFolders.remove(folder);
      _installationsTimerPflegen();
    }
  }

  /// Liest dauerhaft vorbereitete Aufträge vor dem normalen Plugin-Start.
  Future<void> installationenLaden(Plugins plugins, Directory pluginsOrdner) async {
    _plugins = plugins;
    _installationsWurzel = pluginsOrdner;
    _installationsablage ??= PluginInstallationsablage(Directory('${pluginsOrdner.path}.wartend'));
    try {
      for (final a in await _installationsablage!.lesen(beiFehler: (grund) => _protokoll.eintrag(Art.fehler, grund))) {
        _installationen[a.ziel] = a;
      }
    } catch (x) {
      _protokoll.eintrag(Art.fehler, 'Vorbereitete Plugin-Installationen nicht gelesen (${x.runtimeType})');
    }
    _installationsTimerPflegen();
    for (final ziel in _installationen.keys.toList()) {
      if (!_prozesse.bekannt(ziel)) {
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

  /// Prüft ein Archiv, beendet das laufende Plugin und setzt den neuen Stand
  /// ein; starten lässt ihn der Aufrufer ([zugestimmteStarten]). Der Klick der
  /// Lehrkraft ist das Ja zum Beenden (E46). Scheitert die Prüfung, läuft das
  /// Plugin unverändert weiter.
  /// true: eingesetzt; false: vorgemerkt, weil ein vom Plugin geöffnetes
  /// Programm weiterläuft oder das Einsetzen scheiterte
  /// ([installationFailed], [installationsHinweisFuerOrdner]).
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
    final folder = await _installationSerialisiert(
      () => _archivVorbereiten(
        datei,
        plugins: plugins,
        pluginsOrdner: pluginsOrdner,
        herkunft: herkunft,
        update: update,
        automatisch: automatisch,
        system: system,
        arch: arch,
        startTimer: false,
      ),
    );
    return _replaceRunning(folder, pluginsOrdner);
  }

  /// Checks the archive and stores it as an order that survives a restart of
  /// the app. An order already waiting for the same plugin is replaced.
  /// Returns the plugin folder.
  Future<String> _archivVorbereiten(
    File datei, {
    required Plugins plugins,
    required Directory pluginsOrdner,
    required PluginInstallationsherkunft herkunft,
    PluginEintrag? update,
    bool automatisch = false,
    String? system,
    String? arch,
    bool startTimer = true,
  }) async {
    _plugins = plugins;
    _installationsWurzel = pluginsOrdner;
    _installationsablage ??= PluginInstallationsablage(Directory('${pluginsOrdner.path}.wartend'));
    final name = PluginArchivName.ausDateiname(datei.uri.pathSegments.last);
    if (name == null) throw const PluginFehler('Ungültiger Plugin-Archivname.');
    final ziel = update?.ordner ?? name.kurzname;
    final waiting = _installationen[ziel];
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
    final prozess = _prozesse.laufendFuer(ziel)?.prozess;
    final familie = prozess == null ? <int, String>{} : await _pluginProzessFamilie(prozess.pid, reader: _processTable);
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
      prozesse: {...?waiting?.prozesse, ...familie},
      system: system,
      arch: arch,
    );
    _installationsFehler.remove(ziel);
    _installationsInfo.remove(ziel);
    _installationsSkillFehler.remove(ziel);
    _installationen[ziel] = a;
    if (waiting != null) await _installationsablage!.entfernen(waiting);
    if (startTimer) _installationsTimerPflegen();
    zustaende.benachrichtigen();
    return ziel;
  }

  void _installationsRechtePruefen(PluginBeschreibung b, String ziel, bool automatisch) {
    final plugins = _plugins;
    if (plugins?.vermerke?.rueckruf(b.kurzname, b.version) != null) {
      throw const PluginFehler('Diese Plugin-Version wurde zurückgerufen.');
    }
    if (automatisch) {
      final alt = plugins?.zugestimmteRechte(ziel);
      if (alt == null || alt.vergleichenMit(PluginRechte.ausBeschreibung(b)) == PluginRechteVergleich.erweitert) {
        throw const PluginFehler('Das Update ändert die Rechte; bitte selbst aktualisieren.');
      }
    }
  }

  Future<bool> _installationAnwenden(String ziel, Directory pluginsOrdner) =>
      _installationSerialisiert(() => _installationAnwendenSerial(ziel, pluginsOrdner));

  Future<bool> _installationAnwendenSerial(String ziel, Directory pluginsOrdner) async {
    final a = _installationen[ziel];
    final plugins = _plugins;
    if (a == null || plugins == null || _beendet || !_installiertGerade.add(ziel)) {
      return false;
    }
    try {
      if (!await _pluginFamilieBeendet(a.prozesse, reader: _processTable)) return false;
      String? vorher;
      if (a.geprueft) {
        try {
          vorher = await pluginPruefsumme(Directory('${pluginsOrdner.path}${Platform.pathSeparator}$ziel'));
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
          if ((_prozesse.laufendFuer(ziel) != null) || _prozesse.startet(ziel)) {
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
          ziel: PluginGepruefteInstallation(vorher: vorher, nachher: ergebnis.pruefsumme, automatisch: a.automatisch),
        });
      }
      _prozesse.zustandVerwerfen(ziel);
      _installationen.remove(ziel);
      _installationsTimerPflegen();
      _installationsFehler.remove(ziel);
      await _installationsablage!.entfernen(a);
      if (await skillsSynchronisieren?.call() == false) {
        _installationsSkillFehler.add(ziel);
      }
      _protokoll.eintrag(Art.info, 'Plugin-Installation abgeschlossen (Ordner „$ziel“)');
      zustaende.benachrichtigen();
      return true;
    } on _InstallationWartet {
      return false;
    } catch (x) {
      _installationsFehler[ziel] =
          'Die Installation ist fehlgeschlagen: ${x is PluginFehler ? x.grund : '${x.runtimeType}.'}';
      _protokoll.eintrag(Art.fehler, 'Vorbereitete Plugin-Installation fehlgeschlagen (${x.runtimeType})');
      zustaende.benachrichtigen();
      return false;
    } finally {
      _installiertGerade.remove(ziel);
    }
  }

  /// Der Zeitgeber läuft nur, solange mindestens ein Auftrag wartet, der nicht
  /// gerade von [_replaceRunning] aktiv eingesetzt wird.
  void _installationsTimerPflegen() {
    final hasIdlePending = _installationen.keys.any((folder) => !_replacingFolders.contains(folder));
    if (!hasIdlePending || _beendet) {
      _installationsTimer?.cancel();
      _installationsTimer = null;
      return;
    }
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
            _replacingFolders.contains(ziel) ||
            (_prozesse.laufendFuer(ziel) != null) ||
            _prozesse.startet(ziel) ||
            (_prozesse.neustartFuer(ziel) != null)) {
          continue;
        }
        final a = _installationen[ziel];
        if (a == null) continue;
        final wurzel = _installationsWurzel;
        if (wurzel == null || _installationsFehler.containsKey(ziel)) continue;
        if (await _installationAnwenden(ziel, wurzel)) {
          await zugestimmteStarten();
          _installationsBereitschaftMelden(ziel);
        }
      }
    } finally {
      _prueftInstallationen = false;
      _installationsTimerPflegen();
    }
  }

  Future<void> _nachPluginEndeInstallieren(LaufendesPlugin l) async {
    final ziel = l.eintrag.ordner;
    await l.verbindung.schliessen();
    final angewandt = await _installationAnwenden(ziel, Directory(l.eintrag.pfad).parent);
    _prozesse.neustartAustragen(ziel);
    if (!angewandt && _installationsFehler.containsKey(ziel)) await _alteVersionWiederherstellen(l.eintrag);
    if (!angewandt || _beendet) return;
    await zugestimmteStarten();
    _installationsBereitschaftMelden(ziel);
  }

  void _installationsBereitschaftMelden(String ziel) {
    if (_installationen.containsKey(ziel)) return;
    final e = _plugins?.eintraege.where((e) => e.ordner == ziel).firstOrNull;
    if (e == null) return;
    final zugestimmt = _plugins?.stand(e).zustand == PluginZustand.zugestimmt;
    if (!zugestimmt) {
      _installationsInfo[ziel] =
          'Update installiert. Bitte stimmen Sie den geänderten Rechten unter Plugins zu, bevor es aktiv wird.';
    } else if (laeuft(e) || e.ohneProgramm) {
      final skills = _installationsSkillFehler.contains(ziel)
          ? 'Die gewählten Plugin-Skills konnten nicht vollständig synchronisiert werden. '
          : '';
      _installationsInfo[ziel] =
          'Plugin aktiv. ${skills}Falls neue Werkzeuge oder Skills im laufenden Chat fehlen, verbinden Sie das KI-Werkzeug neu oder starten Sie einen neuen Chat.';
    } else {
      _installationsInfo[ziel] = 'Das Update ist installiert, aber das Plugin konnte nicht gestartet werden. Bitte prüfen Sie den Startstatus beim Plugin.';
    }
    zustaende.benachrichtigen();
  }
}
