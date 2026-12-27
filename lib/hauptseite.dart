import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:window_manager/window_manager.dart';
import 'anmeldeart_bereich.dart';
import 'anmeldedaten.dart';
import 'ausfuellhilfe_bereich.dart';
import 'account_privilege_ui.dart';
import 'app_fenster.dart';
import 'kommandozeile.dart';
import 'plugin_dialoge.dart';
import 'profil_sitzungen.dart';
import 'arbeitsordner.dart';
import 'einrichtung.dart';
import 'einrichtung_dialog.dart';
import 'einstellungen.dart';
import 'einstellungen_dialog.dart';
import 'marketplace/marketplace.dart';
import 'plugin_verwaltung.dart';
import 'einstellungen_ort.dart';
import 'freigabe.dart';
import 'profile_dialog.dart';
import 'log.dart';
import 'mcp/kanal.dart';
import 'mcp/mcp_dienst.dart';
import 'moodle/account_privileges.dart';
import 'moodle/instanzadresse.dart';
import 'moodle/moodle_zugang.dart';
import 'plattform/neustart.dart';
import 'plattform/window_placement_keeper.dart';
import 'plugin/entwicklung.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugin_update.dart';
import 'plugin/skills.dart';
import 'plugin/plugins.dart';
import 'print_preparation/checker.dart';
import 'print_preparation_notice.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'ueber.dart';
import 'update/selbst_update.dart';
import 'update/update.dart';
import 'testschalter.dart';
import 'update/update_dialoge.dart';
import 'hauptfenster_anzeigen.dart';
import 'freigabe_warteschlange.dart';
import 'freigabe_dialoge.dart';
import 'protokoll_ansicht.dart';

part 'hauptseite_plugins.dart';
part 'hauptseite_einrichtung.dart';
part 'hauptseite_oberflaeche.dart';

class Hauptseite extends StatefulWidget {
  const Hauptseite(
    this.einstellungen,
    this.protokoll,
    this.moodle,
    this.dienst,
    this.freigaben,
    this.arbeitsordner, {
    this.printPreparation,
    this.weitere = const [],
    this.instanzErstellen,
    this.einrichtungsstand,
    this.updatefaehig = false,
    this.updatePaket,
    this.selfUpdate,
    this.pluginUpdatefaehig = false,
    this.marketplaceTaeglich = false,
    this.pluginsLaden,
    this.laufendePlugins,
    this.entwicklungVorbereiten,
    this.fokus,
    this.werkzeuglisteOrt = const WerkzeuglisteOrt(),
    this.profilWerkzeuge,
    super.key,
  });
  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final MoodleZugang moodle;
  final McpDienst dienst;
  final Freigaben freigaben;
  final Arbeitsordner arbeitsordner;
  final PrintPreparationChecker? printPreparation;
  final bool pluginUpdatefaehig;

  /// Ob bei installierten Plugins die Liste des Marketplace beim Start geholt
  /// wird (E46): ohne `--kein-update`.
  final bool marketplaceTaeglich;
  final LaufendePlugins? laufendePlugins;
  final EntwicklungsPlugin Function()? entwicklungVorbereiten;
  final List<Instanz> weitere;
  final Instanz Function(Profil profil)? instanzErstellen;
  final Future<Einrichtungsstand> Function(List<Einrichtungsprofil> profile)? einrichtungsstand;
  final bool updatefaehig;
  final UpdatePaket? updatePaket;
  final SelfUpdate? selfUpdate;
  final Future<Plugins> Function()? pluginsLaden;
  final Stream<void>? fokus;

  /// Wohin die Werkzeugliste für die Brücke kommt; Tests setzen eigene Orte.
  final WerkzeuglisteOrt werkzeuglisteOrt;

  /// Die KI-Werkzeuge, aus denen ein gelöschtes Profil ausgetragen wird; null:
  /// alle des Systems. Tests geben eine leere Liste.
  final List<KiWerkzeug>? profilWerkzeuge;

  @override
  State<Hauptseite> createState() => _HauptseiteState();
}

class _HauptseiteState extends State<Hauptseite> with WidgetsBindingObserver {
  /// Die Stände der unbrauchbaren Skill-Pakete von Plugins aus der letzten
  /// Prüfung (plugin/skills.dart, PluginSkills.fehlerStand).
  Set<String> _skillFehlerStand = const {};

  /// Legt die Werkzeugliste der Profile für die Brücke neu ab, nachdem sich
  /// etwas geändert hat, das in sie eingeht (gespeichert muss schon sein).
  ///
  /// Die Aufrufe laufen nacheinander, denn zwei zugleich schrieben dieselbe
  /// Zwischendatei. Niemand wartet darauf: Die Liste liegt längst da, wenn die
  /// Lehrkraft in der Einrichtung auf „Installieren“ klickt.
  Future<void> _listeKette = Future.value();

