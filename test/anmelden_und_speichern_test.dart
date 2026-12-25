// Ein Fehlversuch speichert nie etwas (E7, E40), in einem Zug geprüft: eine
// echte Anmeldung über MoodleZugang gegen ein Test-Doppel auf 127.0.0.1,
// dahinter anmeldenUndSpeichern wie in main.dart, danach der Speicher. Der
// Zugang kommt über dieselbe Naht wie in den übrigen Tests
// (MoodleZugang.fuerTest); die https-Pflicht von anmelden bleibt unberührt.
// Darum hat das Doppel eine http-Instanzadresse, zu der nie ein lesbares
// Passwort gespeichert würde: Der Test prüft nur, dass nach einem Fehlversuch
// gar nichts gespeichert wird. Die Gegenprobe zeigt, dass derselbe Weg nach
// einer gelungenen Anmeldung speichert, der Test also einen Fehler im Ablauf
// sähe. Was bei Erfolg gespeichert wird, prüft anmeldedaten_test.dart.
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/profil_sitzungen.dart' show Instanz, ProfilSitzungen;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ein Moodle unter [basispfad] auf 127.0.0.1, das nur das Passwort
/// `richtig` annimmt. Ein falsches beantwortet es wie Moodle mit der
/// Anmeldeseite ohne `testsession`.
class _Moodle {
  _Moodle(this.basispfad);
  final String basispfad;
  late final HttpServer server;

  /// POSTs mit einem Passwort, gleich welchem.
  var passwoerter = 0;
  bool sitzungAbgelaufen = false;
  String? cfgErsatz;

  /// Wohin `testsession` umleitet; null: wie Moodle auf die Startseite.
  String? nachTestsession;

  /// Wohin der POST mit dem richtigen Passwort umleitet; null: wie Moodle
  /// auf `testsession`.
  String? nachPost;

  String get rechner => 'http://127.0.0.1:${server.port}';

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_bedienen);
  }

  Future<void> _bedienen(HttpRequest req) async {
    final rumpf = String.fromCharCodes(await req.fold<List<int>>([], (a, b) => a..addAll(b)));
    final r = req.response;
    final pfad = req.uri.path;
    if (!pfad.startsWith('$basispfad/')) {
      r.statusCode = 404;
      return r.close();
    }
    final innen = pfad.substring(basispfad.length);
    if (innen == '/course/modedit.php') {
      if (sitzungAbgelaufen) return r.redirect(Uri.parse('$basispfad/login/index.php'), status: 303);
      r.headers.contentType = ContentType.html;
      r.write('<html>Kurs</html>');
      return r.close();
    }
    if (innen == '/my/') {
      r.headers.contentType = ContentType.html;
      r.write('<html>Dashboard</html>');
      return r.close();
    }
    if (innen != '/login/index.php') {
      r.statusCode = 404;
      return r.close();
    }
    if (req.method == 'POST') {
      passwoerter++;
      if (!rumpf.contains('password=richtig')) return r.redirect(Uri.parse('$basispfad/login/index.php'), status: 303);
      sitzungAbgelaufen = false;
      r.statusCode = 303;
      r.headers.set('location', nachPost ?? '$basispfad/login/index.php?testsession=1');
      return r.close();
    }
    if (req.uri.queryParameters.containsKey('testsession')) {
      // Uri.parse würde „%2e%2e“ nicht stören, aber eine ungültige Adresse
      // ablehnen: der Kopf geht roh hinaus.
      r.statusCode = 303;
      r.headers.set('location', nachTestsession ?? '$basispfad/my/');
      return r.close();
    }
    final wwwroot = '$rechner$basispfad'.replaceAll('/', r'\/');
    r.headers.contentType = ContentType.html;
    final cfg = cfgErsatz ?? '<script>M.cfg = {"wwwroot":"$wwwroot","sesskey":"abc"};</script>';
    r.write('<html>$cfg'
        '<form><input name="username"><input type="password" name="password">'
        '<input name="logintoken" value="t"></form></html>');
    return r.close();
  }
}

