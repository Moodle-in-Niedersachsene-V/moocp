// Erkennung der Anmeldeart auf der Anmeldeseite einer Instanz (Spec #145,
// E41): Welche SSO-Knöpfe bietet die Seite an, gibt es ein Moodle-
// Anmeldeformular, leitet die Seite sofort zu einem Anbieter weiter?
//
// Nur aus dem Text der Seite, ohne Netz: Der Aufrufer liest die Seite
// (MoodleZugang.anmeldeseiteLesen) und gibt sie hierher. Die Erkennung dient
// ausschließlich Vorschlägen und Meldungen. Die App öffnet die Adresse eines
// erkannten Knopfs nie und klickt ihn nie; die Lehrkraft klickt selbst, auf
// der echten Anmeldeseite (E41).
//
// Maßgeblich ist der Pfad des Links (`/auth/<plugin>/…`). Themes überschreiben
// das Template `core/loginform` (boost_union und andere setzen eigene Klassen
// oder gar keine); die Behälter des Kerns (`.login-identityproviders` seit
// 4.1, `.potentialidplist` davor) sind nur ein Hinweis, der einen Link mit
// unbekanntem Pfad als Option gelten lässt.

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

/// Die Art der Anmeldung hinter einem Knopf, aus dem Plugin im Pfad.
enum SsoArt {
  oauth2('OAuth 2'),
  oidc('OpenID Connect'),
  saml2('SAML 2'),
  shibboleth('Shibboleth'),
  cas('CAS'),
  andere('SSO');

  const SsoArt(this.anzeige);

  /// Der Name in Meldungen und, wenn der Knopf keinen Text trägt, als Name.
  final String anzeige;

  static SsoArt ausPlugin(String plugin) => switch (plugin) {
        'oauth2' => oauth2,
        'oidc' => oidc,
        'saml2' => saml2,
        'shibboleth' => shibboleth,
        'cas' => cas,
        _ => andere,
      };
}

/// Ein Knopf der Anmeldeseite, der zu einem anderen Anbieter führt.
class SsoOption {
  SsoOption({required this.name, required this.art, required this.adresse, required this.imKernBehaelter});

  /// Der sichtbare Text des Knopfs; fehlt er, der Name der [art].
  final String name;
  final SsoArt art;

  /// Das Ziel des Knopfs, nur zum Wiedererkennen. Es kann den `sesskey` der
  /// Gastsitzung tragen (auth_oauth2); es wird weder geöffnet noch
  /// angezeigt noch protokolliert.
  final Uri adresse;

  /// Ob der Knopf im Behälter des Kerns steht (nur ein Hinweis).
  final bool imKernBehaelter;

  @override
  String toString() => 'SsoOption($name, ${art.name})';
}

/// Die Anmeldeseite leitet sofort weiter, statt sich zu zeigen
/// (auth_oidc `forceredirect`, auth_saml2 ohne `duallogin`, CAS).
class SsoWeiterleitung {
  SsoWeiterleitung({required this.art, required this.fremderRechner});

  /// Die Art, wenn das Ziel unter `/auth/<plugin>/` derselben Instanz liegt;
  /// sonst [SsoArt.andere].
  final SsoArt art;

  /// Das Ziel liegt auf einem anderen Rechner. Dessen Adresse hält die App
  /// nicht fest: Sie gehört weder ins Protokoll noch in eine Meldung.
  final bool fremderRechner;

  @override
  String toString() => 'SsoWeiterleitung(${art.name})';
}

class Anmeldeseite {
  Anmeldeseite._({required this.optionen, required this.hatFormular, this.weiterleitung});

  /// Die Knöpfe zu anderen Anbietern, in der Reihenfolge der Seite.
  final List<SsoOption> optionen;

  /// Ob die Seite das Moodle-Anmeldeformular mit Benutzername und Passwort
  /// hat (nicht das Gast-Formular; ab Moodle 4.5 kann es fehlen).
  final bool hatFormular;

  /// Nicht null, wenn die Anmeldeseite sofort zu einem Anbieter weiterleitet.
  final SsoWeiterleitung? weiterleitung;

  bool get leitetAufSsoWeiter => weiterleitung != null;

  /// Ob die Instanz überhaupt eine Anmeldung über einen Anbieter anbietet.
  bool get bietetSso => optionen.isNotEmpty || leitetAufSsoWeiter;

  /// Ob die Anmeldung nur über Anbieter geht (kein Formular da).
  bool get nurSso => !hatFormular && bietetSso;

