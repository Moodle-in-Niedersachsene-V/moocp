// SSO-Anmeldung im Browser der App, Sitzungswiederherstellung nach Neustart
// und Sitzungswächter (E41, #638) für MoodleZugang.

import 'dart:async';

import 'package:html/parser.dart' as html_parser;

import '../../freigabe.dart' show Freigaben;
import '../../protokoll.dart';
import '../anmelde_browser.dart' show AnmeldeBrowserStarter;
import '../ausfuellhilfe.dart' show AusfuellAuftrag;
import '../instanzadresse.dart';
import '../moodle_antwort.dart';
import '../selbstanmeldung.dart' show SelbstAuftrag;
import '../positivliste/dienste.dart' as moodle_dienste;
import '../sitzungs_waechter.dart';
import '../sso_anmeldung.dart';
import '../theme_stylesheet.dart';
import 'dienst.dart';
import 'sitzung.dart';
import 'transport.dart';

/// Die Prüfung einer übernommenen Sitzung (`MoodleSso._ssoPruefen`) hat
/// eindeutig ergeben, dass sie nicht angemeldet ist: Formular, Gast oder eine
/// Umleitung (#638).
class _SitzungNichtAngenommen extends MoodleFehler {
  _SitzungNichtAngenommen(super.meldung);
}

/// Verwaltet SSO-Browser-Anmeldung, Sitzungswiederherstellung, Ablaufhinweis
/// und den [SitzungsWaechter] für [MoodleZugang] (E41).
class MoodleSso {
  MoodleSso(
    this._stand,
    this._transport,
    this._protokoll, {
    required this.dienst,
    required this.abmelden,
  });

  final SitzungsStand _stand;
  final MoodleTransport _transport;
  final Protokoll _protokoll;
  final MoodleDienst Function() dienst;
  final void Function({bool stillschweigend, bool wartendeBehalten}) abmelden;

  /// Die Instanz zu [adresse] für jeden Weg der SSO-Anmeldung (E41): die
  /// Anmeldung im Browser ([ssoAnmelden]) und das Erkennen der Anbieter-Knöpfe
  /// (`anmeldeseitePruefen`). Wie bei der Passwort-Anmeldung ist es die
  /// eingegebene, bereinigte Adresse ([Instanzadresse.ausAnmeldung]); Moodle
  /// wird dafür nicht gefragt (E40).
  static Instanzadresse instanzFuerAdresse(String adresse, {required bool http}) =>
      Instanzadresse.ausAnmeldung(adresse, http: http) ??
      (throw MoodleFehler(
        Instanzadresse.inputProblem(adresse) ??
            'Die Moodle-Adresse muss mit https:// beginnen und so aussehen, wie Moodle sie im Browser zeigt.',
      ));

  /// Der Haken „Anmeldung aufrechterhalten“ wurde gesetzt oder weggenommen.
  void ssoAufrechterhaltenAendern(bool an) {
    _stand.ssoAufrechterhalten = an;
    if (an) {
      _stand.ssoStandMelden();
    } else {
      _stand.ssoStandGeaendert?.call(null);
    }
  }

  /// Meldet über den Browser der App an (E41).
  Future<void> ssoAnmelden(
    String adresse, {
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    AusfuellAuftrag? ausfuellen,
    SelbstAuftrag? selbst,
  }) async {
    _ssoInstanzSetzen(instanzFuerAdresse(adresse, http: _stand.testInstanz));
    await _ssoDurchfuehren(
      starter,
      abbruch,
      frist: selbst?.frist ?? ssoFristStandard,
      ausfuellen: ausfuellen,
      selbst: selbst,
    );
  }

  /// Setzt die Instanz der SSO-Anmeldung. Eine andere als die, auf deren
  /// Anmeldung Aufrufe warten: Diese Aufrufe warten nicht länger auf sie.
  void _ssoInstanzSetzen(Instanzadresse neu) {
    if (neu == _stand.instanz) return;
    if (_stand.ssoErneuerung != null) abmelden(stillschweigend: true);
    _stand.anmeldeseiteGeprueft = false;
    _stand.instanz = neu;
  }

