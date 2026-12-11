// Erkennung der Anmeldeart auf der Anmeldeseite (lib/moodle/anmeldeseite.dart):
// nur aus dem Text der Seite, nie wird eine Adresse darin geöffnet.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/anmeldeseite.dart';

import 'hilfen/anmeldeseiten.dart';

Anmeldeseite lesen(String html) => Anmeldeseite.ausText(Uri.parse('$wurzel/login/index.php'), html);

void main() {
  group('Kern-Templates (core/loginform)', () {
    final faelle = <String, String Function(List<Anbieter>)>{
      'Moodle 3.9': seite39,
      'Moodle 4.1': seite41,
      'Moodle 4.5': seite45,
      'Moodle 5.0': seite50,
      'Moodle 5.1': seite51,
    };
    for (final f in faelle.entries) {
      test('${f.key}: nennt Name und Art der Anbieter, Formular da', () {
        final s = lesen(f.value([oauth2Anbieter, oidcAnbieter]));
        expect(s.optionen.map((o) => o.name), ['Muster-Bildungscloud', 'IServ (Muster)']);
        expect(s.optionen.map((o) => o.art), [SsoArt.oauth2, SsoArt.oidc]);
        expect(s.hatFormular, isTrue);
        expect(s.weiterleitung, isNull);
      });
      test('${f.key}: ohne Anbieter keine Option', () {
        final s = lesen(f.value(const []));
        expect(s.optionen, isEmpty);
        expect(s.hatFormular, isTrue);
        expect(s.bietetSso, isFalse);
      });
    }

    test('das Gast-Formular zählt nicht als Anmeldeformular', () {
      final s = lesen(seite45(const [], formular: false));
      expect(s.hatFormular, isFalse);
      expect(s.optionen, isEmpty);
    });

    test('Moodle 4.5 mit verborgenem Formular: nur der Anbieter bleibt', () {
      final s = lesen(seite45([oauth2Anbieter], formular: false));
      expect(s.hatFormular, isFalse);
      expect(s.optionen.single.art, SsoArt.oauth2);
      expect(s.nurSso, isTrue);
    });

    test('der Link der Option bleibt erhalten, der Text trägt keinen sesskey', () {
      final s = lesen(seite45([oauth2Anbieter]));
      expect(s.optionen.single.adresse.path, '/auth/oauth2/login.php');
      expect(s.optionen.single.name, isNot(contains('GastKey')));
      expect(s.optionen.single.toString(), isNot(contains('GastKey')));
    });
  });

  group('Themes überschreiben das Template: der Pfad entscheidet', () {
    test('boost_union-artig: Knöpfe ohne die Klasse des Kerns', () {
      final s = lesen(seiteBoostUnion([oidcAnbieter]));
      expect(s.optionen.single.name, 'IServ (Muster)');
      expect(s.optionen.single.art, SsoArt.oidc);
      expect(s.optionen.single.imKernBehaelter, isFalse);
    });

    test('nackter Link auf /auth/shibboleth/ (relativ)', () {
      final s = lesen(seiteNackterLink());
      expect(s.optionen.single.art, SsoArt.shibboleth);
      expect(s.optionen.single.name, 'Anmeldung über die Landesföderation');
      // der Link zur Registrierung ist keine Anmeldeoption
      expect(s.optionen, hasLength(1));
    });

    test('CAS verlinkt auf die Anmeldeseite mit authCAS', () {
      final s = lesen(seiteCas());
      expect(s.optionen.single.art, SsoArt.cas);
      expect(s.optionen.single.name, 'Schul-CAS');
    });

    test('ein Knopf im Kern-Behälter mit unbekanntem Pfad zählt als „andere“', () {
      final s = lesen(seite41([const Anbieter('Fremdsystem', '$wurzel/extern/weiter.php')]));
      expect(s.optionen.single.art, SsoArt.andere);
      expect(s.optionen.single.imKernBehaelter, isTrue);
    });

    test('ein unbekanntes Plugin unter /auth/ ist „andere“', () {
      final s = lesen(seite41([const Anbieter('Sonstiges', '$wurzel/auth/mynewauth/login.php')]));
      expect(s.optionen.single.art, SsoArt.andere);
    });

    test('Links auf einen fremden Rechner mit /auth/ im Pfad sind keine Option', () {
      final s = lesen(seiteBoostUnion([const Anbieter('Fremd', 'https://anderer.schule.example/auth/oidc/')]));
      expect(s.optionen, isEmpty);
    });

    test('ein Knopf im Kern-Behälter, der auf einen anderen Rechner führt, ist „andere“', () {
      final s = lesen(seite41([const Anbieter('Externer Anbieter', 'https://idp.schule.example/auth/oidc/')]));
      expect(s.optionen.single.art, SsoArt.andere);
      expect(s.optionen.single.name, 'Externer Anbieter');
    });

    test('derselbe Link zweimal wird einmal genannt', () {
      final s = lesen(seite41([oidcAnbieter, oidcAnbieter]));
      expect(s.optionen, hasLength(1));
    });

    test('ohne Text nennt die Option die Art', () {
      final s = lesen(seite41([const Anbieter('', '$wurzel/auth/oidc/')]));
      expect(s.optionen.single.name, 'OpenID Connect');
    });
  });

  group('Weiterleitung statt Anmeldeseite', () {
    final seite = Uri.parse('$wurzel/login/index.php');

    test('sofort auf einen fremden Rechner: Instanz leitet auf SSO weiter', () {
      final s = Anmeldeseite.ausUmleitung(seite, Uri.parse('https://idp.schule.example/authorize?client_id=x&state=y'));
      expect(s.leitetAufSsoWeiter, isTrue);
      expect(s.optionen, isEmpty);
      expect(s.hatFormular, isFalse);
      expect(s.bietetSso, isTrue);
    });

    test('auf /auth/saml2/ derselben Instanz: erkannt mit Art', () {
      final s = Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel/auth/saml2/login.php?wants&idp=abc&passive=off'));
      expect(s.leitetAufSsoWeiter, isTrue);
      expect(s.weiterleitung!.art, SsoArt.saml2);
    });

    test('dieselbe Anmeldeseite unter www. oder per https ist keine Weiterleitung zu einem Anbieter', () {
      expect(Anmeldeseite.ausUmleitung(seite, Uri.parse('https://www.moodle.schule.example/login/index.php')).leitetAufSsoWeiter, isFalse);
      expect(
        Anmeldeseite.ausUmleitung(Uri.parse('http://moodle.schule.example/login/index.php'), Uri.parse('https://moodle.schule.example/login/index.php'))
            .leitetAufSsoWeiter,
        isFalse,
      );
      expect(Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel:8443/login/index.php')).leitetAufSsoWeiter, isFalse);
    });

    test('Weiterleitung innerhalb von Moodle (testsession, Startseite) ist keine', () {
      expect(Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel/login/index.php?testsession=5')).leitetAufSsoWeiter, isFalse);
      expect(Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel/my/')).leitetAufSsoWeiter, isFalse);
    });

    test('die Meldung nennt weder Adresse noch Parameter des Anbieters', () {
      final s = Anmeldeseite.ausUmleitung(seite, Uri.parse('https://idp.schule.example/authorize?code=geheim&state=s'));
      expect(s.weiterleitung.toString(), isNot(contains('idp.schule')));
      expect(s.weiterleitung.toString(), isNot(contains('geheim')));
    });
  });

  group('unter einem Basispfad (/schule, #197)', () {
    final seite = Uri.parse('$wurzel/schule/login/index.php');
    Anmeldeseite lesenUnter(String html) => Anmeldeseite.ausText(seite, '<html><body>$html</body></html>');

    test('nackter Link auf /schule/auth/shibboleth/ ist eine Option mit Art', () {
      final s = lesenUnter('<p><a href="/schule/auth/shibboleth/index.php">Landesföderation</a></p>');
      expect(s.optionen.single.art, SsoArt.shibboleth);
    });

    test('CAS unter /schule wird erkannt', () {
      final s = lesenUnter('<p><a href="/schule/login/index.php?authCAS=CAS">Schul-CAS</a></p>');
      expect(s.optionen.single.art, SsoArt.cas);
    });

    test('/auth/… an der Wurzel des Rechners gehört nicht zur Instanz', () {
      expect(lesenUnter('<p><a href="/auth/shibboleth/index.php">Andere Instanz</a></p>').optionen, isEmpty);
    });

    test('Weiterleitung auf /schule/auth/saml2/ wird mit Art erkannt', () {
      final s = Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel/schule/auth/saml2/login.php?wants'));
      expect(s.leitetAufSsoWeiter, isTrue);
      expect(s.weiterleitung!.art, SsoArt.saml2);
    });

    test('Weiterleitung innerhalb der Instanz (/schule/my/) ist keine', () {
      expect(Anmeldeseite.ausUmleitung(seite, Uri.parse('$wurzel/schule/my/')).leitetAufSsoWeiter, isFalse);
    });
  });

  test('kein Anbieter und kein Formular: nichts erkannt', () {
    final s = lesen('<html><body>Wartungsarbeiten</body></html>');
    expect(s.optionen, isEmpty);
    expect(s.hatFormular, isFalse);
    expect(s.bietetSso, isFalse);
  });
}
