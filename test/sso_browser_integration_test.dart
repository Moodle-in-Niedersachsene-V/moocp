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
// Den Klick auf den Knopf macht der Test mit einem Skript in der Seite (nur
// hier; die App klickt nie, die Lehrkraft tut es).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/anmelde_browser.dart';
import 'package:moocp/moodle/anmelde_browser_gesteuert.dart';
import 'package:moocp/moodle/ausfuellhilfe.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sso_anmeldung.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/protokoll.dart';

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
        final weiter = (f['_password'] ?? '').isNotEmpty;
        if (!weiter) {
          final ersterSchritt = zweiSchritte && !f.containsKey('_username');
          r
            ..headers.contentType = ContentType.html
            ..write(
              '<html><body><form method="post">'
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
}
