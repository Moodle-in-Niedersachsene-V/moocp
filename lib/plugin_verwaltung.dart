// Die Dialoge und die Liste der Plugins (E35, E42): „Plugin zulassen“ beim
// Start und beim Ändern einer Zustimmung, die Liste „Plugins“ in den
// Einstellungen mit dem Stand je Plugin, „Entwicklungs-Plugin anhängen“ beim
// Start mit `--plugin-entwicklung`, der Problem-Bericht, das Deinstallieren und
// die Wahl einer Archivdatei.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'einstellungen.dart';
import 'file_picker_dialog.dart';
import 'marketplace/liste.dart';
import 'marketplace/marketplace.dart';
import 'marketplace_bereich.dart';
import 'plugin/ablage.dart';
import 'plugin/archiv.dart';
import 'plugin/beschreibung.dart';
import 'plugin/entscheidung.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugin_update.dart';
import 'plugin/plugins.dart';
import 'plugin/pruefsumme.dart';
import 'plugin/zustand.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'update/update.dart';
import 'update/updateliste.dart';
import 'plugin_verwaltung/zustimmung.dart';
export 'plugin_verwaltung/zustimmung.dart';
import 'plugin_verwaltung/entwicklungs_dialog.dart';
export 'plugin_verwaltung/entwicklungs_dialog.dart';
import 'plugin_verwaltung/problem_dialoge.dart';
export 'plugin_verwaltung/problem_dialoge.dart';

part 'plugin_verwaltung/bereich_installieren.dart';
part 'plugin_verwaltung/bereich_ansicht.dart';

/// Ob ein zugestimmtes Plugin erst mit dem nächsten Start von moocp läuft: Es
/// läuft nicht, startet nicht gerade neu und hat keinen Startfehler -- genau
/// dann steht auf der Karte „läuft ab dem nächsten Start“ (#539).
bool pluginWartetAufStart(LaufendePlugins laufende, PluginEintrag e) =>
    !e.ohneProgramm && !laufende.laeuft(e) && !laufende.startetNeu(e) && laufende.startfehler(e) == null;

/// Fragt, ob moocp jetzt neu starten soll, damit ein frisch zugestimmtes
/// Plugin läuft (#539). „Später“ und das Schließen ändern nichts.
Future<bool> pluginNeustartFragen(BuildContext context) async {
  final ja = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('moocp neu starten?'),
      content: const SizedBox(
        width: 460,
        child: Text('Das Plugin wird erst nach einem Neustart von moocp aktiv. Jetzt neu starten?'),
      ),
      actions: [
        TextButton(
          key: const Key('plugin-neustart-spaeter'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Später'),
        ),
        FilledButton(
          key: const Key('plugin-neustart-jetzt'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Jetzt neu starten'),
        ),
      ],
    ),
  );
  return ja == true;
}

/// Die Kategorie „Plugins“ der Einstellungen: je gefundenem Plugin der Stand,
/// gemeldeter Zustand (E42), Profile (wenn es mehrere gibt, E32) und nach
/// einem Ausfall der Knopf „Neu starten“. Die Zustimmung ändern führt in
/// denselben Dialog wie beim Start; ein Profil ein- oder ausschalten braucht
/// keine neue Zustimmung und gilt für Aufrufe gleich, in der Werkzeugliste
/// eines KI-Werkzeugs ab seiner nächsten Sitzung.
class PluginsBereich extends StatefulWidget {
  const PluginsBereich({
    required this.plugins,
    required this.profile,
    this.aktuellesProfil,
    this.laufende,
    this.ablage,
    this.protokoll,
    this.imBrowserOeffnen,
    this.jetzt,
    this.kopieren,
    this.pluginsOrdner,
    this.dateiWaehlen,
    this.archivSystem,
    this.archivArch,
    this.onChanged,
    this.onBusy,
    this.appNeustarten,
    this.skillsEinrichten,
    this.skillsSynchronisieren,
    this.marketplace,
    this.einstellungen,
    this.updatefaehig = false,
    this.suche,
    super.key,
  });

  /// Der Marketplace (E46); ohne ihn zeigt die Ansicht nur Installiertes.
  final Marketplace? marketplace;

  /// Für die gemerkte Zielgruppe und die Suche nach Updates.
  final Einstellungen? einstellungen;

  /// Ob hier nach Updates von Plugins gesucht werden darf
  /// (plugin_update.dart, pluginUpdateMoeglich).
  final bool updatefaehig;

  /// Die Eingabe der Suche, damit sie beim Wechsel zwischen den Bereichen
  /// bleibt.
  final TextEditingController? suche;