  /// Wie [ssoAnmelden] gegen eine Testinstanz.
  Future<void> ssoAnmeldenFuerTest({
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    Duration frist = ssoFristStandard,
    String? adresse,
    AusfuellAuftrag? ausfuellen,
    SelbstAuftrag? selbst,
  }) async {
    if (!_stand.testInstanz || _stand.instanz == null) {
      throw StateError('Nur für den Testzugang.');
    }
    if (adresse != null) _ssoInstanzSetzen(instanzFuerAdresse(adresse, http: true));
    await _ssoDurchfuehren(starter, abbruch, frist: selbst?.frist ?? frist, ausfuellen: ausfuellen, selbst: selbst);
  }

  /// Stellt eine gespeicherte SSO-Sitzung wieder her (E41, #638): Cookies
  /// setzen und mit derselben Prüfung wie nach der Rückkehr aus dem Browser
  /// bestätigen; einer Umleitung folgt die App nicht. Wahr: angemeldet. Falsch:
  /// Die Sitzung gilt eindeutig nicht mehr. Wirft bei einem Ausgang, der nichts
  /// darüber sagt (Netz, Schutzdienst, Serverfehler), und [NichtAngemeldet],
  /// wenn währenddessen abgemeldet oder neu angemeldet wurde. Ein Browser
  /// öffnet sich nie.
  Future<bool> ssoWiederherstellen(String adresse, Map<String, String> cookies) async {
    _ssoInstanzSetzen(instanzFuerAdresse(adresse, http: _stand.testInstanz));
    abmelden(stillschweigend: true);
    final abmeldungen = _stand.abmeldungen;
    _stand.sitzungWirdGeprueft = true;
    _stand.cookies.addAll(cookies);
    _stand.sso = true;
    try {
      await _ssoPruefen();
    } catch (e) {
      if (abmeldungen != _stand.abmeldungen) throw NichtAngemeldet();
      abmelden(stillschweigend: true);
      if (e is _SitzungNichtAngenommen) return false;
      rethrow;
    } finally {
      _stand.sitzungWirdGeprueft = false;
    }
    if (abmeldungen != _stand.abmeldungen) throw NichtAngemeldet();
    _waechterStarten();
    _protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung wiederhergestellt: angemeldet bei ${_stand.instanz!.host}');
    _stand.ssoStandMelden();
    _stand.anmeldungMelden();
    return true;
  }

