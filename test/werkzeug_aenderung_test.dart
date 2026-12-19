// Ändern sich die Werkzeuge der Quellen, während ein Client verbunden ist,
// bekommt er `notifications/tools/list_changed`, je Änderung eine, und das
// folgende tools/list nennt die aktuelle Liste: dieselbe, die eine neue
// Sitzung bekäme.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

import 'mcp_client.dart';

const _meldung = 'notifications/tools/list_changed';

class _Aenderung extends ChangeNotifier {
  void melden() => notifyListeners();
}

/// Eine Quelle, deren Werkzeuge je Profil wechseln dürfen.
class _Quelle implements WerkzeugQuelle {
  final namen = <String, List<String>>{};

  @override
  List<WerkzeugBeschreibung> werkzeuge(Profil profil) => [
    for (final n in namen[profil.kennung] ?? const <String>[])
      WerkzeugBeschreibung(
        name: n,
        beschreibung: 'Beschreibung von $n.',
        eingabeSchema: const {'type': 'object', 'properties': <String, Object?>{}},
      ),
  ];

  @override
  Future<String> aufrufen(WerkzeugAufruf aufruf) async => 'ok';
}

void main() {
  late Protokoll protokoll;
  final dienste = <McpDienst>[];
  final clients = <McpTestClient>[];
  late Map erste;

  setUp(() => protokoll = Protokoll());

  tearDown(() async {
    for (final c in clients) {
      await c.schliessen();
    }
    clients.clear();
    for (final d in dienste) {
      await d.stoppen();
    }
    dienste.clear();
  });

  Future<(McpTestClient, int)> verbinden(_Quelle quelle, _Aenderung aenderung, String kennung) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    final d = McpDienst(
      Einstellungen(),
      MoodleZugang(protokoll),
      protokoll,
      Freigaben(protokoll),
      '',
      profil: Profil(
        kennung: kennung,
        name: kennung,
        adresse: 'https://moodle.schule.example',
        port: port,
        mcpName: kennung,
      ),
      werkzeugquellen: [quelle],
      werkzeugAenderung: aenderung,
    );
    dienste.add(d);
    await d.starten();
    final c = McpTestClient(port);
    clients.add(c);
    erste = await c.initialize();
    return (c, port);
  }

  Future<List<String>> namenDerListe(McpTestClient c) async {
    final r = await c.call('tools/list');
    return [for (final t in r['tools'] as List) (t as Map)['name'] as String];
  }

  test('initialize nennt die Fähigkeit tools.listChanged', () async {
    await verbinden(_Quelle(), _Aenderung(), 'a');
    expect((erste['capabilities'] as Map)['tools'], {'listChanged': true});
  });

  test('Ein Plugin kommt dazu: eine Meldung, und tools/list nennt die neuen Werkzeuge', () async {
    final quelle = _Quelle();
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');
    expect(await namenDerListe(c), isNot(contains('probe_eins')));

    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = ['probe_eins', 'probe_zwei'];
    aenderung.melden();
    await meldung;

    expect(await namenDerListe(c), containsAll(['probe_eins', 'probe_zwei']));
    expect(c.gemeldet(_meldung), 1, reason: 'je Änderung eine, nicht je Werkzeug');
    expect(c.benachrichtigungen.last.containsKey('params'), isFalse, reason: 'ohne Inhalt');
  });

  test('Ein Plugin fällt weg: eine Meldung, und tools/list nennt seine Werkzeuge nicht mehr', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');
    expect(await namenDerListe(c), contains('probe_eins'));

    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = [];
    aenderung.melden();
    await meldung;

    expect(await namenDerListe(c), isNot(contains('probe_eins')));
    expect(c.gemeldet(_meldung), 1);
  });

  test('Ein Werkzeug mit gleichem Namen darf in der Liste bleiben und wieder dazukommen', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');

    for (final liste in [<String>[], ['probe_eins'], ['probe_eins', 'probe_zwei']]) {
      final meldung = c.naechste(_meldung);
      quelle.namen['a'] = liste;
      aenderung.melden();
      await meldung;
      expect((await namenDerListe(c)).where((n) => n.startsWith('probe_')), liste);
    }
  });

  test('Ohne Änderung der Werkzeuge keine Meldung', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');

    aenderung.melden();
    aenderung.melden();
    await namenDerListe(c);

    expect(c.gemeldet(_meldung), 0);
  });

  test('Ein Client eines anderen Profils bekommt nur, was sein Profil betrifft', () async {
    final quelle = _Quelle();
    final aenderung = _Aenderung();
    final (a, _) = await verbinden(quelle, aenderung, 'a');
    final (b, _) = await verbinden(quelle, aenderung, 'b');

    final meldung = a.naechste(_meldung);
    quelle.namen['a'] = ['probe_eins'];
    aenderung.melden();
    await meldung;
    await namenDerListe(b);

    expect(b.gemeldet(_meldung), 0);
    expect(await namenDerListe(b), isNot(contains('probe_eins')));
    expect(await namenDerListe(a), contains('probe_eins'));
  });

  test('Ein Werkzeugaufruf, der läuft, bleibt von der Änderung unberührt', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');

    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = ['probe_eins', 'probe_zwei'];
    aenderung.melden();
    await meldung;

    expect(await c.tool('probe_eins', const {}), 'ok');
  });
}
