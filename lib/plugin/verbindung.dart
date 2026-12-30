// Die Verbindung der App zu einem laufenden Plugin (E35): moocp ist der
// MCP-Client, das Plugin der Server auf 127.0.0.1. Hier steht der Vertrag der
// Schnittstelle, soweit er über MCP läuft -- was beim initialize mitgeht, was
// an jedem Werkzeugaufruf hängt, welche Werkzeugnamen gelten und was von einer
// Antwort an die KI weitergeht. Den Prozess startet und beendet
// laufende_plugins.dart; ein Entwicklungs-Plugin, das schon läuft, hängt
// entwicklung.dart an.

import 'dart:async';

import 'package:mcp_dart/mcp_dart.dart';

import '../mcp/werkzeugquelle.dart';
import '../moodle/moodle_antwort.dart' show MoodleFehler;
import '../profil.dart';
import 'at_most_once_transport.dart';
import 'beschreibung.dart';
import 'schnittstelle.dart';
import 'zeitgrenze.dart';
import '../zeit_takt.dart';

export '../plattform/kindprozess.dart' show schluesselVariable;
export 'beschreibung.dart' show werkzeugnameHoechstens;
export 'schnittstelle.dart' show schnittstellenVersion;
export 'zeitgrenze.dart' show metaZeitgrenze, werkzeugZeitgrenzeAusMeta, zeitgrenzeHoechstens, zeitgrenzeVorgabe;

/// Die Schlüssel in `_meta` eines Werkzeugaufrufs oder einer Aktion: das
/// Instanzprofil (sein technischer Name, `Profil.mcpName`) und das Token.
const metaProfil = 'moocp/profil';
const metaAufruf = 'moocp/aufruf';

/// Die MCP-Methode, mit der moocp eine benannte Aktion beim Plugin auslöst
/// (Schnittstelle v2, E42).
const methodeAktion = 'moocp/aktion';

/// MCP-Benachrichtigungen für den Lebenszyklus eines Plugins (Schnittstelle v2,
/// E42, #436): Ende der App und Zustandsänderungen eines Instanzprofils.
const nachrichtEnde = 'notifications/moocp/ende';
const nachrichtProfil = 'notifications/moocp/profil';

/// Zustand eines Instanzprofils in `notifications/moocp/profil` (E42, #436).
enum PluginProfilZustand { angemeldet, abgemeldet, ausgeschaltet, entfernt }

/// Die Antwort eines Plugins auf `moocp/aktion`: `{}` oder `{"text", "isError"}`.
class AktionAntwort implements BaseResultData {
  const AktionAntwort({this.text = '', this.isError = false, this.meta});

  final String text;
  final bool isError;

  @override
  final Map<String, dynamic>? meta;

  factory AktionAntwort.fromJson(Map<String, dynamic> json) {
    final text = json['text'] is String ? json['text'] as String : '';
    final isError = json['isError'] == true;
    final meta = json['_meta'] is Map ? (json['_meta'] as Map).cast<String, dynamic>() : null;
    return AktionAntwort(text: text, isError: isError, meta: meta);
  }

  @override
  Map<String, dynamic> toJson() => {
    if (text.isNotEmpty) 'text': text,
    if (isError) 'isError': true,
    if (meta != null) '_meta': meta,
  };
}

/// Fester Satz an die KI, wenn sie die Aktion `fenster` ausgelöst hat und sie
/// ohne Fehler endete (E42): Eine Antwort des Plugins erreicht die KI nie.
String fensterGeoeffnetText(String plugin) => 'Das Fenster des Plugins „$plugin“ wurde geöffnet.';

/// Fester Satz an die KI, wenn die Aktion `fenster` fehlgeschlagen ist (E42):
/// Auch im Fehlerfall erreicht kein Text des Plugins die KI.
String fensterNichtGeoeffnetText(String plugin) => 'Das Fenster des Plugins „$plugin“ konnte nicht geöffnet werden.';

/// What the AI or the teacher gets when the plugin began a new session before
/// it answered a call or an action. The restart may lie before the request, and
/// a request that was rejected looks the same as one that was running.
String sessionChangedText(String plugin) =>
    'Das Plugin „$plugin“ hat eine neue Sitzung begonnen, meist nach einem Neustart, bevor es hier geantwortet hat. '
    'moocp wiederholt den Aufruf nicht; ob das Plugin ihn schon ausgeführt hat, ist offen.';

