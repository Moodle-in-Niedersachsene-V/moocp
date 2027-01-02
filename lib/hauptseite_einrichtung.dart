part of 'hauptseite.dart';

// Profil löschen und die Einrichtung der KI-Werkzeuge (E13), soweit das Hauptfenster sie anstößt.
extension _HauptseiteEinrichtung on _HauptseiteState {
  Future<bool> _profilLoeschenBestaetigen(Profil profil, {required bool letztes}) async {
    if (!mounted) return false;
    final bestaetigt = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('MCP-Profil löschen?'),
        content: Text(
          '„${profil.name}“ (${profil.mcpName}) wird aus moocp entfernt. '
          'Die Moodle-Anmeldung und gespeicherte Anmeldedaten dieses Profils werden gelöscht. '
          'Der Eintrag „${profil.mcpName}“ wird auch aus Claude Code, Codex (ChatGPT-App oder CLI), LM Studio und Antigravity entfernt, '
          'soweit er dort steht.'
          '${letztes ? ' Danach ist moocp wie frisch eingerichtet: ohne Profil, bis Sie eine Moodle-Adresse eintragen.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Profil löschen'),
          ),
        ],
      ),
    );
    return bestaetigt == true && mounted;
  }

  /// Entfernt den Eintrag des gelöschten Profils aus den KI-Werkzeugen. Gibt
  /// zurück, was dort stehen blieb („Werkzeug (Name)"); die Gründe stehen
  /// nicht im Protokoll, denn sie können nur Ausgaben der Programme sein (E11).
  Future<List<String>> _werkzeugEintraegeEntfernen(Profil profil) async {
    try {
      final rest = await profilEintragEntfernen(
        umgebung: EinrichtungsUmgebung(),
        name: profil.mcpName,
        werkzeuge: widget.profilWerkzeuge,
      );
      widget.protokoll.eintrag(
        rest.isEmpty ? Art.info : Art.fehler,
        rest.isEmpty
            ? 'Profil gelöscht: Eintrag in den KI-Werkzeugen entfernt'
            : 'Profil gelöscht: Eintrag in ${rest.length} KI-Werkzeug(en) bleibt stehen',
      );
      return rest;
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Einträge in den KI-Werkzeugen nicht entfernt (${e.runtimeType})',
      );
      return ['alle Werkzeuge (${profil.mcpName})'];
    }
  }

  /// Asks for federal state and school types while there is no answer (E53);
  /// false when the teacher wants to quit instead. A second instance sets up no
  /// AI tools and does not ask.
  Future<bool> _askSchoolSelection() async {
    final e = widget.einstellungen;
    if (zweiteInstanz || e.schoolSelection != null) return true;
    final answer = await showSchoolSelectionDialog(
      context,
      initial: schoolPreselection(EinrichtungsUmgebung(), e.wahlSkills),
      cancelLabel: 'Beenden',
    );
    if (answer == null) return false;
    e.schoolSelection = answer;
    try {
      await e.speichern();
    } catch (x) {
      // Holds for this run; the next start asks again.
      widget.protokoll.eintrag(Art.fehler, 'Bundesland und Schulform nicht gespeichert (${x.runtimeType})');
    }
    return true;
  }

  /// Prüft Verbindung und Skills (einrichtung.dart). Beim Start erscheint der
  /// Dialog nur, wenn etwas nicht passt, über den Knopf in der Titelzeile
  /// immer ([immer]); ohne Einrichtung läuft die App nicht
  /// (einrichtung_dialog.dart). Liefert, ob die App eingerichtet ist.
  Future<bool> _einrichtungPruefen({bool immer = false}) async {
    if (zweiteInstanz) {
      widget.protokoll.eintrag(Art.info, 'Testinstanz: KI-Werkzeuge werden nicht eingerichtet');
      return true;
    }
    // Answered at the start already; a test profile bound for the live test
    // gets the question here, after it has logged in (_starten).
    if (!await _askSchoolSelection()) {
      await _beenden();
      return false;
    }
    if (!mounted) return false;
    Einrichtungsstand? stand;
    try {
      stand = await _einrichtungsstand();
    } catch (e, st) {
      widget.protokoll.eintrag(
        Art.fehler,
        'KI-Werkzeuge einrichten: Prüfung fehlgeschlagen: ${fehlerBeschreibung(e, st)}',
      );
    }
    if (!mounted) return false;
    // Wer Claude Code benutzt, dessen Programmdatei aber nicht gefunden wird:
    // Wo gesucht und was verworfen wurde, zeigt eine geänderte Ablage von
    // Claude Desktop ohne Diagnoseskript.
    for (final w in stand?.werkzeuge ?? const <Werkzeugstand>[]) {
      final k = w.werkzeug;
      if (k is ClaudeCode && !k.bedienbar && k.suchbericht.isNotEmpty) {
        widget.protokoll.eintrag(
          Art.info,
          'Claude Code: ${Platform.isWindows ? 'claude.exe' : 'claude'} nicht gefunden; ${k.suchbericht.join('; ')}',
        );
      }
    }
    // Ein Skill-Paket eines Plugins, das sich nicht installieren lässt, hält
    // nichts auf; das Protokoll nennt Plugin und Grund, der Dialog auch.
    for (final f in stand?.skillFehler ?? const <String>[]) {
      widget.protokoll.eintrag(Art.fehler, 'KI-Werkzeuge einrichten: $f');
    }
    if (!immer && stand != null && !stand.brauchtEtwas) {
      widget.protokoll.eintrag(
        Art.info,
        'KI-Werkzeuge einrichten: Verbindung und Skills aktuell',
      );
      await _skillFehlerGesehenMerken();
      return true;
    }
    final bereit = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EinrichtungDialog(
        stand: stand,
        pruefen: _einrichtungsstand,
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
      ),
    );
    if (bereit != true) {
      await _beenden();
      return false;
    }
    await _skillFehlerGesehenMerken();
    return true;
  }


  /// Merkt sich, welche unbrauchbaren Skill-Pakete die Lehrkraft gesehen hat:
  /// genau die der letzten Prüfung. So öffnet derselbe Hinweis den Dialog
  /// beim nächsten Start nicht wieder; ein neuer oder geänderter schon, und
  /// einer, der verschwunden war und wiederkommt, auch.
  Future<void> _skillFehlerGesehenMerken() async {
    final e = widget.einstellungen;
    final neu = _skillFehlerStand;
    if (neu.length == e.skillFehlerGesehen.length &&
        neu.containsAll(e.skillFehlerGesehen)) {
      return;
    }
    final alt = e.skillFehlerGesehen;
    e.skillFehlerGesehen = {...neu};
    try {
      await e.speichern();
    } catch (x) {
      // Gilt für diesen Lauf; der nächste Start zeigt den Hinweis noch einmal.
      e.skillFehlerGesehen = alt;
      widget.protokoll.eintrag(
        Art.fehler,
        'Gesehene Hinweise zu Skills nicht gespeichert (${x.runtimeType})',
      );
    }
  }

  Future<bool> _pluginSkillsSynchronisieren() async {
    if (zweiteInstanz) return true;
    try {
      return await ausgewaehltePluginSkillsSynchronisieren(
        pruefen: _einrichtungsstand,
        gemerkt: widget.einstellungen.pluginSkillOrdner,
      );
    } catch (x) {
      widget.protokoll.eintrag(Art.fehler, 'Plugin-Skills nicht synchronisiert (${x.runtimeType})');
      return false;
    }
  }

  /// Die Prüfung der Einrichtung, mit den Skills der App und denen der
  /// Plugins, denen zugestimmt ist (plugin/skills.dart). Danach hält sie fest,
  /// welche Plugin-Skills die App installiert hat (pluginSkillsGemerkt), damit
  /// sie sie entfernen kann, wenn das Plugin fort ist, und bei der
  /// Deinstallation.
  Future<Einrichtungsstand> _einrichtungsstand() async {
    // Alle Instanzprofile, auch die noch nie angemeldeten.
    final profile = [for (final pr in _alleProfile) Einrichtungsprofil(pr.name, pr.mcpName)];
    if (widget.einrichtungsstand != null) return widget.einrichtungsstand!(profile);
    final e = widget.einstellungen;
    final app = await mitgelieferteSkillPakete();
    final appNamen = {for (final s in app) s.name};
    // Das Ja zum Entwicklungs-Plugin zählt für die Einrichtung als Zustimmung
    // (plugin/skills.dart); ohne Ja oder ohne Parameter bringt es keine Skills.
    final entwicklung = _entwicklung;
    final plugins = await pluginSkillsLesen(
      _plugins,
      appNamen: appNamen,
      selection: e.schoolSelection,
      entwicklung: entwicklung == null
          ? null
          : (
              ordner: entwicklung.ordner,
              beschreibung: entwicklung.beschreibung,
            ),
    );
    final umgebung = EinrichtungsUmgebung();
    final stand = await einrichtungPruefen(
      umgebung: umgebung,
      profile: profile,
      skills: [...app, ...plugins.pakete],
      selection: e.schoolSelection,
      abgewaehlt: e.werkzeugeAbgewaehlt,
      verwaist: verwaisteSkills(
        skillNamen(e.pluginSkillOrdner),
        plugins,
        appNamen,
      ),
      pluginSkills: e.pluginSkillOrdner,
      fremd: e.fremdeSkillOrdner,
      gesehen: e.skillFehlerGesehen,
      skillFehler: plugins.fehler,
      skillFehlerNeu: !e.skillFehlerGesehen.containsAll(plugins.fehlerStand),
    );
    _skillFehlerStand = {...plugins.fehlerStand, ...stand.konfliktStand};
    // Fremde Ordner gleichen Namens bleiben fremd, auch wenn moocp den Skill
    // inzwischen in einem anderen Werkzeug installiert hat (einrichtung.dart).
    if (stand.fremdeOrdner.length != e.fremdeSkillOrdner.length ||
        !stand.fremdeOrdner.containsAll(e.fremdeSkillOrdner)) {
      final alt = e.fremdeSkillOrdner;
      e.fremdeSkillOrdner = stand.fremdeOrdner;
      try {
        await e.speichern();
      } catch (x) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Fremde Skill-Ordner nicht gemerkt (${x.runtimeType})',
        );
        e.fremdeSkillOrdner = alt.union(stand.fremdeOrdner);
      }
    }
    // Je Werkzeug gemerkt.
    final gemerkt = pluginSkillsGemerkt(
      gemerkt: e.pluginSkillOrdner,
      stand: stand,
      werkzeuge: alleWerkzeuge(umgebung),
    );
    if (gemerkt.length != e.pluginSkillOrdner.length ||
        !gemerkt.containsAll(e.pluginSkillOrdner)) {
      final alt = e.pluginSkillOrdner;
      e.pluginSkillOrdner = gemerkt;
      try {
        await e.speichern();
      } catch (x) {
        // Bleibt für diesen Lauf gemerkt; der nächste Start versucht es wieder.
        widget.protokoll.eintrag(
          Art.fehler,
          'Skills der Plugins nicht gemerkt (${x.runtimeType})',
        );
        e.pluginSkillOrdner = alt.union(gemerkt);
      }
    }
    return stand;
  }
}
