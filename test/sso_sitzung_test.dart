// Die Sitzung einer SSO-Anmeldung halten und erneuern (E41): Verlängern nach
// Moodles Restzeit, Warnung ohne Haken, Ablauf mit Meldung und das Warten
// eines Werkzeugaufrufs auf die neue Anmeldung. Gegen ein Moodle-Doppel auf
// 127.0.0.1 mit vorgestellter Zeit (test/hilfen/fake_zeit.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/fake_anmelde_browser.dart';
import 'hilfen/fake_zeit.dart';

void main() {
  late HttpServer server;
  late Uri basis;
  late Protokoll protokoll;
  late MoodleZugang zugang;
  late FakeZeit zeit;

  /// Die Sitzung, die das Doppel gelten lässt, und ihre Restzeit in Sekunden.
  var gueltig = 'MoodleSessionx=gut';
  /// Wann Moodle die Sitzung ablaufen lässt, auf der vorgestellten Uhr.
  var ablauf = const Duration(hours: 8);
  final anfragen = <String>[];
  var touch = 0;
  var restFragen = 0;
  var userid = 42;
  var dienstAlsUmleitung = false;
  var touchAbgelaufen = false;
  /// Solange wahr, antwortet das Doppel auf die Frage nach der Restzeit nicht,
  /// sondern hält die Verbindung ([gehalten]) und merkt, wann die App sie
  /// schließt ([gehaltenZu]).
  var restzeitHalten = false;
  final gehalten = <Socket>[];
  var gehaltenZu = false;

  late String seite;
  String vorlage() =>
      '<html><body>Sie sind bereits angemeldet.<script>'
      'M.cfg = {"wwwroot":"$basis","sesskey":"abc123","userId":42};</script></body></html>';
  const formular =
      '<html><input name="logintoken" value="t"><script>M.cfg = {"sesskey":"gast","userId":0};</script></html>';

  setUp(() async {
    gueltig = 'MoodleSessionx=gut';
    ablauf = const Duration(hours: 8);
    anfragen.clear();
    touch = 0;
    restFragen = 0;
    userid = 42;
    dienstAlsUmleitung = false;
    touchAbgelaufen = false;
    restzeitHalten = false;
    gehalten.clear();
    gehaltenZu = false;
    zeit = FakeZeit();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    seite = vorlage();
    server.listen((req) async {
      final String rumpf;
      try {
        rumpf = await utf8.decodeStream(req);
      } on IOException {
        // Die App hat die Anfrage abgebrochen (Abmelden beendet die laufende
        // Frage des Wächters), oder der Test schließt das Doppel: Ein Server
        // nimmt das hin.
        return;
      }
      anfragen.add('${req.method} ${req.uri.path}');
      final drin = (req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '').contains(gueltig);
      final r = req.response;
      if (req.uri.path == '/lib/ajax/service.php' && dienstAlsUmleitung) {
        r
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, '/login/index.php');
      } else if (req.uri.path == '/lib/ajax/service.php') {
        r.headers.contentType = ContentType.json;
        final name = req.uri.queryParameters['info'];
        if (!drin || (touchAbgelaufen && name == 'core_session_touch')) {
          r.write(
            jsonEncode([
              {
                'error': true,
                'exception': {'errorcode': 'servicerequireslogin', 'message': 'x'},
              },
            ]),
          );
        } else if (name == 'core_session_time_remaining') {
          if (restzeitHalten) {
            final socket = await r.detachSocket(writeHeaders: false);
            gehalten.add(socket);
            socket.listen((_) {}, onDone: () => gehaltenZu = true, onError: (_) => gehaltenZu = true);
            return;
          }
          restFragen++;
          // Wie Moodle: Jede Anfrage verlängert die Sitzung, bevor der Dienst
          // antwortet -- außer mit `nosessionupdate`.
          if (req.uri.queryParameters['nosessionupdate'] != 'true') {
            ablauf = zeit.jetzt + const Duration(hours: 8);
          }
          r.write(
            jsonEncode([
              {
                'error': false,
                'data': {'userid': userid, 'timeremaining': (ablauf - zeit.jetzt).inSeconds},
              },
            ]),
          );
        } else if (name == 'core_session_touch') {
          touch++;
          ablauf = zeit.jetzt + const Duration(hours: 8);
          r.write(jsonEncode([{'error': false, 'data': true}]));
        }
        expect(rumpf, contains('"args":{}'));
      } else if (req.uri.path == '/login/index.php' && req.method == 'POST') {
        r
          ..headers.add(HttpHeaders.setCookieHeader, 'MoodleSessionx=gut; HttpOnly')
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, '/login/index.php?testsession=1');
      } else if (req.uri.path == '/login/index.php' && req.uri.queryParameters.containsKey('testsession')) {
        r
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, '/my/');
      } else if (req.uri.path == '/login/index.php') {
        r
          ..headers.contentType = ContentType.html
          ..write(drin ? seite : formular);
      } else if (drin) {
        r
          ..headers.contentType = ContentType.html
          ..write('<html><body>Kurs 12</body></html>');
      } else {
        r
          ..statusCode = 303
          ..headers.set(HttpHeaders.locationHeader, '/login/index.php');
      }
      try {
        await r.close();
      } on IOException {
        // Wie oben: Die Verbindung ist schon zu.
      }
    });
    protokoll = Protokoll();
    zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, basis)..timerFabrik = zeit.fabrik;
  });

  tearDown(() async {
    // Nur wenn der Test scheitert: wo die vorgestellte Uhr stand und was das
    // Doppel gesehen hat (#474).
    printOnFailure(
      'Diagnose (#474): vorgestellte Zeit ${zeit.jetzt}, gestellte Timer ${zeit.gestellt}, '
      'offen bis ${[for (final t in zeit.timer) t.faellig]}, restFragen $restFragen, touch $touch, '
      'Anfragen $anfragen',
    );
    zugang.abmelden(stillschweigend: true);
    for (final s in gehalten) {
      s.destroy();
    }
    await server.close(force: true);
  });

  String log() => protokoll.eintraege.map((e) => e.text).join('\n');

  Future<void> anmelden({String cookie = 'gut'}) => zugang.ssoAnmeldenFuerTest(
    starter: FakeAnmeldeStarter(
      cookies: {'MoodleSessionx': cookie},
      skript: (b) => b.navigiere('$basis/my/'),
    ),
  );

  /// Stellt die Zeit vor; Moodles Restzeit läuft mit.
  Future<void> vor(Duration d) => zeit.vor(d);

  /// Wartet, bis der Wächter seinen nächsten Timer gestellt hat. Vorher fragt
  /// er Moodle über einen echten Socket; unter Last kommt die Antwort spät,
  /// und eine vorgestellte Zeit ohne gestellten Timer ginge leer durch (#474).
  Future<void> waechterWartet() => FakeZeit.bis(() => zeit.timer.isNotEmpty);

  /// Moodle beendet die Sitzung (Ablauf, Standby des Rechners).
  void sitzungVerloren() => gueltig = 'MoodleSessionx=weg';

  group('Anmeldung aufrechterhalten', () {
    test('mit Haken: Moodles Restzeit fragen und zehn Minuten vor Ablauf verlängern', () async {
      zugang.ssoAufrechterhalten = true;
      await anmelden();
      await waechterWartet();
      expect(restFragen, 1);
      expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 50));
      expect(touch, 0);
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => touch == 1);
      // Nicht dauernd gefragt: je Takt eine Anfrage nach der Restzeit.
      expect(restFragen, lessThanOrEqualTo(3));
      expect(log(), isNot(contains('abc123')));
    });

    test('die Anfragen sind nur die beiden Sitzungsdienste, mit leeren Argumenten (A4)', () async {
      zugang.ssoAufrechterhalten = true;
      await anmelden();
      await waechterWartet();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => touch == 1);
      final dienste = anfragen.where((a) => a.contains('service.php'));
      expect(dienste, isNotEmpty);
      expect(log(), contains('POST /lib/ajax/service.php'));
    });

    test('ohne Haken: keine Verlängerung, aber die Warnung zehn Minuten vorher', () async {
      final warnungen = <Duration>[];
      zugang.ssoWarnung = (r, abbruch) async {
        warnungen.add(r);
        return false;
      };
      await anmelden();
      await waechterWartet();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => warnungen.isNotEmpty);
      expect(warnungen.single, const Duration(minutes: 10));
      expect(touch, 0);
    });

    test('die Frage nach der Restzeit verlängert die Sitzung nicht', () async {
      final warnungen = <Duration>[];
      zugang.ssoWarnung = (r, abbruch) async {
        warnungen.add(r);
        return false;
      };
      await anmelden();
      // Die Lehrkraft arbeitet nicht: Beim zweiten Fragen ist nur die Zeit
      // vergangen, und die Warnung kommt.
      await waechterWartet();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => warnungen.isNotEmpty);
      await waechterWartet();
      await vor(const Duration(minutes: 10));
      await FakeZeit.bis(() => !zugang.angemeldet);
    });

    test('„Weiterarbeiten“ verlängert die Sitzung', () async {
      zugang.ssoWarnung = (r, abbruch) async => true;
      await anmelden();
      await waechterWartet();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => touch == 1);
    });

    test('Passwort-Profile bekommen nie Verkehr dieser Art', () async {
      final z = await MoodleZugang.fuerTest(protokoll, basis, benutzer: 'e.mustermann', passwort: 'geheim')
        ..timerFabrik = zeit.fabrik
        ..ssoAufrechterhalten = true;
      await vor(const Duration(hours: 9));
      expect(zeit.gestellt, isEmpty);
      expect(anfragen.where((a) => a.contains('service.php')), isEmpty);
      z.abmelden(stillschweigend: true);
    });

    test('Abmelden beendet den Wächter', () async {
      zugang.ssoAufrechterhalten = true;
      await anmelden();
      await waechterWartet();
      zugang.abmelden();
      expect(zeit.timer, isEmpty);
      final vorher = anfragen.length;
      await vor(const Duration(hours: 9));
      expect(anfragen.length, vorher);
    });

    test('Abmelden bricht die laufende Frage nach der Restzeit ab', () async {
      restzeitHalten = true;
      await anmelden();
      await FakeZeit.bis(() => gehalten.length == 1);
      expect(gehaltenZu, isFalse);
      zugang.abmelden();
      // Die App schließt die Verbindung selbst; nach dem Ende der Sitzung läuft
      // keine Anfrage von ihr weiter.
      await FakeZeit.bis(() => gehaltenZu);
      expect(log(), contains('abgebrochen, niemand wartet mehr auf die Antwort'));
      expect(log(), isNot(contains('nicht erreicht')), reason: 'ein Abbruch ist kein Netzfehler');
    });
  });

  group('Sitzung abgelaufen', () {
    test('der Wächter merkt es nach dem Aufwachen und meldet es mit Grund', () async {
      final hinweise = <String>[];
      zugang.ssoAufrechterhalten = true;
      zugang.ssoAbgelaufenHinweis = (grund, erledigt) {
        hinweise.add(grund);
        return erledigt;
      };
      await anmelden();
      await waechterWartet();
      sitzungVerloren();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => hinweise.isNotEmpty);
      expect(hinweise.single, isNotEmpty);
      expect(zugang.angemeldet, isFalse);
      expect(log(), contains('SSO-Sitzung abgelaufen'));
      expect(touch, 0, reason: 'eine tote Sitzung wird nicht verlängert');
    });

    test('meldet Moodle Restzeit 0, gilt sie als abgelaufen', () async {
      final hinweise = <String>[];
      zugang.ssoAbgelaufenHinweis = (g, e) {
        hinweise.add(g);
        return e;
      };
      zugang.ssoWarnung = (r, a) async => false;
      await anmelden();
      await waechterWartet();
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => zugang.ssoAufrechterhalten || restFragen >= 2);
      ablauf = zeit.jetzt; // Moodle sagt: keine Restzeit mehr
      await waechterWartet();
      await vor(const Duration(minutes: 10));
      await FakeZeit.bis(() => hinweise.isNotEmpty);
    });

    test('ein Werkzeugaufruf wartet auf die neue Anmeldung und läuft dann weiter', () async {
      final hinweise = <(String, Future<void>)>[];
      zugang.ssoAbgelaufenHinweis = (g, e) {
        hinweise.add((g, e));
        return e;
      };
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      var fertig = false;
      unawaited(lesen.then((_) => fertig = true, onError: (_) {}));
      await FakeZeit.bis(() => hinweise.isNotEmpty);
      expect(fertig, isFalse);
      expect(zugang.angemeldet, isFalse);
      // Die Lehrkraft meldet sich im Browser neu an.
      gueltig = 'MoodleSessionx=neu';
      await anmelden(cookie: 'neu');
      final r = await lesen;
      expect(r.text, contains('Kurs 12'));
      await hinweise.single.$2; // der Hinweis ist erledigt, der Dialog schließt
      expect(zugang.angemeldet, isTrue);
      expect(hinweise, hasLength(1), reason: 'ein Hinweis, auch bei mehreren Wartenden');
    });

    test('zwei wartende Aufrufe führen zu einem Hinweis', () async {
      var n = 0;
      zugang.ssoAbgelaufenHinweis = (g, e) {
        n++;
        return e;
      };
      await anmelden();
      sitzungVerloren();
      final a = zugang.lesen('/course/view.php?id=12');
      final b = zugang.lesen('/course/view.php?id=13');
      unawaited(a.then((_) {}, onError: (_) {}));
      unawaited(b.then((_) {}, onError: (_) {}));
      await FakeZeit.bis(() => n > 0);
      gueltig = 'MoodleSessionx=neu';
      await anmelden(cookie: 'neu');
      expect((await a).text, contains('Kurs'));
      expect((await b).text, contains('Kurs'));
      expect(n, 1);
    });

    test('nach fünf Minuten ohne Anmeldung scheitert der Aufruf mit klarer Meldung', () async {
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      final fehler = expectLater(
        lesen,
        throwsA(
          isA<SsoSitzungAbgelaufen>().having((e) => e.meldung, 'meldung', allOf(contains('fünf Minuten'), contains('im Browser'))),
        ),
      );
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      await zeit.vor(const Duration(minutes: 5));
      await fehler;
      expect(log(), contains('fünf Minuten'));
    });

    test('bricht der Client ab, endet das Warten sofort', () async {
      await anmelden();
      sitzungVerloren();
      final abbruch = Completer<void>();
      final lesen = zugang.lesen('/course/view.php?id=12', abbruch: abbruch.future);
      final fehler = expectLater(lesen, throwsA(isA<MoodleAbgebrochen>()));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      abbruch.complete();
      await fehler;
    });

    test('Abmelden beendet wartende Aufrufe', () async {
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      final fehler = expectLater(lesen, throwsA(isA<NichtAngemeldet>()));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      zugang.abmelden();
      await fehler;
    });

    test('ein misslungener Anmeldeversuch lässt die Wartenden weiter warten', () async {
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      var fertig = false;
      unawaited(lesen.then((_) => fertig = true, onError: (_) => fertig = true));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      await expectLater(anmelden(cookie: 'falsch'), throwsA(isA<MoodleFehler>()));
      expect(fertig, isFalse);
      gueltig = 'MoodleSessionx=neu';
      await anmelden(cookie: 'neu');
      expect((await lesen).text, contains('Kurs 12'));
    });

    test('Schreiben in den Ablauf: kein Warten, SsoSitzungAbgelaufen (nie das wiederholbare SitzungAbgelaufen), Hinweis kommt', () async {
      final hinweise = <String>[];
      zugang.ssoAbgelaufenHinweis = (g, e) {
        hinweise.add(g);
        return e;
      };
      await anmelden();
      sitzungVerloren();
      await expectLater(
        zugang.senden('/course/editsection.php', [const MapEntry('id', '5'), const MapEntry('_qf__editsection_form', '1')]),
        throwsA(isA<SsoSitzungAbgelaufen>()),
      );
      expect(hinweise, hasLength(1));
      expect(zeit.gestellt, isNot(contains(const Duration(minutes: 5))), reason: 'hier wartet nichts');
      expect(anfragen.where((a) => a == 'POST /course/editsection.php'), hasLength(1));
    });

    test('bricht der Client ab, endet auch das Warten beim sesskey und beim Lesen im Aufruf', () async {
      await anmelden();
      zugang.sesskeyVergessenFuerTest();
      sitzungVerloren();
      final abbruch = Completer<void>();
      final f = Freigaben.mitAbbruch(abbruch.future, () => zugang.sesskey());
      final fehler = expectLater(f, throwsA(isA<MoodleAbgebrochen>()));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      abbruch.complete();
      await fehler;
    });

    test('ein späterer Aufruf holt den Hinweis noch einmal, wenn der erste Dialog zu ist', () async {
      var n = 0;
      var zu = Completer<void>();
      zugang.ssoAbgelaufenHinweis = (g, e) {
        n++;
        return zu.future;
      };
      await anmelden();
      sitzungVerloren();
      // Ein Aufruf, der fünf Minuten wartet und dann scheitert.
      Future<void> wartenLassen() async {
        final f = expectLater(zugang.lesen('/course/view.php?id=12'), throwsA(isA<SsoSitzungAbgelaufen>()));
        final bisher = zeit.gestellt.where((d) => d == const Duration(minutes: 5)).length;
        await FakeZeit.bis(() => zeit.gestellt.where((d) => d == const Duration(minutes: 5)).length > bisher);
        await zeit.vor(const Duration(minutes: 5));
        await f;
      }

      await wartenLassen();
      expect(n, 1);
      await wartenLassen();
      expect(n, 1, reason: 'der erste Dialog ist noch offen');
      zu.complete(); // Lehrkraft hat „Später“ gewählt
      zu = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await wartenLassen();
      expect(n, 2);
    });

    test('antwortet der Dienst mit einer Umleitung auf die Anmeldeseite, gilt die Sitzung als abgelaufen, einmal', () async {
      var n = 0;
      zugang.ssoAufrechterhalten = true;
      zugang.ssoAbgelaufenHinweis = (g, e) {
        n++;
        return e;
      };
      await anmelden();
      await waechterWartet();
      dienstAlsUmleitung = true;
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => n == 1);
      await vor(const Duration(hours: 5));
      expect(n, 1);
      expect(zugang.angemeldet, isFalse);
    });

    test('scheitert das Verlängern am Ablauf, meldet der Wächter ihn und hört auf', () async {
      var n = 0;
      zugang.ssoAufrechterhalten = true;
      zugang.ssoAbgelaufenHinweis = (g, e) {
        n++;
        return e;
      };
      await anmelden();
      await waechterWartet();
      touchAbgelaufen = true;
      await vor(const Duration(hours: 7, minutes: 50));
      await FakeZeit.bis(() => n == 1);
      final fragen = restFragen;
      await vor(const Duration(hours: 3));
      expect(n, 1);
      expect(restFragen, fragen);
    });

    test('eine neue Anmeldung mit Passwort beendet wartende Aufrufe', () async {
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      final fehler = expectLater(lesen, throwsA(isA<NichtAngemeldet>()));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      await zugang.anmelden('https://127.0.0.1:1', 'e.mustermann', 'geheim').then((_) {}, onError: (_) {});
      await fehler;
    });

    test('nach der neuen Anmeldung läuft der Wächter wieder', () async {
      zugang.ssoAufrechterhalten = true;
      zugang.ssoAbgelaufenHinweis = (g, e) => e;
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      unawaited(lesen.then((_) {}, onError: (_) {}));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      gueltig = 'MoodleSessionx=neu';
      await anmelden(cookie: 'neu');
      await lesen;
      await waechterWartet();
      expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 50));
    });

    test('während des Ablaufs: angemeldet ist falsch, die Anmeldung besteht für Prüfungen von Bindung und Vorgängen', () async {
      await anmelden();
      expect(zugang.ssoAbgelaufen, isFalse);
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      unawaited(lesen.then((_) {}, onError: (_) {}));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      expect(zugang.ssoAbgelaufen, isTrue);
      expect(zugang.angemeldet, isFalse);
      expect(zugang.anmeldungBesteht, isTrue);
      zugang.abmelden(stillschweigend: true);
      expect(zugang.anmeldungBesteht, isFalse);
      expect(zugang.ssoSitzung, isFalse, reason: 'ein Wechsel der Anmeldeart beendet die SSO-Sitzung');
    });

    test('Abmelden in Moodle bei abgelaufener Sitzung: keine Anfrage, wartende Aufrufe enden', () async {
      await anmelden();
      sitzungVerloren();
      final lesen = zugang.lesen('/course/view.php?id=12');
      final fehler = expectLater(lesen, throwsA(isA<NichtAngemeldet>()));
      await FakeZeit.bis(() => zeit.gestellt.contains(const Duration(minutes: 5)));
      anfragen.clear();
      await zugang.abmeldenInMoodle();
      await fehler;
      expect(anfragen.where((a) => a.contains('logout')), isEmpty);
      expect(zugang.anmeldungBesteht, isFalse);
    });

    test('Abmelden in Moodle bei laufender Sitzung ruft logout.php auf', () async {
      await anmelden();
      await zugang.lesen('/course/view.php?id=12');
      anfragen.clear();
      await zugang.abmeldenInMoodle();
      expect(anfragen, ['GET /login/logout.php']);
    });
  });
}