/// Die Zeichen eines Werkzeugnamens: Buchstaben, Ziffern, „_“ und „-“. MCP
/// selbst ließe auch den Punkt zu, Claude Code nimmt ihn in Werkzeugnamen
/// aber nicht an; ein Plugin soll in jedem KI-Werkzeug laufen (E21).
final _werkzeugnameZeichen = RegExp(r'^[A-Za-z0-9_-]+$');

/// Was beim initialize unter `capabilities.experimental.moocp` mitgeht: die
/// Version der Schnittstelle und die Adresse der App für Plugins
/// (app_adresse.dart), unter der das Plugin Protokoll, Arbeitsordner und
/// eingebaute Werkzeuge erreicht; ohne Adresse nur die Version (Tests).
Map<String, dynamic> vertragBeimInitialize({Uri? adresse}) => {
  'schnittstelle': schnittstellenVersion,
  'adresse': ?adresse?.toString(),
};

/// Ein Werkzeugfehler, dessen Text das Plugin geschrieben hat (`isError`).
/// Er geht an die KI wie eine Antwort und deshalb, wie sie, erst durch die
/// Datenschutzprüfung (laufende_plugins.dart); die Fehler, die moocp selbst
/// meldet, sind [MoodleFehler].
class PluginErgebnisFehler extends MoodleFehler {
  PluginErgebnisFehler(super.meldung);
}

/// Das Plugin kam nicht hoch: keine Antwort binnen der Startfrist, oder sein
/// Programm endete dabei. Anders als ein Verstoß gegen die Regeln kann hier
/// ein zweiter Versuch helfen (laufende_plugins.dart).
class PluginStartFehler extends PluginFehler {
  const PluginStartFehler(super.grund);
}

/// Prüft die Werkzeugnamen eines Plugins mit [kurzname] gegen die Regeln und
/// gegen [vergeben] (eingebaute Werkzeuge und die anderer Plugins). Wirft
/// [PluginFehler] mit dem ersten Verstoß. Der Grund nennt die Art des
/// Verstoßes, nie den Namen: Er kommt vom laufenden Plugin, steht gleich im
/// Protokoll und ist noch nicht durch die Datenschutzprüfung gegangen.
void werkzeugnamenPruefen(
  Iterable<String> namen,
  String kurzname,
  Set<String> vergeben,
) {
  final gesehen = <String>{};
  for (final name in namen) {
    if (!_werkzeugnameZeichen.hasMatch(name)) {
      throw const PluginFehler(
        'Ein Werkzeug hat Zeichen im Namen, die nicht erlaubt sind '
        '(erlaubt sind Buchstaben, Ziffern, „_“ und „-“).',
      );
    }
    if (!name.startsWith('${kurzname}_')) {
      throw PluginFehler('Ein Werkzeug beginnt nicht mit „${kurzname}_“.');
    }
    if (name.length > werkzeugnameHoechstens) {
      throw const PluginFehler('Der Name eines Werkzeugs ist länger als $werkzeugnameHoechstens Zeichen.');
    }
    if (vergeben.contains(name)) {
      throw const PluginFehler('Ein Werkzeug trägt einen Namen, den es bei moocp oder einem anderen Plugin schon gibt.');
    }
    if (!gesehen.add(name)) throw const PluginFehler('Zwei Werkzeuge tragen denselben Namen.');
  }
}

/// So lang darf der Name eines Werkzeugs sein, wie ein KI-Werkzeug ihn sieht
/// (`mcp__<Profil>__<Werkzeug>`): mehr lässt Claude Code nicht zu.
const mcpWerkzeugnameHoechstens = 64;

/// Ob das Werkzeug [werkzeug] im Server des Profils mit dem technischen Namen
/// [mcpName] zu lang wäre ([mcpWerkzeugnameHoechstens]). Der Kurzname eines
/// Plugins ist so begrenzt, dass es bei einem Profilnamen bis 17 Zeichen immer
/// passt; so lang ist höchstens der technische Name eines neuen Profils
/// (Profil.neuerMcpName). Ein Profil, das schon einen längeren hat, behält
/// ihn; dort fehlt ein zu langes Werkzeug (laufende_plugins.dart,
/// werkzeugliste.dart).
bool werkzeugnameZuLang(String mcpName, String werkzeug) =>
    'mcp__${mcpName}__$werkzeug'.length > mcpWerkzeugnameHoechstens;

