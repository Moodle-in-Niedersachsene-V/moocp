// Welche Update-Adresse gefragt wird und wann die App warnt, dass keine mehr
// taugt. GitHub ist hier nachgestellt (HttpOverrides); die Antworten sind die,
// die GitHub bei einem umgezogenen Repository und bei einem fehlenden
// Repository tatsächlich gibt.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/plugin/archiv.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/plugin_update.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/schnittstelle.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/update.dart';
import 'package:moocp/update/selbst_update.dart';
import 'package:moocp/update/update_kanal.dart';
import 'package:moocp/update/update_dialoge.dart';
import 'package:moocp/update/updateliste.dart';

final String _verein = releaseAbfrage('Moodle-in-Niedersachsene-V/moocp').toString();
final String _alt = releaseAbfrage('topse/moocp').toString();
const String _warnung = 'Automatische Updates sind anscheinend nicht mehr möglich.';

/// Eine vorbereitete Antwort von GitHub, oder [fehler] statt einer Antwort.
class _Soll {
  _Soll(this.status, {this.ort, this.text = '', this.fehler, this.etag, this.link});
  final int status;
  final String? ort;
  final String text;
  final Object? fehler;
  final String? etag;
  final String? link;
}

_Soll _release(String herkunft, String version) => _Soll(
      200,
      text: jsonEncode({
        'tag_name': 'v$version',
        'assets': [
          {
            'name': 'moocp_setup_$version.exe',
            'browser_download_url':
                'https://github.com/$herkunft/releases/download/v$version/moocp_setup_$version.exe',
          }
        ],
      }),
    );

_Soll _releaseMit(String herkunft, String version, String dateiname) => _Soll(
      200,
      text: jsonEncode({
        'tag_name': 'v$version',
        'assets': [
          {
            'name': dateiname,
            'browser_download_url': 'https://github.com/$herkunft/releases/download/v$version/$dateiname',
          }
        ],
      }),
    );

_Soll _releaseMitArchiv(String herkunft, String version, String archivName, {bool mitSha256 = true}) => _Soll(
      200,
      text: jsonEncode({
        'tag_name': 'v$version',
        'assets': [
          {
            'name': archivName,
            'browser_download_url': 'https://github.com/$herkunft/releases/download/v$version/$archivName',
          },
          if (mitSha256)
            {
              'name': '$archivName.sha256',
              'browser_download_url': 'https://github.com/$herkunft/releases/download/v$version/$archivName.sha256',
            },
        ],
      }),
    );

class _Kopf extends Fake implements HttpHeaders {
  _Kopf(this.ort, {this.etag, this.gesetzt, this.link});
  final String? ort;
  final String? etag;
  final String? link;
  final Map<String, Object>? gesetzt;

  @override
  String? value(String name) => name == HttpHeaders.locationHeader ? ort : name == HttpHeaders.etagHeader ? etag : name == 'link' ? link : null;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) { gesetzt?[name] = value; }
}

class _Antwort extends Stream<List<int>> implements HttpClientResponse {
  _Antwort(this.soll);
  final _Soll soll;

  @override
  int get statusCode => soll.status;

  @override
  HttpHeaders get headers => _Kopf(soll.ort, etag: soll.etag, link: soll.link);

  @override
  int get contentLength => -1;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.fromIterable([utf8.encode(soll.text)])
          .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Anfrage extends Fake implements HttpClientRequest {
  _Anfrage(this.soll, this.gesetzt);
  final Map<String, Object> gesetzt;
  final _Soll soll;

  @override
  set followRedirects(bool wert) {}

  @override
  HttpHeaders get headers => _Kopf(null, gesetzt: gesetzt);

  @override
  Future<HttpClientResponse> close() async => _Antwort(
      soll.etag != null && gesetzt[HttpHeaders.ifNoneMatchHeader] == soll.etag
          ? _Soll(304)
          : soll);
}

class _Klient extends Fake implements HttpClient {
  _Klient(this.github);
  final _GitHub github;

  @override
  set connectionTimeout(Duration? wert) {}

  @override
  set userAgent(String? wert) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    github.gefragt.add(url.toString());
    final soll = github.antworten[url.toString()];
    if (soll == null) throw StateError('Unerwartete Anfrage: $url');
    if (soll.fehler != null) throw soll.fehler!;
    final kopf = <String, Object>{};
    github.gesendet.add(kopf);
    return _Anfrage(soll, kopf);
  }

  @override
  void close({bool force = false}) {}
}

class _GitHub extends HttpOverrides {
  _GitHub(this.antworten);
  final Map<String, _Soll> antworten;
  final List<String> gefragt = [];
  final List<Map<String, Object>> gesendet = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Klient(this);
}

/// Speichert nicht: updateSchritt schriebe sonst in die echten Einstellungen.
class _Einstellungen extends Einstellungen {
  _Einstellungen() : super(updatePruefen: true);

  @override
  Future<void> speichern() async {}
}

class _Prozess extends Fake implements Process {}

