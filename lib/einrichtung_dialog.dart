// Der Dialog „KI-Werkzeuge einrichten": zeigt je gefundenem KI-Werkzeug, was
// an Verbindung und Skills nicht zu dieser App passt, und schreibt erst nach
// dem Klick auf „Installieren". Zwei Schritte, damit jeder ohne Scrollen ins
// Fenster passt: erst die KI-Werkzeuge mit den Verbindungen, dann die Skills
// (auch die der Plugins). Ein Klick richtet alle Instanzprofile ein: die
// Skills einmal je Werkzeug, den MCP-Eintrag je Profil. Scheitert ein Profil,
// laufen die übrigen weiter, und der Fehler steht bei ihm.
//
// Die App läuft nur, wenn mindestens ein Werkzeug eingerichtet ist. Wer das
// nicht kann oder will, beendet sie hier; einen Zustand „die App läuft, aber
// kein KI-Werkzeug kann mit ihr arbeiten" gibt es nicht. Darum kein
// „Abbrechen", und nach einem Fehler „Nochmal versuchen" statt weiter. Ein
// Skill, der nicht zur App passt, ruft Werkzeuge falsch auf. Haken gibt es
// bei den Werkzeugen und bei den wählbaren Skills (Einrichtungsstand.wahlSkills,
// einrichtung.dart); was gewählt ist, wird streng geprüft, was abgewählt
// ist, entfernt „Installieren". Die Skills der Plugins, denen zugestimmt ist,
// stehen hier wie die eigenen (plugin/skills.dart); die eines abgelehnten
// oder entfernten Plugins entfernt „Installieren", und ein Skill-Paket, das
// sich nicht installieren lässt, nennt der Dialog nur. Ein solches Paket
// öffnet ihn beim Start, einmal je Stand; steht sonst alles, schließt ihn
// „Weiter".
//
// Die App öffnet den Dialog beim Start, wenn etwas nicht passt. Derselbe
// Inhalt steht in den Einstellungen unter „KI-Werkzeuge“ ([EinrichtungDialog.embedded]);
// dort ohne „Beenden“ und ohne ein abschließendes „Weiter“: Wer die Einstellungen ohne eingerichtetes
// Werkzeug schließt, bekommt diesen Dialog wie beim Start.
//
// Rückgabe: true, wenn mindestens ein Werkzeug eingerichtet ist; sonst
// beendet der Aufrufer die App.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'einrichtung.dart';
import 'einstellungen.dart';
import 'log.dart';
import 'protokoll.dart';

class EinrichtungDialog extends StatefulWidget {
  const EinrichtungDialog({
    required this.stand,
    required this.pruefen,
    required this.einstellungen,
    required this.protokoll,
    this.embedded = false,
    this.onChecked,
    this.onBusy,
    this.onChecking,
    super.key,
  });

  /// Stand der Prüfung beim Start; null, wenn sie fehlgeschlagen ist. Shown
  /// [embedded], null means the first check is still to come: the panel runs
  /// it itself.
  final Einrichtungsstand? stand;

  /// Dieselbe Prüfung wie beim Start, für „Nochmal prüfen" und nach dem
  /// Installieren.
  final Future<Einrichtungsstand> Function() pruefen;

  final Einstellungen einstellungen;
  final Protokoll protokoll;

  /// Inside the settings instead of a dialog: no title, no „Beenden“ and no
  /// closing „Weiter“, only the steps, „Nochmal prüfen“ and
  /// „Installieren“/„Aktualisieren“. The
  /// latter stays off while no tool is ticked, so the panel never removes the
  /// last set-up tool on its own (E13).
  final bool embedded;

  /// Embedded only: called after every check with its result (null: the check
  /// failed), so the settings know whether a tool is set up when they close.
  final ValueChanged<Einrichtungsstand?>? onChecked;

  /// Embedded only: true while „Installieren“ writes into the tools, so the
  /// settings neither close nor change the category meanwhile.
  final ValueChanged<bool>? onBusy;