/// Prüft, dass keine Aktion denselben Namen `<kurzname>_<kennung>` trägt wie
/// ein Werkzeug aus `tools/list`, und keine Aktion mit `fuerKi` einen Namen
/// trägt, der schon vergeben ist. Wirft [PluginFehler] mit klarem Grund (ohne
/// Inhalte aus dem laufenden Plugin, E11).
void aktionsnamenPruefen(
  List<PluginAktion> aktionen,
  String kurzname,
  Iterable<String> werkzeugnamen,
  Set<String> vergeben,
) {
  final werkzeuge = werkzeugnamen.toSet();
  for (final a in aktionen) {
    final name = '${kurzname}_${a.kennung}';
    if (werkzeuge.contains(name)) {
      throw const PluginFehler(
        'Eine Aktion trägt denselben Namen wie ein Werkzeug des Plugins; '
        'Aktionen und Werkzeuge müssen verschiedene Namen haben.',
      );
    }
    if (a.fuerKi && vergeben.contains(name)) {
      throw const PluginFehler(
        'Eine Aktion für die KI trägt einen Namen, den es bei moocp oder einem anderen Plugin schon gibt.',
      );
    }
  }
}

/// Baut die [WerkzeugBeschreibung] für eine Aktion mit `fuerKi: true` (ohne
/// Parameter, E42).
WerkzeugBeschreibung aktionAlsWerkzeug(String kurzname, String pluginName, PluginAktion aktion) => WerkzeugBeschreibung(
  name: '${kurzname}_${aktion.kennung}',
  titel: aktion.text,
  beschreibung: aktion.istFenster
      ? 'Öffnet das eigene Fenster des Plugins „$pluginName“ (${aktion.text}).'
      : 'Löst die Aktion „${aktion.text}“ des Plugins „$pluginName“ aus.',
  eingabeSchema: const {'type': 'object', 'properties': <String, dynamic>{}, 'additionalProperties': false},
);

/// Eine Verbindung zu einem Plugin, mit seiner Werkzeugliste vom Start.
class PluginVerbindung {
  PluginVerbindung._(this._client, this._transport, this.werkzeuge, this.kiAktionen, this.zeitgrenzen)
    : _session = _transport.sessionId;

  final McpClient _client;
  final StreamableHttpClientTransport _transport;

  /// The MCP session this connection began with. When a restarted plugin
  /// rejects it, mcp_dart begins a new one by itself and sends the rejected
  /// request there; only the different session tells [lebt] about the restart.
  final String? _session;

  /// The calls and actions the app is waiting for.
  int _runningCalls = 0;

  /// How many calls and actions the plugin has answered.
  int _answeredCalls = 0;

  /// The ping of [lebt] that has no answer yet, or that failed.
  Future<void>? _openPing;

  /// Die Werkzeuge, wie das Plugin sie beim Start nannte, ergänzt um die
  /// Aktionen mit `fuerKi: true` (ohne Parameter). Die Liste gilt für diese
  /// Verbindung, also bis die App oder das Plugin endet; ein späteres
  /// `tools/list_changed` beachtet sie nicht.
  final List<WerkzeugBeschreibung> werkzeuge;

  /// Zuordnung von Werkzeugnamen (`<kurzname>_<kennung>`) zu den Aktionen mit
  /// `fuerKi: true`; Aufrufe dafür gehen über `moocp/aktion` statt `tools/call`.
  final Map<String, PluginAktion> kiAktionen;

  /// Wirksame Zeitgrenze je Werkzeug (aus `_meta["moocp/zeitgrenze"]` in
  /// `tools/list` bzw. `PluginAktion.wirksameZeitgrenze` für `fuerKi`-Aktionen).
  final Map<String, Duration> zeitgrenzen;

  /// Die wirksame Zeitgrenze für [werkzeug]; ohne Eintrag gilt [zeitgrenzeVorgabe].
  Duration zeitgrenzeFuer(String werkzeug) => zeitgrenzen[werkzeug] ?? zeitgrenzeVorgabe;

