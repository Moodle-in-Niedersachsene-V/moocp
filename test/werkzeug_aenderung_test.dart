// Ändern sich die Werkzeuge der Quellen, während ein Client verbunden ist,
// bekommt er `notifications/tools/list_changed`, je Änderung eine, und das
// folgende tools/list nennt die aktuelle Liste: dieselbe, die eine neue
// Sitzung bekäme.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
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

  /// Die Werkzeuge, die aufgerufen wurden.
  final aufgerufen = <String>[];

  /// Hält einen Aufruf, bis es sich erfüllt; ohne Angabe antwortet er gleich.
  Completer<String>? halten;

  @override
  Future<String> aufrufen(WerkzeugAufruf aufruf) async {
    aufgerufen.add(aufruf.name);
    return halten?.future ?? 'ok';
  }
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

  test('Nach einer Änderung antwortet ein Werkzeug, das geblieben ist, wie zuvor', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');

    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = ['probe_eins', 'probe_zwei'];
    aenderung.melden();
    await meldung;

    expect(await c.tool('probe_eins', const {}), 'ok');
  });

  test('Ein Werkzeugaufruf, der gerade läuft, bleibt von der Änderung unberührt und antwortet seinem Aufrufer', () async {
    final quelle = _Quelle()
      ..namen['a'] = ['probe_eins']
      ..halten = Completer<String>();
    final aenderung = _Aenderung();
    final (c, port) = await verbinden(quelle, aenderung, 'a');
    final anderer = McpTestClient(port);
    clients.add(anderer);
    await anderer.initialize();

    final antwort = c.tool('probe_eins', const {});
    while (quelle.aufgerufen.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = ['probe_eins', 'probe_zwei'];
    aenderung.melden();
    await meldung;
    quelle.halten!.complete('fertig');

    expect(await antwort, 'fertig');
    expect(await namenDerListe(anderer), contains('probe_zwei'));
  });

  test('Ein Werkzeug fällt weg: sein Aufruf bekommt einen JSON-RPC-Fehler und erreicht die Quelle nicht', () async {
    final quelle = _Quelle()..namen['a'] = ['probe_eins', 'probe_zwei'];
    final aenderung = _Aenderung();
    final (c, _) = await verbinden(quelle, aenderung, 'a');

    final meldung = c.naechste(_meldung);
    quelle.namen['a'] = ['probe_zwei'];
    aenderung.melden();
    await meldung;

    final r = await c.call('tools/call', {'name': 'probe_eins', 'arguments': const <String, Object?>{}}, -32602);
    expect(r['message'], contains('probe_eins'));
    expect(quelle.aufgerufen, isEmpty);
    expect(await c.tool('probe_zwei', const {}), 'ok');
  });

  group('Hinweis im Protokoll', () {
    int hinweise() => protokoll.eintraege.where((e) => e.text == neueWerkzeugeHinweis).length;

    test('Ohne verbundene Sitzung kein Hinweis', () async {
      final quelle = _Quelle();
      final aenderung = _Aenderung();
      final (c, _) = await verbinden(quelle, aenderung, 'a');
      await c.schliessen();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      quelle.namen['a'] = ['probe_eins'];
      aenderung.melden();

      expect(hinweise(), 0);
    });

    test('Mit Sitzung genau ein Hinweis je Änderung, auch bei mehreren Sitzungen; keiner ohne Änderung', () async {
      final quelle = _Quelle();
      final aenderung = _Aenderung();
      final (c, port) = await verbinden(quelle, aenderung, 'a');
      final zweite = McpTestClient(port);
      clients.add(zweite);
      await zweite.initialize();

      aenderung.melden();
      expect(hinweise(), 0, reason: 'nichts hat sich geändert');

      final meldung = c.naechste(_meldung);
      final meldungZwei = zweite.naechste(_meldung);
      quelle.namen['a'] = ['probe_eins'];
      aenderung.melden();
      await meldung;
      await meldungZwei;
      expect(hinweise(), 1);

      quelle.namen['a'] = [];
      aenderung.melden();
      expect(hinweise(), 2);
    });

    test('Ein- oder Ausschalten eines Plugins im Profil stößt den Abgleich an', () async {
      final laufende = LaufendePlugins(protokoll);
      addTearDown(laufende.beenden);
      var gemeldet = 0;
      laufende.werkzeugAenderung.addListener(() => gemeldet++);

      laufende.sitzungenAbgleichen();

      expect(gemeldet, 1);
    });
  });
}
