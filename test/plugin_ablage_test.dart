// Ablage für Plugins (E42, #434): Datenordner, Einstellungen je Plugin und
// Profil, Geheimnisse im Schlüsselbund des Systems, Datenschutzprüfung für den
// Datenordner, Geheimnis-Schwärzung in Protokoll und KI-Antwort, Serialisierung
// und Aufräumen bei der Deinstallation. Die zugehörigen Widget-Tests stehen in
// test/plugin_ablage_dialog_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:moocp/datenschutzwarnung.dart' show DatenschutzAusgang, Datenschutzwarnung, Herkunft, protokollPlatzhalterPfad;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart' show vorhandeneKurznamenFuerAblage;
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/freigabe.dart' show ApprovalOperation, Bestaetigungen;
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart' show schluesselVariable;
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/plugin_adresse.dart';

const _zweiterSchluessel = 'schluessel-des-zweiten-plugins-0123456789abcde';

class _SpionGeheimnisse implements GeheimnisSpeicher {
  _SpionGeheimnisse({this.beiSchreiben});

  final Future<void> Function(String schluessel, String wert)? beiSchreiben;
  final _innen = SpeicherGeheimnisse();

  @override
  Future<String?> lesen(String schluessel) => _innen.lesen(schluessel);

  @override
  Future<void> schreiben(String schluessel, String wert) async {
    await beiSchreiben?.call(schluessel, wert);
    await _innen.schreiben(schluessel, wert);
  }

  @override
  Future<void> loeschen(String schluessel) => _innen.loeschen(schluessel);
}

class _TestKontext implements AufrufKontext {
  _TestKontext(this.protokoll, this.arbeitsordner);

  @override
  final Protokoll protokoll;
  @override
  final String arbeitsordner;
  @override
  late final MoodleZugang moodle = MoodleZugang(protokoll);

  int warnungen = 0;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async => (text: '', fehlgeschlagen: false);

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    List<ApprovalOperation> operations = const [],
    String? protokolltitel,
    int? laufKurs,
  }) async => PluginFreigabeAusgang.abgelehnt;

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => CodewarnungAusgang.abgelehnt;

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async {
    warnungen++;
    return DatenschutzAusgang.sperren;
  }

  @override
  String? testDialogantworten;
}

