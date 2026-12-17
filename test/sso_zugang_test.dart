// Die SSO-Anmeldung im Zugang (E41): Cookies aus dem Browser übernehmen, mit
// einer eigenen Anfrage prüfen, nie ein Passwort versuchen, Abmelden auch in
// Moodle. Gegen ein Moodle-Doppel auf 127.0.0.1 und einen nachgebauten
// Anmelde-Browser (test/hilfen/fake_anmelde_browser.dart).
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sso_anmeldung.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/fake_anmelde_browser.dart';

void main() {
  late HttpServer server;
  late Uri basis;
  late Protokoll protokoll;
  late MoodleZugang zugang;

  /// Die Sitzung, die das Doppel gelten lässt.
  var gueltig = 'MoodleSessionx=gut';
  final anfragen = <String>[];
  var logoutZiel = '/login/index.php';
  var sesskeyAnzeigen = true;

  late String seite;
  String vorlage() =>
      '<html><body>Sie sind bereits angemeldet.<script>'
      'M.cfg = {"wwwroot":"$basis","sesskey":"abc123","userId":42};</script></body></html>';
  const formular =
      '<html><input name="logintoken" value="t"><script>M.cfg = {"sesskey":"gast","userId":0};</script></html>';

  setUp(() async {
    gueltig = 'MoodleSessionx=gut';
    anfragen.clear();
    logoutZiel = '/login/index.php';
    sesskeyAnzeigen = true;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    seite = vorlage();
    Future<void> antworten(HttpRequest req) async {
      await req.drain<void>();
      // Die Anfragen des Sitzungswächters (sso_sitzung_test.dart) zählen hier nicht.
      if (req.uri.path != '/lib/ajax/service.php') anfragen.add('${req.method} ${req.uri}');
      final cookie = req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '';
      final drin = cookie.contains(gueltig);
      final r = req.response;
      if (req.uri.path == '/login/logout.php') {
        if (drin && req.uri.queryParameters['sesskey'] == 'abc123') {
          gueltig = 'MoodleSessionx=weg';
        }
        r
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, logoutZiel);
      } else if (req.uri.path == '/login/index.php') {
        r
          ..headers.contentType = ContentType.html
          ..write(
            drin
                ? (sesskeyAnzeigen
                      ? seite
                      : '<html>Sie sind bereits angemeldet.</html>')
                : formular,
          );
      } else if (drin) {
        r
          ..headers.contentType = ContentType.html
          ..write('<html><body>Kurs 12</body></html>');
      } else {
        r
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, '/login/index.php');
      }
      await r.close();
    }

    server.listen((req) async {
      // tearDown schließt den Server hart; eine Anfrage des Sitzungswächters, die
      // dann noch läuft, reißt hier ab. Das ist das Ende des Tests, kein Fehler.
      try {
        await antworten(req);
      } on HttpException {
        // Verbindung beim Schließen abgerissen.
      }
    });
    protokoll = Protokoll();
    zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, basis);
  });

  tearDown(() async {
    zugang.abmelden(stillschweigend: true);
    await server.close(force: true);
  });

  String log() => protokoll.eintraege.map((e) => e.text).join('\n');

  Future<void> anmelden({String cookie = 'gut', Future<void>? abbruch}) =>
      zugang.ssoAnmeldenFuerTest(
        starter: FakeAnmeldeStarter(
          cookies: {'MoodleSessionx': cookie},
          skript: (b) => b.navigiere('$basis/my/'),
        ),
        abbruch: abbruch,
      );

  test('nach der Anmeldung im Browser arbeitet der Zugang mit der übernommenen Sitzung', () async {
    await anmelden();
    expect(zugang.angemeldet, isTrue);
    expect(zugang.eigeneId, 42);
    expect(zugang.sesskeyBekannt, 'abc123');
    final r = await zugang.lesen('/course/view.php?id=12');
    expect(r.text, contains('Kurs 12'));
    expect(log(), contains('SSO-Anmeldung gestartet'));
    expect(log(), contains('SSO-Anmeldung abgeschlossen'));
  });

  test('nach der SSO-Anmeldung prüft die App die Druckaufbereitung, ohne die Anmeldung aufzuhalten (E44)', () async {
    seite = seite.replaceFirst(
      '</body>',
      '<link rel="stylesheet" href="$basis/theme/styles.php/boost/17_1/all">'
          '<script>var wurzel = "ab-print-root"; var AB_VERSION = 1;</script></body>',
    );
    await anmelden();
    expect(zugang.angemeldet, isTrue);
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return zugang.druckaufbereitungStand.value == null;
    }).timeout(const Duration(seconds: 5));
    // Das Doppel liefert für das Stylesheet eine Seite ohne die Marken: Skript
    // allein vorhanden, also unvollständig.
    expect(zugang.druckaufbereitungStand.value!.status.name, 'incomplete');
    expect(anfragen, contains('GET /theme/styles.php/boost/17_1/all'));
    expect(log().split('\n').where((z) => z.startsWith('Druckaufbereitung')), hasLength(1));
  });

  test('das Protokoll enthält weder Cookie noch Sitzungswerte (A4)', () async {
    await anmelden();
    await zugang.lesen('/course/view.php?id=12');
    expect(log(), isNot(contains('gut')));
    expect(log(), isNot(contains('abc123')));
    expect(log(), isNot(contains('MoodleSession')));
  });

  test('nennt Moodle eine andere Adresse als die eingegebene, gilt die Sitzung nicht (E40)', () async {
    seite = seite.replaceFirst('$basis', 'https://andere.schule.example');
    await expectLater(anmelden(), throwsA(isA<MoodleFehler>()));
    expect(zugang.angemeldet, isFalse);
    expect(log(), contains('SSO-Anmeldung fehlgeschlagen'));
  });

  test('eine Adresse mit Unterordner bricht ab, bevor ein Browser aufgeht (E40)', () async {
    final starter = FakeAnmeldeStarter(cookies: const {}, skript: (_) {});
    await expectLater(
      zugang.ssoAnmelden('https://moodle.schule.example/schule', starter: starter),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Unterordner'))),
    );
    expect(log(), isNot(contains('SSO-Anmeldung gestartet')));
  });

  test('wirft Moodle die Sitzung weg, ist die Anmeldung gescheitert und nichts bleibt', () async {
    await expectLater(anmelden(cookie: 'falsch'), throwsA(isA<MoodleFehler>()));
    expect(zugang.angemeldet, isFalse);
    expect(zugang.eigeneId, isNull);
    expect(log(), contains('SSO-Anmeldung fehlgeschlagen'));
    expect(log(), isNot(contains('abgeschlossen')));
    // Kein Passwortversuch: nur die eine Prüfanfrage, kein POST.
    expect(anfragen.where((a) => a.startsWith('POST')), isEmpty);
  });

  test('kam nur ein Gast-Cookie zurück, sagt die Meldung es', () async {
    await expectLater(
      anmelden(cookie: 'falsch'),
      throwsA(
        isA<MoodleFehler>().having(
          (e) => e.meldung,
          'meldung',
          contains('nur als Gast'),
        ),
      ),
    );
  });

  test(
    'ohne sesskey in der Antwort gilt die Sitzung nicht als bestätigt',
    () async {
      sesskeyAnzeigen = false;
      await expectLater(anmelden(), throwsA(isA<MoodleFehler>()));
      expect(zugang.angemeldet, isFalse);
    },
  );

  test('Abbruch: abgebrochen im Protokoll, nicht angemeldet', () async {
    final abbruch = Completer<void>();
    final f = zugang.ssoAnmeldenFuerTest(
      starter: FakeAnmeldeStarter(skript: (_) => abbruch.complete()),
      abbruch: abbruch.future,
    );
    await expectLater(f, throwsA(isA<SsoAbgebrochen>()));
    expect(zugang.angemeldet, isFalse);
    expect(log(), contains('SSO-Anmeldung abgebrochen'));
  });

  test('kein Browser: Fehler mit Grund im Protokoll, ohne Adressen', () async {
    final f = zugang.ssoAnmeldenFuerTest(
      starter: FakeAnmeldeStarter(
        fehler: MoodleFehler('Weder Edge noch Chrome ist zu finden'),
      ),
    );
    await expectLater(f, throwsA(isA<MoodleFehler>()));
    expect(zugang.angemeldet, isFalse);
    expect(log(), contains('SSO-Anmeldung fehlgeschlagen'));
  });

  test('abgelaufene SSO-Sitzung: klare Meldung, kein Passwortversuch, nicht mehr angemeldet', () async {
    zugang.ssoWartefrist = const Duration(milliseconds: 50);
    await anmelden();
    gueltig = 'MoodleSessionx=ablauf';
    anfragen.clear();
    await expectLater(
      zugang.lesen('/course/view.php?id=12'),
      throwsA(
        isA<SsoSitzungAbgelaufen>().having(
          (e) => e.meldung,
          'meldung',
          contains('im Browser'),
        ),
      ),
    );
    expect(zugang.angemeldet, isFalse);
    expect(anfragen.where((a) => a.startsWith('POST')), isEmpty);
    expect(
      anfragen
          .where((a) => a.contains('/login/index.php') && a.startsWith('GET'))
          .length,
      lessThanOrEqualTo(1),
    );
  });

  test(
    'Abmelden beendet auch die Sitzung in Moodle und folgt dem Ziel nicht',
    () async {
      await anmelden();
      logoutZiel = 'https://idp.schule.example/logout';
      anfragen.clear();
      await zugang.abmeldenInMoodle();
      expect(zugang.angemeldet, isFalse);
      expect(
        gueltig,
        'MoodleSessionx=weg',
        reason: 'Moodle hat die Sitzung beendet',
      );
      expect(anfragen, ['GET /login/logout.php?sesskey=abc123']);
      expect(log(), isNot(contains('idp.schule.example')));
      expect(log(), isNot(contains('abc123')));
    },
  );

  test(
    'Abmelden ohne bekannten sesskey versucht kein Logout, verwirft nur lokal',
    () async {
      await anmelden();
      zugang.sesskeyVergessenFuerTest();
      anfragen.clear();
      await zugang.abmeldenInMoodle();
      expect(zugang.angemeldet, isFalse);
      expect(anfragen, isEmpty);
    },
  );

  test('ein Passwort-Zugang meldet sich weiter nur lokal ab', () async {
    // Kein SSO: abmeldenInMoodle ruft Moodle nicht an.
    anfragen.clear();
    await zugang.abmeldenInMoodle();
    expect(anfragen, isEmpty);
  });
}
