part of '../plugin_verwaltung.dart';

// Installieren, Updates suchen und einspielen, Zustimmung ändern.
extension _PluginsBereichInstallieren on _PluginsBereichState {
  /// Fragt die Zustimmung. Mit [folgen] schließen sich die Skills oder der
  /// Neustart gleich an; ein Sammellauf erledigt das am Ende selbst
  /// ([_nachZustimmungen]) und bekommt dafür zurück, ob Skills einzurichten
  /// sind.
  Future<bool> _entscheiden(PluginStand stand, {bool folgen = true}) async {
    final ablageHinweis = ablageHinweisFuer(widget.plugins, stand.eintrag, widget.ablage);
    final antwort = await showDialog<PluginAntwort>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PluginZustimmungDialog(
        eintrag: stand.eintrag,
        profile: widget.profile,
        vorgewaehlt: stand.zustand == PluginZustand.zugestimmt ? stand.profile : null,
        herkunft: widget.plugins.herkunft(stand.eintrag),
        ablageHinweis: ablageHinweis,
      ),
    );
    if (antwort == null || !mounted) return false;
    await antwortFesthalten(
      context,
      widget.plugins,
      stand.eintrag,
      antwort,
      laufende: widget.laufende,
      ablage: widget.ablage,
      protokoll: widget.protokoll,
    );
    if (mounted) setState(() {});
    if (!mounted) return false;
    final profile = widget.plugins.stand(stand.eintrag).profile;
    // Dieselbe Zustimmung noch einmal bestätigt: an den Skills ändert sich nichts.
    final unveraendert = stand.zustand == PluginZustand.zugestimmt &&
        profile.length == stand.profile.length &&
        profile.containsAll(stand.profile);
    if (stand.eintrag.ohneProgramm && profile.isNotEmpty && !unveraendert) {
      if (folgen) await _neustartAnbieten(stand.eintrag);
      return true;
    }
    if (folgen) await _neustartAnbieten(stand.eintrag);
    return false;
  }

  /// Aktiviert einen zugestimmten Stand und synchronisiert seine Skills.
  /// Ein ausstehendes Update bleibt bis zum sicheren Wechsel ausstehend.
  Future<void> _neustartAnbieten(PluginEintrag e) async {
    final laufende = widget.laufende;
    if (laufende == null || !mounted) return;
    if (widget.plugins.stand(e).zustand != PluginZustand.zugestimmt) return;
    if (laufende.installationWartet(e)) {
      setState(() => _meldung = laufende.installationsHinweis(e));
      return;
    }
    await laufende.zugestimmteStarten();
    final skillsOk = await widget.skillsSynchronisieren?.call() ?? true;
    if (!mounted) return;
    setState(() => _meldung = (e.ohneProgramm || laufende.laeuft(e))
        ? 'Plugin aktiv.${skillsOk ? '' : ' Skills konnten nicht vollständig synchronisiert werden.'} '
          'Falls neue Werkzeuge oder Skills im laufenden Chat fehlen, verbinden Sie das KI-Werkzeug neu oder starten Sie einen neuen Chat.'
        : 'Das Plugin konnte nicht gestartet werden. Bitte prüfen Sie den Hinweis beim Plugin.');
    // Wählbare Skills eines Plugins ohne Programm entscheidet die Lehrkraft in
    // der Einrichtung; der Abgleich allein wählt keine neuen aus.
    if (e.ohneProgramm && (widget.skillsSynchronisieren == null || (e.beschreibung?.wahlSkills.isNotEmpty ?? false))) {
      widget.skillsEinrichten?.call();
    }
  }

  Future<void> _ausDateiInstallieren() async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null) return;
    final datei = widget.dateiWaehlen != null
        ? await widget.dateiWaehlen!()
        : await showDialog<File>(
            context: context,
            builder: (_) => const FilePickerDialog(
              title: 'Plugin aus Datei installieren',
              hint:
                  'Wählen Sie das Plugin-Archiv (.moocp). Die zugehörige Datei mit der Endung .moocp.sha256 '
                  'muss daneben liegen.',
              fieldLabel: 'Archivdatei (.moocp)',
              extensions: ['.moocp'],
              confirmLabel: 'Installieren',
              // Any existing file was accepted here before, and the archive
              // check that follows says what is wrong with it.
              enforceExtensions: false,
            ),
          );
    if (datei == null || !mounted || !_laeuft.add('datei')) return;
    setState(() {});
    try {
      await _archivInstallieren(datei, PluginInstallationsherkunft.datei, woher: 'aus Datei');
    } finally {
      _laeuft.remove('datei');
      if (mounted) setState(() {});
    }
  }

  Future<void> _installationsFehler(String grund, {String titel = 'Plugin nicht installiert'}) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titel),
        content: SizedBox(width: 460, child: Text(grund)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
      ),
    );
  }

  /// Tells the teacher in a window why the new version in [folder] is not in
  /// place, and restarts moocp if they want. Nothing if it is in place by now.
  Future<void> _showUpdateFailed(LaufendePlugins laufende, String folder) async {
    final entry = widget.plugins.eintraege.where((e) => e.ordner == folder).firstOrNull;
    final reason = laufende.installationsHinweisFuerOrdner(folder);
    final failed = laufende.installationFailed(folder);
    if (!mounted || reason == null || (entry != null && !laufende.installationWartet(entry))) return;
    final restart = widget.onRestartApp;
    final restartNow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PluginUpdateFailedDialog(
        name: entry?.anzeigename ?? folder,
        reason: reason,
        canRestart: failed && restart != null,
      ),
    );
    if (restartNow ?? false) restart?.call();
  }

  /// Installs the pending update of [e] now and asks for consent if the new
  /// version needs it.
  Future<void> _installPending(LaufendePlugins laufende, PluginEintrag e) async {
    final row = 'i:${e.ordner}';
    if (_laeuft.isNotEmpty || _sucht) return;
    _laeuft.add(row);
    setState(() => _meldung = null);
    var installed = false;
    try {
      installed = await laufende.installationFortsetzen(e);
    } finally {
      _laeuft.remove(row);
      if (mounted) setState(() {});
    }
    if (!installed) return _showUpdateFailed(laufende, e.ordner);
    final entry = widget.plugins.eintraege.where((x) => x.ordner == e.ordner).firstOrNull;
    if (entry == null || !mounted) return;
    final state = widget.plugins.stand(entry);
    if (state.zustand != PluginZustand.zugestimmt) await _entscheiden(state);
  }

  /// Installiert das Archiv und führt in die Zustimmung (E35). [woher] steht im
  /// Protokoll.
  Future<void> _archivInstallieren(File datei, PluginInstallationsherkunft herkunft, {required String woher}) async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null) return;
    final laufende = widget.laufende;
    if (laufende != null) {
      try {
        final eingesetzt = await laufende.archivInstallieren(datei, plugins: widget.plugins,
          pluginsOrdner: zielOrdner, herkunft: herkunft, system: widget.archivSystem, arch: widget.archivArch);
        final name = PluginArchivName.ausDateiname(datei.uri.pathSegments.last)?.kurzname;
        if (!eingesetzt) {
          if (name != null) await _showUpdateFailed(laufende, name);
          return;
        }
        // An update found earlier belongs to the replaced version.
        _updates.remove(name);
        final e = widget.plugins.eintraege.where((e) => e.ordner == name).firstOrNull;
        if (e != null && mounted) await _entscheiden(widget.plugins.stand(e));
      } on PluginFehler catch (f) {
        await _installationsFehler(f.grund);
      } catch (x) {
        await _installationsFehler('Die Installation konnte nicht abgeschlossen werden (${x.runtimeType}).');
      }
      return;
    }
    final PluginArchivInstallation ergebnis;
    try {
      ergebnis = await pluginAusArchivInstallieren(datei, pluginsOrdner: zielOrdner,
        system: widget.archivSystem, arch: widget.archivArch);
    } on PluginFehler catch (f) {
      await _installationsFehler(f.grund);
      return;
    } catch (x) {
      await _installationsFehler('Die Installation konnte nicht abgeschlossen werden (${x.runtimeType}).');
      return;
    }
    // Ein früher gefundenes Update gilt dem ersetzten Stand.
    _updates.remove(ergebnis.ordner);
    await widget.plugins.herkunftSetzen(ergebnis.ordner, herkunft);
    final eintrag = await widget.plugins.neuLaden(zielOrdner, ordner: ergebnis.ordner);
    widget.protokoll?.eintrag(
      Art.info,
      'Plugin „${ergebnis.beschreibung.name}“ $woher installiert (Ordner „${ergebnis.ordner}“)',
    );
    if (!mounted) return;
    setState(() {
      _gewaehlt = 'i:${ergebnis.ordner}';
    });
    // Weder eine gewählte Datei noch ein Release ist ein geprüftes Update (die
    // .sha256 daneben kann jeder erzeugen), also immer die Zustimmung.
    if (eintrag == null) return;
    // Zurückgerufenes wird nicht zur Zustimmung vorgelegt: Es startet nicht.
    if (widget.plugins.rueckrufGrund(eintrag) case final grund?) {
      await _installationsFehler(
        'Diese Version wurde zurückgerufen und startet nicht: $grund',
        titel: 'Plugin zurückgerufen',
      );
    } else if (eintrag.ladbar) {
      await _entscheiden(widget.plugins.stand(eintrag));
    }
  }

  Future<void> _ausMarketplaceInstallieren(MarketplaceAngebot a) async {
    final markt = widget.marketplace;
    final zeile = 'm:${a.eintrag.kurzname}';
    if (markt == null || !_laeuft.add(zeile)) return;
    setState(() => _meldung = null);
    File? datei;
    try {
      datei = await markt.herunterladen(a);
      if (mounted) {
        await _archivInstallieren(datei, PluginInstallationsherkunft.katalog, woher: 'aus dem Marketplace');
      } else {
        widget.protokoll?.eintrag(Art.info, 'Plugin aus dem Marketplace nicht installiert: Ansicht geschlossen');
      }
    } on UpdateFehler catch (e) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin aus dem Marketplace nicht installiert: ${e.meldung}');
      await _installationsFehler(e.meldung);
    } finally {
      try {
        datei?.parent.deleteSync(recursive: true);
      } catch (_) {
        // Der nächste Start räumt auf (resteWegraeumen).
      }
      _laeuft.remove(zeile);
      if (mounted) setState(() {});
    }
  }

  /// Warum „Nach Updates suchen“ hier nicht geht; null, wenn es geht.
  String? get _suchenSperrgrund => widget.einstellungen == null || !widget.updatefaehig
      ? 'Diese Version sucht keine Updates von Plugins.'
      : null;

  /// Sucht für alle Plugins, mit [nur] für dieses eine. Was auf „automatisch“
  /// steht, wird gleich installiert, nach einem Rückruf aber nie.
  Future<void> _updatesSuchen({PluginEintrag? nur}) async {
    final einstellungen = widget.einstellungen;
    if (einstellungen == null || _sucht) return;
    setState(() {
      _sucht = true;
      _meldung = null;
    });
    final protokoll = widget.protokoll ?? Protokoll();
    // Zuerst die Liste: Zurückgerufenes wird weder angeboten noch installiert.
    await widget.marketplace?.laden();
    if (!mounted) return;
    final fehler = <String>[];
    var geprueft = 0;
    // Zurückgerufene, für die es keine andere Version gibt.
    final ohneErsatz = <String>[];
    for (final e in nur == null ? [...widget.plugins.eintraege] : [nur]) {
      final p = await pluginUpdatePruefen(
        widget.plugins,
        e,
        einstellungen,
        protokoll,
        updatefaehig: widget.updatefaehig,
        jetzt: (widget.jetzt ?? DateTime.now)(),
        erzeugen: (b, protokoll) => pluginUpdate(b, protokoll, system: widget.archivSystem, arch: widget.archivArch),
        manuell: true,
      );
      if (p == null) continue;
      geprueft++;
      _updates.remove(e.ordner);
      if (p.neu != null) _updates[e.ordner] = p;
      if (p.fehler != null) {
        fehler.add('„${e.anzeigename}“: ${p.fehler}');
      } else if (widget.plugins.rueckrufGrund(e) != null && !_funde.containsKey(e.ordner)) {
        ohneErsatz.add('„${e.anzeigename}“: Keine nicht zurückgerufene Version gefunden.');
      }
      if (!mounted) return;
    }
    final automatisch = [
      for (final MapEntry(key: ordner, value: p) in _funde.entries)
        if (widget.plugins.updateStufe(p.eintrag) == PluginUpdateStufe.automatisch &&
            widget.plugins.rueckrufGrund(p.eintrag) == null &&
            (nur == null || nur.ordner == ordner))
          ordner,
    ];
    final pending = [
      for (final e in nur == null ? widget.plugins.eintraege : [nur])
        if (widget.laufende?.pendingVersion(e.ordner) case final version?)
          '„${e.anzeigename}“: Update $version ist geladen und steht noch aus.',
    ];
    final meldung = [
      if (_funde.isNotEmpty) _funde.length == 1 ? 'Ein Update gefunden.' : '${_funde.length} Updates gefunden.'
      else if (geprueft == 0) 'Kein Plugin, für das sich suchen lässt (Zustimmung und Update-Quelle nötig).'
      else if (fehler.isEmpty && ohneErsatz.isEmpty && pending.isEmpty) 'Alle Plugins sind aktuell.',
      ...pending,
      ...ohneErsatz,
      ...fehler,
    ].join(' ');
    setState(() {
      _sucht = false;
      _meldung = meldung;
    });
    if (automatisch.isNotEmpty) await _updatesEinspielen(automatisch, automatisch: true, vorab: meldung);
  }

  /// Lädt und installiert die gefundenen Updates von [ordner] nacheinander.
  /// Erst danach wird gefragt: die Zustimmung, wo sich Rechte ändern (E42),
  /// und höchstens ein Neustart. Was geschah, steht gesammelt in [_meldung];
  /// was nicht gelang, nach einem Klick auch in einem Fenster.
  Future<void> _updatesEinspielen(List<String> ordner, {bool automatisch = false, String? vorab}) async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null || _laeuft.isNotEmpty || _sucht) return;
    final zeilen = {for (final o in ordner) 'i:$o'};
    _laeuft.addAll(zeilen);
    setState(() => _meldung = vorab);
    final meldungen = <String>[?vorab];
    final eingespielt = <PluginEintrag>[];
    final fragen = <String>[];
    final notReplaced = <String>[];
    final errors = <String>[];
    try {
      for (final o in ordner) {
        final pruefung = _funde[o];
        final neu = pruefung?.neu;
        if (pruefung == null || neu == null) continue;
        final e = pruefung.eintrag;
        final protokoll = widget.protokoll ?? Protokoll();
        try {
          final laufende = widget.laufende;
          if (laufende != null) {
            final datei = await pruefung.update.herunterladen(neu, (_, _) {});
            final eingesetzt = await laufende.archivInstallieren(datei, plugins: widget.plugins,
              pluginsOrdner: zielOrdner, herkunft: widget.plugins.herkunft(e), update: e,
              automatisch: automatisch, system: widget.archivSystem, arch: widget.archivArch);
            if (!eingesetzt) {
              notReplaced.add(o);
              continue;
            }
            _updates.remove(o);
            final neuEintrag = widget.plugins.eintraege.where((x) => x.ordner == o).firstOrNull;
            if (neuEintrag != null) {
              if (widget.plugins.stand(neuEintrag).zustand == PluginZustand.zugestimmt) {
                eingespielt.add(neuEintrag);
              } else {
                fragen.add(o);
              }
            }
            continue;
          }
          final PluginGepruefteInstallation? installiert;
          if (automatisch) {
            installiert = await pluginAutomatischEinspielen(
              widget.plugins,
              pruefung,
              protokoll,
              system: widget.archivSystem,
              arch: widget.archivArch,
              vorEinsetzen: () async => widget.laufende?.pluginBeenden(e),
            );
            if (installiert == null) {
              meldungen.add(
                '„${e.anzeigename}“: Version ${neu.version} ändert die Rechte; bitte selbst aktualisieren.',
              );
              continue;
            }
            // Die Meldung nennt, dass es ohne Klick geschah.
          } else {
            final datei = await pruefung.update.herunterladen(neu, (_, _) {});
            String? vorher;
            try {
              vorher = (await pluginPruefsummeUndVerknuepfungen(Directory(e.pfad))).summe;
            } catch (_) {
              // Ohne Prüfsumme des Stands davor fragt die Zustimmung neu.
            }
            final ergebnis = await pluginArchivUpdateAusfuehren(
              datei,
              e,
              neu.version,
              protokoll,
              pluginsOrdner: zielOrdner,
              system: widget.archivSystem,
              arch: widget.archivArch,
              vorEinsetzen: () async => widget.laufende?.pluginBeenden(e),
            );
            installiert = PluginGepruefteInstallation(vorher: vorher, nachher: ergebnis.pruefsumme);
          }
          _updates.remove(o);
          await widget.plugins.neuLaden(zielOrdner);
          final hinweise = await pluginUpdatesUebernehmen(widget.plugins, {
            o: installiert,
          });
          meldungen.addAll(hinweise.map((h) => h.text));
          final eintrag = widget.plugins.eintraege.where((x) => x.ordner == o).firstOrNull;
          if (eintrag == null) continue;
          if (hinweise.isNotEmpty) {
            eingespielt.add(eintrag);
          } else if (eintrag.ladbar) {
            fragen.add(o);
          }
        } on PluginFehler catch (f) {
          errors.add('Update von „${e.anzeigename}“ nicht möglich: ${f.grund}');
        } on UpdateFehler catch (f) {
          protokoll.eintrag(
            Art.fehler,
            '${pluginUpdateName(e.beschreibung!)}: Installation fehlgeschlagen (${f.meldung})',
          );
          errors.add('Update von „${e.anzeigename}“ nicht möglich: ${f.meldung}');
        } catch (x) {
          protokoll.eintrag(Art.fehler, '${pluginUpdateName(e.beschreibung!)}: Installation fehlgeschlagen (${x.runtimeType})');
          errors.add('Update von „${e.anzeigename}“ nicht möglich (${x.runtimeType}).');
        }
        if (mounted) setState(() {});
      }
      meldungen.addAll(errors);
      if (!mounted) return;
      setState(() => _meldung = meldungen.isEmpty ? null : meldungen.join('\n'));
      for (final o in fragen) {
        final eintrag = widget.plugins.eintraege.where((x) => x.ordner == o).firstOrNull;
        if (eintrag == null || !mounted) continue;
        await _entscheiden(widget.plugins.stand(eintrag), folgen: false);
        eingespielt.add(eintrag);
      }
      await _nachZustimmungen(eingespielt);
    } finally {
      _laeuft.removeAll(zeilen);
      if (mounted) setState(() {});
    }
    // Only now: While something is running, the settings cannot close for the
    // restart of moocp.
    if (errors.isNotEmpty && !automatisch) {
      await _installationsFehler(errors.join('\n'), titel: 'Update nicht installiert');
    }
    final laufende = widget.laufende;
    if (laufende == null) return;
    for (final folder in notReplaced) {
      await _showUpdateFailed(laufende, folder);
    }
  }

  /// Aktiviert die zugestimmten Installationen und gleicht ihre Skills ab.
  Future<void> _nachZustimmungen(List<PluginEintrag> eintraege) async {
    for (final e in eintraege) {
      if (!mounted) return;
      await _neustartAnbieten(e);
    }
  }
}
