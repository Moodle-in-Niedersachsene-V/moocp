// Jede Anfrage an Moodle wird geprüft (Sperrliste vor Positivliste) und mit
// einer Zeile ins Protokoll geschrieben (A4): erlaubt mit Methode, Pfad, Query
// (ohne sesskey) und Status; gesperrt mit den Namen der Parameter, nie ihren
// Werten. Das gilt für jede Anfrage gleich, auch für den Download einer
// Sicherungsdatei, der einen eigenen Weg über die Leitung nimmt.
//
// Die Tests halten die Zeilen Wort für Wort fest, gegen ein Moodle-Doppel auf
// 127.0.0.1: Wer die Prüfung oder die Form der Zeilen umbaut, darf an keiner
// ändern. Dazu die Entscheidungen selbst: Was nicht angefragt werden darf,
// erreicht den Server nie.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sperrliste.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';

/// Ein Moodle, das Anmeldung, ein paar erlaubte Seiten und einen Download kann
/// und alles Angefragte mitschreibt.
class _Moodle {
  _Moodle(this.basispfad);

  /// Der Basispfad, unter dem das Doppel antwortet (E40); außerhalb 404.
  final String basispfad;
  late final HttpServer server;
  late final Uri basis;

  /// Schema, Rechner und Port, ohne Basispfad.
  String get herkunft => 'http://127.0.0.1:${server.port}';

  /// Jede Anfrage, die den Server erreicht hat: `GET /pfad?query` als
  /// Moodle-Pfad, ohne Basispfad; eine außerhalb als `GET außerhalb /…`.
  final angefragt = <String>[];
  var eingeloggt = false;
  var abbrechen = false;

  // Die Antwort auf den Download.
  var downloadStatus = 200;
  var downloadTyp = 'application/octet-stream';
  var downloadBytes = List<int>.filled(2048, 7);

  /// How the download is framed: `length` with Content-Length, `chunked`
  /// without it in chunks, `chunkedCut` in chunks but closed before the end
  /// mark, `untilClose` with neither, ended by closing the connection.
  var downloadFraming = 'length';

  /// Der Location-Kopf, roh, mit dem `/start/x/datei.php` einmal umleitet;
  /// danach und unter jedem anderen Pfad unter `/start/` liefert es eine Datei.
  String? downloadOrt;
  var umgeleitet = false;

