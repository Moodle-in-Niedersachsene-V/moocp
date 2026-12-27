// Die SSO-Anmeldung mit einem ECHTEN Chrome (ohne Fenster) gegen ein
// Moodle-Doppel auf 127.0.0.1 und einen Anbieter-Doppel auf `localhost` (ein
// anderer Rechner für den Browser, damit Cookies getrennt bleiben). Nur auf
// Anforderung, wie test/browser_pipe_integration_test.dart:
//
//   MOOCP_BROWSER_PIPE=/usr/bin/google-chrome flutter test test/sso_browser_integration_test.dart
//
// Zwei Varianten des Moodle-Doppels, nachgebaut nach dem, was im Moodle-Quelltext
// steht beziehungsweise bei der Messung auffiel (nicht gegen das echte Plugin
// geprüft):
//   - `oidc`: Knopf `/auth/oidc/` ohne sesskey, der Anbieter antwortet mit
//     `response_mode=form_post` (POST an Moodle).
//   - `oauth2`: Knopf `/auth/oauth2/login.php` mit dem sesskey der
//     Gastsitzung, Rücksprung über `/admin/oauth2callback.php`; der Knopf geht
//     nur im Cookie-Topf, der die Anmeldeseite lieferte.
// Als „Lehrkraft“ klickt der Test mit einem Skript in der Seite; in der
// Selbstanmeldung klickt und sendet die App selbst.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/anmelde_browser.dart';
import 'package:moocp/moodle/anmelde_browser_gesteuert.dart';
import 'package:moocp/moodle/ausfuellhilfe.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sso_anmeldung.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Moodle-Doppel: Anmeldeseite mit einem SSO-Knopf, Sitzungen im Speicher.
class _Moodle {
  _Moodle(this.variante);
  final String variante;
  late HttpServer server;
  late String anbieter;
  var _n = 0;
  final gast = <String, String>{}; // Sitzungs-Cookie -> sesskey
  final benutzer = <String>{};
  final codes = <String>{};
  final zustaende = <String>{};
  final anfragen = <String>[];
  String? cookieDerErstenAnfrage;
  var _erste = true;

  String get basis => 'http://127.0.0.1:${server.port}';

