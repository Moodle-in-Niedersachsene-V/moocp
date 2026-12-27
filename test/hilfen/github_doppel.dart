// GitHub nachgestellt (HttpOverrides) für den Marketplace und die Updates von
// Plugins: je Adresse Bytes, ein Status oder ein Netzfehler. Was nicht
// vorbereitet ist, antwortet 404 wie GitHub.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/update/updateliste.dart';

class GitHubDoppel extends HttpOverrides {
  GitHubDoppel([Map<String, Object>? antworten]) : antworten = antworten ?? {};

  /// Je Adresse `List<int>`, ein Text, ein Status (`int`) oder `SocketException`.
  final Map<String, Object> antworten;
  final List<String> gefragt = [];

  /// Kein Netz: Jede Anfrage scheitert.
  bool offline = false;

  /// Anfragen an diese Adressen warten, bis der Completer erfüllt ist.
  final Map<String, Completer<void>> halten = {};

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Klient(this);

  /// Die Liste des Marketplace.
  void liste(List<Map<String, Object?>> plugins) => antworten[
          '${neuesteReleaseDatei(marketplaceHerkunft, marketplaceListenDatei)}'] =
      jsonEncode({'format': 1, 'plugins': plugins});

  /// Ein Release eines Plugins: `plugin.json`, wahlweise ein Bild und das
  /// Archiv für alle Systeme samt Prüfsumme.
  void plugin(String repository, Map<String, Object?> beschreibung, {List<int>? bild, List<int>? archiv}) {
    String adresse(String datei) => '${neuesteReleaseDatei(repository, datei)}';
    antworten[adresse('plugin.json')] = jsonEncode(beschreibung);
    final name = beschreibung['image'];
    if (bild != null && name is String) antworten[adresse(name)] = bild;
    if (archiv != null) {
      final datei = '${beschreibung['shortName']}_${beschreibung['version']}.moocp';
      antworten[adresse(datei)] = archiv;
      antworten[adresse('$datei.sha256')] = '${sha256.convert(archiv)}  $datei\n';
    }
  }
}

/// Ein Archiv mit `plugin.json` aus [beschreibung] und einem Skill je Name.
List<int> pluginArchivBytes(Map<String, Object?> beschreibung, {bool programm = false}) {
  final archiv = Archive()..addFile(ArchiveFile.string('plugin.json', jsonEncode(beschreibung)));
  if (programm) archiv.addFile(ArchiveFile.string('start.sh', '#!/bin/sh\n')..mode = 0x1ed);
  for (final s in (beschreibung['skills'] as List? ?? const [])) {
    archiv.addFile(ArchiveFile.string('skills/$s/SKILL.md', '# $s'));
  }
  return ZipEncoder().encode(archiv);
}

/// Ein Plugin ohne Programm, erfunden.
Map<String, Object?> beispielBeschreibung({
  String kurzname = 'beispiel',
  String name = 'Muster-Beispiel',
  String version = '1.0.0',
  String? beschreibung,
  String? bild,
}) => {
  'name': name,
  'shortName': kurzname,
  'version': version,
  'apiVersion': 3,
  'publisher': 'Muster-Verein (erfunden)',
  'skills': ['$kurzname-hilfe'],
  'description': ?beschreibung,
  'image': ?bild,
  'updateSources': ['beispiel-org/moocp-$kurzname'],
};

/// Ein gültiges PNG mit einem Pixel.
final List<int> einPixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _Klient extends Fake implements HttpClient {
  @override
  set badCertificateCallback(bool Function(X509Certificate cert, String host, int port)? wert) {}

  _Klient(this.github);
  final GitHubDoppel github;

  @override
  set connectionTimeout(Duration? wert) {}

  @override
  set userAgent(String? wert) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    github.gefragt.add('$url');
    if (github.offline) throw const SocketException('kein Netz');
    await github.halten['$url']?.future;
    return _Anfrage(github.antworten['$url'] ?? 404);
  }

  @override
  void close({bool force = false}) {}
}

class _Kopf extends Fake implements HttpHeaders {
  @override
  String? value(String name) => null;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Anfrage extends Fake implements HttpClientRequest {
  _Anfrage(this.soll);
  final Object soll;

  @override
  set followRedirects(bool wert) {}

  @override
  HttpHeaders get headers => _Kopf();

  @override
  Future<HttpClientResponse> close() async => _Antwort(soll);
}

class _Antwort extends Stream<List<int>> implements HttpClientResponse {
  _Antwort(this.soll);
  final Object soll;

  List<int> get _bytes => switch (soll) {
    final String s => utf8.encode(s),
    final List<int> b => b,
    _ => const [],
  };

  @override
  int get statusCode => soll is int ? soll as int : 200;

  @override
  HttpHeaders get headers => _Kopf();

  @override
  int get contentLength => _bytes.length;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(
    _bytes,
  ).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
