// Verbindungsaufbau für die Update-Suche und für Moodle. Dart liest unter
// Windows nur, was schon im Stammzertifikatspeicher liegt, und stößt das
// Nachladen nicht an, das Windows sonst bei Bedarf tut: Auf einem frischen
// System scheitert deshalb die erste Anfrage am Zertifikat (#777).

import 'dart:io';
import 'dart:typed_data';

import 'plattform/plattform.dart';

/// Ein [HttpClient], der nach einem am Zertifikat gescheiterten Aufbau das
/// System die Kette prüfen lässt und es genau einmal neu versucht. Beim Aufbau
/// wurde noch nichts gesendet, also geschieht auch kein Schreiben doppelt.
/// Die Prüfung der Zertifikate bleibt, wie sie ist.
class Verbinder {
  Verbinder({
    required this.userAgent,
    required this.grenze,
    required this.melden,
    HttpClient Function(SecurityContext?)? neuerKlient,
    Future<bool> Function(Uint8List der)? nachladen,
  })  : _neuerKlient = neuerKlient ?? ((kontext) => HttpClient(context: kontext)),
        _nachladen = nachladen ?? stammzertifikatNachladen {
    _klient = _einrichten();
  }

  final String userAgent;
  final Duration grenze;
  final void Function(String zeile) melden;
  final HttpClient Function(SecurityContext?) _neuerKlient;
  final Future<bool> Function(Uint8List der) _nachladen;

  /// Der Kontext nach dem Nachladen: Der voreingestellte hat den Speicher
  /// schon gelesen und sieht das neue Stammzertifikat erst nach einem Neustart.
  static SecurityContext? nachgeladen;

  late HttpClient _klient;
  final Map<String, Uint8List> _abgelehnt = {};
  bool _geschlossen = false;

  HttpClient _einrichten() => _neuerKlient(nachgeladen)
    ..userAgent = userAgent
    ..connectionTimeout = grenze
    ..badCertificateCallback = (zertifikat, host, port) {
      _abgelehnt[host] = zertifikat.der;
      return false;
    };

  Future<HttpClientRequest> getUrl(Uri uri) => _oeffnen(uri, (klient) => klient.getUrl(uri));

  Future<HttpClientRequest> openUrl(String methode, Uri uri) => _oeffnen(uri, (klient) => klient.openUrl(methode, uri));

  Future<HttpClientRequest> _oeffnen(Uri uri, Future<HttpClientRequest> Function(HttpClient) oeffnen) async {
    try {
      return await oeffnen(_klient);
    } on HandshakeException {
      final der = _abgelehnt.remove(uri.host);
      if (der == null || !await _nachladen(der) || _geschlossen) rethrow;
      melden('Zertifikat von ${uri.host} zunächst nicht erkannt; Windows hat die Kette geprüft, neuer Versuch');
      nachgeladen = SecurityContext(withTrustedRoots: true);
      _klient.close();
      _klient = _einrichten();
      return oeffnen(_klient);
    }
  }

  void close({bool force = false}) {
    _geschlossen = true;
    _klient.close(force: force);
  }
}