  /// Verbindet sich mit dem Plugin auf [port] und liest seine Werkzeuge.
  /// Ein Plugin, das noch nicht lauscht, wird bis [frist] immer wieder
  /// versucht; ebenso, solange [weiter] nicht false liefert (der Prozess
  /// lebt noch). Danach, bei verletzten Namensregeln ([werkzeugnamenPruefen],
  /// [aktionsnamenPruefen]) oder bei einer unbrauchbaren Werkzeugliste wirft
  /// es [PluginFehler]. [adresse] ist die Adresse der App für Plugins, die beim
  /// initialize mitgeht ([vertragBeimInitialize]). Die [frist] misst
  /// [timer] (die Vorgabe ist die Uhr des Rechners); ein Test lässt sie damit
  /// ablaufen, ohne zu warten (#474).
  static Future<PluginVerbindung> verbinden({
    required int port,
    required String schluessel,
    required String kurzname,
    required Set<String> vergeben,
    required Duration frist,
    bool Function()? weiter,
    Uri? adresse,
    List<PluginAktion> aktionen = const [],
    String? pluginName,
    bool werkzeugeErlaubt = true,
    Zeitgeber timer = Timer.new,
  }) async {
    final zeitGrund = PluginStartFehler(
      'Das Plugin hat nicht binnen ${frist.inSeconds} Sekunden auf die Verbindung geantwortet.',
    );
    final abgelaufen = Completer<void>();
    final uhr = timer(frist, () {
      if (!abgelaufen.isCompleted) abgelaufen.complete();
    });
    try {
      return await _verbindenBisFrist(
        port: port,
        schluessel: schluessel,
        kurzname: kurzname,
        vergeben: vergeben,
        weiter: weiter,
        adresse: adresse,
        aktionen: aktionen,
        pluginName: pluginName,
        werkzeugeErlaubt: werkzeugeErlaubt,
        abgelaufen: abgelaufen,
        zeitGrund: zeitGrund,
      );
    } finally {
      uhr.cancel();
    }
  }

  /// [f], solange die Frist nicht [abgelaufen] ist; danach eine
  /// [TimeoutException]. Ein Fehler von [f] nach Ablauf geht verloren
  /// ([Future.any]); aufgeräumt wird beim Aufrufer.
  static Future<T> _vorFrist<T>(Future<T> f, Completer<void> abgelaufen) =>
      Future.any([f, abgelaufen.future.then<T>((_) => throw TimeoutException(null))]);

