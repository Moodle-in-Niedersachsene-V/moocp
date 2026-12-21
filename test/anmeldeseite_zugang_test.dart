// Die Erkennung der Anmeldeart über den Zugang: Er liest die Anmeldeseite
// einer Instanz (nur diese, mit der Positivliste), folgt keiner Umleitung und
// öffnet nie die Adresse eines erkannten Knopfs (E41).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/anmeldeseite.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/anmeldeseiten.dart';

void main() {
  late HttpServer server;
  late Uri basis;
  late List<String> anfragen;

  /// Der Fake-Moodle: [antwort] bestimmt, was `/login/index.php` liefert.
  Future<void> starten(Future<void> Function(HttpRequest) antwort) async {
    anfragen = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      anfragen.add('${req.method} ${req.uri}');
      await req.drain<void>();
      await antwort(req);
      await req.response.close();
    });
  }

  tearDown(() => server.close(force: true));

  /// Die Seite aus den Tests der Erkennung, mit der Adresse des Fake-Moodle.
  String seiteFuer(String html) => html.replaceAll(wurzel, basis.toString());

  test('liest die Anmeldeseite und nennt die Knöpfe, ohne eine Adresse darin zu öffnen', () async {
    await starten((req) async {
      req.response
        ..headers.contentType = ContentType.html
        ..write(seiteFuer(seite45([oauth2Anbieter, oidcAnbieter])));
    });
    final z = MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis);
    final s = await z.anmeldeseiteLesen();
    expect(s.optionen.map((o) => o.art), [SsoArt.oauth2, SsoArt.oidc]);
    expect(s.hatFormular, isTrue);
    expect(anfragen, ['GET /login/index.php']);
    expect(z.angemeldet, isFalse);
  });

  test('das Protokoll nennt Arten und Zahl, keine Namen, Adressen oder sesskey', () async {
    await starten((req) async {
      req.response
        ..headers.contentType = ContentType.html
        ..write(seiteFuer(seite45([oauth2Anbieter])));
    });
    final p = Protokoll();
    await MoodleZugang.fuerTestOhneAnmeldung(p, basis).anmeldeseiteLesen();
    final text = p.eintraege.map((e) => e.text).join('\n');
    expect(text, contains('Anmeldeseite'));
    expect(text, contains('oauth2'));
    expect(text, isNot(contains('Muster-Bildungscloud')));
    expect(text, isNot(contains('GastKey123')));
    expect(text, isNot(contains('/auth/')));
  });

  test('sofortige Umleitung auf einen anderen Rechner: nicht gefolgt, als Weiterleitung gemeldet', () async {
    await starten((req) async {
      req.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'https://idp.schule.example/authorize?client_id=x&state=geheim');
    });
    final p = Protokoll();
    final s = await MoodleZugang.fuerTestOhneAnmeldung(p, basis).anmeldeseiteLesen();
    expect(s.leitetAufSsoWeiter, isTrue);
    expect(anfragen, ['GET /login/index.php']);
    final text = p.eintraege.map((e) => e.text).join('\n');
    expect(text, isNot(contains('idp.schule')));
    expect(text, isNot(contains('geheim')));
  });

  test('Umleitung auf /auth/saml2/ derselben Instanz: nicht gefolgt, Art erkannt', () async {
    await starten((req) async {
      req.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', '/auth/saml2/login.php?wants&idp=abc');
    });
    final s = await MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen();
    expect(s.weiterleitung!.art, SsoArt.saml2);
    expect(anfragen, hasLength(1));
  });

  test('kein SSO: Formular, keine Option', () async {
    await starten((req) async {
      req.response
        ..headers.contentType = ContentType.html
        ..write(seiteFuer(seiteOhneSso()));
    });
    final s = await MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen();
    expect(s.bietetSso, isFalse);
    expect(s.hatFormular, isTrue);
  });

  test('eine Fehlerseite der Instanz ist ein Fehler, keine Erkennung', () async {
    await starten((req) async {
      req.response
        ..statusCode = HttpStatus.internalServerError
        ..write('kaputt');
    });
    await expectLater(
      MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen(),
      throwsA(isA<MoodleFehler>()),
    );
  });

  test('ein Schutzdienst vor der Instanz ist „nicht erreichbar“', () async {
    await starten((req) async {
      req.response
        ..statusCode = 403
        ..headers.set('cf-mitigated', 'challenge')
        ..write('Just a moment...');
    });
    await expectLater(
      MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen(),
      throwsA(isA<MoodleNichtErreichbar>()),
    );
  });

  group('die Art des Fehlers sagt, was an der Adresse ist (Hinweis unter dem Adressfeld)', () {
    Future<void> erwarte(AnmeldeseiteProblem art) => expectLater(
          MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen(),
          throwsA(isA<AnmeldeseiteFehler>().having((e) => e.problem, 'problem', art)),
        );

    test('404: nichtGefunden', () async {
      await starten((req) async => req.response.statusCode = HttpStatus.notFound);
      await erwarte(AnmeldeseiteProblem.nichtGefunden);
    });

    for (final status in [429, 500, 503]) {
      test('$status: andere (sagt nichts über die Adresse)', () async {
        await starten((req) async => req.response.statusCode = status);
        await erwarte(AnmeldeseiteProblem.andere);
      });
    }

    test('Umleitung innerhalb von Moodle: weiterleitung', () async {
      await starten((req) async {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.set('location', '/my/');
      });
      await erwarte(AnmeldeseiteProblem.weiterleitung);
    });

    test('200 mit einer fremden Seite (kein Formular, kein Anbieter, kein M.cfg): nichtGefunden', () async {
      await starten((req) async {
        req.response
          ..headers.contentType = ContentType.html
          ..write('<html><body><h1>Willkommen</h1></body></html>');
      });
      await erwarte(AnmeldeseiteProblem.nichtGefunden);
    });

    test('200 mit einer Moodle-Seite, die nichts Erkanntes anbietet: keine Behauptung', () async {
      await starten((req) async {
        req.response
          ..headers.contentType = ContentType.html
          ..write('<html><head><script>M.cfg = {"wwwroot":"$wurzel"};</script></head><body>Anmelden</body></html>');
      });
      final s = await MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen();
      expect(s.hatFormular, isFalse);
      expect(s.bietetSso, isFalse);
    });
  });

  passwortAnmeldung();

  test('anmeldeseitePruefen verlangt eine https-Adresse', () async {
    await expectLater(
      MoodleZugang.anmeldeseitePruefen(Protokoll(), 'http://moodle.schule.example'),
      throwsA(isA<MoodleFehler>()),
    );
  });

  test('Umleitung auf dieselbe Anmeldeseite unter anderem Rechnernamen: keine SSO-Behauptung', () async {
    await starten((req) async {
      req.response
        ..statusCode = HttpStatus.movedPermanently
        ..headers.set('location', 'https://www.moodle.schule.example/login/index.php');
    });
    // Erkennung: kein Anbieter, aber auch kein Erfolg -- ein Fehler, keine Behauptung.
    await expectLater(
      MoodleZugang.fuerTestOhneAnmeldung(Protokoll(), basis).anmeldeseiteLesen(),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', isNot(contains('Anbieter')))),
    );
    // Anmeldung mit Passwort: nie die SSO-Meldung.
    await expectLater(
      MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim'),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', isNot(contains('Browser-Knopf')))),
    );
  });

}

