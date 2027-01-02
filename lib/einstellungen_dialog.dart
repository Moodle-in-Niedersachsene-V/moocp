// Der Dialog „Einstellungen": was sich dauerhaft einstellen lässt, ohne
// Anmeldedaten -- die stehen auf der Hauptseite.
//
// A full-screen page: the categories on the left, the details of the chosen one
// on the right (one after the other in a narrow window). Each category is an
// entry in [_EinstellungenDialogState._kategorien]; a new one is a new entry
// there with its title, icon, one-line summary and the widget for the right
// side. Everything saves at once, as before; dialogs that decide something
// (Nightly-Hinweis, „Plugin zulassen“, „MCP-Profil löschen?“ and the like)
// stay dialogs above the page.
//
// Der Zugangsschlüssel steht hier bewusst nicht: Eingetragen wird er nur von der App selbst (E13), und jede Anzeige
// wäre ein weiterer Weg, ihn aus Versehen weiterzugeben. Wer ihn braucht,
// findet ihn in der README.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'einrichtung.dart';
import 'einrichtung_dialog.dart';
import 'einstellungen.dart';
import 'marketplace/marketplace.dart';
import 'moodle/moodle_zugang.dart';
import 'moodle/schreibdatensatz.dart';
import 'nur_maus.dart';
import 'plugin/ablage.dart';
import 'plugin/laufende_plugins.dart';
import 'plattform/schriften.dart';
import 'plattform/zwischenablage.dart';
import 'plugin/plugins.dart';
import 'plugin_verwaltung.dart';
import 'print_preparation/checker.dart';
import 'print_preparation/state.dart';
import 'print_preparation_section.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'sperren_dialog.dart';
import 'teacher_memory.dart';
import 'teacher_memory_section.dart';
import 'ueber.dart';
import 'update/selbst_update.dart';
import 'update/update.dart';
import 'update/update_kanal.dart';
import 'update/update_dialoge.dart';

enum EinstellungenErgebnis {
  /// Nichts weiter zu tun.
  fertig,

  /// The settings closed while no AI tool is set up: the caller shows the
  /// dialog „KI-Werkzeuge einrichten“ as at the start (E13).
  einrichten,

  /// Ein Update wird installiert: Die App muss sich jetzt beenden.
  beenden,

  /// The app quits and starts again, to finish the update of a plugin.
  restart,

  /// Das aktuell ausgewählte MCP-Profil entfernen.
  profilLoeschen,

  /// Eine weitere Moodle-Instanz verbinden: Der Aufrufer öffnet den
  /// Profil-Dialog.
  profilHinzufuegen,
}

/// The categories of the settings, in the order of the list.
enum SettingsCategory {
  aiTools('KI-Werkzeuge', Icons.smart_toy_outlined),
  plugins('Plugins', Icons.extension_outlined),
  locks('Offene Sperren', Icons.lock_outline),
  updates('Updates', Icons.system_update_alt),
  teacherMemory('Was sich die KI merkt', Icons.bookmark_outline),
  printPreparation('Druckaufbereitung', Icons.print_outlined),
  instances('Moodle-Instanzen', Icons.dns_outlined),
  about('Über moocp', Icons.info_outline);

  const SettingsCategory(this.title, this.icon);
  final String title;
  final IconData icon;
}

/// Below this width the list and the details come one after the other.
const einstellungenSchmal = 720.0;

const _menuCollapsedWidth = 64.0;
const _menuChromeWidth = 112.0;
const _menuBaseTextWidth = 212.0;
const _menuBaseWidth = _menuChromeWidth + _menuBaseTextWidth;
const _menuMaxWidthFraction = 0.45;

