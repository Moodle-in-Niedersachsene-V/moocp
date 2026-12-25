// Der MCP-Server der App: je Instanzprofil ein Endpunkt, den nur das eigene
// Betriebssystem-Konto erreicht (mcp/kanal.dart), und darüber MCP als
// JSON-RPC, eine Verbindung je Sitzung.
//
// Es gibt keinen Port auf 127.0.0.1 und keinen Zugangsschlüssel: Ein Port sagt
// nicht, wer ihn bedient, und ein Schlüssel, den ein KI-Werkzeug an die
// Adresse schickt, die gerade lauscht, läge bei dem, der sie zuerst belegt
// (E6). Wer verbunden ist, hat die Prüfung der Gegenstelle bestanden, bevor
// irgendetwas von ihm gelesen wird.
//
// Die Werkzeuge sind die einzige Schnittstelle zu Moodle. Es gibt kein
// Werkzeug, das beliebigen Code ausführt oder beliebige Adressen anfragt --
// was nicht als Werkzeug existiert, kann das Modell nicht tun.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show Listenable;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:path/path.dart' as p;

import '../einstellungen.dart';
import '../einstellungen_ort.dart';
import '../freigabe.dart';
import '../codewarnung.dart' show Codewarnung;
import '../moodle/codeausnahme.dart' show CodewarnungAusgang, codewarnungFragen;
import '../datenschutzwarnung.dart' show DatenschutzAusgang, Datenschutzwarnung, Fund, HerkunftArt, protokollPlatzhalterName, protokollPlatzhalterPfad;
import '../profil.dart';
import 'kanal.dart';
import 'bereiche/aktivitaetsinhalte.dart';
import 'bereiche/bildschirmfoto.dart';
import 'bereiche/buecher.dart';
import 'bereiche/fragen.dart';
import 'bereiche/foren.dart';
import 'bereiche/glossar.dart';
import 'bereiche/gruppierungen.dart';
import 'bereiche/voraussetzungen.dart';
import 'bereiche/konventionen.dart';
import 'bereiche/kurs_aenderungen.dart';
import 'bereiche/course_blocks.dart';
import 'bereiche/kursbadges.dart';
import 'bereiche/lernlandkarten.dart';
import 'bereiche/letter_steps.dart';
import 'bereiche/sicherung_wiederherstellung.dart';
import 'bereiche/status_lesen.dart';
import 'bereiche/submission_block.dart';
import 'bereiche/tests.dart';
import 'bereiche/uebertragen.dart';
import 'werkzeug_aufrufe.dart';
import 'werkzeug_bereich.dart';
import 'werkzeugquelle.dart';
import 'testbetrieb.dart';
import '../testzugang.dart';
import '../moodle/fragetyp_notizen.dart';
import '../moodle/instance_offer.dart';
import '../moodle/moodle_zugang.dart';
import '../moodle/sicherung.dart';
import '../moodle/script_template.dart';
import 'bereiche/scripts.dart';
import '../print_preparation/state.dart' show PrintPreparationState;
import '../protokoll.dart';


class McpDienst implements AufrufKontext {
  McpDienst(
    this.einstellungen,
    this.moodle,
    this.protokoll,
    this.freigaben,
    this.arbeitsordner, {
    required this.profil,
    this.testzugang,
    this.sicherungsordner,
    this.uebertragungsprotokollPfad,
    this.antwortfrist = const Duration(minutes: 1),
    this.antwortTimer = Timer.new,
    this.werkzeugquellen = const [],
    this.schucuVorlagen,
    this.notizenOrdner,
    this.fragenSicherungsOrdner,
    this.fragetypNotizGeliefert,
    this.kanal,
    this.werkzeugAenderung,
    this.version = 'unbekannt',
    this.angebotsFrist = const Duration(seconds: 4),
    this.scriptOffers,
    this.printPreparationState,
  });

  /// Current state of the print preparation on this instance (E44), for `status`.
  final PrintPreparationState? Function()? printPreparationState;

  /// The script templates of a profile's plugins (E51); without it none.
  final List<ScriptOffer> Function(String profilKennung)? scriptOffers;

  /// How long a new session waits for the instance offer (E47) before it gets
  /// its tool list. Shorter than the bridge waits for tools/list; an offer that
  /// arrives later is reported as a changed list.
  final Duration angebotsFrist;

  /// Die Version der App, wie sie in `pubspec.yaml` steht. Der Server nennt sie
  /// im `initialize` als `serverInfo`; die Brücke reicht diese Antwort an den
  /// Client durch (bruecke.dart), also zeigt jedes KI-Werkzeug dieselbe Version.
  final String version;

  final Einstellungen einstellungen;

  /// Wo der Endpunkt dieses Servers liegt; ohne Angabe der des Systems
  /// ([standardKanalOrt]), zum Zeitpunkt des Starts.
  final KanalOrt? kanal;
  final Testzugang? testzugang;

  /// Das Instanzprofil dieses Servers (E31): Port, Name und Adresse kommen von dort.
  Profil profil;
  @override
  final MoodleZugang moodle;
  @override
  final Protokoll protokoll;
  final Freigaben freigaben;

  /// Pfad des Arbeitsordners (arbeitsordner.dart).
  @override
  final String arbeitsordner;

  final _kartenKontexte = KartenKontexte();