  late final ProfilSitzungen _sitzungen = ProfilSitzungen(
    einstellungen: widget.einstellungen,
    protokoll: widget.protokoll,
    instanzen: [
      Instanz(widget.moodle, widget.freigaben, widget.dienst, printPreparation: widget.printPreparation),
      ...widget.weitere,
    ],
    laufendePlugins: widget.laufendePlugins,
    rueckfragen: SitzungsRueckfragen(
      profilLoeschenBestaetigen: _profilLoeschenBestaetigen,
      einrichtungPruefen: _einrichtungPruefen,
      werkzeugEintraegeEntfernen: _werkzeugEintraegeEntfernen,
      instanzErstellen: widget.instanzErstellen,
      aufListeAblegen: _listeAblegen,
      aufListeEntfernen: (profil) => _listeKette = _listeKette.then(
        (_) => werkzeuglisteEntfernen(widget.protokoll, profil, ort: widget.werkzeuglisteOrt),
      ),
      aufPrintHinweis: (instanz) => unawaited(_offerPrintNotice(instanz)),
      onPrivilege: _offerAdminWarning,
      startDialogOffen: () => mounted && ModalRoute.of(context)?.isCurrent == false,
    ),
  );

  List<Instanz> get _instanzen => _sitzungen.instanzen;
  int get _profilIndex => _sitzungen.profilIndex;
  Instanz get _aktiv => _sitzungen.aktiv;
  Profil _profilFuer(Instanz instanz) => _sitzungen.profilFuer(instanz);
  Profil get _profil => _sitzungen.profil;
  bool get _mehrere => _sitzungen.mehrere;
  String? get _profilnameAnzeige => _sitzungen.profilnameAnzeige;
  List<Profil> get _alleProfile => _sitzungen.alleProfile;

  MoodleZugang get _moodle => _aktiv.moodle;
  Freigaben get _freigaben => _aktiv.freigaben;
  McpDienst get _dienst => _aktiv.dienst;

  late final TextEditingController _adresse = TextEditingController(
    text: _sitzungen.adresse,
  );
  final _benutzer = TextEditingController();
  final _passwort = TextEditingController();

  LoginMessage? _letzteMeldung;
  int _letzterProfilIndex = 0;
  Anmeldeart _letzteAnmeldeart = Anmeldeart.passwort;
  late String _letzteAdresse = _sitzungen.adresse;
  String _letzterBenutzer = '';
  String _letztesPasswort = '';
  final _messageKey = GlobalKey();