  static String? _cookie(HttpRequest r, String name) {
    for (final c in r.cookies) {
      if (c.name == name) return c.value;
    }
    return null;
  }

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_bearbeiten);
  }

  Future<void> _bearbeiten(HttpRequest req) async {
    final r = req.response;
    final pfad = req.uri.path;
    anfragen.add('${req.method} $pfad');
    if (_erste) {
      _erste = false;
      cookieDerErstenAnfrage = req.headers.value(HttpHeaders.cookieHeader);
    }
    final koerper = req.method == 'POST' ? await utf8.decodeStream(req) : '';
    final sitzung = _cookie(req, 'MoodleSessionx');
    final drin = sitzung != null && benutzer.contains(sitzung);

    void html(String text, {int status = 200}) {
      r
        ..statusCode = status
        ..headers.contentType = ContentType.html
        ..write(text);
    }

    void weiter(String ziel, {int status = 302}) {
      r
        ..statusCode = status
        ..headers.set(HttpHeaders.locationHeader, ziel);
    }

    String neueSitzung() {
      final s = 'user-${_n++}';
      benutzer.add(s);
      r.headers.add(
        HttpHeaders.setCookieHeader,
        'MoodleSessionx=$s; Path=/; HttpOnly',
      );
      return s;
    }

    String anbieterAdresse(String rueck, String state, String modus) {
      final code = 'c${_n++}';
      codes.add(code);
      return '$anbieter/authorize?response_mode=$modus&redirect_uri=${Uri.encodeQueryComponent(rueck)}'
          '&state=${Uri.encodeQueryComponent(state)}&code=$code';
    }

    if (pfad == '/login/index.php') {
      if (drin) {
        html(
          '<html><body>Sie sind bereits angemeldet.<script>'
          'M.cfg = {"sesskey":"abc123","userId":42};</script></body></html>',
        );
      } else {
        var g = sitzung;
        if (g == null || !gast.containsKey(g)) {
          g = 'gast-${_n++}';
          gast[g] = 'key${_n++}';
          r.headers.add(
            HttpHeaders.setCookieHeader,
            'MoodleSessionx=$g; Path=/; HttpOnly',
          );
        }
        final knopf = variante == 'oidc'
            ? '<a class="btn btn-secondary" href="$basis/auth/oidc/">Muster-Cloud</a>'
            : '<a href="$basis/auth/oauth2/login.php?id=1&wantsurl=%2F&sesskey=${gast[g]}">Muster-Cloud</a>';
        html(
          '<html><body><form id="login"><input name="logintoken" value="t"></form>$knopf</body></html>',
        );
      }
    } else if (pfad == '/auth/oidc/' && req.method == 'GET') {
      final state = 's${_n++}';
      zustaende.add(state);
      weiter(anbieterAdresse('$basis/auth/oidc/', state, 'form_post'));
    } else if (pfad == '/auth/oidc/' && req.method == 'POST') {
      final f = Uri.splitQueryString(koerper);
      if (codes.contains(f['code']) && zustaende.contains(f['state'])) {
        neueSitzung();
        weiter('/my/', status: 303);
      } else {
        html('abgelehnt', status: 400);
      }
    } else if (pfad == '/auth/oauth2/login.php') {
      final code = req.uri.queryParameters['oauth2code'];
      if (code != null) {
        if (codes.contains(code)) {
          neueSitzung();
          weiter(req.uri.queryParameters['wantsurl'] ?? '/');
        } else {
          html('abgelehnt', status: 400);
        }
      } else if (sitzung != null &&
          gast[sitzung] == req.uri.queryParameters['sesskey']) {
        final lokal =
            '$basis/auth/oauth2/login.php?id=1&wantsurl=%2F&sesskey=${gast[sitzung]}';
        weiter(
          anbieterAdresse('$basis/admin/oauth2callback.php', lokal, 'query'),
        );
      } else {
        html('sesskey fehlt oder gehört zu einer anderen Sitzung', status: 400);
      }
    } else if (pfad == '/admin/oauth2callback.php') {
      final state = req.uri.queryParameters['state'] ?? '';
      if (sitzung != null &&
          gast.containsKey(sitzung) &&
          state.contains(gast[sitzung]!)) {
        weiter('$state&oauth2code=${req.uri.queryParameters['code']}');
      } else {
        html('Sitzung passt nicht', status: 400);
      }
    } else if (pfad == '/lib/ajax/service.php') {
      r
        ..headers.contentType = ContentType.json
        ..write('[{"error":false,"data":{"userid":42,"timeremaining":28800}}]');
    } else if (drin) {
      html(
        '<html><body>Kurs 12 <script>M.cfg = {"sesskey":"abc123","userId":42};</script></body></html>',
      );
    } else {
      weiter('/login/index.php', status: 303);
    }
    await r.close();
  }
}

/// Anbieter-Doppel auf `localhost`: setzt ein eigenes Cookie und schickt den
/// Browser zurück, als `form_post` (POST an Moodle) oder mit Adresse.
class _Anbieter {
  /// Zeigt vor dem Rücksprung ein Anmeldeformular; [zweiSchritte]: erst nur
  /// der Benutzername, dann das Passwort.
  var formular = false;
  var zweiSchritte = false;

  /// Nur dieses Passwort gilt; null: jedes.
  String? richtig;

  /// Nach dem Passwort kommt eine Seite für den zweiten Faktor.
  var zweiterFaktor = false;

  /// Absendeziel des Formulars; null: dieselbe Seite.
  String? absendeziel;
  final gesendet = <Map<String, String>>[];
  late HttpServer server;
  final anfragen = <String>[];