  /// Speicherort und Antwortfrist des Servers; Hintergrundvorgänge laufen danach weiter.
  final String? sicherungsordner;
  final Duration antwortfrist;

  /// Stellt die [antwortfrist] (Vorgabe: die Uhr des Rechners); ein Test lässt
  /// sie damit selbst ablaufen (WerkzeugBereich.antwortTimer, #502).
  final Timer Function(Duration dauer, void Function() ausloesen) antwortTimer;

  /// Abweichender Protokollpfad für isolierte MCP-Vertragstests.
  final String? uebertragungsprotokollPfad;

  /// Quellen weiterer Werkzeuge neben den eingebauten (werkzeugquelle.dart).
  /// Jede Sitzung und die Werkzeugliste für die Brücke fragen dieselben
  /// Quellen; die eingebauten Werkzeuge bleiben fester Code und laufen nicht
  /// darüber.
  final List<WerkzeugQuelle> werkzeugquellen;

  /// Meldet, dass sich die Werkzeuge der [werkzeugquellen] geändert haben
  /// könnten (ein Plugin verbunden, getrennt, ein- oder ausgeschaltet). Der
  /// Server liest dann die Quellen neu und sagt jedem verbundenen Client
  /// `notifications/tools/list_changed`, wenn die Liste dieser Sitzung sich
  /// wirklich ändert; ohne Änderung schweigt er. Ohne Angabe bleibt die Liste
  /// einer Sitzung, wie sie beim Verbinden war.
  final Listenable? werkzeugAenderung;

  /// Lädt die CD-Vorlagen der SchuCu-Tabelle für lernsituation_pruefen,
  /// Schulform -> HTML (lernsituation_pruefung.dart, schucuVorlagenDateien).
  /// Sie sind Assets der App; laden kann sie nur Flutter, deshalb kommt der
  /// Zugriff von main.dart. Ohne ihn meldet das Werkzeug, dass sie fehlen.
  final Future<Map<String, String>> Function()? schucuVorlagen;

  /// Lokale Fragetyp-Notizen dieses Profils (E38); ohne Angabe der dauerhafte
  /// Ordner der App je Profil, außerhalb des Arbeitsordners.
  final String? notizenOrdner;

  /// Ordner der XML-Sicherungen vor dem Löschen von Fragen (E9); ohne Angabe
  /// der dauerhafte Ordner der App je Profil, außerhalb des Arbeitsordners.
  final String? fragenSicherungsOrdner;

  String get _fragenSicherungen => fragenSicherungsOrdner ?? p.join(einstellungenOrdner, 'fragen-sicherungen', profil.kennung);

  /// Die mit dem Skill gelieferte Notiz zu einem Typ (Asset der App; laden kann
  /// sie nur Flutter, deshalb kommt der Zugriff von main.dart).
  final Future<String?> Function(String typ)? fragetypNotizGeliefert;

  late final FragetypNotizen _notizen = FragetypNotizen(
    lokalerOrdner: notizenOrdner ?? p.join(einstellungenOrdner, 'fragetyp-notizen', profil.kennung),
    geliefert: fragetypNotizGeliefert ?? (_) async => null,
  );

  /// Der Nachweis für eine Notiz nach bestandener Probe; ein Fehler dabei
  /// ändert nichts am Urteil über die Frage.
  void _nachweis(String typ, String xml, String? moodleVersion) {
    try {
      _notizen.nachweis(typ, xml, moodleVersion);
    } on MoodleFehler {
      // Ein Typname außerhalb des erlaubten Musters bekommt keine Notiz.
    } on FileSystemException {
      // Ohne Nachweis gibt es keine Notiz; die Frage bleibt, wie sie ist.
    }
  }

  late final _testbetrieb = Testbetrieb(moodle, freigaben, arbeitsordner, sicherungsordner ?? sicherungenOrdner);
  late final _aufrufe = WerkzeugAufrufe(
    protokoll,
    freigaben,
    ausfuehren: (name, args, aufruf) => _testbetrieb.ausfuehren(
      profil,
      testzugang ?? Testzugang.fuer(profil),
      name,
      args,
      aufruf,
    ),
  );

  /// What the instance of this profile does not offer (E47), found out after
  /// each login.
  InstanceOffer _offer = InstanceOffer.unknown;
  Future<void>? _offerProbe;

  /// Counts the probes and logouts: the result of an overtaken probe no longer
  /// counts.
  int _offerCounter = 0;

  KanalLauscher? _lauscher;
  StreamSubscription<KanalVerbindung>? _annahme;
  final _sitzungen = <_Sitzung>{};

  /// Ob der Server lauscht.
  bool get laeuft => _lauscher != null;

  /// Die Profile der gerade laufenden Server nach ihrem Port: eine Naht für
  /// die Tests, die ihren Client mit der Nummer des Profils verbinden.
  static final _laufendeNamen = <int, String>{};

  /// Der Profilname des laufenden Servers, dessen Profil [port] hat; nur für
  /// die Tests (test/mcp_client.dart).
  static String? kanalNameFuerTest(int port) => _laufendeNamen[port];

