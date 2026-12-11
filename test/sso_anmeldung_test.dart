// Der Ablauf der SSO-Anmeldung (E41) mit nachgebautem Browser: wann sie als
// fertig gilt, was der Browser lesen darf, und dass er immer schließt.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart' show MoodleFehler;
import 'package:moocp/moodle/sso_anmeldung.dart';

import 'hilfen/fake_anmelde_browser.dart';

void main() {
  final basis = Uri.parse('https://moodle.schule.example');

  group('ssoAbgeschlossen: erste Navigation zu einem Pfad der Instanz außerhalb der Anmeldung', () {
    bool fertig(String adresse) => ssoAbgeschlossen(Uri.parse(adresse), basis);

    test('Moodle-Seiten nach der Anmeldung zählen', () {
      expect(fertig('https://moodle.schule.example/my/'), isTrue);
      expect(fertig('https://moodle.schule.example/'), isTrue);
      expect(
        fertig('https://moodle.schule.example/course/view.php?id=12'),
        isTrue,
      );
    });

    test('die Anmeldeseite, /auth/ und der OAuth2-Rücksprung zählen nicht', () {
      expect(fertig('https://moodle.schule.example/login/index.php'), isFalse);
      expect(
        fertig('https://moodle.schule.example/login/index.php?errorcode=3'),
        isFalse,
      );
      expect(fertig('https://moodle.schule.example/auth/oidc/'), isFalse);
      expect(
        fertig('https://moodle.schule.example/auth/oauth2/login.php?id=1'),
        isFalse,
      );
      expect(
        fertig(
          'https://moodle.schule.example/admin/oauth2callback.php?state=x',
        ),
        isFalse,
      );
    });

    test('Randfälle der Pfade', () {
      // Nur Pfade unter /login/ und /auth/ gehören zur Anmeldung selbst.
      expect(
        fertig('https://moodle.schule.example/login'),
        isTrue,
        reason: '/login ohne Schrägstrich liegt nicht unter /login/',
      );
      expect(
        fertig('https://moodle.schule.example/login/index.php?testsession=5'),
        isFalse,
      );
      expect(
        fertig('https://moodle.schule.example/login/logout.php?sesskey=x'),
        isFalse,
      );
      expect(fertig('https://moodle.schule.example/auth'), isTrue);
      expect(fertig('https://moodle.schule.example/auth/'), isFalse);
      expect(
        fertig('https://moodle.schule.example//auth/oidc/'),
        isTrue,
        reason: 'ein leeres Segment ist kein /auth/; die Prüfung mit Moodle entscheidet danach',
      );
      expect(
        fertig('https://moodle.schule.example/admin/oauth2callback.php'),
        isFalse,
      );
      expect(
        fertig('https://moodle.schule.example/ADMIN/oauth2callback.php'),
        isTrue,
      );
      expect(
        fertig('https://MOODLE.schule.example/my/'),
        isTrue,
        reason: 'Rechnernamen sind nicht groß-/kleinschreibungsabhängig',
      );
      expect(
        fertig(
          'https://moodle.schule.example/course/view.php?id=12&login=/login/',
        ),
        isTrue,
      );
    });

    test('andere Rechner, Ports und Schemata zählen nie', () {
      expect(fertig('https://idp.schule.example/my/'), isFalse);
      expect(fertig('https://moodle.schule.example:8443/my/'), isFalse);
      expect(fertig('http://moodle.schule.example/my/'), isFalse);
      expect(fertig('about:blank'), isFalse);
      expect(fertig('chrome-error://chromewebdata/'), isFalse);
      expect(
        fertig('https://moodle.schule.example@idp.schule.example/my/'),
        isFalse,
      );
    });
  });

  group('ssoAbgeschlossen unter einem Basispfad (/schule, #197)', () {
    final schule = Uri.parse('https://moodle.schule.example/schule');
    bool fertig(String adresse) => ssoAbgeschlossen(Uri.parse(adresse), schule);

    test('Moodle-Seiten unter dem Basispfad zählen', () {
      expect(fertig('https://moodle.schule.example/schule/my/'), isTrue);
      expect(fertig('https://moodle.schule.example/schule/'), isTrue);
      expect(fertig('https://moodle.schule.example/schule'), isTrue);
      expect(fertig('https://moodle.schule.example/schule/course/view.php?id=12'), isTrue);
    });

    test('Anmeldeseite, /auth/ und Rücksprung unter dem Basispfad zählen nicht', () {
      expect(fertig('https://moodle.schule.example/schule/login/index.php'), isFalse);
      expect(fertig('https://moodle.schule.example/schule/login/index.php?testsession=5'), isFalse);
      expect(fertig('https://moodle.schule.example/schule/auth/oidc/'), isFalse);
      expect(fertig('https://moodle.schule.example/schule/admin/oauth2callback.php?state=x'), isFalse);
    });

    test('Wurzel des Rechners und Nachbarordner gehören nicht zur Instanz', () {
      expect(fertig('https://moodle.schule.example/my/'), isFalse);
      expect(fertig('https://moodle.schule.example/'), isFalse);
      expect(fertig('https://moodle.schule.example/schule2/my/'), isFalse);
      expect(fertig('https://moodle.schule.example/schulen/my/'), isFalse);
    });
  });

  group('ssoBrowserAnmelden', () {
    test('öffnet die Anmeldeseite, nimmt die Cookies nach der Rückkehr, schließt den Browser', () async {
      final starter = FakeAnmeldeStarter(
        cookies: {'MoodleSessionx': 'abc'},
        skript: (b) {
          b.navigiere('https://moodle.schule.example/login/index.php');
          b.navigiere('https://idp.schule.example/authorize');
          b.navigiere('https://moodle.schule.example/auth/oidc/');
          b.navigiere('https://moodle.schule.example/my/');
        },
      );
      final cookies = await ssoBrowserAnmelden(basis: basis, starter: starter);
      expect(cookies, {'MoodleSessionx': 'abc'});
      final b = starter.geoeffnet.single;
      expect(
        b.adresse,
        Uri.parse('https://moodle.schule.example/login/index.php'),
      );
      expect(b.cookieAbfragen, [
        basis,
      ], reason: 'Cookies nur für den Rechner der Instanz');
      expect(b.geschlossen, isTrue);
    });

    test('unter /schule: öffnet die Anmeldeseite unter dem Basispfad und endet erst auf einer Seite der Instanz', () async {
      final schule = Uri.parse('https://moodle.schule.example/schule');
      final starter = FakeAnmeldeStarter(
        cookies: {'MoodleSession': 'abc'},
        skript: (b) {
          b.navigiere('https://moodle.schule.example/schule/login/index.php');
          b.navigiere('https://idp.schule.example/authorize');
          b.navigiere('https://moodle.schule.example/schule/auth/oidc/');
          b.navigiere('https://moodle.schule.example/schule/my/');
        },
      );
      final cookies = await ssoBrowserAnmelden(basis: schule, starter: starter);
      expect(cookies, {'MoodleSession': 'abc'});
      expect(starter.geoeffnet.single.adresse, Uri.parse('https://moodle.schule.example/schule/login/index.php'));
      expect(starter.geoeffnet.single.cookieAbfragen, [schule]);
      expect(starter.geoeffnet.single.geschlossen, isTrue);
    });

    test(
      'schließt die Lehrkraft den Browser, ist die Anmeldung abgebrochen',
      () async {
        final starter = FakeAnmeldeStarter(
          skript: (b) => b.lehrkraftSchliesst(),
        );
        await expectLater(
          ssoBrowserAnmelden(basis: basis, starter: starter),
          throwsA(
            isA<SsoAbgebrochen>().having(
              (e) => e.grund,
              'grund',
              SsoAbbruchGrund.browserGeschlossen,
            ),
          ),
        );
        expect(starter.geoeffnet.single.geschlossen, isTrue);
        expect(starter.geoeffnet.single.cookieAbfragen, isEmpty);
      },
    );

    test('Abbruch in der App schließt den Browser', () async {
      final abbruch = Completer<void>();
      final starter = FakeAnmeldeStarter(skript: (_) => abbruch.complete());
      await expectLater(
        ssoBrowserAnmelden(
          basis: basis,
          starter: starter,
          abbruch: abbruch.future,
        ),
        throwsA(
          isA<SsoAbgebrochen>().having(
            (e) => e.grund,
            'grund',
            SsoAbbruchGrund.inDerApp,
          ),
        ),
      );
      expect(starter.geoeffnet.single.geschlossen, isTrue);
    });

    test('ohne Rückkehr nach der Frist: abgebrochen, Browser zu', () async {
      final starter = FakeAnmeldeStarter();
      await expectLater(
        ssoBrowserAnmelden(
          basis: basis,
          starter: starter,
          frist: const Duration(milliseconds: 50),
        ),
        throwsA(
          isA<SsoAbgebrochen>().having(
            (e) => e.grund,
            'grund',
            SsoAbbruchGrund.zeit,
          ),
        ),
      );
      expect(starter.geoeffnet.single.geschlossen, isTrue);
    });

    test('ohne Cookie der Instanz ist die Anmeldung gescheitert, der Browser trotzdem zu', () async {
      final starter = FakeAnmeldeStarter(
        skript: (b) => b.navigiere('https://moodle.schule.example/my/'),
      );
      await expectLater(
        ssoBrowserAnmelden(basis: basis, starter: starter),
        throwsA(isA<MoodleFehler>()),
      );
      expect(starter.geoeffnet.single.geschlossen, isTrue);
    });

    test('kein Browser: der Fehler des Starters kommt durch, es gibt nichts zu schließen', () async {
      final starter = FakeAnmeldeStarter(
        fehler: MoodleFehler('Weder Edge noch Chrome ist zu finden'),
      );
      await expectLater(
        ssoBrowserAnmelden(basis: basis, starter: starter),
        throwsA(
          isA<MoodleFehler>().having(
            (e) => e.meldung,
            'meldung',
            contains('Weder Edge'),
          ),
        ),
      );
    });
  });
}
