// Offline prüfbar: Instanzprofile (E31). Altbestand-Migration der
// Einstellungen, Port und Servername je Profil, und die Registry der Zugänge.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/instanzen.dart';
import 'package:moocp/plugin/verbindung.dart' show mcpWerkzeugnameHoechstens, werkzeugnameHoechstens;
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

Einstellungen _standard() => Einstellungen();

final _a = Profil(
    kennung: 'a1b2c3d4', name: 'Schule A', adresse: 'https://a.schule.example', port: 47811, mcpName: 'schule-a');
final _b = Profil(
    kennung: 'e5f6a7b8', name: 'Schule B', adresse: 'https://b.schule.example', port: 47812, mcpName: 'schule-b');

void main() {
  group('Altbestand und Einstellungen', () {
    test('beschädigte Einstellungsdatei fällt auf Vorgaben zurück und wird ersetzt', () async {
      final ordner = await Directory.systemTemp.createTemp('moocp_einstellungen_test_');
      addTearDown(() => ordner.delete(recursive: true));
      final datei = File('${ordner.path}/einstellungen.json');
      await datei.writeAsString('{ ungültiges JSON');

      final geladen = await Einstellungen.laden(datei: datei);

      expect(geladen.profile, isEmpty);
      expect(geladen.port, standardPort);
      expect(geladen.bestaetigungen, Bestaetigungen.vorgabe);
      expect(geladen.updatePruefen, isNull);
      final erneut = await Einstellungen.laden(datei: datei);
      expect(erneut.zuJson(), geladen.zuJson());
    });

    test('nur moodleAdresse wird zum Standardprofil mit Port 47811 und Servername moodle', () {
      final e = Einstellungen.aus({'moodleAdresse': 'https://moodle.schule.example'}, _standard());
      expect(e.profile, hasLength(1));
      expect(e.profile.first.kennung, Profil.standardKennung);
      expect(e.profile.first.adresse, 'https://moodle.schule.example');
      expect(e.profile.first.port, standardPort);
      expect(e.profile.first.mcpName, 'moodle');
      expect(e.port, standardPort);
      expect(e.moodleAdresse, 'https://moodle.schule.example');
    });

    test('ein alter Port aus der Datei bleibt beim Standardprofil', () {
      final e = Einstellungen.aus({'moodleAdresse': 'https://moodle.schule.example', 'port': 47831}, _standard());
      expect(e.profile.first.port, 47831);
      expect(e.port, 47831);
    });

    test('eine vorhandene Profilliste gewinnt über moodleAdresse', () {
      final e = Einstellungen.aus({
        'moodleAdresse': 'https://alt.schule.example',
        'profile': [_a.toJson(), _b.toJson()],
      }, _standard());
      expect(e.profile.map((p) => p.kennung), ['a1b2c3d4', 'e5f6a7b8']);
      expect(e.moodleAdresse, 'https://a.schule.example');
      expect(e.profile.map((p) => p.port), [47811, 47812]);
    });

    test('unbekannte Einstellungen und Profilfelder überstehen das Speichern', () {
      final e = Einstellungen.aus({
        'profile': [
          {..._a.toJson(), 'rolle': 'quelle'},
          {..._b.toJson(), 'rolle': 'ziel'},
        ],
        'projektkontext': {
          'quelle': {'profil': 'a1b2c3d4', 'kurs': 12},
          'durchfuehrung': [
            {'profil': 'e5f6a7b8', 'kurs': 34},
          ],
        },
      }, _standard());
      expect(e.profile.map((p) => p.kennung), ['a1b2c3d4', 'e5f6a7b8']);
      final neu = e.zuJson();
      expect(neu['projektkontext'], {
        'quelle': {'profil': 'a1b2c3d4', 'kurs': 12},
        'durchfuehrung': [{'profil': 'e5f6a7b8', 'kurs': 34}],
      });
      expect((neu['profile']! as List).map((p) => (p as Map)['rolle']), ['quelle', 'ziel']);
    });

    test('unbekannte Pluginfelder bleiben bei Änderungen erhalten, bekannte Werte werden validiert', () {
      final e = Einstellungen.aus({
        'plugins': {
          'beispiel': {'version': '1', 'pruefsumme': 'abc', 'zugestimmt': true, 'neu': [1, null]},
          'ungueltig': {'version': '1', 'pruefsumme': 'abc', 'zugestimmt': 'ja'},
        },
        'pluginUpdates': {'beispiel': {'aus': 'ungültig', 'neu': {'x': true}}},
      }, _standard());
      expect(e.pluginUpdates['beispiel']!.stufe, PluginUpdateStufe.benachrichtigen);
      expect(e.plugins.containsKey('ungueltig'), isFalse);
      e.plugins['beispiel'] = e.plugins['beispiel']!.mitProfilen({'standard'});
      e.pluginUpdates['beispiel'] = e.pluginUpdates['beispiel']!.mit(stufe: PluginUpdateStufe.nichtSuchen);
      final j = e.zuJson();
      expect((j['plugins'] as Map)['beispiel']['neu'], [1, null]);
      expect((j['pluginUpdates'] as Map)['beispiel'], {'aus': true, 'neu': {'x': true}});
    });

    test('fehlender Port und Servername werden vergeben, Namen bleiben eindeutig', () {
      final e = Einstellungen.aus({
        'profile': [
          {'kennung': 'k1', 'name': 'Test', 'adresse': 'https://t.schule.example'},
          {'kennung': 'k2', 'name': 'test', 'adresse': 'https://u.schule.example'},
        ],
      }, _standard());
      expect(e.profile.map((p) => p.port), [standardPort, standardPort + 1]);
      expect(e.profile.map((p) => p.mcpName), ['test', 'test-2']);
    });

    test('Bestätigungsstufen bleiben je Profil getrennt gespeichert', () {
      final e = Einstellungen(profile: [
        Profil(
          kennung: 'k1',
          name: 'Moodle',
          adresse: 'https://moodle.schule.example',
          port: 47811,
          mcpName: 'moodle',
          bestaetigungen: Bestaetigungen.alle,
        ),
        Profil(
          kennung: 'k2',
          name: 'Moodle Test',
          adresse: 'https://test.schule.example',
          port: 47812,
          mcpName: 'moodle-test',
          bestaetigungen: Bestaetigungen.keine,
        ),
      ]);

      final geladen = Einstellungen.aus(e.zuJson(), _standard());

      expect(geladen.profile.map((p) => p.bestaetigungen), [
        Bestaetigungen.alle,
        Bestaetigungen.keine,
      ]);
    });

    test('alte globale Bestätigungsstufe wird in alle alten Profile übernommen', () {
      final erstes = _a.toJson()..remove('bestaetigungen');
      final zweites = _b.toJson()..remove('bestaetigungen');
      final e = Einstellungen.aus({
        'bestaetigungen': 'keine',
        'profile': [erstes, zweites],
      }, _standard());

      expect(e.profile.map((p) => p.bestaetigungen), [
        Bestaetigungen.keine,
        Bestaetigungen.keine,
      ]);
    });

    test('speichern schreibt Profile und moodleAdresse, Rückführung ist verlustfrei', () {
      final e = Einstellungen.aus({'moodleAdresse': 'https://moodle.schule.example'}, _standard());
      final j = e.zuJson();
      expect(j['moodleAdresse'], 'https://moodle.schule.example');
      expect(j['port'], standardPort, reason: 'ältere Versionen lesen den Port oben');
      final zurueck = Einstellungen.aus(j, _standard());
      expect(zurueck.profile.single.kennung, Profil.standardKennung);
      expect(zurueck.profile.single.adresse, 'https://moodle.schule.example');
      expect(zurueck.profile.single.mcpName, 'moodle');
    });

    test('Setzen der Adresse ändert das erste Profil und behält die Kennung', () {
      final e = Einstellungen.aus({'profile': [_a.toJson(), _b.toJson()]}, _standard());
      e.moodleAdresse = 'https://neu.schule.example';
      expect(e.profile.first.adresse, 'https://neu.schule.example');
      expect(e.profile.first.kennung, 'a1b2c3d4');
      expect(e.profile.first.mcpName, 'schule-a');
      expect(e.profile.last.adresse, 'https://b.schule.example');
    });
  });

  group('Kein Zugangsschlüssel für den Kanal (E6); Platzhalter für ältere Versionen (E39)', () {
    final profile = [
      {'kennung': Profil.standardKennung, 'name': 'Moodle', 'adresse': 'https://a.schule.example'},
      {'kennung': 'k2', 'name': 'Zwei', 'adresse': 'https://b.schule.example', 'schluessel': 'eigener'},
    ];

    test('Schlüssel aus früheren Dateien gelten nicht mehr: beim Schreiben stehen andere', () {
      final e = Einstellungen.aus({'schluessel': 'global', 'profile': profile}, _standard());
      final j = e.zuJson();
      expect(j['schluessel'], isNot('global'));
      expect(((j['profile']! as List)[1] as Map)['schluessel'], isNot('eigener'));
      final text = jsonEncode(j);
      expect(text, isNot(contains('"global"')));
      expect(text, isNot(contains('eigener')));
    });

    test('ein Platzhalter für ein Profil ohne Schlüssel und für die Datei, je zufällig und verschieden', () {
      final e = Einstellungen.aus({'profile': profile}, _standard());
      final j = e.zuJson();
      final global = j['schluessel'] as String;
      final zwei = ((j['profile']! as List)[1] as Map)['schluessel'] as String;
      expect(global, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(zwei, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(zwei, isNot(global));
      expect(((j['profile']! as List)[0] as Map).containsKey('schluessel'), isFalse, reason: 'das Standardprofil nutzt den globalen');
    });

    test('schluesselErneuern: Schlüssel ohne die Marke, fehlende Platzhalter', () {
      expect(Einstellungen.schluesselErneuern({}), isTrue);
      expect(Einstellungen.schluesselErneuern({'schluessel': 'x'}), isTrue);
      expect(Einstellungen.schluesselErneuern({'schluessel': 'x', 'schluesselPlatzhalter': true, 'profile': [profile[0]]}), isFalse);
      expect(Einstellungen.schluesselErneuern({'schluessel': 'x', 'schluesselPlatzhalter': true, 'profile': [profile[0], {'kennung': 'k2', 'name': 'Zwei', 'adresse': 'https://b.schule.example'}]}), isTrue,
          reason: 'das zweite Profil hat noch keinen Platzhalter');
    });

    test('ändern am Profil (Name, Adresse, Stufe) behält Port und Servernamen', () {
      final p = Profil(kennung: 'k2', name: 'Zwei', adresse: 'https://b.schule.example', port: 47812, mcpName: 'zwei');
      expect(p.copyWith(adresse: 'https://c.schule.example').mcpName, 'zwei');
      expect(p.mitBestaetigungen(Bestaetigungen.alle).port, 47812);
    });
  });

  group('Rechte der Einstellungsdatei', () {
    late Directory ordner;
    setUp(() => ordner = Directory.systemTemp.createTempSync('moocp_einstellungen_test_'));
    tearDown(() => ordner.deleteSync(recursive: true));
    int modus(String pfad) => FileStat.statSync(pfad).mode & 0x1ff;

    test('speichern: Datei 0600, Ordner 0700', () async {
      final datei = File('${ordner.path}/neu/einstellungen.json');
      await Einstellungen(moodleAdresse: 'https://a.schule.example').speichernNach(datei);
      expect(modus(datei.path), 0x180);
      expect(modus(datei.parent.path), 0x1c0);
    });

    test('laden zieht eine zu offene Datei und ihren Ordner zusammen', () async {
      final datei = File('${ordner.path}/einstellungen.json');
      await datei.writeAsString(jsonEncode({'moodleAdresse': 'https://a.schule.example'}));
      Process.runSync('chmod', ['644', datei.path]);
      Process.runSync('chmod', ['755', ordner.path]);
      await Einstellungen.laden(datei: datei);
      expect(modus(datei.path), 0x180);
      expect(modus(ordner.path), 0x1c0);
    });
  }, skip: Platform.isWindows ? 'POSIX' : null);

  group('Servername', () {

    test('ein neues Profil: höchstens 17 Zeichen, auch mit Unterscheidung, gültig und eindeutig', () {
      expect(Profil.neuerMcpNameHoechstens, 17);
      // So passt jedes Werkzeug eines Plugins: mcp__<Profil>__ davor, und ein
      // Werkzeugname hat höchstens 40 Zeichen (plugin/verbindung.dart).
      expect(Profil.neuerMcpNameHoechstens, mcpWerkzeugnameHoechstens - 'mcp____'.length - werkzeugnameHoechstens);
      expect(Profil.neuerMcpName('moodle-test', const {}), 'moodle-test');
      expect(Profil.neuerMcpName('moodle-test', const {'moodle-test'}), 'moodle-test-2');
      final lang = Profil.mcpNameAus('Berufsbildende Schulen Musterstadt');
      expect(Profil.neuerMcpName(lang, const {}), 'berufsbildende-sc');
      // Endet die Kürzung auf einem Bindestrich, fällt er weg.
      expect(Profil.neuerMcpName('moodle-schule-abc-def', const {}), 'moodle-schule-abc');
      expect(Profil.neuerMcpName('abcdefghijklmnop-qrs', const {}), 'abcdefghijklmnop');
      final vergeben = <String>{'berufsbildende-sc'};
      for (var i = 2; i <= 12; i++) {
        final n = Profil.neuerMcpName(lang, vergeben);
        expect(n.length, lessThanOrEqualTo(17), reason: n);
        expect(Profil.mcpNameGueltig(n), isTrue, reason: n);
        expect(vergeben.add(n), isTrue, reason: n);
      }
      expect(vergeben, containsAll(['berufsbildende-2', 'berufsbildende-12']));
    });
  });

  group('Registry', () {
    test('je Kennung ein eigener Zugang, bei gleicher Kennung derselbe', () {
      final r = MoodleInstanzen(Protokoll());
      final a = r.zugang(_a);
      final b = r.zugang(_b);
      expect(identical(a, b), isFalse);
      expect(identical(a, r.zugang(_a)), isTrue);
      expect(r.hat(_b.kennung), isTrue);
    });

    test('entfernen vergisst nur den einen Zugang', () {
      final r = MoodleInstanzen(Protokoll());
      final a = r.zugang(_a);
      r.zugang(_b);
      r.entfernen(_b.kennung);
      expect(r.hat(_b.kennung), isFalse);
      expect(r.hat(_a.kennung), isTrue);
      expect(identical(a, r.zugang(_a)), isTrue);
    });
  });

  group('Anmeldeart (SSO-Anmeldung)', () {
    test('Altbestand ohne Feld: Anmeldung mit Passwort, Sitzung nicht aufrechterhalten', () {
      final p = Profil.ausJson({'kennung': 'a1b2c3d4', 'name': 'Schule A', 'adresse': 'https://a.schule.example'})!;
      expect(p.anmeldeart, Anmeldeart.passwort);
      expect(p.anmeldungAufrechterhalten, isFalse);
    });

    test('SSO-Profil übersteht Speichern und Laden', () {
      final p = _a.mitAnmeldeart(Anmeldeart.sso, anmeldungAufrechterhalten: true);
      final j = jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
      final zurueck = Profil.ausJson(j)!;
      expect(zurueck.anmeldeart, Anmeldeart.sso);
      expect(zurueck.anmeldungAufrechterhalten, isTrue);
      expect(zurueck.unbekannteFelder, isEmpty);
    });

    test('ein unbekannter Wert wird zur Anmeldung mit Passwort, nie zum Fehler', () {
      final p = Profil.ausJson({'kennung': 'k', 'name': 'n', 'adresse': 'a', 'anmeldeart': 'hologramm'})!;
      expect(p.anmeldeart, Anmeldeart.passwort);
      final q = Profil.ausJson({'kennung': 'k', 'name': 'n', 'adresse': 'a', 'anmeldeart': 7, 'anmeldungAufrechterhalten': 'ja'})!;
      expect(q.anmeldeart, Anmeldeart.passwort);
      expect(q.anmeldungAufrechterhalten, isFalse);
    });

    test('ein unbekannter Wert bleibt beim Speichern unverändert stehen (E39)', () {
      final p = Profil.ausJson({'kennung': 'k', 'name': 'n', 'adresse': 'a', 'anmeldeart': 'hologramm'})!;
      expect(p.toJson()['anmeldeart'], 'hologramm');
      expect(p.mitBestaetigungen(Bestaetigungen.alle).toJson()['anmeldeart'], 'hologramm');
      // Wählt die Lehrkraft selbst eine Art, gilt ihre Wahl.
      expect(p.mitAnmeldeart(Anmeldeart.sso).toJson()['anmeldeart'], 'sso');
      expect(p.mitAnmeldeart(Anmeldeart.passwort).toJson().containsKey('anmeldeart'), isFalse);
    });
  });

}
