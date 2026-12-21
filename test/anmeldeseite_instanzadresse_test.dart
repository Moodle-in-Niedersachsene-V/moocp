// Die erste Anmeldung mit Passwort (E40): Die eingegebene Adresse, um Moodles
// feste Anmeldeadressen (`/login`, `/login/index.php`) am Ende bereinigt, ist
// die Instanzadresse. Geprüft wird genau eine Anfrage, `GET <Instanzadresse>/login/index.php`:
// kein Raten eines Ordners darüber, kein Weitergehen nach einem 404. Ist die
// Antwort keine Moodle-Anmeldeseite oder leitet sie auf eine andere Adresse
// um, hält die Anmeldung an, bevor das Passwort gesendet ist: Das Doppel zählt
// jeden POST mit dem Passwort. Ein gespeichertes Passwort geht nur an die
// gleiche Instanzadresse.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

/// Ein Moodle unter [basispfad] auf 127.0.0.1. Seine Anmeldeseite nennt in
/// `M.cfg` [wwwroot] (die App liest den Wert beim Anmelden mit Passwort nicht
/// mehr). Anfragen außerhalb des Basispfads bekommen 404; [stoerung] lässt
/// Anfragen unter einem Pfad mit 500 scheitern; [loginUmleitung] lässt die
/// Anmeldeseite umleiten, [loginTyp] und [loginText] ersetzen ihre Antwort.
class _Moodle {
  _Moodle(this.basispfad);
  final String basispfad;
  late final HttpServer server;
  String? wwwroot;
  String? stoerung;
  int? loginStatus;
  String? loginUmleitung;
  ContentType? loginTyp;
  String? loginText;

  /// `GET /pfad` jeder Anfrage.
  final angefragt = <String>[];

  /// POSTs mit dem Passwort: bleibt 0, wann immer die Anmeldung abgelehnt ist.
  var passwoerter = 0;

  /// Wohin der POST mit dem Passwort umleitet; null: wie Moodle bei Erfolg.
  String? postZiel;

  String get herkunft => 'http://127.0.0.1:${server.port}';

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    wwwroot = '$herkunft$basispfad';
    server.listen(_bedienen);
  }

  Future<void> _bedienen(HttpRequest req) async {
    final rumpf = await req.fold<List<int>>([], (a, b) => a..addAll(b));
    angefragt.add('${req.method} ${req.uri.path}');
    final r = req.response;
    var pfad = req.uri.path;
    if (stoerung != null && pfad.startsWith(stoerung!)) {
      r.statusCode = 500;
      r.write('Serverfehler');
      return r.close();
    }
    final innen = basispfad.isEmpty || pfad.startsWith('$basispfad/');
    if (innen) pfad = pfad.substring(basispfad.length);
    if (!innen || pfad != '/login/index.php' && pfad != '/my/') {
      r.statusCode = 404;
      r.write('nicht gefunden');
      return r.close();
    }
    if (pfad == '/my/') {
      r.headers.contentType = ContentType.html;
      r.write('<html>Dashboard</html>');
      return r.close();
    }
    if (req.method == 'POST') {
      if (String.fromCharCodes(rumpf).contains('password=geheim')) passwoerter++;
      return r.redirect(Uri.parse(postZiel ?? '$basispfad/login/index.php?testsession=1'), status: 303);
    }
    if (req.uri.queryParameters.containsKey('testsession')) {
      return r.redirect(Uri.parse('$basispfad/my/'), status: 303);
    }
    if (loginUmleitung != null) return r.redirect(Uri.parse(loginUmleitung!), status: 302);
    if (loginStatus != null) {
      r.statusCode = loginStatus!;
      r.write('Fehler $loginStatus');
      return r.close();
    }
    r.headers.contentType = loginTyp ?? ContentType.html;
    r.write(loginText ??
        '<html><script>M.cfg = {"wwwroot":"${wwwroot!.replaceAll('/', r'\/')}","sesskey":"abc"};</script>'
            '<form><input name="username"><input type="password" name="password">'
            '<input name="logintoken" value="t"></form></html>');
    return r.close();
  }
}

