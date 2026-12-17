// SSO-Anmeldung unter einem Basispfad (#197, E40, E41): Jeder Weg der
// Anmeldung im Browser bestätigt die Instanz vorher wie die Passwort-Anmeldung
// (Kandidaten und M.cfg.wwwroot von <Kandidat>/login/index.php, ohne Passwort).
// Leitet die Anmeldeseite unter einem Ordner sofort zu einem Anbieter weiter,
// lehnt moocp ab, bevor ein Browser startet. An der Wurzel bleibt alles wie
// bisher. Gegen ein Moodle-Doppel auf 127.0.0.1 und einen nachgebauten
// Anmelde-Browser.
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
  final anfragen = <String>[];

  /// Wo das Doppel-Moodle liegt ('' oder '/schule').
  var ordner = '/schule';

  /// Was es in M.cfg.wwwroot nennt; null: seine eigene Adresse.
  String? gemeldet;

  /// Leitet die Anmeldeseite sofort zu einem Anbieter weiter.
  var weiterleitung = false;

  /// Wohin die Weiterleitung zeigt; null: zum SAML2-Plugin unter dem Ordner.
  String? weiterleitungsziel;

  /// Liefert `<ordner>/index.php/login/index.php` wie PHP mit PATH_INFO die
  /// Startseite samt M.cfg (statt 404).
  var pfadInfo = false;

  /// So lange antwortet die Anmeldeseite nicht.
  var verzoegerung = Duration.zero;

  setUp(() async {
    anfragen.clear();
    ordner = '/schule';
    gemeldet = null;
    weiterleitung = false;
    verzoegerung = Duration.zero;
    weiterleitungsziel = null;
    pfadInfo = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      try {
        await req.drain<void>();
        if (!req.uri.path.endsWith('/lib/ajax/service.php')) anfragen.add('${req.method} ${req.uri}');
        final r = req.response;
        final drin = (req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '').contains('MoodleSessionx=gut');
        final wwwroot = gemeldet ?? '$basis$ordner';
        if (pfadInfo && req.uri.path == '$ordner/index.php/login/index.php') {
          r
            ..headers.contentType = ContentType.html
            ..write('<html><script>M.cfg = {"wwwroot":"$wwwroot","sesskey":"gast","userId":0};</script></html>');
        } else if (req.uri.path == '$ordner/login/index.php') {
          await Future<void>.delayed(verzoegerung);
          if (weiterleitung && !drin) {
            r
              ..statusCode = 303
              ..headers.set(HttpHeaders.locationHeader, weiterleitungsziel ?? '$ordner/auth/saml2/login.php');
          } else {
            r
              ..headers.contentType = ContentType.html
              ..write(drin
                  ? '<html><body>Sie sind bereits angemeldet.<script>M.cfg = '
                      '{"wwwroot":"$wwwroot","sesskey":"abc123","userId":42};</script></body></html>'
                  : '<html><form><input name="logintoken" value="t"><input name="username">'
                      '<input name="password" type="password"></form><script>M.cfg = '
                      '{"wwwroot":"$wwwroot","sesskey":"gast","userId":0};</script></html>');
          }
        } else if (drin && req.uri.path.startsWith('$ordner/')) {
          r
            ..headers.contentType = ContentType.html
            ..write('<html><body>Kurs</body></html>');
        } else {
          r.statusCode = 404;
        }
        await r.close();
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

  /// Ein Anmelde-Browser, der sich merkt, wie viele Anfragen vor seinem Start
  /// schon beim Doppel-Moodle waren.
  ({FakeAnmeldeStarter starter, List<int> vorStart}) browser(String ziel) {
    final vorStart = <int>[];
    final starter = FakeAnmeldeStarter(
      cookies: {'MoodleSessionx': 'gut'},
      skript: (b) {
        vorStart.add(anfragen.length);
        b.navigiere(ziel);
      },
    );
    return (starter: starter, vorStart: vorStart);
  }

  group('SSO unter einem Basispfad (#197)', () {
    test('mit einer Seite dahinter eingegeben: Moodle bestätigt /schule, der Browser öffnet /schule/login/index.php',
        () async {
      final b = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule/my/');
      expect(zugang.angemeldet, isTrue);
      expect(b.starter.geoeffnet.single.adresse, Uri.parse('$basis/schule/login/index.php'));
      expect(anfragen.take(b.vorStart.single), contains('GET /schule/login/index.php'),
          reason: 'Moodle bestätigt die Instanz, bevor der Browser startet');
      expect(anfragen.where((a) => a.startsWith('POST')), isEmpty);
    });

    test('/schule2 eingegeben, Moodle liegt unter /schule: nicht angemeldet, der Browser startet nie', () async {
      final b = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule2'),
        throwsA(isA<MoodleFehler>()),
      );
      expect(anfragen, contains('GET /schule2/login/index.php'));
      expect(anfragen, isNot(contains('GET /schule/login/index.php')));
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(b.starter.geoeffnet, isEmpty);
      expect(zugang.angemeldet, isFalse);
    });

    test('Moodle unter /schule nennt /schule2 als wwwroot: nicht angemeldet, der Browser startet nie', () async {
      gemeldet = '$basis/schule2';
      final b = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('nennt als eigene Adresse'))),
      );
      expect(b.starter.geoeffnet, isEmpty);
    });

    test('die Anmeldeseite unter /schule leitet sofort zum Anbieter weiter: abgelehnt, der Browser startet nie',
        () async {
      weiterleitung = true;
      final b = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('leitet sofort weiter'))),
      );
      expect(b.starter.geoeffnet, isEmpty);
      expect(log(), isNot(contains('SSO-Anmeldung gestartet')));
    });

    test('Abbruch in der App, während Moodle die Instanz noch bestätigt: der Browser startet nie', () async {
      verzoegerung = const Duration(milliseconds: 500);
      final abbruch = Completer<void>();
      final b = browser('$basis/schule/my/');
      final anmeldung = zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule', abbruch: abbruch.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      abbruch.complete();
      await expectLater(anmeldung, throwsA(isA<SsoAbgebrochen>()));
      expect(b.starter.geoeffnet, isEmpty);
      expect(zugang.angemeldet, isFalse);
    });

    test('die Anmeldeseite unter /schule leitet auf denselben Rechner außerhalb von Moodle weiter (CAS unter /cas/): '
        'klar abgelehnt, der Browser startet nie', () async {
      weiterleitung = true;
      weiterleitungsziel = '/cas/login?service=x';
      final b = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('leitet sofort weiter'))),
      );
      expect(b.starter.geoeffnet, isEmpty);
    });

    test('erneute Anmeldung (etwa nach Ablauf der Sitzung) geht wieder durch die Bestätigung', () async {
      final erste = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: erste.starter, adresse: '$basis/schule');
      zugang.abmelden(stillschweigend: true);
      final bisher = anfragen.length;
      final zweite = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: zweite.starter, adresse: '$basis/schule');
      expect(anfragen.sublist(bisher, zweite.vorStart.single), contains('GET /schule/login/index.php'));
      expect(zugang.angemeldet, isTrue);
    });

    test('Erkennen der Anbieter-Knöpfe unter /schule geht durch dieselbe Bestätigung', () async {
      final seite = await MoodleZugang.anmeldeseitePruefenFuerTest(Protokoll(), '$basis/schule');
      expect(seite.hatFormular, isTrue);
      expect(anfragen.first, 'GET /schule/login/index.php');
    });

    test('Erkennen der Anbieter-Knöpfe: sofortige Weiterleitung unter /schule wird abgelehnt', () async {
      weiterleitung = true;
      await expectLater(
        MoodleZugang.anmeldeseitePruefenFuerTest(Protokoll(), '$basis/schule'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('leitet sofort weiter'))),
      );
    });

    test('unter einem Ordner fragt die Suche nie die Wurzel des Rechners: Moodle an der Wurzel, /my eingegeben, abgelehnt',
        () async {
      ordner = '';
      final b = browser('$basis/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/my'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Wurzel des Rechners'))),
      );
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(b.starter.geoeffnet, isEmpty);
    });

    test('erneute Anmeldung: liefert /schule vorübergehend 404, wird kein anderes Moodle an der Wurzel gewählt', () async {
      final erste = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: erste.starter, adresse: '$basis/schule');
      zugang.abmelden(stillschweigend: true);
      ordner = ''; // /schule antwortet jetzt mit 404, an der Wurzel antwortet ein anderes Moodle
      final zweite = browser('$basis/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: zweite.starter, adresse: '$basis/schule'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Wurzel des Rechners'))),
      );
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(zweite.starter.geoeffnet, isEmpty);
      expect(zugang.angemeldet, isFalse);
    });

    test('auch eine von Moodle gemeldete wwwroot an der Wurzel wird nicht genommen (PATH_INFO unter /index.php)', () async {
      ordner = '';
      pfadInfo = true;
      final b = browser('$basis/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/index.php'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Wurzel des Rechners'))),
      );
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(b.starter.geoeffnet, isEmpty);
    });

    test('erneute Anmeldung mit derselben Adresse: bestätigt Moodle eine andere Instanz (/schule statt /schule/test), '
        'wird abgelehnt', () async {
      ordner = '/schule/test';
      final erste = browser('$basis/schule/test/my/');
      await zugang.ssoAnmeldenFuerTest(starter: erste.starter, adresse: '$basis/schule/test');
      zugang.abmelden(stillschweigend: true);
      ordner = '/schule'; // /schule/test antwortet jetzt mit 404, unter /schule ein anderes Moodle
      final zweite = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: zweite.starter, adresse: '$basis/schule/test'),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('andere Moodle-Instanz'))),
      );
      expect(zweite.starter.geoeffnet, isEmpty);
      expect(zugang.angemeldet, isFalse);
    });

    test('an der Wurzel unverändert: keine Anfrage vor dem Browser, angemeldet', () async {
      ordner = '';
      final b = browser('$basis/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis');
      expect(b.vorStart.single, 0, reason: 'an der Wurzel bestätigt erst die Prüfung nach dem Browser');
      expect(b.starter.geoeffnet.single.adresse, Uri.parse('$basis/login/index.php'));
      expect(zugang.angemeldet, isTrue);
    });
  });
}