  String get basis => 'http://localhost:${server.port}';

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final r = req.response;
      anfragen.add('${req.method} ${req.uri.path}');
      if (formular && req.uri.path == '/authorize') {
        final f = req.method == 'POST' ? Uri.splitQueryString(await utf8.decodeStream(req)) : <String, String>{};
        if (f.isNotEmpty) gesendet.add(f);
        final passwort = f['_password'] ?? '';
        final weiter = passwort.isNotEmpty && (richtig == null || passwort == richtig);
        if (weiter && zweiterFaktor) {
          r
            ..headers.contentType = ContentType.html
            ..write('<html><body><form method="post"><input type="text" name="otp"><button>Prüfen</button></form></body></html>');
          await r.close();
          return;
        }
        if (!weiter) {
          final ersterSchritt = zweiSchritte && !f.containsKey('_username');
          r
            ..headers.contentType = ContentType.html
            ..write(
              '<html><body><form method="post"${absendeziel == null ? '' : ' action="$absendeziel"'}>'
              '${!zweiSchritte || ersterSchritt ? '<input type="text" name="_username">' : ''}'
              '${ersterSchritt ? '' : '<input type="password" name="_password">'}'
              '<button id="ab">Anmelden</button></form></body></html>',
            );
          await r.close();
          return;
        }
      }
      if (req.uri.path != '/authorize') {
        // Etwa das Symbol der Seite.
        r.statusCode = 404;
        await r.close();
        return;
      }
      final q = req.uri.queryParameters;
      r.headers.add(HttpHeaders.setCookieHeader, 'idp_session=geheim; Path=/');
      final rueck = q['redirect_uri']!;
      if (q['response_mode'] == 'form_post') {
        r
          ..headers.contentType = ContentType.html
          ..write(
            '<html><body onload="document.forms[0].submit()"><form method="post" action="$rueck">'
            '<input type="hidden" name="code" value="${q['code']}">'
            '<input type="hidden" name="state" value="${q['state']}">'
            '<noscript><button>weiter</button></noscript></form></body></html>',
          );
      } else {
        final sep = rueck.contains('?') ? '&' : '?';
        r
          ..statusCode = 302
          ..headers.set(
            HttpHeaders.locationHeader,
            '$rueck${sep}code=${q['code']}&state=${Uri.encodeQueryComponent(q['state']!)}',
          );
      }
      await r.close();
    });
  }
}

const _klick =
    "(()=>{if(location.pathname!=='/login/index.php'||document.readyState!=='complete')return false;"
    "const a=document.querySelector('a[href*=\"/auth/\"]');if(!a)return false;a.click();return true;})()";

/// Die „Lehrkraft" sendet das Formular des Anbieters ab, sobald es ausgefüllt
/// ist.
const _absenden =
    "(()=>{const b=document.querySelector('#ab');if(!b||document.readyState!=='complete')return false;"
    "const f=[...document.querySelectorAll('input')];if(f.some(e=>!e.value))return false;b.click();return true;})()";

/// Öffnet den echten Browser und lässt einen „Klick der Lehrkraft" folgen.
class _MitKlick implements AnmeldeBrowserStarter {
  _MitKlick(this.innen, {this.fensterZu = false, this.absenden = 0});

  /// So oft sendet die „Lehrkraft" danach ein ausgefülltes Formular ab.
  final int absenden;
  final GesteuerterAnmeldeStarter innen;

  /// Statt zu klicken schließt die „Lehrkraft" das Fenster.
  final bool fensterZu;
  GesteuerterAnmeldeBrowser? browser;

  @override
  Future<AnmeldeBrowser> oeffnen(Uri adresse) async {
    final b = await innen.oeffnen(adresse) as GesteuerterAnmeldeBrowser;
    browser = b;
    unawaited(_warten(b));
    return b;
  }