  void _showMessage() {
    final context = _messageKey.currentContext;
    if (context == null || !context.mounted) return;
    // First its end, then its start: a banner taller than the column shows
    // its beginning.
    Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  /// What is missing or wrong in the address, user name and password fields,
  /// shown at the field itself ([_checkLoginFields]); null when nothing is.
  String? _addressError;
  String? _userError;
  String? _passwordError;
  final _adressFokus = FocusNode();
  final _userFocus = FocusNode();
  final _passwordFocus = FocusNode();

  /// Gesetzt, sobald _beenden läuft.
  bool _beendet = false;

  /// Gesetzt, wenn _beenden aufgeräumt hat: Erst dann geht ein Schließwunsch
  /// an das Fenster durch (_fensterEreignis).
  bool _schliessen = false;

  /// Die Anmeldung von _fensterEreignis am Fenster, zum Abmelden.
  ListenerId? _fensterAbo;

  /// Restores the window to its last place and remembers each change; set
  /// once the window is known (_fensterAnmelden).
  WindowPlacementKeeper? _placementKeeper;

  /// Set until the window has been given its remembered place.
  bool _restorePending = false;

  /// Die laufende Version („0.9.4"), für die Update-Prüfung und die
  /// Einstellungen; leer, wenn sie sich nicht lesen lässt.
  String _version = '';

  /// Die beim Start gefundenen Plugins mit der Entscheidung der Lehrkraft
  /// (_pluginSchritt); null, solange nicht gesucht wurde oder die App keine
  /// sucht.
  Plugins? _plugins;

  /// Das Entwicklungs-Plugin, das die Lehrkraft in diesem Lauf anhängen will
  /// (_pluginSchritt); null ohne `--plugin-entwicklung` oder nach Ablehnung.
  EntwicklungsPlugin? _entwicklung;

  void _sitzungGeaendert() {
    _beschaeftigtMelder.value = _sitzungen.beschaeftigt;
    final profilGewechselt = _letzterProfilIndex != _sitzungen.profilIndex;
    _letzterProfilIndex = _sitzungen.profilIndex;
    if (_letzteAnmeldeart != _profil.anmeldeart) {
      _letzteAnmeldeart = _profil.anmeldeart;
      _userError = null;
      _passwordError = null;
    }
    if (_letzteAdresse != _sitzungen.adresse) {
      _letzteAdresse = _sitzungen.adresse;
      if (_adresse.text != _letzteAdresse) {
        _adresse.text = _letzteAdresse;
        _clearFieldErrors();
        _markLoadedAddress();
      }
    } else if (profilGewechselt) {
      _clearFieldErrors();
      _markLoadedAddress();
    }
    if (_letzterBenutzer != _sitzungen.benutzer) {
      _letzterBenutzer = _sitzungen.benutzer;
      if (_benutzer.text != _letzterBenutzer) _benutzer.text = _letzterBenutzer;
    }
    if (_letztesPasswort != _sitzungen.passwort) {
      _letztesPasswort = _sitzungen.passwort;
      if (_passwort.text != _letztesPasswort) _passwort.text = _letztesPasswort;
    }
    final meldung = _sitzungen.meldung;
    if (!identical(meldung, _letzteMeldung)) {
      _letzteMeldung = meldung;
      if (meldung != null) WidgetsBinding.instance.addPostFrameCallback((_) => _showMessage());
    }
    if (mounted) setState(() {});
  }

  // Anmeldestatus und Kopfzeile folgen dem Protokoll: Jede Neuanmeldung oder
  // jedes Verwerfen der Zugangsdaten schreibt dort einen Eintrag.
  void _aktualisieren() {
    if (mounted) setState(() {});
  }

  StreamSubscription<void>? _fokusAbo;

  @override
  void initState() {
    super.initState();
    _letzteAnmeldeart = _profil.anmeldeart;
    _sitzungen.hoererHinzufuegen(_sitzungGeaendert);
    // The address saved last: not valid, it is red from the first frame.
    _markLoadedAddress();
    _adressFokus.addListener(() {
      if (_adressFokus.hasFocus) return;
      if (mounted) _markAddress();
      unawaited(_sitzungen.anmeldeseiteErkennen(adressFehlerVorhanden: _addressError != null));
    });
    WidgetsBinding.instance.addObserver(this);
    _fensterAnmelden();
    widget.protokoll.addListener(_aktualisieren);
    _fokusAbo = widget.fokus?.listen((_) => _fensterZeigen());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fensterAnmelden();
      if (_fensterAbo == null) {
        widget.protokoll.eintrag(
          Art.fehler,
          'Fenster der App nicht ermittelt: Dialoge holen es nicht nach vorn, bis es einmal aktiv war',
        );
      }
      _starten();
      // Not during a build or a frame: Windows reports a new size at once and
      // runs engine tasks while the view resizes, so the first frame would
      // break. A microtask runs as soon as this frame is done, before the
      // runner gets to show the window.
      scheduleMicrotask(_restorePlacement);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _fensterAnmelden(spaet: true);
  }

  /// Meldet _fensterEreignis am Fenster an, sobald es bekannt ist (siehe
  /// appFenster). Läuft beim Aufbau und, falls die App beim Start nicht vorn
  /// war, noch einmal, wenn sie aktiv wird (didChangeAppLifecycleState). Das
  /// ist dann [spaet]: Das Fenster ist schon in Gebrauch und springt nicht
  /// mehr an seine gemerkte Stelle.
  void _fensterAnmelden({bool spaet = false}) {
    if (_fensterAbo != null) return;
    try {
      final fenster = appFenster();
      _fensterAbo = fenster?.addListener(_fensterEreignis);
      if (fenster != null) _placementStart(fenster, restore: !spaet);
    } catch (_) {
      // Ohne Fensterzugriff bleibt das Schließen, wie das Fenster es vorgibt.
    }
  }

  /// Starts remembering the place of the window, the first time the window
  /// is known. With [restore], at start, the window gets its last place first,
  /// after the first frame (_restorePlacement); if the app was not in front
  /// then (appFenster), the window is only known once the app becomes active,
  /// and without [restore]: a window that is already in use would jump.
  void _placementStart(Window fenster, {required bool restore}) {
    if (_placementKeeper != null) return;
    final keeper = WindowPlacementKeeper(
      fenster,
      saved: widget.einstellungen.windowPlacement,
      save: (placement) {
        widget.einstellungen.windowPlacement = placement;
        return widget.einstellungen.speichern();
      },
      failed: (step, error) => widget.protokoll.eintrag(
        Art.fehler,
        switch (step) {
          PlacementStep.restore => 'Fensterlage nicht wiederhergestellt: ${fehlerBeschreibung(error)}',
          PlacementStep.listen || PlacementStep.read =>
            'Fensterlage nicht gelesen, sie wird nicht gemerkt: ${fehlerBeschreibung(error)}',
          PlacementStep.save => 'Fensterlage nicht gespeichert: ${fehlerBeschreibung(error)}',
        },
      ),
    );
    _placementKeeper = keeper;
    if (restore) {
      _restorePending = true;
    } else {
      keeper.listen();
    }
  }

  /// Listens only afterwards: what restoring moves is not a change to remember.
  void _restorePlacement() {
    final keeper = _placementKeeper;
    if (!mounted || !_restorePending || keeper == null) return;
    _restorePending = false;
    keeper
      ..restore()
      ..listen();
  }

  /// Eine zweite Anmeldung hat die App gestartet: Das Fenster kommt aus dem
  /// Hintergrund, auch aus der Minimierung. Anders als _nachVorn bleibt es
  /// nicht oben, sondern verhält sich wie jedes andere Fenster.
  Future<void> _fensterZeigen() async {
    try {
      final fenster = appFenster();
      if (fenster == null) return;
      if (fenster.isMinimized) fenster.restore();
      fenster.show();
      fenster.focus();
    } catch (_) {
      // Ohne Fensterzugriff bleibt das Fenster, wie es ist.
    }
  }

  /// Der Start in fester Reihenfolge: Update der App, Prüfung je Plugin
  /// (Schnittstelle, Update), Zustimmung zu Plugins, ihr Start, KI-Werkzeuge
  /// einrichten, anmelden, dann der MCP-Server (_mcpStarten); die
  /// Reihenfolge der ersten Schritte steht in startBisAnmeldung, der Start
  /// der Server in mcpServerStarten. Nur
  /// ausdrücklich gebundene Debug-Testprofile melden sich vor einem wartenden
  /// Einrichtungsdialog an, damit ihr MCP-Server für den Live-Test bereitsteht.
  /// Die Einrichtung selbst bleibt erforderlich und wird nicht automatisch
  /// geändert.
  ///
  /// Die Update-Prüfung steht davor: Ein Update bringt auch neue Skills;
  /// würde die App vorher einrichten, installierte sie die Version, die
  /// gleich ersetzt wird. Und weil der MCP-Server zuletzt startet, hängt zu
  /// diesem Zeitpunkt noch keine Sitzung eines KI-Werkzeugs an der App.
  Future<void> _starten() async {
    _standAnbieten();
    _sitzungen.freigabestufenProtokollieren();
    final ausgang = await startBisAnmeldung(
      update: _updateSchritt,
      pluginPruefung: _pluginPruefSchritt,
      pluginZustimmung: _pluginSchritt,
      pluginsStarten: _pluginsStarten,
      einrichtungUndAnmeldung: () => testprofilVorEinrichtungStarten(
        gebunden: _sitzungen.hatTestprofilGebunden,
        anmelden: _sitzungen.testprofileStarten,
        einrichtungPruefen: _einrichtungPruefen,
      ),
      weiter: () => mounted,
    );
    switch (ausgang) {
      case StartAusgang.beenden:
        await _beenden();
        return;
      case StartAusgang.abgebrochen:
        // Ist die Oberfläche fort, endet die App: Kein Plugin bleibt zurück.
        if (!mounted) await widget.laufendePlugins?.beenden();
        return;
      case StartAusgang.bereit:
        break;
    }
    if (!mounted) return;
    await _sitzungen.startAnmeldung();
    _retryPrintNotices();
    if (!mounted) return;
    _praesenzAnbieten();
  }

  /// Zeigt der Brücke schon während des Starts, wie es um jedes Profil steht,
  /// damit `status` nie warten muss (#526).
  void _standAnbieten() {
    unawaited(
      appStandAnbieten(standardKanalOrt, _sitzungen.profilStaende).then<void>(
        (_) {},
        onError: (Object e) => widget.protokoll.eintrag(Art.fehler, 'Stand der Profile nicht angeboten (${e.runtimeType})'),
      ),
    );
  }

  bool _praesenzAngeboten = false;

  /// Zeigt der Brücke, dass die App läuft, auch wenn ein Profil nicht angemeldet
  /// ist: Dann antwortet sie sofort „nicht angemeldet“, statt auf die Anmeldung
  /// zu warten (#526). Erst nach den automatischen Anmeldungen beim Start: Vorher
  /// wäre ein Profil, das sich gerade anmeldet, fälschlich als nicht angemeldet
  /// gemeldet. Ein Fehler hier ändert nichts am Start.
  void _praesenzAnbieten() {
    if (_praesenzAngeboten) return;
    _praesenzAngeboten = true;
    unawaited(
      appPraesenzAnbieten(standardKanalOrt, nichtAngemeldet: _nichtAngemeldetAngefragt).then<void>(
        (_) {},
        onError: (Object e) => widget.protokoll.eintrag(Art.fehler, 'Anwesenheit der App nicht angezeigt (${e.runtimeType})'),
      ),
    );
  }

  /// Das Update der App beim Start. Liefert true, wenn ein Installer läuft und
  /// die App sich beenden muss.
  Future<bool> _updateSchritt() async {
    _version = await _eigeneVersion();
    if (_version.isEmpty) return false;
    final verfehlt = await updateStandMelden(widget.einstellungen, _version, widget.protokoll);
    if (!mounted || (!widget.updatefaehig && widget.updatePaket == null)) return false;
    // Linux: Die Installation lief ohne Fenster; hier erfährt es die Lehrkraft.
    if (verfehlt != null && widget.selfUpdate != null) {
      await updateNichtInstalliert(context,
          version: verfehlt, eigene: _version, sicherung: widget.selfUpdate!.backup());
      if (!mounted) return false;
    }
    return updateSchritt(
      context,
      einstellungen: widget.einstellungen,
      protokoll: widget.protokoll,
      eigene: _version,
      paket: widget.updatePaket,
      selfUpdate: widget.selfUpdate,
      imBrowserOeffnen: imBrowserOeffnen,
    );
  }

  /// Ohne Version keine Update-Prüfung: Was sich mit nichts vergleichen
  /// lässt, wird nicht angeboten.
  Future<String> _eigeneVersion() async {
    try {
      return versionOhneBuild(await PackageInfo.fromPlatform());
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Version nicht lesbar (${e.runtimeType})',
      );
      return '';
    }
  }