void main() {
  group('Pfade im Einstellungsordner', () {
    test('pluginDatenOrdnerFuer liegt unter <Einstellungsordner>/plugin-daten auf allen Systemen', () {
      expect(
        pluginDatenOrdnerFuer({'APPDATA': r'C:\Users\t\AppData\Roaming'}, macos: false),
        p.join(r'C:\Users\t\AppData\Roaming', 'moocp', 'plugin-daten'),
      );
      expect(
        pluginDatenOrdnerFuer({'HOME': '/Users/t'}, macos: true),
        p.join('/Users/t', 'Library', 'Application Support', 'moocp', 'plugin-daten'),
      );
      expect(
        pluginDatenOrdnerFuer({'HOME': '/home/t', 'XDG_CONFIG_HOME': '/home/t/.cfg'}, macos: false, linux: true),
        p.join('/home/t/.cfg', 'moocp', 'plugin-daten'),
      );
    });
  });

  group('Adresse der App: /v1/datenordner, /v1/einstellungen/*, /v1/geheimnis/*', () {
    late Directory temp;
    late Protokoll protokoll;
    late SpeicherGeheimnisse geheimnisse;
    late PluginAblage ablage;
    late AppAdresse adresse;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('moocp_ablage_test_');
      protokoll = Protokoll();
      geheimnisse = SpeicherGeheimnisse();
      ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
      adresse = await AppAdresse.starten(protokoll, ablage: ablage);
      adresse.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);
      adresse.pluginAnmelden('beta', 'Beta-Plugin', _zweiterSchluessel);
    });

    tearDown(() async {
      await adresse.beenden();
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('/v1/datenordner liefert eigenen Ordner ohne Kontext, übersteht Neustart und zählt in der Datenschutzprüfung (dedupliziert)', () async {
      final a = await anAdresse(adresse.adresse, pfadDatenordner, {});
      expect(a.status, HttpStatus.ok);
      final pfadAlpha = a.json['pfad'] as String;
      expect(Directory(pfadAlpha).existsSync(), isTrue);
      expect(p.basename(pfadAlpha), 'alpha');
      expect(p.basename(p.dirname(pfadAlpha)), 'plugin-daten');

      // Mehrfacher Aufruf von /v1/datenordner erzeugt keine doppelten Funde (pfadSperren dedupliziert).
      await anAdresse(adresse.adresse, pfadDatenordner, {});
      await anAdresse(adresse.adresse, pfadDatenordner, {});

      // Datei hineinlegen: übersteht Neustart der Adresse / Ablage.
      final datei = File(p.join(pfadAlpha, 'zustand.txt'))..writeAsStringSync('bleibt');
      final b = await anAdresse(adresse.adresse, pfadDatenordner, {}, schluessel: _zweiterSchluessel);
      expect(b.status, HttpStatus.ok);
      expect(b.json['pfad'], isNot(pfadAlpha));

      // Datenschutzprüfung sperrt den Pfad des Datenordners wie den Ordner für Downloads.
      final funde = adresse.pruefung.pruefen('alpha', ['Siehe ${datei.path} für Details']);
      expect(funde, isNotEmpty);
      expect(funde.first.pfad, isTrue);
      expect(funde.first.herkunft, contains(Herkunft.datenOrdner));
      // Keine Mehrfach-Duplikate desselben gesperrten Pfads:
      expect(funde.where((f) => f.wort == pfadAlpha).length, lessThanOrEqualTo(1));

      // Auch im Protokoll wird der Datenordner-Pfad durch den Platzhalter ersetzt.
      final logAntwort = await anAdresse(adresse.adresse, pfadProtokoll, {'text': 'Datei in $pfadAlpha'});
      expect(logAntwort.status, HttpStatus.ok);
      expect(protokoll.eintraege.last.text, contains(protokollPlatzhalterPfad));
      expect(protokoll.eintraege.last.text, isNot(contains(pfadAlpha)));

      // Neustart simuliert: neue AppAdresse auf derselben Ablage.
      await adresse.beenden();
      adresse = await AppAdresse.starten(protokoll, ablage: ablage);
      adresse.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);
      final nochmal = await anAdresse(adresse.adresse, pfadDatenordner, {});
      expect(nochmal.status, HttpStatus.ok);
      expect(nochmal.json['pfad'], pfadAlpha);
      expect(datei.readAsStringSync(), 'bleibt');
    });

    test('Beständigkeit bei Update: Plugin-Ordner ersetzen lässt Datenordner, Einstellungen und Geheimnisse unberührt', () async {
      final pluginsDir = Directory(p.join(temp.path, 'plugins'))..createSync(recursive: true);
      final pluginDir = Directory(p.join(pluginsDir.path, 'alpha'))..createSync();
      File(p.join(pluginDir.path, 'plugin.json')).writeAsStringSync(
        jsonEncode({
          'name': 'Alpha',
          'kurzname': 'alpha',
          'version': '2.0.0',
          'schnittstelle': 2,
          'programm': 'start.sh',
          'herkunft': 'Test',
        }),
      );
      File(p.join(pluginDir.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n');

      final pfadVorher = (await anAdresse(adresse.adresse, pfadDatenordner, {})).json['pfad'] as String;
      final datei = File(p.join(pfadVorher, 'daten.txt'))..writeAsStringSync('vor-update');
      await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {'werte': {'theme': 'hell'}});
      await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'api', 'wert': 'geheim-vor-update'});

      // Plugin-Ordner vollständig ersetzen (simuliert Update auf 2.1.0).
      pluginDir.deleteSync(recursive: true);
      pluginDir.createSync();
      File(p.join(pluginDir.path, 'plugin.json')).writeAsStringSync(
        jsonEncode({
          'name': 'Alpha',
          'kurzname': 'alpha',
          'version': '2.1.0',
          'schnittstelle': 2,
          'programm': 'start.sh',
          'herkunft': 'Test',
        }),
      );
      File(p.join(pluginDir.path, 'start.sh')).writeAsStringSync('#!/bin/sh\n# neu\n');

      // Neue Ablage-Instanz + neue AppAdresse auf denselben Wurzeln.
      await adresse.beenden();
      final neueAblage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
      adresse = await AppAdresse.starten(protokoll, ablage: neueAblage);
      adresse.pluginAnmelden('alpha', 'Alpha', beispielSchluessel);

      final pfadNachher = (await anAdresse(adresse.adresse, pfadDatenordner, {})).json['pfad'] as String;
      expect(pfadNachher, pfadVorher);
      expect(datei.readAsStringSync(), 'vor-update');
      expect((await anAdresse(adresse.adresse, pfadEinstellungenLesen, {})).json['werte'], {'theme': 'hell'});
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api'})).json['wert'], 'geheim-vor-update');
    });

    test('/v1/einstellungen/setzen und /lesen ohne Kontext, global und je Profil, je Plugin getrennt', () async {
      final leer = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {});
      expect(leer.status, HttpStatus.ok);
      expect(leer.json['werte'], isEmpty);

      final setzen = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {
        'werte': {'sprache': 'de', 'limit': 25, 'aktiv': true},
      });
      expect(setzen.status, HttpStatus.ok);

      final setzenProfil = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {
        'profil': 'schule',
        'werte': {'sprache': 'en', 'kurs': 12},
      });
      expect(setzenProfil.status, HttpStatus.ok);

      final lesenGlobal = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {});
      expect(lesenGlobal.status, HttpStatus.ok);
      expect(lesenGlobal.json['werte'], {'sprache': 'de', 'limit': 25, 'aktiv': true});

      final lesenProfil = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {'profil': 'schule'});
      expect(lesenProfil.status, HttpStatus.ok);
      expect(lesenProfil.json['werte'], {'sprache': 'en', 'kurs': 12});

      final betaLesen = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {}, schluessel: _zweiterSchluessel);
      expect(betaLesen.status, HttpStatus.ok);
      expect(betaLesen.json['werte'], isEmpty);

      final keinObjekt = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {'werte': 'falsch'});
      expect(keinObjekt.status, HttpStatus.badRequest);
      final leeresProfil = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {'profil': '   '});
      expect(leeresProfil.status, HttpStatus.badRequest);
    });

    test('/v1/geheimnis/setzen, /lesen, /loeschen ohne Kontext, je Plugin und Profil getrennt, 404 ohne Eintrag, nie im Protokoll', () async {
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'})).status, HttpStatus.notFound);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLoeschen, {'name': 'api_key'})).status, HttpStatus.notFound);

      const geheimwert = 'streng-geheimer-schluessel-987654';
      const profilwert = 'profil-geheimnis-xyz';

      final s1 = await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'api_key', 'wert': geheimwert});
      expect(s1.status, HttpStatus.ok);
      final s2 = await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {
        'name': 'api_key',
        'wert': profilwert,
        'profil': 'schule',
      });
      expect(s2.status, HttpStatus.ok);

      final l1 = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'});
      expect(l1.status, HttpStatus.ok);
      expect(l1.json['wert'], geheimwert);

      final l2 = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key', 'profil': 'schule'});
      expect(l2.status, HttpStatus.ok);
      expect(l2.json['wert'], profilwert);

      final beta = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'}, schluessel: _zweiterSchluessel);
      expect(beta.status, HttpStatus.notFound);

      for (final e in protokoll.eintraege) {
        expect(e.text, isNot(contains(geheimwert)));
        expect(e.text, isNot(contains(profilwert)));
      }
      for (final f in temp.listSync(recursive: true).whereType<File>()) {
        final inhalt = f.readAsStringSync();
        expect(inhalt, isNot(contains(geheimwert)));
        expect(inhalt, isNot(contains(profilwert)));
      }

      // Vorgemerktes Geheimnis (>= 8 Zeichen) wird in /v1/protokoll durch Platzhalter ersetzt.
      final logMitGeheimnis = await anAdresse(adresse.adresse, pfadProtokoll, {'text': 'Token ist $geheimwert Ende'});
      expect(logMitGeheimnis.status, HttpStatus.ok);
      expect(protokoll.eintraege.last.text, contains(geheimnisPlatzhalter));
      expect(protokoll.eintraege.last.text, isNot(contains(geheimwert)));

      // Kurzer Wert (< 8 Zeichen) wird nicht fälschlich ersetzt.
      await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'kurz', 'wert': '1234567'});
      await anAdresse(adresse.adresse, pfadProtokoll, {'text': 'Code 1234567 ok'});
      expect(protokoll.eintraege.last.text, contains('1234567'));

      final del = await anAdresse(adresse.adresse, pfadGeheimnisLoeschen, {'name': 'api_key'});
      expect(del.status, HttpStatus.ok);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'})).status, HttpStatus.notFound);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key', 'profil': 'schule'})).json['wert'], profilwert);

      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': '', 'wert': 'x'})).status, HttpStatus.badRequest);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'k', 'wert': ''})).status, HttpStatus.badRequest);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': '../hack', 'wert': 'x'})).status, HttpStatus.badRequest);
    });

    test('Parallele geheimnis/setzen-Aufrufe werden serialisiert und verlieren keinen Index-Eintrag', () async {
      final antworten = await Future.wait([
        anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'eins', 'wert': 'geheimnis-eins-111'}),
        anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'zwei', 'wert': 'geheimnis-zwei-222'}),
      ]);
      expect(antworten.every((r) => r.status == HttpStatus.ok), isTrue);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'eins'})).json['wert'], 'geheimnis-eins-111');
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'zwei'})).json['wert'], 'geheimnis-zwei-222');

      // Beide Einträge stehen im Index und werden beim Aufräumen beide entfernt.
      await ablage.allesLoeschen('alpha');
      expect(await geheimnisse.lesen('plugin.geheimnis.alpha.global.eins'), isNull);
      expect(await geheimnisse.lesen('plugin.geheimnis.alpha.global.zwei'), isNull);
    });

    test('Geheimnis-Index wird vor dem Schlüsselbund-Schreiben ergänzt und bei Schreibfehler bereinigt', () async {
      var indexVorSchreibenDa = false;
      final indexDatei = File(p.join(temp.path, 'e_spion', 'alpha', 'geheimnisse.json'));
      final spion = _SpionGeheimnisse(
        beiSchreiben: (schluessel, _) async {
          indexVorSchreibenDa = indexDatei.existsSync() && indexDatei.readAsStringSync().contains(schluessel);
        },
      );
      final ablageSpion = PluginAblage(
        datenWurzel: p.join(temp.path, 'd_spion'),
        einstellungenWurzel: p.join(temp.path, 'e_spion'),
        geheimnisse: spion,
      );
      await ablageSpion.geheimnisSetzen('alpha', 'tok', 'geheim-vor-schreiben');
      expect(indexVorSchreibenDa, isTrue);

      // Bei Fehler beim Schreiben bleibt kein neuer Geister-Eintrag im Index.
      final spionFehler = _SpionGeheimnisse(
        beiSchreiben: (_, _) async => throw const SchluesselbundFehler(Schluesselbund.gesperrt),
      );
      final ablageFehler = PluginAblage(
        datenWurzel: p.join(temp.path, 'd_err'),
        einstellungenWurzel: p.join(temp.path, 'e_err'),
        geheimnisse: spionFehler,
      );
      await expectLater(
        ablageFehler.geheimnisSetzen('alpha', 'tok', 'geheim-fehler-wert'),
        throwsA(isA<SchluesselbundFehler>()),
      );
      expect(ablageFehler.restePruefen('alpha').geheimnisse, isFalse);
    });

    test('Linux-Schlüsselbund (Secret Service): gesperrt entsperrt oder meldet 503 ohne Geheimnis', () async {
      var entsperrVersuche = 0;
      final gesperrt = SystemGeheimnisSpeicher.fuerTest(
        linux: true,
        pruefer: () async => Schluesselbund.gesperrt,
        entsperrer: () async {
          entsperrVersuche++;
          return Schluesselbund.gesperrt;
        },
        innen: SpeicherGeheimnisse(),
      );
      final ablageGesperrt = PluginAblage(
        datenWurzel: p.join(temp.path, 'd2'),
        einstellungenWurzel: p.join(temp.path, 'e2'),
        geheimnisse: gesperrt,
      );
      final adr2 = await AppAdresse.starten(protokoll, ablage: ablageGesperrt);
      addTearDown(adr2.beenden);
      adr2.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);

      final r = await anAdresse(adr2.adresse, pfadGeheimnisSetzen, {'name': 'token', 'wert': 'geheim-123'});
      expect(entsperrVersuche, 1);
      expect(r.status, HttpStatus.serviceUnavailable);
      expect(r.json['fehler'], isA<String>());
      expect(r.json['fehler'] as String, isNot(contains('geheim-123')));
    });

    test('Linux-Schlüsselbund fehlt: allesLoeschen scheitert bei nicht-leerem Index und behält Index; bei leerem Index klappt es', () async {
      var zustand = Schluesselbund.bereit;
      final speicher = SystemGeheimnisSpeicher.fuerTest(
        linux: true,
        pruefer: () async => zustand,
        entsperrer: () async => zustand,
        innen: SpeicherGeheimnisse(),
      );
      final ablageLinux = PluginAblage(
        datenWurzel: p.join(temp.path, 'd_lin'),
        einstellungenWurzel: p.join(temp.path, 'e_lin'),
        geheimnisse: speicher,
      );

      // Plugin ohne Geheimnisse (leerer Index): allesLoeschen berührt den Schlüsselbund nicht.
      await ablageLinux.datenordner('beta');
      zustand = Schluesselbund.fehlt;
      await ablageLinux.allesLoeschen('beta');
      expect(ablageLinux.restePruefen('beta').hatWelche, isFalse);

      // Plugin mit Geheimnis: bei fehlendem Bund scheitert allesLoeschen und behält den Index!
      zustand = Schluesselbund.bereit;
      await ablageLinux.geheimnisSetzen('alpha', 'tok', 'geheimnis-bleibt');
      zustand = Schluesselbund.fehlt;
      await expectLater(ablageLinux.allesLoeschen('alpha'), throwsA(isA<SchluesselbundFehler>()));
      expect(ablageLinux.restePruefen('alpha').geheimnisse, isTrue);
    });
  });

  group('Geheimnis-Schutz in Antworten an die KI', () {
    test('Vorgemerktes Geheimnis (über /lesen oder /setzen) wird in KI-Antwort ohne Datenschutzwarnung ersetzt', () async {
      final temp = Directory.systemTemp.createTempSync('moocp_ablage_ki_');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      const schluessel = 'dev-schluessel-0123456789abcdefghijklmnop';
      const geheimwert = 'streng-geheim-fuer-ki-test-42';

      // Kleiner MCP-Testserver, der das gelesene Geheimnis in seiner Antwort zurückgibt.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        if (raw.isEmpty) {
          req.response.statusCode = HttpStatus.methodNotAllowed;
          await req.response.close();
          return;
        }
        final body = jsonDecode(raw) as Map<String, Object?>;
        final id = body['id'];
        final method = body['method'];
        req.response.headers.contentType = ContentType.json;
        if (method == 'initialize') {
          req.response.write(jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'protocolVersion': '2025-03-26',
              'capabilities': {'tools': {}},
              'serverInfo': {'name': 'alpha', 'version': '2.0.0'},
            },
          }));
        } else if (method == 'tools/list') {
          req.response.write(jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'tools': [
                {'name': 'alpha_echo', 'description': 'Echo', 'inputSchema': {'type': 'object'}},
              ],
            },
          }));
        } else if (method == 'tools/call') {
          req.response.write(jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'content': [
                {'type': 'text', 'text': 'Ergebnis mit $geheimwert drin.'},
              ],
            },
          }));
        } else {
          req.response.statusCode = HttpStatus.accepted;
        }
        await req.response.close();
      });

      final pluginDir = Directory(p.join(temp.path, 'dev_alpha'))..createSync();
      File(p.join(pluginDir.path, 'plugin.json')).writeAsStringSync(jsonEncode({
        'name': 'Alpha',
        'kurzname': 'alpha',
        'version': '2.0.0',
        'schnittstelle': 2,
        'werkzeuge': true,
        'programm': 'alpha.exe',
        'herkunft': 'Test',
        'entwicklungsPort': server.port,
      }));

      final protokoll = Protokoll();
      final geheimnisse = SpeicherGeheimnisse();
      // Vorab im Schlüsselbund hinterlegt (simuliert früheren Lauf) -> wird beim /lesen vorgemerkt.
      await geheimnisse.schreiben('plugin.geheimnis.alpha.global.api', geheimwert);
      final ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
      final laufende = LaufendePlugins(protokoll, ablage: ablage);
      addTearDown(laufende.beenden);

      final vorbereitet = entwicklungVorbereiten(pluginDir.path, {schluesselVariable: schluessel});
      await laufende.anhaengen(vorbereitet, eingebaut: const {});

      // Plugin liest sein Geheimnis über /v1/geheimnis/lesen -> wird im Speicher vorgemerkt.
      final gelesen = await anAdresse(laufende.appAdresse!, pfadGeheimnisLesen, {'name': 'api'}, schluessel: schluessel);
      expect(gelesen.status, HttpStatus.ok);
      expect(gelesen.json['wert'], geheimwert);

      final kontext = _TestKontext(protokoll, temp.path);
      final profil = Profil(kennung: 'standard', name: 'Moodle', adresse: 'https://moodle.schule.example', port: 47811, mcpName: 'moodle');
      final antwort = await laufende.aufrufen(
        WerkzeugAufruf(
          name: 'alpha_echo',
          args: const {},
          profil: profil,
          token: 'tok-1',
          abbruch: Completer<void>().future,
          kontext: kontext,
        ),
      );
      expect(antwort, 'Ergebnis mit $geheimnisPlatzhalter drin.');
      expect(antwort, isNot(contains(geheimwert)));
      expect(kontext.warnungen, 0);
    });
  });

  group('Eingabedialog mit art: geheim (Modell)', () {
    test('EingabeDialog.ausJson akzeptiert art: geheim und prüft Antwort', () {
      final d = PluginDialog.ausJson(PluginDialogArt.eingabe, 'Plugin „Alpha“', {
        'titel': 'API-Schlüssel eingeben',
        'art': 'geheim',
      });
      expect(d, isA<EingabeDialog>());
      final e = d as EingabeDialog;
      expect(e.geheim, isTrue);
      expect(e.link, isFalse);
      expect(e.gueltig(''), isFalse);
      expect(e.gueltig('s3cr3t'), isTrue);
      expect(e.antwortPruefen({'text': 's3cr3t'}), {'text': 's3cr3t'});
    });
  });

  group('Verwaiste Ablage: Schutz bei unlesbaren Plugins und Aufräumen', () {
    late Directory temp;
    late SpeicherGeheimnisse geheimnisse;
    late PluginAblage ablage;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('moocp_ablage_deinst_');
      geheimnisse = SpeicherGeheimnisse();
      ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('vorhandeneKurznamenFuerAblage liefert null bei plugins == null oder defektem Plugin-Ordner', () async {
      expect(vorhandeneKurznamenFuerAblage(null), isNull);

      final pluginsDir = Directory(p.join(temp.path, 'plugins'))..createSync();
      final kaputt = Directory(p.join(pluginsDir.path, 'alpha'))..createSync();
      File(p.join(kaputt.path, 'plugin.json')).writeAsStringSync('{kaputt');

      final plugins = await Plugins.laden(Einstellungen(), Protokoll(), pluginsDir);
      expect(plugins.eintraege, hasLength(1));
      expect(plugins.eintraege.first.beschreibung, isNull);
      expect(vorhandeneKurznamenFuerAblage(plugins), isNull);
    });

    test('allesLoeschen entfernt Datenordner, Einstellungen und Geheimnisse nur für dieses Plugin', () async {
      final alphaPfad = await ablage.datenordner('alpha');
      File(p.join(alphaPfad, 'a.txt')).writeAsStringSync('a');
      await ablage.einstellungenSetzen('alpha', {'k': 1});
      await ablage.geheimnisSetzen('alpha', 'tok', 'geheim-a');
      await ablage.geheimnisSetzen('alpha', 'tok', 'geheim-a-profil', profil: 'schule');

      final betaPfad = await ablage.datenordner('beta');
      File(p.join(betaPfad, 'b.txt')).writeAsStringSync('b');
      await ablage.einstellungenSetzen('beta', {'k': 2});
      await ablage.geheimnisSetzen('beta', 'tok', 'geheim-b');

      expect(ablage.restePruefen('alpha').hatWelche, isTrue);
      await ablage.allesLoeschen('alpha');

      expect(Directory(alphaPfad).existsSync(), isFalse);
      expect(await ablage.einstellungenLesen('alpha'), isEmpty);
      expect(await ablage.geheimnisLesen('alpha', 'tok'), isNull);
      expect(await ablage.geheimnisLesen('alpha', 'tok', profil: 'schule'), isNull);
      expect(ablage.restePruefen('alpha').hatWelche, isFalse);

      // Beta unberührt
      expect(Directory(betaPfad).existsSync(), isTrue);
      expect(await ablage.einstellungenLesen('beta'), {'k': 2});
      expect(await ablage.geheimnisLesen('beta', 'tok'), 'geheim-b');
    });
  });
}