  /// Startet den Server. Wann, entscheidet der Start der App: erst nach
  /// Einrichtung und Anmeldung (anmeldung.dart, mcpServerStarten; E13).
  Future<void> starten() async {
    if (_lauscher != null) return;
    _testbetrieb.beginnen();
    freigaben.ohneKlicks =
        (a) => _testbetrieb.ohneKlicks(profil, testzugang ?? Testzugang.fuer(profil), a);
    final name = profil.mcpName;
    final l = await (kanal ?? standardKanalOrt).lauschen(
      name,
      abgewiesen: (grund) => protokoll.eintrag(Art.gesperrt, 'MCP-Verbindung abgewiesen: $grund'),
      hinweis: (text) => protokoll.eintrag(Art.info, 'MCP-Kanal ($name): $text'),
    );
    _lauscher = l;
    _laufendeNamen[profil.port] = name;
    werkzeugAenderung?.addListener(_werkzeugeAbgleichen);
    moodle.anmeldeHoererHinzufuegen(_probeOffer);
    moodle.abmeldeHoererHinzufuegen(_forgetOffer);
    if (moodle.anmeldungBesteht) _probeOffer();
    _annahme = l.verbindungen.listen(
      _verbindungAufnehmen,
      // Der Kanal kann nicht weiter lauschen (Windows: keine neue Pipe-Instanz):
      // Der Server gilt als beendet, statt als laufend zu erscheinen.
      onError: (Object e) {
        protokoll.eintrag(Art.fehler, 'MCP-Kanal beendet (${profil.mcpName}): ${e is KanalFehler ? e.text : e.runtimeType}');
        _lauscher = null;
      },
    );
    protokoll.eintrag(Art.info, 'MCP-Server läuft auf dem Kanal des Kontos ($name)');
  }

  /// Eine geprüfte Verbindung ist eine MCP-Sitzung mit eigenem Server (wie
  /// vorher je Sitzung einer): Werkzeuge, Freigaben und Protokoll sind für
  /// alle dieselben, die Verbindung bestimmt nur, wer gerade fragt. Endet sie,
  /// bricht das laufende Aufrufe ab -- ein offener Freigabedialog schließt
  /// sich (E4).
  Future<void> _verbindungAufnehmen(KanalVerbindung v) async {
    await _offerProbe?.timeout(angebotsFrist, onTimeout: () {});
    if (_lauscher == null) return v.schliessen();
    final quellen = _Quellenstand(_offer);
    final server = _erzeugen(quellenstand: quellen, offer: _offer);
    final aus = StreamController<List<int>>();
    final transport = _SitzungsTransport(stream: v.eingang, sink: aus.sink);
    final eintrag = _Sitzung(server, v, transport, quellen);
    _sitzungen.add(eintrag);
    aus.stream.listen(v.senden);
    server.server.onclose = () {
      _sitzungen.remove(eintrag);
      unawaited(aus.close());
      unawaited(v.schliessen());
    };
    try {
      await server.connect(transport);
    } catch (_) {
      _sitzungen.remove(eintrag);
      unawaited(aus.close());
      await v.schliessen();
    }
  }

  /// Die Werkzeugliste für die Brücke (bruecke.dart, Werkzeugliste;
  /// `moocp.exe --werkzeugliste`, main.dart): was der Server einem Client auf
  /// initialize und tools/list antwortet, und die Protokollversionen, die er
  /// beim initialize annimmt. Gefragt wird er über einen Stream im Speicher
  /// statt über HTTP -- so steht darin genau, was ein Client bekäme, ohne dass
  /// der Server lauschen oder die App angemeldet sein muss: Die Werkzeuge
  /// hängen von keinem der beiden ab.
  Future<Map<String, dynamic>> werkzeugliste() async => _werkzeugliste(_erzeugen(protokollieren: false));

  /// Die Namen der eingebauten Werkzeuge, ohne die der [werkzeugquellen]:
  /// Gegen sie prüft der Start eines Plugins dessen Werkzeugnamen.
  Future<Set<String>> eingebauteWerkzeugnamen() async {
    final liste = await _werkzeugliste(_erzeugen(protokollieren: false, mitQuellen: false));
    return {
      for (final t in (liste['tools'] as Map)['tools'] as List) (t as Map)['name'] as String,
    };
  }