/// Einmaliger Hinweis vor dem Wechsel zu weniger geprüften Versionen (E39).
class NightlyHinweisDialog extends StatelessWidget {
  const NightlyHinweisDialog({super.key});

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: NurMaus(
          child: AlertDialog(
            title: const Text('Testversionen (Nightly) verwenden?'),
            content: const SizedBox(
              width: 520,
              child: Text(
                'Nightlies können deutlich mehr Fehler enthalten, weil sie deutlich weniger geprüft sind. '
                'Datenschutz und Freigaben funktionieren wie in der stabilen Version. '
                'Zurück wechseln Sie in den Einstellungen unter „Update-Kanal“ zu „Stabil“. '
                'Dort bietet moocp direkt die letzte stabile Version zum Einspielen an, auch bei kleinerer '
                'Versionsnummer. Einstellungen und gespeicherte Anmeldedaten bleiben erhalten.',
              ),
            ),
            actions: [
              Sperrzeit(
                builder: (bereit) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: bereit ? () => Navigator.pop(context, false) : null,
                      child: const Text('Abbrechen'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: bereit ? () => Navigator.pop(context, true) : null,
                      child: const Text('Nightly verwenden'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class EinstellungenDialog extends StatefulWidget {
  const EinstellungenDialog({
    required this.einstellungen,
    required this.protokoll,
    required this.eigene,
    required this.updateMoeglich,
    this.updatePaket,
    this.selfUpdate,
    this.imBrowserOeffnen,
    required this.sitzungLaeuft,
    this.profilname,
    this.mcpName,
    this.profilLoeschenMoeglich = false,
    this.weitereInstanzMoeglich = false,
    this.plugins,
    this.profile = const [],
    this.aktuellesProfil,
    this.laufendePlugins,
    this.pluginAblage,
    this.pluginsOrdner,
    this.marketplace,
    this.pluginUpdatefaehig = false,
    this.moodle,
    this.printPreparation,
    this.einrichtungPruefen,
    this.pluginSkillsSynchronisieren,
    this.onEinrichtungGeprueft,
    this.beschaeftigt,
    this.lastCategory,
    this.initialCategory,
    this.printClipboard = const Zwischenablage(mitHtml: false),
    this.loadPrintTemplate = _templateFromBundle,
    this.loadPrintFonts = installedFonts,
    this.teacherMemory,
    super.key,
  });

  final Einstellungen einstellungen;
  final Protokoll protokoll;

  /// Die laufende Version, etwa „0.9.4".
  final String eigene;

  /// Ob diese App nach Updates sucht: unter Windows, wenn sie sich selbst
  /// ersetzen kann, auf dem Mac und unter Linux, wenn sie aus einem Paket
  /// installiert ist (update.dart).
  final bool updateMoeglich;

  /// Mac und Linux: das Paket, aus dem die App stammt; dann sagt die Suche
  /// nur Bescheid und öffnet die Datei mit [imBrowserOeffnen].
  final UpdatePaket? updatePaket;

  /// Linux: wie sich die App selbst ersetzt (update/selbst_update.dart).
  final SelfUpdate? selfUpdate;
  final Future<void> Function(Uri adresse)? imBrowserOeffnen;

  /// Ob der MCP-Server läuft; dann hängt womöglich eine Sitzung eines KI-Werkzeugs
  /// daran, die ein Update verlöre.
  final bool sitzungLaeuft;

  /// Profilname und MCP-Name, nur mit mehreren Profilen; sonst null, und der
  /// Titel heißt einfach „Einstellungen".
  final String? profilname;
  final String? mcpName;

  /// Ob sich das gewählte Profil löschen lässt (jedes, auch das einzige, #524).
  final bool profilLoeschenMoeglich;

  /// Ob die App eine weitere Instanz anlegen kann (der Aufrufer weiß es).
  final bool weitereInstanzMoeglich;

  /// Die beim Start gefundenen Plugins; null, solange es keine gibt. Dann
  /// fehlt die Kategorie „Plugins" ganz.
  final Plugins? plugins;

  /// Die Instanzprofile: Erst ab zwei ist von Profilen die Rede (E32).
  final List<Profil> profile;

  /// The chosen profile: marked in the list of instances, and the one a click
  /// on a plugin's button is for.
  final Profil? aktuellesProfil;

  /// For the category „Plugins“: the running plugins, their storage and the
  /// folder „Plugin aus Datei installieren …“ writes to.
  final LaufendePlugins? laufendePlugins;

  final PluginAblage? pluginAblage;
  final Directory? pluginsOrdner;

  /// Das Angebot an Plugins (E46); ohne es zeigt „Plugins“ nur die
  /// installierten.
  final Marketplace? marketplace;

  /// Ob diese App Plugins aktualisieren kann (E42).
  final bool pluginUpdatefaehig;

  /// The Moodle access of the chosen profile, for „Offene Sperren“; without it
  /// the category is missing.
  final MoodleZugang? moodle;

  /// Print preparation checker of the chosen profile (E44).
  final PrintPreparationChecker? printPreparation;

  /// The same check as at the start, for „KI-Werkzeuge“; without it the
  /// category is missing.
  final Future<Einrichtungsstand> Function()? einrichtungPruefen;
  final Future<bool> Function()? pluginSkillsSynchronisieren;

  /// Called after every check in „KI-Werkzeuge“ (null: the check failed).
  final ValueChanged<Einrichtungsstand?>? onEinrichtungGeprueft;

  /// Whether a sign-in is running: then no profile can be added or deleted.
  final ValueListenable<bool>? beschaeftigt;

  /// The category chosen last, kept by the caller for the run of the app.
  final ValueNotifier<SettingsCategory?>? lastCategory;

  /// Opens on this category, before [lastCategory].
  final SettingsCategory? initialCategory;

  /// For „Druckaufbereitung“: the clipboard the snippets go to (text only),
  /// the reader of the template assets and the question for the fonts of
  /// this computer. Replaceable in tests.
  final Zwischenablage printClipboard;
  final Future<String> Function(String asset) loadPrintTemplate;
  final Future<List<String>> Function() loadPrintFonts;

  /// For „Was sich die KI merkt“ (E54); without it the store of the app.
  final TeacherMemoryStore? teacherMemory;

  @override
  State<EinstellungenDialog> createState() => _EinstellungenDialogState();
}

Future<String> _templateFromBundle(String asset) => rootBundle.loadString(asset);

/// One entry of the list: what the left side shows, and the right side.
class _Kategorie {
  const _Kategorie(this.art, {required this.zusammenfassung, this.offen = 0, required this.inhalt, this.vollflaeche = false});

  final SettingsCategory art;

  /// One line under the title in the list.
  final String zusammenfassung;

  /// How many points need attention (plugins not decided or failed, open
  /// locks); shown as a badge.
  final int offen;
  final WidgetBuilder inhalt;

  /// Ob [inhalt] die ganze Fläche füllt und selbst rollt.
  final bool vollflaeche;
}

class _EinstellungenDialogState extends State<EinstellungenDialog> {
  static final _nieBeschaeftigt = ValueNotifier(false);
  bool _sucht = false;

  /// An installation in „KI-Werkzeuge“ runs: as with [_sucht], the page stays.
  bool _richtetEin = false;
  final _einrichtungKey = GlobalKey();
  late SettingsCategory _gewaehlt = _anfang();

  /// Narrow window: whether the details of [_gewaehlt] are shown instead of the list.
  late bool _detailOffen = widget.initialCategory != null;

  /// The last check in „KI-Werkzeuge“, if it ran, and the one still running.
  Einrichtungsstand? _einrichtung;
  bool _einrichtungGeprueft = false;
  Future<void>? _pruefung;
  bool _schliesst = false;

  /// Federal state and school types when the settings opened.
  SchoolSelection? _selectionBefore;

  /// The open locks, counted once and after each lift rather than at every
  /// build: counting reads the folder of write records.
  late int _sperrenZahl = _sperrenZaehlen();

  /// What the teacher entered under „Druckaufbereitung“; kept here so it
  /// survives a change of category (nothing of it is saved).
  final _printInput = PrintPreparationInput();
  static final _noPrintState = ValueNotifier<PrintPreparationState?>(null);

  ValueListenable<PrintPreparationState?> get _printState =>
      widget.printPreparation?.state ?? _noPrintState;

  /// „Was sich die KI merkt“; kept here so unsaved text survives a change of
  /// category.
  late final _memory = TeacherMemoryForm(widget.teacherMemory ?? TeacherMemoryStore.standard())
    ..addListener(_memoryChanged);

  void _memoryChanged() {
    if (mounted) setState(() {});
  }

  /// Unter „Plugins“ wird gesucht, geladen oder installiert: wie bei [_sucht].
  bool _pluginsBeschaeftigt = false;

  /// Hält den Bereich samt laufender Arbeit auch über den Wechsel zwischen
  /// breitem und schmalem Fenster.
  final _pluginsKey = GlobalKey();

  bool get _gesperrt => _sucht || _richtetEin || _pluginsBeschaeftigt;

  /// Die Suche unter „Plugins“; sie bleibt beim Wechsel der Kategorie.
  final _pluginSuche = TextEditingController();

  bool get _menueEingeklappt => widget.einstellungen.einstellungenMenueEingeklappt ?? false;

  void _menueKlappen(bool ein) {
    setState(() => widget.einstellungen.einstellungenMenueEingeklappt = ein);
    unawaited(_menueSpeichern());
  }

  Future<void> _menueSpeichern() async {
    try {
      await widget.einstellungen.speichern();
    } catch (e) {
      widget.protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
    }
  }

  /// Beim ersten Wählen von „Plugins“ klappt das Menü ein, um Platz zu
  /// schaffen; danach gilt, was die Lehrkraft wählt. Als bloße Vorauswahl
  /// bleibt es offen, damit die Kategorien lesbar sind.
  void _platzFuerPlugins() {
    if (_gewaehlt != SettingsCategory.plugins || widget.einstellungen.einstellungenMenueEingeklappt != null) return;
    widget.einstellungen.einstellungenMenueEingeklappt = true;
    unawaited(_menueSpeichern());
  }

  @override
  void initState() {
    super.initState();
    _selectionBefore = widget.einstellungen.schoolSelection;
    widget.laufendePlugins?.aenderungen.addListener(_pluginsGeaendert);
    // The summary and badge of „Druckaufbereitung“ follow the check.
    _printState.addListener(_printStateChanged);
    if (widget.initialCategory != null || widget.lastCategory?.value != null) _platzFuerPlugins();
  }

  @override
  void dispose() {
    widget.laufendePlugins?.aenderungen.removeListener(_pluginsGeaendert);
    _printState.removeListener(_printStateChanged);
    _printInput.dispose();
    _memory.dispose();
    _pluginSuche.dispose();
    super.dispose();
  }

  void _pluginsGeaendert() {
    if (mounted) setState(() {});
  }

  void _printStateChanged() {
    if (mounted) setState(() {});
  }

  int _sperrenZaehlen() {
    final moodle = widget.moodle;
    if (moodle == null) return 0;
    try {
      return offeneSperren(moodle).length;
    } catch (e) {
      // Without a count the list still opens; the category shows the locks.
      widget.protokoll.eintrag(Art.fehler, 'Offene Sperren nicht gezählt (${e.runtimeType})');
      return 0;
    }
  }

  SettingsCategory _anfang() {
    final da = {for (final k in _kategorien()) k.art};
    for (final k in [widget.initialCategory, widget.lastCategory?.value]) {
      if (k != null && da.contains(k)) return k;
    }
    return _kategorien().first.art;
  }

  void _waehlen(SettingsCategory k) {
    if (_gesperrt) return;
    widget.lastCategory?.value = k;
    setState(() {
      _gewaehlt = k;
      _detailOffen = true;
      _platzFuerPlugins();
    });
  }

  /// The back arrow and Escape: in a narrow window from the details to the
  /// list first, then out of the settings.
  void _zurueck({required bool schmal}) {
    if (_gesperrt) return;
    if (schmal && _detailOffen) {
      setState(() => _detailOffen = false);
      return;
    }
    unawaited(_schliessen(EinstellungenErgebnis.fertig));
  }

  /// Asks what to do with details typed under „Was sich die KI merkt“ and not
  /// saved. False keeps the settings open: the teacher goes on writing, or
  /// saving failed and the page says why.
  Future<bool> _typedDetailsSettled() async {
    final save = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Angaben speichern?'),
        content: const SizedBox(
          width: 420,
          child: Text('Unter „Was sich die KI merkt“ haben Sie etwas geändert und noch nicht gespeichert.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Weiter bearbeiten')),
          TextButton(
            key: const Key('memory-close-discard'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Nicht speichern'),
          ),
          FilledButton(
            key: const Key('memory-close-save'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    if (!mounted) return false;
    if (save == false) return true;
    if (save == true) {
      _memory.run(widget.protokoll, _memory.save);
      if (_memory.error == null) return true;
    }
    _waehlen(SettingsCategory.teacherMemory);
    return false;
  }

  /// Closes the settings. A check still running in „KI-Werkzeuge“ is awaited
  /// first: if it finds no tool set up, the app must not go on without one
  /// (E13), so every result that does not quit the app becomes [EinstellungenErgebnis.einrichten].
  Future<void> _schliessen(EinstellungenErgebnis ergebnis) async {
    if (_schliesst) return;
    _schliesst = true;
    if (_memory.dirty && !await _typedDetailsSettled()) {
      _schliesst = false;
      return;
    }
    final laufend = _pruefung;
    if (laufend != null) await laufend;
    if (!mounted) return;
    final e = _einrichtung;
    // A new federal state or school type with skills still to install or remove
    // is finished in the setup dialog too (E53).
    final ohneWerkzeug = _einrichtungGeprueft &&
        e != null &&
        (!e.bereit || (widget.einstellungen.schoolSelection != _selectionBefore && e.brauchtEinrichtung));
    Navigator.pop(
      context,
      ohneWerkzeug && ergebnis != EinstellungenErgebnis.beenden && ergebnis != EinstellungenErgebnis.restart
          ? EinstellungenErgebnis.einrichten
          : ergebnis,
    );
  }

  Future<void> _umschalten(bool an) async {
    setState(() => widget.einstellungen.updatePruefen = an);
    try {
      await widget.einstellungen.speichern();
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Einstellungen nicht gespeichert (${e.runtimeType})',
      );
    }
    widget.protokoll.eintrag(
      Art.info,
      an
          ? 'Update-Prüfung eingeschaltet: einmal täglich bei GitHub'
          : 'Update-Prüfung ausgeschaltet',
    );
  }

  Future<void> _kanalWechseln(UpdateKanal? kanal) async {
    final e = widget.einstellungen;
    if (kanal == null) return;
    setState(() => _sucht = true);
    if (kanal == UpdateKanal.nightly && !e.nightlyHinweisGesehen) {
      final ja = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const NightlyHinweisDialog(),
      );
      if (!mounted) return;
      if (ja != true) {
        setState(() => _sucht = false);
        return;
      }
    }
    var gespeichert = false;
    try {
      await e.updateKanalSpeichern(kanal);
      gespeichert = true;
      widget.protokoll.eintrag(Art.info, 'Update-Kanal: ${kanal.text}');
    } catch (x) {
      widget.protokoll.eintrag(Art.fehler, 'Update-Kanal nicht gespeichert (${x.runtimeType})');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Update-Kanal nicht gespeichert'),
            content: const Text('Die bisherige Wahl bleibt bestehen. Bitte versuchen Sie es erneut.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
          ),
        );
      }
    }
    if (mounted && gespeichert && kanal == UpdateKanal.stabil && istNightly(widget.eigene)) {
      await _suchen(rueckkehrStabil: true);
    }
    if (mounted) setState(() => _sucht = false);
  }

  Future<void> _suchen({bool rueckkehrStabil = false}) async {
    setState(() => _sucht = true);
    final beenden = await updateSchritt(
      context,
      einstellungen: widget.einstellungen,
      protokoll: widget.protokoll,
      eigene: widget.eigene,
      manuell: !rueckkehrStabil,
      rueckkehrStabil: rueckkehrStabil,
      sitzungLaeuft: widget.sitzungLaeuft,
      paket: widget.updatePaket,
      selfUpdate: widget.selfUpdate,
      imBrowserOeffnen: widget.imBrowserOeffnen,
    );
    if (!mounted) return;
    setState(() => _sucht = false);
    if (beenden) Navigator.pop(context, EinstellungenErgebnis.beenden);
  }

  /// The list, in its order. A category is in it only when the caller gave
  /// what it needs.
  List<_Kategorie> _kategorien() {
    final plugins = widget.plugins;
    final moodle = widget.moodle;
    final e = widget.einstellungen;
    final sperren = _sperrenZahl;
    final unentschieden = plugins?.offene.length ?? 0;
    final ausgefallen = plugins == null
        ? 0
        : plugins.eintraege.where((p) => widget.laufendePlugins?.ausgefallen(p) ?? false).length;
    return [
      if (plugins != null)
        _Kategorie(
          SettingsCategory.plugins,
          zusammenfassung: [
            switch (plugins.staende.length) { 0 => 'Keine installiert', 1 => '1 Plugin', final n => '$n Plugins' },
            if (unentschieden > 0) '$unentschieden nicht entschieden',
            if (ausgefallen > 0) '$ausgefallen ausgefallen',
          ].join(' · '),
          offen: unentschieden + ausgefallen,
          inhalt: _plugins,
          vollflaeche: true,
        ),
      if (widget.einrichtungPruefen != null)
        _Kategorie(SettingsCategory.aiTools, zusammenfassung: 'Verbindung, Skills, Schulform', inhalt: _kiWerkzeuge),
      if (moodle != null)
        _Kategorie(
          SettingsCategory.locks,
          zusammenfassung: switch (sperren) { 0 => 'Keine', 1 => '1 Objekt gesperrt', final n => '$n Objekte gesperrt' },
          offen: sperren,
          inhalt: _sperren,
        ),
      _Kategorie(
        SettingsCategory.updates,
        zusammenfassung: !widget.updateMoeglich
            ? 'Diese Version sucht nicht'
            : '${e.updateKanal.text} · ${e.updateZuletzt == null ? 'noch nicht gesucht' : 'zuletzt am ${e.updateZuletzt}'}',
        inhalt: _updates,
      ),
      _Kategorie(
        SettingsCategory.teacherMemory,
        zusammenfassung: switch (_memory.memory.consent) {
          _ when _memory.damaged != null => 'Nicht lesbar',
          MemoryConsent.ja => 'Eingeschaltet',
          MemoryConsent.nein => 'Ausgeschaltet',
          MemoryConsent.ungefragt => 'Noch nicht entschieden',
        },
        inhalt: (_) => TeacherMemorySection(form: _memory, log: widget.protokoll),
      ),
      _Kategorie(
        SettingsCategory.printPreparation,
        zusammenfassung: _printSummary(_printState.value),
        offen: _printState.value?.needsAttention == true ? 1 : 0,
        inhalt: _printCategory,
      ),
      if (widget.weitereInstanzMoeglich || widget.profilLoeschenMoeglich)
        _Kategorie(
          SettingsCategory.instances,
          zusammenfassung: widget.profile.length > 1 ? '${widget.profile.length} Instanzen' : 'Weitere Instanz verbinden',
          inhalt: _instanzen,
        ),
      _Kategorie(SettingsCategory.about, zusammenfassung: 'Version, Lizenzen', inhalt: (_) => const UeberBereich()),
    ];
  }

  static String _printSummary(PrintPreparationState? state) {
    if (state == null) return 'Erst nach der Anmeldung';
    return switch (state.status) {
      PrintPreparationStatus.current => 'Version ${state.shownVersion} eingerichtet',
      PrintPreparationStatus.outdated => 'Veraltet (Version ${state.shownVersion})',
      PrintPreparationStatus.incomplete => 'Unvollständig',
      PrintPreparationStatus.newer => 'Neuer als moocp',
      PrintPreparationStatus.notSetUp => 'Nicht eingerichtet',
    };
  }

  Widget _printCategory(BuildContext context) {
    final moodle = widget.moodle;
    final printPreparation = widget.printPreparation;
    return PrintPreparationSection(
      input: _printInput,
      state: _printState,
      checking: printPreparation?.checking ?? _nieBeschaeftigt,
      loadTemplate: widget.loadPrintTemplate,
      loadFonts: widget.loadPrintFonts,
      clipboard: widget.printClipboard,
      recheck: printPreparation == null ? null : () => printPreparation.check(rereadLoginPage: true),
      themeStylesheet: moodle?.themeStylesheet,
      instance: moodle?.instanz,
      searchUpdates: widget.updateMoeglich && !_gesperrt ? _suchen : null,
      fetchMoodleLogo: printPreparation?.fetchMoodleLogo,
    );
  }

  Widget _kiWerkzeuge(BuildContext context) => EinrichtungDialog(
        key: _einrichtungKey,
        stand: null,
        pruefen: widget.einrichtungPruefen!,
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
        embedded: true,
        onBusy: (an) => setState(() {
          _richtetEin = an;
          if (an) _detailOffen = true;
        }),
        onChecking: (pruefung) => _pruefung = pruefung,
        onChecked: (stand) {
          _einrichtung = stand;
          _einrichtungGeprueft = true;
          widget.onEinrichtungGeprueft?.call(stand);
        },
      );

  Widget _plugins(BuildContext context) => PluginsBereich(
        key: _pluginsKey,
        onBusy: (an) {
          if (mounted) setState(() => _pluginsBeschaeftigt = an);
        },
        plugins: widget.plugins!,
        profile: widget.profile,
        aktuellesProfil: widget.aktuellesProfil,
        laufende: widget.laufendePlugins,
        skillsSynchronisieren: widget.pluginSkillsSynchronisieren,
        skillsEinrichten: widget.einrichtungPruefen == null
            ? null
            : () => unawaited(_schliessen(EinstellungenErgebnis.einrichten)),
        ablage: widget.pluginAblage,
        protokoll: widget.protokoll,
        imBrowserOeffnen: widget.imBrowserOeffnen,
        pluginsOrdner: widget.pluginsOrdner,
        marketplace: widget.marketplace,
        einstellungen: widget.einstellungen,
        updatefaehig: widget.pluginUpdatefaehig,
        suche: _pluginSuche,
        onRestartApp: () => unawaited(_schliessen(EinstellungenErgebnis.restart)),
        // The count beside „Plugins“ follows the list.
        onChanged: _pluginsGeaendert,
      );

  Widget _sperren(BuildContext context) => SperrenBereich(
        moodle: widget.moodle!,
        // The badge in the list counts the locks.
        onChanged: () => setState(() => _sperrenZahl = _sperrenZaehlen()),
      );

  Widget _updates(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final e = widget.einstellungen;
    if (!widget.updateMoeglich) {
      return Text(
        Platform.isWindows
            ? 'Diese Version kann sich nicht selbst aktualisieren: Sie läuft nicht aus '
                  'dem Installationsverzeichnis, oder die Prüfung ist über die Kommandozeile '
                  'abgeschaltet ($keinUpdateSchalter).'
            : 'Diese Version sucht nicht nach Updates: Sie ist nicht aus einem der Pakete '
                  'installiert (auf dem Mac: nicht aus „Programme“ gestartet), oder die '
                  'Prüfung ist über die Kommandozeile abgeschaltet ($keinUpdateSchalter).',
        style: klein,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Update-Kanal'),
        SizedBox(
          width: 360,
          child: DropdownButton<UpdateKanal>(
            value: e.updateKanal,
            isExpanded: true,
            items: [
              for (final kanal in UpdateKanal.values) DropdownMenuItem(value: kanal, child: Text(kanal.text)),
            ],
            onChanged: _sucht ? null : _kanalWechseln,
          ),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: e.updatePruefen == true,
          onChanged: _sucht ? null : (v) => _umschalten(v ?? false),
          title: const Text('Einmal täglich bei GitHub nach einer neuen Version sehen'),
          subtitle: Text(
            'GitHub erfährt dabei Ihre IP-Adresse und den Zeitpunkt. Nichts aus Moodle wird übertragen.',
            style: klein,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            e.updateZuletzt == null
                ? 'Noch nicht gesucht. Sie verwenden moocp ${widget.eigene}.'
                : 'Zuletzt gesucht am ${e.updateZuletzt}. Sie verwenden moocp ${widget.eigene}.',
            style: klein,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _sucht ? null : _suchen,
                child: Text(_sucht ? 'Sucht …' : 'Jetzt nach Updates suchen'),
              ),
              if (e.updateKanal == UpdateKanal.stabil && istNightly(widget.eigene))
                OutlinedButton(
                  onPressed: _sucht ? null : () => _suchen(rueckkehrStabil: true),
                  child: const Text('Stabile Version erneut suchen'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _instanzen(BuildContext context) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final mehrere = widget.profile.length > 1;
    return ValueListenableBuilder<bool>(
      valueListenable: widget.beschaeftigt ?? _nieBeschaeftigt,
      builder: (context, beschaeftigt, _) {
        final gesperrt = beschaeftigt || _gesperrt;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Nur nötig, wenn Sie mit mehr als einer Moodle-Instanz arbeiten, etwa einer '
              'Test- neben der Produktivinstanz. Jede bekommt eine eigene Anmeldung, '
              'Freigabestufe und einen eigenen MCP-Server.',
              style: klein,
            ),
            // Names of profiles only from two on (E32).
            if (mehrere) ...[
              const SizedBox(height: 12),
              for (final p in widget.profile)
                ListTile(
                  key: Key('instanz-${p.kennung}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dns_outlined),
                  title: Text('${p.name} (${p.mcpName})'),
                  subtitle: Text(p.adresse),
                  trailing: p.kennung == widget.aktuellesProfil?.kennung ? const Chip(label: Text('gewählt')) : null,
                ),
              Text(
                'Gewählt und bearbeitet wird ein Profil im Hauptfenster.',
                style: klein,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.weitereInstanzMoeglich)
                  OutlinedButton.icon(
                    key: const Key('add-profile'),
                    onPressed: gesperrt ? null : () => _schliessen(EinstellungenErgebnis.profilHinzufuegen),
                    icon: const Icon(Icons.add),
                    label: const Text('Weitere Moodle-Instanz verbinden …'),
                  ),
                if (widget.profilLoeschenMoeglich)
                  OutlinedButton.icon(
                    key: const Key('delete-profile'),
                    onPressed: gesperrt ? null : () => _schliessen(EinstellungenErgebnis.profilLoeschen),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('MCP-Profil löschen'),
                  ),
              ],
            ),
            if (beschaeftigt)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Während einer Anmeldung lässt sich kein Profil hinzufügen oder löschen.', style: klein),
              ),
          ],
        );
      },
    );
  }

  Widget _liste(List<_Kategorie> kategorien, {required bool schmal}) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final k in kategorien) ...[
          if (k.art == SettingsCategory.instances) const Divider(indent: 16, endIndent: 16),
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: ListTile(
              key: Key('kategorie-${k.art.name}'),
              shape: const StadiumBorder(),
              selected: !schmal && k.art == _gewaehlt,
              selectedTileColor: theme.colorScheme.secondaryContainer,
              selectedColor: theme.colorScheme.onSecondaryContainer,
              enabled: !_gesperrt || k.art == _gewaehlt,
              leading: Icon(k.art.icon),
              title: Text(k.art.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(k.zusammenfassung, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (k.offen > 0) Badge(label: Text('${k.offen}')),
                  if (schmal) const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () => _waehlen(k.art),
            ),
          ),
        ],
      ],
    );
  }

  /// Das eingeklappte Menü: nur Symbole, der Name als Tooltip und für den
  /// Screenreader.
  Widget _symbole(List<_Kategorie> kategorien) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 4),
      children: [
        for (final k in kategorien) ...[
          if (k.art == SettingsCategory.instances) const Divider(indent: 12, endIndent: 12),
          Center(
            child: IconButton(
              key: Key('kategorie-${k.art.name}'),
              tooltip: k.art.title,
              isSelected: k.art == _gewaehlt,
              style: k.art == _gewaehlt
                  ? IconButton.styleFrom(
                      backgroundColor: theme.colorScheme.secondaryContainer,
                      foregroundColor: theme.colorScheme.onSecondaryContainer,
                    )
                  : null,
              onPressed: _gesperrt && k.art != _gewaehlt ? null : () => _waehlen(k.art),
              icon: Badge(
                isLabelVisible: k.offen > 0,
                label: Text('${k.offen}'),
                child: Icon(k.art.icon, semanticLabel: k.art.title),
              ),
            ),
          ),
        ],
      ],
    );
  }

  double _expandedMenuWidth(double availableWidth, TextScaler textScaler) {
    final scale = math.max(1.0, textScaler.scale(16) / 16);
    final scaled = _menuChromeWidth + _menuBaseTextWidth * scale;
    final upperBound = math.max(_menuBaseWidth, availableWidth * _menuMaxWidthFraction);
    return scaled.clamp(_menuBaseWidth, upperBound);
  }

  Widget _menue(List<_Kategorie> kategorien, {required double availableWidth}) {
    final ein = _menueEingeklappt;
    return SizedBox(
      // Scales with text size so „Druckaufbereitung“ stays unbroken at 200 %,
      // capped relative to the window width so the detail pane stays usable.
      width: ein ? _menuCollapsedWidth : _expandedMenuWidth(availableWidth, MediaQuery.textScalerOf(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, right: 8, left: 8),
            child: Align(
              alignment: ein ? Alignment.center : Alignment.centerRight,
              child: IconButton(
                key: const Key('einstellungen-menue-umschalten'),
                tooltip: ein ? 'Menü ausklappen' : 'Menü einklappen',
                icon: Icon(ein ? Icons.menu : Icons.menu_open),
                onPressed: () => _menueKlappen(!ein),
              ),
            ),
          ),
          Expanded(child: ein ? _symbole(kategorien) : _liste(kategorien, schmal: false)),
        ],
      ),
    );
  }

  Widget _ganzeFlaeche(_Kategorie k, {required bool schmal}) => Padding(
        padding: schmal ? const EdgeInsets.fromLTRB(16, 12, 16, 8) : const EdgeInsets.fromLTRB(24, 16, 24, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(k.art.title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Expanded(child: KeyedSubtree(key: ValueKey(k.art), child: Builder(builder: k.inhalt))),
          ],
        ),
      );

  Widget _detail(_Kategorie k, {bool schmal = false}) => k.vollflaeche ? _ganzeFlaeche(k, schmal: schmal) : ListView(
        key: PageStorageKey('einstellungen-${k.art.name}'),
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(k.art.title, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  // A new state for each category: the waiting time of
                  // „Offene Sperren“ starts again, and a check runs afresh.
                  KeyedSubtree(key: ValueKey(k.art), child: Builder(builder: k.inhalt)),
                ],
              ),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final kategorien = _kategorien();
    final gewaehlt = kategorien.firstWhere((k) => k.art == _gewaehlt, orElse: () => kategorien.first);
    final titel = widget.profilname == null
        ? 'Einstellungen'
        : 'Einstellungen — ${widget.profilname} (${widget.mcpName})';
    return LayoutBuilder(
      builder: (context, constraints) {
        final schmal = constraints.maxWidth < einstellungenSchmal;
        // While an installation or update search runs, the details stay, so
        // narrowing the window does not take the panel away.
        final detailZeigen = schmal && (_detailOffen || _gesperrt);
        return Dialog.fullscreen(
          child: PopScope(
            // Escape and the system's back go through [_zurueck].
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _zurueck(schmal: schmal);
            },
            child: Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  key: const Key('einstellungen-zurueck'),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Zurück',
                  onPressed: _gesperrt ? null : () => _zurueck(schmal: schmal),
                ),
                title: Text(detailZeigen ? gewaehlt.art.title : titel),
              ),
              body: schmal
                  ? (detailZeigen ? _detail(gewaehlt, schmal: true) : _liste(kategorien, schmal: true))
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _menue(kategorien, availableWidth: constraints.maxWidth),
                        const VerticalDivider(width: 1),
                        Expanded(child: _detail(gewaehlt)),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