  Future<void> _ssoDurchfuehren(
    AnmeldeBrowserStarter starter,
    Future<void>? abbruch, {
    Duration frist = ssoFristStandard,
    AusfuellAuftrag? ausfuellen,
    SelbstAuftrag? selbst,
  }) async {
    // Nur Anfang, Ende und Grund; Adressen des Anbieters, Codes und Cookies
    // sieht die App hier nicht und schreibt sie nie ins Protokoll (A4, E11).
    _protokoll.eintrag(
      Art.anmeldung,
      'SSO-Anmeldung gestartet (${_stand.instanz!.host})',
    );
    // Läuft schon ein Aufruf in Wartestellung, weil die Sitzung abgelaufen ist,
    // bleibt er in Wartestellung: Er wartet auf genau diese Anmeldung, und ein
    // missglückter Versuch beendet sein Warten nicht.
    final erneuerung = _stand.ssoErneuerung != null;
    abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
    try {
      final cookies = await ssoBrowserAnmelden(
        basis: _stand.instanz!.wurzel,
        starter: starter,
        abbruch: abbruch,
        frist: frist,
        ausfuellen: ausfuellen,
        selbst: selbst,
      );
      _stand.cookies
        ..clear()
        ..addAll(cookies);
      _stand.sso = true;
      await _ssoPruefen();
      final wartend = _stand.ssoErneuerung;
      _stand.ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.complete();
      _waechterStarten();
      _protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgeschlossen: angemeldet bei ${_stand.instanz!.host}',
      );
      // Ohne Haken ist ein Stand von früher damit auch weg.
      ssoAufrechterhaltenAendern(_stand.ssoAufrechterhalten);
      _stand.anmeldungMelden();
    } on SsoAbgebrochen catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      _protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgebrochen (${e.grund.text})',
      );
      rethrow;
    } catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      _protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung fehlgeschlagen (${e is MoodleFehler ? e.meldung : e.runtimeType})',
      );
      rethrow;
    }
  }

  /// Prüft die übernommene Sitzung mit einer eigenen Anfrage: Die Anmeldeseite
  /// zeigt einem Angemeldeten keine Anmeldung, sondern M.cfg mit sesskey und der
  /// Nutzer-ID (größer als 1; 0 ist niemand, 1 der Gast). Fehlt eines davon,
  /// hat Moodle die Sitzung nicht angenommen.
  Future<void> _ssoPruefen() async {
    _stand.istAngemeldet = true;
    _stand.sesskey = null;
    _stand.eigeneId = null;
    final Antwort r;
    try {
      r = await _transport.roh('GET', _stand.adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(schutzBeiAnmeldung);
    }
    // Auf dieser Seite: Moodles login/index.php zeigt einem angemeldeten
    // Nutzer, der kein Gast ist, die Bestätigungsseite „Sie sind bereits
    // angemeldet“ mit Status 200 und keine Anmeldung (Kern, login/index.php:
    // `isloggedin() and !isguestuser()`); ein Gast oder niemand bekommt das
    // Formular. Den Namen der Lehrkraft liest die Zugangsschicht dabei wie von
    // jeder Seite in den Arbeitsspeicher, nur für die Namenssperre der Plugins
    // (E36, [SitzungsStand.lehrkraft]); er wird nicht angezeigt, protokolliert oder gespeichert.
    if (r.status == 200 &&
        (r.text.contains('name="logintoken"') ||
            RegExp(r'"userId":1\b').hasMatch(r.text))) {
      throw _SitzungNichtAngenommen(
        'Moodle zeigt weiter die Anmeldeseite: Der Browser war nur als Gast bei Moodle angemeldet. '
        'Bitte noch einmal im Browser anmelden und dabei bis auf eine Seite von Moodle warten.',
      );
    }
    if (r.status != 200 || _stand.sesskey == null || _stand.eigeneId == null) {
      const meldung =
          'Moodle hat die Anmeldung nicht bestätigt. Bitte noch einmal im Browser anmelden und '
          'dabei bis auf eine Seite von Moodle warten.';
      // Eine Umleitung heißt abgemeldet (zum Anbieter); alles andere sagt
      // darüber nichts.
      if (r.status >= 300 && r.status < 400) throw _SitzungNichtAngenommen(meldung);
      throw MoodleFehler(meldung);
    }
    _stand.anmeldeseiteGeprueft = true;
    _stand.anmeldeseiteHtml = r.text;
    _stand.themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _stand.instanz!);
  }

  /// Die SSO-Sitzung ist weg. Es gibt kein Passwort für eine stille
  /// Neuanmeldung; die Oberfläche bittet die Lehrkraft, sich im Browser neu
  /// anzumelden ([ssoAbgelaufenHinweis]), und jeder Aufruf, der die Sitzung
  /// braucht, wartet höchstens [ssoWartefrist] darauf. Ein Browser öffnet sich
  /// nie von selbst.
  Future<void> ssoNeuAnmelden(Future<void>? abbruch) async {
    ssoAbgelaufenMelden(ssoAblaufGrund);
    final wartend = _stand.ssoErneuerung;
    if (wartend == null) throw SsoSitzungAbgelaufen();
    // Ohne eigenen Abbruch gilt der des Werkzeugaufrufs: Wartet der Client
    // nicht mehr, endet auch dieses Warten, wo immer es begann.
    abbruch ??= Freigaben.abbruchImAufruf;
    final frist = Completer<void>();
    final timer = _stand.timerFabrik(_stand.ssoWartefrist, () {
      if (!frist.isCompleted) frist.complete();
    });
    try {
      final ende = await Future.any<String>([
        wartend.future.then((_) => 'neu'),
        frist.future.then((_) => 'frist'),
        if (abbruch != null) abbruch.then((_) => 'abbruch'),
      ]);
      if (ende == 'frist') {
        _protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen: keine neue Anmeldung binnen fünf Minuten');
        throw SsoSitzungAbgelaufen.nachWarten();
      }
      if (ende == 'abbruch') throw MoodleAbgebrochen();
    } finally {
      timer.cancel();
    }
  }

  /// Merkt den Ablauf der SSO-Sitzung, einmal je Ablauf, und sagt es der
  /// Oberfläche. Die Sitzung gilt von da an als nicht angemeldet
  /// ([angemeldet]), bis die Lehrkraft sich neu angemeldet oder abgemeldet hat.
  void ssoAbgelaufenMelden(String grund) {
    if (!_stand.sso) return;
    var c = _stand.ssoErneuerung;
    if (c == null) {
      // Beim Abmelden scheitert das Warten auch dann, wenn niemand wartet.
      c = Completer<void>()..future.ignore();
      _stand.ssoErneuerung = c;
      _stand.waechter?.stoppen();
      _stand.ssoStandGeaendert?.call(null);
      _protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen -- neue Anmeldung im Browser nötig');
    } else if (_stand.hinweisOffen) {
      return;
    }
    final hinweis = _stand.ssoAbgelaufenHinweis;
    if (hinweis == null) return;
    // Der Fehler beim Abmelden kommt bei den Wartenden an, nicht beim Hinweis.
    final erledigt = c.future.then<void>((_) {}, onError: (_) {});
    _stand.hinweisOffen = true;
    unawaited(hinweis(grund, erledigt).whenComplete(() => _stand.hinweisOffen = false));
  }

  /// Startet den Wächter dieser SSO-Sitzung: Moodles Restzeit, Verlängern,
  /// Warnen (sitzungs_waechter.dart).
  void _waechterStarten() {
    _stand.waechter?.stoppen();
    _stand.waechter = SitzungsWaechter(
      _SsoQuelle(_stand, _protokoll, dienst(), ssoAbgelaufenMelden),
      timer: (d, f) => _stand.timerFabrik(d, f),
    )..starten();
  }
}