  Future<Map<String, dynamic>> _werkzeugliste(McpServer server) async {
    final hin = StreamController<List<int>>();
    final zurueck = StreamController<List<int>>();
    final antworten = <int, Completer<Map<String, dynamic>>>{
      1: Completer(),
      2: Completer(),
    };
    zurueck.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((zeile) {
          final n = jsonDecode(zeile);
          final c = n is Map ? antworten[n['id']] : null;
          if (c != null && !c.isCompleted) {
            c.complete((n as Map).cast<String, dynamic>());
          }
        });
    void senden(Map<String, Object?> n) =>
        hin.add(utf8.encode('${jsonEncode(n)}\n'));
    Future<Map<String, dynamic>> ergebnis(int id) async {
      final n = await antworten[id]!.future.timeout(
        const Duration(seconds: 10),
      );
      return (n['result'] as Map).cast<String, dynamic>();
    }

    try {
      await server.connect(
        IOStreamTransport(stream: hin.stream, sink: zurueck.sink),
      );
      senden({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {
          'protocolVersion': latestInitializationProtocolVersion,
          'capabilities': <String, Object?>{},
          'clientInfo': {'name': 'moocp-werkzeugliste', 'version': '1'},
        },
      });
      final initialize = await ergebnis(1);
      senden({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
      senden({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
      final tools = await ergebnis(2);
      return {
        // Die Versionen, die der Server beim initialize annimmt -- ohne die
        // zustandslosen, die es ohne initialize gibt (_oninitialize in
        // mcp_dart).
        'versionen': [
          for (final v in _protokoll.supportedVersions)
            if (!isStatelessProtocolVersion(v)) v,
        ],
        'initialize': initialize,
        'tools': tools,
      };
    } finally {
      await server.close();
      await hin.close();
      await zurueck.close();
    }
  }

  Future<void> stoppen() async {
    werkzeugAenderung?.removeListener(_werkzeugeAbgleichen);
    moodle.anmeldeHoererEntfernen(_probeOffer);
    moodle.abmeldeHoererEntfernen(_forgetOffer);
    _forgetOffer();
    _kartenKontexte.leeren();
    _testbetrieb.beenden();
    freigaben.ohneKlicks = null;
    _laufendeNamen.remove(profil.port);
    await _annahme?.cancel();
    _annahme = null;
    final lauscher = _lauscher;
    _lauscher = null;
    try {
      await lauscher?.schliessen();
    } on KanalFehler catch (e) {
      protokoll.eintrag(Art.fehler, 'MCP-Kanal: ${e.text}');
    } finally {
      for (final sitzung in [..._sitzungen]) {
        await sitzung.server.close();
        await sitzung.verbindung.schliessen();
      }
      _sitzungen.clear();
    }
    protokoll.eintrag(Art.info, 'MCP-Server gestoppt');
  }

  void _forgetOffer() {
    _offerCounter++;
    _offer = InstanceOffer.unknown;
    _offerProbe = null;
  }

  void _probeOffer() {
    _forgetOffer();
    final counter = _offerCounter;
    _offerProbe = probeInstanceOffer(
      moodle,
      failed: (e) => protokoll.eintrag(Art.info, 'Angebot der Instanz nicht festgestellt (${e.runtimeType}).'),
    ).then((offer) {
      if (counter != _offerCounter) return;
      _offer = offer;
      if (offer.note case final note?) protokoll.eintrag(Art.info, 'Angebot der Instanz: ${note.split('. ').first}.');
      _werkzeugeAbgleichen();
    });
  }

  /// Der Stand je Profil für `status` (#526); setzt das Fenster der App.
  String Function()? profilStaende;

  /// The exclusion list for `kurs_uebersicht` and `status`. A probe that takes
  /// longer than [angebotsFrist] does not hold them up: then there is none yet.
  Future<String?> _exclusionNote() async {
    await _offerProbe?.timeout(angebotsFrist, onTimeout: () {});
    return _offer.note;
  }

  Future<String> _nachTestkopie(
    Future<String> lauf,
    Vorgaenge vorgaenge,
    String? Function() nummer,
  ) async {
    final text = await lauf;
    final eigen = await _testbetrieb.kopienErfassen(
      profil,
      testzugang ?? Testzugang.fuer(profil),
      vorgaenge,
      nummer(),
    );
    return eigen
        ? '$text\nDebug-Testbetrieb: Belegte eigene ZZ-Kopien für Folgeaktionen erfasst.'
        : text;
  }

  Future<String> _nachTestsicherung(
    Future<String> lauf,
    Vorgaenge vorgaenge,
    String? Function() nummer,
    Map<String, dynamic> args,
  ) async {
    final text = await lauf;
    final id = nummer();
    final v = id == null ? null : await vorgaenge.finde(id);
    if (v != null) {
      await _testbetrieb.sicherungMerken(
        profil,
        testzugang ?? Testzugang.fuer(profil),
        vorgaenge,
        v,
        args,
      );
    }
    return text;
  }

  /// Der Kontext für die Werkzeugbereiche unter lib/mcp/bereiche/.
  WerkzeugBereich _bereich(McpServer server, InstanceOffer offer) => WerkzeugBereich(
    server: server,
    offer: offer,
    aufrufe: _aufrufe,
    moodle: moodle,
    freigaben: freigaben,
    protokoll: protokoll,
    arbeitsordner: arbeitsordner,
    antwortfrist: antwortfrist,
    antwortTimer: antwortTimer,
    profil: () => profil,
    fragenSicherungsOrdner: () => _fragenSicherungen,
  );

  /// Name und Version des verbundenen Clients, wie er sie selbst angibt. Der
  /// Text kommt von außen: auf eine Zeile gebracht und gekürzt, damit er das
  /// Protokoll nicht füllt.
  static String _client(McpServer s) {
    final c = s.server.getClientVersion();
    if (c == null) return 'unbekannt';
    final text = '${c.name} ${c.version}'
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.length > 80 ? '${text.substring(0, 79)}…' : text;
  }

  /// Das MCP-Profil des Servers; die Werkzeugliste nennt die Versionen
  /// daraus.
  static const _protokoll = McpProtocol.stable;

  /// Ein Server für eine Sitzung: die eingebauten Werkzeuge, danach die der
  /// [werkzeugquellen]. Ohne [protokollieren] für die Werkzeugliste: Die App
  /// fragt sich dort selbst, das ist keine Verbindung eines KI-Werkzeugs.
  /// Ein Werkzeugname, der zweimal vorkommt, bricht ab und nennt den Namen.
  McpServer _erzeugen({
    bool protokollieren = true,
    bool mitQuellen = true,
    _Quellenstand? quellenstand,
    InstanceOffer offer = InstanceOffer.unknown,
  }) {
    final server = McpServer(
      Implementation(name: 'moocp', version: version),
      options: const McpServerOptions(protocol: _protokoll),
    );
    // Jeder Client erfährt im initialize, dass der Server Änderungen der
    // Werkzeugliste meldet; ein Client, der das nicht auswertet, liest die
    // Liste weiter nur beim Verbinden.
    server.server.registerCapabilities(const ServerCapabilities(tools: ServerCapabilitiesTools(listChanged: true)));
    // Wer sich verbindet, nennt beim initialize Namen und Version. Das steht
    // im Protokoll und in status: Mit mehreren möglichen KI-Werkzeugen
    // (einrichtung.dart) ist es der einzige Weg, hinterher zu wissen, welches
    // geschrieben hat.
    if (protokollieren) {
      server.server.oninitialized = () => protokoll.eintrag(
        Art.info,
        'KI-Werkzeug verbunden: ${_client(server)}',
      );
    }
    _eingebauteWerkzeuge(server, offer);
    if (mitQuellen) _quellenRegistrieren(server, quellenstand ?? _Quellenstand(offer));
    return server;
  }

  /// Hängt die Werkzeuge der [werkzeugquellen] in [server] ein und merkt sich
  /// in [stand], was eingehängt ist, damit [_sitzungAbgleichen] es später
  /// wieder herausnehmen kann.
  void _quellenRegistrieren(McpServer server, _Quellenstand stand) {
    final alle = [
      for (final quelle in werkzeugquellen)
        for (final werkzeug in quelle.werkzeuge(profil)) (quelle: quelle, werkzeug: werkzeug),
    ];
    for (final (:quelle, :werkzeug) in alle) {
      _aufrufe.registrierenBeschrieben(
        server,
        werkzeug,
        // Das Profil zum Zeitpunkt des Aufrufs: Die Oberfläche tauscht es
        // beim Bearbeiten aus.
        ausfuehren: (a, abbruch) => quelle.aufrufen(
          WerkzeugAufruf(
            name: werkzeug.name,
            args: a,
            profil: profil,
            token: aufrufToken(),
            abbruch: abbruch,
            // Mit dem Zähler dieses Aufrufs: Lässt die Stufe eine Freigabe
            // aus, um die das Plugin bittet, erfährt die KI es in der
            // Antwort auf genau diesen Aufruf.
            kontext: _KontextImAufruf(this, Freigaben.zaehlerImAufruf),
          ),
        ),
      );
      stand.tools.add(werkzeug.name);
    }
    stand.signatur = _signatur([for (final a in alle) a.werkzeug]);
  }

  /// Ein Fingerabdruck der Werkzeuge: gleich, wenn ein Client dieselbe Liste
  /// läse. Keine Namen oder Inhalte gehen irgendwohin; er wird nur verglichen.
  static String _signatur(List<WerkzeugBeschreibung> liste) => jsonEncode([
    for (final w in liste) [w.name, w.titel, w.beschreibung, w.eingabeSchema, w.nurLesen, w.zerstoerend],
  ]);

  void _werkzeugeAbgleichen() {
    var gemeldet = false;
    for (final s in [..._sitzungen]) {
      if (_sitzungAbgleichen(s)) gemeldet = true;
    }
    // Einmal je Änderung und nur, wenn eine Sitzung davon erfuhr: Ohne
    // verbundene Sitzung gibt es nichts, was sie nicht zeigen könnte.
    if (gemeldet) protokoll.eintrag(Art.info, neueWerkzeugeHinweis);
  }

  /// Bringt die Werkzeuge der Quellen in [s] auf den Stand, den eine neue
  /// Sitzung bekäme: alle heraus, alle neu in der Reihenfolge der Quellen. Der
  /// Client bekommt eine Meldung je Änderung, nicht je Werkzeug, und keine,
  /// solange er sich nicht initialisiert hat (dann liest er die neue Liste
  /// ohnehin) oder sich nichts ändert. Ein offener Werkzeugaufruf bleibt
  /// unberührt: Er läuft mit seiner Hülle weiter. Liefert, ob dem Client eine
  /// Meldung geschickt wurde.
  bool _sitzungAbgleichen(_Sitzung s) {
    final stand = s.quellen;
    final neueListe = [for (final q in werkzeugquellen) ...q.werkzeuge(profil)];
    final angebot = !stand.offer.sameAs(_offer);
    if (!angebot && _signatur(neueListe) == stand.signatur) return false;
    try {
      // A changed offer touches the built-in tools too: all out, all in again,
      // in the order of a new session.
      if (angebot) {
        _aufrufe.alleAbmelden(s.server);
        stand.offer = _offer;
        _eingebauteWerkzeuge(s.server, _offer);
      } else {
        for (final name in stand.tools) {
          _aufrufe.abmelden(s.server, name);
        }
      }
      stand.tools.clear();
      _quellenRegistrieren(s.server, stand);
    } on StateError catch (e) {
      protokoll.eintrag(Art.fehler, 'Werkzeuge der Plugins in einer Sitzung nicht aktualisiert: ${e.message}');
    }
    if (s.server.server.getClientVersion() == null) return false;
    unawaited(
      s.transport.listeMelden().catchError(
        (Object e) => protokoll.eintrag(Art.fehler, 'Änderung der Werkzeuge nicht gemeldet (${e.runtimeType})'),
      ),
    );
    return true;
  }

  /// Ein eingebautes Werkzeug für ein Plugin (plugin/app_adresse.dart): über
  /// einen eigenen Server mit den eingebauten Werkzeugen allein, wie für eine
  /// neue Sitzung, und durch dieselbe Hülle wie ein Aufruf über MCP
  /// (WerkzeugAufrufe.direktAufrufen). So gelten Freigaben, Stufe,
  /// Namensprüfung, Rücklesen, Protokoll und der Zustand „nicht angemeldet“
  /// genau wie für ein KI-Werkzeug. Werkzeuge der Plugins stehen in diesem
  /// Server nicht: Ein Plugin ruft über diesen Weg weder ein fremdes noch ein
  /// eigenes Werkzeug auf.
  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) => _eingebautAufrufen(
    name,
    args,
    abbruch: abbruch,
    aufrufer: aufrufer,
    ohneWegZurKi: ohneWegZurKi,
  );

  /// [aussen] ist der Zähler des Werkzeugaufrufs des Plugins
  /// (_KontextImAufruf): Gibt der Testbetrieb im eingebauten Werkzeug
  /// automatisch frei, erfährt das auch die KI in der Antwort des Plugins.
  Future<EingebautErgebnis> _eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    AufrufZaehler? aussen,
    bool ohneWegZurKi = false,
  }) async {
    final server = _erzeugen(protokollieren: false, mitQuellen: false);
    final ergebnis = _aufrufe.direktAufrufen(
      server,
      name,
      args,
      abbruch: abbruch,
      aufrufer: aufrufer,
      aussen: aussen,
      ohneWegZurKi: ohneWegZurKi,
    );
    if (ergebnis == null) {
      final n = name.length > 60 ? '${name.substring(0, 59)}…' : name;
      throw MoodleFehler(
        '„${n.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '?')}“ ist kein eingebautes Werkzeug von moocp. '
        'Über die Adresse der App lassen sich nur die eingebauten Werkzeuge aufrufen, '
        'keine Werkzeuge von Plugins, auch nicht die eigenen.',
      );
    }
    final r = await ergebnis;
    return (
      text: [for (final c in r.content) if (c is TextContent) c.text].join('\n'),
      fehlgeschlagen: r.isError == true,
    );
  }

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    List<ApprovalOperation> operations = const [],
    String? protokolltitel,
    int? laufKurs,
  }) => _pluginFreigabe(
    titel,
    zusammenfassung,
    ab,
    abbruch,
    aufrufer,
    null,
    punkte,
    operations,
    protokolltitel,
    laufKurs,
  );

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) => _datenschutzwarnung(warnung, abbruch, aufrufer);

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) => Freigaben.ohneTestfreigabe(
    () => Freigaben.mitAbbruch(abbruch, () => codewarnungFragen(freigaben, warnung), aufrufer: aufrufer),
  );

  /// Die Datenschutzwarnung (E36) durch die Freigaben dieses Profils: auf
  /// jeder Stufe (`ab: keine`), im Testbetrieb ohne automatische Freigabe.
  /// Das Protokoll nennt nur Plugin und Werkzeug, nie ein Wort (Freigaben
  /// schreibt den Titel mit).
  ///
  /// Testbetrieb (E20): Nennt [testDialogantworten] eine Datei, beantwortet
  /// sie die Warnung stattdessen, ohne Dialog ([_automatischeWarnung]).
  Future<DatenschutzAusgang> _datenschutzwarnung(
    Datenschutzwarnung warnung,
    Future<void> abbruch,
    String aufrufer,
  ) async {
    final datei = testDialogantworten;
    if (datei != null) return _automatischeWarnung(warnung, datei, aufrufer);
    final a = FreigabeAnfrage(
      titel: 'Datenschutzwarnung',
      punkte: const [],
      vergleich: const [],
      knopf: 'Kein Name – trotzdem an die KI geben',
      ablehnen: 'Sperren',
      ohneEntscheidung: 'wird die Antwort gesperrt',
      ab: Bestaetigungen.keine,
      datenschutz: warnung,
      protokolltitel: 'Datenschutzwarnung',
    );
    final ja = await Freigaben.ohneTestfreigabe(
      () => Freigaben.mitAbbruch(abbruch, () => freigaben.anfragen(a), aufrufer: aufrufer),
    );
    return ja ? DatenschutzAusgang.senden : DatenschutzAusgang.sperren;
  }


  /// Die Datenschutzwarnung im Testbetrieb (E20): beantwortet aus der Datei
  /// [datei] ([datenschutzAntwort]), ohne Dialog; ohne Eintrag wird gesperrt.
  /// Das Protokoll sagt, dass nicht die Lehrkraft entschieden hat, und nennt
  /// Plugin, Werkzeug, Zahl der Treffer und die Entscheidung. Das Wort eines
  /// Treffers steht nur dort, wo er allein aus dem gebundenen Testkonto oder
  /// aus den Teilnehmenden eines gebundenen Testkurses stammt; bei jedem
  /// anderen Treffer, auch einem, den zugleich eine andere Quelle trifft,
  /// und bei jedem Pfad steht der Platzhalter.
  Future<DatenschutzAusgang> _automatischeWarnung(Datenschutzwarnung warnung, String datei, String aufrufer) async {
    final ausgang = datenschutzAntwort(datei, warnung.kurzname ?? '', warnung.werkzeug);
    final zugang = testzugang ?? Testzugang.fuer(profil);
    bool testquelle(Fund f) =>
        !f.pfad &&
        f.herkunft.isNotEmpty &&
        f.herkunft.every(
          (h) => switch (h.art) {
            // Das angemeldete Konto ist hier das gebundene Testkonto: Die Datei gibt es nur dafür.
            HerkunftArt.lehrkraft => true,
            HerkunftArt.teilnehmende => h.kurs != null && _testbetrieb.gebundenerTestkurs(profil, zugang, h.kurs!),
            _ => false,
          },
        );
    final treffer = [for (final f in warnung.funde) testquelle(f) ? f.wort : (f.pfad ? protokollPlatzhalterPfad : protokollPlatzhalterName)];
    final gesendet = ausgang.gesendet;
    protokoll.eintrag(
      gesendet ? Art.info : Art.gesperrt,
      'Testbetrieb, ohne Lehrkraft beantwortet: Datenschutzwarnung von $aufrufer, Werkzeug ${warnung.werkzeug}, '
      '${treffer.length} Treffer (${treffer.join(', ')}) -- ${gesendet ? 'trotzdem gesendet' : 'gesperrt'}',
    );
    return ausgang;
  }

  @override
  String? get testDialogantworten => _testbetrieb.dialogantworten(profil, testzugang ?? Testzugang.fuer(profil));

  /// [zaehler] ist der des Werkzeugaufrufs, zu dem die Freigabe gehört
  /// (_KontextImAufruf); er bekommt eine ausgelassene Freigabe mitgezählt,
  /// ebenso eine des Testbetriebs. Titel und Zusammenfassung stammen vom
  /// Plugin: Der Dialog kennzeichnet sie so (FreigabeAnfrage.vomPlugin), und
  /// ins Protokoll geht statt des Titels nur, dass ein Plugin fragt.
  ///
  /// Testbetrieb (E35): Nur mit [laufKurs] (Schreiben über eine Zusatzadresse
  /// in einem Lauf, AufrufKontext.pluginFreigabe) und nur, wenn dieser Kurs
  /// ein gebundener Testkurs des Profils ist, öffnet sich hier die Zone, in
  /// der Freigaben.anfragen automatisch freigibt; geprüft wird an derselben
  /// Stelle wie bei den eingebauten Werkzeugen (Testbetrieb, Testzugang).
  /// Jede andere Freigabe eines Plugins läuft ohne Testfreigabe.
  Future<PluginFreigabeAusgang> _pluginFreigabe(
    String titel,
    String zusammenfassung,
    Bestaetigungen ab,
    Future<void> abbruch,
    String aufrufer,
    AufrufZaehler? zaehler,
    List<String> punkte,
    List<ApprovalOperation> operations,
    String? protokolltitel,
    int? laufKurs,
  ) async {
    final a = FreigabeAnfrage(
      titel: titel,
      punkte: punkte,
      vergleich: const [],
      knopf: 'Freigeben',
      ablehnen: 'Ablehnen',
      ohneEntscheidung: 'wird nichts freigegeben',
      ab: ab,
      zusatzSchreiben: laufKurs != null && ab != Bestaetigungen.keine,
      vomPlugin: zusammenfassung,
      operations: operations,
      protokolltitel: protokolltitel ?? 'Freigabe eines Plugins',
    );
    final eigener = AufrufZaehler();
    Future<bool> fragen() =>
        Freigaben.mitAbbruch(abbruch, () => freigaben.anfragen(a), zaehler: eigener, aufrufer: aufrufer);
    bool testkurs() =>
        laufKurs != null && _testbetrieb.gebundenerTestkurs(profil, testzugang ?? Testzugang.fuer(profil), laufKurs);
    final ja = testkurs()
        ? await freigaben.imTest(fragen, pruefen: () async => testkurs())
        : await Freigaben.ohneTestfreigabe(fragen);
    if (eigener.testfreigaben > 0) {
      zaehler?.testfreigaben += eigener.testfreigaben;
      return PluginFreigabeAusgang.automatisch;
    }
    if (eigener.ausgelassen > 0) {
      zaehler?.ausgelassen += eigener.ausgelassen;
      zaehler?.aufrufer ??= aufrufer;
      return PluginFreigabeAusgang.ohneFrage;
    }
    if (ja) return PluginFreigabeAusgang.freigegeben;
    return a.verfallen ? PluginFreigabeAusgang.abgebrochen : PluginFreigabeAusgang.abgelehnt;
  }

  /// Die Werkzeuge der App selbst, in der Reihenfolge der Werkzeugliste.
  void _eingebauteWerkzeuge(McpServer server, InstanceOffer offer) {
    final bereich = _bereich(server, offer);
    final vorgaenge = Vorgaenge(
      sicherungsordner ?? sicherungenOrdner,
      profilKennung: profil.kennung,
      instanzBasis: () => moodle.anmeldungBesteht ? moodle.basis : null,
    );

    statusLesenRegistrieren(
      bereich,
      clientName: _client,
      exclusionNote: _exclusionNote,
      profilStaende: () => profilStaende?.call(),
      printPreparationState: printPreparationState,
    );

    lernlandkartenRegistrieren(bereich, _kartenKontexte);

    kursAenderungenRegistrieren(bereich, schucuVorlagen: schucuVorlagen);

    sicherungWiederherstellungRegistrieren(
      bereich,
      vorgaenge,
      nachTestkopie: _nachTestkopie,
      nachTestsicherung: _nachTestsicherung,
    );

    uebertragenRegistrieren(
      bereich,
      vorgaenge,
      protokollPfad: () => uebertragungsprotokollPfad ?? p.join(einstellungenOrdner, 'uebertragungen.json'),
      sicherungMerken: (v, args) =>
          _testbetrieb.sicherungMerken(profil, testzugang ?? Testzugang.fuer(profil), vorgaenge, v, args),
      kopienErfassen: (vorgang) async {
        await _testbetrieb.kopienErfassen(profil, testzugang ?? Testzugang.fuer(profil), vorgaenge, vorgang);
      },
    );

    buecherRegistrieren(bereich);

    fragenRegistrieren(bereich, notizen: () => _notizen, nachweis: _nachweis, vorgaenge: vorgaenge);

    konventionenRegistrieren(bereich);
    gruppierungenRegistrieren(bereich);
    voraussetzungenRegistrieren(bereich);
    registerLetterSteps(bereich);
    registerCourseBadges(bereich);
    registerCourseBlocks(bereich);
    bildschirmfotoRegistrieren(bereich);

    aktivitaetsinhalteRegistrieren(bereich);
    registerSubmissionBlockTool(bereich);
    registerForumTools(bereich);
    registerGlossaryTools(bereich);

    testsRegistrieren(bereich);

    registerScriptTools(bereich, offers: () => scriptOffers?.call(profil.kennung) ?? const []);

    for (final name in offer.hiddenTools) {
      _aufrufe.abmelden(server, name);
    }
  }
}

