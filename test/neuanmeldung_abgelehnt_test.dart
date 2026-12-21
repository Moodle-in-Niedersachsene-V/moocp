// Lehnt Moodle bei der stillen Neuanmeldung das Passwort ab (das Passwort
// wurde inzwischen bei Moodle geändert), meldet der Zugang das der Oberfläche,
// der das Profil gehört: Sie verwirft das gespeicherte Passwort, sonst
// versuchte der nächste Start es wieder (E7, #284). Nicht gemeldet wird, was
// kein abgelehntes Passwort ist, etwa ein Schutzdienst vor Moodle.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

void main() {
  late HttpServer moodle;
  late Uri basis;
  var eingeloggt = false;
  var passwortGilt = true;
  var schutzBeiPost = false;
  var formulare = 0;
  String? loginUmleitung;
  var immerFormular = false;

  setUp(() async {
    eingeloggt = false;
    passwortGilt = true;
    schutzBeiPost = false;
    formulare = 0;
    loginUmleitung = null;
    immerFormular = false;
    moodle = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${moodle.port}');
    moodle.listen((req) async {
      await req.drain<void>();
      Future<void> umleiten(String ziel) async {
        unawaited(req.response.redirect(Uri.parse(ziel), status: HttpStatus.seeOther));
        await req.response.close();
      }

      if (req.uri.path == '/login/index.php' && req.method == 'POST') {
        formulare++;
        if (schutzBeiPost) {
          req.response
            ..statusCode = 403
            ..headers.set('cf-mitigated', 'challenge')
            ..headers.set('cf-ray', 'abc123-FRA')
            ..headers.contentType = ContentType.html
            ..write('<html>Just a moment...</html>');
          return req.response.close();
        }
        // Moodle lehnt ab: wieder die Anmeldeseite, ohne testsession.
        return umleiten(passwortGilt ? '/login/index.php?testsession=1' : '/login/index.php');
      }
      if (req.uri.path == '/login/index.php' && req.uri.queryParameters.containsKey('testsession')) {
        eingeloggt = true;
        return umleiten('/my/');
      }
      if (req.uri.path == '/login/index.php') {
        if (loginUmleitung != null && !eingeloggt) {
          final ziel = loginUmleitung!;
          loginUmleitung = null;
          return umleiten(ziel);
        }
        req.response
          ..headers.contentType = ContentType.html
          ..write(eingeloggt && !immerFormular ? '<html><script>M.cfg = {"sesskey":"sk","userId":1};</script></html>' : '<html><input name="logintoken" value="t"></html>');
        return req.response.close();
      }
      if (!eingeloggt) return umleiten('/login/index.php');
      req.response
        ..headers.contentType = ContentType.html
        ..write('<html>Kurs 12</html>');
      await req.response.close();
    });
  });

  tearDown(() => moodle.close(force: true));

  test('abgelehnt: genau ein Aufruf mit Benutzername, Passwort und bestätigter Instanzadresse, danach abgemeldet', () async {
    final protokoll = Protokoll();
    final z = await MoodleZugang.fuerTest(protokoll, basis, benutzer: 'e.mustermann', passwort: 'geheim');
    final instanzadresse = z.instanz!.anzeige;
    final aufrufe = <String>[];
    z.neuanmeldungAbgelehnt = (benutzer, passwort, adresse) async => aufrufe.add('$benutzer|$passwort|$adresse');

    // Die Sitzung läuft ab, und inzwischen gilt bei Moodle ein anderes Passwort.
    eingeloggt = false;
    passwortGilt = false;
    await expectLater(z.lesen('/course/view.php?id=12'), throwsA(isA<MoodleFehler>()));

    expect(formulare, 2, reason: 'genau eine Neuanmeldung');
    expect(aufrufe, ['e.mustermann|geheim|$instanzadresse']);
    expect(z.angemeldet, isFalse);
    expect(protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains('geheim')));
  });

  test('scheitert die Oberfläche am Speicher, endet die Neuanmeldung trotzdem mit „bitte neu anmelden“', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    z.neuanmeldungAbgelehnt = (_, _, _) async => throw StateError('Speicher nicht erreichbar');
    eingeloggt = false;
    passwortGilt = false;

    final fehler = await z.lesen('/course/view.php?id=12').then<Object?>((_) => null, onError: (Object e) => e);
    expect(fehler, isA<MoodleFehler>());
    expect(fehler, isNot(isA<MoodleAnmeldungAbgelehnt>()), reason: 'wie bisher: „Sitzung abgelaufen …“');
    expect(z.angemeldet, isFalse);
  });

  test('ein Schutzdienst vor Moodle ist kein abgelehntes Passwort: kein Aufruf (Gegenprobe)', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    var aufrufe = 0;
    z.neuanmeldungAbgelehnt = (_, _, _) async => aufrufe++;
    eingeloggt = false;
    schutzBeiPost = true;

    await expectLater(z.lesen('/course/view.php?id=12'), throwsA(isA<MoodleNichtErreichbar>()));
    expect(aufrufe, 0);
    expect(z.angemeldet, isTrue, reason: 'die Zugangsdaten bleiben');
  });
  test('sesskey: Weiterleitung zur Anmeldung erneuert die Sitzung genau einmal', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    eingeloggt = false;
    loginUmleitung = '/login/index.php?expired=1';
    z.sesskeyVergessenFuerTest();
    expect(await z.sesskey(), 'sk');
    expect(formulare, 2);
    expect(z.angemeldet, isTrue);
  });

  test('sesskey: unbekanntes Weiterleitungsziel löst keine Neuanmeldung aus', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    eingeloggt = false;
    loginUmleitung = '/unknown.php?secret=hidden';
    z.sesskeyVergessenFuerTest();
    final fehler = await z.sesskey().then<Object?>((_) => null, onError: (Object e) => e);
    expect(fehler.toString(), contains('/unknown.php'));
    expect(fehler.toString(), isNot(contains('secret')));
    expect(formulare, 1);
  });

  test('sesskey: fehlgeschlagene Neuanmeldung meldet die abgelaufene Sitzung', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    eingeloggt = false;
    passwortGilt = false;
    loginUmleitung = '/login/index.php?expired=1';
    z.sesskeyVergessenFuerTest();
    final fehler = await z.sesskey().then<Object?>((_) => null, onError: (Object e) => e);
    expect(fehler.toString(), contains('Sitzung abgelaufen, in moocp neu anmelden'));
    expect(formulare, 2);
    expect(z.angemeldet, isFalse);
    await expectLater(z.sesskey(), throwsA(isA<NichtAngemeldet>()));
    expect(formulare, 2);
  });

  test('sesskey: Schutzdienst bei Neuanmeldung erhält den Anmeldestatus', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    eingeloggt = false;
    schutzBeiPost = true;
    loginUmleitung = '/login/index.php?expired=1';
    z.sesskeyVergessenFuerTest();
    await expectLater(z.sesskey(), throwsA(isA<MoodleNichtErreichbar>()));
    expect(z.angemeldet, isTrue);
  });

  test('sesskey: nach erneutem Anmeldeformular kein weiterer Versuch', () async {
    final z = await MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim');
    eingeloggt = false;
    immerFormular = true;
    loginUmleitung = '/login/index.php?expired=1';
    z.sesskeyVergessenFuerTest();
    await expectLater(z.sesskey(), throwsA(isA<MoodleFehler>()));
    expect(formulare, 2);
    expect(z.angemeldet, isFalse);
    await expectLater(z.sesskey(), throwsA(isA<NichtAngemeldet>()));
    expect(formulare, 2);
  });

}