void main() {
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

  Future<MoodleZugang> anmelden(_Moodle m, String eingabe, {Protokoll? protokoll}) => MoodleZugang.fuerTest(
        protokoll ?? Protokoll(),
        Uri.parse('${m.herkunft}$eingabe'),
        benutzer: 'e.mustermann',
        passwort: 'geheim',
        anmeldeseitePruefen: true,
      );

  /// Wie [anmelden], mit einem Passwort aus dem Speicher, das zur
  /// Instanzadresse [gespeichert] gehört (anmeldedaten.dart): ein Pfad unter
  /// Schema, Rechner und Port des Doppels.
  Future<MoodleZugang> mitGespeichertem(_Moodle m, String eingabe, String gespeichert) => MoodleZugang.fuerTest(
        Protokoll(),
        Uri.parse('${m.herkunft}$eingabe'),
        benutzer: 'e.mustermann',
        passwort: 'geheim',
        anmeldeseitePruefen: true,
        erwarteteInstanzadresse: '${m.herkunft}$gespeichert',
      );

  Future<String> abgelehnt(_Moodle m, String eingabe, {Protokoll? protokoll}) async {
    try {
      await anmelden(m, eingabe, protokoll: protokoll);
    } on MoodleFehler catch (e) {
      expect(m.passwoerter, 0, reason: 'Das Passwort darf nicht gesendet sein.');
      return e.meldung;
    }
    fail('Die Anmeldung hätte scheitern müssen.');
  }

  group('die eingegebene Adresse ist die Instanzadresse', () {
    test('Moodle auf der Wurzel, als Wurzel eingegeben: wie bisher', () async {
      final m = await moodleUnter('');
      final z = await anmelden(m, '');
      expect(z.basis.toString(), m.herkunft);
      expect(m.passwoerter, 1);
    });

    test('Moodle im Ordner, mit und ohne „/“ am Ende: genau eine Anfrage für die Anmeldeseite', () async {
      final m = await moodleUnter('/schule');
      for (final e in ['/schule', '/schule/']) {
        final z = await anmelden(m, e);
        expect(z.basis.toString(), '${m.herkunft}/schule');
      }
      expect(m.angefragt.where((a) => a.startsWith('GET /schule/login')), hasLength(4)); // zweimal Seite, zweimal testsession
      expect(m.angefragt, isNot(contains('GET /login/index.php')));
    });

    test('/login und /login/index.php am Ende werden beim Anmelden abgeschnitten', () async {
      final m = await moodleUnter('/schule');
      for (final e in ['/schule/login', '/schule/login/', '/schule/login/index.php']) {
        final z = await anmelden(m, e);
        expect(z.basis.toString(), '${m.herkunft}/schule', reason: e);
      }
      expect(m.passwoerter, 3);
      expect(m.angefragt.first, 'GET /schule/login/index.php');
      final w = await moodleUnter('');
      for (final e in ['/login', '/login/index.php', '/']) {
        final z = await anmelden(w, e);
        expect(z.basis.toString(), w.herkunft, reason: e);
      }
      expect(w.passwoerter, 3);
    });

    test('nur einmal und nur am Ende: ein Ordner namens login bleibt Ordner', () async {
      final m = await moodleUnter('/login');
      final z = await anmelden(m, '/login/login');
      expect(z.basis.toString(), '${m.herkunft}/login');
      expect(m.angefragt.first, 'GET /login/login/index.php');
      final k = await moodleUnter('/login/kurs');
      expect((await anmelden(k, '/login/kurs')).basis.toString(), '${k.herkunft}/login/kurs');
    });

    test('M.cfg.wwwroot der Anmeldeseite wird nicht gelesen: weder fehlend noch abweichend ändert etwas', () async {
      final a = await moodleUnter('/schule')..wwwroot = 'https://anders.example/woanders';
      expect((await anmelden(a, '/schule')).basis.toString(), '${a.herkunft}/schule');
      final b = await moodleUnter('/schule')..loginText = '<form><input name="username"><input type="password" name="password"><input name="logintoken" value="t"></form>';
      expect((await anmelden(b, '/schule')).basis.toString(), '${b.herkunft}/schule');
    });

    test('Anfragen nach der Anmeldung tragen den Basispfad, das Protokoll nicht; keine Zeile „von Moodle bestätigt“', () async {
      final m = await moodleUnter('/schule');
      final p = Protokoll();
      await anmelden(m, '/schule/login', protokoll: p);
      expect(m.angefragt, contains('POST /schule/login/index.php'));
      final texte = p.eintraege.map((e) => e.text).toList();
      expect(texte, contains('POST /login/index.php → 303'));
      expect(texte.where((t) => t.contains('bestätigt')), isEmpty);
    });
  });

  group('abgelehnt, bevor das Passwort hinausgeht', () {
    test('kein Raten nach oben: 404 unter dem Ordner, auf der Wurzel ein Moodle', () async {
      final m = await moodleUnter('');
      final meldung = await abgelehnt(m, '/schule');
      expect(meldung, contains('antwortet kein Moodle'));
      expect(meldung, contains('wie Moodle sie im Browser zeigt'));
      expect(m.angefragt, ['GET /schule/login/index.php']);
    });

    test('eine Seite hinter dem Ordner ist kein Moodle-Ordner: genau eine Anfrage, keine darüber', () async {
      final m = await moodleUnter('/schule');
      expect(await abgelehnt(m, '/schule/my'), contains('antwortet kein Moodle'));
      expect(m.angefragt, ['GET /schule/my/login/index.php']);
    });

    test('nirgends ein Moodle', () async {
      final m = await moodleUnter('/woanders');
      expect(await abgelehnt(m, '/schule'), contains('antwortet kein Moodle'));
      expect(m.angefragt, ['GET /schule/login/index.php']);
    });

    test('ein Fehler unter dem Ordner führt nicht zu einem Moodle auf der Wurzel', () async {
      final m = await moodleUnter('')..stoerung = '/schule/';
      expect(await abgelehnt(m, '/schule'), contains('antwortet gerade nicht richtig (Status 500)'));
      expect(m.angefragt, ['GET /schule/login/index.php']);
    });

    test('Serverfehler und 429: eigene Meldung mit Statusnummer, kein Passwort', () async {
      for (final status in [429, 500, 503]) {
        final m = await moodleUnter('/schule')..loginStatus = status;
        final p = Protokoll();
        final meldung = await abgelehnt(m, '/schule', protokoll: p);
        expect(
          meldung,
          'Moodle antwortet gerade nicht richtig (Status $status). Später noch einmal versuchen; die Adresse ist vermutlich in Ordnung.',
          reason: 'Status $status',
        );
        expect(meldung, isNot(contains('antwortet kein Moodle')), reason: 'Status $status');
        expect(m.angefragt, ['GET /schule/login/index.php'], reason: 'Status $status');
        expect(p.eintraege.map((e) => e.text).join('\n'), contains('Status $status'), reason: 'Status $status');
      }
    });

    test('andere Nicht-200-Status (404, 410) melden weiter „antwortet kein Moodle“ mit Status im Protokoll', () async {
      for (final status in [404, 410]) {
        final m = await moodleUnter('/schule')..loginStatus = status;
        final p = Protokoll();
        expect(await abgelehnt(m, '/schule', protokoll: p), contains('antwortet kein Moodle'), reason: 'Status $status');
        expect(p.eintraege.map((e) => e.text).join('\n'), contains('(Status $status)'), reason: 'Status $status');
      }
    });

    test('Status 200, aber keine Anmeldeseite: kein Formular, kein SSO; oder kein HTML', () async {
      final a = await moodleUnter('/schule')..loginText = '<html>Willkommen auf der Seite der Schule.</html>';
      expect(await abgelehnt(a, '/schule'), contains('antwortet kein Moodle'));
      final b = await moodleUnter('/schule')
        ..loginTyp = ContentType.json
        ..loginText = '{"form":"username password logintoken"}';
      final p = Protokoll();
      expect(await abgelehnt(b, '/schule', protokoll: p), contains('antwortet kein Moodle'));
      final texte = p.eintraege.map((e) => e.text).join('\n');
      expect(texte, contains('(kein HTML)'));
      expect(texte, isNot(contains('(Status 200)')));
    });

    test('Weiterleitung auf einen anderen Rechner, Port oder ein anderes Schema: eigene Meldung, kein Passwort', () async {
      for (final ziel in [
        // Dieselbe Anmeldeseite unter anderem Rechner, Port oder Schema ist die
        // kanonische Adresse der Instanz, kein Anbieter (Anmeldeseite.ausUmleitung).
        'https://www.moodle.schule.example/schule/login/index.php',
        'http://127.0.0.1:1/schule/login/index.php',
        'https://127.0.0.1/schule/login/index.php',
        '/anderswo/login/index.php',
      ]) {
        final m = await moodleUnter('/schule')..loginUmleitung = ziel;
        final meldung = await abgelehnt(m, '/schule');
        expect(meldung, contains('leitet auf eine andere Adresse um'), reason: ziel);
        expect(meldung, contains('wie Moodle sie im Browser zeigt'), reason: ziel);
        expect(m.angefragt, ['GET /schule/login/index.php'], reason: 'Dem Ziel wird nicht gefolgt: $ziel');
      }
    });

    test('Weiterleitung zu einem Anbieter: wie bisher der Hinweis auf den Browser-Knopf', () async {
      final m = await moodleUnter('/schule')..loginUmleitung = 'https://sso.schule.example/oauth2/authorize?x=1';
      final meldung = await abgelehnt(m, '/schule');
      expect(meldung, contains('Browser-Knopf'));
      expect(m.angefragt, ['GET /schule/login/index.php']);
    });

    test('Benutzerkennung und Punktsegmente in der Eingabe: abgelehnt, bevor etwas hinausgeht', () async {
      final z = MoodleZugang(Protokoll());
      for (final e in [
        'https://e.mustermann@moodle.schule.example',
        'https://@moodle.schule.example',
        'https://moodle.schule.example/schule/../',
        'https://moodle.schule.example/%2e%2e',
        'https://moodle.schule.example/schule/../login',
      ]) {
        await expectLater(z.anmelden(e, 'e.mustermann', 'geheim'),
            throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'meldung', contains('ungültig'))),
            reason: e);
      }
    });

    test('Eine Wurzel-Instanz und eine Unterordner-Instanz auf demselben Rechner bleiben getrennt', () async {
      final w = await moodleUnter('');
      expect(await abgelehnt(w, '/schule'), contains('antwortet kein Moodle'));
      final s = await moodleUnter('/schule');
      // Die Wurzel desselben Rechners antwortet nicht für /schule und umgekehrt.
      expect((await anmelden(s, '/schule')).instanz!.basispfad, '/schule');
      expect((await anmelden(w, '')).instanz!.basispfad, '');
      expect(s.angefragt, isNot(contains('GET /login/index.php')));
    });
  });

  group('gespeichertes Passwort nur an die gleiche Instanzadresse (E40)', () {
    Future<String> nichtGesendet(_Moodle m, String eingabe, String gespeichert) async {
      try {
        await mitGespeichertem(m, eingabe, gespeichert);
      } on MoodleAnmeldungAbgelehnt {
        fail('Kein Fehlversuch: Das Passwort darf gar nicht hinausgehen.');
      } on MoodleFehler catch (e) {
        expect(m.passwoerter, 0, reason: 'Das Passwort darf nicht gesendet sein.');
        return e.meldung;
      }
      fail('Die Anmeldung hätte scheitern müssen.');
    }

    test('gleiche Instanzadresse: gesendet, an der Wurzel und unter /schule', () async {
      final wurzel = await moodleUnter('');
      await mitGespeichertem(wurzel, '', '');
      expect(wurzel.passwoerter, 1);
      final schule = await moodleUnter('/schule');
      final z = await mitGespeichertem(schule, '/schule', '/schule');
      expect(schule.passwoerter, 1);
      expect(z.instanz!.basispfad, '/schule');
    });

    test('mit /login/index.php eingegeben, zu /schule gespeichert: nach dem Bereinigen gleich, gesendet', () async {
      final schule = await moodleUnter('/schule');
      await mitGespeichertem(schule, '/schule/login/index.php', '/schule');
      expect(schule.passwoerter, 1);
    });

    test('eine tiefere Eingabe ist nicht gleich: zu /schule gespeichert, /schule/kurs eingegeben', () async {
      final m = await moodleUnter('/schule/kurs');
      expect(await nichtGesendet(m, '/schule/kurs', '/schule'), contains('gespeicherte Passwort'));
    });

    test('zu /schule gespeichert, eingegeben die Wurzel (und umgekehrt): nicht gesendet', () async {
      final wurzel = await moodleUnter('');
      expect(await nichtGesendet(wurzel, '', '/schule'), contains('gespeicherte Passwort'));
      final schule = await moodleUnter('/schule');
      expect(await nichtGesendet(schule, '/schule', ''), contains('gespeicherte Passwort'));
    });

    test('/schule und /schule2 teilen das Passwort nicht', () async {
      final schule = await moodleUnter('/schule');
      expect(await nichtGesendet(schule, '/schule', '/schule2'), contains('gespeicherte Passwort'));
      final schule2 = await moodleUnter('/schule2');
      expect(await nichtGesendet(schule2, '/schule2', '/schule'), contains('gespeicherte Passwort'));
    });

    test('zu einem anderen Port gespeichert: nicht gesendet', () async {
      final m = await moodleUnter('/schule');
      try {
        await MoodleZugang.fuerTest(
          Protokoll(),
          Uri.parse('${m.herkunft}/schule'),
          benutzer: 'e.mustermann',
          passwort: 'geheim',
          anmeldeseitePruefen: true,
          erwarteteInstanzadresse: 'http://127.0.0.1:${m.server.port + 1}/schule',
        );
        fail('Die Anmeldung hätte scheitern müssen.');
      } on MoodleFehler catch (e) {
        expect(e, isNot(isA<MoodleAnmeldungAbgelehnt>()));
        expect(m.passwoerter, 0);
      }
    });

    test('eine nicht lesbare gespeicherte Instanzadresse: anmelden bricht ab, bevor etwas hinausgeht', () async {
      final z = MoodleZugang(Protokoll());
      for (final b in ['unsinn', 'http://moodle.schule.example/schule', 'https://moodle.schule.example/a/../b']) {
        await expectLater(
          z.anmelden('https://moodle.schule.example/schule', 'e.mustermann', 'geheim', erwarteteInstanzadresse: b),
          throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Meldung', contains('gespeicherte Passwort'))),
          reason: b,
        );
      }
      expect(z.angemeldet, isFalse);
    });
  });

  group('Umleitung nach dem Passwort aus der Instanz hinaus (E7)', () {
    test('ist ein Fehlversuch wie ein abgelehntes Passwort: Das Passwort ist schon gesendet', () async {
      for (final basispfad in ['', '/schule']) {
        final m = await moodleUnter(basispfad);
        for (final ziel in [
          'https://fremd.example/login/index.php?testsession=1',
          '${m.herkunft}/schule2/login/index.php?testsession=1',
          'http://127.0.0.1:1$basispfad/login/index.php?testsession=1',
        ]) {
          m.postZiel = ziel;
          final vorher = m.passwoerter;
          await expectLater(anmelden(m, basispfad), throwsA(isA<MoodleAnmeldungAbgelehnt>()), reason: '$basispfad $ziel');
          expect(m.passwoerter, vorher + 1, reason: 'Das Passwort ist gesendet.');
        }
      }
    });
  });
}