  static Future<PluginVerbindung> _verbindenBisFrist({
    required int port,
    required String schluessel,
    required String kurzname,
    required Set<String> vergeben,
    required bool Function()? weiter,
    required Uri? adresse,
    required List<PluginAktion> aktionen,
    required String? pluginName,
    required bool werkzeugeErlaubt,
    required Completer<void> abgelaufen,
    required PluginStartFehler zeitGrund,
  }) async {
    var verbindeSchritt = 0;
    while (true) {
      if (abgelaufen.isCompleted) throw zeitGrund;
      if (weiter != null && !weiter()) {
        throw const PluginStartFehler('Das Programm des Plugins hat sich beim Start beendet.');
      }
      final transport = AtMostOnceTransport(
        Uri.parse('http://127.0.0.1:$port/mcp'),
        opts: StreamableHttpClientTransportOptions(
          requestInit: {
            'headers': {'Authorization': 'Bearer $schluessel'},
          },
          // mcp_dart takes 0 as "no limit": it keeps trying to resume an SSE
          // answer with event IDs every second. Any other broken answer fails
          // the call at once.
          reconnectionOptions: const StreamableHttpReconnectionOptions(
            maxReconnectionDelay: 1000,
            initialReconnectionDelay: 1000,
            reconnectionDelayGrowFactor: 1,
            maxRetries: 0,
          ),
        ),
      );
      final client = McpClient(
        const Implementation(name: 'moocp', version: '1'),
        options: McpClientOptions(
          // Der Ablauf mit initialize: Nur dort gibt es die capabilities, in
          // denen der Vertrag mitgeht.
          protocol: McpProtocol.legacy,
          capabilities: ClientCapabilities(
            experimental: {'moocp': vertragBeimInitialize(adresse: adresse)},
          ),
        ),
      );
      try {
        await _vorFrist(client.connect(transport), abgelaufen);
      } catch (_) {
        // Lauscht das Plugin noch nicht, oder antwortet es nicht: nach einer
        // kurzen Pause wieder, längstens bis zur Frist. Was es genau war, sagt
        // nichts über das Plugin, das die Lehrkraft lesen könnte.
        await _schliessen(client, transport);
        await Future.any([
          Future<void>.delayed(
            naechsterTakt(verbindeSchritt++, const Duration(milliseconds: 100), stufen: lokalSchnellStufen),
          ),
          abgelaufen.future,
        ]);
        continue;
      }
      try {
        final gelesen = await _vorFrist(
          _werkzeugeLesen(client, werkzeugeErlaubt: werkzeugeErlaubt),
          abgelaufen,
        );
        final werkzeuge = gelesen.werkzeuge;
        if (!werkzeugeErlaubt && werkzeuge.isNotEmpty) {
          throw const PluginFehler(
            'Das Plugin meldet Werkzeuge für die KI, obwohl in der Beschreibungsdatei „tools“ nicht auf true steht. '
            'moocp lädt es deshalb nicht.',
          );
        }
        final namen = [for (final w in werkzeuge) w.name];
        werkzeugnamenPruefen(namen, kurzname, vergeben);
        aktionsnamenPruefen(aktionen, kurzname, namen, vergeben);
        final kiAktionen = <String, PluginAktion>{};
        final zeitgrenzen = <String, Duration>{...gelesen.zeitgrenzen};
        final alleWerkzeuge = [...werkzeuge];
        final anzeige = pluginName ?? kurzname;
        for (final a in aktionen) {
          if (!a.fuerKi) continue;
          final w = aktionAlsWerkzeug(kurzname, anzeige, a);
          kiAktionen[w.name] = a;
          zeitgrenzen[w.name] = Duration(seconds: a.wirksameZeitgrenze);
          alleWerkzeuge.add(w);
        }
        return PluginVerbindung._(
          client,
          transport,
          List.unmodifiable(alleWerkzeuge),
          Map.unmodifiable(kiAktionen),
          Map.unmodifiable(zeitgrenzen),
        );
      } on TimeoutException {
        await _schliessen(client, transport);
        throw zeitGrund;
      } catch (_) {
        await _schliessen(client, transport);
        rethrow;
      }
    }
  }

  static Future<({List<WerkzeugBeschreibung> werkzeuge, Map<String, Duration> zeitgrenzen})> _werkzeugeLesen(
    McpClient client, {
    required bool werkzeugeErlaubt,
  }) async {
    final ergebnis = <WerkzeugBeschreibung>[];
    final zeitgrenzen = <String, Duration>{};
    String? cursor;
    do {
      final ListToolsResult seite;
      try {
        seite = await client.listTools(
          params: cursor == null ? null : ListToolsRequest(cursor: cursor),
        );
      } on McpError catch (e) {
        // Ein MCP-Server ohne Werkzeuge (z. B. `McpServer` aus mcp_dart ohne
        // `registerTool`) kündigt keine `tools`-Fähigkeit an und beantwortet
        // `tools/list` mit MethodNotFound (-32601). Bei `werkzeuge: false`
        // heißt das: keine Werkzeuge.
        if (!werkzeugeErlaubt &&
            cursor == null &&
            e.code == ErrorCode.methodNotFound.value &&
            client.getServerCapabilities()?.tools == null) {
          return (werkzeuge: const <WerkzeugBeschreibung>[], zeitgrenzen: const <String, Duration>{});
        }
        throw const PluginFehler('Das Plugin hat keine gültige Werkzeugliste geliefert.');
      } on FormatException {
        throw const PluginFehler('Das Plugin hat keine gültige Werkzeugliste geliefert.');
      }
      for (final t in seite.tools) {
        zeitgrenzen[t.name] = werkzeugZeitgrenzeAusMeta(t.meta);
        ergebnis.add(
          WerkzeugBeschreibung(
            name: t.name,
            beschreibung: t.description ?? '',
            eingabeSchema: t.inputSchema.toJson(),
            titel: t.annotations?.title ?? t.title,
            nurLesen: t.annotations?.readOnlyHint ?? false,
            zerstoerend: t.annotations?.destructiveHint ?? false,
          ),
        );
      }
      cursor = seite.nextCursor;
    } while (cursor != null);
    return (werkzeuge: ergebnis, zeitgrenzen: zeitgrenzen);
  }