/// Der Wächter einer SSO-Sitzung ([SitzungsWaechter]) fragt Moodles eigene
/// Sitzungsdienste (E41) über den Zugang.
class _SsoQuelle implements SitzungsQuelle {
  _SsoQuelle(this._stand, this._protokoll, this._dienst, this._ssoAbgelaufenMelden);

  final SitzungsStand _stand;
  final Protokoll _protokoll;
  final MoodleDienst _dienst;
  final void Function(String grund) _ssoAbgelaufenMelden;

  @override
  bool get aufrechterhalten => _stand.ssoAufrechterhalten;

  @override
  Future<Duration?> verbleibend(Future<void> abbruch) async {
    final Object? a;
    try {
      // `core_session_time_remaining` liefert {userid, timeremaining} in
      // Sekunden; userid 0 oder keine Restzeit heißt: nicht mehr angemeldet.
      a = await _dienst.aufrufen(moodle_dienste.restzeitDienst, {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _ssoAbgelaufenMelden(ssoAblaufGrundKurz);
      return null;
    }
    final id = a is Map ? a['userid'] : null;
    final sekunden = a is Map ? a['timeremaining'] : null;
    if (id is! int || sekunden is! int) {
      throw MoodleFehler('core_session_time_remaining: unerwartete Antwort.');
    }
    if (id <= 0 || sekunden <= 0) {
      _ssoAbgelaufenMelden('Die Sitzungszeit bei Moodle ist abgelaufen.');
      return null;
    }
    _protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung: noch ${sekunden ~/ 60} Minuten');
    return Duration(seconds: sekunden);
  }

  @override
  Future<void> beruehren(Future<void> abbruch) async {
    try {
      await _dienst.aufrufen('core_session_touch', {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _ssoAbgelaufenMelden(ssoAblaufGrundKurz);
      rethrow;
    }
    _protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung verlängert');
  }

  @override
  void fehlerMelden(Object fehler) => _protokoll.eintrag(
    Art.anmeldung,
    'SSO-Sitzung: Moodle-Dienst nicht erreicht (${fehler.runtimeType}) -- neuer Versuch',
  );

  @override
  Future<bool> warnen(Duration verbleibend, Future<void> abbruch) async {
    final f = _stand.ssoWarnung;
    if (f == null) return false;
    return f(verbleibend, abbruch);
  }
}