  Future<void> _warten(GesteuerterAnmeldeBrowser b) async {
    for (var i = 0; i < 300; i++) {
      try {
        final fertig = await b.skriptFuerTest(_klick);
        if (fertig == true) {
          if (fensterZu) await b.fensterSchliessenFuerTest();
          for (var n = 0, j = 0; n < absenden && j < 300; j++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            if (await b.skriptFuerTest(_absenden) == true) n++;
          }
          return;
        }
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  final browser = Platform.environment['MOOCP_BROWSER_PIPE'];
  final skip = browser == null
      ? 'MOOCP_BROWSER_PIPE nicht gesetzt'
      : (Platform.isWindows ? 'POSIX: UnixBrowserStarter' : false);

  late Directory ordner;
  late _Anbieter anbieter;
  late Protokoll protokoll;

  GesteuerterAnmeldeStarter chrome() => GesteuerterAnmeldeStarter(
    arbeitsordner: ordner.path,
    protokoll: protokoll,
    browserWahl: BrowserWahl(BrowserArt.chrome, browser!),
    ohneFenster: true,
    zusatzArgumente: const ['--no-sandbox'],
  );

  Future<_Moodle> moodle(String variante) async {
    final m = _Moodle(variante)..anbieter = anbieter.basis;
    await m.starten();
    addTearDown(() => m.server.close(force: true));
    return m;
  }

  setUp(() async {
    ordner = Directory.systemTemp.createTempSync('moocp_sso_');
    anbieter = _Anbieter();
    await anbieter.starten();
    protokoll = Protokoll();
  });

  tearDown(() async {
    await anbieter.server.close(force: true);
    await Process.run('chmod', ['-R', 'u+rwx', ordner.path]);
    for (var i = 0; i < 20 && ordner.existsSync(); i++) {
      try {
        ordner.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  /// Kein Prozess läuft mehr, dessen Aufruf den Ordner nennt.
  Future<bool> browserWeg() async {
    for (var i = 0; i < 20; i++) {
      final r = await Process.run('pgrep', ['-f', ordner.path]);
      if (r.exitCode != 0) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  for (final v in ['oidc', 'oauth2']) {
    test(
      '$v: Anmeldung im echten Browser, Sitzung übernommen, Browser zu, Profil gelöscht',
      () async {
        final m = await moodle(v);
        final zugang = MoodleZugang.fuerTestOhneAnmeldung(
          protokoll,
          Uri.parse(m.basis),
        );
        final starter = _MitKlick(chrome());
        await zugang.ssoAnmeldenFuerTest(starter: starter);

        expect(zugang.angemeldet, isTrue);
        expect(zugang.eigeneId, 42);
        // Die Sitzung der App ist die aus dem Browser: Das Doppel kennt sie.
        expect(
          (await zugang.lesen('/course/view.php?id=12')).text,
          contains('Kurs 12'),
        );
        // Der Browser bekam kein Cookie von der App: Die erste Anfrage kam ohne.
        expect(m.cookieDerErstenAnfrage, isNull);
        // Der Weg ging über den Anbieter.
        expect(anbieter.anfragen, isNotEmpty);
        expect(
          m.anfragen,
          contains(
            v == 'oidc' ? 'POST /auth/oidc/' : 'GET /admin/oauth2callback.php',
          ),
        );
        // Aufgeräumt: kein Profilordner, kein Browserprozess.
        expect(ordner.listSync(), isEmpty);
        expect(await browserWeg(), isTrue);
        final log = protokoll.eintraege.map((e) => e.text).join('\n');
        expect(log, contains('SSO-Anmeldung gestartet'));
        expect(log, contains('SSO-Anmeldung abgeschlossen'));
        expect(log, isNot(contains('localhost')));
        expect(log, isNot(contains('geheim')));
        expect(log, isNot(contains('user-')));
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  for (final zweiSchritte in [false, true]) {
    test(
      'Ausfüllhilfe füllt das Formular des Anbieters ${zweiSchritte ? 'in zwei Schritten ' : ''}aus, '
      'die Lehrkraft sendet ab',
      () async {
        anbieter
          ..formular = true
          ..zweiSchritte = zweiSchritte;
        final m = await moodle('oidc');
        final zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, Uri.parse(m.basis));
        final gefragt = <String>[];
        final gemerkt = <String>[];
        await zugang.ssoAnmeldenFuerTest(
          starter: _MitKlick(chrome(), absenden: zweiSchritte ? 2 : 1),
          ausfuellen: AusfuellAuftrag(
            benutzer: 'e.mustermann',
            passwort: 'Zz-"geheim"\\ ä',
            herkunft: null,
            bestaetigen: (h, _) async {
              gefragt.add(h);
              return true;
            },
            merken: (h) async => gemerkt.add(h),
            takt: const Duration(milliseconds: 100),
          ),
        );
        expect(zugang.angemeldet, isTrue);
        expect(anbieter.gesendet.last['_password'], 'Zz-"geheim"\\ ä');
        expect(anbieter.gesendet.first['_username'], 'e.mustermann');
        expect(gefragt, [anbieter.basis]);
        expect(gemerkt, [anbieter.basis]);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'liest nur Cookies der Instanz, nie die des Anbieters',
    () async {
      final m = await moodle('oidc');
      final basis = Uri.parse(m.basis);
      final b = await _MitKlick(chrome())
          .oeffnen(basis.resolve('/login/index.php'));
      try {
        final ende = Completer<void>();
        final abo = b.navigationen.listen((u) {
          if (ssoAbgeschlossen(u, basis) && !ende.isCompleted) ende.complete();
        });
        await ende.future.timeout(const Duration(seconds: 60));
        await abo.cancel();
        final cookies = await b.cookies(basis);
        expect(cookies.keys, contains('MoodleSessionx'));
        expect(cookies.keys, isNot(contains('idp_session')));
        // Gegenprobe: Das Cookie des Anbieters gibt es im Browser; es bleibt nur
        // außen vor, weil nach dem Rechner gefragt wird.
        final fremd = await b.cookies(Uri.parse(anbieter.basis));
        expect(fremd.keys, contains('idp_session'));
      } finally {
        await b.schliessen();
      }
      expect(ordner.listSync(), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Fenster zu mitten in der Anmeldung: abgebrochen, Browser weg, Profil gelöscht',
    () async {
      final m = await moodle('oidc');
      final zugang = MoodleZugang.fuerTestOhneAnmeldung(
        protokoll,
        Uri.parse(m.basis),
      );
      await expectLater(
        zugang.ssoAnmeldenFuerTest(
          starter: _MitKlick(chrome(), fensterZu: true),
        ),
        throwsA(
          isA<SsoAbgebrochen>().having(
            (e) => e.grund,
            'grund',
            SsoAbbruchGrund.browserGeschlossen,
          ),
        ),
      );
      expect(zugang.angemeldet, isFalse);
      expect(ordner.listSync(), isEmpty);
      expect(await browserWeg(), isTrue);
      expect(
        protokoll.eintraege.map((e) => e.text).join('\n'),
        contains('SSO-Anmeldung abgebrochen'),
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // Die Selbstanmeldung durch die App selbst: ProfilSitzungen mit dem
  // echten Speicher (im Arbeitsspeicher) und echtem Chrome.
  group('Selbstanmeldung', () {
    const passwort = 'Zz-"geheim"\\ ä';
    final zugaenge = <MoodleZugang>[];
    var selbstGeoeffnet = 0;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.bereit;
      zugaenge.clear();
      selbstGeoeffnet = 0;
      anbieter.formular = true;
    });

    tearDown(() {
      for (final z in zugaenge) {
        z.abmelden(stillschweigend: true);
      }
    });

    /// Eine neu gestartete App. Nur beim Einrichten spielt [_MitKlick] die
    /// Lehrkraft; danach klickt niemand außer der App, und jeder geöffnete
    /// Browser ist eine Selbstanmeldung.
    ProfilSitzungen start(_Moodle m, {int? lehrkraftSendet}) {
      final p = Profil(
        kennung: 'p',
        name: 'p',
        adresse: m.basis,
        port: 47811,
        mcpName: 'p',
        anmeldeart: Anmeldeart.sso,
      );
      final einstellungen = _EinstellungenOhneDatei(profile: [p]);
      final zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, Uri.parse(m.basis));
      zugaenge.add(zugang);
      final freigaben = Freigaben(protokoll);
      final dienst = McpDienst(einstellungen, zugang, protokoll, freigaben, ordner.path, profil: p);
      final s = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [Instanz(zugang, freigaben, dienst)],
        rueckfragen: SitzungsRueckfragen(
          ssoStarter: (i) {
            if (lehrkraftSendet != null) return _MitKlick(chrome(), absenden: lehrkraftSendet);
            selbstGeoeffnet++;
            return chrome();
          },
          selbstFrist: const Duration(seconds: 8),
        ),
      );
      addTearDown(s.dispose);
      return s;
    }

    /// Die Lehrkraft meldet sich im Fenster an (mit Ausfüllhilfe) und setzt den
    /// Haken; danach ist die App wieder zu.
    Future<void> einrichten(_Moodle m, {int absenden = 1}) async {
      await Anmeldedaten.anbieterSpeichern(
        (benutzer: 'e.mustermann', passwort: passwort, herkunft: null, knopf: null),
        kennung: 'p',
        adresse: m.basis,
      );
      final s = start(m, lehrkraftSendet: absenden);
      s.aktiv.freigaben.addListener(() {
        if (s.aktiv.freigaben.aktuell?.knopf == 'Hier ausfüllen') s.aktiv.freigaben.entscheiden(true);
      });
      await s.ssoAnmelden();
      expect(s.aktiv.moodle.angemeldet, isTrue);
      expect(await s.ausfuellhilfeAutomatik(true), isNull);
      s.aktiv.moodle.abmelden(stillschweigend: true);
      s.dispose();
      anbieter.gesendet.clear();
    }

    Future<AnbieterStand?> stand(_Moodle m) => Anmeldedaten.anbieterStand(kennung: 'p', adresse: m.basis);

    int abgesendet() => anbieter.gesendet.where((f) => (f['_password'] ?? '').isNotEmpty).length;

    Future<void> bis(bool Function() erfuellt) async {
      for (var i = 0; i < 300 && !erfuellt(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(erfuellt(), isTrue);
    }

    void keineWerte() {
      final log = protokoll.eintraege.map((e) => e.text).join('\n');
      for (final wert in ['geheim', 'mustermann', 'localhost', 'abc123', '/auth/']) {
        expect(log, isNot(contains(wert)));
      }
    }

    for (final (variante, zweiSchritte) in [('oauth2', false), ('oidc', true)]) {
      test(
        '$variante, ${zweiSchritte ? 'zwei Schritte' : 'ein Schritt'}: beim Start und nach Ablauf ohne Handgriff',
        () async {
          anbieter.zweiSchritte = zweiSchritte;
          final m = await moodle(variante);
          await einrichten(m, absenden: zweiSchritte ? 2 : 1);
          expect((await stand(m))?.bereit, isTrue);

          final s = start(m);
          await s.startAnmeldung();
          expect(s.aktiv.moodle.angemeldet, isTrue);
          expect(abgesendet(), 1);
          expect((await stand(m))?.ruht, isFalse);

          // Ablauf, erst beim Aufruf bemerkt: Er wartet und läuft dann durch.
          m.benutzer.clear();
          expect((await s.aktiv.moodle.lesen('/course/view.php?id=12')).text, contains('Kurs 12'));
          expect(abgesendet(), 2);
          expect(selbstGeoeffnet, 2);
          expect(ordner.listSync(), isEmpty);
          keineWerte();
        },
        skip: skip,
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    test(
      'falsches Passwort: genau ein Absenden, dann Ruhe, auch nach Neustart',
      () async {
        final m = await moodle('oidc');
        await einrichten(m);
        anbieter.richtig = 'ein anderes';

        final s = start(m);
        await s.startAnmeldung();
        expect(s.aktiv.moodle.angemeldet, isFalse);
        await bis(() => s.aktiv.freigaben.aktuell?.knopf == 'Im Browser anmelden');
        expect(abgesendet(), 1);
        expect((await stand(m))?.ruht, isTrue);
        s.aktiv.freigaben.entscheiden(false);
        s.dispose();

        final neu = start(m);
        await neu.startAnmeldung();
        expect(abgesendet(), 1);
        expect(selbstGeoeffnet, 1);
        expect(ordner.listSync(), isEmpty);
        expect(await browserWeg(), isTrue);
        keineWerte();
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Ablauf mit falschem Passwort: weitere Aufrufe der KI führen nur zum Dialog',
      () async {
        final m = await moodle('oidc');
        await einrichten(m);
        final s = start(m);
        await s.startAnmeldung();
        anbieter.richtig = 'ein anderes';
        m.benutzer.clear();

        Future<void> aufruf() => s.aktiv.moodle.lesen('/course/view.php?id=12').then((_) {}, onError: (_) {});
        final erster = aufruf();
        await bis(() => s.aktiv.freigaben.aktuell?.knopf == 'Im Browser anmelden');
        s.aktiv.freigaben.entscheiden(false);
        await Future<void>.delayed(Duration.zero);
        final zweiter = aufruf();
        await bis(() => s.aktiv.freigaben.aktuell?.knopf == 'Im Browser anmelden');
        expect(selbstGeoeffnet, 2);
        expect(abgesendet(), 2);
        s.aktiv.moodle.abmelden(stillschweigend: true);
        await Future.wait([erster, zweiter]);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'zweiter Faktor: Übergabe an die Lehrkraft',
      () async {
        final m = await moodle('oidc');
        await einrichten(m);
        anbieter.zweiterFaktor = true;

        final s = start(m);
        await s.startAnmeldung();
        await bis(() => s.aktiv.freigaben.aktuell?.knopf == 'Im Browser anmelden');
        expect(s.aktiv.moodle.angemeldet, isFalse);
        expect(anbieter.gesendet.where((f) => f.containsKey('otp')), isEmpty);
        expect(abgesendet(), 1);
        s.aktiv.freigaben.entscheiden(false);
        expect(ordner.listSync(), isEmpty);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Formular mit fremdem Absendeziel: nichts abgesendet, Übergabe an die Lehrkraft',
      () async {
        final m = await moodle('oidc');
        await einrichten(m);
        anbieter.absendeziel = '${m.basis}/login/index.php';

        final s = start(m);
        await s.startAnmeldung();
        await bis(() => s.aktiv.freigaben.aktuell?.knopf == 'Im Browser anmelden');
        // Ohne Sperre ging das Passwort nicht ab.
        expect((await stand(m))?.ruht, isFalse);
        s.aktiv.freigaben.entscheiden(false);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Abmelden beendet eine laufende Selbstanmeldung',
      () async {
        final m = await moodle('oidc');
        await einrichten(m);
        final s = start(m);
        await s.startAnmeldung();
        anbieter.zweiterFaktor = true;
        m.benutzer.clear();
        final aufruf = s.aktiv.moodle.lesen('/course/view.php?id=12').then((_) {}, onError: (_) {});
        await bis(() => abgesendet() == 2);

        await s.abmelden();
        expect(s.selbstLaeuft, isFalse);
        expect(ordner.listSync(), isEmpty);
        await aufruf;
        expect(s.aktiv.moodle.angemeldet, isFalse);
        expect(s.aktiv.freigaben.aktuell, isNull);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei({super.profile});

  @override
  Future<void> speichern() async {}
}