  /// Reicht einen Aufruf an das Plugin weiter, mit Profil und Token in
  /// `_meta`. Bricht der Client ab, geht `notifications/cancelled` an das
  /// Plugin. Ohne Zeitlimit: Wie lange ein Aufruf dauert, begrenzt der
  /// Client (E21) und die Frist einer Freigabe (E4). Der Aufruf erreicht das
  /// Plugin höchstens einmal ([AtMostOnceTransport]).
  ///
  /// Zurück geht nur Text. Andere Inhalte (Bilder, Ressourcen) gibt moocp
  /// nicht an die KI weiter -- was ein KI-Werkzeug zu sehen bekommt, soll die
  /// App lesen können --, und die Antwort sagt, dass etwas fehlt. Meldet das
  /// Plugin einen Fehler (`isError`), wird daraus ein Werkzeugfehler mit
  /// seinem Text ([PluginErgebnisFehler]). Strukturierte Inhalte
  /// (`structuredContent`) und `_meta` der Antwort gehen nicht weiter. Was
  /// zurückgeht, prüft die Datenschutzprüfung, bevor es die KI erreicht
  /// (laufende_plugins.dart).
  Future<String> aufrufen(WerkzeugAufruf aufruf, {Future<void>? abbruch}) async {
    final steuerung = BasicAbortController();
    unawaited((abbruch ?? aufruf.abbruch).then((_) => steuerung.abort('Die KI wartet nicht mehr.')));
    final CallToolResult ergebnis;
    try {
      ergebnis = await _requestCounted(
        JsonRpcCallToolRequest(
          id: -1,
          params: CallToolRequest(name: aufruf.name, arguments: aufruf.args).toJson(),
          meta: {metaProfil: aufruf.profil.mcpName, metaAufruf: aufruf.token},
        ),
        CallToolResult.fromJson,
        steuerung.signal,
      );
    } catch (_) {
      // mcp_dart meldet den Abbruch mit dem Grund, den moocp mitgegeben hat;
      // alles andere geht an die Hülle.
      if (!steuerung.signal.aborted) rethrow;
      throw MoodleFehler('Abgebrochen: Die KI wartet nicht mehr auf das Werkzeug.');
    }
    final texte = <String>[];
    var andere = 0;
    for (final c in ergebnis.content) {
      if (c is TextContent) {
        texte.add(c.text);
      } else {
        andere++;
      }
    }
    final text = [
      ...texte,
      if (andere > 0)
        '(Das Plugin hat außer Text noch $andere ${andere == 1 ? 'Inhalt' : 'Inhalte'} geliefert, '
            'etwa ein Bild; moocp gibt nur Text weiter, deshalb fehlt das hier.)',
    ].join('\n');
    if (ergebnis.isError) throw PluginErgebnisFehler(text.isEmpty ? 'Das Plugin meldet einen Fehler.' : text);
    return text;
  }

  /// Sendet die MCP-Anfrage `moocp/aktion` für [kennung] mit Profil und Token
  /// in `_meta` (Schnittstelle v2, E42). Bricht [abbruch] ab, geht
  /// `notifications/cancelled` an das Plugin. Auch die Aktion erreicht das
  /// Plugin höchstens einmal ([AtMostOnceTransport]).
  Future<AktionAntwort> aktionAusloesen({
    required String kennung,
    required Profil profil,
    required String token,
    required Future<void> abbruch,
  }) async {
    final steuerung = BasicAbortController();
    unawaited(abbruch.then((_) => steuerung.abort('Die Aktion wurde abgebrochen.')));
    try {
      return await _requestCounted(
        JsonRpcRequest(
          id: -1,
          method: methodeAktion,
          params: {'kennung': kennung},
          meta: {metaProfil: profil.mcpName, metaAufruf: token},
        ),
        AktionAntwort.fromJson,
        steuerung.signal,
      );
    } catch (_) {
      if (!steuerung.signal.aborted) rethrow;
      throw MoodleFehler('Abgebrochen: Die Aktion wurde abgebrochen.');
    }
  }