void main() {
  Future<NeueVersion?> pruefen(_GitHub github) => HttpOverrides.runWithHttpOverrides(
      () => Update(Protokoll()).pruefen('0.10.0'), github);

  test('Rückkehr bietet die kleinere stabile Version nur ausdrücklich aus einer Nightly an', () async {
    final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.12.0')});
    final update = Update(Protokoll());
    await HttpOverrides.runWithHttpOverrides(() async {
      expect((await update.pruefen('0.13.0.20261124.1', rueckkehrStabil: true))?.version, '0.12.0');
      expect(await update.pruefen('0.13.0.20261124.1'), isNull);
      expect(await update.pruefen('0.13.0', rueckkehrStabil: true), isNull);
    }, github);
  });

  test('Rückkehr lädt den älteren Windows-Installer und startet ihn über den üblichen Update-Vertrag', () async {
    final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.12.0')});
    final e = _Einstellungen();
    final protokoll = Protokoll();
    await HttpOverrides.runWithHttpOverrides(() async {
      final update = Update(protokoll);
      final neu = (await update.pruefen('0.13.0.20261124.1', rueckkehrStabil: true))!;
      github.antworten[neu.datei.toString()] = _Soll(200, text: 'Testinstaller');
      final datei = await update.herunterladen(neu, (_, _) {});
      addTearDown(() => wegwerfen(datei));
      expect(await datei.readAsString(), 'Testinstaller');
      final aufrufe = <String>[];
      await updateInstallerStarten(datei, neu.version, e, protokoll,
        starter: (pfad, argumente, {mode = ProcessStartMode.normal}) async {
          aufrufe.add(pfad);
          expect(argumente, ['/UPDATE']);
          expect(mode, ProcessStartMode.detached);
          return _Prozess();
        });
      expect(aufrufe, [datei.path]);
      expect(e.updateErwartet, '0.12.0');
    }, github);
  });

  test('Stabil lehnt auch bei der Rückkehr ein Nightly-Release ab', () async {
    final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.14.0-nightly.20261124.1'),
      _alt: _release('topse/moocp', '0.12.0')});
    final neu = await HttpOverrides.runWithHttpOverrides(
      () => Update(Protokoll()).pruefen('0.13.0.20261124.1', rueckkehrStabil: true), github);
    expect(neu?.version, '0.12.0');
  });

  test('Nightly wählt die höchste veröffentlichte Version aus der gemischten Liste', () async {
    const h = 'Moodle-in-Niedersachsene-V/moocp';
    final liste = 'https://api.github.com/repos/$h/releases';
    Map<String, dynamic> release(String tag, String version, {bool draft = false}) => {
      'tag_name': tag,
      'draft': draft,
      'prerelease': tag.contains('-nightly'),
      'assets': [{
        'name': 'moocp_setup_$version.exe',
        'browser_download_url': 'https://github.com/$h/releases/download/$tag/moocp_setup_$version.exe',
      }],
    };
    final github = _GitHub({liste: _Soll(200, text: jsonEncode([
      release('v0.14.0-nightly.20261124.1', '0.14.0.20261124.1'),
      release('v0.15.0', '0.15.0', draft: true),
      release('v0.13.0', '0.13.0'),
      release('v0.14.0-nightly.20261124.10', '0.14.0.20261124.10'),
      release('v0.14.0-nightly.20261125.1', '0.14.0.20261125.1'),
    ]))});
    final neu = await HttpOverrides.runWithHttpOverrides(
      () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.13.0'), github);
    expect(neu?.version, '0.14.0.20261125.1');
    expect(neu?.dateiname, 'moocp_setup_0.14.0.20261125.1.exe');
    expect(github.gefragt, [liste]);
    for (final adresse in github.gefragt) {
      expect(updateGesperrt(Uri.parse(adresse), download: false), isNull);
    }
  });

  Map<String, dynamic> sonder(String tag) => {'tag_name': tag, 'prerelease': true, 'assets': []};

  test('Nightly übergeht ein Sonderrelease und bietet die Nightly dahinter an, auch nach 304', () async {
    const h = 'Moodle-in-Niedersachsene-V/moocp';
    final liste = releaseAbfrage(h, nightly: true).toString();
    final nightly = jsonDecode(_release(h, '0.13.0-nightly.20261124.1').text) as Map<String, dynamic>;
    final seite2 = releaseAbfrage(h, nightly: true, seite: 2).toString();
    final erste = _GitHub({
      liste: _Soll(200, etag: '"a"', link: '<$seite2>; rel="next"', text: jsonEncode([sonder('v0.13.0-ki-tagung')])),
      seite2: _Soll(200, etag: '"b"', text: jsonEncode([nightly])),
    });
    final etags = <String, String>{};
    final seiten = <String, String>{};
    final protokoll = Protokoll();
    final neu = await HttpOverrides.runWithHttpOverrides(
        () => Update(protokoll, kanal: UpdateKanal.nightly, etags: etags, seiten: seiten).pruefen('0.12.0'), erste);
    expect(neu?.version, '0.13.0.20261124.1');
    expect(protokoll.eintraege.map((e) => e.text), contains(contains('v0.13.0-ki-tagung')));
    expect(etags.keys, containsAll([liste, seite2]));

    final zweite = _GitHub({liste: _Soll(304), seite2: _Soll(304)});
    final wieder = await HttpOverrides.runWithHttpOverrides(
        () => Update(Protokoll(), kanal: UpdateKanal.nightly, etags: etags, seiten: seiten).pruefen('0.12.0'), zweite);
    expect(wieder?.version, '0.13.0.20261124.1');
  });

  test('Nightly: nur Sonderreleases zählen wie eine leere Liste, die alte Adresse wird gefragt', () async {
    const h = 'Moodle-in-Niedersachsene-V/moocp';
    final liste = releaseAbfrage(h, nightly: true).toString();
    final alt = releaseAbfrage('topse/moocp', nightly: true).toString();
    final github = _GitHub({
      liste: _Soll(200, text: jsonEncode([sonder('v0.13.0-ki-tagung')])),
      alt: _Soll(200, text: '[]'),
    });
    await expectLater(
        HttpOverrides.runWithHttpOverrides(
            () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.12.0'), github),
        throwsA(isA<UpdateAdressenWeg>()));
    expect(github.gefragt, [liste, alt]);
  });

  for (final (name, release) in [
    ('verschriebene Nightly als Vorabversion', {'tag_name': 'v0.13.0-Nightly.2026.1', 'prerelease': true, 'assets': []}),
    ('unlesbarer Tag eines vollen Releases', {'tag_name': 'v0.13.0-ki-tagung', 'prerelease': false, 'assets': []}),
  ]) {
    test('Nightly meldet weiter: $name', () async {
      final liste = releaseAbfrage('Moodle-in-Niedersachsene-V/moocp', nightly: true).toString();
      final github = _GitHub({liste: _Soll(200, text: jsonEncode([release]))});
      await expectLater(
          HttpOverrides.runWithHttpOverrides(
              () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.12.0'), github),
          throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'Meldung', contains(release['tag_name'] as String))));
    });
  }

  for (final kanal in UpdateKanal.values) {
    test('${kanal.name}: gespeicherte 304-Antwort wird nach Neustart erneut mit der eigenen Version verglichen', () async {
      final adresse = releaseAbfrage('Moodle-in-Niedersachsene-V/moocp', nightly: kanal == UpdateKanal.nightly).toString();
      final ordner = await Directory.systemTemp.createTemp('moocp_update_seiten_');
      addTearDown(() => ordner.delete(recursive: true));
      final datei = File('${ordner.path}/einstellungen.json');
      final e = Einstellungen.aus({'zukuenftig': {'bleibt': true}}, Einstellungen());
      final protokoll = Protokoll();
      final github = _GitHub({adresse: _Soll(200, etag: '"stand-1"',
        text: kanal == UpdateKanal.nightly ? '[${_release('Moodle-in-Niedersachsene-V/moocp', '0.13.0').text}]' : _release('Moodle-in-Niedersachsene-V/moocp', '0.13.0').text)});
      await HttpOverrides.runWithHttpOverrides(
        () => Update(protokoll, kanal: kanal, etags: e.updateEtags, seiten: e.updateSeiten).pruefen('0.13.0'), github);
      await e.speichernNach(datei);
      final geladen = await Einstellungen.laden(datei: datei);
      github.antworten[adresse] = _Soll(304);
      final neu = await HttpOverrides.runWithHttpOverrides(
        () => Update(protokoll, kanal: kanal, etags: geladen.updateEtags, seiten: geladen.updateSeiten).pruefen('0.13.0'), github);
      expect(neu, isNull);
      expect(github.gesendet.last[HttpHeaders.ifNoneMatchHeader], '"stand-1"');
      expect(protokoll.eintraege.any((e) => e.text.contains('→ 304')), isTrue);
      final wieder = await HttpOverrides.runWithHttpOverrides(
        () => Update(protokoll, kanal: kanal, etags: geladen.updateEtags, seiten: geladen.updateSeiten).pruefen('0.12.0'), github);
      expect(wieder?.version, '0.13.0');
      await geladen.speichernNach(datei);
      expect((await Einstellungen.laden(datei: datei)).zuJson()['zukuenftig'], {'bleibt': true});
    });
  }

  test('Nightly ohne veröffentlichte Releases unter beiden Herkünften warnt', () async {
    final github = _GitHub({for (final h in herkuenfte)
      releaseAbfrage(h, nightly: true).toString(): _Soll(200, text: '[]')});
    await expectLater(HttpOverrides.runWithHttpOverrides(
      () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.13.0'), github),
      throwsA(isA<UpdateAdressenWeg>()));
    expect(github.gefragt, hasLength(2));
  });

  test('Nightly findet die höchste Version auch auf der nächsten Seite', () async {
    const h = 'Moodle-in-Niedersachsene-V/moocp';
    const adresse = 'https://api.github.com/repos/$h/releases';
    final github = _GitHub({
      adresse: _Soll(200, link: '<https://api.github.com/repositories/401025/releases?page=2>; rel="next"', text: '[${_release(h, '0.13.0').text}]'),
      '$adresse?page=2': _Soll(200, text: '[${_release(h, '0.14.0').text}]'),
    });
    final neu = await HttpOverrides.runWithHttpOverrides(
      () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.12.0'), github);
    expect(neu?.version, '0.14.0');
    expect(github.gefragt, [adresse, '$adresse?page=2']);
    for (final a in github.gefragt) {
      expect(updateGesperrt(Uri.parse(a), download: false), isNull);
    }
  });

  test('Nightly findet die Paketnamen des Release-Workflows auf allen Plattformen', () async {
    const h = 'Moodle-in-Niedersachsene-V/moocp';
    const version = '0.13.0-nightly.20261124.2';
    final adresse = releaseAbfrage(h, nightly: true).toString();
    for (final paket in [null, ...UpdatePaket.values]) {
      final name = paket?.dateiname(version) ?? installerName(version);
      final github = _GitHub({adresse: _Soll(200, text: '[${_releaseMit(h, version, name).text}]')});
      final neu = await HttpOverrides.runWithHttpOverrides(
        () => Update(Protokoll(), kanal: UpdateKanal.nightly, paket: paket).pruefen('0.12.0'), github);
      expect(neu?.version, '0.13.0.20261124.2');
      expect(neu?.dateiname, name);
      expect(neu?.datei.path, endsWith('/$name'));
    }
  });

  for (final kanal in UpdateKanal.values) {
    test('${kanal.name}: ETag ohne brauchbaren Seiteninhalt fordert eine vollständige Antwort an', () async {
      const h = 'Moodle-in-Niedersachsene-V/moocp';
      final adresse = releaseAbfrage(h, nightly: kanal == UpdateKanal.nightly).toString();
      for (final unbrauchbar in [null, 'kein JSON', '{}']) {
        final inhalt = _release(h, '0.13.0').text;
        final github = _GitHub({adresse: _Soll(200, etag: '"alt"',
          text: kanal == UpdateKanal.nightly ? '[$inhalt]' : inhalt)});
        final neu = await HttpOverrides.runWithHttpOverrides(
          () => Update(Protokoll(), kanal: kanal, etags: {adresse: '"alt"'},
            seiten: unbrauchbar == null ? {} : {adresse: unbrauchbar}).pruefen('0.12.0'), github);
        expect(neu?.version, '0.13.0');
        expect(github.gesendet.single.containsKey(HttpHeaders.ifNoneMatchHeader), isFalse);
      }
    });

    test('${kanal.name}: nicht lesbarer Tag wird gemeldet und nicht als ETag gemerkt', () async {
      final adresse = releaseAbfrage('Moodle-in-Niedersachsene-V/moocp', nightly: kanal == UpdateKanal.nightly).toString();
      final release = {'tag_name': 'v0.13.0-nightly.unlesbar', 'assets': []};
      final github = _GitHub(kanal == UpdateKanal.nightly ? {
        adresse: _Soll(200, etag: '"gueltig"', link: '<$adresse?page=2>; rel="next"',
          text: '[${_release('Moodle-in-Niedersachsene-V/moocp', '0.13.0').text}]'),
        '$adresse?page=2': _Soll(200, etag: '"ungueltig"', text: jsonEncode([release])),
      } : {adresse: _Soll(200, etag: '"ungueltig"', text: jsonEncode(release))});
      final etags = <String, String>{};
      final seiten = <String, String>{};
      await expectLater(HttpOverrides.runWithHttpOverrides(
        () => Update(Protokoll(), kanal: kanal, etags: etags, seiten: seiten).pruefen('0.12.0'), github),
        throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'Meldung', contains('v0.13.0-nightly.unlesbar'))));
      expect(etags, isEmpty);
      expect(seiten, isEmpty);
    });

    test('${kanal.name}: fehlender Installer wird nicht als gültige ETag-Antwort gespeichert', () async {
      final adresse = releaseAbfrage('Moodle-in-Niedersachsene-V/moocp', nightly: kanal == UpdateKanal.nightly).toString();
      final inhalt = {'tag_name': 'v0.13.0', 'assets': []};
      final github = _GitHub({adresse: _Soll(200, etag: '"ohne-installer"',
        text: jsonEncode(kanal == UpdateKanal.nightly ? [inhalt] : inhalt))});
      final e = Einstellungen();
      await expectLater(HttpOverrides.runWithHttpOverrides(
        () => Update(Protokoll(), kanal: kanal, etags: e.updateEtags, seiten: e.updateSeiten).pruefen('0.12.0'), github),
        throwsA(isA<UpdateFehler>()));
      expect(e.updateEtags, isEmpty);
      expect(e.updateSeiten, isEmpty);
    });
  }

  for (final link in [
    '<https://api.github.com/repos/fremd/moocp/releases?page=2>; rel="next"',
    '<https://fremd.example/repositories/401025/releases?page=2>; rel="next"',
    '<https://api.github.com/repositories/401025/releases?page=3>; rel="next"',
    '<https://api.github.com/repositories/401025/releases?page=2&extra=1>; rel="next"',
    '<https://api.github.com/repositories/401025/releases?page=2; rel="next"',
    '<%>; rel="next"',
  ]) {
    test('Nightly weist fremde oder unbrauchbare Weiter-Links ab: $link', () async {
      const h = 'Moodle-in-Niedersachsene-V/moocp';
      final adresse = releaseAbfrage(h, nightly: true).toString();
      final github = _GitHub({adresse: _Soll(200, text: '[${_release(h, '0.13.0').text}]', link: link)});
      await expectLater(HttpOverrides.runWithHttpOverrides(
        () => Update(Protokoll(), kanal: UpdateKanal.nightly).pruefen('0.12.0'), github),
        throwsA(isA<UpdateFehler>()));
      expect(github.gefragt, [adresse]);
    });
  }

  group('Welche Adresse gilt', () {
    test('hat der Verein ein Release, wird die alte Adresse nicht gefragt', () async {
      final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.11.0')});
      final neu = await pruefen(github);
      expect(neu?.version, '0.11.0');
      expect(neu?.datei.path, startsWith('/Moodle-in-Niedersachsene-V/moocp/'));
      expect(github.gefragt, [_verein]);
    });

    test('ohne Release beim Verein gilt die alte Adresse', () async {
      final github = _GitHub({
        _verein: _Soll(404),
        _alt: _release('topse/moocp', '0.11.0'),
      });
      final neu = await pruefen(github);
      expect(neu?.version, '0.11.0');
      expect(neu?.datei.path, startsWith('/topse/moocp/'));
    });
  });

  group('Wann keine Adresse mehr taugt', () {
    test('beide 404', () async {
      final github = _GitHub({_verein: _Soll(404), _alt: _Soll(404)});
      await expectLater(pruefen(github), throwsA(isA<UpdateAdressenWeg>()));
    });

    test('Umleitung innerhalb der API, wie bei einem umgezogenen Repository', () async {
      final umzug = 'https://api.github.com/repositories/401025/releases/latest';
      final github = _GitHub({
        _verein: _Soll(301, ort: umzug),
        _alt: _Soll(301, ort: umzug),
      });
      await expectLater(pruefen(github), throwsA(isA<UpdateAdressenWeg>()));
      expect(github.gefragt, isNot(contains(umzug)), reason: 'das Ziel steht nicht auf der Liste');
    });
  });

  group('Was nichts über die Adressen sagt', () {
    Matcher nurFehler = throwsA(allOf(isA<UpdateFehler>(), isNot(isA<UpdateAdressenWeg>())));

    for (final status in [403, 429, 500, 503]) {
      test('$status: keine Warnung, und die alte Adresse wird nicht gefragt', () async {
        final github = _GitHub({_verein: _Soll(status)});
        await expectLater(pruefen(github), nurFehler);
        expect(github.gefragt, [_verein]);
      });
    }

    test('kein Netz bei der zweiten Adresse', () async {
      final github = _GitHub({
        _verein: _Soll(404),
        _alt: _Soll(0, fehler: const SocketException('kein Netz')),
      });
      await expectLater(pruefen(github), nurFehler);
    });

    test('ein Schulproxy leitet auf seine Anmeldeseite um', () async {
      final github = _GitHub({_verein: _Soll(302, ort: 'http://proxy.schule.example/anmelden')});
      await expectLater(pruefen(github), nurFehler);
    });
  });

  group('Rückkehr in den Einstellungen', () {
    late HttpOverrides? vorher;
    setUp(() => vorher = HttpOverrides.current);
    tearDown(() => HttpOverrides.global = vorher);
    for (final paket in UpdatePaket.values) {
      testWidgets('${paket.name}: Rückkehr fragt ohne Zustimmung und öffnet nur nach Klick das stabile Paket', (tester) async {
        final name = paket.dateiname('0.12.0');
        final github = _GitHub({_verein: _releaseMit('Moodle-in-Niedersachsene-V/moocp', '0.12.0', name)});
        HttpOverrides.global = github;
        final e = _Einstellungen()..updatePruefen = false;
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        final geoeffnet = <Uri>[];
        final ergebnis = updateSchritt(tester.element(find.byType(Scaffold)),
          einstellungen: e, protokoll: Protokoll(), eigene: '0.13.0.20261124.1',
          rueckkehrStabil: true, paket: paket, imBrowserOeffnen: (a) async => geoeffnet.add(a));
        await tester.pumpAndSettle();
        expect(github.gefragt, isEmpty);
        await tester.tap(find.text('Jetzt suchen'));
        await tester.pumpAndSettle();
        expect(find.text('Version 0.12.0 ist verfügbar'), findsOneWidget);
        expect(geoeffnet, isEmpty);
        await tester.tap(find.text('Update herunterladen'));
        await tester.pumpAndSettle();
        expect(geoeffnet.single.path, endsWith('/$name'));
        expect(await ergebnis, isFalse);
        expect(e.updatePruefen, isFalse);
        expect(github.gefragt, [_verein]);
      });
    }

    // Linux (#138): one click in the offer, nothing before it, and nothing
    // without the checksum GitHub names.
    for (final (fall, digest) in [('matching', true), ('wrong', false), ('missing', null)]) {
      testWidgets('self-update with a $fall checksum', (tester) async {
        const h = 'Moodle-in-Niedersachsene-V/moocp';
        final name = UpdatePaket.run.dateiname('0.12.0');
        final url = 'https://github.com/$h/releases/download/v0.12.0/$name';
        final github = _GitHub({
          _verein: _Soll(200, text: jsonEncode({
            'tag_name': 'v0.12.0',
            'assets': [
              {
                'name': name,
                'browser_download_url': url,
                if (digest != null) 'digest': 'sha256:${sha256.convert(utf8.encode(digest ? 'paket' : 'anderes'))}',
              }
            ],
          })),
          url: _Soll(200, text: 'paket'),
        });
        HttpOverrides.global = github;
        final heim = Directory.systemTemp.createTempSync('moocp_selbst_dialog_');
        addTearDown(() => heim.deleteSync(recursive: true));
        final gestartet = <String>[];
        final selbst = SelfUpdate.forPackage(UpdatePaket.run,
            linux: true,
            program: '${heim.path}/opt/moocp',
            environment: {'XDG_RUNTIME_DIR': heim.path},
            starter: (programm, argumente, {modus = ProcessStartMode.normal, dazu = const {}}) async {
          gestartet.add(programm);
          return _Prozess();
        })!;
        final e = _Einstellungen()..updatePruefen = true;
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        final ergebnis = updateSchritt(tester.element(find.byType(Scaffold)),
            einstellungen: e, protokoll: Protokoll(), eigene: '0.11.0',
            paket: UpdatePaket.run, selfUpdate: selbst);
        await tester.pumpAndSettle();
        expect(gestartet, isEmpty);
        expect(github.gefragt, [_verein]);
        await tester.runAsync(() async {
          await tester.tap(find.text('Herunterladen und installieren'));
          await Future<void>.delayed(const Duration(milliseconds: 500));
        });
        await tester.pumpAndSettle();
        if (digest == true) {
          expect(await ergebnis, isTrue);
          expect(gestartet, ['/bin/sh']);
          expect(e.updateErwartet, '0.12.0');
        } else {
          expect(find.textContaining('Prüfsumme'), findsOneWidget);
          expect(gestartet, isEmpty);
          expect(e.updateErwartet, isNull);
          await tester.tap(find.text('Jetzt nicht'));
          await tester.pumpAndSettle();
          expect(await ergebnis, isFalse);
        }
      }, skip: !Platform.isLinux);
    }

    testWidgets('Rückkehr-Zustimmung erfordert Mausklick und bleibt nach Abbrechen erneut erreichbar', (tester) async {
      final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.12.0')});
      HttpOverrides.global = github;
      final e = _Einstellungen()..updateKanal = UpdateKanal.nightly..updatePruefen = false;
      await tester.pumpWidget(MaterialApp(home: EinstellungenDialog(
        einstellungen: e, protokoll: Protokoll(), eigene: '0.13.0.20261124.1',
        updateMoeglich: true, sitzungLaeuft: false,
      )));
      await tester.tap(find.byType(DropdownButton<UpdateKanal>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stabil').last);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('Stabile Version suchen?'), findsOneWidget);
      Focus.of(tester.element(find.text('Jetzt suchen'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(github.gefragt, isEmpty);
      expect(find.text('Stabile Version suchen?'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(e.updateKanal, UpdateKanal.stabil);
      expect(github.gefragt, isEmpty);
      await tester.tap(find.text('Stabile Version erneut suchen'));
      await tester.pumpAndSettle();
      expect(find.text('Stabile Version suchen?'), findsOneWidget);
      expect(github.gefragt, isEmpty);
      await tester.tap(find.text('Jetzt suchen'));
      await tester.pumpAndSettle();
      expect(find.text('Version 0.12.0 ist verfügbar'), findsOneWidget);
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();
      expect(e.updatePruefen, isFalse);
      expect(github.gefragt, [_verein]);
    });

    for (final fall in ['Netzfehler', 'Paket fehlt', 'Keine stabile Version']) {
      testWidgets('$fall: Gescheiterte Rückkehr bleibt sichtbar und lässt sich nach Fehler und Ablehnung erneut starten', (tester) async {
        final github = _GitHub({
          _verein: fall == 'Netzfehler' ? _Soll(503) : fall == 'Paket fehlt'
              ? _release('Moodle-in-Niedersachsene-V/moocp', '0.12.0') : _Soll(404),
          _alt: _Soll(404),
        });
        HttpOverrides.global = github;
        final e = _Einstellungen()..updateKanal = UpdateKanal.nightly;
        await tester.pumpWidget(MaterialApp(home: EinstellungenDialog(
          einstellungen: e, protokoll: Protokoll(), eigene: '0.13.0.20261124.1',
          updateMoeglich: true, updatePaket: UpdatePaket.dmg, sitzungLaeuft: false,
        )));
        await tester.tap(find.byType(DropdownButton<UpdateKanal>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stabil').last);
        await tester.pumpAndSettle();
        expect(find.text('Nach Updates gesucht'), findsOneWidget);
        expect(find.textContaining(switch (fall) {
          'Netzfehler' => '503',
          'Paket fehlt' => 'für dieses System derzeit nicht verfügbar',
          _ => 'keine stabile Version',
        }), findsOneWidget);
        await tester.tap(find.text('Schließen').last);
        await tester.pumpAndSettle();
        github.antworten[_verein] = _releaseMit('Moodle-in-Niedersachsene-V/moocp', '0.12.0', 'moocp_0.12.0_macos.dmg');
        await tester.tap(find.text('Stabile Version erneut suchen'));
        await tester.pumpAndSettle();
        expect(find.text('Version 0.12.0 ist verfügbar'), findsOneWidget);
        await tester.tap(find.text('Jetzt nicht'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Jetzt nach Updates suchen'));
        await tester.pumpAndSettle();
        expect(find.text('Version 0.12.0 ist verfügbar'), findsNothing);
        await tester.tap(find.text('Schließen').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stabile Version erneut suchen'));
        await tester.pumpAndSettle();
        expect(find.text('Version 0.12.0 ist verfügbar'), findsOneWidget);
        await tester.tap(find.text('Jetzt nicht'));
        await tester.pumpAndSettle();
        expect(e.updateKanal, UpdateKanal.stabil);
      });
    }

    testWidgets('Kanalwechsel bietet sofort Stabil an, normale Suche danach nicht', (tester) async {
      final github = _GitHub({_verein: _release('Moodle-in-Niedersachsene-V/moocp', '0.12.0')});
      HttpOverrides.global = github;
      final e = _Einstellungen()..updateKanal = UpdateKanal.nightly;
      await tester.pumpWidget(MaterialApp(home: EinstellungenDialog(
        einstellungen: e, protokoll: Protokoll(), eigene: '0.13.0.20261124.1',
        updateMoeglich: true, sitzungLaeuft: false,
      )));
      await tester.tap(find.byType(DropdownButton<UpdateKanal>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stabil').last);
      await tester.pumpAndSettle();
      expect(find.text('Version 0.12.0 ist verfügbar'), findsOneWidget);
      expect(github.gefragt, [_verein]);
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jetzt nach Updates suchen'));
      await tester.pumpAndSettle();
      expect(find.text('Version 0.12.0 ist verfügbar'), findsNothing);
      expect(find.textContaining('ist die neueste Version.'), findsOneWidget);
    });
  });

  group('Was die Lehrkraft sieht', () {
    late HttpOverrides? vorher;
    setUp(() => vorher = HttpOverrides.current);
    tearDown(() => HttpOverrides.global = vorher);

    Future<void> lauf(WidgetTester tester, _GitHub github, {bool manuell = false, UpdateKanal kanal = UpdateKanal.stabil, Einstellungen? einstellungen}) async {
      HttpOverrides.global = github;
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      unawaited(updateSchritt(
        context,
        einstellungen: einstellungen ?? (_Einstellungen()..updateKanal = kanal),
        protokoll: Protokoll(),
        eigene: '0.10.0',
        manuell: manuell,
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('Nightly prüft bei unveränderter erster Seite auch die geänderte zweite Seite', (tester) async {
      const h = 'Moodle-in-Niedersachsene-V/moocp';
      final adresse = releaseAbfrage(h, nightly: true).toString();
      final zweite = '$adresse?page=2';
      final e = _Einstellungen()..updateKanal = UpdateKanal.nightly;
      final github = _GitHub({
        adresse: _Soll(200, etag: '"erste"', link: '<https://api.github.com/repositories/401025/releases?page=2>; rel="next"',
            text: '[${_release(h, '0.13.0').text}]'),
        zweite: _Soll(200, etag: '"zweite-alt"', text: '[${_release(h, '0.12.0').text}]'),
      });
      await lauf(tester, github, einstellungen: e);
      expect(find.text('Version 0.13.0 ist verfügbar'), findsOneWidget);
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();
      github.antworten[zweite] = _Soll(200, etag: '"zweite-neu"', text: '[${_release(h, '0.14.0').text}]');
      await lauf(tester, github, manuell: true, einstellungen: e);
      expect(find.text('Version 0.14.0 ist verfügbar'), findsOneWidget);
      expect(github.gefragt, [adresse, zweite, adresse, zweite]);
      expect(github.gesendet[2][HttpHeaders.ifNoneMatchHeader], '"erste"');
      expect(github.gesendet[3][HttpHeaders.ifNoneMatchHeader], '"zweite-alt"');
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();
      github.antworten[adresse] = _Soll(200, etag: '"erste-neu"', link: '<https://api.github.com/repositories/401025/releases?page=2>; rel="next"',
          text: '[${_release(h, '0.15.0').text}]');
      await lauf(tester, github, manuell: true, einstellungen: e);
      expect(find.text('Version 0.15.0 ist verfügbar'), findsOneWidget);
      expect(github.gefragt, [adresse, zweite, adresse, zweite, adresse, zweite]);
      expect(github.gesendet.last[HttpHeaders.ifNoneMatchHeader], '"zweite-neu"');
    });

    for (final kanal in UpdateKanal.values) {
      for (final downloadFehler in [false, true]) {
        testWidgets('${kanal.name}: manuelle Wiederholung bietet unverändertes Release nach ${downloadFehler ? 'Downloadfehler' : 'Ablehnung'} erneut an', (tester) async {
          const h = 'Moodle-in-Niedersachsene-V/moocp';
          final adresse = releaseAbfrage(h, nightly: kanal == UpdateKanal.nightly).toString();
          const datei = 'https://github.com/$h/releases/download/v0.13.0/moocp_setup_0.13.0.exe';
          final e = _Einstellungen()..updateKanal = kanal;
          final inhalt = _release(h, '0.13.0').text;
          final github = _GitHub({
            adresse: _Soll(200, etag: '"unveraendert"', text: kanal == UpdateKanal.nightly ? '[$inhalt]' : inhalt),
            datei: _Soll(503),
          });
          await lauf(tester, github, einstellungen: e);
          expect(find.text('Version 0.13.0 ist verfügbar'), findsOneWidget);
          if (downloadFehler) {
            await tester.tap(find.text('Herunterladen und installieren'));
            await tester.pumpAndSettle();
            expect(find.text('Nochmal versuchen'), findsOneWidget);
            expect(github.gefragt.last, datei);
          }
          await tester.tap(find.text('Jetzt nicht'));
          await tester.pumpAndSettle();
          await lauf(tester, github, manuell: true, einstellungen: e);
          expect(find.text('Version 0.13.0 ist verfügbar'), findsOneWidget);
          expect(find.textContaining('ist die neueste Version.'), findsNothing);
          expect(github.gesendet.last[HttpHeaders.ifNoneMatchHeader], '"unveraendert"');
          if (downloadFehler) {
            await tester.tap(find.text('Herunterladen und installieren'));
            await tester.pumpAndSettle();
            expect(find.text('Nochmal versuchen'), findsOneWidget);
            expect(github.gefragt.where((a) => a == datei), hasLength(2));
          }
          await tester.tap(find.text('Jetzt nicht'));
          await tester.pumpAndSettle();
        });
      }
    }

    testWidgets('Nightly zeigt die Warnung auch bei leeren Listen', (tester) async {
      await lauf(tester, _GitHub({for (final h in herkuenfte)
        releaseAbfrage(h, nightly: true).toString(): _Soll(200, text: '[]')}), kanal: UpdateKanal.nightly);
      expect(find.text(_warnung), findsOneWidget);
    });

    testWidgets('Nightly bietet die veröffentlichte stabile Version derselben Nummer an', (tester) async {
      const h = 'Moodle-in-Niedersachsene-V/moocp';
      await lauf(tester, _GitHub({releaseAbfrage(h, nightly: true).toString():
        _Soll(200, text: '[${_release(h, '0.13.0-nightly.20261124.1').text},${_release(h, '0.13.0').text}]')}),
        kanal: UpdateKanal.nightly);
      expect(find.text('Version 0.13.0 ist verfügbar'), findsOneWidget);
    });

    testWidgets('die Warnung beim Start, wenn keine Adresse mehr taugt', (tester) async {
      await lauf(tester, _GitHub({_verein: _Soll(404), _alt: _Soll(404)}));
      expect(find.text(_warnung), findsOneWidget);
      expect(find.textContaining('Bitte besorgen Sie sich die aktuelle Version manuell.'), findsOneWidget);
      await tester.tap(find.text('Schließen'));
      await tester.pumpAndSettle();
      expect(find.text(_warnung), findsNothing);
    });

    testWidgets('die Warnung auch bei der Suche von Hand', (tester) async {
      await lauf(tester, _GitHub({_verein: _Soll(404), _alt: _Soll(404)}), manuell: true);
      expect(find.text(_warnung), findsOneWidget);
    });

    testWidgets('beim Start still, wenn GitHub nur gerade nicht will', (tester) async {
      await lauf(tester, _GitHub({_verein: _Soll(403)}));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('bei einem Release das Angebot statt der Warnung', (tester) async {
      await lauf(tester, _GitHub({_verein: _Soll(404), _alt: _release('topse/moocp', '0.11.0')}));
      expect(find.text(_warnung), findsNothing);
      expect(find.text('Version 0.11.0 ist verfügbar'), findsOneWidget);
    });
  });

  group('Mac und Linux: nur Bescheid sagen, mit dem Paket der Installation', () {
    const verein = 'Moodle-in-Niedersachsene-V/moocp';
    _Soll releaseMitPaketen(String version, List<String> namen) => _Soll(200,
        text: jsonEncode({
          'tag_name': 'v$version',
          'body': '- Neu: etwas',
          'assets': [
            for (final n in namen)
              {'name': n, 'browser_download_url': 'https://github.com/$verein/releases/download/v$version/$n'}
          ],
        }));
    const alle = [
      'moocp_setup_0.11.0.exe',
      'moocp_setup_0.11.0.run',
      'moocp_0.11.0-x86_64.AppImage',
      'moocp_0.11.0_amd64.deb',
      'moocp_0.11.0_macos.dmg',
    ];

    test('jedes Paket findet seine eigene Datei, nicht den Installer für Windows', () async {
      for (final paket in UpdatePaket.values) {
        final github = _GitHub({_verein: releaseMitPaketen('0.11.0', alle)});
        final neu = await HttpOverrides.runWithHttpOverrides(
            () => Update(Protokoll(), paket: paket).pruefen('0.10.0'), github);
        expect(neu?.dateiname, paket.dateiname('0.11.0'), reason: '$paket');
        expect(neu?.datei.toString(),
            'https://github.com/$verein/releases/download/v0.11.0/${paket.dateiname('0.11.0')}');
        expect(neu?.beschreibung, '- Neu: etwas');
      }
    });

    test('ohne Paket für dieses System gibt es keine neue Version, und das steht im Protokoll', () async {
      final protokoll = Protokoll();
      final github = _GitHub({_verein: releaseMitPaketen('0.11.0', ['moocp_setup_0.11.0.exe'])});
      final neu = await HttpOverrides.runWithHttpOverrides(
          () => Update(protokoll, paket: UpdatePaket.dmg).pruefen('0.10.0'), github);
      expect(neu, isNull);
      expect(protokoll.eintraege.map((e) => e.text),
          contains('Update: Version 0.11.0 hat kein Paket moocp_0.11.0_macos.dmg für dieses System'));
    });

    test('die Datei muss aus einer Herkunft der Liste kommen', () async {
      final github = _GitHub({
        _verein: _Soll(200,
            text: jsonEncode({
              'tag_name': 'v0.11.0',
              'assets': [
                {
                  'name': 'moocp_0.11.0_macos.dmg',
                  'browser_download_url': 'https://github.com/fremd/moocp/releases/download/v0.11.0/moocp_0.11.0_macos.dmg',
                }
              ],
            })),
      });
      await expectLater(
          HttpOverrides.runWithHttpOverrides(
              () => Update(Protokoll(), paket: UpdatePaket.dmg).pruefen('0.10.0'), github),
          throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('nicht erlaubt'))));
    });

    group('der Dialog', () {
      late HttpOverrides? vorher;
      setUp(() => vorher = HttpOverrides.current);
      tearDown(() => HttpOverrides.global = vorher);

      Future<(List<Uri>, Future<bool>)> lauf(WidgetTester tester) async {
        HttpOverrides.global = _GitHub({_verein: releaseMitPaketen('0.11.0', alle)});
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        final context = tester.element(find.byType(Scaffold));
        final geoeffnet = <Uri>[];
        final ergebnis = updateSchritt(
          context,
          einstellungen: _Einstellungen(),
          protokoll: Protokoll(),
          eigene: '0.10.0',
          paket: UpdatePaket.dmg,
          imBrowserOeffnen: (a) async => geoeffnet.add(a),
        );
        await tester.pumpAndSettle();
        return (geoeffnet, ergebnis);
      }

      testWidgets('zeigt die Neuerungen und öffnet mit „Update herunterladen" die DMG im Browser',
          (tester) async {
        final (geoeffnet, ergebnis) = await lauf(tester);
        expect(find.text('Version 0.11.0 ist verfügbar'), findsOneWidget);
        expect(find.text('- Neu: etwas'), findsOneWidget);
        expect(find.text('Herunterladen und installieren'), findsNothing);
        await tester.tap(find.text('Update herunterladen'));
        await tester.pumpAndSettle();
        expect(geoeffnet, [Uri.parse('https://github.com/$verein/releases/download/v0.11.0/moocp_0.11.0_macos.dmg')]);
        expect(await ergebnis, isFalse, reason: 'die App beendet sich nicht');
      });

      testWidgets('„Jetzt nicht" öffnet nichts', (tester) async {
        final (geoeffnet, ergebnis) = await lauf(tester);
        await tester.tap(find.text('Jetzt nicht'));
        await tester.pumpAndSettle();
        expect(geoeffnet, isEmpty);
        expect(await ergebnis, isFalse);
      });
    });
  });

  group('Eine andere Liste von Herkünften und ein anderes Namensmuster', () {
    const erste = 'beispiel-org/zusatz';
    const zweite = 'beispiel-org/zusatz-alt';
    final abfrageErste = releaseAbfrage(erste).toString();
    final abfrageZweite = releaseAbfrage(zweite).toString();
    const quellen = [erste, zweite];
    const anfang = 'zusatz_setup';

    Future<NeueVersion?> pruefenMit(_GitHub github,
            {List<String> liste = quellen, String eigene = '1.0.0'}) =>
        HttpOverrides.runWithHttpOverrides(
            () => Update(Protokoll(), quellen: liste, installerAnfang: anfang).pruefen(eigene), github);

    _Soll release(String herkunft, String version) =>
        _releaseMit(herkunft, version, '${anfang}_$version.exe');

    test('die erste Herkunft zuerst; hat sie ein Release, wird die zweite nicht gefragt', () async {
      final github = _GitHub({abfrageErste: release(erste, '1.2.0')});
      final neu = await pruefenMit(github);
      expect(neu?.version, '1.2.0');
      expect(neu?.dateiname, 'zusatz_setup_1.2.0.exe');
      expect(neu?.datei.path, startsWith('/$erste/'));
      expect(github.gefragt, [abfrageErste]);
    });

    test('ohne Release bei der ersten gilt die zweite, die von moocp werden nie gefragt', () async {
      final github = _GitHub({abfrageErste: _Soll(404), abfrageZweite: release(zweite, '1.2.0')});
      final neu = await pruefenMit(github);
      expect(neu?.datei.path, startsWith('/$zweite/'));
      expect(github.gefragt, [abfrageErste, abfrageZweite]);
      expect(github.gefragt, isNot(contains(_verein)));
      expect(github.gefragt, isNot(contains(_alt)));
    });

    test('ist die laufende Version schon die neueste, gibt es nichts Neues', () async {
      final github = _GitHub({abfrageErste: release(erste, '1.2.0')});
      expect(await pruefenMit(github, eigene: '1.2.0'), isNull);
    });

    test('keine Herkunft der Liste mehr: die Warnung, nach genau diesen Anfragen', () async {
      final github = _GitHub({abfrageErste: _Soll(404), abfrageZweite: _Soll(410)});
      await expectLater(pruefenMit(github), throwsA(isA<UpdateAdressenWeg>()));
      expect(github.gefragt, [abfrageErste, abfrageZweite]);
    });

    test('Umleitung innerhalb der API: diese Herkunft taugt nicht mehr, die nächste wird gefragt', () async {
      const umzug = 'https://api.github.com/repositories/401025/releases/latest';
      final github = _GitHub({
        abfrageErste: _Soll(301, ort: umzug),
        abfrageZweite: release(zweite, '1.2.0'),
      });
      final neu = await pruefenMit(github);
      expect(neu?.datei.path, startsWith('/$zweite/'));
      expect(github.gefragt, isNot(contains(umzug)), reason: 'das Ziel steht nicht auf der Liste');
    });

    test('was nichts über die Adressen sagt, ist keine Warnung, und die zweite wird nicht gefragt', () async {
      final github = _GitHub({abfrageErste: _Soll(403)});
      await expectLater(pruefenMit(github),
          throwsA(allOf(isA<UpdateFehler>(), isNot(isA<UpdateAdressenWeg>()))));
      expect(github.gefragt, [abfrageErste]);
    });

    test('der Installer muss aus einer Herkunft der Liste kommen', () async {
      // Ein Release, das auf den Installer eines anderen Repositorys zeigt.
      final github = _GitHub({
        abfrageErste: _Soll(200,
            text: jsonEncode({
              'tag_name': 'v1.2.0',
              'assets': [
                {
                  'name': 'zusatz_setup_1.2.0.exe',
                  'browser_download_url':
                      'https://github.com/topse/moocp/releases/download/v1.2.0/zusatz_setup_1.2.0.exe',
                }
              ],
            })),
      });
      await expectLater(
          pruefenMit(github),
          throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('nicht erlaubt'))));
    });

    test('der Installer wird nach dem Namensmuster gesucht, nicht nach dem von moocp', () async {
      final github = _GitHub({
        abfrageErste: _releaseMit(erste, '1.2.0', 'moocp_setup_1.2.0.exe'),
      });
      await expectLater(
          pruefenMit(github),
          throwsA(isA<UpdateFehler>()
              .having((e) => e.meldung, 'meldung', contains('zusatz_setup_1.2.0.exe'))));
    });

    test('ohne Herkunft oder mit einem Namen, der keine ist, wird nichts gefragt', () async {
      for (final liste in [
        <String>[],
        ['x/y/../../../users/z'],
        [erste, 'topse/moocp?x=1'],
      ]) {
        final github = _GitHub({abfrageErste: release(erste, '1.2.0')});
        await expectLater(pruefenMit(github, liste: liste),
            throwsA(allOf(isA<UpdateFehler>(), isNot(isA<UpdateAdressenWeg>()))),
            reason: '$liste');
        expect(github.gefragt, isEmpty, reason: '$liste');
      }
    });

    test('der Download folgt der Umleitung auf den Speicherdienst, aber nur aus der Liste', () async {
      final github = _GitHub({
        'https://github.com/$erste/releases/download/v1.2.0/zusatz_setup_1.2.0.exe':
            _Soll(302, ort: 'https://objects.githubusercontent.com/x?token=abc'),
        'https://objects.githubusercontent.com/x?token=abc': _Soll(200, text: 'Installer'),
      });
      final neu = NeueVersion(
        version: 'nur-fuer-den-test',
        datei: Uri.parse('https://github.com/$erste/releases/download/v1.2.0/zusatz_setup_1.2.0.exe'),
        dateiname: 'zusatz_setup_1.2.0.exe',
      );
      addTearDown(() => wegwerfen(installerDatei(neu.version)));
      final datei = await HttpOverrides.runWithHttpOverrides(
          () => Update(Protokoll(), quellen: quellen, installerAnfang: anfang)
              .herunterladen(neu, (_, _) {}),
          github);
      expect(datei.readAsStringSync(), 'Installer');

      // Dieselbe Adresse bei einem Update, das sie nicht in der Liste hat.
      final fremd = _GitHub({});
      await expectLater(
          HttpOverrides.runWithHttpOverrides(
              () => Update(Protokoll(), quellen: const ['andere-org/zusatz'], installerAnfang: anfang)
                  .herunterladen(neu, (_, _) {}),
              fremd),
          throwsA(isA<UpdateFehler>()));
      expect(fremd.gefragt, isEmpty);
    });
  });

  group('Die Update-Prüfung eines Plugins', () {
    // Die Prüfung von moocp mit den Repositorys aus der Beschreibungsdatei
    // (plugin/plugin_update.dart, pluginUpdate). Erfundene Repositorys.
    PluginBeschreibung beschreibung(String name, String kurzname, List<String> quellen, {String version = '1.0.0'}) =>
        PluginBeschreibung.ausJson({
          'name': name,
          'shortName': kurzname,
          'version': version,
          'apiVersion': 3,
          'program': 'plugin.exe',
          'publisher': 'Beispiel-Projekt',
          'updateSources': quellen,
        });

    const erste = 'beispiel-org/beispiel-plugin';
    const zweite = 'beispiel-alt/beispiel-plugin';
    final b = beschreibung('Beispiel', 'beispiel', const [erste, zweite]);

    Future<NeueVersion?> pruefenMit(_GitHub github, {PluginBeschreibung? fuer}) =>
        HttpOverrides.runWithHttpOverrides(() {
          final x = fuer ?? b;
          return pluginUpdate(x, Protokoll()).pruefen(x.version);
        }, github);

    final ziel = aktuellesPluginSystem()!;
    String archiv(String kurzname, String version) => pluginArchivName(kurzname, ziel.system, ziel.arch, version);

    test('in der Reihenfolge der Beschreibungsdatei; hat das erste ein Release, wird das zweite nicht gefragt', () async {
      final datei = archiv('beispiel', '1.1.0');
      final github = _GitHub({releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', datei)});
      final neu = await pruefenMit(github);
      expect(neu?.dateiname, datei);
      expect(neu?.pruefsummeDatei?.path, endsWith('/$datei.sha256'));
      expect(github.gefragt, [releaseAbfrage(erste).toString()]);
    });

    test('ohne Archiv für das System nimmt sie das für alle Systeme, sonst das für das System', () async {
      final alle = pluginArchivNameAlle('beispiel', '1.1.0');
      final nurAlle = _GitHub({releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', alle)});
      final neu = await pruefenMit(nurAlle);
      expect(neu?.dateiname, alle);
      expect(neu?.pruefsummeDatei?.path, endsWith('/$alle.sha256'));

      final beide = _GitHub({
        releaseAbfrage(erste).toString(): _Soll(200,
            text: jsonEncode({
              'tag_name': 'v1.1.0',
              'assets': [
                for (final name in [alle, archiv('beispiel', '1.1.0')]) ...[
                  for (final n in [name, '$name.sha256'])
                    {'name': n, 'browser_download_url': 'https://github.com/$erste/releases/download/v1.1.0/$n'},
                ],
              ],
            })),
      });
      expect((await pruefenMit(beide))?.dateiname, archiv('beispiel', '1.1.0'), reason: 'das für das System geht vor');

      final zip = _GitHub({releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', 'beispiel_1.1.0.zip')});
      expect(await pruefenMit(zip), isNull, reason: '.zip wird nicht mehr gesucht');
    });

    test('das zweite nur ohne Release im ersten, nie die höchste Version über beide, nie die Repositorys von moocp', () async {
      final github = _GitHub({
        releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', archiv('beispiel', '1.1.0')),
        releaseAbfrage(zweite).toString(): _releaseMitArchiv(zweite, '9.0.0', archiv('beispiel', '9.0.0')),
      });
      expect((await pruefenMit(github))?.version, '1.1.0', reason: 'das erste gilt, auch wenn das zweite höher ist');

      final ohneErstes = _GitHub({
        releaseAbfrage(erste).toString(): _Soll(404),
        releaseAbfrage(zweite).toString(): _releaseMitArchiv(zweite, '1.2.0', archiv('beispiel', '1.2.0')),
      });
      final neu = await pruefenMit(ohneErstes);
      expect(neu?.datei.path, startsWith('/$zweite/'));
      expect(ohneErstes.gefragt, [releaseAbfrage(erste).toString(), releaseAbfrage(zweite).toString()]);
      expect(ohneErstes.gefragt, isNot(contains(_verein)));
      expect(ohneErstes.gefragt, isNot(contains(_alt)));
    });

    test('das Archiv muss aus einem Repository des Plugins kommen, nicht aus dem von moocp', () async {
      final datei = archiv('beispiel', '1.1.0');
      final github = _GitHub({
        releaseAbfrage(erste).toString(): _Soll(200,
            text: jsonEncode({
              'tag_name': 'v1.1.0',
              'assets': [
                {
                  'name': datei,
                  'browser_download_url':
                      'https://github.com/topse/moocp/releases/download/v1.1.0/$datei',
                },
                {
                  'name': '$datei.sha256',
                  'browser_download_url':
                      'https://github.com/$erste/releases/download/v1.1.0/$datei.sha256',
                },
              ],
            })),
      });
      await expectLater(pruefenMit(github),
          throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('nicht erlaubt'))));
    });

    test('fehlt .sha256 im Release, bricht die Update-Prüfung mit Fehler ab', () async {
      final datei = archiv('beispiel', '1.1.0');
      final github = _GitHub({
        releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', datei, mitSha256: false),
      });
      await expectLater(
        pruefenMit(github),
        throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('.sha256'))),
      );
    });

    test('herunterladen lädt Archiv samt .sha256 und weist falsche Prüfsumme ab', () async {
      final datei = archiv('beispiel', '1.1.0');
      final inhalt = 'archiv-inhalt';
      final digest = sha256.convert(utf8.encode(inhalt)).toString();
      final zipUrl = 'https://github.com/$erste/releases/download/v1.1.0/$datei';
      final shaUrl = '$zipUrl.sha256';

      final gut = _GitHub({
        releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', datei),
        zipUrl: _Soll(200, text: inhalt),
        shaUrl: _Soll(200, text: '$digest  $datei\n'),
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final u = pluginUpdate(b, Protokoll());
        final neu = (await u.pruefen(b.version))!;
        final geladen = await u.herunterladen(neu, (_, _) {});
        try {
          expect(geladen.existsSync(), isTrue);
          expect(geladen.readAsStringSync(), inhalt);
          expect(File('${geladen.path}.sha256').existsSync(), isTrue);
        } finally {
          geladen.parent.deleteSync(recursive: true);
        }
      }, gut);

      final falsch = _GitHub({
        releaseAbfrage(erste).toString(): _releaseMitArchiv(erste, '1.1.0', datei),
        zipUrl: _Soll(200, text: inhalt),
        shaUrl: _Soll(200, text: '${'0' * 64}  $datei\n'),
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final u = pluginUpdate(b, Protokoll());
        final neu = (await u.pruefen(b.version))!;
        await expectLater(
          u.herunterladen(neu, (_, _) {}),
          throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('Prüfsumme'))),
        );
      }, falsch);
    });

    test('ein scheiterndes Plugin-Update neben einem funktionierenden, über die echte Prüfung', () async {
      final wurzel = Directory.systemTemp.createTempSync('moocp_plugin_update_');
      addTearDown(() => wurzel.deleteSync(recursive: true));
      for (final (ordner, name, kurzname, quelle) in [
        ('a', 'Alpha', 'alpha', 'beispiel-org/alpha'),
        ('b', 'Beta', 'beta', 'beispiel-org/beta'),
      ]) {
        final d = Directory('${wurzel.path}/$ordner')..createSync();
        File('${d.path}/plugin.json').writeAsStringSync(jsonEncode({
          'name': name,
          'shortName': kurzname,
          'version': '1.0.0',
          'apiVersion': 3,
          'program': 'plugin.exe',
          'publisher': 'Beispiel-Projekt',
          'updateSources': [quelle],
        }));
        File('${d.path}/plugin.exe').writeAsStringSync(name);
      }
      final einstellungen = _Einstellungen();
      final protokoll = Protokoll();
      final plugins = await Plugins.laden(einstellungen, protokoll, wurzel);
      for (final e in plugins.eintraege) {
        await plugins.entscheiden(e, zugestimmt: true, profile: {'standard'});
      }
      final github = _GitHub({
        releaseAbfrage('beispiel-org/alpha').toString(): _Soll(503),
        releaseAbfrage('beispiel-org/beta').toString():
            _releaseMitArchiv('beispiel-org/beta', '1.1.0', archiv('beta', '1.1.0')),
      });
      final angeboten = <String>[];
      final ergebnis = await HttpOverrides.runWithHttpOverrides(
          () => pluginsPruefen(
                plugins: plugins,
                einstellungen: einstellungen,
                protokoll: protokoll,
                updatefaehig: true,
                moocpUpdateMoeglich: true,
                appVersion: '0.11.0',
                dialoge: _PluginDialoge(angeboten),
              ),
          github);
      expect(angeboten, ['Beta 1.1.0']);
      expect(ergebnis.beenden, isFalse);
      expect(protokoll.eintraege.map((e) => e.text),
          contains('Plugin „Alpha“: Update nicht möglich (GitHub antwortet mit 503.)'));
      expect(github.gefragt, [
        releaseAbfrage('beispiel-org/alpha').toString(),
        releaseAbfrage('beispiel-org/beta').toString(),
      ]);
    });
  });

  group('Was die Lehrkraft bei einem Plugin sieht', () {
    PluginEintrag eintrag(SchnittstellenUrteil urteil) {
      final b = PluginBeschreibung.ausJson({
        'name': 'Beispiel',
        'shortName': 'beispiel',
        'version': '1.0.0',
        'apiVersion': urteil == SchnittstellenUrteil.moocpZuAlt ? 3 : 1,
        'program': 'plugin.exe',
        'publisher': 'Beispiel-Projekt',
      });
      return PluginEintrag(
        ordner: 'beispiel',
        pfad: '/nirgends',
        beschreibung: b,
        pruefsumme: 'x',
        fehler: schnittstelleGrund(urteil, b.schnittstelle),
        unpassend: urteil,
      );
    }

    Future<bool?> zeigen(WidgetTester tester, Widget dialog) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      bool? antwort;
      unawaited(showDialog<bool>(context: context, builder: (_) => dialog).then((a) => antwort = a));
      await tester.pumpAndSettle();
      return antwort;
    }

    testWidgets('moocp zu alt: welche Seite, und das Angebot, nach moocp zu suchen', (tester) async {
      await zeigen(tester, PluginSchnittstelleDialog(eintrag: eintrag(SchnittstellenUrteil.moocpZuAlt), moocpUpdate: true));
      expect(find.text('Plugin „Beispiel“ bleibt aus'), findsOneWidget);
      expect(find.textContaining('moocp ist zu alt'), findsOneWidget);
      expect(find.text('Nach einem Update von moocp suchen'), findsOneWidget);
      expect(find.text('Ohne das Plugin weiter'), findsOneWidget);
    });

    testWidgets('Plugin zu alt mit gefundenem Update: das Angebot des Plugins', (tester) async {
      final e = eintrag(SchnittstellenUrteil.pluginZuAlt);
      final p = PluginUpdatePruefung(e, pluginUpdate(e.beschreibung!, Protokoll()),
          neu: NeueVersion(version: '2.0.0', datei: Uri.parse('https://github.com/x/y'), dateiname: 'beispiel_setup_2.0.0.exe'));
      await zeigen(tester, PluginSchnittstelleDialog(eintrag: e, pruefung: p));
      expect(find.textContaining('Das Plugin ist zu alt'), findsOneWidget);
      expect(find.textContaining('Version 2.0.0'), findsOneWidget);
      expect(find.text('Update des Plugins ansehen …'), findsOneWidget);
    });

    testWidgets('Plugin zu alt ohne Update: nur der Hinweis, kein Knopf für ein Update', (tester) async {
      await zeigen(tester, PluginSchnittstelleDialog(eintrag: eintrag(SchnittstellenUrteil.pluginZuAlt)));
      expect(find.textContaining('auf Schnittstellenversion 3 umbauen'), findsOneWidget);
      expect(find.textContaining('Wenden Sie sich an den Autor'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      await tester.tap(find.text('Ohne das Plugin weiter'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}

/// Nimmt jedes Angebot an, ohne etwas zu laden.
class _PluginDialoge implements PluginPruefDialoge {
  @override
  Future<bool> rueckruf(PluginEintrag e, String grund) async => false;

  @override
  Future<bool> eingestellt(PluginEintrag e, String grund) async => false;

  _PluginDialoge(this.angeboten);
  final List<String> angeboten;

  @override
  Future<bool> schnittstelle(PluginEintrag e, {bool moocpUpdate = false, PluginUpdatePruefung? pruefung}) async => false;

  @override
  Future<bool> moocpAktualisieren() async => false;

  @override
  Future<PluginGepruefteInstallation?> angebot(PluginUpdatePruefung p) async {
    angeboten.add('${p.eintrag.beschreibung!.name} ${p.neu!.version}');
    return null;
  }

  @override
  Future<void> adressenWeg(PluginUpdatePruefung p) async {}
}
