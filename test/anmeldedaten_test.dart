import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart' show Instanz, anmeldenUndSpeichern, gespeicherteAnmeldedatenFuerSsoLoeschen, weitereProfileAnmelden;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/testzugang.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'hilfen/notbremse.dart';

void main() {
  test(
    'Testzugang gilt nur für die zugeordnete Profilkennung und Moodle-Adresse',
    () {
      const zuordnung = <String, ({String datei, String adresse})>{
        'testprofil': (
          datei: 'testzugang.env',
          adresse: 'HTTPS://MOODLE.SCHULE.EXAMPLE/',
        ),
      };
      final testprofil = Profil(
        kennung: 'testprofil',
        name: 'Test',
        adresse: 'https://moodle.schule.example',
        port: 47811,
        mcpName: 'test',
      );
      final produktivprofil = testprofil.copyWith(
        adresse: 'https://produktiv.schule.example',
      );
      final anderesMoodleUnterverzeichnis = testprofil.copyWith(
        adresse: 'https://moodle.schule.example/Moodle',
      );
      final testpfad = testprofil.copyWith(
        adresse: 'https://moodle.schule.example/test',
      );
      final query = testprofil.copyWith(
        adresse: 'https://moodle.schule.example/?next=/test',
      );
      final anderesProfil = Profil(
        kennung: 'anderes-profil',
        name: 'Anderes Profil',
        adresse: testprofil.adresse,
        port: 47812,
        mcpName: 'anderes',
      );

      expect(
        Anmeldedaten.testzugangZuordnungPasst(testprofil, zuordnung),
        isTrue,
      );
      expect(
        Anmeldedaten.testzugangZuordnungPasst(produktivprofil, zuordnung),
        isFalse,
      );
      expect(
        Anmeldedaten.testzugangZuordnungPasst(
          anderesMoodleUnterverzeichnis,
          zuordnung,
        ),
        isFalse,
      );
      expect(
        Anmeldedaten.testzugangZuordnungPasst(testpfad, zuordnung),
        isFalse,
      );
      expect(Anmeldedaten.testzugangZuordnungPasst(query, zuordnung), isFalse);
      expect(
        Anmeldedaten.testzugangZuordnungPasst(anderesProfil, zuordnung),
        isFalse,
      );
    },
  );

  test('Testzugang mit Basispfad (E40): das Testprofil für /schule passt weder zu /schule2 noch zur Wurzel', () {
    const zuordnung = <String, ({String datei, String adresse})>{
      'testprofil': (datei: 'testzugang.env', adresse: 'https://moodle.schule.example/schule/'),
    };
    Profil mit(String adresse) => Profil(kennung: 'testprofil', name: 'Test', adresse: adresse, port: 47811, mcpName: 'test');
    for (final a in [
      'https://moodle.schule.example/schule',
      'https://moodle.schule.example/schule/',
      'https://moodle.schule.example/schule/login',
      'https://moodle.schule.example/schule/login/',
      'https://moodle.schule.example/schule/login/index.php',
      'HTTPS://MOODLE.SCHULE.EXAMPLE:443/schule',
    ]) {
      expect(Anmeldedaten.testzugangZuordnungPasst(mit(a), zuordnung), isTrue, reason: a);
    }
    for (final a in [
      'https://moodle.schule.example',
      'https://moodle.schule.example/',
      'https://moodle.schule.example/schule2',
      'https://moodle.schule.example/schul',
      'https://moodle.schule.example/schule/my',
      'https://moodle.schule.example/Schule',
      'https://moodle.schule.example:8443/schule',
      'http://moodle.schule.example/schule',
      'https://e.mustermann@moodle.schule.example/schule',
      'https://moodle.schule.example/schule?x=1',
      'https://moodle.schule.example/schule#a',
      'https://moodle.schule.example/schule/../schule',
      'https://moodle.schule.example/sch%75le',
    ]) {
      expect(Anmeldedaten.testzugangZuordnungPasst(mit(a), zuordnung), isFalse, reason: a);
    }
    // Umgekehrt: ein Testprofil an der Wurzel passt nicht zu /schule, wohl aber zu /login.
    const wurzel = <String, ({String datei, String adresse})>{
      'testprofil': (datei: 'testzugang.env', adresse: 'https://moodle.schule.example'),
    };
    expect(Anmeldedaten.testzugangZuordnungPasst(mit('https://moodle.schule.example/schule'), wurzel), isFalse);
    expect(Anmeldedaten.testzugangZuordnungPasst(mit('https://moodle.schule.example/login'), wurzel), isTrue);
    // Auch Testzugang.passt gleicht /login und /login/index.php wie die Anmeldung ab.
    const testzugang = Testzugang(
      kennung: 'testprofil',
      datei: 'testzugang.env',
      adresse: 'https://moodle.schule.example/schule/login',
    );
    expect(testzugang.passt(mit('https://moodle.schule.example/schule')), isTrue);
    expect(testzugang.passt(mit('https://moodle.schule.example/schule/login/index.php')), isTrue);
    expect(testzugang.passt(mit('https://moodle.schule.example/schule/my')), isFalse);
    // Der Schlüssel selbst: die Instanzadresse samt Basispfad, ohne /login am Ende.
    expect(Testzugang.adresseSchluessel('https://Moodle.Schule.Example:443/schule/'), 'https://moodle.schule.example/schule');
    expect(Testzugang.adresseSchluessel('https://moodle.schule.example/schule/login'), 'https://moodle.schule.example/schule');
    expect(Testzugang.adresseSchluessel('https://moodle.schule.example/schule/login/index.php'), 'https://moodle.schule.example/schule');
    expect(Testzugang.adresseSchluessel('http://127.0.0.1:8080/schule'), 'http://127.0.0.1:8080/schule');
    expect(Testzugang.adresseSchluessel('https://moodle.schule.example/schule?x'), isNull);
  });

  group('Testzugang schreibt und löscht nichts Gemeinsames', () {
    // Das Testprofil trägt die Kennung des Standardprofils und liest seine
    // Zugangsdaten aus einer Datei. Haken, Benutzername und Passwort der echten
    // Anmeldung lägen unter denselben Schlüsseln: Der Testbetrieb darf sie
    // weder überschreiben noch löschen.
    const adresse = 'https://test.schule.example';
    const sicher = FlutterSecureStorage();

    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.instanzbenutzer': 'e.mustermann',
        'anmeldung.instanzadresse': 'https://moodle.schule.example',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': 'echtes-passwort'});
    });

    tearDown(() => Anmeldedaten.testprofileErsatz = null);

    void testzugangBinden() => Anmeldedaten.testprofileErsatz = {
          Profil.standardKennung: (datei: 'testzugang.env', adresse: adresse),
        };

    Future<void> gemeinsamUnveraendert() async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue);
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      expect(prefs.getString('anmeldung.instanzadresse'), 'https://moodle.schule.example');
      expect(await sicher.read(key: 'anmeldung.passwort'), 'echtes-passwort');
    }

    test('speichern im Testzugang schreibt weder Haken und Benutzername noch Passwort', () async {
      testzugangBinden();
      await Anmeldedaten.speichern('testlehrkraft', 'test-passwort', adresse: adresse, instanzadresse: adresse);
      await gemeinsamUnveraendert();
    });

    test('loeschen im Testzugang löscht nichts, auch nicht das vorhandene Passwort', () async {
      testzugangBinden();
      await Anmeldedaten.loeschen(adresse: adresse);
      await gemeinsamUnveraendert();
    });

    test('merkenSetzen im Testzugang (auch „aus") und das Verwerfen des Passworts lassen alles stehen', () async {
      testzugangBinden();
      await Anmeldedaten.merkenSetzen(false, adresse: adresse);
      await Anmeldedaten.passwortVerwerfen(adresse: adresse);
      await gemeinsamUnveraendert();
    });

    test('passwortVerwerfenWennGleich im Testzugang lässt alles stehen und meldet nichts verworfen (#284)', () async {
      testzugangBinden();
      final verworfen = await Anmeldedaten.passwortVerwerfenWennGleich(
          adresse: adresse, benutzer: 'e.mustermann', passwort: 'echtes-passwort', instanzadresse: 'https://moodle.schule.example');
      expect(verworfen, isFalse);
      await gemeinsamUnveraendert();
    });

    test('ohne Testzugang (andere Adresse) gilt alles wie gewohnt', () async {
      testzugangBinden();
      const echt = 'https://moodle.schule.example';
      await Anmeldedaten.speichern('e.mustermann', 'neues-passwort', adresse: echt, instanzadresse: echt);
      expect(await sicher.read(key: 'anmeldung.passwort'), 'neues-passwort');
      await Anmeldedaten.passwortVerwerfen(adresse: echt);
      expect(await sicher.read(key: 'anmeldung.passwort'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue, reason: 'Haken und Benutzername bleiben');
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      await Anmeldedaten.loeschen(adresse: echt);
      expect(prefs.getBool('anmeldung.merken'), isFalse);
      expect(prefs.getString('anmeldung.instanzbenutzer'), isNull);
    });
  });

  group('Gespeicherte Anmeldedaten gehören zu einer Instanzadresse (E7, E40)', () {
    const wurzel = 'https://moodle.schule.example';
    const schule = 'https://moodle.schule.example/schule';
    const schule2 = 'https://moodle.schule.example/schule2';
    const andere = 'https://moodle2.schule.example';
    const sicher = FlutterSecureStorage();

    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
    });

    tearDown(() => Anmeldedaten.testprofileErsatz = null);

    /// Gespeichert nach einer erfolgreichen Anmeldung, bei der Moodle
    /// [instanzadresse] bestätigt hat (MoodleZugang.instanz.anzeige).
    Future<void> gespeichertBei(String instanzadresse, String passwort, {String kennung = Profil.standardKennung, String? adresse}) =>
        Anmeldedaten.speichern('e.mustermann', passwort, kennung: kennung, adresse: adresse ?? instanzadresse, instanzadresse: instanzadresse);

    Future<Anmeldedaten> ladenFuer(String adresse, {String kennung = Profil.standardKennung}) =>
        Anmeldedaten.laden(kennung: kennung, adresse: adresse);

    Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

    Instanz instanz(String kennung, String adresse, {Anmeldeart art = Anmeldeart.passwort}) {
      final protokoll = Protokoll();
      final freigaben = Freigaben(protokoll);
      final moodle = MoodleZugang(protokoll);
      final profil = Profil(kennung: kennung, name: kennung, adresse: adresse, port: 47811, mcpName: kennung, anmeldeart: art);
      return Instanz(moodle, freigaben, McpDienst(Einstellungen(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil));
    }

    test('ein Format für alle Profile: anmeldung.instanzadresse und anmeldung.passwort, an der Wurzel ohne Pfad', () async {
      for (final (gespeichert, erwartet) in [
        (wurzel, 'https://moodle.schule.example'),
        ('HTTPS://Moodle.Schule.Example:443/', 'https://moodle.schule.example'),
        (schule, 'https://moodle.schule.example/schule'),
        ('https://moodle.schule.example:8443/schule/', 'https://moodle.schule.example:8443/schule'),
      ]) {
        await gespeichertBei(gespeichert, 'geheim');
        final p = await prefs();
        expect(p.getString('anmeldung.instanzadresse'), erwartet, reason: gespeichert);
        expect(await sicher.read(key: 'anmeldung.passwort'), 'geheim', reason: gespeichert);
        expect(p.getKeys().where((k) => k.contains('herkunft') || k.contains('wwwroot')), isEmpty, reason: gespeichert);
        expect(await sicher.read(key: 'moodle.passwort'), isNull, reason: gespeichert);
      }
    });

    test('gelesen nur, wenn die Adresse des Profils unter der gespeicherten Instanzadresse liegt', () async {
      await gespeichertBei(schule, 'geheim');
      for (final ja in [schule, '$schule/', '$schule/login/index.php', 'https://Moodle.Schule.Example:443/schule']) {
        final d = await ladenFuer(ja);
        expect(d.passwort, 'geheim', reason: ja);
        expect(d.instanzadresse, schule, reason: ja);
        expect(d.instanzHinweis, isNull, reason: ja);
      }
      for (final nein in [
        wurzel,
        schule2,
        'https://moodle.schule.example/schul',
        'https://moodle.schule.example/Schule',
        'https://moodle.schule.example:8443/schule',
        'http://moodle.schule.example/schule',
        'https://e.mustermann@moodle.schule.example/schule',
        'https://moodle.schule.example/schule/../schule',
        andere,
        '',
      ]) {
        final d = await ladenFuer(nein);
        expect(d.passwort, isNull, reason: nein);
        expect(d.instanzadresse, isNull, reason: nein);
        expect(d.instanzHinweis, isNotNull, reason: nein);
        expect(d.benutzer, 'e.mustermann', reason: nein);
      }
    });

    test('missing data gives the missing-password hint, not the address hint (#424)', () async {
      for (final fehlt in ['instanzadresse', 'instanzbenutzer', 'passwort']) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          if (fehlt != 'instanzadresse') 'anmeldung.instanzadresse': schule,
          if (fehlt != 'instanzbenutzer') 'anmeldung.instanzbenutzer': 'e.mustermann',
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({if (fehlt != 'passwort') 'anmeldung.passwort': 'geheim'});

        final d = await ladenFuer(schule);
        expect(d.merken, isTrue, reason: fehlt);
        expect(d.passwort, isNull, reason: fehlt);
        expect(d.missingPasswordHint, Anmeldedaten.missingPasswordText, reason: fehlt);
        expect(d.instanzHinweis, isNull, reason: fehlt);
        expect(d.speicherProblem, isNull, reason: fehlt);
      }
    });

    test('a stored instance address that does not fit gives only the address hint (#424)', () async {
      await gespeichertBei(schule, 'geheim');
      for (final nein in [wurzel, schule2, andere, '']) {
        final d = await ladenFuer(nein);
        expect(d.instanzHinweis, Anmeldedaten.instanzHinweisText, reason: nein);
        expect(d.missingPasswordHint, isNull, reason: nein);
      }
    });

    test('an der Wurzel gespeichert: gilt für jede Seite der Wurzel-Instanz, nicht für einen anderen Port oder Rechner', () async {
      await gespeichertBei(wurzel, 'geheim');
      for (final ja in [wurzel, '$wurzel/', '$wurzel:443', '$wurzel/login/index.php']) {
        expect((await ladenFuer(ja)).passwort, 'geheim', reason: ja);
      }
      for (final nein in ['$wurzel:8443', andere, 'http://moodle.schule.example']) {
        expect((await ladenFuer(nein)).passwort, isNull, reason: nein);
      }
    });

    test('zwei Profile auf demselben Rechner unter /schule und /schule2 teilen nichts', () async {
      await gespeichertBei(schule, 'geheim-s', kennung: 's');
      await gespeichertBei(schule2, 'geheim-z', kennung: 'z');
      expect((await ladenFuer(schule, kennung: 's')).passwort, 'geheim-s');
      expect((await ladenFuer(schule2, kennung: 'z')).passwort, 'geheim-z');
      expect((await ladenFuer(schule2, kennung: 's')).passwort, isNull);
      expect((await ladenFuer(schule, kennung: 'z')).passwort, isNull);
      await Anmeldedaten.loeschen(kennung: 's', adresse: schule);
      expect((await ladenFuer(schule2, kennung: 'z')).passwort, 'geheim-z');
      final p = await prefs();
      expect(p.getString('anmeldung.instanzadresse.z'), schule2);
      expect(p.getString('anmeldung.instanzadresse.s'), isNull);
    });

    for (final adresse in [wurzel, schule]) {
      test('$adresse: alter Benutzername wird nicht mit neuem Passwort gepaart', () async {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          'anmeldung.benutzer': 'altes-konto',
          'anmeldung.instanzadresse': adresse,
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': 'geheim'});
        final daten = await ladenFuer(adresse);
        expect((daten.benutzer, daten.passwort), (null, null));

        await Anmeldedaten.speichern('neues-konto', 'neues-passwort', adresse: adresse, instanzadresse: adresse);
        final neu = await ladenFuer(adresse);
        expect((neu.benutzer, neu.passwort), ('neues-konto', 'neues-passwort'));
        expect((await prefs()).getString('anmeldung.benutzer'), isNull);
      });

      test('$adresse: fehlgeschlagene Einstellungsschritte geben kein Mischpaar frei', () async {
        for (final schluessel in [
          'anmeldung.instanzadresse entfernen',
          'anmeldung.merken',
          'anmeldung.instanzbenutzer',
          'anmeldung.instanzadresse',
        ]) {
          // ignore: invalid_use_of_visible_for_testing_member
          SharedPreferences.setMockInitialValues({});
          // ignore: invalid_use_of_visible_for_testing_member
          FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': 'altes-passwort'});
          SharedPreferencesStorePlatform.instance = _EinstellungenMitFehler({
            'flutter.anmeldung.merken': true,
            'flutter.anmeldung.instanzbenutzer': 'altes-konto',
            'flutter.anmeldung.instanzadresse': adresse,
          }, 'flutter.$schluessel');

          await expectLater(
            Anmeldedaten.speichern('neues-konto', 'neues-passwort', adresse: adresse, instanzadresse: adresse),
            throwsA(isA<FileSystemException>()),
            reason: schluessel,
          );
          // Nach einem Neustart zählt der persistierte Stand, nicht der Cache.
          await (await prefs()).reload();
          final daten = await ladenFuer(adresse);
          if (schluessel.endsWith(' entfernen')) {
            expect((daten.benutzer, daten.passwort), ('altes-konto', 'altes-passwort'));
          } else {
            expect(daten.passwort, isNull, reason: schluessel);
          }
        }
      });

      test('$adresse: Abbruch vor dem neuen Passwort gibt das alte Passwort nicht frei', () async {
        await gespeichertBei(adresse, 'altes-passwort');
        FlutterSecureStoragePlatform.instance = _PasswortMitSchreibfehler();

        await expectLater(
          Anmeldedaten.speichern('neues-konto', 'neues-passwort', adresse: adresse, instanzadresse: adresse),
          throwsStateError,
        );
        await (await prefs()).reload();
        final daten = await ladenFuer(adresse);
        expect(daten.benutzer, 'neues-konto');
        expect(daten.passwort, isNull);
        expect(await sicher.read(key: 'anmeldung.passwort'), 'altes-passwort');
      });

      test('$adresse: ausgeschalteter Haken versucht fehlgeschlagenes Löschen erneut', () async {
        await gespeichertBei(adresse, 'geheim');
        final speicher = _PasswortMitLoeschfehler();
        FlutterSecureStoragePlatform.instance = speicher;

        await expectLater(Anmeldedaten.merkenSetzen(false, adresse: adresse), throwsStateError);
        expect((await ladenFuer(adresse)).passwort, isNull);
        expect((await prefs()).getString('anmeldung.instanzadresse'), adresse);
        expect(await sicher.read(key: 'anmeldung.passwort'), 'geheim');

        speicher.loeschenScheitert = false;
        expect((await ladenFuer(adresse)).passwort, isNull);
        expect((await prefs()).getString('anmeldung.instanzadresse'), isNull);
        expect((await prefs()).getString('anmeldung.instanzbenutzer'), isNull);
        expect(await sicher.read(key: 'anmeldung.passwort'), isNull);
      });

      test('$adresse: unticking reports the written flag even if the password cannot be deleted (#422)', () async {
        await gespeichertBei(adresse, 'geheim');
        FlutterSecureStoragePlatform.instance = _PasswortMitLoeschfehler();
        var flagWritten = false;

        await expectLater(
          Anmeldedaten.merkenSetzen(false, adresse: adresse, onFlagWritten: () => flagWritten = true),
          throwsStateError,
        );
        expect(flagWritten, isTrue, reason: 'the stored flag is off: the checkbox must show that');
      });

      test('$adresse: a flag that cannot be written is never reported as written (#422)', () async {
        for (final an in [false, true]) {
          // ignore: invalid_use_of_visible_for_testing_member
          SharedPreferences.setMockInitialValues({});
          SharedPreferencesStorePlatform.instance = _EinstellungenMitFehler({
            'flutter.anmeldung.merken': !an,
          }, 'flutter.anmeldung.merken');
          var flagWritten = false;

          await expectLater(
            Anmeldedaten.merkenSetzen(an, adresse: adresse, onFlagWritten: () => flagWritten = true),
            throwsA(isA<FileSystemException>()),
            reason: 'an: $an',
          );
          expect(flagWritten, isFalse, reason: 'an: $an');
        }
      });

      test('$adresse: ticking and unticking report the written flag (#422)', () async {
        for (final an in [true, false]) {
          var flagWritten = false;
          await Anmeldedaten.merkenSetzen(an, adresse: adresse, onFlagWritten: () => flagWritten = true);
          expect(flagWritten, isTrue, reason: 'an: $an');
          expect((await prefs()).getBool('anmeldung.merken'), an);
        }
      });

      test(
        '$adresse: false beim ersten Haken-Schreiben wird einmal wiederholt',
        () async {
          await gespeichertBei(adresse, 'geheim');
          final store = _HakenSchreibenEinmalFehlgeschlagen();
          SharedPreferencesStorePlatform.instance = store;

          await Anmeldedaten.merkenSetzen(false, adresse: adresse);

          expect(store.versuche, 2);
          expect((await prefs()).getBool('anmeldung.merken'), isFalse);
          expect(
            (await prefs()).getString('anmeldung.instanzadresse'),
            isNull,
          );
          expect(await sicher.read(key: 'anmeldung.passwort'), isNull);
        },
      );
    }

    test('alte Schlüssel werden nie gelesen: nach dem Update einmal neu eingeben', () async {
      for (final alt in [
        {'anmeldung.merken': true, 'anmeldung.benutzer': 'e.mustermann', 'anmeldung.herkunft': 'https://moodle.schule.example:443'},
        {'anmeldung.merken': true, 'anmeldung.benutzer': 'e.mustermann', 'anmeldung.wwwroot': schule},
        {'anmeldung.merken': true, 'anmeldung.benutzer': 'e.mustermann'},
      ]) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues(alt);
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'altes-passwort'});
        for (final a in [wurzel, schule]) {
          final d = await ladenFuer(a);
          expect(d.passwort, isNull, reason: '$alt $a');
          expect(d.benutzer, isNull, reason: '$alt $a');
          // Nothing assigned yet: a missing password, not a changed address (#424).
          expect(d.missingPasswordHint, Anmeldedaten.missingPasswordText, reason: '$alt $a');
          expect(d.instanzHinweis, isNull, reason: '$alt $a');
        }
        // Laden räumt nichts auf: Das geschieht beim Speichern und Löschen.
        expect(await sicher.read(key: 'moodle.passwort'), 'altes-passwort', reason: '$alt');
      }
    });

    test('alte Schlüssel werden beim Speichern entfernt: je Profil genau ein Passwort', () async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.herkunft': 'https://moodle.schule.example:443',
        'anmeldung.herkunft.p': 'https://moodle.schule.example:443',
        'anmeldung.herkunft.q': 'https://moodle.schule.example:443',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'alt', 'moodle.passwort.p': 'alt-p', 'moodle.passwort.q': 'alt-q'});
      await gespeichertBei(wurzel, 'neu');
      await gespeichertBei(schule, 'neu-p', kennung: 'p');
      final p = await prefs();
      expect(p.getString('anmeldung.herkunft'), isNull);
      expect(p.getString('anmeldung.herkunft.p'), isNull);
      expect(await sicher.read(key: 'moodle.passwort'), isNull);
      expect(await sicher.read(key: 'moodle.passwort.p'), isNull);
      // Ein anderes Profil bleibt, wie es ist.
      expect(p.getString('anmeldung.herkunft.q'), isNotNull);
      expect(await sicher.read(key: 'moodle.passwort.q'), 'alt-q');
      expect((await ladenFuer(wurzel)).passwort, 'neu');
      expect((await ladenFuer(schule, kennung: 'p')).passwort, 'neu-p');
    });

    test('alte Schlüssel werden beim Löschen und beim Abwählen des Hakens entfernt', () async {
      for (final loeschen in <Future<void> Function()>[
        () => Anmeldedaten.loeschen(adresse: wurzel),
        () => Anmeldedaten.merkenSetzen(false, adresse: wurzel),
      ]) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          'anmeldung.benutzer': 'e.mustermann',
          'anmeldung.herkunft': 'https://moodle.schule.example:443',
          'anmeldung.instanzadresse': wurzel,
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'alt', 'anmeldung.passwort': 'neu'});
        await loeschen();
        final p = await prefs();
        expect(p.getKeys().where((k) => k != 'anmeldung.merken'), isEmpty);
        expect(p.getBool('anmeldung.merken'), isFalse);
        expect(await sicher.read(key: 'moodle.passwort'), isNull);
        expect(await sicher.read(key: 'anmeldung.passwort'), isNull);
      }
    });

    test('Haken aus beim Laden: auch die neuen Schlüssel werden entfernt (eine ältere Version ließe sie stehen)', () async {
      for (final kennung in [Profil.standardKennung, 'p']) {
        String k(String basis) => kennung == Profil.standardKennung ? basis : '$basis.$kennung';
        // So hinterlässt 0.13 ein Profil, dessen Haken sie abgewählt hat: Sie
        // löscht nur ihre eigenen Schlüssel.
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({k('anmeldung.merken'): false, k('anmeldung.instanzadresse'): schule});
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({k('anmeldung.passwort'): 'geheim'});
        final d = await ladenFuer(schule, kennung: kennung);
        expect((d.merken, d.benutzer, d.passwort), (false, null, null), reason: kennung);
        expect((await prefs()).getString(k('anmeldung.instanzadresse')), isNull, reason: kennung);
        expect(await sicher.read(key: k('anmeldung.passwort')), isNull, reason: kennung);
      }
    });

    test('Haken aus ohne neue Schlüssel: Laden fasst den sicheren Speicher nicht an', () async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({'anmeldung.merken': false});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'alt'});
      expect((await ladenFuer(wurzel)).merken, isFalse);
      expect(await sicher.read(key: 'moodle.passwort'), 'alt');
    });

    test('eine nicht lesbare Instanzadresse im Speicher gilt für keine Instanz', () async {
      for (final kaputt in ['http://moodle.schule.example', 'unsinn', '', 'https://moodle.schule.example/a/../b', 'https://e@moodle.schule.example']) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          'anmeldung.instanzbenutzer': 'e.mustermann',
          'anmeldung.instanzadresse': kaputt,
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': 'geheim'});
        for (final a in [wurzel, schule, 'http://moodle.schule.example']) {
          expect((await ladenFuer(a)).passwort, isNull, reason: '$kaputt $a');
        }
      }
    });

    test('Speichern mit einer Instanzadresse, die keine ist, macht das Passwort unlesbar', () async {
      await gespeichertBei(wurzel, 'geheim');
      await gespeichertBei('http://moodle.schule.example', 'anderes');
      expect((await prefs()).getString('anmeldung.instanzadresse'), isNull);
      expect((await ladenFuer(wurzel)).passwort, isNull);
    });

    test('neues Speichern ersetzt die Instanzadresse', () async {
      await gespeichertBei(schule, 'alt');
      await gespeichertBei(wurzel, 'neu');
      expect((await ladenFuer(schule)).passwort, isNull, reason: '/schule ist nicht die Wurzel-Instanzadresse');
      expect((await ladenFuer(wurzel)).passwort, 'neu');
      await gespeichertBei(schule2, 'neuer');
      expect((await ladenFuer(wurzel)).passwort, isNull);
      expect((await ladenFuer(schule)).passwort, isNull);
      expect((await ladenFuer(schule2)).passwort, 'neuer');
    });

    test('ein verworfenes Passwort lässt die Instanzadresse stehen, es gibt aber nichts zu lesen', () async {
      await gespeichertBei(schule, 'geheim');
      await Anmeldedaten.passwortVerwerfen(adresse: schule);
      final d = await ladenFuer(schule);
      expect(d.passwort, isNull);
      expect(d.instanzadresse, isNull);
      expect((await prefs()).getString('anmeldung.instanzadresse'), schule);
    });

    test('passwortVerwerfenWennGleich verwirft nur genau das gespeicherte Paar (#284)', () async {
      await gespeichertBei(schule, 'geheim');
      Future<bool> verwerfen({String benutzer = 'e.mustermann', String passwort = 'geheim', String? instanzadresse = schule}) =>
          Anmeldedaten.passwortVerwerfenWennGleich(
              adresse: schule, benutzer: benutzer, passwort: passwort, instanzadresse: instanzadresse);

      expect(await verwerfen(passwort: 'anderes'), isFalse, reason: 'inzwischen ein neues Passwort gespeichert');
      expect(await verwerfen(benutzer: 'a.anders'), isFalse, reason: 'ein anderes Konto');
      expect(await verwerfen(instanzadresse: schule2), isFalse, reason: 'eine andere Instanz');
      expect(await verwerfen(instanzadresse: null), isFalse, reason: 'ohne Instanzadresse ist nichts zu vergleichen');
      expect((await ladenFuer(schule)).passwort, 'geheim');

      expect(await verwerfen(), isTrue);
      final d = await ladenFuer(schule);
      expect(d.passwort, isNull);
      expect(d.merken, isTrue, reason: 'Haken und Benutzername bleiben');
      expect(d.benutzer, 'e.mustermann');
      // The stored instance address goes first (#423).
      expect((await prefs()).getString('anmeldung.instanzadresse'), isNull);
    });

    test('a rejected password whose deletion fails is not read again after a restart (#423)', () async {
      await gespeichertBei(schule, 'geheim');
      FlutterSecureStoragePlatform.instance = _PasswortMitLoeschfehler();

      final verworfen = await Anmeldedaten.passwortVerwerfenWennGleich(
          adresse: schule, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: schule);
      expect(verworfen, isTrue, reason: 'the rejected password is not used again');

      await (await prefs()).reload();
      final d = await ladenFuer(schule);
      expect(d.passwort, isNull);
      expect(d.merken, isTrue, reason: 'checkbox and user name stay');
      expect(d.benutzer, 'e.mustermann');
      expect(d.missingPasswordHint, Anmeldedaten.missingPasswordText);
    });

    test('locked keyring when discarding: the stored instance address goes anyway (#423)', () async {
      await gespeichertBei(schule, 'geheim');
      FlutterSecureStoragePlatform.instance = _PasswortNichtLesbar();

      final verworfen = await Anmeldedaten.passwortVerwerfenWennGleich(
          adresse: schule, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: schule);
      expect(verworfen, isTrue);

      // The keyring is unlocked again, the password is still there.
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': 'geheim'});
      await (await prefs()).reload();
      expect((await ladenFuer(schule)).passwort, isNull);
    });

    test('discarding fails only if neither the instance address nor the password can be removed (#423)', () async {
      for (final loeschenScheitert in [true, false]) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({});
        SharedPreferencesStorePlatform.instance = _EinstellungenMitFehler({
          'flutter.anmeldung.merken': true,
          'flutter.anmeldung.instanzbenutzer': 'e.mustermann',
          'flutter.anmeldung.instanzadresse': schule,
        }, 'flutter.anmeldung.instanzadresse entfernen');
        final speicher = _PasswortMitLoeschfehler()..loeschenScheitert = loeschenScheitert;
        FlutterSecureStoragePlatform.instance = speicher;
        final verwerfen = Anmeldedaten.passwortVerwerfenWennGleich(
            adresse: schule, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: schule);

        if (loeschenScheitert) {
          await expectLater(verwerfen, throwsStateError, reason: 'the password would go out again');
        } else {
          expect(await verwerfen, isTrue, reason: 'the password is gone');
          expect(await sicher.read(key: 'anmeldung.passwort'), isNull);
        }
      }
    });

    test('passwortVerwerfenWennGleich hält andere Speicherzugriffe desselben Profils nicht auf (#284)', () async {
      await gespeichertBei(wurzel, 'geheim');
      // A deadlock would never end; the emergency brake names it (#498).
      final beide = await bisEreignis(
        Future.wait<Object>([
          Anmeldedaten.passwortVerwerfenWennGleich(
              adresse: wurzel, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: wurzel),
          ladenFuer(wurzel),
        ]),
        was: 'Discarding the password and loading the same profile, side by side',
      );
      expect(beide.first, isTrue);
      expect((beide.last as Anmeldedaten).passwort, isNull, reason: 'nacheinander: erst verworfen, dann gelesen');
    });

    test('Umbenennen behält das Gespeicherte: es hängt an der Kennung, nicht am Namen', () async {
      await gespeichertBei(wurzel, 'geheim', kennung: 'profil-1');
      final umbenannt = Profil(kennung: 'profil-1', name: 'Neuer Name', adresse: wurzel, port: 47811, mcpName: 'x');
      expect((await ladenFuer(umbenannt.adresse, kennung: umbenannt.kennung)).passwort, 'geheim');
      expect((await ladenFuer(wurzel, kennung: 'profil-2')).merken, isFalse);
    });

    test('passtZu: gleiche Instanzadresse nach dem Bereinigen (/login, /login/index.php), nie eine tiefere oder andere', () {
      expect(Anmeldedaten.passtZu(schule, schule), isTrue);
      expect(Anmeldedaten.passtZu(schule, '$schule/'), isTrue);
      expect(Anmeldedaten.passtZu(schule, '$schule/login'), isTrue);
      expect(Anmeldedaten.passtZu(schule, '$schule/login/index.php'), isTrue);
      expect(Anmeldedaten.passtZu(wurzel, '$wurzel/login/index.php'), isTrue);
      expect(Anmeldedaten.passtZu(schule, '$schule/my/'), isFalse);
      expect(Anmeldedaten.passtZu(wurzel, '$schule/my/'), isFalse);
      expect(Anmeldedaten.passtZu(wurzel, schule), isFalse);
      expect(Anmeldedaten.passtZu(schule, schule2), isFalse);
      expect(Anmeldedaten.passtZu(schule2, schule), isFalse);
      expect(Anmeldedaten.passtZu(schule, wurzel), isFalse);
      expect(Anmeldedaten.passtZu(schule, 'https://moodle.schule.example:8443/schule'), isFalse);
      expect(Anmeldedaten.passtZu('unsinn', schule), isFalse);
      expect(Anmeldedaten.passtZu(schule, 'unsinn'), isFalse);
    });

    test('der Start reicht die gespeicherte Instanzadresse an die Anmeldung weiter und meldet nur passende Profile an', () async {
      await gespeichertBei(schule, 'geheim-s', kennung: 's1');
      await gespeichertBei(wurzel, 'geheim-w', kennung: 'w1');
      await gespeichertBei(schule2, 'geheim-z', kennung: 'z1');
      await gespeichertBei(wurzel, 'geheim-a', kennung: 'a1');
      final sichtbar = instanz('sichtbar', wurzel);
      final gesendet = <String>[];
      await weitereProfileAnmelden(
        [sichtbar, instanz('s1', '$schule/'), instanz('w1', wurzel), instanz('z1', schule), instanz('a1', andere)],
        sichtbar: sichtbar,
        anmelden: (i, adresse, benutzer, passwort, instanzadresse) async =>
            gesendet.add('${i.dienst.profil.kennung}|$passwort|$instanzadresse'),
      );
      // z1 gehört zu /schule2, seine Adresse zeigt auf /schule; a1s Adresse ist
      // ein anderer Rechner: beide nichts.
      expect(gesendet, ['s1|geheim-s|$schule', 'w1|geheim-w|$wurzel']);
    });

    test('der Start meldet ein SSO-Profil nie an, auch mit gespeichertem Passwort', () async {
      await gespeichertBei(wurzel, 'geheim-p', kennung: 'p');
      await gespeichertBei(wurzel, 'geheim-q', kennung: 'q');
      final gelesen = <String>[];
      final gesendet = <String>[];
      await weitereProfileAnmelden(
        [instanz('s', wurzel), instanz('p', wurzel, art: Anmeldeart.sso), instanz('q', wurzel)],
        sichtbar: instanz('s', wurzel),
        laden: (profil) {
          gelesen.add(profil.kennung);
          return Anmeldedaten.laden(kennung: profil.kennung, adresse: profil.adresse);
        },
        anmelden: (i, adresse, benutzer, passwort, instanzadresse) async => gesendet.add(i.dienst.profil.kennung),
      );
      expect(gelesen, isNot(contains('p')), reason: 'das Passwort eines SSO-Profils wird nicht einmal gelesen');
      expect(gesendet, ['q']);
    });

    test('der Wechsel auf SSO (E41) löscht anmeldung.instanzadresse und anmeldung.passwort, an der Wurzel und unter /schule; andere Profile bleiben', () async {
      for (final adresse in [wurzel, schule]) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({});
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({});
        await gespeichertBei(adresse, 'geheim-p', kennung: 'p');
        await gespeichertBei(schule2, 'geheim-q', kennung: 'q');
        expect((await prefs()).getString('anmeldung.instanzadresse.p'), adresse);

        final profil = Profil(kennung: 'p', name: 'p', adresse: adresse, port: 47811, mcpName: 'p', anmeldeart: Anmeldeart.sso);
        final protokoll = Protokoll();
        await gespeicherteAnmeldedatenFuerSsoLoeschen(profil, protokoll);

        final p = await prefs();
        expect(p.getKeys().where((k) => k.endsWith('.p') && k != 'anmeldung.merken.p'), isEmpty, reason: adresse);
        expect(p.getBool('anmeldung.merken.p'), isFalse, reason: adresse);
        expect(await sicher.read(key: 'anmeldung.passwort.p'), isNull, reason: adresse);
        final d = await ladenFuer(adresse, kennung: 'p');
        expect((d.merken, d.benutzer, d.passwort, d.instanzadresse), (false, null, null, null), reason: adresse);
        expect(protokoll.eintraege.map((e) => e.text).join('\n'), contains('Gespeicherte Anmeldedaten gelöscht'));
        // Das Profil unter /schule2 behält sein Gespeichertes.
        expect(p.getString('anmeldung.instanzadresse.q'), schule2, reason: adresse);
        expect((await ladenFuer(schule2, kennung: 'q')).passwort, 'geheim-q', reason: adresse);
      }
    });
  });

  group('Gespeichert wird nur nach erfolgreicher Anmeldung mit Haken (E7, E40)', () {
    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
    });

    Future<Map<String, Object?>> stand() async {
      final p = await SharedPreferences.getInstance();
      return {
        'instanzadresse': p.getString('anmeldung.instanzadresse'),
        'passwort': await const FlutterSecureStorage().read(key: 'anmeldung.passwort'),
      };
    }

    /// Eine Anmeldung, bei der Moodle [instanzadresse] bestätigt; mit [fehler]
    /// scheitert sie stattdessen so, wie MoodleZugang.anmelden scheitert.
    Future<void> versuch(String adresse, String instanzadresse,
        {Object? fehler, bool merken = true, bool gespeichert = false, String passwort = 'neu'}) async {
      final nachher = await anmeldenUndSpeichern(
        anmelden: () async => fehler == null ? instanzadresse : throw fehler,
        merken: merken,
        gespeichert: gespeichert,
        benutzer: 'e.mustermann',
        passwort: passwort,
        kennung: Profil.standardKennung,
        adresse: adresse,
      );
      await nachher?.call();
    }

    final fehlversuche = <String, Object>{
      'Passwort abgelehnt': MoodleAnmeldungAbgelehnt('abgelehnt'),
      'andere Instanzadresse': MoodleFehler('andere Instanzadresse'),
      'nicht erreichbar': MoodleNichtErreichbar('weg'),
    };

    for (final (name, adresse) in [
      ('an der Wurzel', 'https://moodle.schule.example'),
      ('unter /schule', 'https://moodle.schule.example/schule'),
    ]) {
      test('$name: Erfolg mit Haken speichert zur bestätigten Instanzadresse', () async {
        await versuch(adresse, adresse, passwort: 'geheim');
        expect(await stand(), {'instanzadresse': adresse, 'passwort': 'geheim'});
        expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'geheim');
      });

      test('$name: ein Fehlversuch speichert nichts', () async {
        for (final f in fehlversuche.entries) {
          await expectLater(versuch(adresse, adresse, fehler: f.value), throwsA(same(f.value)), reason: f.key);
          expect(await stand(), {'instanzadresse': null, 'passwort': null}, reason: f.key);
        }
      });

      test('$name: ein Fehlversuch ersetzt nichts, auch nicht für eine andere Instanzadresse', () async {
        await versuch(adresse, adresse, passwort: 'alt');
        final vorher = await stand();
        for (final f in fehlversuche.entries) {
          for (final andere in ['https://moodle.schule.example/schule2', 'https://moodle.schule.example', adresse]) {
            await expectLater(versuch(andere, andere, fehler: f.value), throwsA(same(f.value)), reason: '${f.key} $andere');
            expect(await stand(), vorher, reason: '${f.key} $andere');
          }
        }
        expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'alt');
      });

      test('$name: ohne Haken und bei einer automatischen Anmeldung wird nichts gespeichert', () async {
        await versuch(adresse, adresse, merken: false);
        expect(await stand(), {'instanzadresse': null, 'passwort': null});
        await versuch(adresse, adresse, passwort: 'alt');
        final vorher = await stand();
        await versuch(adresse, adresse, gespeichert: true, passwort: 'anders');
        expect(await stand(), vorher);
      });
    }
  });
}