  /// Embedded: called when a check starts, with a future that completes after
  /// [onChecked] has had its result. The settings wait for it before closing.
  final ValueChanged<Future<void>>? onChecking;

  @override
  State<EinrichtungDialog> createState() => _EinrichtungDialogState();
}

/// Schließt den Dialog im zweiten Schritt, ohne zu installieren.
const _ohneInstallieren = 'Ohne Installieren weiter';

class _EinrichtungDialogState extends State<EinrichtungDialog> {
  late Einrichtungsstand? _s = widget.stand;
  bool _laeuft = false;

  /// Ob in diesem Dialog etwas installiert wurde: Dann braucht es eine neue
  /// Sitzung im KI-Werkzeug.
  bool _installiert = false;

  /// Ergebnis je Zeile nach dem letzten Installieren; steht dort statt des
  /// Stands. Schlüssel: `<werkzeug>/verbindung/<MCP-Name>` und
  /// `<werkzeug>/skills`.
  Map<String, String> _ergebnis = {};

  /// Der gezeigte Schritt: 0 KI-Werkzeuge, 1 Skills und Plugins. Fehlt nur
  /// etwas an den Skills, beginnt der Dialog dort.
  late int _schritt = _nurSkills ? 1 : 0;

  /// Die Verbindungen stimmen, gebraucht wird der Dialog trotzdem.
  bool get _nurSkills {
    final s = _s;
    return s != null &&
        s.brauchtEtwas &&
        s.werkzeuge.any((w) => w.gewaehlt) &&
        s.werkzeuge.every((w) => w.gewaehlt ? w.verbunden : !w.eingetragen);
  }

  /// Alles erledigt: Nur noch „Weiter". Ein unbrauchbares Skill-Paket eines
  /// Plugins öffnet den Dialog zwar beim Start, hält aber nichts auf: Steht
  /// sonst alles, bleibt es bei „Weiter".
  bool get _fertig => _s != null && !_s!.brauchtEinrichtung;

  /// Mindestens ein Werkzeug ist eingerichtet: Die App kann laufen, auch
  /// wenn bei einem anderen noch etwas fehlt -- eines genügt.
  bool get _bereit => _s != null && _s!.bereit;

  @override
  void initState() {
    super.initState();
    if (widget.embedded && _s == null) {
      _laeuft = true;
      _erstePruefung();
    }
  }

  Future<void> _erstePruefung() async {
    final neu = await _neuPruefen();
    if (!mounted) return;
    setState(() {
      _s = neu;
      _laeuft = false;
    });
  }

  /// Whether at least one tool is ticked; without one, „Installieren“ would
  /// remove every connection.
  bool get _einesGewaehlt => _s != null && _s!.werkzeuge.any((w) => w.gewaehlt);

  void _protokoll(Art art, String text) => widget.protokoll.eintrag(art, 'KI-Werkzeuge einrichten: $text');

  Future<Einrichtungsstand?> _neuPruefen() {
    final pruefung = _pruefen();
    widget.onChecking?.call(pruefung);
    return pruefung;
  }

  /// [onChecked] gets the result even when the panel is gone by then (the
  /// teacher switched to another category): the settings must know it.
  Future<Einrichtungsstand?> _pruefen() async {
    Einrichtungsstand? neu;
    try {
      neu = await widget.pruefen();
    } catch (x, st) {
      _protokoll(Art.fehler, 'Prüfung fehlgeschlagen: ${fehlerBeschreibung(x, st)}');
    }
    widget.onChecked?.call(neu);
    return neu;
  }

  Future<void> _nochmalPruefen() async {
    setState(() => _laeuft = true);
    final neu = await _neuPruefen();
    if (!mounted) return;
    setState(() {
      _s = neu;
      _ergebnis = {};
      _laeuft = false;
    });
  }

  Future<void> _speichern() async {
    try {
      await widget.einstellungen.speichern();
    } catch (x, st) {
      _protokoll(Art.fehler, 'Wahl nicht gespeichert: ${fehlerBeschreibung(x, st)}');
    }
  }

