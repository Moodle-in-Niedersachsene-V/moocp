import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/mcp/mcp_dienst.dart';

import 'hilfen/notbremse.dart';

/// Ein MCP-Client wie eine Brücke: Er verbindet sich über den Kanal des
/// laufenden Servers, dessen Profil [port] hat (die Nummer des Profils dient
/// nur noch dazu, den Server zu finden), und spricht zeilenweises JSON-RPC.
/// Eine Verbindung ist eine MCP-Sitzung.
class McpTestClient {
  McpTestClient(this.port);
  final int port;
  int id = 0;
  KanalVerbindung? _verbindung;
  final _antworten = <Object?, Completer<Map>>{};

  /// Die Benachrichtigungen des Servers, in der Reihenfolge, wie sie kamen.
  final benachrichtigungen = <Map>[];
  final _wartend = <String, Completer<Map>>{};

  /// Wie oft der Server [methode] gemeldet hat.
  int gemeldet(String methode) => benachrichtigungen.where((n) => n['method'] == methode).length;

  /// Wartet auf die nächste Benachrichtigung [methode], die nach diesem Aufruf
  /// kommt.
  Future<Map> naechste(String methode) => (_wartend[methode] ??= Completer<Map>()).future.timeout(notbremse);

  Future<KanalVerbindung> _offen() async {
    final bestehend = _verbindung;
    if (bestehend != null) return bestehend;
    final name = McpDienst.kanalNameFuerTest(port);
    if (name == null) fail('Auf Profil-Nummer $port läuft kein MCP-Server.');
    final v = await standardKanalOrt.verbinden(name);
    v.eingang.transform(utf8.decoder).transform(const LineSplitter()).listen((zeile) {
      final n = jsonDecode(zeile);
      if (n is! Map) return;
      if (n['id'] == null && n['method'] is String) {
        benachrichtigungen.add(n);
        final wartend = _wartend.remove(n['method']);
        if (wartend != null && !wartend.isCompleted) wartend.complete(n);
      } else {
        _antworten.remove(n['id'])?.complete(n);
      }
    }, onDone: _abreissen);
    return _verbindung = v;
  }

  /// Schließt die Verbindung, wie ein Client, der sich beendet.
  Future<void> schliessen() async {
    final v = _verbindung;
    _verbindung = null;
    await v?.schliessen();
    _abreissen();
  }

  /// Wer noch auf eine Antwort wartet, bekommt nie mehr eine: Die Verbindung ist
  /// zu (wie bei einem HTTP-Client, dessen Verbindung abgerissen wird).
  void _abreissen() {
    final offen = [..._antworten.values];
    _antworten.clear();
    for (final c in offen) {
      c.completeError(const SocketException('Verbindung beendet'));
    }
  }

  Future<Map> call(String method, [Map<String, Object?>? params, int? fehlercode]) async {
    final v = await _offen();
    final nummer = ++id;
    final antwort = _antworten[nummer] = Completer<Map>();
    v.senden(
      utf8.encode('${jsonEncode({'jsonrpc': '2.0', 'id': nummer, 'method': method, 'params': ?params})}\n'),
    );
    final decoded = await antwort.future.timeout(const Duration(seconds: 120));
    if (fehlercode != null) {
      final fehler = decoded['error'] as Map;
      expect(fehler['code'], fehlercode, reason: jsonEncode(decoded));
      return fehler;
    }
    expect(decoded['error'], isNull, reason: jsonEncode(decoded));
    return decoded['result'] as Map;
  }

  /// Meldet sich an und liefert die Antwort auf initialize.
  Future<Map> initialize() async {
    final antwort = await call('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'contract-test', 'version': '1'},
    });
    await notification('notifications/initialized');
    return antwort;
  }

  Future<void> notification(String method, [Map<String, Object?>? params]) async {
    final v = await _offen();
    v.senden(utf8.encode('${jsonEncode({'jsonrpc': '2.0', 'method': method, 'params': ?params})}\n'));
  }

  Future<String> tool(String name, Map<String, Object?> args) async {
    final r = await call('tools/call', {'name': name, 'arguments': args});
    return (r['content'] as List).map((e) => (e as Map)['text']).join('\n');
  }

  Future<String> waitStatus(
    String toolName,
    String number,
    bool Function(String) ready,
  ) async {
    // Asks until the status is reached, not a fixed number of times: under
    // load the background run gets there late (#502). Only the emergency
    // brake ends the wait.
    final uhr = Stopwatch()..start();
    var result = '';
    var runden = 0;
    while (true) {
      runden++;
      result = await tool(toolName, {'id': number});
      if (ready(result)) return result;
      if (uhr.elapsed >= notbremse) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    printOnFailure('Asked $toolName $runden times in ${uhr.elapsedMilliseconds} ms');
    fail('Status wurde nicht erreicht: $result');
  }
}