void main() {
  setUp(() {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
  });

  final offen = <_Moodle>[];
  tearDown(() async {
    for (final m in offen) {
      await m.server.close(force: true);
    }
    offen.clear();
  });

  Future<_Moodle> moodleUnter(String basispfad) async {
    final m = _Moodle(basispfad);
    await m.starten();
    offen.add(m);
    return m;
  }

  Future<Map<String, Object?>> stand() async {
    final p = await SharedPreferences.getInstance();
    return {
      'instanzadresse': p.getString('anmeldung.instanzadresse'),
      'benutzer': p.getString('anmeldung.instanzbenutzer'),
      'passwort': await const FlutterSecureStorage().read(key: 'anmeldung.passwort'),
    };
  }

  /// Wie main.dart: anmelden über ProfilSitzungen und den Zugang gegen das
  /// Test-Doppel, mit Haken speichern.
  Future<void> versuch(_Moodle m, String adresse, String passwort, {String? erwartet, bool erreichbar = true}) async {
    final basis = Uri.parse('${m.rechner}${m.basispfad}');
    if (!erreichbar) await m.server.close(force: true);
    final profil = Profil(kennung: Profil.standardKennung, name: 'Moodle', adresse: adresse, port: 47811, mcpName: 'moodle');
    final einstellungen = _EinstellungenOhneDatei(profile: [profil]);
    final protokoll = Protokoll();
    Object? geworfen;
    final moodle = _DoppelZugang(
      protokoll,
      (a, b, pw, instanzadresse) async {
        try {
          final z = await MoodleZugang.fuerTest(
            Protokoll(),
            basis,
            benutzer: b,
            passwort: pw,
            anmeldeseiteVorPruefen: true,
            erwarteteInstanzadresse: erwartet,
          );
          return z.instanz;
        } catch (e) {
          geworfen = e;
          rethrow;
        }
      },
    );
    final freigaben = Freigaben(protokoll);
    final instanz = Instanz(moodle, freigaben, McpDienst(einstellungen, moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil));
    final s = ProfilSitzungen(einstellungen: einstellungen, protokoll: protokoll, instanzen: [instanz]);
    addTearDown(s.dispose);
    await s.merkenAendern(true);
    s.adresseGeaendert(adresse);
    s.benutzerGeaendert('e.mustermann');
    s.passwortGeaendert(passwort);
    await s.anmelden();
    if (geworfen != null) throw geworfen!;
  }

  for (final (name, basispfad, adresse) in [
    ('an der Wurzel', '', 'https://moodle.schule.example'),
    ('unter /schule', '/schule', 'https://moodle.schule.example/schule'),
  ]) {
    /// Die drei Arten, an denen eine Anmeldung scheitert: Moodle lehnt das
    /// Passwort ab, die Instanzadresse des Profils ist eine andere als die
    /// gespeicherte,
    /// Moodle ist nicht erreichbar.
    Future<void> alleFehlversuche(Future<void> Function(String grund) danach) async {
      final m = await moodleUnter(basispfad);
      await expectLater(versuch(m, adresse, 'falsch'), throwsA(isA<MoodleAnmeldungAbgelehnt>()));
      expect(m.passwoerter, 1, reason: 'Das Passwort ist angekommen und abgelehnt.');
      await danach('Passwort abgelehnt');

      final andere = basispfad.isEmpty ? '/schule' : '';
      await expectLater(versuch(m, adresse, 'richtig', erwartet: '${m.rechner}$andere'),
          throwsA(isA<MoodleFehler>().having((e) => e is MoodleAnmeldungAbgelehnt, 'abgelehnt', false)));
      expect(m.passwoerter, 1, reason: 'Bei anderer Instanzadresse geht das Passwort nicht hinaus.');
      await danach('andere Instanzadresse');

      await expectLater(versuch(m, adresse, 'richtig', erreichbar: false), throwsA(isA<MoodleFehler>()));
      await danach('nicht erreichbar');
    }

    test('$name: ein echter Fehlversuch über den Zugang speichert nichts', () async {
      await alleFehlversuche((grund) async {
        expect(await stand(), {'instanzadresse': null, 'benutzer': null, 'passwort': null}, reason: grund);
      });
    });

    test('$name: ein echter Fehlversuch über den Zugang ersetzt nichts', () async {
      await Anmeldedaten.speichern('e.mustermann', 'alt',
          kennung: Profil.standardKennung, adresse: adresse, instanzadresse: adresse);
      final vorher = await stand();
      expect(vorher['instanzadresse'], adresse);
      await alleFehlversuche((grund) async {
        expect(await stand(), vorher, reason: grund);
        expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'alt', reason: grund);
      });
    });

    test('$name: stille Neuanmeldung sendet das gespeicherte Passwort an die gleiche Instanzadresse, ohne M.cfg zu lesen', () async {
      final m = await moodleUnter(basispfad);
      await Anmeldedaten.speichern('e.mustermann', 'richtig', adresse: adresse, instanzadresse: adresse);
      final daten = await Anmeldedaten.laden(adresse: adresse);
      final basis = '${m.rechner}$basispfad';
      final z = await MoodleZugang.fuerTest(
        Protokoll(), Uri.parse(basis),
        benutzer: daten.benutzer!, passwort: daten.passwort!,
        anmeldeseiteVorPruefen: true, erwarteteInstanzadresse: basis,
      );
      const kurs = '/course/modedit.php?update=34';
      m.sitzungAbgelaufen = true;
      // Die Anmeldeseite nennt eine andere wwwroot oder gar keine: ohne
      // Bedeutung, die Instanzadresse ist die des Profils.
      m.cfgErsatz = '<script>M.cfg = {"wwwroot":"${m.rechner}${basispfad.isEmpty ? '/schule' : ''}"};</script>';
      expect((await z.lesen(kurs)).text, contains('Kurs'));
      expect(m.passwoerter, 2);
      m.sitzungAbgelaufen = true;
      m.cfgErsatz = '';
      expect((await z.lesen(kurs)).text, contains('Kurs'));
      expect(m.passwoerter, 3);
      expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'richtig');
    });

  }

  group('Umleitung nach testsession aus der Instanz hinaus oder ungültig (E7)', () {
    for (final (name, basispfad, adresse) in [
      ('an der Wurzel', '', 'https://moodle.schule.example'),
      ('unter /schule', '/schule', 'https://moodle.schule.example/schule'),
    ]) {
      List<String> ziele(_Moodle m) => [
            'https://fremd.example/my/',
            // Neben dem Basispfad; an der Wurzel gehört /schule2 zur Instanz.
            if (basispfad.isNotEmpty) '${m.rechner}/schule2/my/',
            'http://127.0.0.1:1$basispfad/my/',
            '$basispfad/%2e%2e/admin/',
            '$basispfad/..;/admin/',
          ];

      test('$name: der Zugang meldet einen Fehlversuch, das Passwort ist gesendet', () async {
        final m = await moodleUnter(basispfad);
        for (final ziel in ziele(m)) {
          m.nachTestsession = ziel;
          final vorher = m.passwoerter;
          await expectLater(
            MoodleZugang.fuerTest(Protokoll(), Uri.parse('${m.rechner}$basispfad'),
                benutzer: 'e.mustermann', passwort: 'richtig', anmeldeseiteVorPruefen: true),
            throwsA(isA<MoodleAnmeldungAbgelehnt>()),
            reason: ziel,
          );
          expect(m.passwoerter, vorher + 1, reason: ziel);
        }
      });

      test('$name: beim Start mit gespeicherten Zugangsdaten wird das Passwort verworfen', () async {
        final m = await moodleUnter(basispfad);
        for (final ziel in ziele(m)) {
          await Anmeldedaten.speichern('e.mustermann', 'richtig', kennung: 'p', adresse: adresse, instanzadresse: adresse);
          expect((await Anmeldedaten.laden(kennung: 'p', adresse: adresse)).passwort, 'richtig');
          m.nachTestsession = ziel;
          final gesendet = <String>[];
          Instanz instanz(String kennung, {bool doppel = false}) {
            final protokoll = Protokoll();
            final freigaben = Freigaben(protokoll);
            final moodle = doppel
                ? _DoppelZugang(
                    protokoll,
                    (a, benutzer, passwort, instanzadresse) async {
                      gesendet.add('$passwort|$instanzadresse');
                      final z = await MoodleZugang.fuerTest(
                        Protokoll(),
                        Uri.parse('${m.rechner}$basispfad'),
                        benutzer: benutzer,
                        passwort: passwort,
                        anmeldeseiteVorPruefen: true,
                      );
                      return z.instanz;
                    },
                  )
                : MoodleZugang(protokoll);
            final profil = Profil(kennung: kennung, name: kennung, adresse: adresse, port: 47811, mcpName: kennung);
            return Instanz(moodle, freigaben, McpDienst(_EinstellungenOhneDatei(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil));
          }

          final s = ProfilSitzungen(
            einstellungen: _EinstellungenOhneDatei(),
            protokoll: Protokoll(),
            instanzen: [instanz('sichtbar'), instanz('p', doppel: true)],
          );
          await s.startAnmeldung();
          s.dispose();
          expect(gesendet, ['richtig|$adresse'], reason: ziel);
          final danach = await Anmeldedaten.laden(kennung: 'p', adresse: adresse);
          expect(danach.passwort, isNull, reason: 'verworfen: $ziel');
          expect(danach.merken, isTrue, reason: 'Haken und Benutzername bleiben: $ziel');
        }
      });
    }
  });

}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei({super.profile});
  @override
  Future<void> speichern() async {}
}

class _DoppelZugang extends MoodleZugang {
  _DoppelZugang(super.protokoll, this._anmelden);
  final Future<Instanzadresse?> Function(String adresse, String benutzer, String passwort, String? instanzadresse) _anmelden;
  Instanzadresse? _instanz;

  @override
  Instanzadresse? get instanz => _instanz;

  @override
  Future<void> anmelden(String adresse, String benutzer, String passwort, {String? erwarteteInstanzadresse}) async {
    _instanz = await _anmelden(adresse, benutzer, passwort, erwarteteInstanzadresse);
  }
}
