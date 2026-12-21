// SSO-Anmeldung unter einem Basispfad (#411, E40, E41): Die Instanzadresse ist
// die eingegebene, bereinigte Adresse ([Instanzadresse.ausAnmeldung]), wie bei
// der Passwort-Anmeldung. Vor dem Browser fragt moocp nichts an; Moodles
// M.cfg.wwwroot liest die Anmeldung nirgends. Gegen ein Moodle-Doppel auf
// 127.0.0.1 und einen nachgebauten Anmelde-Browser.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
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

  /// Was es in M.cfg.wwwroot nennt; null: seine eigene Adresse. Die App liest
  /// den Wert nicht.
  String? gemeldet;

  /// Leitet die Anmeldeseite sofort zu einem Anbieter weiter.
  var weiterleitung = false;

  /// Wohin die Weiterleitung zeigt; null: zum SAML2-Plugin unter dem Ordner.
  String? weiterleitungsziel;

  setUp(() async {
    anfragen.clear();
    ordner = '/schule';
    gemeldet = null;
    weiterleitung = false;
    weiterleitungsziel = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      try {
        await req.drain<void>();
        if (!req.uri.path.endsWith('/lib/ajax/service.php')) anfragen.add('${req.method} ${req.uri}');
        final r = req.response;
        final drin = (req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '').contains('MoodleSessionx=gut');
        final wwwroot = gemeldet ?? '$basis$ordner';
        if (req.uri.path == '$ordner/login/index.php') {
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

  group('SSO unter einem Basispfad (#411)', () {
    test('/schule/login eingegeben: Instanz /schule, der Browser öffnet /schule/login/index.php, vorher keine Anfrage',
        () async {
      final b = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule/login');
      expect(zugang.angemeldet, isTrue);
      expect(zugang.instanz!.basispfad, '/schule');
      expect(b.starter.geoeffnet.single.adresse, Uri.parse('$basis/schule/login/index.php'));
      expect(b.vorStart.single, 0, reason: 'die Instanz ist die eingegebene Adresse, Moodle bestätigt nichts vorher');
      expect(anfragen.where((a) => a.startsWith('POST')), isEmpty);
    });

    test('/schule2 eingegeben, Moodle liegt unter /schule: nie eine Anfrage an /schule oder die Wurzel, nicht angemeldet',
        () async {
      final b = browser('$basis/schule2/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule2'),
        throwsA(isA<MoodleFehler>()),
      );
      expect(anfragen, isNotEmpty);
      expect(anfragen.every((a) => a.contains('/schule2/')), isTrue, reason: '$anfragen');
      expect(zugang.angemeldet, isFalse);
    });

    test('M.cfg.wwwroot der Anmeldeseite wird nicht gelesen: ein abweichender Wert ändert nichts', () async {
      gemeldet = '$basis/schule2';
      final b = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule');
      expect(zugang.angemeldet, isTrue);
      expect(zugang.instanz!.basispfad, '/schule');
    });

    test('die Anmeldeseite leitet sofort zum Anbieter weiter: der Normalfall beim SSO, der Browser startet', () async {
      weiterleitung = true;
      final b = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule');
      expect(b.starter.geoeffnet, hasLength(1));
      expect(b.vorStart.single, 0);
      expect(zugang.angemeldet, isTrue);
    });

    test('auch eine Weiterleitung auf denselben Rechner außerhalb von Moodle (CAS unter /cas/) lässt den Browser starten',
        () async {
      weiterleitung = true;
      weiterleitungsziel = '/cas/login?service=x';
      final b = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/schule');
      expect(b.starter.geoeffnet, hasLength(1));
      expect(zugang.angemeldet, isTrue);
    });

    test('erneute Anmeldung mit derselben Adresse geht wieder an dieselbe Instanz', () async {
      final erste = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: erste.starter, adresse: '$basis/schule');
      zugang.abmelden(stillschweigend: true);
      final zweite = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: zweite.starter, adresse: '$basis/schule');
      expect(zweite.starter.geoeffnet.single.adresse, Uri.parse('$basis/schule/login/index.php'));
      expect(zugang.angemeldet, isTrue);
    });

    test('Erkennen der Anbieter-Knöpfe unter /schule fragt genau /schule/login/index.php', () async {
      final seite = await MoodleZugang.anmeldeseitePruefenFuerTest(Protokoll(), '$basis/schule');
      expect(seite.hatFormular, isTrue);
      expect(anfragen, ['GET /schule/login/index.php']);
    });

    test('Erkennen der Anbieter-Knöpfe: sofortige Weiterleitung unter /schule ist ein Ergebnis, kein Fehler', () async {
      weiterleitung = true;
      final seite = await MoodleZugang.anmeldeseitePruefenFuerTest(Protokoll(), '$basis/schule');
      expect(seite.leitetAufSsoWeiter, isTrue);
    });

    test('Moodle an der Wurzel, /my eingegeben: /my ist der Basispfad, die App rät nie einen Ordner darüber', () async {
      ordner = '';
      final b = browser('$basis/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis/my'),
        throwsA(isA<MoodleFehler>()),
      );
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(zugang.angemeldet, isFalse);
    });

    test('erneute Anmeldung: liefert /schule vorübergehend 404, wird kein anderes Moodle an der Wurzel gewählt', () async {
      final erste = browser('$basis/schule/my/');
      await zugang.ssoAnmeldenFuerTest(starter: erste.starter, adresse: '$basis/schule');
      zugang.abmelden(stillschweigend: true);
      ordner = ''; // /schule antwortet jetzt mit 404, an der Wurzel antwortet ein anderes Moodle
      final zweite = browser('$basis/schule/my/');
      await expectLater(
        zugang.ssoAnmeldenFuerTest(starter: zweite.starter, adresse: '$basis/schule'),
        throwsA(isA<MoodleFehler>()),
      );
      expect(anfragen, isNot(contains('GET /login/index.php')));
      expect(zugang.angemeldet, isFalse);
    });

    test('an der Wurzel: keine Anfrage vor dem Browser, angemeldet', () async {
      ordner = '';
      final b = browser('$basis/my/');
      await zugang.ssoAnmeldenFuerTest(starter: b.starter, adresse: '$basis');
      expect(b.vorStart.single, 0);
      expect(b.starter.geoeffnet.single.adresse, Uri.parse('$basis/login/index.php'));
      expect(zugang.angemeldet, isTrue);
      expect(zugang.instanz!.basispfad, isEmpty);
    });
  });
}
