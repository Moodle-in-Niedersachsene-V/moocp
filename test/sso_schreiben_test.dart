// Schreiben unter SSO (E41, E37): Läuft die Sitzung ab, bevor ein Werkzeug
// schreibt, wiederholt keiner der Schreibwege das Formular. Moodle ist ein
// lokales Doppel auf 127.0.0.1 mit vorgestellter Zeit.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/fake_anmelde_browser.dart';
import 'hilfen/fake_zeit.dart';

void main() {
  late HttpServer server;
  late Uri basis;
  late MoodleZugang zugang;
  late FakeZeit zeit;
  late Directory arbeitsordner;
  late Directory vorgangsordner;
  late Freigaben freigaben;
  late Protokoll protokoll;
  var sitzung = 'gut';
  final anfragen = <String>[];

  const sesskey = 'sk23';
  String html(String body) =>
      '<html><body><script>M.cfg = {"sesskey":"$sesskey","userId":42,"courseId":12,"contextid":"55"};</script>$body</body></html>';
  const formular = '''<form class="mform" method="post" action="/course/modedit.php">
<input type="hidden" name="sesskey" value="sk23">
<input type="hidden" name="modulename" value="page">
<input type="hidden" name="_qf__mod_page_mod_form" value="1">
<input type="hidden" name="course" value="12">
<input type="hidden" name="update" value="101">
<div id="fitem_id_name" class="mb-3 row fitem"><div class="col-md-9 felement" data-fieldtype="text"><input type="text" name="name" id="id_name" value="ZZ Seite"></div></div>
<div id="fitem_id_intro" class="mb-3 row fitem"><div class="col-md-9 felement" data-fieldtype="editor"><textarea name="page[text]"><p>ZZ Text</p></textarea><input type="hidden" name="page[itemid]" value="777"></div></div>
</form>''';

  setUp(() async {
    sitzung = 'gut';
    anfragen.clear();
    zeit = FakeZeit();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      await utf8.decodeStream(req);
      anfragen.add('${req.method} ${req.uri.path}');
      final drin = (req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '').contains('MoodleSessionx=$sitzung');
      final r = req.response;
      void umleiten(String ziel) => r
        ..statusCode = 303
        ..headers.set(HttpHeaders.locationHeader, ziel);
      if (req.uri.path == '/login/index.php') {
        r.headers.contentType = ContentType.html;
        r.write(drin
            ? '<html><body>Sie sind bereits angemeldet.<script>M.cfg = {"wwwroot":"$basis","sesskey":"$sesskey","userId":42};</script></body></html>'
            : '<html><input name="logintoken" value="t"><script>M.cfg = {"sesskey":"gast","userId":0};</script></html>');
      } else if (!drin) {
        umleiten('/login/index.php');
      } else if (req.uri.path == '/course/modedit.php' && req.method == 'POST') {
        // Die Sitzung ist beim Speichern schon weg: Moodle schickt zur Anmeldung.
        umleiten('/login/index.php');
      } else if (req.uri.path == '/course/modedit.php') {
        r.headers.contentType = ContentType.html;
        r.write(html(formular));
      } else if (req.uri.path == '/lib/ajax/service.php') {
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode([{'error': false, 'data': {
          'section': [{'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [101]}],
          'cm': [{'id': 101, 'module': 'page', 'name': 'ZZ Seite', 'visible': 0, 'sectionid': 1}],
        }}]));
      } else {
        r.headers.contentType = ContentType.html;
        r.write(html('<p>Kurs</p>'));
      }
      await r.close();
    });
    arbeitsordner = Directory.systemTemp.createTempSync('sso-schreiben-');
    vorgangsordner = Directory.systemTemp.createTempSync('sso-vorgaenge-');
    protokoll = Protokoll();
    freigaben = Freigaben(protokoll);
    zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, basis, schreibvorgaengeOrdner: vorgangsordner.path)
      ..timerFabrik = zeit.fabrik;
    await zugang.ssoAnmeldenFuerTest(
      starter: FakeAnmeldeStarter(
        cookies: {'MoodleSessionx': 'gut'},
        skript: (b) => b.navigiere('$basis/my/'),
      ),
    );
  });

  tearDown(() async {
    zugang.abmelden(stillschweigend: true);
    await server.close(force: true);
    arbeitsordner.deleteSync(recursive: true);
    vorgangsordner.deleteSync(recursive: true);
  });

  test('aendern: Sitzung beim Speichern abgelaufen -> genau ein POST, klare SSO-Meldung, kein Warten', () async {
    final hinweise = <String>[];
    zugang.ssoAbgelaufenHinweis = (g, e) {
      hinweise.add(g);
      return e;
    };
    await formularLesen(zugang, Formularziel.aktivitaet(101), arbeitsordner.path);
    final datei = File(p.join(arbeitsordner.path, 'cm-101', 'page.html'));
    datei.writeAsStringSync('${datei.readAsStringSync()}<p>ZZ Zusatz</p>');
    final ergebnis = aendern(zugang, freigaben, ordner: 'cm-101', arbeitsordner: arbeitsordner.path);
    for (var i = 0; i < 200 && freigaben.aktuell == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    freigaben.entscheiden(true);
    Object? fehler;
    String? bericht;
    try {
      bericht = await ergebnis;
    } catch (e) {
      fehler = e;
    }
    expect(anfragen.where((a) => a == 'POST /course/modedit.php'), hasLength(1), reason: 'nie wiederholt');
    expect(fehler, isA<SsoSitzungAbgelaufen>(), reason: 'Bericht: $bericht');
    expect(zeit.gestellt, isNot(contains(const Duration(minutes: 5))), reason: 'hier wartet nichts');
    expect(hinweise, hasLength(1));
  });
}
