// Die erste Anmeldung bestätigt die wwwroot (E40): von der eingegebenen
// Adresse bis zur Wurzel des Rechners, weiter nur nach einem 404, und der Wert
// aus M.cfg.wwwroot gilt nur, wenn Schema, Rechner und Port zur Eingabe passen
// und der eingegebene Pfad gleich ihrem Basispfad ist oder darunter liegt.
// Alles andere hält an, bevor das Passwort gesendet ist: Das Doppel zählt jeden
// POST mit dem Passwort.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

/// Ein Moodle unter [basispfad] auf 127.0.0.1. Seine Anmeldeseite nennt
/// [wwwroot] (null: kein M.cfg; [kaputt]: M.cfg ohne lesbare wwwroot;
/// [cfg]: ein ganz eigener Skriptteil). Anfragen außerhalb des Basispfads
/// bekommen [fremdStatus] (sonst 404); [pathInfo] beantwortet
/// `<basis>/login/index.php/…` wie PHP mit PATH_INFO.
class _Moodle {
  _Moodle(this.basispfad);
  final String basispfad;
  late final HttpServer server;
  String? wwwroot;
  bool kaputt = false;
  String? cfg;
  bool pathInfo = false;
  int fremdStatus = 404;

  /// Anfragen unter diesem Pfad scheitern mit 500, wie bei einer gestörten
  /// Instanz.
  String? stoerung;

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
    if (pathInfo && innen && pfad.startsWith('/login/index.php/')) pfad = '/login/index.php';
    if (!innen || pfad != '/login/index.php' && pfad != '/my/') {
      r.statusCode = innen ? 404 : fremdStatus;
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
    final cfg = this.cfg ?? (wwwroot == null
        ? ''
        : kaputt
            ? '<script>M.cfg = {"sesskey":"abc"};</script>'
            : '<script>M.cfg = {"wwwroot":"${wwwroot!.replaceAll('/', r'\/')}","sesskey":"abc"};</script>');
    r.headers.contentType = ContentType.html;
    r.write('<html>$cfg<form><input name="logintoken" value="t"></form></html>');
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

  Future<MoodleZugang> anmelden(_Moodle m, String eingabe, {bool basispfad = true}) => MoodleZugang.fuerTest(
        Protokoll(),
        Uri.parse('${m.herkunft}$eingabe'),
        benutzer: 'e.mustermann',
        passwort: 'geheim',
        wwwrootErmitteln: true,
        basispfadErlauben: basispfad,
      );

  /// Wie [anmelden], mit einem Passwort aus dem Speicher, das zur
  /// Instanzadresse [gespeichert] gehört (anmeldedaten.dart): ein Pfad unter
  /// Schema, Rechner und Port des Doppels.
  Future<MoodleZugang> mitGespeichertem(_Moodle m, String eingabe, String gespeichert) => MoodleZugang.fuerTest(
        Protokoll(),
        Uri.parse('${m.herkunft}$eingabe'),
        benutzer: 'e.mustermann',
        passwort: 'geheim',
        wwwrootErmitteln: true,
        erwarteteInstanzadresse: '${m.herkunft}$gespeichert',
      );

  Future<String> abgelehnt(_Moodle m, String eingabe, {bool basispfad = true}) async {
    try {
      await anmelden(m, eingabe, basispfad: basispfad);
    } on MoodleFehler catch (e) {
      expect(m.passwoerter, 0, reason: 'Das Passwort darf nicht gesendet sein.');
      return e.meldung;
    }
    fail('Die Anmeldung hätte scheitern müssen.');
  }

  group('gefunden', () {
    test('Moodle auf der Wurzel, als Wurzel eingegeben: wie bisher', () async {
      final m = await moodleUnter('');
      final z = await anmelden(m, '');
      expect(z.basis.toString(), m.herkunft);
      expect(m.passwoerter, 1);
    });

    test('Moodle im Ordner, mit und ohne „/“ am Ende', () async {
      final m = await moodleUnter('/schule');
      for (final e in ['/schule', '/schule/']) {
        final z = await anmelden(m, e);
        expect(z.basis.toString(), '${m.herkunft}/schule');
      }
      expect(m.angefragt, isNot(contains('GET /login/index.php')));
    });

    test('mit /login oder einer Seite dahinter eingegeben: der Ordner darüber wird gefunden', () async {
      final m = await moodleUnter('/schule');
      final z = await anmelden(m, '/schule/my');
      expect(z.basis.toString(), '${m.herkunft}/schule');
      expect(m.angefragt.where((a) => a.startsWith('GET')).take(2),
          ['GET /schule/my/login/index.php', 'GET /schule/login/index.php']);
    });

    test('PATH_INFO-Antwort unter der wwwroot wird unter der wwwroot noch einmal gelesen', () async {
      final m = await moodleUnter('/schule')..pathInfo = true;
      final z = await anmelden(m, '/schule/login/index.php');
      expect(z.basis.toString(), '${m.herkunft}/schule');
      expect(m.angefragt, contains('GET /schule/login/index.php'));
    });

    test('Anfragen nach der Anmeldung tragen den Basispfad, das Protokoll nicht', () async {
      final m = await moodleUnter('/schule');
      final p = Protokoll();
      await MoodleZugang.fuerTest(p, Uri.parse('${m.herkunft}/schule'),
          benutzer: 'e.mustermann', passwort: 'geheim', wwwrootErmitteln: true);
      expect(m.angefragt, contains('POST /schule/login/index.php'));
      expect(p.eintraege.map((e) => e.text), contains('POST /login/index.php → 303'));
    });
  });

  group('abgelehnt, bevor das Passwort hinausgeht', () {
    test('anderer Rechner in M.cfg', () async {
      final m = await moodleUnter('/schule')..wwwroot = 'http://moodle.schule.example/schule';
      expect(await abgelehnt(m, '/schule'), contains('andere als die eingegebene'));
    });

    test('anderer Port in M.cfg', () async {
      final m = await moodleUnter('/schule');
      m.wwwroot = 'http://127.0.0.1:${m.server.port + 1}/schule';
      expect(await abgelehnt(m, '/schule'), contains('andere als die eingegebene'));
    });

    test('https in M.cfg bei http-Eingabe (und umgekehrt)', () async {
      final m = await moodleUnter('/schule');
      m.wwwroot = 'https://127.0.0.1:${m.server.port}/schule';
      expect(await abgelehnt(m, '/schule'), contains('andere als die eingegebene'));
      final z = MoodleZugang(Protokoll());
      await expectLater(z.anmelden('http://moodle.schule.example/schule', 'e.mustermann', 'geheim'),
          throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('https://'))));
    });

    test('Präfix: /schule2 gemeldet für /schule, /schule gemeldet für /schule2', () async {
      final a = await moodleUnter('/schule')..pathInfo = true;
      a.wwwroot = '${a.herkunft}/schule2';
      expect(await abgelehnt(a, '/schule'), contains('andere als die eingegebene'));
      final b = await moodleUnter('/schule2');
      b.wwwroot = '${b.herkunft}/schule';
      expect(await abgelehnt(b, '/schule2'), contains('andere als die eingegebene'));
    });

    test('eine tiefere wwwroot als die Eingabe', () async {
      final w = await moodleUnter('');
      w.wwwroot = '${w.herkunft}/schule/unter';
      expect(await abgelehnt(w, '/schule'), contains('andere als die eingegebene'));
    });

    test('M.cfg fehlt', () async {
      final m = await moodleUnter('/schule')..wwwroot = null;
      expect(await abgelehnt(m, '/schule'), contains('keine Moodle-Anmeldeseite'));
    });

    test('M.cfg ohne lesbare wwwroot', () async {
      final m = await moodleUnter('/schule')..kaputt = true;
      expect(await abgelehnt(m, '/schule'), contains('keine Moodle-Anmeldeseite'));
    });

    test('ein Fehler unter dem Ordner führt nicht zu einem Moodle auf der Wurzel', () async {
      // Die Wurzel antwortet wie ein Moodle; /schule/… ist gestört (500), nicht weg.
      final m = await moodleUnter('')..stoerung = '/schule/';
      expect(await abgelehnt(m, '/schule'), contains('keine Moodle-Anmeldeseite'));
      expect(m.angefragt, ['GET /schule/login/index.php']);
    });

    test('nirgends ein Moodle: 404 bis zur Wurzel', () async {
      final m = await moodleUnter('/woanders');
      expect(await abgelehnt(m, '/schule'), contains('antwortet kein Moodle'));
      expect(m.angefragt, ['GET /schule/login/index.php', 'GET /login/index.php']);
    });

    test('mehrdeutig: zwei M.cfg-Blöcke oder ein zweites "wwwroot" (wwwrootIn)', () async {
      for (final teil in [
        '<script>M.cfg = {"wwwroot":"WURZEL"};</script><script>M.cfg = {"wwwroot":"WURZEL"};</script>',
        '<script>M.cfg = {"wwwroot":"WURZEL"}; var x = {"wwwroot":"WURZEL"};</script>',
        '<script>M.cfg = {"wwwroot":"WURZEL","wwwroot":"WURZEL"};</script>',
      ]) {
        final m = await moodleUnter('/schule');
        m.cfg = teil.replaceAll('WURZEL', '${m.herkunft}/schule');
        expect(await abgelehnt(m, '/schule'), contains('keine Moodle-Anmeldeseite'), reason: teil);
      }
    });

    test('Punktsegmente im Wert aus M.cfg: abgelehnt, nicht aufgelöst', () async {
      for (final w in ['/schule/../schule', '/schule/./', '/a/..', '/schule/%2e%2e']) {
        final m = await moodleUnter('/schule');
        m.wwwroot = '${m.herkunft}$w';
        expect(await abgelehnt(m, '/schule'), contains('keine Moodle-Anmeldeseite'), reason: w);
      }
    });

    test('Benutzerkennung und Punktsegmente in der Eingabe: abgelehnt, bevor etwas hinausgeht', () async {
      final z = MoodleZugang(Protokoll());
      for (final e in [
        'https://e.mustermann@moodle.schule.example',
        'https://@moodle.schule.example',
        'https://moodle.schule.example/schule/../',
        'https://moodle.schule.example/%2e%2e',
      ]) {
        await expectLater(z.anmelden(e, 'e.mustermann', 'geheim'),
            throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'meldung', contains('ungültig'))),
            reason: e);
      }
    });
  });

  group('gespeichertes Passwort nur an die gespeicherte Instanzadresse (E40)', () {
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

    test('Moodle bestätigt genau die gespeicherte Instanzadresse: gesendet, an der Wurzel und unter /schule', () async {
      final wurzel = await moodleUnter('');
      await mitGespeichertem(wurzel, '', '');
      expect(wurzel.passwoerter, 1);
      final schule = await moodleUnter('/schule');
      final z = await mitGespeichertem(schule, '/schule/login/index.php', '/schule');
      expect(schule.passwoerter, 1);
      expect(z.instanz!.basispfad, '/schule');
    });

    test('zu /schule gespeichert, Moodle bestätigt die Wurzel (Ordner fehlt): nicht gesendet', () async {
      final m = await moodleUnter('');
      expect(await nichtGesendet(m, '/schule', '/schule'), contains('gespeicherte Passwort'));
    });

    test('zur Wurzel gespeichert, Moodle bestätigt /schule: nicht gesendet', () async {
      final m = await moodleUnter('/schule');
      expect(await nichtGesendet(m, '/schule', ''), contains('gespeicherte Passwort'));
    });

    test('zu /schule2 gespeichert, Moodle bestätigt /schule (und umgekehrt): nicht gesendet', () async {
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
          wwwrootErmitteln: true,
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

  group('noch kein Basispfad bei der Anmeldung (wie anmelden)', () {
    test('Moodle im Ordner: abgelehnt, bevor das Passwort hinausgeht, kein Fehlversuch', () async {
      final m = await moodleUnter('/schule');
      final meldung = await abgelehnt(m, '/schule', basispfad: false);
      expect(meldung, contains('Unterordner'));
      expect(m.angefragt.where((a) => a.startsWith('POST')), isEmpty);
    });

    test('Moodle auf der Wurzel: unverändert, auch mit /login in der Eingabe', () async {
      final m = await moodleUnter('');
      for (final e in ['', '/', '/login/index.php']) {
        final z = await anmelden(m, e, basispfad: false);
        expect(z.basis.toString(), m.herkunft, reason: e);
      }
      expect(m.passwoerter, 3);
    });

    test('eingegebener Ordner ohne Moodle (404), auf der Wurzel ein Moodle: dort angemeldet', () async {
      final m = await moodleUnter('');
      final z = await anmelden(m, '/schule', basispfad: false);
      expect(z.basis.toString(), m.herkunft);
      expect(m.angefragt.take(2), ['GET /schule/login/index.php', 'GET /login/index.php']);
    });
  });
}
