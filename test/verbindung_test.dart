// Scheitert der Aufbau am Zertifikat (#777), lässt die App das System die
// Kette prüfen und versucht es genau einmal neu.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/verbindung.dart';

class _Zertifikat implements X509Certificate {
  @override
  Uint8List get der => Uint8List.fromList([1, 2, 3]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Anfrage implements HttpClientRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Lehnt beim Öffnen das Zertifikat ab, wenn [scheitert].
class _Klient implements HttpClient {
  _Klient(this.scheitert);
  final bool scheitert;
  bool Function(X509Certificate, String, int)? _abgelehnt;

  @override
  set badCertificateCallback(bool Function(X509Certificate cert, String host, int port)? f) => _abgelehnt = f;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (!scheitert) return _Anfrage();
    _abgelehnt?.call(_Zertifikat(), url.host, 443);
    throw const HandshakeException('CERTIFICATE_VERIFY_FAILED');
  }

  @override
  set userAgent(String? wert) {}

  @override
  set connectionTimeout(Duration? wert) {}

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final adresse = Uri.parse('https://moodle.schule.example/');
  final kontexte = <SecurityContext?>[];
  final zeilen = <String>[];
  var geladen = 0;

  setUp(() {
    Verbinder.nachgeladen = null;
    kontexte.clear();
    zeilen.clear();
    geladen = 0;
  });

  Verbinder verbinder({required List<bool> scheitert, bool system = true}) => Verbinder(
        userAgent: 'moocp',
        grenze: const Duration(seconds: 1),
        melden: zeilen.add,
        neuerKlient: (kontext) {
          kontexte.add(kontext);
          return _Klient(scheitert[kontexte.length - 1]);
        },
        nachladen: (der) async {
          geladen++;
          return system;
        },
      );

  test('nach dem Nachladen ein neuer Versuch mit neuem Kontext, den auch die nächste Verbindung nimmt', () async {
    await verbinder(scheitert: [true, false]).openUrl('GET', adresse);

    expect(geladen, 1);
    expect(kontexte, [isNull, isNotNull]);
    expect(zeilen.single, contains('moodle.schule.example'));
    expect(Verbinder.nachgeladen, same(kontexte.last));
  });

  test('scheitert auch der zweite Versuch, bleibt es beim Fehler', () async {
    await expectLater(verbinder(scheitert: [true, true]).openUrl('GET', adresse), throwsA(isA<HandshakeException>()));

    expect(geladen, 1);
    expect(kontexte.length, 2);
  });

  test('kennt das System die Kette nicht (oder ist es kein Windows), gibt es keinen neuen Versuch', () async {
    await expectLater(verbinder(scheitert: [true], system: false).openUrl('GET', adresse), throwsA(isA<HandshakeException>()));

    expect(kontexte.length, 1);
    expect(zeilen, isEmpty);
  });
}