/// Der Kontext eines Werkzeugaufrufs, der an ein Plugin geht: der MCP-Dienst
/// des Profils, dazu der Zähler dieses Aufrufs (Freigaben.zaehlerImAufruf).
/// Die Adresse der App bearbeitet die Anfragen des Plugins außerhalb der Zone
/// des Aufrufs; ohne den Zähler hier erführe die KI nicht, dass eine
/// Freigabe des Plugins wegen der Stufe ausgelassen wurde.
class _KontextImAufruf implements AufrufKontext {
  _KontextImAufruf(this._dienst, this._zaehler);
  final McpDienst _dienst;
  final AufrufZaehler? _zaehler;

  @override
  Protokoll get protokoll => _dienst.protokoll;

  @override
  String get arbeitsordner => _dienst.arbeitsordner;

  @override
  MoodleZugang get moodle => _dienst.moodle;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) => _dienst._eingebautAufrufen(
    name,
    args,
    abbruch: abbruch,
    aufrufer: aufrufer,
    aussen: _zaehler,
    ohneWegZurKi: ohneWegZurKi,
  );

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    List<ApprovalOperation> operations = const [],
    String? protokolltitel,
    int? laufKurs,
  }) => _dienst._pluginFreigabe(
    titel,
    zusammenfassung,
    ab,
    abbruch,
    aufrufer,
    _zaehler,
    punkte,
    operations,
    protokolltitel,
    laufKurs,
  );

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) => _dienst._datenschutzwarnung(warnung, abbruch, aufrufer);

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) => _dienst.codewarnung(warnung: warnung, abbruch: abbruch, aufrufer: aufrufer);

  @override
  String? get testDialogantworten => _dienst.testDialogantworten;
}

