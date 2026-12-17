// The update search started for a reason (E44, UpdateOccasion): the reason
// stands above the offer, a search without result gets its own message, and a
// refusal returns false. GitHub is replaced by HttpOverrides.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/update.dart';
import 'package:moocp/update/update_dialoge.dart';
import 'package:moocp/update/updateliste.dart';

const _herkunft = 'Moodle-in-Niedersachsene-V/moocp';
final String _adresse = releaseAbfrage(_herkunft).toString();

const _occasion = UpdateOccasion(
  reason: 'Die Druckaufbereitung auf dieser Moodle-Instanz (Version 2) ist neuer als die, die moocp kennt (Version 1).',
  noUpdateTitle: 'Druckaufbereitung neuer als moocp',
  noUpdateText: 'Eine neuere moocp-Version gibt es derzeit nicht.',
);

String _release(String version) => jsonEncode({
      'tag_name': 'v$version',
      'assets': [
        {
          'name': 'moocp_setup_$version.exe',
          'browser_download_url':
              'https://github.com/$_herkunft/releases/download/v$version/moocp_setup_$version.exe',
        }
      ],
    });

class _Kopf extends Fake implements HttpHeaders {
  @override
  String? value(String name) => null;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Antwort extends Stream<List<int>> implements HttpClientResponse {
  _Antwort(this.status, this.text);
  final int status;
  final String text;
  @override
  int get statusCode => status;
  @override
  HttpHeaders get headers => _Kopf();
  @override
  int get contentLength => -1;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.fromIterable([utf8.encode(text)])
          .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Anfrage extends Fake implements HttpClientRequest {
  _Anfrage(this.antwort);
  final _Antwort antwort;
  @override
  set followRedirects(bool wert) {}
  @override
  HttpHeaders get headers => _Kopf();
  @override
  Future<HttpClientResponse> close() async => antwort;
}

class _Klient extends Fake implements HttpClient {
  _Klient(this.github);
  final _GitHub github;
  @override
  set connectionTimeout(Duration? wert) {}
  @override
  set userAgent(String? wert) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    github.gefragt.add(url.toString());
    final text = github.antworten[url.toString()];
    if (text == null) throw StateError('Unerwartete Anfrage: $url');
    return _Anfrage(_Antwort(200, text));
  }
  @override
  void close({bool force = false}) {}
}

class _GitHub extends HttpOverrides {
  _GitHub(this.antworten);
  final Map<String, String> antworten;
  final List<String> gefragt = [];
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Klient(this);
}

class _Einstellungen extends Einstellungen {
  _Einstellungen({bool? suchen}) : super(updatePruefen: suchen);
  @override
  Future<void> speichern() async {}
}

void main() {
  late HttpOverrides? vorher;
  setUp(() => vorher = HttpOverrides.current);
  tearDown(() => HttpOverrides.global = vorher);

  Future<bool> start(WidgetTester tester, _GitHub github, Einstellungen e, {UpdateOccasion? occasion}) async {
    HttpOverrides.global = github;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    var ergebnis = false;
    unawaited(updateSchritt(tester.element(find.byType(Scaffold)),
            einstellungen: e, protokoll: Protokoll(), eigene: '0.10.0', occasion: occasion)
        .then((v) => ergebnis = v));
    await tester.pumpAndSettle();
    return ergebnis;
  }

  testWidgets('the reason stands above the offer, also when the daily search is off', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    await start(tester, github, _Einstellungen(suchen: false), occasion: _occasion);
    expect(find.text('Version 0.11.0 ist verfügbar'), findsOneWidget);
    expect(find.text(_occasion.reason), findsOneWidget);
    expect(find.text('Sie verwenden moocp 0.10.0.'), findsOneWidget);
    expect(tester.getTopLeft(find.text(_occasion.reason)).dy,
        lessThan(tester.getTopLeft(find.text('Sie verwenden moocp 0.10.0.')).dy));
    expect(github.gefragt, [_adresse]);
  });

  testWidgets('without an occasion the daily search off asks nothing', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    await start(tester, github, _Einstellungen(suchen: false));
    expect(github.gefragt, isEmpty);
    expect(find.text('Version 0.11.0 ist verfügbar'), findsNothing);
  });

  testWidgets('nothing newer found: its own message with the title of the occasion', (tester) async {
    final github = _GitHub({_adresse: _release('0.10.0')});
    await start(tester, github, _Einstellungen(suchen: true), occasion: _occasion);
    expect(find.text('Druckaufbereitung neuer als moocp'), findsOneWidget);
    expect(find.text(_occasion.noUpdateText), findsOneWidget);
    expect(find.text('Nach Updates gesucht'), findsNothing);
    expect(find.textContaining('ist die neueste Version'), findsNothing);
  });

  testWidgets('an occasion searches although the search ran today already', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    final e = _Einstellungen(suchen: true)..updateZuletzt = tagesdatum(DateTime.now());
    await start(tester, github, e, occasion: _occasion);
    expect(github.gefragt, [_adresse]);
    expect(find.text('Version 0.11.0 ist verfügbar'), findsOneWidget);
  });

  testWidgets('never asked and agreed to this one search: no question, setting unchanged', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    HttpOverrides.global = github;
    final e = _Einstellungen();
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(updateSchritt(tester.element(find.byType(Scaffold)),
        einstellungen: e, protokoll: Protokoll(), eigene: '0.10.0', occasion: _occasion, agreedOnce: true));
    await tester.pumpAndSettle();
    expect(find.text('Automatisch nach Updates suchen?'), findsNothing);
    expect(find.text('Version 0.11.0 ist verfügbar'), findsOneWidget);
    expect(github.gefragt, [_adresse]);
    expect(e.updatePruefen, isNull);
  });

  testWidgets('never asked and not agreed: the question about the daily search comes first', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    await start(tester, github, _Einstellungen(), occasion: _occasion);
    expect(find.text('Automatisch nach Updates suchen?'), findsOneWidget);
    expect(github.gefragt, isEmpty);
  });

  testWidgets('declining the offer returns false', (tester) async {
    final github = _GitHub({_adresse: _release('0.11.0')});
    HttpOverrides.global = github;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final ergebnis = updateSchritt(tester.element(find.byType(Scaffold)),
        einstellungen: _Einstellungen(suchen: true), protokoll: Protokoll(), eigene: '0.10.0', occasion: _occasion);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jetzt nicht'));
    await tester.pumpAndSettle();
    expect(await ergebnis, isFalse);
  });
}