  /// Öffnet „KI-Werkzeuge einrichten“: nach der Zustimmung zu einem Plugin
  /// ohne Programm (E46), dessen Skills sonst erst beim nächsten Start
  /// angeboten würden.
  final VoidCallback? skillsEinrichten;
  final Future<bool> Function()? skillsSynchronisieren;

  /// Startet moocp neu, damit ein Plugin läuft, das erst mit dem nächsten
  /// Start läuft (#539); fragt bei laufender Arbeit selbst nach. Ohne Angabe
  /// gibt es weder die Frage noch den Knopf.
  final Future<void> Function()? appNeustarten;

  final Plugins plugins;
  final List<Profil> profile;

  /// Called whenever the list changes (a decision, an installation, a plugin
  /// that failed), so the settings can update the count beside „Plugins“.
  final VoidCallback? onChanged;

  /// Ob gerade gesucht, geladen oder installiert wird; dann bleibt die Ansicht
  /// stehen, damit nichts unbemerkt verfällt oder doppelt beginnt.
  final ValueChanged<bool>? onBusy;

  /// Das in moocp gerade gewählte Instanzprofil, für das ein Klick auf eine
  /// Aktion gilt (E42); ohne Angabe das erste Profil in [profile].
  final Profil? aktuellesProfil;

  /// Die laufenden Plugins, für ihren Zustand; null, wenn die App keine
  /// startet.
  final LaufendePlugins? laufende;

  /// Ablage für Plugins (Datenordner, Einstellungen, Geheimnisse, E42); für
  /// die Rückfrage beim Deinstallieren.
  final PluginAblage? ablage;

  /// Protokoll für Fehlermeldungen beim Deinstallieren und Installieren (nur
  /// Fehlertyp, nie Inhalte).
  final Protokoll? protokoll;

  /// Öffnet einen Link im Standardbrowser (z. B. Issue-Tracker bei Problem).
  final Future<void> Function(Uri adresse)? imBrowserOeffnen;

  /// Aktueller Zeitpunkt für die Anzeige abgelaufener Zustände; Vorgabe ist
  /// [DateTime.now].
  final DateTime Function()? jetzt;

  /// Kopiert Text in die Zwischenablage; Vorgabe ist [Clipboard.setData].
  final Future<void> Function(String text)? kopieren;

  /// Zielordner für „Plugin aus Datei installieren“ (`plugins/`); null blendet
  /// die Schaltfläche aus.
  final Directory? pluginsOrdner;

  /// Wählt eine Plugin-Archivdatei aus; ohne Angabe öffnet der eingebaute
  /// Dateiwahl-Dialog. Tests setzen hier ein Double ein.
  final Future<File?> Function()? dateiWaehlen;

  /// Überschreibt System/Architektur bei der Archivprüfung (nur für Tests).
  final String? archivSystem;
  final String? archivArch;

  @override
  State<PluginsBereich> createState() => _PluginsBereichState();
}

class _PluginsBereichState extends State<PluginsBereich> {
  Timer? _ablaufTimer;

  late final TextEditingController _suche = widget.suche ?? TextEditingController();

  /// Die Zeile rechts: `i:<Ordner>` (installiert) oder `m:<Kurzname>`
  /// (Marketplace).
  String? _gewaehlt;

  /// Schmales Fenster: ob die Einzelheiten statt der Liste gezeigt werden.
  bool _detailOffen = false;

  /// Ohne Einstellungen (nur dort wird sie gemerkt) gilt die Wahl für die
  /// Ansicht.
  String? _zielgruppeOhneEinstellungen;

  /// Gefundene Updates je Plugin-Ordner.
  final _updates = <String, PluginUpdatePruefung>{};
  bool _sucht = false;

  /// Zeilen, für die gerade geladen und installiert wird.
  final _laeuft = <String>{};

  /// Was zuletzt geschah: Ergebnis der Suche oder eines Updates.
  String? _meldung;

  /// Was [PluginsBereich.onBusy] zuletzt erfahren hat.
  bool _beschaeftigt = false;

  String? get _zielgruppe => widget.einstellungen?.marketplaceZielgruppe ?? _zielgruppeOhneEinstellungen;

  Profil? get _gewaehltesProfil =>
      widget.aktuellesProfil ?? (widget.profile.isNotEmpty ? widget.profile.first : null);

  /// Die gefundenen Updates, ohne die, die seither zurückgerufen sind.
  Map<String, PluginUpdatePruefung> get _funde => {
    for (final MapEntry(:key, :value) in _updates.entries)
      if (value.neu case final neu? when !_zurueckgerufen(value.eintrag, neu.version)) key: value,
  };

  bool _zurueckgerufen(PluginEintrag e, String version) {
    final kurzname = e.beschreibung?.kurzname;
    return kurzname != null && widget.plugins.vermerke?.rueckruf(kurzname, version) != null;
  }

