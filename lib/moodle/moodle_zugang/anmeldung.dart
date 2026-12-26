// Passwort-Anmeldung, Anmeldeseite-Erkennung, Abmeldung, `sesskey` und
// Neuanmelde-Weiche (E7, E40, E41) für MoodleZugang.

import 'dart:async';

import 'package:html/parser.dart' as html_parser;

import '../../protokoll.dart';
import '../anmeldeseite.dart';
import '../instanzadresse.dart';
import '../moodle_antwort.dart';
import '../theme_stylesheet.dart';
import 'sitzung.dart';
import 'sso.dart';
import 'transport.dart';

/// Verwaltet Passwort-Anmeldung, Anmeldeseite, Abmeldung, `sesskey` und die
/// Neuanmelde-Weiche (E41) für [MoodleZugang].
class MoodleAnmeldung {
  MoodleAnmeldung(
    this._stand,
    this._transport,
    this._protokoll, {
    required this.sso,
  });

  final SitzungsStand _stand;
  final MoodleTransport _transport;
  final Protokoll _protokoll;
  final MoodleSso Function() sso;

  /// Die Anmeldeseite, wenn [r] statt ihrer eine Umleitung ist; sonst null. Das
  /// Ziel dient nur der Einordnung und der Meldung, gefragt wird es nie.
  static Anmeldeseite? _alsWeiterleitung(Antwort r) {
    final ort = r.ort;
    if (r.status < 300 || r.status >= 400 || ort == null) return null;
    final Uri ziel;
    try {
      ziel = r.adresse.resolve(ort);
    } on FormatException {
      return null;
    }
    return Anmeldeseite.ausUmleitung(r.adresse, ziel);
  }

