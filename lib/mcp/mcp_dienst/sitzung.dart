import 'dart:async';
import 'package:mcp_dart/mcp_dart.dart';
import '../mcp_dienst.dart';
import '../../freigabe.dart';
import '../../codewarnung.dart' show Codewarnung;
import '../../moodle/codeausnahme.dart' show CodewarnungAusgang;
import '../../datenschutzwarnung.dart' show DatenschutzAusgang, Datenschutzwarnung;
import '../kanal.dart';
import '../werkzeugquelle.dart';
import '../../moodle/instance_offer.dart';
import '../../moodle/moodle_zugang.dart';
import '../../protokoll.dart';

/// Der Kontext eines Werkzeugaufrufs, der an ein Plugin geht: der MCP-Dienst
/// des Profils, dazu der Zähler dieses Aufrufs (Freigaben.zaehlerImAufruf).
/// Die Adresse der App bearbeitet die Anfragen des Plugins außerhalb der Zone
/// des Aufrufs; ohne den Zähler hier erführe die KI nicht, dass eine
/// Freigabe des Plugins wegen der Stufe ausgelassen wurde.
class DienstKontextImAufruf implements AufrufKontext {
  DienstKontextImAufruf(this._dienst, this._zaehler);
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
  }) => _dienst.dienstEingebautAufrufen(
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
  }) => _dienst.dienstPluginFreigabe(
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
  }) => _dienst.dienstDatenschutzwarnung(warnung, abbruch, aufrufer);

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
class DienstSitzung {
  DienstSitzung(this.server, this.verbindung, this.transport, this.quellen);

  final McpServer server;
  final KanalVerbindung verbindung;
  final DienstSitzungsTransport transport;
  final DienstQuellenstand quellen;
}

/// Was von den Werkzeugen der Quellen in einer Sitzung eingehängt ist.
class DienstQuellenstand {
  DienstQuellenstand(this.offer);

  /// The instance offer the built-in tools of the session were registered with.
  InstanceOffer offer;
  final tools = <String>[];
  String signatur = '';
}

/// Der Transport einer Sitzung. mcp_dart meldet `tools/list_changed` bei jedem
/// einzelnen Werkzeug, das es ein- oder aushängt, und schickt die Meldung erst
/// nach dem Aufruf ab; er lässt sie darum nie durch. Gesendet wird nur
/// [listeMelden], einmal je Änderung der Liste.
class DienstSitzungsTransport extends IOStreamTransport {
  DienstSitzungsTransport({required super.stream, required super.sink});

  @override
  Future<void> send(JsonRpcMessage message, {int? relatedRequestId}) async {
    if (message is JsonRpcNotification && message.method == Method.notificationsToolsListChanged) return;
    return super.send(message, relatedRequestId: relatedRequestId);
  }

  Future<void> listeMelden() => super.send(const JsonRpcToolListChangedNotification());
}