class _EinstellungenMitFehler extends InMemorySharedPreferencesStore {
  _EinstellungenMitFehler(super.data, this.fehlerBei) : super.withData();

  final String fehlerBei;

  @override
  Future<bool> remove(String key) async {
    if ('$key entfernen' == fehlerBei) return false;
    return super.remove(key);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == fehlerBei) return false;
    return super.setValue(valueType, key, value);
  }
}

class _HakenSchreibenEinmalFehlgeschlagen extends InMemorySharedPreferencesStore {
  _HakenSchreibenEinmalFehlgeschlagen() : super.withData({});

  int versuche = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.anmeldung.merken' &&
        value == false &&
        versuche++ == 0) {
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _PasswortMitLoeschfehler extends TestFlutterSecureStoragePlatform {
  _PasswortMitLoeschfehler() : super({'anmeldung.passwort': 'geheim'});

  bool loeschenScheitert = true;

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    if (loeschenScheitert) throw StateError('Passwortspeicher nicht verfügbar');
    await super.delete(key: key, options: options);
  }
}

class _PasswortMitSchreibfehler extends TestFlutterSecureStoragePlatform {
  _PasswortMitSchreibfehler() : super({'anmeldung.passwort': 'altes-passwort'});

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async => throw StateError('Passwortspeicher nicht verfügbar');
}

/// A secure storage that can neither be read nor deleted, like a locked
/// keyring (#423).
class _PasswortNichtLesbar extends TestFlutterSecureStoragePlatform {
  _PasswortNichtLesbar() : super({'anmeldung.passwort': 'geheim'});

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async =>
      throw StateError('Passwortspeicher gesperrt');

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async =>
      throw StateError('Passwortspeicher gesperrt');
}