  /// Der Location-Kopf, roh, mit dem ein POST auf modedit.php antwortet.
  String? postOrt;

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}$basispfad');
    server.listen(_bedienen);
  }

  Future<void> _bedienen(HttpRequest req) async {
    await req.drain<void>();
    final adresse = moodleAdresseVon(req, basispfad);
    angefragt.add(adresse == null ? '${req.method} außerhalb ${req.uri}' : '${req.method} $adresse');
    final r = req.response;
    final q = req.uri.queryParameters;
    final b = basispfad;

    Future<void> html(String text, {int status = 200}) {
      r
        ..statusCode = status
        ..headers.contentType = ContentType.html
        ..write(text);
      return r.close();
    }

    Future<void> json(String text) {
      r
        ..headers.contentType = ContentType.json
        ..write(text);
      return r.close();
    }

    switch (adresse?.split('?').first) {
      case '/login/index.php':
        if (req.method == 'POST') return r.redirect(Uri.parse('$b/login/index.php?testsession=1'), status: 303);
        if (q.containsKey('testsession')) {
          eingeloggt = true;
          return r.redirect(Uri.parse('$b/my/'), status: 303);
        }
        return html(
          eingeloggt
              ? '<html>Sie sind bereits angemeldet. {"sesskey":"abc123","userId":3}</html>'
              : '<html><input name="logintoken" value="t"></html>',
        );
      case '/course/modedit.php':
        if (req.method == 'POST' && postOrt != null) {
          r.statusCode = 303;
          r.headers.set('location', postOrt!);
          return r.close();
        }
        if (abbrechen) {
          final socket = await r.detachSocket(writeHeaders: false);
          socket.destroy();
          return;
        }
        if (q['update'] == '35') {
          // Ein Schutzdienst verlangt seine Prüfung.
          r.headers
            ..set('cf-mitigated', 'challenge')
            ..set('cf-ray', 'r1-FRA');
          return html('<html>Just a moment...</html>', status: 403);
        }
        if (q['update'] == '36') {
          // Ein Schutzdienst weist ab, ohne Ray-ID.
          r.headers.set('server', 'cloudflare');
          return html('<html>Blocked</html>', status: 403);
        }
        return html('<html>Kurs 12 {"sesskey":"abc123"}</html>');
      case '/course/view.php':
        if (q['id'] == '13') return r.redirect(Uri.parse('$b/user/profile.php?id=5'), status: 302);
        // Umleitungen aus der Instanz hinaus und auf gesperrte Ziele, als
        // ganze Adresse (E40).
        if (q['id'] == '14') return r.redirect(Uri.parse('$herkunft/course/view.php?id=12'), status: 302);
        if (q['id'] == '15') return r.redirect(Uri.parse('$herkunft${b}2/course/view.php?id=12'), status: 302);
        if (q['id'] == '16') return r.redirect(Uri.parse('$herkunft$b/pluginfile.php/1/user/icon/boost/f1'), status: 302);
        if (q['id'] == '17') return r.redirect(Uri.parse('$herkunft$b/grade/report/grader/index.php?id=12'), status: 302);
        if (q['id'] == '18') {
          r.statusCode = 302;
          r.headers.set('location', '$herkunft$b/%2e%2e/course/view.php?id=12');
          return r.close();
        }
        return html('<html>Kurs</html>');
      case '/mod/book/move.php':
        return html('<html>Buch</html>');
      case '/lib/ajax/service.php':
        return json('[{"error":false,"data":{"ok":1}}]');
      case '/repository/repository_ajax.php':
        return json('{"id":1}');
      case '/pluginfile.php/55/user/backup/1/download.mbz':
        if (downloadFraming == 'chunkedCut' || downloadFraming == 'untilClose') {
          final cut = downloadFraming == 'chunkedCut';
          final socket = await r.detachSocket(writeHeaders: false);
          socket.add('HTTP/1.1 200 OK\r\ncontent-type: $downloadTyp\r\n'
                  '${cut ? 'transfer-encoding: chunked' : 'connection: close'}\r\n\r\n${cut ? '400\r\n' : ''}'
              .codeUnits);
          socket.add(cut ? downloadBytes.sublist(0, 1024) : downloadBytes);
          await socket.flush();
          await socket.close();
          socket.destroy();
          return;
        }
        if (downloadFraming == 'chunked') {
          // Without a content length dart:io sends the body in chunks.
          r
            ..statusCode = downloadStatus
            ..headers.contentType = ContentType.parse(downloadTyp)
            ..add(downloadBytes);
          return r.close();
        }
        r
          ..statusCode = downloadStatus
          ..headers.contentType = ContentType.parse(downloadTyp)
          ..contentLength = downloadBytes.length
          ..add(downloadBytes);
        return r.close();
    }
    if (adresse != null && adresse.startsWith('/start/')) {
      if (adresse == '/start/x/datei.php?a=1' && downloadOrt != null && !umgeleitet) {
        umgeleitet = true;
        r.statusCode = 302;
        r.headers.set('location', downloadOrt!);
        return r.close();
      }
      r
        ..headers.contentType = ContentType.binary
        ..contentLength = 3
        ..add([1, 2, 3]);
      return r.close();
    }
    return html('<html>nichts</html>', status: 404);
  }
}

/// Ein Plugin, das nur unter `/start/` lesen darf, wie ein Plugin mit einer
/// Zusatzadresse; die Sperrliste gilt davor.
class _Plugin extends Aufrufer {
  @override
  String? gesperrtDurch(Uri uri) => sperrregel(uri);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      methode == 'GET' && uri.path.startsWith('/start/');

  @override
  String sperrzeile(String methode, Uri uri, String regel) => 'Plugin gesperrt: $methode ${uri.path}';

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) => 'Plugin abgelehnt: $methode ${uri.path}';

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) => 'Plugin: $methode ${uri.path}';
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _tests(basispfad));
  }
}