  /// The category the settings showed last, for this run of the app.
  final _einstellungenZuletzt = ValueNotifier<SettingsCategory?>(null);

  /// Mirrors [_beschaeftigt] for the open settings, which do not rebuild with
  /// this page.
  final _beschaeftigtMelder = ValueNotifier<bool>(false);

  /// Das Angebot an Plugins (E46), einmal je Lauf.
  late final _marketplace = Marketplace(widget.protokoll);

  /// The settings, from the gear in the title bar; the i-icon opens them on
  /// „Über moocp“ ([kategorie]).
  Future<void> _einstellungenZeigen({SettingsCategory? kategorie}) async {
    final ergebnis = await showDialog<EinstellungenErgebnis>(
      context: context,
      useSafeArea: false,
      builder: (_) => EinstellungenDialog(
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
        eigene: _version,
        updateMoeglich: widget.updatefaehig || widget.updatePaket != null,
        updatePaket: widget.updatePaket,
        selfUpdate: widget.selfUpdate,
        imBrowserOeffnen: imBrowserOeffnen,
        sitzungLaeuft: _dienst.laeuft,
        profilname: _profilnameAnzeige,
        mcpName: _mehrere ? _profil.mcpName : null,
        profilLoeschenMoeglich: widget.instanzErstellen != null || _mehrere,
        weitereInstanzMoeglich: widget.instanzErstellen != null,
        plugins: _plugins,
        profile: _alleProfile,
        aktuellesProfil: _profil,
        laufendePlugins: widget.laufendePlugins,
        appNeustarten: _appNeustarten,
        pluginAblage: widget.laufendePlugins?.ablage,
        pluginsOrdner: Directory(pluginsOrdner),
        marketplace: _marketplace,
        pluginUpdatefaehig: widget.pluginUpdatefaehig,
        moodle: _moodle,
        printPreparation: _aktiv.printPreparation,
        einrichtungPruefen: zweiteInstanz ? null : _einrichtungsstand,
        pluginSkillsSynchronisieren: _pluginSkillsSynchronisieren,
        onEinrichtungGeprueft: (stand) {
          // As after the dialog: what the teacher has seen does not open it
          // again at the next start.
          if (stand != null && stand.bereit) unawaited(_skillFehlerGesehenMerken());
        },
        beschaeftigt: _beschaeftigtMelder,
        lastCategory: _einstellungenZuletzt,
        initialCategory: kategorie,
      ),
    );
    if (!mounted) return;
    switch (ergebnis) {
      case EinstellungenErgebnis.beenden:
        await _beenden();
      case EinstellungenErgebnis.einrichten:
        await _einrichtungPruefen(immer: true);
      case EinstellungenErgebnis.profilLoeschen:
        await _sitzungen.profilLoeschen();
      case EinstellungenErgebnis.profilHinzufuegen:
        await _profilBearbeiten(neu: true);
      case EinstellungenErgebnis.fertig:
      case null:
        break;
    }
  }