  /// Die Seite antwortet mit einer Umleitung auf [ziel]. Als Weiterleitung zu
  /// einem Anbieter gilt sie in zwei Fällen: Das Ziel liegt unter
  /// `/auth/<plugin>/` derselben Instanz, oder es liegt auf einem anderen
  /// Rechner und hat einen anderen Pfad als die Anmeldeseite selbst. Dieselbe
  /// Anmeldeseite unter einem anderen Rechnernamen, Schema oder Port
  /// (`www.`, http zu https) ist nur eine Umleitung auf die kanonische Adresse
  /// der Instanz und sperrt die Anmeldung mit Passwort nicht. Eine Umleitung
  /// innerhalb von Moodle (`testsession`, Startseite) ist ebenfalls keine.
  /// Der Pfad entscheidet, nicht die Form der Anfrage: Anbieter und ihre
  /// Parameter (`client_id`, `SAMLRequest`) sind zu verschieden, um sie zu
  /// erraten.
  static Anmeldeseite ausUmleitung(Uri seite, Uri ziel) {
    final anderesRechner = ziel.host != seite.host;
    final gleicheInstanz = !anderesRechner && ziel.port == seite.port && ziel.scheme == seite.scheme;
    final plugin = gleicheInstanz ? _pluginImPfad(_moodlePfad(seite, ziel)) : null;
    final fremd = anderesRechner && ziel.path != seite.path;
    final sso = fremd || plugin != null;
    return Anmeldeseite._(
      optionen: const [],
      hatFormular: false,
      weiterleitung: sso
          ? SsoWeiterleitung(art: plugin == null ? SsoArt.andere : SsoArt.ausPlugin(plugin), fremderRechner: anderesRechner)
          : null,
    );
  }

  /// Liest den Text der Anmeldeseite [seite].
  static Anmeldeseite ausText(Uri seite, String html) {
    final doc = html_parser.parse(html);
    final optionen = <SsoOption>[];
    final gesehen = <String>{};
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href']!.trim();
      final Uri ziel;
      try {
        ziel = seite.resolve(href);
      } on FormatException {
        continue;
      }
      if (ziel.scheme != 'https' && ziel.scheme != 'http') continue;
      final imBehaelter = _imKernBehaelter(a);
      final gleicheInstanz = ziel.host == seite.host && ziel.port == seite.port && ziel.scheme == seite.scheme;
      // Das Plugin sagt nur der Pfad auf der Instanz selbst. Ein Knopf im
      // Behälter des Kerns, der auf einen anderen Rechner führt, ist eine
      // Option der Art „andere“; außerhalb des Behälters ist ein fremder Link
      // keine Anmeldeoption.
      final moodlePfad = gleicheInstanz ? _moodlePfad(seite, ziel) : null;
      final plugin = _pluginImPfad(moodlePfad) ?? _casImPfad(moodlePfad, ziel);
      if (plugin == null && !imBehaelter) continue;
      if (!gesehen.add(ziel.toString())) continue;
      final art = SsoArt.ausPlugin(plugin ?? '');
      final text = _sichtbarerText(a);
      optionen.add(SsoOption(
        name: text.isEmpty ? art.anzeige : text,
        art: art,
        adresse: ziel,
        imKernBehaelter: imBehaelter,
      ));
    }
    return Anmeldeseite._(optionen: optionen, hatFormular: _hatFormular(doc));
  }

  static final _pluginPfad = RegExp(r'^/auth/([a-z0-9_]+)/');

  static const _anmeldung = '/login/index.php';

  /// Der Pfad von [ziel] unter dem Basispfad der Instanz, abgelesen an der
  /// Anmeldeseite [seite] (`/schule/login/index.php` hat den Basispfad
  /// `/schule`); null, wenn [ziel] nicht darunter liegt (#197).
  static String? _moodlePfad(Uri seite, Uri ziel) {
    final basispfad =
        seite.path.endsWith(_anmeldung) ? seite.path.substring(0, seite.path.length - _anmeldung.length) : '';
    if (basispfad.isEmpty) return ziel.path;
    return ziel.path.startsWith('$basispfad/') ? ziel.path.substring(basispfad.length) : null;
  }

  static String? _pluginImPfad(String? pfad) => pfad == null ? null : _pluginPfad.firstMatch(pfad)?.group(1);

  /// Core-CAS verlinkt nicht unter `/auth/cas/`, sondern auf die Anmeldeseite
  /// mit dem Parameter `authCAS=CAS` (auth/cas/auth.php).
  static String? _casImPfad(String? pfad, Uri ziel) {
    return pfad == _anmeldung && ziel.queryParameters['authCAS'] == 'CAS' ? 'cas' : null;
  }

  static bool _imKernBehaelter(Element a) {
    for (Element? e = a.parent; e != null; e = e.parent) {
      final k = e.classes;
      if (k.contains('login-identityproviders') || k.contains('potentialidplist')) return true;
    }
    return false;
  }

  static String _sichtbarerText(Element a) {
    final t = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isNotEmpty) return t;
    return (a.attributes['title'] ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// `logintoken` allein sagt nichts: Auch das Gast-Formular trägt ihn.
  static bool _hatFormular(Document doc) {
    for (final f in doc.querySelectorAll('form')) {
      if (f.id == 'guestlogin') continue;
      final hatName = f.querySelector('input[name="username"]:not([type="hidden"])') != null;
      final hatPasswort = f.querySelector('input[name="password"][type="password"]') != null;
      if (hatName && hatPasswort) return true;
    }
    return false;
  }
}
