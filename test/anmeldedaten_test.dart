import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart' show Instanz, anmeldenUndBinden, gespeicherteAnmeldedatenFuerSsoLoeschen, weitereProfileAnmelden;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/testzugang.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  test('Testzugang mit Basispfad (E40): das Testprofil für /schule bindet weder /schule2 noch die Wurzel', () {
    const zuordnung = <String, ({String datei, String adresse})>{
      'testprofil': (datei: 'testzugang.env', adresse: 'https://moodle.schule.example/schule/'),
    };
    Profil mit(String adresse) => Profil(kennung: 'testprofil', name: 'Test', adresse: adresse, port: 47811, mcpName: 'test');
    for (final a in [
      'https://moodle.schule.example/schule',
      'https://moodle.schule.example/schule/',
      'HTTPS://MOODLE.SCHULE.EXAMPLE:443/schule',
    ]) {
      expect(Anmeldedaten.testzugangZuordnungPasst(mit(a), zuordnung), isTrue, reason: a);
    }
    for (final a in [
      'https://moodle.schule.example',
      'https://moodle.schule.example/',
      'https://moodle.schule.example/schule2',
      'https://moodle.schule.example/schul',
      'https://moodle.schule.example/schule/login',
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
    // Umgekehrt: ein Testprofil an der Wurzel bindet /schule nicht.
    const wurzel = <String, ({String datei, String adresse})>{
      'testprofil': (datei: 'testzugang.env', adresse: 'https://moodle.schule.example'),
    };
    expect(Anmeldedaten.testzugangZuordnungPasst(mit('https://moodle.schule.example/schule'), wurzel), isFalse);
    // Der Schlüssel selbst: Herkunft und Basispfad.
    expect(Testzugang.adresseSchluessel('https://Moodle.Schule.Example:443/schule/'), 'https://moodle.schule.example/schule');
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
        'anmeldung.benutzer': 'e.mustermann',
        'anmeldung.herkunft': 'https://moodle.schule.example:443',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'echtes-passwort'});
    });

    tearDown(() => Anmeldedaten.testprofileErsatz = null);

    void testzugangBinden() => Anmeldedaten.testprofileErsatz = {
          Profil.standardKennung: (datei: 'testzugang.env', adresse: adresse),
        };

    Future<void> gemeinsamUnveraendert() async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue);
      expect(prefs.getString('anmeldung.benutzer'), 'e.mustermann');
      expect(prefs.getString('anmeldung.herkunft'), 'https://moodle.schule.example:443');
      expect(await sicher.read(key: 'moodle.passwort'), 'echtes-passwort');
    }

    test('speichern im Testzugang schreibt weder Haken und Benutzername noch Passwort', () async {
      testzugangBinden();
      await Anmeldedaten.speichern('testlehrkraft', 'test-passwort', adresse: adresse);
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

    test('ohne Testzugang (andere Adresse) gilt alles wie gewohnt', () async {
      testzugangBinden();
      const echt = 'https://moodle.schule.example';
      await Anmeldedaten.speichern('e.mustermann', 'neues-passwort', adresse: echt);
      expect(await sicher.read(key: 'moodle.passwort'), 'neues-passwort');
      await Anmeldedaten.passwortVerwerfen(adresse: echt);
      expect(await sicher.read(key: 'moodle.passwort'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue, reason: 'Haken und Benutzername bleiben');
      expect(prefs.getString('anmeldung.benutzer'), 'e.mustermann');
      await Anmeldedaten.loeschen(adresse: echt);
      expect(prefs.getBool('anmeldung.merken'), isFalse);
      expect(prefs.getString('anmeldung.benutzer'), isNull);
    });
  });

  group('Gespeicherte Anmeldedaten gelten nur für die bestätigte Herkunft', () {
    const a = 'https://moodle.schule.example';
    const b = 'https://moodle2.schule.example';
    const sicher = FlutterSecureStorage();

    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
    });

    tearDown(() => Anmeldedaten.testprofileErsatz = null);

    Future<Anmeldedaten> ladenFuer(String adresse, {String kennung = Profil.standardKennung}) =>
        Anmeldedaten.laden(kennung: kennung, adresse: adresse);

    test('die Herkunft wird normalisiert: Groß-/Kleinschreibung, Standardport, Pfad, Benutzerkennung', () {
      expect(Anmeldedaten.herkunftVon('https://moodle.schule.example'), 'https://moodle.schule.example:443');
      expect(Anmeldedaten.herkunftVon('HTTPS://Moodle.Schule.EXAMPLE:443/'), 'https://moodle.schule.example:443');
      expect(Anmeldedaten.herkunftVon('https://moodle.schule.example./moodle?x=1#y'), 'https://moodle.schule.example:443');
      expect(Anmeldedaten.herkunftVon(' https://u:p@moodle.schule.example:8443/ '), 'https://moodle.schule.example:8443');
      expect(Anmeldedaten.herkunftVon('https://[2001:db8::1]/'), 'https://[2001:db8::1]:443');
    });

    test('keine Herkunft für Unbrauchbares: kein https, kein Host, ungültiger Port', () {
      for (final x in ['', 'moodle.schule.example', 'http://moodle.schule.example', 'https://', 'https://:8443', 'ftp://x.example', 'https://x.example:0', '::::']) {
        expect(Anmeldedaten.herkunftVon(x), isNull, reason: x);
      }
    });

    test('gleiche Herkunft: das Passwort wird gelesen, auch in anderer Schreibweise', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      for (final x in [a, '$a/', '$a:443', 'HTTPS://MOODLE.SCHULE.EXAMPLE:443/kurs']) {
        final d = await ladenFuer(x);
        expect(d.passwort, 'geheim', reason: x);
        expect(d.herkunftHinweis, isNull, reason: x);
      }
    });

    test('anderer Host: das Passwort wird nicht gelesen, die Lehrkraft bekommt einen Hinweis', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      final d = await ladenFuer(b);
      expect(d.passwort, isNull);
      expect(d.benutzer, 'e.mustermann');
      expect(d.herkunftHinweis, isNotNull);
      expect(d.herkunftHinweis, contains('neu anmelden'));
    });

    test('anderer Port: das Passwort wird nicht gelesen', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      expect((await ladenFuer('$a:8443')).passwort, isNull);
      expect((await ladenFuer('$a:8443')).herkunftHinweis, isNotNull);
    });

    test('eine fehlgeschlagene Anmeldung verschiebt die Bindung nie: auch nach einem Neustart bleibt das Passwort gesperrt', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      // Die Adresse ist geändert, die manuelle Anmeldung scheitert: speichern
      // wird nie aufgerufen. Nach dem „Neustart" gilt weiter die alte Herkunft.
      expect((await ladenFuer(b)).passwort, isNull);
      expect((await ladenFuer(b)).passwort, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.herkunft'), 'https://moodle.schule.example:443');
      expect(await sicher.read(key: 'moodle.passwort'), 'geheim');
      // Zurück zur alten Adresse: wieder erlaubt.
      expect((await ladenFuer(a)).passwort, 'geheim');
    });

    test('der Start meldet kein Profil an, dessen Adresse nicht zur gespeicherten Herkunft passt', () async {
      Instanz instanz(String kennung, String adresse) {
        final protokoll = Protokoll();
        final freigaben = Freigaben(protokoll);
        final moodle = MoodleZugang(protokoll);
        final profil = Profil(kennung: kennung, name: kennung, adresse: adresse, port: 47811, mcpName: kennung);
        return Instanz(
          moodle,
          freigaben,
          McpDienst(Einstellungen(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil),
        );
      }

      await Anmeldedaten.speichern('e.mustermann', 'geheim-p', adresse: a, kennung: 'p');
      await Anmeldedaten.speichern('e.mustermann', 'geheim-q', adresse: a, kennung: 'q');
      final sichtbar = instanz('s', a);
      final p = instanz('p', b); // Adresse geändert
      final q = instanz('q', '$a:443/'); // gleiche Herkunft
      final gesendet = <String>[];
      await weitereProfileAnmelden(
        [sichtbar, p, q],
        sichtbar: sichtbar,
        anmelden: (i, adresse, benutzer, passwort, wurzel) async => gesendet.add('${i.dienst.profil.kennung}|$adresse|$passwort'),
      );
      expect(gesendet, ['q|$a:443/|geheim-q']);
    });

    test('der Start meldet ein SSO-Profil nie an, auch mit gespeichertem Passwort', () async {
      Instanz instanz(String kennung, Anmeldeart art) {
        final protokoll = Protokoll();
        final freigaben = Freigaben(protokoll);
        final moodle = MoodleZugang(protokoll);
        final profil = Profil(kennung: kennung, name: kennung, adresse: a, port: 47811, mcpName: kennung, anmeldeart: art);
        return Instanz(
          moodle,
          freigaben,
          McpDienst(Einstellungen(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil),
        );
      }

      await Anmeldedaten.speichern('e.mustermann', 'geheim-p', adresse: a, kennung: 'p');
      await Anmeldedaten.speichern('e.mustermann', 'geheim-q', adresse: a, kennung: 'q');
      final gelesen = <String>[];
      final gesendet = <String>[];
      await weitereProfileAnmelden(
        [instanz('s', Anmeldeart.passwort), instanz('p', Anmeldeart.sso), instanz('q', Anmeldeart.passwort)],
        sichtbar: instanz('s', Anmeldeart.passwort),
        laden: (profil) {
          gelesen.add(profil.kennung);
          return Anmeldedaten.laden(kennung: profil.kennung, adresse: profil.adresse);
        },
        anmelden: (i, adresse, benutzer, passwort, wurzel) async => gesendet.add(i.dienst.profil.kennung),
      );
      expect(gelesen, isNot(contains('p')), reason: 'das Passwort eines SSO-Profils wird nicht einmal gelesen');
      expect(gesendet, ['q']);
    });

    test('der Wechsel auf SSO löscht Haken, Benutzername, Passwort und Bindung und sagt es im Protokoll', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a, kennung: 'p');
      final profil = Profil(kennung: 'p', name: 'p', adresse: a, port: 47811, mcpName: 'p', anmeldeart: Anmeldeart.sso);
      final protokoll = Protokoll();
      await gespeicherteAnmeldedatenFuerSsoLoeschen(profil, protokoll);
      final d = await ladenFuer(a, kennung: 'p');
      expect(d.merken, isFalse);
      expect(d.benutzer, isNull);
      expect(d.passwort, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('herkunft') && k.contains('p')), isEmpty);
      expect(protokoll.eintraege.map((e) => e.text).join('\n'), contains('Gespeicherte Anmeldedaten gelöscht'));
    });

    test('Umbenennen behält die Bindung: sie hängt an der Kennung, nicht am Namen', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a, kennung: 'profil-1');
      final umbenannt = Profil(kennung: 'profil-1', name: 'Neuer Name', adresse: a, port: 47811, mcpName: 'x');
      final d = await ladenFuer(umbenannt.adresse, kennung: umbenannt.kennung);
      expect(d.passwort, 'geheim');
      // Ein anderes Profil sieht die Bindung nicht.
      expect((await ladenFuer(a, kennung: 'profil-2')).merken, isFalse);
    });

    test('Altbestand ohne Herkunft: manuelle Anmeldung nötig, danach gilt die neue Bindung', () async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({'anmeldung.merken': true, 'anmeldung.benutzer': 'e.mustermann'});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'altes-passwort'});
      final alt = await ladenFuer(a);
      expect(alt.passwort, isNull);
      expect(alt.herkunftHinweis, isNotNull);
      await Anmeldedaten.speichern('e.mustermann', 'neues-passwort', adresse: b);
      expect((await ladenFuer(a)).passwort, isNull);
      final neu = await ladenFuer(b);
      expect(neu.passwort, 'neues-passwort');
      expect(neu.herkunftHinweis, isNull);
    });

    test('eine nicht lesbare oder nicht-https-Herkunft im Speicher gilt wie keine', () async {
      for (final kaputt in ['http://moodle.schule.example:80', 'unsinn', '']) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          'anmeldung.benutzer': 'e.mustermann',
          'anmeldung.herkunft': kaputt,
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'geheim'});
        expect((await ladenFuer(a)).passwort, isNull, reason: kaputt);
      }
    });

    test('ohne Adresse oder mit nicht-https-Adresse wird nichts gelesen', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      expect((await ladenFuer('')).passwort, isNull);
      expect((await ladenFuer('http://moodle.schule.example')).passwort, isNull);
    });

    test('Speichern mit unbrauchbarer Adresse legt keine Bindung an', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      await Anmeldedaten.speichern('e.mustermann', 'anderes', adresse: 'http://moodle.schule.example');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.herkunft'), isNull);
      expect((await ladenFuer(a)).passwort, isNull);
    });

    test('Löschen und Haken weg entfernen auch die Bindung', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      await Anmeldedaten.merkenSetzen(false, adresse: a);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.herkunft'), isNull);
    });

    test('ein verworfenes Passwort lässt die Bindung stehen, es gibt aber nichts zu lesen', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a);
      await Anmeldedaten.passwortVerwerfen(adresse: a);
      expect((await ladenFuer(a)).passwort, isNull);
    });

    test('weitere Profile tragen eigene Schlüssel für die Herkunft', () async {
      await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: a, kennung: 'profil-1');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.herkunft.profil-1'), 'https://moodle.schule.example:443');
      expect(prefs.getString('anmeldung.herkunft'), isNull);
    });
  });

  group('Basispfad (E40): die Bindung schließt den Ordner der Instanz ein', () {
    const wurzel = 'https://moodle.schule.example';
    const schule = 'https://moodle.schule.example/schule';
    const schule2 = 'https://moodle.schule.example/schule2';
    const sicher = FlutterSecureStorage();

    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
    });

    /// Gespeichert nach einer erfolgreichen Anmeldung, bei der Moodle [wwwroot]
    /// bestätigt hat (MoodleZugang.instanz.anzeige).
    Future<void> gespeichertBei(String adresse, String wwwroot, String passwort, {String kennung = Profil.standardKennung}) =>
        Anmeldedaten.speichern('e.mustermann', passwort, kennung: kennung, adresse: adresse, wurzel: wwwroot);

    Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

    test('der Wechsel auf SSO (E41) löscht auch anmeldung.wwwroot, an der Wurzel und mit Basispfad; andere Profile bleiben', () async {
      for (final (adresse, schluessel) in [(wurzel, 'anmeldung.herkunft.p'), (schule, 'anmeldung.wwwroot.p')]) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({});
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({});
        await gespeichertBei(adresse, adresse, 'geheim-p', kennung: 'p');
        await gespeichertBei(schule2, schule2, 'geheim-q', kennung: 'q');
        expect((await prefs()).getString(schluessel), isNotNull, reason: adresse);

        final profil = Profil(kennung: 'p', name: 'p', adresse: adresse, port: 47811, mcpName: 'p', anmeldeart: Anmeldeart.sso);
        await gespeicherteAnmeldedatenFuerSsoLoeschen(profil, Protokoll());

        final p = await prefs();
        expect(p.getKeys().where((k) => k.endsWith('.p') && k != 'anmeldung.merken.p'), isEmpty, reason: adresse);
        expect(p.getBool('anmeldung.merken.p'), isFalse, reason: adresse);
        expect(await sicher.read(key: 'moodle.passwort.p'), isNull, reason: adresse);
        final d = await Anmeldedaten.laden(kennung: 'p', adresse: adresse);
        expect((d.merken, d.benutzer, d.passwort, d.wurzel), (false, null, null, null), reason: adresse);
        // Das Profil unter /schule2 behält seine Bindung.
        expect(p.getString('anmeldung.wwwroot.q'), isNotNull, reason: adresse);
        expect((await Anmeldedaten.laden(kennung: 'q', adresse: schule2)).passwort, 'geheim-q', reason: adresse);
      }
    });

    test('mit Basispfad nur anmeldung.wwwroot, nie anmeldung.herkunft', () async {
      await gespeichertBei('$schule/login/index.php', schule, 'geheim');
      expect((await prefs()).getString('anmeldung.wwwroot'), schule);
      expect((await prefs()).getString('anmeldung.herkunft'), isNull);
      // Eine Version ohne Basispfad liest nur anmeldung.herkunft: keine Bindung,
      // kein Passwort an die Wurzel des Rechners.
      expect(Anmeldedaten.herkunftVon((await prefs()).getString('anmeldung.herkunft') ?? ''), isNull);
    });

    test('ohne Basispfad genau der bisherige Schlüssel und Wert, keine Migration', () async {
      await gespeichertBei(wurzel, wurzel, 'geheim');
      expect((await prefs()).getString('anmeldung.herkunft'), 'https://moodle.schule.example:443');
      expect((await prefs()).getString('anmeldung.wwwroot'), isNull);
      final d = await Anmeldedaten.laden(adresse: wurzel);
      expect(d.passwort, 'geheim');
      expect(d.wurzel, 'https://moodle.schule.example:443');
    });

    test('Altbestand unter anmeldung.herkunft bleibt gültig und gilt als Bindung an die Wurzel', () async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.benutzer': 'e.mustermann',
        'anmeldung.herkunft': 'https://moodle.schule.example:443',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'alt'});
      expect((await Anmeldedaten.laden(adresse: wurzel)).wurzel, 'https://moodle.schule.example:443');
      // Mit einer Adresse im Ordner gelesen wie bisher, aber nur an die Wurzel
      // gebunden: Bestätigt Moodle /schule, geht es nicht hinaus
      // (wwwroot_ermitteln_test.dart).
      final d = await Anmeldedaten.laden(adresse: schule);
      expect(d.passwort, 'alt');
      expect(d.wurzel, 'https://moodle.schule.example:443');
      expect((await prefs()).getString('anmeldung.herkunft'), 'https://moodle.schule.example:443');
      expect((await prefs()).getString('anmeldung.wwwroot'), isNull);
    });

    test('gelesen nur, wenn die Adresse des Profils zur gebundenen wwwroot gehört', () async {
      await gespeichertBei(schule, schule, 'geheim');
      for (final x in [schule, '$schule/', '$schule/login/index.php', 'HTTPS://MOODLE.SCHULE.EXAMPLE:443/schule', '$schule?x=1']) {
        final d = await Anmeldedaten.laden(adresse: x);
        expect(d.passwort, 'geheim', reason: x);
        expect(d.wurzel, schule, reason: x);
      }
      for (final x in [
        wurzel,
        schule2,
        '$wurzel/schul',
        '$wurzel/Schule',
        '$wurzel:8443/schule',
        'http://moodle.schule.example/schule',
        'https://e.mustermann@moodle.schule.example/schule',
        '$schule/../schule',
        '',
      ]) {
        final d = await Anmeldedaten.laden(adresse: x);
        expect(d.passwort, isNull, reason: x);
        expect(d.wurzel, isNull, reason: x);
        expect(d.herkunftHinweis, isNotNull, reason: x);
      }
    });

    test('zwei Profile auf demselben Rechner unter /schule und /schule2 teilen nichts', () async {
      await gespeichertBei(schule, schule, 'geheim-1', kennung: 'p1');
      await gespeichertBei(schule2, schule2, 'geheim-2', kennung: 'p2');
      expect((await prefs()).getString('anmeldung.wwwroot.p1'), schule);
      expect((await prefs()).getString('anmeldung.wwwroot.p2'), schule2);
      expect((await Anmeldedaten.laden(kennung: 'p1', adresse: schule)).passwort, 'geheim-1');
      expect((await Anmeldedaten.laden(kennung: 'p2', adresse: schule2)).passwort, 'geheim-2');
      // Vertauscht: keins der beiden Passwörter wird gelesen.
      expect((await Anmeldedaten.laden(kennung: 'p1', adresse: schule2)).passwort, isNull);
      expect((await Anmeldedaten.laden(kennung: 'p2', adresse: schule)).passwort, isNull);
      // Löschen in einem Profil lässt das andere stehen.
      await Anmeldedaten.loeschen(kennung: 'p1', adresse: schule);
      expect((await prefs()).getString('anmeldung.wwwroot.p1'), isNull);
      expect((await Anmeldedaten.laden(kennung: 'p2', adresse: schule2)).passwort, 'geheim-2');
    });

    test('neues Speichern ersetzt die Bindung, Löschen entfernt beide Schlüssel', () async {
      await gespeichertBei(wurzel, wurzel, 'eins');
      await gespeichertBei(schule, schule, 'zwei');
      expect((await prefs()).getString('anmeldung.herkunft'), isNull);
      expect((await Anmeldedaten.laden(adresse: wurzel)).passwort, isNull);
      await gespeichertBei(wurzel, wurzel, 'drei');
      expect((await prefs()).getString('anmeldung.wwwroot'), isNull);
      expect((await Anmeldedaten.laden(adresse: wurzel)).passwort, 'drei');
      await gespeichertBei(schule, schule, 'vier');
      await Anmeldedaten.loeschen(adresse: schule);
      expect((await prefs()).getString('anmeldung.wwwroot'), isNull);
      expect((await prefs()).getString('anmeldung.herkunft'), isNull);
      expect(await sicher.read(key: 'moodle.passwort'), isNull);
    });

    test('stehen beide Schlüssel da (Rückkehr zu einer älteren Version), wird nichts gelesen', () async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.benutzer': 'e.mustermann',
        'anmeldung.wwwroot': schule,
        'anmeldung.herkunft': 'https://moodle.schule.example:443',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'geheim'});
      for (final x in [wurzel, schule]) {
        expect((await Anmeldedaten.laden(adresse: x)).passwort, isNull, reason: x);
      }
    });

    test('eine unbrauchbare wwwroot im Speicher gilt wie keine', () async {
      for (final kaputt in ['unsinn', 'http://moodle.schule.example/schule', wurzel, '$wurzel/a/../schule', '']) {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          'anmeldung.benutzer': 'e.mustermann',
          'anmeldung.wwwroot': kaputt,
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'geheim'});
        expect((await Anmeldedaten.laden(adresse: schule)).passwort, isNull, reason: kaputt);
        expect((await Anmeldedaten.laden(adresse: wurzel)).passwort, isNull, reason: kaputt);
      }
    });

    test('passtZu: gleiche Herkunft, Pfad am oder unter dem Basispfad', () {
      expect(Anmeldedaten.passtZu(schule, schule), isTrue);
      expect(Anmeldedaten.passtZu(schule, '$schule/my/'), isTrue);
      expect(Anmeldedaten.passtZu(schule, schule2), isFalse);
      expect(Anmeldedaten.passtZu(schule, wurzel), isFalse);
      expect(Anmeldedaten.passtZu(schule, '$wurzel:8443/schule'), isFalse);
      expect(Anmeldedaten.passtZu(schule, 'http://moodle.schule.example/schule'), isFalse);
      expect(Anmeldedaten.passtZu('https://moodle.schule.example:443', schule), isTrue);
      expect(Anmeldedaten.passtZu('https://moodle.schule.example:443', 'https://moodle2.schule.example'), isFalse);
    });

    test('der Start reicht die gebundene wwwroot an die Anmeldung weiter', () async {
      Instanz instanz(String kennung, String adresse) {
        final protokoll = Protokoll();
        final freigaben = Freigaben(protokoll);
        final moodle = MoodleZugang(protokoll);
        final profil = Profil(kennung: kennung, name: kennung, adresse: adresse, port: 47811, mcpName: kennung);
        return Instanz(moodle, freigaben, McpDienst(Einstellungen(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil));
      }

      await gespeichertBei(schule, schule, 'geheim-s', kennung: 's1');
      await gespeichertBei(wurzel, wurzel, 'geheim-w', kennung: 'w1');
      await gespeichertBei(schule2, schule2, 'geheim-z', kennung: 'z1');
      final sichtbar = instanz('sichtbar', wurzel);
      final gesendet = <String>[];
      await weitereProfileAnmelden(
        [sichtbar, instanz('s1', '$schule/'), instanz('w1', wurzel), instanz('z1', schule)],
        sichtbar: sichtbar,
        anmelden: (i, adresse, benutzer, passwort, wurzel) async =>
            gesendet.add('${i.dienst.profil.kennung}|$passwort|$wurzel'),
      );
      // z1 ist an /schule2 gebunden, seine Adresse zeigt auf /schule: nichts.
      expect(gesendet, ['s1|geheim-s|$schule', 'w1|geheim-w|https://moodle.schule.example:443']);
    });
  });

  group('Bindung nur nach erfolgreicher Anmeldung mit Haken (E7, E40)', () {
    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
    });

    Future<Map<String, Object?>> stand() async {
      final p = await SharedPreferences.getInstance();
      return {
        'herkunft': p.getString('anmeldung.herkunft'),
        'wwwroot': p.getString('anmeldung.wwwroot'),
        'passwort': await const FlutterSecureStorage().read(key: 'moodle.passwort'),
      };
    }

    /// Eine Anmeldung, bei der Moodle [wwwroot] bestätigt; mit [fehler] scheitert
    /// sie stattdessen so, wie MoodleZugang.anmelden scheitert.
    Future<void> versuch(String adresse, String wwwroot, {Object? fehler, bool merken = true, bool gespeichert = false, String passwort = 'neu'}) async {
      final binden = await anmeldenUndBinden(
        anmelden: () async => fehler == null ? wwwroot : throw fehler,
        merken: merken,
        gespeichert: gespeichert,
        benutzer: 'e.mustermann',
        passwort: passwort,
        kennung: Profil.standardKennung,
        adresse: adresse,
      );
      await binden?.call();
    }

    final fehlversuche = <String, Object>{
      'Passwort abgelehnt': MoodleAnmeldungAbgelehnt('abgelehnt'),
      'wwwroot passt nicht': MoodleFehler('andere wwwroot'),
      'nicht erreichbar': MoodleNichtErreichbar('weg'),
    };

    for (final (name, adresse, wwwroot, schluessel) in [
      ('an der Wurzel', 'https://moodle.schule.example', 'https://moodle.schule.example', 'herkunft'),
      ('unter /schule', 'https://moodle.schule.example/schule', 'https://moodle.schule.example/schule', 'wwwroot'),
    ]) {
      test('$name: Erfolg mit Haken bindet', () async {
        await versuch(adresse, wwwroot, passwort: 'geheim');
        final s = await stand();
        expect(s['passwort'], 'geheim');
        expect(s[schluessel], isNotNull);
        expect(s[schluessel == 'herkunft' ? 'wwwroot' : 'herkunft'], isNull);
        expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'geheim');
      });

      test('$name: ein Fehlversuch setzt keine Bindung', () async {
        for (final f in fehlversuche.entries) {
          await expectLater(versuch(adresse, wwwroot, fehler: f.value), throwsA(same(f.value)), reason: f.key);
          expect(await stand(), {'herkunft': null, 'wwwroot': null, 'passwort': null}, reason: f.key);
        }
      });

      test('$name: ein Fehlversuch ersetzt keine Bindung, auch nicht an eine andere wwwroot', () async {
        await versuch(adresse, wwwroot, passwort: 'alt');
        final vorher = await stand();
        for (final f in fehlversuche.entries) {
          for (final (andere, andereWurzel) in [
            ('https://moodle.schule.example/schule2', 'https://moodle.schule.example/schule2'),
            ('https://moodle.schule.example', 'https://moodle.schule.example'),
            (adresse, wwwroot),
          ]) {
            await expectLater(versuch(andere, andereWurzel, fehler: f.value), throwsA(same(f.value)), reason: '${f.key} $andere');
            expect(await stand(), vorher, reason: '${f.key} $andere');
          }
        }
        expect((await Anmeldedaten.laden(adresse: adresse)).passwort, 'alt');
      });

      test('$name: ohne Haken und bei einer automatischen Anmeldung wird nichts gespeichert', () async {
        await versuch(adresse, wwwroot, merken: false);
        expect(await stand(), {'herkunft': null, 'wwwroot': null, 'passwort': null});
        await versuch(adresse, wwwroot, passwort: 'alt');
        final vorher = await stand();
        await versuch(adresse, wwwroot, gespeichert: true, passwort: 'anders');
        expect(await stand(), vorher);
      });
    }
  });
}