void _tests(String basispfad) {
  late _Moodle moodle;
  late Protokoll protokoll;
  late MoodleZugang zugang;
  late Directory ordner;

  /// Das Protokoll, wie es dasteht: Art und Text jeder Zeile.
  List<String> zeilen() => [for (final e in protokoll.eintraege) '${e.art.name}: ${e.text}'];

  setUp(() async {
    moodle = _Moodle(basispfad);
    await moodle.starten();
    protokoll = Protokoll();
    zugang = await MoodleZugang.fuerTest(protokoll, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
    await zugang.sesskey();
    protokoll.leeren();
    moodle.angefragt.clear();
    ordner = await Directory.systemTemp.createTemp('moocp_zugang_protokoll');
  });

  tearDown(() async {
    await moodle.server.close(force: true);
    await ordner.delete(recursive: true);
  });

  test('Transportabbruch nach POST empfiehlt keine blinde Wiederholung', () async {
    moodle.abbrechen = true;
    await expectLater(zugang.senden('/course/modedit.php', const [
      MapEntry('course', '12'), MapEntry('modulename', 'page'),
      MapEntry('_qf__mod_page_mod_form', '1'), MapEntry('sesskey', 'abc123'),
    ]), throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'Ausgang', contains('Ausgang unklar'))));
    expect(zeilen().join(), contains('Phase'));
    expect(zeilen().join(), isNot(contains('abc123')));
  });

  test('Anmeldung: Methode, Pfad und Status; Art schreiben für das Formular, die Query der Anmeldeseite bleibt unlesbar', () async {
    moodle.eingeloggt = false;
    final eigenes = Protokoll();
    await MoodleZugang.fuerTest(eigenes, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
    expect(
      [
        for (final e in eigenes.eintraege)
          if (e.art == Art.moodle || e.art == Art.schreiben) '${e.art.name}: ${e.text}',
      ],
      [
        'moodle: GET /login/index.php → 200',
        'schreiben: POST /login/index.php → 303',
        'moodle: GET /login/index.php?… → 303',
      ],
    );
    expect(eigenes.eintraege.map((e) => e.text).join('\n'), isNot(contains('geheim')));
  });

  group('erlaubte Anfragen', () {
    test('Lesen: Methode, Pfad, Query und Status', () async {
      await zugang.lesen('/course/modedit.php?update=34');
      expect(zeilen(), ['moodle: GET /course/modedit.php?update=34 → 200']);
    });

    test('ein GET mit sesskey ist eine Aktion; der sesskey steht nie im Protokoll', () async {
      await zugang.aufrufen('/mod/book/move.php?id=5&chapterid=7&up=1&sesskey=abc123');
      expect(zeilen(), ['schreiben: GET /mod/book/move.php?id=5&chapterid=7&up=1&sesskey=… → 200']);
    });

    test('ein lesender Dienst ist Art moodle, ein schreibender Art schreiben', () async {
      await zugang.dienst('core_courseformat_get_state', {'courseid': 12});
      await zugang.dienst('mod_board_delete_note', {'id': 5});
      expect(zeilen(), [
        'moodle: POST /lib/ajax/service.php?sesskey=…&info=core_courseformat_get_state → 200',
        'schreiben: POST /lib/ajax/service.php?sesskey=…&info=mod_board_delete_note → 200',
      ]);
    });

    test('ein Upload nennt den Dateinamen in Klammern', () async {
      await zugang.hochladen(
        '/repository/repository_ajax.php?action=upload',
        [const MapEntry('itemid', '1')],
        Anhang('repo_upload_file', 'bild.png', [1, 2, 3], 'image/png'),
      );
      expect(zeilen(), ['schreiben: POST /repository/repository_ajax.php?action=upload (bild.png) → 200']);
    });

    test('große Nutzlast: die Zeile nennt Dauer sowie gesendete und empfangene Byte, nur als Zahlen (#89)', () async {
      await zugang.hochladen(
        '/repository/repository_ajax.php?action=upload',
        [const MapEntry('itemid', '1')],
        Anhang('repo_upload_file', 'gross.png', List<int>.filled(150 * 1024, 9), 'image/png'),
      );
      expect(
        zeilen().single,
        matches(r'^schreiben: POST /repository/repository_ajax\.php\?action=upload \(gross\.png\) → 200 \(\d+ ms, gesendet 15\d{4} Byte, empfangen \d+ Byte\)$'),
      );
    });

    test('ein Schutzdienst: die Zeile nennt Prüfung oder Abweisung und, wenn da, die Ray-ID', () async {
      await expectLater(zugang.lesen('/course/modedit.php?update=35'), throwsA(isA<SchutzPruefung>()));
      await expectLater(zugang.lesen('/course/modedit.php?update=36'), throwsA(isA<SchutzPruefung>()));
      expect(zeilen(), [
        'moodle: GET /course/modedit.php?update=35 → 403 (Schutzdienst: Prüfung verlangt, Ray-ID r1-FRA)',
        'moodle: GET /course/modedit.php?update=36 → 403 (Schutzdienst: abgewiesen)',
      ]);
    });

    test('Moodle nicht erreichbar: nur der Pfad, ohne Query, als Fehler', () async {
      await moodle.server.close(force: true);
      await expectLater(zugang.lesen('/course/modedit.php?update=34'), throwsA(isA<MoodleNichtErreichbar>()));
      expect(zeilen(), hasLength(1));
      expect(zeilen().single, matches(r'^fehler: GET /course/modedit\.php: Verbindung abgebrochen \(SocketException\) \(Schicht: Verbindung nicht aufgebaut \(Netz oder Moodle-Server\); Phase Verbindung, \d+ ms, gesendet 0 Byte, empfangen 0 Byte\)$'));
    });
  });

  group('gesperrte Anfragen erreichen den Server nie', () {
    test('Sperrliste: Name der Parameter statt Werte, Regel in der Zeile, Meldung an die KI', () async {
      Object? fehler;
      try {
        await zugang.lesen('/user/index.php?id=2&studentid=45');
      } catch (e) {
        fehler = e;
      }
      expect(zeilen(), [
        r'gesperrt: Datenschutz-Sperre: GET /user/index.php?id=…&studentid=… (Regel [?&]studentid=)',
      ]);
      expect(
        (fehler! as MoodleFehler).meldung,
        'Gesperrt (Datenschutz): /user/index.php zeigt personenbezogene Daten -- Bewertungen, '
        'Abgaben, Versuche, Profile oder Protokolle. Die App liest sie grundsätzlich nicht. '
        'Dem Nutzer sagen, dass dieser Teil der Aufgabe offen bleibt, oder -- falls die '
        r'Adresse harmlos ist -- dass die Sperre zu weit ist (Regel [?&]studentid=).',
      );
      expect(moodle.angefragt, isEmpty);
    });

    test('nicht auf der Positivliste: GET nennt die Namen der Parameter', () async {
      Object? fehler;
      try {
        await zugang.lesen('/gibt/es/nicht.php?x=1&y=2');
      } catch (e) {
        fehler = e;
      }
      expect(zeilen(), ['gesperrt: Gesperrt: GET /gibt/es/nicht.php?x=…&y=…']);
      expect(
        (fehler! as MoodleFehler).meldung,
        'Gesperrt: GET /gibt/es/nicht.php steht nicht auf der Positivliste dieses Servers '
        '(oder die Werte passen nicht zu dem, was dort erlaubt ist).',
      );
      expect(moodle.angefragt, isEmpty);
    });

    test('nicht auf der Positivliste: ein Formular nennt die Namen der Felder, nie die Werte', () async {
      await expectLater(
        zugang.senden('/gibt/es/nicht.php', [const MapEntry('a', 'geheim'), const MapEntry('b', '2')]),
        throwsA(isA<MoodleFehler>()),
      );
      expect(zeilen(), ['gesperrt: Gesperrt: POST /gibt/es/nicht.php (Felder: a, b)']);
      expect(moodle.angefragt, isEmpty);
    });

    test('Wiederherstellen und Gruppen: zusätzlich die Form der Werte, nie die Werte', () async {
      final felder = [
        const MapEntry('zzz', 'abc'),
        const MapEntry('n', '12'),
        const MapEntry('m', 'a1!'),
        const MapEntry('leer', ''),
        MapEntry('h', 'a' * 32),
      ];
      await expectLater(zugang.senden('/backup/restore.php', felder), throwsA(isA<MoodleFehler>()));
      await expectLater(zugang.senden('/group/assign.php', felder), throwsA(isA<MoodleFehler>()));
      const form = ' (Felder: zzz, n, m, leer, h)'
          ' (Wertformen: zzz=Text(3), n=Zahl(2), m=gemischt(3), leer=leer(0), h=Hex32(32))';
      expect(zeilen(), [
        'gesperrt: Gesperrt: POST /backup/restore.php$form',
        'gesperrt: Gesperrt: POST /group/assign.php$form',
      ]);
      expect(moodle.angefragt, isEmpty);
    });

    test('ein Umleitungsziel wird wie jede Anfrage geprüft', () async {
      await expectLater(zugang.lesen('/course/view.php?id=13'), throwsA(isA<MoodleFehler>()));
      expect(zeilen(), [
        'moodle: GET /course/view.php?id=13 → 302',
        r'gesperrt: Datenschutz-Sperre: GET /user/profile.php?id=… (Regel /user/(view|profile|index|files|editadvanced)\.php)',
      ]);
      expect(moodle.angefragt, ['GET /course/view.php?id=13']);
    });

    test('ein fremder Rechner: Meldung, kein Eintrag, keine Anfrage', () async {
      Object? fehler;
      try {
        await zugang.lesen('https://fremd.example/course/view.php?id=12');
      } catch (e) {
        fehler = e;
      }
      expect((fehler! as MoodleFehler).meldung, 'Gesperrt: fremder Rechner oder kein https (fremd.example).');
      expect(zeilen(), isEmpty);
      expect(moodle.angefragt, isEmpty);
    });
  });

  group('Download einer Sicherungsdatei', () {
    const pfad = '/pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1';
    File ziel() => File(p.join(ordner.path, 'sicherung.mbz'));
    File teil() => File('${ziel().path}.teil');

    test('geladen: dieselbe Zeile wie bei jeder Anfrage, Art moodle, die Datei liegt da', () async {
      final bytes = await zugang.herunterladen(pfad, ziel());
      expect(bytes, 2048);
      expect(zeilen(), ['moodle: GET /pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1 → 200']);
      expect(await ziel().readAsBytes(), moodle.downloadBytes);
      expect(teil().existsSync(), isFalse);
      expect(moodle.angefragt, ['GET $pfad']);
    });

    test('in chunks without an announced size: the whole file is stored', () async {
      moodle.downloadFraming = 'chunked';
      final bytes = await zugang.herunterladen(pfad, ziel());
      expect(bytes, 2048);
      expect(await ziel().readAsBytes(), moodle.downloadBytes);
      expect(teil().existsSync(), isFalse);
    });

    test('in chunks, but cut off before the end mark: reported as a broken connection, nothing is stored', () async {
      moodle.downloadFraming = 'chunkedCut';
      await expectLater(zugang.herunterladen(pfad, ziel()), throwsA(isA<MoodleNichtErreichbar>()));
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('neither an announced size nor chunks: still refused, nothing is stored', () async {
      moodle.downloadFraming = 'untilClose';
      Object? fehler;
      try {
        await zugang.herunterladen(pfad, ziel());
      } catch (e) {
        fehler = e;
      }
      expect((fehler! as MoodleFehler).meldung, 'Moodle nennt die Größe der Datei nicht; nicht übernommen.');
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('eine andere Antwort als 200: Zeile mit Status, Meldung, nichts bleibt liegen', () async {
      moodle.downloadStatus = 404;
      Object? fehler;
      try {
        await zugang.herunterladen(pfad, ziel());
      } catch (e) {
        fehler = e;
      }
      expect((fehler! as MoodleFehler).meldung, 'Download abgelehnt (HTTP 404).');
      expect(zeilen(), ['moodle: GET /pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1 → 404']);
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('eine Seite statt einer Datei: Meldung, nichts bleibt liegen', () async {
      moodle.downloadTyp = 'text/html';
      Object? fehler;
      try {
        await zugang.herunterladen(pfad, ziel());
      } catch (e) {
        fehler = e;
      }
      expect(
        (fehler! as MoodleFehler).meldung,
        'Download liefert eine Seite statt einer Datei (Anmeldung abgelaufen?).',
      );
      expect(zeilen(), ['moodle: GET /pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1 → 200']);
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('über der Grenze: Zeile mit Status, DownloadZuGross, nichts bleibt liegen', () async {
      await expectLater(zugang.herunterladen(pfad, ziel(), maxBytes: 100), throwsA(isA<DownloadZuGross>()));
      expect(zeilen(), ['moodle: GET /pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1 → 200']);
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('eine vorhandene Zieldatei wird nie überschrieben, und es geht keine Anfrage hinaus', () async {
      await ziel().writeAsString('alt');
      Object? fehler;
      try {
        await zugang.herunterladen(pfad, ziel());
      } catch (e) {
        fehler = e;
      }
      expect((fehler! as MoodleFehler).meldung, 'Zieldatei existiert schon; nichts überschrieben.');
      expect(await ziel().readAsString(), 'alt');
      expect(zeilen(), isEmpty);
      expect(moodle.angefragt, isEmpty);
    });

    test('Moodle nicht erreichbar: nur der Pfad, als Fehler, nichts bleibt liegen', () async {
      await moodle.server.close(force: true);
      await expectLater(zugang.herunterladen(pfad, ziel()), throwsA(isA<MoodleNichtErreichbar>()));
      expect(zeilen(), ['fehler: GET /pluginfile.php/55/user/backup/1/download.mbz: nicht erreichbar']);
      expect(ziel().existsSync(), isFalse);
      expect(teil().existsSync(), isFalse);
    });

    test('a file that cannot be stored is not reported as a broken connection, and no path is named', () async {
      final fehltOrdner = p.join(ordner.path, 'fehlt');
      final ziel = File(p.join(fehltOrdner, 'sicherung.mbz'));
      Object? fehler;
      try {
        await zugang.herunterladen(pfad, ziel);
      } catch (e) {
        fehler = e;
      }
      expect(fehler, isA<DownloadNotSaved>());
      expect(fehler, isNot(isA<MoodleNichtErreichbar>()));
      final meldung = (fehler! as MoodleFehler).meldung;
      expect(meldung, startsWith('Die Datei ließ sich nicht speichern ('));
      expect(meldung, contains('An Moodle oder der Verbindung liegt es nicht'));
      expect(meldung, isNot(contains(ordner.path)));
      expect(meldung, isNot(contains('sicherung.mbz')));
      expect(zeilen(), [
        'moodle: GET /pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1 → 200',
        matches(r'^fehler: GET /pluginfile\.php/55/user/backup/1/download\.mbz: Datei nicht gespeichert \(\w+Exception\)$'),
      ]);
      expect(Directory(fehltOrdner).existsSync(), isFalse);
    });

    test('die Sperrliste gilt auch hier: Zeile wie bei jeder Anfrage, kein Eintrag im Ziel, keine Anfrage', () async {
      Object? fehler;
      try {
        await zugang.herunterladen('/pluginfile.php/55/user/private/x.mbz?forcedownload=1', ziel());
      } catch (e) {
        fehler = e;
      }
      expect(
        (fehler! as MoodleFehler).meldung,
        startsWith('Gesperrt (Datenschutz): /pluginfile.php/55/user/private/x.mbz zeigt personenbezogene Daten'),
      );
      expect(zeilen(), [
        r'gesperrt: Datenschutz-Sperre: GET /pluginfile.php/55/user/private/x.mbz?forcedownload=… (Regel ^/pluginfile\.php/\d+/user/)',
      ]);
      expect(ziel().existsSync(), isFalse);
      expect(moodle.angefragt, isEmpty);
    });

    test('die Positivliste gilt auch hier: Zeile wie bei jeder Anfrage, keine Anfrage', () async {
      Object? fehler;
      try {
        await zugang.herunterladen('/gibt/es/nicht.php?forcedownload=1', ziel());
      } catch (e) {
        fehler = e;
      }
      expect(
        (fehler! as MoodleFehler).meldung,
        'Gesperrt: GET /gibt/es/nicht.php steht nicht auf der Positivliste dieses Servers '
        '(oder die Werte passen nicht zu dem, was dort erlaubt ist).',
      );
      expect(zeilen(), ['gesperrt: Gesperrt: GET /gibt/es/nicht.php?forcedownload=…']);
      expect(ziel().existsSync(), isFalse);
      expect(moodle.angefragt, isEmpty);
    });

    test('ein fremder Rechner: Meldung, kein Eintrag, keine Anfrage', () async {
      Object? fehler;
      try {
        await zugang.herunterladen('https://fremd.example$pfad', ziel());
      } catch (e) {
        fehler = e;
      }
      expect((fehler! as MoodleFehler).meldung, 'Gesperrt: fremder Rechner oder kein https (fremd.example).');
      expect(zeilen(), isEmpty);
      expect(moodle.angefragt, isEmpty);
    });
  });

  group('absolute Adressen durch den Zugang (E40)', () {
    /// Die Instanzadresse des Doppels als Text, mit Basispfad.
    String w() => '${moodle.basis}';

    Future<String> gesperrt(Future<Object?> anfrage) async {
      try {
        await anfrage;
      } on AnfrageGesperrt catch (e) {
        return e.meldung;
      }
      fail('Die Anfrage hätte gesperrt sein müssen.');
    }

    test('eine eigene absolute Adresse: wie der Moodle-Pfad, das Protokoll nennt ihn ohne Basispfad', () async {
      await zugang.lesen('${w()}/course/view.php?id=12');
      expect(zeilen(), ['moodle: GET /course/view.php?id=12 → 200']);
      expect(moodle.angefragt, ['GET /course/view.php?id=12']);
    });

    test('Sperrliste: Profilbilder und Dateien unter user/ und Bewertungen bleiben gesperrt, auch als Download', () async {
      for (final a in [
        '/pluginfile.php/1/user/icon/boost/f1',
        '/pluginfile.php/1/user/private/datei.pdf',
        '/grade/report/grader/index.php?id=12',
        '/grade/report/user/index.php?id=12',
      ]) {
        expect(await gesperrt(zugang.lesen('${w()}$a')), contains('Datenschutz'), reason: a);
      }
      expect(
        await gesperrt(zugang.herunterladen('${w()}/pluginfile.php/1/user/private/datei.pdf', File(p.join(ordner.path, 'x')))),
        contains('Datenschutz'),
      );
      expect(zeilen(), everyElement(startsWith('gesperrt: Datenschutz-Sperre: GET /')));
      if (basispfad.isNotEmpty) expect(zeilen().join('\n'), isNot(contains(basispfad)), reason: 'A4: Moodle-Pfade');
      expect(moodle.angefragt, isEmpty);
    });

    test('doppelter Basispfad: /schule/schule/… ist nicht /schule/…, nichts geht hinaus', () async {
      for (final a in ['${w()}/schule/course/view.php?id=12', '/schule/course/view.php?id=12']) {
        expect(await gesperrt(zugang.lesen(a)), contains('nicht auf der Positivliste'), reason: a);
      }
      expect(moodle.angefragt, isEmpty);
    });

    test('außerhalb der Instanzadresse: anderer Ordner, Port, Schema, Benutzerkennung, Pfad nicht in Normalform', () async {
      final h = moodle.herkunft;
      final port = moodle.server.port;
      for (final a in [
        if (basispfad.isNotEmpty) '$h/course/view.php?id=12',
        '$h${basispfad}2/course/view.php?id=12',
        'http://127.0.0.1:${port + 1}$basispfad/course/view.php?id=12',
        'https://127.0.0.1:$port$basispfad/course/view.php?id=12',
        'http://e.mustermann@127.0.0.1:$port$basispfad/course/view.php?id=12',
        '${w()}/%2e%2e/course/view.php?id=12',
        '${w()}/%252e%252e/course/view.php?id=12',
        '${w()}/a/../course/view.php?id=12',
        '${w()}//course/view.php?id=12',
        '${w()}/course%2Fview.php?id=12',
      ]) {
        expect(await gesperrt(zugang.lesen(a)), contains('außerhalb dieser Moodle-Instanz'), reason: a);
      }
      expect(zeilen(), isEmpty);
      expect(moodle.angefragt, isEmpty);
    });

    test('Umleitungen: ein Ziel außerhalb oder auf der Sperrliste wird nie gefragt', () async {
      for (final id in [if (basispfad.isNotEmpty) '14', '15', '16', '17', '18']) {
        moodle.angefragt.clear();
        await expectLater(zugang.lesen('/course/view.php?id=$id'), throwsA(isA<AnfrageGesperrt>()), reason: id);
        expect(moodle.angefragt, ['GET /course/view.php?id=$id'], reason: id);
      }
    });

    test('nach einem POST: eine Umleitung aus der Instanz wird nicht verfolgt, Ausgang offen (MoodleFehler, nicht AnfrageGesperrt)', () async {
      final h = moodle.herkunft;
      for (final ort in [
        'https://fremd.example/course/view.php?id=12',
        '//fremd.example/course/view.php?id=12',
        '$h${basispfad}2/course/view.php?id=12',
        '$h$basispfad/%2e%2e/course/view.php?id=12',
        if (basispfad.isNotEmpty) '/course/view.php?id=12',
      ]) {
        moodle
          ..postOrt = ort
          ..angefragt.clear();
        // Das Formular hat Moodle erreicht; senden selbst wirft nicht.
        final r = await zugang.senden('/course/modedit.php', const [
          MapEntry('course', '12'), MapEntry('modulename', 'page'),
          MapEntry('_qf__mod_page_mod_form', '1'), MapEntry('sesskey', 'abc123'),
        ]);
        expect(moodle.angefragt, ['POST /course/modedit.php'], reason: ort);
        // Wer das Ziel wissen will, bekommt einen gewöhnlichen Fehler: Ein
        // AnfrageGesperrt hieße „Moodle hat nichts gesehen“, und
        // formular_schreiben verwürfe den Vorgang (E37).
        Object? fehler;
        try {
          zugang.umleitungsziel(r);
        } catch (e) {
          fehler = e;
        }
        expect(fehler, isA<MoodleFehler>().having((e) => e, 'Art', isNot(isA<AnfrageGesperrt>())), reason: ort);
        expect((fehler! as MoodleFehler).meldung, contains('nicht gefolgt'), reason: ort);
        expect(moodle.angefragt, ['POST /course/modedit.php'], reason: ort);
      }
    });
  });

  group('Download mit Umleitungen (Plugin, umleitungenFolgen)', () {
    var n = 0;
    Future<int> laden() => zugang.herunterladenAls(
      _Plugin(),
      Uri.parse('/start/x/datei.php?a=1'),
      File(p.join(ordner.path, 'datei${n++}')),
      groesseNoetig: false,
      umleitungenFolgen: true,
    );

    // Location-Kopf, roh -> der Moodle-Pfad der zweiten Anfrage, null: gesperrt,
    // ohne zweite Anfrage.
    final faelle = <String, String? Function(String herkunft)>{
      '?x': (_) => '/start/x/datei.php?x',
      '#f': (_) => '/start/x/datei.php?a=1',
      'datei.pdf': (_) => '/start/x/datei.pdf',
      '../x': (_) => null,
      './datei.pdf': (_) => null,
      'absolut eigen': (_) => '/start/y.pdf',
      'ab der Wurzel mit Basispfad': (_) => '/start/y.pdf',
      'absolut fremd': (_) => null,
      '//fremd/x': (_) => null,
      if (basispfad.isNotEmpty) 'ab der Wurzel ohne Basispfad': (_) => null,
      if (basispfad.isNotEmpty) 'doppelter Basispfad': (_) => null,
    };
    String ort(String fall, String h) => switch (fall) {
      'absolut eigen' => '$h$basispfad/start/y.pdf',
      'ab der Wurzel mit Basispfad' => '$basispfad/start/y.pdf',
      'absolut fremd' => 'https://fremd.example/x',
      '//fremd/x' => '//fremd.example/x',
      'ab der Wurzel ohne Basispfad' => '/start/y.pdf',
      'doppelter Basispfad' => '$h$basispfad$basispfad/start/y.pdf',
      _ => fall,
    };

    for (final fall in faelle.keys) {
      test('Ziel $fall', () async {
        final erwartet = faelle[fall]!(moodle.herkunft);
        moodle.downloadOrt = ort(fall, moodle.herkunft);
        if (erwartet == null) {
          await expectLater(laden(), throwsA(isA<AnfrageGesperrt>()));
          expect(moodle.angefragt, ['GET /start/x/datei.php?a=1']);
        } else {
          expect(await laden(), 3);
          expect(moodle.angefragt, ['GET /start/x/datei.php?a=1', 'GET $erwartet']);
        }
        expect(moodle.angefragt.join('\n'), isNot(contains('außerhalb')));
        // Beim doppelten Basispfad ist /schule/… der Moodle-Pfad selbst.
        if (basispfad.isNotEmpty && fall != 'doppelter Basispfad') {
          expect(zeilen().join('\n'), isNot(contains(basispfad)), reason: 'A4: Moodle-Pfade');
        }
      });
    }
  });
}