/// Die Passwort-Anmeldung an einer Instanz, die SSO anbietet, weist darauf hin.
void passwortAnmeldung() {
  group('Passwort-Anmeldung an einer Instanz mit SSO', () {
    late HttpServer server;
    late Uri basis;
    late String Function(Uri) seite;
    late HttpResponse Function(HttpResponse, Uri)? sonderfall;
    var posts = 0;

    setUp(() async {
      posts = 0;
      sonderfall = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      basis = Uri.parse('http://127.0.0.1:${server.port}');
      seite = (b) => seite45([oauth2Anbieter]).replaceAll(wurzel, b.toString());
      server.listen((req) async {
        await req.drain<void>();
        if (req.method == 'POST') posts++;
        final sf = sonderfall;
        if (sf != null) {
          sf(req.response, basis);
        } else {
          req.response
            ..headers.contentType = ContentType.html
            ..write(seite(basis));
        }
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('abgelehntes Passwort: die Meldung nennt die SSO-Anmeldung und den Knopf', () async {
      await expectLater(
        MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'falsch'),
        throwsA(isA<MoodleAnmeldungAbgelehnt>()
            .having((e) => e.meldung, 'meldung', allOf(contains('Browser-Knopf'), contains('Muster-Bildungscloud')))),
      );
    });

    test('ohne SSO bleibt die Meldung wie sie war', () async {
      seite = (b) => seiteOhneSso().replaceAll(wurzel, b.toString());
      await expectLater(
        MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'falsch'),
        throwsA(isA<MoodleAnmeldungAbgelehnt>().having((e) => e.meldung, 'meldung', isNot(contains('Browser-Knopf')))),
      );
    });

    test('sofortige Weiterleitung auf den Anbieter: klare Meldung, kein Passwort gesendet', () async {
      sonderfall = (r, b) => r
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'https://idp.schule.example/authorize?state=x');
      await expectLater(
        MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung',
            allOf(contains('leitet'), contains('meist ein Anbieter'), contains('Browser-Knopf'), isNot(contains('idp.schule'))))),
      );
      expect(posts, 0);
    });

    test('mit Formular und Anbietern geht die Anmeldung mit Passwort weiter, der Hinweis steht im Protokoll', () async {
      final p = Protokoll();
      await expectLater(
        MoodleZugang.fuerTest(p, basis, benutzer: 'e.mustermann', passwort: 'falsch'),
        throwsA(isA<MoodleAnmeldungAbgelehnt>()),
      );
      expect(posts, 1);
      expect(p.eintraege.map((e) => e.text).join('\n'), contains('bietet auch Anbieter an'));
    });

    test('nur SSO, kein Formular: die Meldung sagt es', () async {
      seite = (b) => seite45([oauth2Anbieter], formular: false).replaceAll(wurzel, b.toString());
      await expectLater(
        MoodleZugang.fuerTest(Protokoll(), basis, benutzer: 'e.mustermann', passwort: 'geheim'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Browser-Knopf'))),
      );
      expect(posts, 0);
    });
  });
}