  /// Haken bei einem wählbaren Skill: gleich speichern und neu prüfen, damit
  /// die Zeilen zeigen, was „Installieren" jetzt tun würde.
  Future<void> _skillWaehlen(String name, bool an) async {
    final neu = {...?_s?.gewaehlt};
    an ? neu.add(name) : neu.remove(name);
    widget.einstellungen.wahlSkills = neu;
    await _speichern();
    await _nochmalPruefen();
  }

  /// Haken bei einem Werkzeug, ebenso.
  Future<void> _werkzeugWaehlen(String id, bool an) async {
    final e = widget.einstellungen;
    final neu = {...e.werkzeugeAbgewaehlt};
    an ? neu.remove(id) : neu.add(id);
    e.werkzeugeAbgewaehlt = neu;
    await _speichern();
    await _nochmalPruefen();
  }

  Future<void> _installieren() async {
    widget.onBusy?.call(true);
    try {
      await _installierenOhneMeldung();
    } finally {
      widget.onBusy?.call(false);
    }
  }

  Future<void> _installierenOhneMeldung() async {
    final s = _s!;
    setState(() => _laeuft = true);
    final fehler = <String, String>{};
    final geblieben = <String, List<String>>{};

    for (final ws in s.werkzeuge) {
      if (!ws.brauchtEtwas) continue;
      final w = ws.werkzeug;
      final soll = ws.gewaehlt;
      // Die Verbindung je Profil: eintragen, wenn gewählt, sonst austragen --
      // beides nur, wenn das Werkzeug es zulässt (Claude Code ohne claude.exe
      // nicht). Was bei einem Profil scheitert, hält die anderen nicht auf.
      for (final v in ws.verbindungen) {
        final noetig = soll
            ? w.bedienbar && v.verbindung != Verbindung.aktuell
            : ws.austragbar && v.verbindung != Verbindung.fehlt;
        if (!noetig) continue;
        final schluessel = _verbindungSchluessel(w, v.profil);
        try {
          final f = soll
              ? await w.eintragen(name: v.profil.mcpName)
              : await w.austragen(name: v.profil.mcpName);
          if (f != null) fehler[schluessel] = f;
        } catch (x, st) {
          fehler[schluessel] = 'Fehler (${x.runtimeType})';
          _protokoll(Art.fehler, '${w.name}, Verbindung ${v.profil.mcpName}: ${fehlerBeschreibung(x, st)}');
        }
      }
      final rest = <String>[];
      for (final paket in ws.skills) {
        if (ws.stand[paket.name]!.aktuell) continue;
        try {
          rest.addAll(skillInstallieren(paket, Directory(p.join(w.skillOrdner.path, paket.name))));
        } catch (x, st) {
          fehler['${w.id}/skills'] = 'Skill ${paket.name}: Fehler (${x.runtimeType})';
          _protokoll(Art.fehler, '${w.name}, Skill ${paket.name}: ${fehlerBeschreibung(x, st)}');
        }
      }
      for (final name in ws.entfernen) {
        try {
          rest.addAll(skillEntfernen(Directory(p.join(w.skillOrdner.path, name))).map((f) => '$name/$f'));
        } catch (x, st) {
          fehler['${w.id}/skills'] = 'Skill $name entfernen: Fehler (${x.runtimeType})';
          _protokoll(Art.fehler, '${w.name}, Skill $name entfernen: ${fehlerBeschreibung(x, st)}');
        }
      }
      geblieben[w.id] = rest;
    }

    // Ob es angekommen ist, sagt dieselbe Prüfung wie beim Start, nicht der
    // Rückgabewert eines Programms oder Schreibvorgangs.
    final neu = await _neuPruefen();
    final ergebnis = <String, String>{};
    if (neu != null) {
      for (final vorher in s.werkzeuge) {
        if (!vorher.brauchtEtwas) continue;
        final w = vorher.werkzeug;
        final jetzt = neu.werkzeuge.where((x) => x.werkzeug.id == w.id).firstOrNull;
        if (jetzt == null) continue;
        final verbindungSoll = vorher.gewaehlt ? Verbindung.aktuell : Verbindung.fehlt;
        for (final v in vorher.verbindungen) {
          // Nur, was die App versucht hat; was von Hand geht, steht als Hinweis
          // in der Zeile.
          if (v.verbindung == verbindungSoll || !(vorher.gewaehlt ? w.bedienbar : vorher.austragbar)) continue;
          final nachher = jetzt.verbindungen.where((x) => x.profil.mcpName == v.profil.mcpName).firstOrNull;
          if (nachher == null) continue;
          final vk = _verbindungSchluessel(w, v.profil);
          final wo = '${w.name}${s.profile.length > 1 ? ', ${v.profil.anzeige}' : ''}: Verbindung';
          if (nachher.verbindung == verbindungSoll) {
            ergebnis[vk] = vorher.gewaehlt ? 'eingetragen' : 'ausgetragen';
            _protokoll(Art.info, '$wo ${ergebnis[vk]}');
          } else {
            final f = fehler[vk] ?? w.hindernis;
            ergebnis[vk] = 'nicht angekommen${f == null ? '' : ' ($f)'}';
            _protokoll(Art.fehler, '$wo ${ergebnis[vk]}');
          }
        }
        final sk = '${w.id}/skills';
        final skillsVorher = vorher.skills.any((x) => !vorher.stand[x.name]!.aktuell) || vorher.entfernen.isNotEmpty;
        if (skillsVorher) {
          final offen = [
            for (final x in jetzt.skills)
              if (!jetzt.stand[x.name]!.aktuell) x.name,
            ...jetzt.entfernen,
          ];
          if (offen.isEmpty) {
            // Was geschehen ist, nicht nur „erledigt": Vorher stand in der
            // Zeile, was fehlt, abweicht oder weg soll; danach steht dort,
            // was daraus geworden ist.
            final neuDa = [
              for (final x in vorher.skills)
                if (vorher.stand[x.name]!.ordnerFehlt) x.name,
            ];
            final erneuert = [
              for (final x in vorher.skills)
                if (!vorher.stand[x.name]!.aktuell && !vorher.stand[x.name]!.ordnerFehlt) x.name,
            ];
            final getan = [
              if (neuDa.isNotEmpty) 'installiert: ${neuDa.join(', ')}',
              if (erneuert.isNotEmpty) 'aktualisiert: ${erneuert.join(', ')}',
              if (vorher.entfernen.isNotEmpty) 'entfernt: ${vorher.entfernen.join(', ')}',
            ];
            ergebnis[sk] = getan.isEmpty ? 'erledigt' : 'erledigt – ${getan.join('; ')}';
            _protokoll(Art.info, '${w.name}: Skills ${ergebnis[sk]}');
          } else {
            final weg = geblieben[w.id] ?? const <String>[];
            ergebnis[sk] = fehler[sk] ??
                'weicht noch ab: ${offen.join(', ')}${weg.isEmpty ? '' : '; nicht entfernbar: ${weg.join(', ')}'}';
            _protokoll(Art.fehler, '${w.name}: Skills ${ergebnis[sk]}');
          }
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _s = neu;
      _ergebnis = ergebnis;
      _installiert = true;
      _laeuft = false;
    });
  }

  String _verbindungSchluessel(KiWerkzeug w, Einrichtungsprofil profil) => '${w.id}/verbindung/${profil.mcpName}';

  String _verbindungText(Werkzeugstand ws, Profilverbindung v) {
    if (!ws.gewaehlt) {
      if (v.verbindung == Verbindung.fehlt) return 'nicht eingetragen';
      if (ws.austragbar) return 'wird ausgetragen';
      return 'eingetragen, lässt sich nicht austragen';
    }
    return ws.werkzeug.verbindungText(v.verbindung, kanalUmstellen: v.kanalUmstellen);
  }

  /// Die Zeilen zur Verbindung eines Werkzeugs: Profile mit demselben Stand
  /// stehen zusammen in einer, so bleibt es auch bei mehreren Profilen kurz.
  List<_Status> _verbindungen(Werkzeugstand ws) {
    final gruppen = <(String, bool, bool, bool), List<String>>{};
    for (final v in ws.verbindungen) {
      final schluessel = _verbindungSchluessel(ws.werkzeug, v.profil);
      final aktuell = v.verbindung == (ws.gewaehlt ? Verbindung.aktuell : Verbindung.fehlt);
      final gescheitert = !aktuell && _ergebnis.containsKey(schluessel);
      final ergebnis = _ergebnis[schluessel];
      gruppen
          .putIfAbsent((ergebnis ?? _verbindungText(ws, v), aktuell, gescheitert, ergebnis != null), () => [])
          .add(v.profil.anzeige);
    }
    return [
      for (final MapEntry(key: (text, aktuell, gescheitert, neu), value: profile) in gruppen.entries)
        _Status(
          vorne: (_s?.profile.length ?? 0) > 1 ? '${profile.join(', ')}:' : 'Verbindung:',
          text: text,
          aktuell: aktuell,
          gescheitert: gescheitert,
          ergebnis: neu,
        ),
    ];
  }

  /// Ein Satz für alle Skills eines Werkzeugs: welche fehlen, welche
  /// veraltet sind, welche wegkommen. Je Skill eine Zeile wäre bei drei
  /// Werkzeugen ein Dutzend Zeilen, die alle dasselbe sagen.
  String _skillText(Werkzeugstand ws) {
    final fehlen = [for (final x in ws.skills) if (ws.stand[x.name]!.ordnerFehlt) x.name];
    final alt = [for (final x in ws.skills) if (!ws.stand[x.name]!.ordnerFehlt && !ws.stand[x.name]!.aktuell) x.name];
    final teile = [
      if (fehlen.isNotEmpty) 'nicht installiert: ${fehlen.join(', ')}',
      if (alt.isNotEmpty) 'müssen aktualisiert werden: ${alt.join(', ')}',
      if (ws.entfernen.isNotEmpty) 'werden entfernt: ${ws.entfernen.join(', ')}',
    ];
    if (teile.isNotEmpty) return teile.join('; ');
    if (!ws.gewaehlt) return 'keine installiert';
    return 'aktuell';
  }

  bool _skillsAktuell(Werkzeugstand ws) => ws.skills.every((x) => ws.stand[x.name]!.aktuell) && ws.entfernen.isEmpty;

  /// Schritt 1: Haken mit Name und wohin die Inhalte gehen, darunter die
  /// Verbindung.
  List<Widget> _werkzeug(Werkzeugstand ws) {
    final w = ws.werkzeug;
    return [
      CheckboxListTile(
        dense: true,
        visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: ws.gewaehlt,
        onChanged: _laeuft ? null : (v) => _werkzeugWaehlen(w.id, v ?? false),
        title: Text(w.name, style: Theme.of(context).textTheme.titleSmall),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ws.gewaehlt ? w.datenziel : '${w.datenziel} -- nicht gewählt'),
          Text(w.wirkt),
        ]),
      ),
      for (final zeile in _verbindungen(ws)) Padding(padding: const EdgeInsets.only(left: 40), child: zeile),
      if (ws.brauchtEtwas && w.hindernis != null)
        Padding(padding: const EdgeInsets.only(left: 40), child: _hinweis(w.hindernis!)),
      if (w.hinweis != null) Padding(padding: const EdgeInsets.only(left: 40), child: _hinweis(w.hinweis!)),
    ];
  }

  /// Schritt 2: je Werkzeug eine Zeile für seine Skills, dazu, was das letzte
  /// Installieren an den Verbindungen getan hat oder nicht -- geklickt wird
  /// hier.
  List<Widget> _skills(Werkzeugstand ws) {
    final aktuell = _skillsAktuell(ws);
    final schluessel = '${ws.werkzeug.id}/skills';
    return [
      _Status(
        vorne: '${ws.werkzeug.name}:',
        text: _ergebnis[schluessel] ?? _skillText(ws),
        aktuell: aktuell,
        gescheitert: !aktuell && _ergebnis.containsKey(schluessel),
      ),
      for (final zeile in _verbindungen(ws))
        if (zeile.ergebnis) Padding(padding: const EdgeInsets.only(left: 26), child: zeile),
    ];
  }

  /// Ein wählbarer Skill: Haken, darunter wofür er ist. Die Wahl gilt für
  /// alle Werkzeuge -- einen Skill nur in einem zu wollen, ergibt keinen Sinn.
  Widget _wahlZeile(Einrichtungsstand s, SkillPaket paket) {
    final name = paket.name;
    return CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: s.gewaehlt.contains(name),
      onChanged: _laeuft ? null : (v) => _skillWaehlen(name, v ?? false),
      title: Text(paket.plugin == null ? 'Skill $name' : 'Skill $name (Plugin „${paket.plugin}“)'),
      subtitle: Text(s.wahlSkills[name]!),
    );
  }

  Widget _hinweis(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      );

  String get _schluss {
    final s = _s;
    if (widget.embedded) return _schlussEingebettet(s);
    if (s != null && s.werkzeuge.isEmpty) {
      return 'Kein KI-Werkzeug gefunden. Ohne eines kann niemand mit dieser App arbeiten. '
          '„Beenden" schließt die App.';
    }
    if (!_fertig) {
      if (_bereit && _schritt == 0) return 'Noch nicht alles erledigt. Weiter geht es im nächsten Schritt.';
      return _bereit
          ? 'Noch nicht alles erledigt. Mit „$_ohneInstallieren" arbeitet die App mit dem, was eingerichtet ist; '
              'den Rest holen Sie später über die Einstellungen nach.'
          : 'Ohne ein eingerichtetes KI-Werkzeug kann niemand mit dieser App arbeiten. „Beenden" schließt die App.';
    }
    if (_installiert) return 'Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.';
    return s != null && s.skillFehler.isNotEmpty
        ? 'Verbindung und Skills sind aktuell. Die oben genannten Skills von Plugins fehlen; '
            'mit „Weiter" arbeitet die App ohne sie.'
        : 'Verbindung und Skills sind aktuell.';
  }

  /// The closing line inside the settings: the same facts without „Beenden“
  /// and „Weiter“, which only the dialog has.
  String _schlussEingebettet(Einrichtungsstand? s) {
    if (s == null) return _laeuft ? 'Prüfe Verbindung und Skills …' : 'Die Prüfung ist fehlgeschlagen.';
    if (s.werkzeuge.isEmpty) return 'Kein KI-Werkzeug gefunden. Ohne eines kann niemand mit dieser App arbeiten.';
    if (!_einesGewaehlt) return 'Mindestens ein KI-Werkzeug muss eingerichtet bleiben. Setzen Sie bei einem den Haken.';
    if (!_fertig) {
      return _bereit
          ? 'Noch nicht alles erledigt. Die App arbeitet mit dem, was eingerichtet ist.'
          : 'Ohne ein eingerichtetes KI-Werkzeug kann niemand mit dieser App arbeiten. Schließen Sie die '
              'Einstellungen so, fragt die App wie beim Start.';
    }
    if (_installiert) return 'Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.';
    return s.skillFehler.isNotEmpty
        ? 'Verbindung und Skills sind aktuell. Die oben genannten Skills von Plugins fehlen; die App arbeitet ohne sie.'
        : 'Verbindung und Skills sind aktuell.';
  }

  /// Ob es die zwei Schritte gibt: Ohne gefundenes Werkzeug ist nichts zu
  /// wählen.
  bool get _zweiSchritte => _s != null && _s!.werkzeuge.isNotEmpty;

  void _schrittWaehlen(int schritt) => setState(() => _schritt = schritt);

  Widget _zurueck() => TextButton(
        key: const Key('einrichtung-zurueck'),
        onPressed: _laeuft ? null : () => _schrittWaehlen(0),
        child: const Text('Zurück'),
      );

  Widget _weiterZumZweiten() => FilledButton(
        key: const Key('einrichtung-weiter'),
        onPressed: _laeuft ? null : () => _schrittWaehlen(1),
        child: const Text('Weiter'),
      );

  /// „Installieren“; steht schon etwas von der App in einem KI-Werkzeug,
  /// „Aktualisieren“; nach einem Fehlschlag „Nochmal versuchen“.
  String _installierenText(Einrichtungsstand? s) {
    if (_ergebnis.isNotEmpty && !_fertig) return 'Nochmal versuchen';
    return s != null && s.schonEingerichtet ? 'Aktualisieren' : 'Installieren';
  }

  /// The buttons inside the settings: the steps, always „Nochmal prüfen“, and
  /// „Installieren“/„Aktualisieren“ only when it has something to do and a
  /// tool is ticked.
  List<Widget> _knoepfeEingebettet(Einrichtungsstand? s) {
    final einrichtbar = s != null && s.einrichtbar && _einesGewaehlt;
    final pruefen =
        OutlinedButton(onPressed: _laeuft ? null : _nochmalPruefen, child: const Text('Nochmal prüfen'));
    if (!_zweiSchritte) return [pruefen];
    if (_schritt == 0) return [pruefen, _weiterZumZweiten()];
    return [
      _zurueck(),
      pruefen,
      FilledButton(
        key: const Key('einrichtung-installieren'),
        onPressed: _laeuft || !einrichtbar ? null : _installieren,
        child: Text(_installierenText(s)),
      ),
    ];
  }

  /// Die Knöpfe des Dialogs. „Weiter“ führt vom ersten zum zweiten Schritt. Aus
  /// dem Dialog führt von dort, wenn die App laufen kann, [_ohneInstallieren];
  /// ist alles erledigt, wieder „Weiter“.
  List<Widget> _knoepfeDialog(Einrichtungsstand? s) {
    final beenden =
        TextButton(onPressed: _laeuft ? null : () => Navigator.pop(context, false), child: const Text('Beenden'));
    if (!_zweiSchritte) {
      return [beenden, FilledButton(onPressed: _laeuft ? null : _nochmalPruefen, child: const Text('Nochmal prüfen'))];
    }
    final einrichtbar = s != null && s.einrichtbar;
    void schliessen() => Navigator.pop(context, true);
    if (_schritt == 0) {
      return [
        if (!_fertig) beenden,
        if (!_fertig && !einrichtbar)
          OutlinedButton(onPressed: _laeuft ? null : _nochmalPruefen, child: const Text('Nochmal prüfen')),
        _weiterZumZweiten(),
      ];
    }
    if (_fertig) return [_zurueck(), FilledButton(onPressed: schliessen, child: const Text('Weiter'))];
    return [
      beenden,
      _zurueck(),
      if (_bereit) OutlinedButton(onPressed: _laeuft ? null : schliessen, child: const Text(_ohneInstallieren)),
      FilledButton(
        key: const Key('einrichtung-installieren'),
        onPressed: _laeuft ? null : (einrichtbar ? _installieren : _nochmalPruefen),
        child: Text(einrichtbar ? _installierenText(s) : 'Nochmal prüfen'),
      ),
    ];
  }

  List<Widget> _ersterSchritt(Einrichtungsstand s) => [
        Text(s.profile.length > 1
            ? 'Jedes Werkzeug mit Haken bekommt die Verbindung zur App für alle Moodle-Profile: '
                '${s.profile.map((x) => x.anzeige).join(', ')}. Eines genügt.'
            : 'Jedes Werkzeug mit Haken bekommt die Verbindung zur App; eines genügt.'),
        for (final ws in s.werkzeuge) ..._werkzeug(ws),
      ];

  List<Widget> _zweiterSchritt(Einrichtungsstand s) {
    final namen = s.werkzeuge.any((w) => w.gewaehlt) ? s.gewollt.map((x) => x.name).join(', ') : '';
    final wahl = [
      for (final paket in s.skills)
        if (s.wahlSkills.containsKey(paket.name)) paket,
    ];
    return [
      const Text('Jedes Werkzeug mit Haken bekommt die Skills in der Version, die zu dieser App gehört.'),
      const SizedBox(height: 8),
      Text(namen.isEmpty ? 'Skills' : 'Skills ($namen)', style: Theme.of(context).textTheme.titleSmall),
      for (final ws in s.werkzeuge) ..._skills(ws),
      // Das Wählbare für sich, damit es nicht wie ein Pflichtteil aussieht.
      if (wahl.isNotEmpty) ...[
        const Divider(height: 16),
        Text('Wählbare Skills', style: Theme.of(context).textTheme.titleSmall),
        for (final paket in wahl) _wahlZeile(s, paket),
      ],
      // Skills von Plugins, die nicht installiert werden: Sie halten nichts
      // auf, die Lehrkraft soll aber wissen, dass sie fehlen.
      for (final f in s.skillFehler) _hinweis(f),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final inhalt = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (s != null && _zweiSchritte) ...[
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('1 · KI-Werkzeuge')),
            ButtonSegment(value: 1, label: Text('2 · Skills und Plugins')),
          ],
          selected: {_schritt},
          showSelectedIcon: false,
          onSelectionChanged: _laeuft ? null : (wahl) => _schrittWaehlen(wahl.single),
        ),
        const SizedBox(height: 8),
        ...(_schritt == 0 ? _ersterSchritt(s) : _zweiterSchritt(s)),
      ] else if (s != null)
        _hinweis('Gesucht wurde nach Claude Code (auch in Claude Desktop), Codex (ChatGPT-App oder CLI), LM Studio '
            'und Antigravity. Eines davon installieren und einmal starten, danach „Nochmal prüfen".'),
      if (s == null && !_laeuft) _hinweis('Die Prüfung ist fehlgeschlagen; Einzelheiten stehen im Protokoll.'),
      if (_laeuft) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(_schluss, style: Theme.of(context).textTheme.titleSmall),
      ),
      // Im Abschluss noch einmal, wo es wirkt, damit niemand im normalen Chat
      // nach moocp sucht.
      if (s != null && _fertig && _schritt == 1 && !widget.embedded)
        for (final ws in s.werkzeuge)
          if (ws.gewaehlt) Text('${ws.werkzeug.name}: ${ws.werkzeug.wirkt}'),
      if (widget.embedded)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(spacing: 8, runSpacing: 8, children: _knoepfeEingebettet(s)),
        ),
    ]);
    if (widget.embedded) return inhalt;
    return AlertDialog(
      title: const Text('KI-Werkzeuge einrichten'),
      // Weniger Rand als üblich: Vier Werkzeuge sollen in ein Fenster von 720 Pixeln Höhe passen.
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 8),
      titlePadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      content: SizedBox(
        width: 720,
        // Jeder Schritt passt ins Fenster; gescrollt wird nur, wenn jemand es
        // sehr klein zieht oder Plugins viele Skills mitbringen.
        child: SingleChildScrollView(child: inhalt),
      ),
      actions: _knoepfeDialog(s),
    );
  }
}

/// Eine kompakte Zeile zum Stand: Zeichen, wofür, wie es steht.
class _Status extends StatelessWidget {
  const _Status({
    required this.vorne,
    required this.text,
    required this.aktuell,
    required this.gescheitert,
    this.ergebnis = false,
  });

  final String vorne;
  final String text;
  final bool aktuell;
  final bool gescheitert;

  /// Ob der Text das Ergebnis des letzten Installierens ist.
  final bool ergebnis;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(
          aktuell
              ? Icons.check_circle
              : gescheitert
                  ? Icons.error_outline
                  : Icons.radio_button_unchecked,
          size: 18,
          color: aktuell
              ? Colors.green
              : gescheitert
                  ? thema.colorScheme.error
                  : null,
          semanticLabel: aktuell
              ? 'erledigt'
              : gescheitert
                  ? 'Fehler'
                  : 'offen',
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(spacing: 4, children: [
            Text(vorne, style: thema.textTheme.bodySmall),
            Text(text, style: thema.textTheme.bodySmall),
          ]),
        ),
      ]),
    );
  }
}