  /// Every change of the list rebuilds through here, so this is where the
  /// settings learn of it.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    final beschaeftigt = _sucht || _laeuft.isNotEmpty;
    if (beschaeftigt != _beschaeftigt) {
      _beschaeftigt = beschaeftigt;
      widget.onBusy?.call(beschaeftigt);
    }
    widget.onChanged?.call();
  }

  @override
  void initState() {
    super.initState();
    widget.laufende?.aenderungen.addListener(_aktualisieren);
    widget.marketplace?.addListener(_marketplaceGeaendert);
    _ablaufPlanen();
    // Die Liste ist beim Öffnen aktuell (E46).
    if (widget.marketplace case final m?) unawaited(m.laden());
  }

  void _marketplaceGeaendert() {
    if (mounted) super.setState(() {});
  }

  @override
  void didUpdateWidget(covariant PluginsBereich oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.laufende, widget.laufende)) {
      oldWidget.laufende?.aenderungen.removeListener(_aktualisieren);
      widget.laufende?.aenderungen.addListener(_aktualisieren);
    }
    _ablaufPlanen();
  }

  @override
  void dispose() {
    _ablaufTimer?.cancel();
    widget.laufende?.aenderungen.removeListener(_aktualisieren);
    widget.marketplace?.removeListener(_marketplaceGeaendert);
    if (widget.suche == null) _suche.dispose();
    super.dispose();
  }

  /// Plant einen Timer auf das früheste noch offene `bis` aller angezeigten
  /// Plugin-Zustände, damit die offene Liste beim Ablauf von selbst umschaltet.
  void _ablaufPlanen() {
    _ablaufTimer?.cancel();
    _ablaufTimer = null;
    final laufende = widget.laufende;
    if (laufende == null) return;
    final aktuell = (widget.jetzt ?? DateTime.now)();
    DateTime? naechstes;
    for (final s in widget.plugins.staende) {
      final bis = laufende.zustand(s.eintrag)?.bis;
      if (bis == null || aktuell.isAfter(bis)) continue;
      if (naechstes == null || bis.isBefore(naechstes)) naechstes = bis;
    }
    if (naechstes == null) return;
    final wartezeit = naechstes.difference(aktuell) + const Duration(milliseconds: 1);
    _ablaufTimer = Timer(wartezeit, _aktualisieren);
  }

  void _aktualisieren() {
    _ablaufPlanen();
    if (mounted) setState(() {});
  }

  Future<void> _zielgruppeWaehlen(String? z) async {
    final e = widget.einstellungen;
    if (e == null) {
      setState(() => _zielgruppeOhneEinstellungen = z);
      return;
    }
    setState(() => e.marketplaceZielgruppe = z);
    try {
      await e.speichern();
    } catch (x) {
      widget.protokoll?.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${x.runtimeType})');
    }
  }

  Future<void> _schalten(PluginStand stand, Profil profil, bool an) async {
    await widget.plugins.profilSchalten(stand.eintrag, profil.kennung, an);
    if (mounted) setState(() {});
  }

  Future<void> _stufeSetzen(PluginEintrag e, PluginUpdateStufe stufe) async {
    await widget.plugins.updateStufeSetzen(e, stufe);
    if (mounted) setState(() {});
  }

  Future<void> _deinstallieren(PluginEintrag e) async {
    final weg = await pluginDeinstallieren(
      context,
      plugins: widget.plugins,
      e: e,
      ablage: widget.ablage,
      laufende: widget.laufende,
      protokoll: widget.protokoll,
    );
    if (weg) _updates.remove(e.ordner);
    if (mounted) setState(() {});
  }

  Future<void> _neustarten(PluginEintrag e) async {
    final laufende = widget.laufende;
    if (laufende == null) return;
    await laufende.neustarten(e);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final markt = widget.marketplace;
    final staende = widget.plugins.staende;
    final liste = markt?.liste;
    final angebote = {for (final a in markt?.angebote ?? const <MarketplaceAngebot>[]) a.eintrag.kurzname: a};
    final installiert = {
      for (final s in staende) ...[s.eintrag.ordner, ?s.eintrag.beschreibung?.kurzname],
    };

    final aufmerksamkeit = <PluginZeile>[];
    final vorhanden = <PluginZeile>[];
    for (final s in staende) {
      final e = s.eintrag;
      final kurzname = e.beschreibung?.kurzname;
      final eintrag = kurzname == null ? null : liste?.eintrag(kurzname);
      final text = angebote[kurzname]?.beschreibung.kurzbeschreibung ?? e.beschreibung?.kurzbeschreibung;
      if (!suchePasst(_suche.text, [e.anzeigename, kurzname, text])) continue;
      final update = _funde[e.ordner]?.neu?.version;
      final problem = _hatProblem(s);
      final auffaellig = problem ||
          s.zustand == PluginZustand.offen ||
          s.zustand == PluginZustand.nichtGeladen ||
          s.zustand == PluginZustand.zurueckgerufen ||
          widget.plugins.eingestelltGrund(e) != null;
      // Was Aufmerksamkeit braucht, verbirgt die Zielgruppe nicht.
      if (!auffaellig && update == null && !zielgruppePasst(eintrag?.zielgruppen ?? const {}, _zielgruppe)) continue;
      (auffaellig || update != null ? aufmerksamkeit : vorhanden).add(
        PluginZeile(
          id: 'i:${e.ordner}',
          name: e.anzeigename,
          unterzeile: _installiertUnterzeile(s, problem: problem, update: update),
          auffaellig: auffaellig,
          update: update,
          onUpdate: widget.pluginsOrdner == null ? null : () => unawaited(_updatesEinspielen([e.ordner])),
          laeuft: _laeuft.contains('i:${e.ordner}'),
        ),
      );
    }
    final angeboten = <PluginZeile>[];
    var nichtInstalliert = 0;
    for (final a in angebote.values) {
      // Zurückgerufenes sieht nur, wer es installiert hat (E46).
      if (installiert.contains(a.eintrag.kurzname) || a.eintrag.rueckrufFuer(a.version) != null) continue;
      nichtInstalliert++;
      final b = a.beschreibung;
      if (!suchePasst(_suche.text, [b.name, b.kurzname, b.kurzbeschreibung])) continue;
      if (!zielgruppePasst(a.eintrag.zielgruppen, _zielgruppe)) continue;
      angeboten.add(
        PluginZeile(
          id: 'm:${a.eintrag.kurzname}',
          name: b.name,
          unterzeile: b.kurzbeschreibung ?? 'Version ${b.version}',
          laeuft: _laeuft.contains('m:${a.eintrag.kurzname}'),
        ),
      );
    }

    final gezeigt = [...aufmerksamkeit, ...vorhanden, ...angeboten];
    final gewaehlt = gezeigt.any((z) => z.id == _gewaehlt) ? _gewaehlt : gezeigt.firstOrNull?.id;

    Widget? details;
    if (gewaehlt != null) {
      final name = gewaehlt.substring(2);
      if (gewaehlt.startsWith('i:')) {
        final s = staende.firstWhere((s) => s.eintrag.ordner == name);
        details = _installiertDetails(s, angebote[s.eintrag.beschreibung?.kurzname]);
      } else {
        details = _marktDetails(angebote[name]!);
      }
    }
    final rechts = SingleChildScrollView(
      // Jedes Plugin beginnt oben.
      key: ValueKey('plugin-details-$gewaehlt'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 24),
      child: KeyedSubtree(
        key: const Key('plugin-details'),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: details ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final links = PluginsListe(
      gruppen: [
        ('Braucht Aufmerksamkeit', aufmerksamkeit),
        ('Installiert', vorhanden),
        ('Im Marketplace', angeboten),
      ],
      gewaehlt: gewaehlt,
      onWaehlen: (id) => setState(() {
        _gewaehlt = id;
        _detailOffen = true;
      }),
      hinweise: _hinweise(klein, nichtsGefiltert: gezeigt.isEmpty, angebotLeer: staende.isEmpty && nichtInstalliert == 0),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PluginsKopf(
          suche: _suche,
          onSuche: (_) => setState(() {}),
          zielgruppe: _zielgruppe,
          onZielgruppe: (z) => unawaited(_zielgruppeWaehlen(z)),
          updates: _funde.length,
          onAlleAktualisieren: _laeuft.isEmpty && widget.pluginsOrdner != null
              ? () => unawaited(_updatesEinspielen([..._funde.keys]))
              : null,
          sucht: _sucht,
          onSuchen: () => unawaited(_updatesSuchen()),
          suchenSperrgrund: _suchenSperrgrund,
          onAusDatei: widget.pluginsOrdner == null ? null : () => unawaited(_ausDateiInstallieren()),
        ),
        if (_meldung case final m?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Text(m, key: const Key('plugins-meldung'), style: klein)),
          ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= pluginsZweiSpalten) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 280, child: links),
                    const VerticalDivider(width: 1),
                    Expanded(child: rechts),
                  ],
                );
              }
              if (!_detailOffen || details == null) return links;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextButton.icon(
                    key: const Key('plugins-zur-liste'),
                    onPressed: () => setState(() => _detailOffen = false),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('Zur Liste'),
                  ),
                  Expanded(child: rechts),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

