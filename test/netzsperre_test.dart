// Der gesperrte Proxy der App (netzsperre.dart): weist jede Verbindung ab,
// vermerkt sie ohne Inhalt im Protokoll und öffnet nur den einen erlaubten
// Tunnel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart' show MoodleFehler;
import 'package:moocp/moodle/netzsperre.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/echte_ein_ausgabe.dart' show bisWahr;

/// Schickt [anfrage] an den Proxy und liest die Antwort bis zum Ende.
Future<String> _senden(Netzsperre s, String anfrage) async {
  final c = await Socket.connect('127.0.0.1', s.port);
  c.write(anfrage);
  await c.flush();
  final antwort = await utf8.decodeStream(c);
  c.destroy();
  return antwort;
}

void main() {
  late Protokoll protokoll;
  late Netzsperre sperre;

  setUp(() async {
    protokoll = Protokoll();
    sperre = await Netzsperre.oeffnen(protokoll);
  });
  tearDown(() => sperre.schliessen());

  List<String> eintraege() => [for (final e in protokoll.eintraege) e.text];

  test('hört nur auf 127.0.0.1', () async {
    expect(sperre.proxyAdresse, 'http://127.0.0.1:${sperre.port}');
    final lan = [
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        for (final a in i.addresses)
          if (!a.isLoopback) a,
    ];
    for (final a in lan) {
      await expectLater(Socket.connect(a, sperre.port, timeout: const Duration(seconds: 2)), throwsA(isA<SocketException>()));
    }
  });

  test('CONNECT wird abgewiesen und mit Ziel, ohne Inhalt, vermerkt', () async {
    final antwort = await _senden(sperre, 'CONNECT fremd.example:443 HTTP/1.1\r\nHost: fremd.example:443\r\n\r\ngeheim');
    expect(antwort, startsWith('HTTP/1.1 403'));
    expect(sperre.abgewiesen, 1);
    expect(eintraege().single, allOf(contains('CONNECT fremd.example:443'), isNot(contains('geheim'))));
  });

  test('eine Anfrage ohne Tunnel steht mit Rechner und Pfad, ohne Werte', () async {
    final antwort = await _senden(sperre, 'GET http://fremd.example/pfad/x.js?token=geheim HTTP/1.1\r\n\r\n');
    expect(antwort, startsWith('HTTP/1.1 403'));
    final text = eintraege().single;
    expect(text, contains('GET fremd.example/pfad/x.js'));
    expect(text, isNot(contains('geheim')));
  });

  test('Unlesbares und Schweigen werden auch abgewiesen', () async {
    expect(await _senden(sperre, '\u0016\u0003\u0001 TLS statt HTTP'), startsWith('HTTP/1.1 403'));
    final c = await Socket.connect('127.0.0.1', sperre.port);
    expect(await utf8.decodeStream(c), startsWith('HTTP/1.1 403'));
    expect(sperre.abgewiesen, 2);
  });

  test('nur die ersten Versuche stehen einzeln im Protokoll, der Rest wird gezählt', () async {
    for (var i = 0; i < Netzsperre.einzelneEintraege + 5; i++) {
      await _senden(sperre, 'CONNECT h$i.example:443 HTTP/1.1\r\n\r\n');
    }
    expect(eintraege(), hasLength(Netzsperre.einzelneEintraege));
    expect(sperre.abgewiesen, Netzsperre.einzelneEintraege + 5);
    await sperre.schliessen();
    expect(eintraege().last, contains('insgesamt ${Netzsperre.einzelneEintraege + 5}'));
  });

  group('erlaubter Tunnel', () {
    late ServerSocket ziel;
    setUp(() async {
      ziel = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      ziel.listen((c) => c.listen((d) => c.add(utf8.encode('echo:${utf8.decode(d)}'))));
    });
    tearDown(() => ziel.close());

    test('reicht die Bytes durch und vermerkt den Tunnel', () async {
      sperre.erlauben('127.0.0.1:${ziel.port}');
      final c = await Socket.connect('127.0.0.1', sperre.port);
      final empfangen = StringBuffer();
      c.listen((d) => empfangen.write(utf8.decode(d)));
      c.write('CONNECT 127.0.0.1:${ziel.port} HTTP/1.1\r\nHost: x\r\n\r\n');
      await bisWahr(() => empfangen.toString().startsWith('HTTP/1.1 200'), was: 'Tunnel steht');
      c.write('hallo');
      await bisWahr(() => empfangen.toString().endsWith('echo:hallo'), was: 'Antwort der Gegenseite');
      c.destroy();
      expect(sperre.abgewiesen, 0);
      expect(eintraege().single, contains('Tunnel zu 127.0.0.1:${ziel.port}'));
    });

    test('jedes andere Ziel bleibt zu, auch ein anderer Port des erlaubten Rechners', () async {
      sperre.erlauben('127.0.0.1:${ziel.port}');
      final antwort = await _senden(sperre, 'CONNECT 127.0.0.1:${ziel.port + 1} HTTP/1.1\r\n\r\n');
      expect(antwort, startsWith('HTTP/1.1 403'));
      expect(sperre.abgewiesen, 1);
    });

    test('ein erlaubtes Ziel, das nicht antwortet: 502, kein Tunnel', () async {
      final frei = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = frei.port;
      await frei.close();
      sperre.erlauben('127.0.0.1:$port');
      expect(await _senden(sperre, 'CONNECT 127.0.0.1:$port HTTP/1.1\r\n\r\n'), startsWith('HTTP/1.1 502'));
    });
  });

  group('Prüfung, dass der Browser den Proxy wirklich nutzt', () {
    test('kommt die Anfrage an, ist es gut, und sie steht nicht im Protokoll', () async {
      await sperre.pruefen((adresse) async {
        expect(adresse, 'http://${sperre.pruefRechner}/');
        unawaited(_senden(sperre, 'GET $adresse HTTP/1.1\r\nHost: ${sperre.pruefRechner}\r\n\r\n'));
      }, grenze: const Duration(seconds: 5));
      expect(sperre.abgewiesen, 0);
      expect(eintraege(), isEmpty);
    });

    test('kommt sie nicht an, bricht die Prüfung ab: fail closed', () async {
      await expectLater(
        sperre.pruefen((_) async {}, grenze: const Duration(milliseconds: 200)),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('nicht über den gesperrten Weg der App'))),
      );
    });

    test('ein anderer Rechner zählt nicht als Nachweis', () async {
      await expectLater(
        sperre.pruefen((_) async {
          unawaited(_senden(sperre, 'GET http://anders.invalid/ HTTP/1.1\r\n\r\n'));
        }, grenze: const Duration(milliseconds: 300)),
        throwsA(isA<MoodleFehler>()),
      );
    });
  });
}
