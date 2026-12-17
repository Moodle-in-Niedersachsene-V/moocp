// E37: Abgeschlossene Schreibvorgänge liegen nicht länger als nötig; offene
// bleiben immer, weil sie sperren.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory ordner;
  late MoodleZugang moodle;
  late HttpServer server;

  setUp(() async {
    ordner = Directory.systemTemp.createTempSync('schreibvorgang-aufraeumen-');
    // Nur die Anmeldung: Die Vorgänge brauchen von Moodle nichts außer der Adresse.
    final angemeldet = <String>{};
    var zaehler = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final id = r.cookies.where((c) => c.name == 'MoodleSession').map((c) => c.value).firstOrNull;
      Future<void> umleiten(String ziel) async {
        unawaited(r.response.redirect(Uri.parse(ziel), status: HttpStatus.seeOther));
        await r.response.close();
      }
      if (r.method == 'POST') {
        await utf8.decoder.bind(r).join();
        angemeldet.add(id ?? '');
        return umleiten('/login/index.php?testsession=1');
      }
      if (r.uri.queryParameters.containsKey('testsession')) {
        return umleiten(angemeldet.contains(id) ? '/my/' : '/login/index.php');
      }
      r.response
        ..cookies.add(Cookie('MoodleSession', 's${zaehler++}'))
        ..headers.contentType = ContentType.html
        ..write('<form><input name="logintoken" value="tok"></form>');
      await r.response.close();
    });
    moodle = await MoodleZugang.fuerTest(
      Protokoll(),
      Uri.parse('http://127.0.0.1:${server.port}'),
      benutzer: 'e.mustermann',
      passwort: 'x',
      schreibvorgaengeOrdner: ordner.path,
    );
  });

  tearDown(() async {
    await server.close(force: true);
    ordner.deleteSync(recursive: true);
  });

  Schreibdatensatz neu(int cmid) {
    final v = Schreibdatensatz(moodle, Formularziel.aktivitaet(cmid));
    v.beginnen({'text:a.html': 'a' * 64}, {'text:a.html': 'b' * 64});
    return v;
  }

  int dateien() => ordner.listSync().whereType<File>().where((f) => !f.path.endsWith('.tmp')).length;

  test('eine Instanz zu löschen entfernt abgeschlossene Vorgänge samt Sperre, nie offene', () {
    neu(1).abschliessen();
    neu(2).verwerfen();
    neu(3).rueckgelesen();
    final offen = neu(4);
    expect(dateien(), 8);

    Schreibdatensatz.abgeschlosseneLoeschen(moodle, dieserInstanz: true);

    expect(dateien(), 2);
    expect(offen.offen, isTrue);
  });

  test('Alter: nur was länger zurückliegt, als aufbewahrt wird', () {
    neu(1).abschliessen();
    Schreibdatensatz.abgeschlosseneLoeschen(moodle, aelterAls: const Duration(days: 1));
    expect(dateien(), 2);
    Schreibdatensatz.abgeschlosseneLoeschen(moodle, aelterAls: Duration.zero);
    expect(dateien(), 0);
  });

  test('ohne Angabe wird nichts gelöscht', () {
    neu(1).abschliessen();
    Schreibdatensatz.abgeschlosseneLoeschen(moodle);
    expect(dateien(), 2);
    expect(p.basename(ordner.path), isNotEmpty);
  });

  test('Datensätze im bisherigen JSON-Format (E37) werden unverändert gelesen und sperren weiter', () {
    const id = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final vorherHash = 'a' * 64;
    final nachherHash = 'b' * 64;
    final ziel = Formularziel.aktivitaet(42);
    final objekt = schreibPruefsumme('${moodle.basis}|${ziel.adresse}');

    File(p.join(ordner.path, '$id.json')).writeAsStringSync(jsonEncode({
      'id': id,
      'objekt': objekt,
      'ziel': {'art': 'aktivitaet', 'id': 42},
      'vorher': {'text:page.html': vorherHash},
      'nachher': {'text:page.html': nachherHash},
      'status': 'offen',
    }));
    File(p.join(ordner.path, 'ziel-$objekt.json')).writeAsStringSync(jsonEncode({'id': id}));

    // Standard-Ordnername bleibt unverändert 'schreibvorgaenge'.
    expect(p.basename(MoodleZugang(Protokoll()).schreibvorgaengeOrdner), 'schreibvorgaenge');

    final ueberZiel = Schreibdatensatz(moodle, ziel);
    expect(ueberZiel.offen, isTrue);
    expect(ueberZiel.id, id);
    final stand = ueberZiel.lesen()!;
    expect(stand.status, Schreibstatus.offen);
    expect(stand.vorher, {'text:page.html': vorherHash});
    expect(stand.nachher, {'text:page.html': nachherHash});

    final geladen = Schreibdatensatz.laden(moodle, id);
    expect(geladen.offen, isTrue);
    expect(geladen.ziel.adresse, ziel.adresse);

    final sperren = offeneSperren(moodle);
    expect(sperren, hasLength(1));
    expect(sperren.single.vorgang, id);
    expect(sperren.single.ziel, ziel.adresse);

    sperreAufheben(moodle, id);
    expect(Schreibdatensatz(moodle, ziel).offen, isFalse);
    expect(Schreibdatensatz.laden(moodle, id).lesen()!.status, Schreibstatus.aufgehoben);
    expect(offeneSperren(moodle), isEmpty);
  });
}