  /// Liest `/login/index.php` noch einmal roh ab (ohne Umleitung zu folgen),
  /// für „Erneut prüfen“ der Druckaufbereitung (E44). Aktualisiert bei Status
  /// 200 `anmeldeseiteHtml` und `themeStylesheet`.
  Future<Antwort> anmeldeseiteAbrufen() async {
    _stand.pruefeAngemeldet();
    final r = await _transport.roh('GET', _stand.adresse('/login/index.php'));
    if (r.status == 200 && _stand.instanz != null) {
      _stand.anmeldeseiteHtml = r.text;
      _stand.themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _stand.instanz!) ?? _stand.themeStylesheet;
    }
    return r;
  }

  /// Meldet an [adresse] mit Benutzername und Passwort an (E7, E40).
  Future<void> anmelden(
    String adresse,
    String benutzer,
    String passwort, {
    String? erwarteteInstanzadresse,
  }) async {
    _stand.anmeldungen++;
    final b = Instanzadresse.ausAnmeldung(adresse);
    if (b == null) throw MoodleFehler(Instanzadresse.inputProblem(adresse)!);
    // Ohne Angaben gar nicht erst fragen: Jeder Fehlversuch zählt bei Moodle
    // gegen die Kontosperre -- und eine bestehende Sitzung ginge verloren.
    if (benutzer.trim().isEmpty || passwort.isEmpty) {
      throw MoodleFehler('Benutzername und Passwort eingeben.');
    }
    // Eine gespeicherte Instanzadresse, die sich nicht lesen lässt, gilt für
    // keine Instanz: Dann geht das gespeicherte Passwort an niemanden.
    final erwartet = erwarteteInstanzadresse == null ? null : Instanzadresse.ausEingabe(erwarteteInstanzadresse);
    if (erwarteteInstanzadresse != null && erwartet == null) throw MoodleFehler(_andereInstanzadresse);
    // Wer jetzt mit Passwort anmeldet, beendet das Warten auf eine SSO-Anmeldung.
    if (_stand.ssoErneuerung != null) abmelden(stillschweigend: true);
    _stand.instanz = b;
    _stand.anmeldeseiteGeprueft = false;
    _stand.erwarteteInstanzadresse = erwartet;
    _stand.benutzer = benutzer.trim();
    _stand.passwort = passwort;
    try {
      await passwortAnmelden();
    } catch (_) {
      abmelden(stillschweigend: true);
      rethrow;
    }
    _stand.anmeldungMelden();
  }

  /// Liest `/login/index.php` der gesetzten Instanz genau einmal, ohne eine
  /// Umleitung zu verfolgen und ohne die Adresse eines Knopfs auf der Seite zu
  /// öffnen. Die Anfrage ist die der Passwort-Anmeldung (erster Schritt), nur
  /// ohne Formular. Nur auf einem Zugang für diesen Zweck aufrufen
  /// ([anmeldeseitePruefen]): Die Antwort setzt Cookies (Gastsitzung) in
  /// dessen Sitzung. Dient nur Vorschlägen und Meldungen (E41).
  Future<Anmeldeseite> anmeldeseiteLesen() async {
    if (_stand.instanz == null) throw NichtAngemeldet();
    final Antwort r;
    try {
      r = await _transport.roh('GET', _stand.adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(schutzBeiAnmeldung);
    }
    final umgeleitet = _alsWeiterleitung(r);
    final Anmeldeseite seite;
    if (umgeleitet != null) {
      seite = umgeleitet;
      if (!seite.leitetAufSsoWeiter) {
        throw AnmeldeseiteFehler(
          AnmeldeseiteProblem.weiterleitung,
          'Die Anmeldeseite leitet innerhalb von Moodle weiter (Status ${r.status}); die Anmeldeart ist so nicht zu erkennen.',
        );
      }
    } else if (r.status == 200) {
      seite = Anmeldeseite.ausText(r.adresse, r.text);
      // Jede Moodle-Seite trägt `M.cfg`; eine Antwort ohne Formular, ohne
      // Anbieter und ohne `M.cfg` ist die Seite eines anderen Servers.
      if (!seite.hatFormular && !seite.bietetSso && !r.text.contains('M.cfg')) {
        throw AnmeldeseiteFehler(AnmeldeseiteProblem.nichtGefunden, 'Die Antwort ist keine Moodle-Anmeldeseite.');
      }
    } else {
      throw AnmeldeseiteFehler(
        r.status == 404 ? AnmeldeseiteProblem.nichtGefunden : AnmeldeseiteProblem.andere,
        'Die Anmeldeseite antwortet mit Status ${r.status}.',
      );
    }
    // Nur Arten und Zahl: Namen und Adressen der Anbieter gehören nicht ins
    // Protokoll (A4).
    _protokoll.eintrag(
      Art.info,
      seite.leitetAufSsoWeiter
          ? 'Anmeldeseite von ${_stand.instanz!.host}: leitet sofort weiter (${seite.weiterleitung!.art.name})'
          : 'Anmeldeseite von ${_stand.instanz!.host}: ${seite.optionen.length} SSO-Knöpfe'
              '${seite.optionen.isEmpty ? '' : ' (${seite.optionen.map((o) => o.art.name).join(', ')})'}'
              ', Anmeldeformular ${seite.hatFormular ? 'da' : 'fehlt'}',
    );
    return seite;
  }

  /// Meldet ab. Eine SSO-Sitzung beendet es auch in Moodle (mit dem sesskey);
  /// dem Ziel der Umleitung folgt es nie, es kann ein Anbieter sein. Kennt die
  /// App den sesskey nicht, bleibt es beim Verwerfen hier. Fehler dabei sind
  /// kein Grund, die Sitzung hier zu behalten.
  Future<void> abmeldenInMoodle() async {
    // Zuerst: Weder der Cookie aus der Abmeldeantwort noch eine gleichzeitige
    // Anfrage darf das Gespeicherte wiederbeleben.
    _stand.sitzungEndet = true;
    _stand.ssoStandGeaendert?.call(null);
    // Bei abgelaufener Sitzung gibt es in Moodle nichts mehr abzumelden.
    if (_stand.sso && _stand.istAngemeldet && _stand.ssoErneuerung == null && _stand.instanz != null) {
      final key = _stand.sesskey;
      if (key != null) {
        try {
          await _transport.roh('GET', _stand.adresse('/login/logout.php?sesskey=$key'));
          _protokoll.eintrag(Art.anmeldung, 'In Moodle abgemeldet');
        } catch (e) {
          _protokoll.eintrag(
            Art.anmeldung,
            'Abmelden in Moodle nicht möglich (${e.runtimeType})',
          );
        }
      }
    }
    abmelden();
  }

  /// Verwirft Sitzung und Zugangsdaten. Aufrufe, die auf eine neue SSO-Anmeldung
  /// warten, scheitern damit; nur [wartendeBehalten] (der Beginn einer neuen
  /// SSO-Anmeldung, `MoodleSso._ssoDurchfuehren`) lässt sie weiter warten und behält dafür
  /// auch die Anmeldeart.
  void abmelden({bool stillschweigend = false, bool wartendeBehalten = false}) {
    _stand.abmeldungen++;
    _stand.sitzungEndet = false;
    _stand.waechter?.stoppen();
    _stand.waechter = null;
    if (!wartendeBehalten) {
      final wartend = _stand.ssoErneuerung;
      _stand.ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.completeError(NichtAngemeldet());
    }
    _stand.cookies.clear();
    _stand.sesskey = null;
    _stand.eigeneId = null;
    _stand.lehrkraft.clear();
    _stand.selbstAngelegt.clear();
    _stand.kursnamen.clear();
    _stand.gezeigt.clear();
    _stand.ohneLinkVorherVerborgen.clear();
    _stand.unterkapitelVorherVerborgen.clear();
    _stand.filterKontexte.clear();
    _stand.letterContexts.clear();
    _stand.courseBlocks.clear();
    _stand.benutzer = null;
    _stand.passwort = null;
    _stand.erwarteteInstanzadresse = null;
    _stand.sso = wartendeBehalten && _stand.sso;
    _stand.istAngemeldet = false;
    _stand.anmeldeseiteHtml = null;
    _stand.themeStylesheet = null;
    if (!stillschweigend) {
      _protokoll.eintrag(Art.anmeldung, 'Abgemeldet, Zugangsdaten verworfen');
    }
    if (!wartendeBehalten) {
      for (final h in List.of(_stand.abmeldeHoerer)) {
        h();
      }
    }
  }

  /// Nur zum Testen der Neuanmeldung: vergisst die Sitzung, behält aber die
  /// Zugangsdaten.
  void sitzungVerwerfen() {
    _stand.cookies.clear();
    _stand.sesskey = null;
    _protokoll.eintrag(
      Art.anmeldung,
      'Sitzung verworfen (Test) -- nächste Anfrage meldet neu an',
    );
  }

  /// [gesendet] erfährt Benutzername und Passwort genau so, wie sie im
  /// Anmeldeformular an Moodle gehen ([neuAnmelden]).
  Future<void> passwortAnmelden({void Function(String benutzer, String passwort)? gesendet}) async {
    if (_stand.benutzer == null || _stand.passwort == null) {
      throw NichtAngemeldet();
    }
    _stand.cookies.clear();
    _stand.sesskey = null;
    _stand.istAngemeldet = false;

    // Ein gespeichertes Passwort nur an die Instanzadresse, zu der es gehört
    // (E40): Ist die des Profils eine andere, geht es nicht hinaus. Kein
    // Fehlversuch, und es fragt auch nichts an.
    final erwartet = _stand.erwarteteInstanzadresse;
    if (erwartet != null && erwartet != _stand.instanz) throw MoodleFehler(_andereInstanzadresse);

    // 1. Anmeldeseite: setzt das Sitzungs-Cookie und liefert den logintoken.
    //    Beim ersten Mal prüft sie auch, dass unter der Instanzadresse eine
    //    Moodle-Anmeldeseite antwortet (_anmeldeseiteFuerPasswort).
    final erstmals = !_stand.anmeldeseiteGeprueft;
    final Antwort seite;
    try {
      seite = erstmals
          ? await _anmeldeseiteFuerPasswort()
          : await _transport.roh('GET', _stand.adresse('/login/index.php'));
    } on SchutzPruefung {
      // Das Passwort ist noch nicht gesendet: kein Fehlversuch (neuAnmelden).
      throw MoodleNichtErreichbar(schutzBeiAnmeldung);
    }
    // Vor dem Senden des Passworts: Leitet die Seite sofort zu einem Anbieter
    // weiter oder gibt es kein Formular, ist die Passwort-Anmeldung hier der
    // falsche Weg -- das sagt die Meldung, statt „fehlt das Formular“ oder
    // eines Fehlers wegen eines fremden Rechners.
    final erkannt = _alsWeiterleitung(seite) ?? Anmeldeseite.ausText(seite.adresse, seite.text);
    if (erstmals) {
      if (!erkannt.hatFormular && !erkannt.bietetSso) _keineAnmeldeseiteMelden('weder Formular noch Anbieter');
      _stand.anmeldeseiteGeprueft = true;
    }
    final doc = html_parser.parse(seite.text);
    final token = doc
        .querySelector('input[name="logintoken"]')
        ?.attributes['value'];
    // Nur ohne Moodle-Formular ist die Passwort-Anmeldung hier aussichtslos.
    // Gibt es eines, geht es mit dem Passwort weiter, auch wenn die Seite
    // zusätzlich Anbieter anbietet; das Protokoll hält den Hinweis fest.
    if (!erkannt.hatFormular && erkannt.bietetSso) {
      _protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite hat kein Formular, nur Anbieter');
      throw MoodleFehler(_ssoHinweis(erkannt));
    }
    if (erkannt.bietetSso) {
      _protokoll.eintrag(Art.info, 'Die Anmeldeseite bietet auch Anbieter an; die Anmeldung mit Passwort läuft weiter');
    }
    if (token == null) {
      throw MoodleFehler('Auf der Anmeldeseite fehlt das Anmeldeformular.');
    }
    // Die Anmeldeseite ist die einzige ganze Seite, die hier ohnehin geladen
    // wird; nachzusehen kostet keine weitere Anfrage.
    final loginHtml = seite.text;
    final stylesheet = themeStylesheetIn(doc, _stand.instanz!);

    // 2. Formular senden. Moodle antwortet bei Erfolg mit einer Umleitung auf
    //    /login/index.php?testsession=…, bei Misserfolg wieder auf die
    //    Anmeldeseite ohne testsession.
    final formular = [
      MapEntry('username', _stand.benutzer!),
      MapEntry('password', _stand.passwort!),
      MapEntry('logintoken', token),
      const MapEntry('anchor', ''),
    ];
    gesendet?.call(_stand.benutzer!, _stand.passwort!);
    Antwort r;
    try {
      r = await _transport.roh('POST', _stand.adresse('/login/index.php'), formular: formular);
    } on SchutzPruefung {
      // Antwortet der Schutzdienst, kam die Anfrage nie bei Moodle an: Das
      // Passwort wurde dort nicht geprüft, also auch nicht abgelehnt -- kein
      // Fehlversuch, die Zugangsdaten bleiben (neuAnmelden).
      throw MoodleNichtErreichbar(schutzBeiAnmeldung);
    } on MoodleNichtErreichbar catch (e) {
      // Ob das Passwort angekommen und abgelehnt worden ist, weiß hier niemand:
      // zählt wie ein Fehlversuch, nicht wie „nicht erreichbar" (neuAnmelden).
      throw MoodleFehler(e.meldung);
    }
    // Ab hier ist das Passwort gesendet. Eine Umleitung aus der Instanz
    // hinaus oder eine, die die Prüfung nicht besteht, ist darum kein Fehler
    // wie sonst: Sie zählt wie ein abgelehntes Passwort (E7, [_fehlversuch]),
    // damit ein gespeichertes verworfen und nicht beim nächsten Start noch
    // einmal versucht wird. Gefolgt wird ihr nie. Das gilt für beide
    // Umleitungen, die nach dem POST und die nach testsession.
    String? ziel;
    var testsession = false;
    try {
      ziel = _transport.umleitung(r);
      testsession = ziel != null &&
          _stand.istAnmeldeseite(ziel) &&
          SitzungsStand.alsUri(ziel).queryParameters.containsKey('testsession');
    } on MoodleFehler {
      testsession = false;
    } on FormatException {
      // queryParameters dekodiert: prozentkodierte Bytes ohne gültiges UTF-8
      // (`?testsession=%FF`) werfen hier, nicht schon beim Lesen der Adresse.
      testsession = false;
    }
    if (!testsession) _fehlversuch('Anmeldung fehlgeschlagen', erkannt);

    // 3. testsession bestätigt, dass das Cookie ankommt; danach leitet Moodle
    //    auf die Startseite um. Der wird NICHT gefolgt -- das Dashboard
    //    enthält Daten, die hier niemand braucht.
    try {
      r = await _transport.roh('GET', _stand.adresse(ziel!));
    } on SchutzPruefung {
      // Das Passwort ist hier schon angenommen (Moodle hat auf testsession
      // umgeleitet); der Schutzdienst hält nur den letzten Schritt an. Das ist
      // kein Fehlversuch und kein falsches Passwort: nicht erreichbar, die
      // Zugangsdaten bleiben (neuAnmelden). Die Meldung sagt es anders als
      // bei den ersten beiden Schritten, wo das Passwort noch nicht geprüft ist.
      throw MoodleNichtErreichbar(_schutzBeimLetztenSchritt);
    } on AnfrageGesperrt {
      // Die Prüfung vor dem Senden lehnt das Ziel von testsession ab.
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung nicht geprüft)', erkannt);
    }
    final String? weiter;
    try {
      weiter = _transport.umleitung(r);
    } on MoodleFehler {
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung außerhalb der Instanz)', erkannt);
    }
    if (weiter == null || _stand.istAnmeldeseite(weiter)) {
      _protokoll.eintrag(
        Art.anmeldung,
        'Anmeldung fehlgeschlagen (Sitzung nicht bestätigt)',
      );
      throw MoodleFehler(
        'Anmeldung fehlgeschlagen: Moodle hat die Sitzung nicht bestätigt.',
      );
    }
    _stand.istAngemeldet = true;
    _protokoll.eintrag(Art.anmeldung, 'Angemeldet bei ${_stand.instanz!.host}');
    _stand.anmeldeseiteHtml = loginHtml;
    _stand.themeStylesheet = stylesheet;
  }

  /// Ein Fehlversuch nach gesendetem Passwort (E7): wie ein abgelehntes
  /// Passwort, damit ein gespeichertes verworfen wird (`passwortAnmelden`).
  /// Bietet die Anmeldeseite auch SSO an ([erkannt]), sagt die Meldung,
  /// wohin, wer kein Moodle-Passwort hat ([_ssoZusatz], E41).
  Never _fehlversuch(String zeile, Anmeldeseite erkannt) {
    _protokoll.eintrag(Art.anmeldung, zeile);
    throw MoodleAnmeldungAbgelehnt(
      'Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.'
      '${erkannt.bietetSso ? ' ${_ssoZusatz(erkannt)}' : ''}',
    );
  }

  /// Der Hinweis, wenn die Anmeldeseite SSO anbietet und ein Passwort nicht
  /// ankam oder nicht reichte. Nennt nur, was die Lehrkraft auf der Seite
  /// ohnehin sieht (die Namen der Knöpfe), nie eine Adresse.
  static String _ssoZusatz(Anmeldeseite a) {
    final namen = a.optionen.map((o) => '„${o.name}“').join(', ');
    return a.optionen.isEmpty
        ? 'Diese Moodle-Seite meldet über einen Anbieter an: Dann den Browser-Knopf unter „Anmelden“ verwenden.'
        : 'Diese Moodle-Seite bietet auch die Anmeldung über $namen an. Wer kein Moodle-Passwort hat, '
            'verwendet den Browser-Knopf unter „Anmelden“.';
  }

  static String _ssoHinweis(Anmeldeseite a) => a.leitetAufSsoWeiter
      ? 'Die Anmeldeseite leitet zu einem anderen Rechner weiter – meist ein Anbieter für die SSO-Anmeldung. '
          'Mit Benutzername und Passwort in der App ist hier keine Anmeldung möglich; '
          'den Browser-Knopf darunter verwenden.'
      : 'Diese Moodle-Instanz hat auf der Anmeldeseite kein Formular für Benutzername und Passwort, '
          'nur ${a.optionen.map((o) => '„${o.name}“').join(', ')}. Den Browser-Knopf darunter verwenden.';

  /// Die Anmeldeseite beim ersten Anmelden mit Passwort (E40): genau eine
  /// Anfrage, `GET <Instanzadresse>/login/index.php`, ohne Zugangsdaten und ohne
  /// einer Umleitung zu folgen. Die Instanzadresse ist die eingegebene,
  /// bereinigte Adresse ([Instanzadresse.ausAnmeldung]); die App rät keinen
  /// Ordner darüber und geht nach keiner Antwort, auch nach einem 404 nicht,
  /// zu einer anderen Adresse. Gilt nur eine Antwort mit Status 200, `text/html`
  /// und Moodle-Anmeldeformular oder Anbieter-Auswahl ([Anmeldeseite]); den
  /// Inhalt prüft `passwortAnmelden` mit der Seite, die es ohnehin liest.
  /// Leitet die Seite sofort zu einem Anbieter weiter, sagt es der Hinweis auf
  /// die Anmeldung im Browser; leitet sie sonst um (Alias, `www.`, http zu
  /// https), sagt die Meldung, die Adresse so einzugeben, wie Moodle sie im
  /// Browser zeigt. Jedes Scheitern bricht ab, bevor das Passwort gesendet ist,
  /// als [MoodleFehler], kein Fehlversuch (E7).
  Future<Antwort> _anmeldeseiteFuerPasswort() async {
    final seite = await _transport.roh('GET', _stand.adresse('/login/index.php'));
    final umgeleitet = _alsWeiterleitung(seite);
    if (umgeleitet != null && umgeleitet.leitetAufSsoWeiter) {
      _protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet zu einem Anbieter weiter');
      throw MoodleFehler(_ssoHinweis(umgeleitet));
    }
    if (seite.status >= 300 && seite.status < 400) {
      _protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet auf eine andere Adresse um');
      throw MoodleFehler(_anmeldeseiteLeitetUm);
    }
    if (seite.status == 429 || (seite.status >= 500 && seite.status < 600)) {
      _protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: Anmeldeseite antwortet mit Status ${seite.status}');
      throw MoodleFehler(_moodleAntwortetNichtRichtig(seite.status));
    }
    if (seite.status != 200) {
      _keineAnmeldeseiteMelden('Status ${seite.status}');
    }
    if (seite.inhaltstyp != 'text/html') {
      _keineAnmeldeseiteMelden('kein HTML');
    }
    return seite;
  }

  Never _keineAnmeldeseiteMelden(String grund) {
    _protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: keine Anmeldeseite unter der Instanzadresse ($grund)');
    throw MoodleFehler(_keineAnmeldeseite);
  }

  static String _moodleAntwortetNichtRichtig(int status) =>
      'Moodle antwortet gerade nicht richtig (Status $status). Später noch einmal versuchen; die Adresse ist vermutlich in Ordnung.';

  static const _andereInstanzadresse =
      'Die Moodle-Adresse des Profils ist eine andere als die, zu der das gespeicherte Passwort gehört. '
      'Das Passwort wurde nicht gesendet; bitte in der App von Hand anmelden.';

  static const _keineAnmeldeseite =
      'Unter dieser Adresse antwortet kein Moodle (keine Anmeldeseite gefunden). Die Adresse so '
      'eingeben, wie Moodle sie im Browser zeigt, zum Beispiel https://moodle.schule.example.';

  static const _anmeldeseiteLeitetUm =
      'Moodle leitet auf eine andere Adresse um. Die Adresse so eingeben, wie Moodle sie im Browser zeigt '
      '(Rechner, Ordner und https), zum Beispiel https://moodle.schule.example. Es wurde kein Passwort gesendet.';

  static const _schutzBeimLetztenSchritt =
      'Der Schutzdienst vor Moodle hat den letzten Schritt der Anmeldung angehalten. '
      'Das Passwort ist angenommen worden, die Anmeldung aber nicht abgeschlossen. '
      'Später noch einmal versuchen.';

  /// Genau eine Neuanmeldung, auch wenn mehrere Anfragen gleichzeitig
  /// merken, dass die Sitzung weg ist.
  ///
  /// **Unveränderliche Invariante (E41):** Die einzige Stelle, an der sich
  /// entscheidet, wie eine abgelaufene Sitzung erneuert wird: mit dem Passwort,
  /// still und genau einmal, oder ohne Passwort nur durch die Lehrkraft im
  /// Browser.
  Future<void> neuAnmelden({Future<void>? abbruch}) async {
    if (_stand.sso) return sso().ssoNeuAnmelden(abbruch);
    final laufend = _stand.anmeldungLaeuft;
    if (laufend != null) return laufend.future;
    final c = Completer<void>();
    _stand.anmeldungLaeuft = c;
    // Was diese Neuanmeldung wirklich sendet, im Moment des Sendens
    // festhalten: Meldet sich die Lehrkraft währenddessen neu an, gehört eine
    // Ablehnung trotzdem zu genau diesem Paar ([neuanmeldungAbgelehnt]).
    String? gesendetBenutzer;
    String? gesendetPasswort;
    final gesendetInstanz = _stand.instanz?.anzeige;
    try {
      _protokoll.eintrag(Art.anmeldung, 'Sitzung abgelaufen -- melde neu an');
      await passwortAnmelden(
        gesendet: (benutzer, passwort) {
          gesendetBenutzer = benutzer;
          gesendetPasswort = passwort;
        },
      );
      c.complete();
      _stand.sessionRenewed?.call();
    } on MoodleNichtErreichbar catch (e) {
      // Das Passwort ist nicht gesendet: Die Zugangsdaten bleiben, die App gilt
      // weiter als angemeldet, und die nächste Anfrage meldet neu an.
      _stand.istAngemeldet = true;
      _protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung: Moodle nicht erreichbar -- die nächste Anfrage versucht es wieder',
      );
      c.completeError(e);
    } on MoodleAnmeldungAbgelehnt {
      // Moodle hat das Passwort abgelehnt (inzwischen geändert): wie unten,
      // und die Oberfläche verwirft das gespeicherte, wenn es noch dieses ist
      // ([neuanmeldungAbgelehnt]), mit genau dem gesendeten Paar, auch wenn
      // eine andere Anmeldung inzwischen andere Werte gesetzt hat. Verwerfen
      // trifft nur, was noch genau so gespeichert ist.
      final benutzer = gesendetBenutzer;
      final passwort = gesendetPasswort;
      final instanzadresse = gesendetInstanz;
      abmelden(stillschweigend: true);
      _protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      final melden = _stand.neuanmeldungAbgelehnt;
      if (melden != null && benutzer != null && passwort != null && instanzadresse != null) {
        try {
          await melden(benutzer, passwort, instanzadresse);
        } catch (e) {
          // Nur der Typ; die Oberfläche hat es selbst protokolliert. Die
          // Neuanmeldung endet trotzdem für alle, die auf sie warten.
          _protokoll.eintrag(Art.fehler, 'Gespeichertes Passwort nicht geprüft (${e.runtimeType})');
        }
      }
      c.completeError(
        SessionLost(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } catch (e) {
      // Keine zweite Chance: Zugangsdaten verwerfen, damit kein Konto
      // durch wiederholte Fehlversuche gesperrt wird.
      abmelden(stillschweigend: true);
      _protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      c.completeError(
        SessionLost(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } finally {
      _stand.anmeldungLaeuft = null;
    }
    return c.future;
  }

  /// Der sesskey der Sitzung. Steht er noch nicht fest, liefert ihn die
  /// Anmeldeseite: Angemeldeten zeigt sie nur „Sie sind bereits angemeldet“
  /// -- ohne Blöcke, ohne Kursdaten.
  Future<String> sesskey() async {
    _stand.pruefeAngemeldet();
    final bekannt = _stand.sesskey;
    if (bekannt != null) return bekannt;
    if (_stand.sso) {
      // Ohne bekannten sesskey ist die SSO-Sitzung nicht mehr zu gebrauchen:
      // Die Anmeldeseite würde zu einem Anbieter weiterleiten.
      await neuAnmelden();
      final neu = _stand.sesskey;
      if (neu != null) return neu;
      sso().ssoAbgelaufenMelden(ssoAblaufGrund);
      throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
    }
    for (var versuch = 0; versuch < 2; versuch++) {
      final r = await _transport.roh('GET', _stand.adresse('/login/index.php'));
      final ziel = _transport.umleitung(r);
      if (ziel != null && !_stand.istAnmeldeseite(ziel)) {
        throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln (Weiterleitung auf ${Uri.parse(ziel).path}).');
      }
      if (ziel != null || r.text.contains('name="logintoken"')) {
        if (versuch == 0) {
          try {
            await neuAnmelden();
            continue;
          } on MoodleNichtErreichbar {
            rethrow;
          } on MoodleFehler {
            throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
          }
        }
        abmelden(stillschweigend: true);
        throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
      }
      final s = _stand.sesskey;
      if (s != null) return s;
      break;
    }
    throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln.');
  }

  /// Prüft nach einem Schreibvorgang, ob Moodle auf die Anmeldeseite umleitet
  /// oder `requireloginerror`/`invalidsesskey` meldet (E37, E41).
  Future<void> pruefeSitzungNachSchreiben(Antwort r) async {
    // Hier ohne Ausnahme für ein fremdes Ziel: Gesendet ist schon. Ein
    // fremdes Ziel ist keine Anmeldeseite; [umleitungsziel] meldet es dem
    // Aufrufer.
    final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
    final ziel = ort == null ? null : r.moodlePfadVon(ort);
    final json = (r.inhaltstyp ?? '').contains('json') ? r.text : '';
    if ((ziel != null && _stand.istAnmeldeseite(ziel)) ||
        json.contains('requireloginerror') ||
        json.contains('invalidsesskey')) {
      // Eine SSO-Sitzung erneuert nur die Lehrkraft, und das Formular ging
      // schon hinaus: Hier wartet nichts (der Ausgang bleibt für E37 so, wie
      // ihn der Schreibvorgang kennt), die Lehrkraft bekommt die Bitte, und
      // der Vorgang beginnt nach der neuen Anmeldung von vorn.
      if (_stand.sso) {
        sso().ssoAbgelaufenMelden(ssoAblaufGrund);
        throw SsoSitzungAbgelaufen();
      }
      await neuAnmelden();
      throw SitzungAbgelaufen();
    }
  }
}