  /// Startet moocp neu, etwa damit ein frisch zugestimmtes Plugin läuft (#539):
  /// Das Hilfsprogramm wartet auf das Ende dieser App und startet sie dann
  /// (plattform/neustart.dart); beendet wird auf dem regulären Weg
  /// (_beenden: Plugins zu, Arbeitsordner geleert). Läuft gerade Arbeit oder
  /// wartet eine Freigabe, fragt die App vorher noch einmal.
  Future<void> _appNeustarten() async {
    if (_beendet) return;
    if (_sitzungen.arbeitLaeuft) {
      final ja = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Trotzdem neu starten?'),
          content: const SizedBox(
            width: 460,
            child: Text(
              'moocp arbeitet gerade, oder eine Freigabe wartet auf Ihre Antwort. '
              'Ein Neustart bricht das ab.',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Trotzdem neu starten')),
          ],
        ),
      );
      if (ja != true || !mounted || _beendet) return;
    }
    try {
      await appNeustartVorbereiten();
    } catch (e) {
      widget.protokoll.eintrag(Art.fehler, 'Neustart nicht gestartet (${e.runtimeType})');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('moocp ließ sich nicht neu starten. Bitte beenden und selbst starten.')),
        );
      }
      return;
    }
    widget.protokoll.eintrag(Art.info, 'moocp wird neu gestartet');
    await _beenden();
  }

  final _angefragt = <String, DateTime>{};

  /// Ein KI-Werkzeug hat ein Profil angefragt, das nicht angemeldet ist (die
  /// Brücke hat es sofort abgewiesen): Die Lehrkraft erfährt es, statt zu
  /// raten, warum nichts passiert (#526). Je Profil höchstens einmal je Minute.
  void _nichtAngemeldetAngefragt(String mcpName) {
    // Der Endpunkt lauscht länger, als die Seite lebt.
    if (!mounted) return;
    final jetzt = DateTime.now();
    final zuletzt = _angefragt[mcpName];
    if (zuletzt != null && jetzt.difference(zuletzt) < const Duration(minutes: 1)) return;
    _angefragt[mcpName] = jetzt;
    Instanz? instanz;
    for (final i in _instanzen) {
      if (i.dienst.profil.mcpName == mcpName) instanz = i;
    }
    // Ein angemeldetes Profil hat einen Server und wird nie abgewiesen; eine
    // Meldung dazu kommt von einem Rennen beim Start und ist hier überholt.
    if (instanz != null && instanz.moodle.angemeldet) return;
    final name = instanz == null ? mcpName : _profilFuer(instanz).name;
    widget.protokoll.eintrag(Art.info, 'Ein KI-Werkzeug hat das nicht angemeldete Profil $name angefragt');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 15),
        content: Text('Ein KI-Werkzeug braucht das Profil „$name“, es ist nicht angemeldet. Bitte in moocp bei diesem Profil anmelden.'),
      ),
    );
  }

  /// Schließen läuft über _beenden, damit der Arbeitsordner geleert wird:
  /// Der Schließwunsch (Knopf im Fensterrahmen, Alt+F4) wird angehalten, bis
  /// _beenden aufgeräumt hat und das Fenster selbst schließt. Angehalten wird
  /// sofort, noch in diesem Aufruf; später nähme das Fenster es nicht mehr an.
  void _fensterEreignis(WindowEvent ereignis) {
    if (ereignis is! WindowCloseRequestedEvent || _schliessen) return;
    ereignis.request.cancel();
    unawaited(_beenden());
  }

  /// Der einzige Weg aus der App, über das Fenster wie über den Dialog
  /// „KI-Werkzeuge einrichten": Arbeitsordner leeren, dann schließen. Was sich
  /// nicht löschen lässt, weil es in Benutzung ist, leert der nächste Start.
  ///
  /// Geschlossen wird auf dem Weg, den Windows selbst nimmt (WM_CLOSE, dann
  /// WM_DESTROY): Die Engine baut sich ab, solange die Nachrichtenschleife
  /// noch läuft. Wer stattdessen nur die Schleife beendet, erreicht das nicht:
  /// windows/runner/main.cpp ruft dann CoUninitialize, und erst danach baut
  /// sich die Engine ab. Das endet mit einer Zugriffsverletzung in
  /// flutter_windows.dll, und für den Fehlerbericht hält Windows das Fenster
  /// gut fünf Sekunden stehen. Auf dem Weg über WM_CLOSE ist die App nach
  /// einer halben Sekunde zu, ohne Absturz (gemessen).
  Future<void> _beenden() async {
    // close() unten meldet das Schließen noch einmal (_fensterEreignis).
    if (_beendet) return;
    _beendet = true;
    try {
      // Eine laufende SSO-Anmeldung zuerst abbrechen und abwarten: Browser zu,
      // Profil im Arbeitsordner gelöscht, bevor er geleert wird.
      await _sitzungen.ssoVorBeendenAbbrechen();
      // Zuerst die Plugins: Verbindung zu, Prozess beendet, nach drei
      // Sekunden hart (laufende_plugins.dart).
      await widget.laufendePlugins?.beenden();
      final geblieben = widget.arbeitsordner.leeren();
      widget.protokoll.eintrag(
        Art.info,
        geblieben == 0
            ? 'App beendet, Arbeitsordner geleert'
            : 'App beendet, $geblieben Einträge im Arbeitsordner in Benutzung, der nächste Start leert sie',
      );
    } catch (e, st) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Arbeitsordner leeren: ${fehlerBeschreibung(e, st)}',
      );
    } finally {
      await _sitzungen.speichernVorBeendenAbwarten();
      try {
        // A move just before closing is still waiting for its save.
        await _placementKeeper?.flush().timeout(const Duration(seconds: 2));
      } catch (_) {
        // A failed save is already in the log; here only the waiting counts.
      }
      _schliessen = true;
      appFenster()?.close();
    }
  }

  Future<void> _profilBearbeiten({bool neu = false}) async {
    if (_sitzungen.beschaeftigt) return;
    final aktuell = neu ? null : _profil;
    final ergebnis = await showDialog<Object>(
      context: context,
      builder: (_) => ProfileDialog(profil: aktuell, port: _sitzungen.naechsterFreierPort()),
    );
    if (!mounted) return;
    if (ergebnis == ProfileDialog.loeschen) {
      await _sitzungen.profilLoeschen();
      return;
    }
    if (ergebnis is! Profil) return;
    await _sitzungen.profilUebernehmen(ergebnis);
  }

  Future<void> _nachVorn(bool an) async {
    try {
      final fenster = appFenster();
      if (fenster == null) return;
      if (an) {
        if (fenster.isMinimized) fenster.restore();
        fenster.show();
        fenster.isAlwaysOnTop = true;
        fenster.focus();
      } else {
        fenster.isAlwaysOnTop = false;
      }
    } catch (_) {
      // Ohne Fensterzugriff bleibt der Dialog trotzdem offen.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sitzungen.hoererEntfernen(_sitzungGeaendert);
    _sitzungen.dispose();
    _printRetryTimer?.cancel();
    final abo = _fensterAbo;
    if (abo != null) appFenster()?.removeListener(abo);
    _placementKeeper?.dispose();
    widget.protokoll.removeListener(_aktualisieren);
    _fokusAbo?.cancel();
    _adressFokus.dispose();
    _userFocus.dispose();
    _passwordFocus.dispose();
    _adresse.dispose();
    _benutzer.dispose();
    _passwort.dispose();
    _einstellungenZuletzt.dispose();
    _beschaeftigtMelder.dispose();
    super.dispose();
  }

  /// Checks the fields of a login the teacher starts herself, before anything
  /// is saved or sent, and shows each problem at its field; the first such
  /// field gets the focus. Nothing has reached Moodle then, so the password
  /// stays in its field and the profile keeps its saved address (E7: a failed
  /// login changes nothing). [password]: the login with user name and
  /// password; without it only the address counts (login in the browser).
  bool _checkLoginFields({required bool password}) {
    final addressError = Instanzadresse.inputProblem(_adresse.text);
    final userError = password && _benutzer.text.trim().isEmpty ? 'Bitte den Benutzernamen eintragen.' : null;
    final passwordError = password && _passwort.text.isEmpty ? 'Bitte das Passwort eintragen.' : null;
    setState(() {
      _addressChecked = true;
      _addressError = addressError;
      _userError = userError;
      _passwordError = passwordError;
    });
    final firstWrong = addressError != null
        ? _adressFokus
        : userError != null
        ? _userFocus
        : passwordError != null
        ? _passwordFocus
        : null;
    firstWrong?.requestFocus();
    return firstWrong == null;
  }

  /// Once set, the address field is checked while the teacher types
  /// ([_markAddress]); until then typing shows no error.
  bool _addressChecked = false;

  /// A filled-in address that is not valid keeps both login buttons disabled:
  /// the field says why, in red, from the first time the teacher leaves it,
  /// presses Enter or tries to log in, and from then on while she types. An
  /// empty field only shows its hint.
  void _markAddress() => setState(_updateAddressMark);

  void _updateAddressMark() {
    final empty = _adresse.text.trim().isEmpty;
    // Leaving an empty field does not turn the first character red.
    _addressChecked = _addressChecked || !empty;
    _addressError = empty ? null : Instanzadresse.inputProblem(_adresse.text);
  }

  /// Whether the address field holds an address a login can go to.
  bool get _addressUsable => Instanzadresse.inputProblem(_adresse.text) == null;

  /// Whether "Anmelden" (and Enter in the password field) makes sense now:
  /// nothing else running, not logged in, and address, user name and password
  /// filled in.
  bool get _passwordLoginPossible =>
      _sitzungen.eingerichtet &&
      !_sitzungen.beschaeftigt &&
      !_sitzungen.wartet &&
      !_sitzungen.rememberWriting &&
      !_moodle.angemeldet &&
      _addressUsable &&
      _benutzer.text.trim().isNotEmpty &&
      _passwort.text.isNotEmpty;

  void _clearFieldErrors() {
    _addressChecked = false;
    _addressError = null;
    _userError = null;
    _passwordError = null;
  }

  /// A loaded address that is not valid is red and checked while the teacher
  /// types; a valid one is checked like a typed one, from the first time she
  /// leaves the field, so replacing it does not turn the first character red.
  void _markLoadedAddress() {
    final empty = _adresse.text.trim().isEmpty;
    _addressError = empty ? null : Instanzadresse.inputProblem(_adresse.text);
    _addressChecked = _addressError != null;
  }

  Future<void> _anmeldenKlick() async {
    if (_sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting) return;
    if (!_checkLoginFields(password: true)) return;
    await _sitzungen.anmelden();
  }

  Future<void> _ssoAnmeldenKlick() async {
    if (_sitzungen.beschaeftigt || _moodle.angemeldet) return;
    if (!_checkLoginFields(password: false)) return;
    await _sitzungen.ssoAnmelden();
  }

  /// The warning about site administration (#328): once per sign-in, for any
  /// profile, also one signed in in the background.
  void _offerAdminWarning(Instanz instanz) {
    if (!mounted || _beendet || !instanz.privileges.takeWarning()) return;
    unawaited(showSiteAdminWarning(context, profileName: _mehrere ? _profilFuer(instanz).name : null));
  }

  /// The notice about the print preparation (E44): once per verdict and
  /// profile, only for the profile on screen, never above another dialog.
  late final _printNotices = PrintPreparationNotices(
    settings: widget.einstellungen,
    save: () async {
      try {
        await widget.einstellungen.speichern();
      } catch (e) {
        widget.protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
      }
    },
    canShow: () => mounted && _sitzungen.eingerichtet && !_beendet && (ModalRoute.of(context)?.isCurrent ?? true),
    show: (inhalt) => showPrintPreparationNotice(context, inhalt),
    canSearch: () => (widget.updatefaehig || widget.updatePaket != null) && _version.isNotEmpty,
    openSettings: () => _einstellungenZeigen(kategorie: SettingsCategory.printPreparation),
    search: (occasion, {required agreed}) async {
      final beenden = await updateSchritt(
        context,
        einstellungen: widget.einstellungen,
        protokoll: widget.protokoll,
        eigene: _version,
        sitzungLaeuft: _dienst.laeuft,
        occasion: occasion,
        agreedOnce: agreed,
        paket: widget.updatePaket,
        selfUpdate: widget.selfUpdate,
        imBrowserOeffnen: imBrowserOeffnen,
      );
      if (beenden && mounted) await _beenden();
    },
  );

  Timer? _printRetryTimer;

  Future<void> _offerPrintNotice(Instanz instanz) async {
    if (!mounted) return;
    final outcome = await _printNotices.offer(
      profileId: instanz.dienst.profil.kennung,
      state: instanz.printPreparation.state.value,
      active: identical(instanz, _aktiv),
      profileName: _mehrere ? _profilFuer(instanz).name : null,
    );
    // Another dialog is open or the start is not through: look again soon.
    if (outcome == NoticeOutcome.blocked && mounted) {
      _printRetryTimer?.cancel();
      _printRetryTimer = Timer(const Duration(seconds: 3), _retryPrintNotices);
    }
  }

  void _retryPrintNotices() {
    if (!mounted) return;
    unawaited(_offerPrintNotice(_aktiv));
  }

  @override
  Widget build(BuildContext context) {
    // Je Profil ein Freigabe-Dialog: Anfragen eines weiteren Profils erscheinen
    // sonst bei niemandem und liefen nur bis zur Frist.
    return Stack(
      children: [
        for (final i in _instanzen)
          FreigabeDialoge(
            key: ValueKey(i.dienst.profil.kennung),
            freigaben: i.freigaben,
            profilname: _mehrere ? _profilFuer(i).name : null,
            mcpName: _mehrere ? _profilFuer(i).mcpName : null,
            nachVorn: _nachVorn,
            child: const SizedBox.shrink(),
          ),
        // Die Dialoge der Plugins, für alle Profile zusammen: Ein Plugin
        // läuft einmal je App.
        if (widget.laufendePlugins?.dialoge case final dialoge?)
          PluginDialogAnzeige(
            dialoge: dialoge,
            nachVorn: _fensterZeigen,
            child: const SizedBox.shrink(),
          ),
        _seite(context),
      ],
    );
  }

}