  /// Sends a call or an action and counts it as running until it is answered,
  /// fails or is cancelled by [signal] ([lebt]).
  Future<T> _requestCounted<T extends BaseResultData>(
    JsonRpcRequest request,
    T Function(Map<String, dynamic>) parse,
    AbortSignal signal,
  ) async {
    _runningCalls++;
    try {
      final result = await _client.request<T>(request, parse, RequestOptions(signal: signal, timeoutEnabled: false));
      _answeredCalls++;
      return result;
    } finally {
      _runningCalls--;
    }
  }

  /// Whether [error] of a call or an action comes from the plugin having begun a
  /// new session ([sessionChangedText]).
  bool sessionChanged(Object error) => error is InterruptedRequest && error.session != _transport.sessionId;

  /// Meldet dem Plugin das Ende der App (`notifications/moocp/ende`, E42).
  /// Antwortet das Plugin nicht mehr, wartet das höchstens [frist].
  Future<void> endeMelden({Duration frist = const Duration(seconds: 1)}) async {
    try {
      await _client.notification(const JsonRpcNotification(method: nachrichtEnde)).timeout(frist);
    } catch (_) {
      // Verbindung schon zu oder Plugin reagiert nicht mehr.
    }
  }

  /// Meldet dem Plugin eine Zustandsänderung eines Instanzprofils
  /// (`notifications/moocp/profil`, E42): `{"profil": <mcpName>, "zustand": …}`.
  Future<void> profilMelden(
    String profil,
    PluginProfilZustand zustand, {
    Duration frist = const Duration(seconds: 1),
  }) async {
    try {
      await _client
          .notification(
            JsonRpcNotification(
              method: nachrichtProfil,
              params: {'profil': profil, 'zustand': zustand.name},
            ),
          )
          .timeout(frist);
    } catch (_) {
      // Verbindung schon zu oder Plugin reagiert nicht mehr.
    }
  }

  /// Whether the plugin is still there on this connection: a `ping` within
  /// [frist], measured by [timer]. After false, the connection is of no more
  /// use; the caller closes it.
  ///
  /// A missing answer means false only if no call is running and the plugin
  /// has not answered one since the limit began: during a call it may be
  /// computing. The ping then stays open, and the next [lebt] goes on waiting
  /// for it. That keeps requests from piling up while a plugin computes for
  /// minutes, and an error that comes after the limit still counts. The latter
  /// matters because a call does not always fail when the plugin ends: mcp_dart
  /// keeps trying to resume an SSE answer with event IDs, and Windows reports a
  /// refused connection only after about two seconds.
  ///
  /// A different session means the plugin was restarted ([_session]); if a call
  /// is already running in it, that counts only once the call has ended.
  Future<bool> lebt({Duration frist = const Duration(seconds: 2), Zeitgeber timer = Timer.new}) async {
    final answeredBefore = _answeredCalls;
    final expired = Completer<void>();
    final limit = timer(frist, expired.complete);
    try {
      await _vorFrist(
        // Cleared only on success: a failed ping stays for the next [lebt].
        _openPing ??= _client.ping(const RequestOptions(timeoutEnabled: false)).then<void>((_) => _openPing = null),
        expired,
      );
      return _runningCalls > 0 || _transport.sessionId == _session;
    } on TimeoutException {
      return _runningCalls > 0 || _answeredCalls != answeredBefore;
    } catch (_) {
      return false;
    } finally {
      limit.cancel();
    }
  }

  /// Beendet die Sitzung beim Plugin und schließt die Verbindung. Antwortet
  /// das Plugin nicht mehr, wartet das nicht.
  Future<void> schliessen() => _schliessen(_client, _transport);

  static Future<void> _schliessen(McpClient client, StreamableHttpClientTransport transport) async {
    try {
      await transport.terminateSession().timeout(const Duration(seconds: 1));
    } catch (_) {
      // Ohne Sitzung oder ohne Antwort: Es bleibt beim Schließen.
    }
    try {
      await client.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      // Schon zu.
    }
  }
}
