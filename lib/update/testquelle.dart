// Ein Ordner anstelle von GitHub, nur für Marketplace und Plugin-Updates und nur
// zum Testen (docs/agents/testing.md): So lassen sich Update, Rückruf und
// „eingestellt“ durchspielen, ohne im echten Marketplace etwas anzulegen.
//
// Er wirkt nur, wenn alles zusammenkommt: ein Debug-Bau mit Testbetrieb
// (testschalter.dart), eine zweite Instanz (MOOCP_INSTANZ, unter Windows also
// nie) und [testquelleVariable]. Die zweite Instanz hat eigene Einstellungen;
// ein erfundener Rückruf landet so nicht in denen der normalen App.
//
// Die Adressen prüft vorher die Positivliste (updateliste.dart) wie immer. Im
// Ordner liegt je Repository `<Besitzer>/<Name>/<Datei>`, genau die Dateien
// seines neuesten Releases.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../einstellungen_ort.dart';
import '../testschalter.dart';

const testquelleVariable = 'MOOCP_TEST_GITHUB';

/// Die Antwort auf [uri] aus dem Testordner; null, wenn GitHub gefragt wird.
HttpClientResponse? testquelleAntwort(Uri uri) {
  if (!testbetriebAktiv) return null;
  final wurzel = ortsUmgebung[testquelleVariable];
  if (wurzel == null || wurzel.isEmpty || !zweiteInstanz) return null;
  // api.github.com/repos/<o>/<r>/releases/latest
  // github.com/<o>/<r>/releases/latest/download/<datei>
  // github.com/<o>/<r>/releases/download/<tag>/<datei>
  final teile = uri.pathSegments;
  final bytes = uri.host == 'api.github.com'
      ? _release(Directory(p.join(wurzel, teile[1], teile[2])), '${teile[1]}/${teile[2]}')
      : _inhalt(File(p.join(wurzel, teile[0], teile[1], teile.last)));
  return _Antwort(bytes);
}

List<int>? _inhalt(File datei) => datei.existsSync() ? datei.readAsBytesSync() : null;

/// Was GitHub zum neuesten Release nennt, aus den Dateien des Ordners; die
/// Version steht in seiner `plugin.json`.
List<int>? _release(Directory ordner, String herkunft) {
  final beschreibung = _inhalt(File(p.join(ordner.path, 'plugin.json')));
  if (beschreibung == null) return null;
  final tag = 'v${(jsonDecode(utf8.decode(beschreibung)) as Map)['version']}';
  return utf8.encode(jsonEncode({
    'tag_name': tag,
    'assets': [
      for (final d in ordner.listSync().whereType<File>())
        {
          'name': p.basename(d.path),
          'size': d.lengthSync(),
          'browser_download_url': 'https://github.com/$herkunft/releases/download/$tag/${p.basename(d.path)}',
        },
    ],
  }));
}

/// So viel von einer Antwort, wie update.dart liest.
class _Antwort extends Stream<List<int>> implements HttpClientResponse {
  _Antwort(this._bytes);

  final List<int>? _bytes;

  @override
  int get statusCode => _bytes == null ? HttpStatus.notFound : HttpStatus.ok;

  @override
  int get contentLength => _bytes?.length ?? 0;

  @override
  HttpHeaders get headers => _Kopf();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(_bytes ?? const [])
      .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Kopf implements HttpHeaders {
  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
