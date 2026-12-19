// Die Hülle zählt laufende Werkzeugaufrufe (Freigaben.laufendeAufrufe): Die App
// fragt damit vor einem Neustart nach (#539).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeug_aufrufe.dart';
import 'package:moocp/protokoll.dart';

void main() {
  test('laufendeAufrufe steigt während des Aufrufs und fällt danach, auch nach einem Fehler', () async {
    final protokoll = Protokoll();
    final freigaben = Freigaben(protokoll);
    final aufrufe = WerkzeugAufrufe(protokoll, freigaben, ausfuehren: (_, _, aufruf) => aufruf());
    final server = McpServer(const Implementation(name: 'moocp', version: 'test'));
    final frei = Completer<void>();
    aufrufe.registrieren(server, 'langsam', titel: 'l', beschreibung: 'l', ausfuehren: (_) async {
      await frei.future;
      return 'ok';
    });
    aufrufe.registrieren(server, 'kaputt', titel: 'k', beschreibung: 'k', ausfuehren: (_) async => throw StateError('x'));

    expect(freigaben.laufendeAufrufe, 0);
    final antwort = aufrufe.direktAufrufen(server, 'langsam', {}, abbruch: Completer<void>().future, aufrufer: 'test')!;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(freigaben.laufendeAufrufe, 1);
    frei.complete();
    await antwort;
    expect(freigaben.laufendeAufrufe, 0);

    final fehler = await aufrufe.direktAufrufen(server, 'kaputt', {}, abbruch: Completer<void>().future, aufrufer: 'test')!;
    expect(fehler.isError, isTrue);
    expect(freigaben.laufendeAufrufe, 0);
  });
}
