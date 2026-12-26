// HTTP-Schutz, zeitkonstanter Schlüsselvergleich, 1-MB-Body-Framing und
// JSON-Antwortausgabe für die Adresse der App für Plugins (app_adresse.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../hauptbereich.dart' show isolateSchwelleZeichen;
import '../moodle_lesen.dart';

const _erlaubteHosts = {'127.0.0.1', 'localhost'};

/// Host und Origin wie beim MCP-Server (mcp_dart, allowedHosts): Der Host
/// muss 127.0.0.1 oder localhost heißen; ein Origin, wenn es einen gibt,
/// ebenso, und „null“ nie.
bool hostErlaubt(HttpRequest r) {
  final host = r.headers.value(HttpHeaders.hostHeader)?.trim().toLowerCase();
  if (host == null || host.isEmpty) return false;
  final i = host.indexOf(':');
  final name = i >= 0 && i == host.lastIndexOf(':') ? host.substring(0, i) : host;
  if (!_erlaubteHosts.contains(name)) return false;
  final origin = r.headers.value('origin')?.trim();
  if (origin == null || origin.isEmpty) return true;
  if (origin.toLowerCase() == 'null') return false;
  final u = Uri.tryParse(origin);
  return u != null && u.host.isNotEmpty && _erlaubteHosts.contains(u.host.toLowerCase());
}

/// Vergleicht zwei Schlüssel in einer Zeit, die nur von der Länge von [a]
/// abhängt, nicht davon, wo sie sich unterscheiden.
bool schluesselGleich(List<int> a, List<int> b) {
  if (a.isEmpty || b.isEmpty) return false;
  var d = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i < b.length ? i : 0];
  }
  return d == 0;
}

/// Der Inhalt der Anfrage als JSON-Objekt, höchstens [anfrageHoechstens]
/// Bytes; ein leerer Inhalt gilt als `{}`. Sonst die Antwort mit dem Fehler.
Future<Object> anfrageInhaltLesen(HttpRequest r, {required int anfrageHoechstens}) async {
  PluginAntwort zuGross() =>
      pluginFehler(HttpStatus.requestEntityTooLarge, 'Die Anfrage ist größer als $anfrageHoechstens Bytes.');

  if (r.contentLength > anfrageHoechstens) {
    r.response.persistentConnection = false;
    return zuGross();
  }
  final bytes = BytesBuilder(copy: false);
  final fertig = Completer<bool>();
  // Absichtlich nie abgebrochen: Ein Abbruch schlösse die Verbindung, bevor die
  // 413-Antwort hinausgeht; sonst endet es über onDone/onError.
  // ignore: cancel_subscriptions
  late final StreamSubscription<List<int>> abo;
  abo = r.listen(
    (teil) {
      if (fertig.isCompleted) return;
      if (bytes.length + teil.length > anfrageHoechstens) {
        bytes.clear();
        abo.pause();
        fertig.complete(false);
        return;
      }
      bytes.add(teil);
    },
    onDone: () {
      if (!fertig.isCompleted) fertig.complete(true);
    },
    onError: (Object x) {
      if (!fertig.isCompleted) fertig.completeError(x);
    },
    cancelOnError: true,
  );
  if (!await fertig.future) {
    r.response.persistentConnection = false;
    return zuGross();
  }
  if (bytes.isEmpty) return <String, Object?>{};
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(bytes.takeBytes()));
  } on FormatException {
    return pluginFehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage ist kein gültiges JSON in UTF-8.');
  }
  if (json is! Map<String, Object?>) {
    return pluginFehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage muss ein JSON-Objekt sein.');
  }
  return json;
}

/// Schreibt [antwort] als JSON-Antwort mit `Cache-Control: no-store` (und bei
/// 401 `WWW-Authenticate: Bearer`). Große Texte werden in einem Isolate
/// serialisiert, damit der UI-Thread frei bleibt.
Future<void> antwortSchreiben(HttpRequest r, PluginAntwort antwort) async {
  try {
    final res = r.response
      ..statusCode = antwort.status
      ..headers.contentType = ContentType.json
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (antwort.status == HttpStatus.unauthorized) {
      res.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Bearer');
    }
    final text = antwort.json['text'];
    if (text is String && text.length >= isolateSchwelleZeichen) {
      final daten = antwort.json;
      final bytes = await Isolate.run(() => utf8.encode(jsonEncode(daten)));
      res.add(bytes);
    } else {
      res.write(jsonEncode(antwort.json));
    }
    await res.close();
  } catch (_) {
    // Das Plugin wartet nicht mehr auf die Antwort.
  }
}