/// Der Satz im Protokoll, wenn moocp einer laufenden Sitzung geänderte
/// Werkzeuge gemeldet hat: Nicht jedes KI-Werkzeug liest die Liste daraufhin
/// neu.
const neueWerkzeugeHinweis =
    'Eine schon laufende Sitzung im KI-Werkzeug zeigt neue Werkzeuge je nach KI-Werkzeug erst nach dem Neuverbinden.';

/// Eine MCP-Sitzung: ihr Server, ihre Verbindung und die Werkzeuge der
/// Quellen, die gerade darin stehen.
class _Sitzung {
  _Sitzung(this.server, this.verbindung, this.transport, this.quellen);

  final McpServer server;
  final KanalVerbindung verbindung;
  final _SitzungsTransport transport;
  final _Quellenstand quellen;
}

/// Was von den Werkzeugen der Quellen in einer Sitzung eingehängt ist.
class _Quellenstand {
  _Quellenstand(this.offer);

  /// The instance offer the built-in tools of the session were registered with.
  InstanceOffer offer;
  final tools = <String>[];
  String signatur = '';
}

/// Der Transport einer Sitzung. mcp_dart meldet `tools/list_changed` bei jedem
/// einzelnen Werkzeug, das es ein- oder aushängt, und schickt die Meldung erst
/// nach dem Aufruf ab; er lässt sie darum nie durch. Gesendet wird nur
/// [listeMelden], einmal je Änderung der Liste.
class _SitzungsTransport extends IOStreamTransport {
  _SitzungsTransport({required super.stream, required super.sink});

  @override
  Future<void> send(JsonRpcMessage message, {int? relatedRequestId}) async {
    if (message is JsonRpcNotification && message.method == Method.notificationsToolsListChanged) return;
    return super.send(message, relatedRequestId: relatedRequestId);
  }

  Future<void> listeMelden() => super.send(const JsonRpcToolListChangedNotification());
}
