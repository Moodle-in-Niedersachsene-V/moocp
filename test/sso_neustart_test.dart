// Die SSO-Anmeldung übersteht mit dem Haken „Anmeldung aufrechterhalten“ einen
// Neustart (E41, #638): Gegen ein Moodle-Doppel auf 127.0.0.1, einen
// nachgebauten Anmelde-Browser und einen Speicher im Arbeitsspeicher. Ein
// Neustart ist hier ein neuer Zugang über demselben Speicher.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/installer/installer_logik.dart';
import 'package:moocp/installer/installer_start.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hilfen/fake_anmelde_browser.dart';

const _schluessel = 'anmeldung.sitzung.p';

void main() {
  late HttpServer server;
  late Uri basis;
  late Protokoll protokoll;
  final zugaenge = <MoodleZugang>[];
  final anfragen = <String>[];

  /// Die Sitzung, die das Doppel gelten lässt.
  var gueltig = 'gut';
  /// Wie das Doppel eine ungültige Sitzung abweist: 'formular', 'anbieter'
  /// (Umleitung zum Anbieter) oder 'stoerung' (500, für jede Anfrage).
  var antwort = 'formular';
  /// Setzt das Doppel mit der nächsten Antwort eine neue Sitzungskennung.
  String? neueKennung;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.bereit;
    Anmeldedaten.schluesselbundEntsperrer = () async => Schluesselbund.bereit;
    gueltig = 'gut';
    antwort = 'formular';
    neueKennung = null;
    anfragen.clear();
    zugaenge.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    basis = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      try {
        await req.drain<void>();
        if (req.uri.path != '/lib/ajax/service.php') anfragen.add('${req.method} ${req.uri.path}');
        final drin = (req.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '').contains('MoodleSessionx=$gueltig');
        final r = req.response;
        if (antwort == 'stoerung') {
          r.statusCode = 500;
        } else if (req.uri.path == '/lib/ajax/service.php') {
          // Der Sitzungswächter fragt im Hintergrund, womöglich noch mit der
          // Kennung von vorhin: Hier gilt die Sitzung immer.
          r
            ..headers.contentType = ContentType.json
            ..write('[{"error":false,"data":{"userid":42,"timeremaining":28800}}]');
        } else if (req.uri.path == '/login/logout.php') {
          gueltig = 'weg';
          r
            ..statusCode = 303
            ..headers.add(HttpHeaders.setCookieHeader, 'MoodleSessionx=gast; path=/')
            ..headers.set(HttpHeaders.locationHeader, '/');
        } else if (drin) {
          final neu = neueKennung;
          if (neu != null) {
            neueKennung = null;
            gueltig = neu;
            r.headers.add(HttpHeaders.setCookieHeader, 'MoodleSessionx=$neu; path=/');
          }
          r
            ..headers.contentType = ContentType.html
            ..write('<html><body><script>M.cfg = {"sesskey":"abc123","userId":42};</script></body></html>');
        } else if (req.uri.path != '/login/index.php') {
          r
            ..statusCode = 303
            ..headers.set(HttpHeaders.locationHeader, '/login/index.php');
        } else if (antwort == 'anbieter') {
          r
            ..statusCode = 303
            ..headers.set(HttpHeaders.locationHeader, 'https://anbieter.example/anmelden');
        } else {
          r
            ..headers.contentType = ContentType.html
            ..write('<html><input name="logintoken" value="t"></html>');
        }
        await r.close();
      } on HttpException {
        // Beim Schließen des Servers abgerissen.
      }
    });
    protokoll = Protokoll();
  });

  tearDown(() async {
    for (final z in zugaenge) {
      z.abmelden(stillschweigend: true);
    }
    Anmeldedaten.testprofileErsatz = null;
    await server.close(force: true);
  });

  Profil profil({bool haken = true, String? adresse, Anmeldeart art = Anmeldeart.sso}) => Profil(
    kennung: 'p',
    name: 'p',
    adresse: adresse ?? '$basis',
    port: 47811,
    mcpName: 'p',
    anmeldeart: art,
    anmeldungAufrechterhalten: haken,
  );

  /// Eine neu gestartete App: neuer Zugang, verdrahtet wie in main.dart.
  Instanz start(Profil p) {
    final zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, basis)..ssoAufrechterhalten = p.anmeldungAufrechterhalten;
    zugaenge.add(zugang);
    final freigaben = Freigaben(protokoll);
    final dienst = McpDienst(Einstellungen(), zugang, protokoll, freigaben, 'test-arbeitsordner', profil: p);
    final instanz = Instanz(zugang, freigaben, dienst);
    zugang.ssoStandGeaendert = (stand) => unawaited(ssoSitzungFesthalten(instanz, stand));
    return instanz;
  }

  Future<void> anmelden(Instanz i) => i.moodle.ssoAnmeldenFuerTest(
    starter: FakeAnmeldeStarter(cookies: {'MoodleSessionx': gueltig}, skript: (b) => b.navigiere('$basis/my/')),
  );

  /// Lässt die angestoßenen Speichervorgänge zu Ende kommen.
  Future<String?> gespeichert() async {
    await Future<void>.delayed(Duration.zero);
    await Anmeldedaten.vorgaengeAbwarten();
    return const FlutterSecureStorage().read(key: _schluessel);
  }

  String log() => protokoll.eintraege.map((e) => e.text).join('\n');

  test('mit Haken gespeichert; nach dem Neustart ohne Browser angemeldet, kein Cookie im Protokoll', () async {
    await anmelden(start(profil()));
    expect(await gespeichert(), contains('gut'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().map((k) => '${prefs.get(k)}').join(), isNot(contains('gut')));

    final neu = start(profil());
    anfragen.clear();
    expect(await ssoSitzungWiederherstellen(neu), isNull);
    expect(neu.moodle.angemeldet, isTrue);
    expect(neu.moodle.ssoSitzung, isTrue);
    expect(neu.moodle.eigeneId, 42);
    expect(anfragen, ['GET /login/index.php']);
    for (final wert in ['gut', 'abc123', 'MoodleSession']) {
      expect(log(), isNot(contains(wert)));
    }
  });

  test('ohne Haken wird nichts gespeichert', () async {
    await anmelden(start(profil(haken: false)));
    expect(await gespeichert(), isNull);
    final neu = start(profil(haken: false));
    anfragen.clear();
    expect(await ssoSitzungWiederherstellen(neu), isNull);
    expect(neu.moodle.angemeldet, isFalse);
    expect(anfragen, isEmpty);
  });

  for (final art in ['formular', 'anbieter']) {
    test('abgelaufen ($art): nicht gefolgt, gelöscht, Hinweis', () async {
      await anmelden(start(profil()));
      await gespeichert();
      gueltig = 'andere';
      antwort = art;
      final neu = start(profil());
      anfragen.clear();
      expect(await ssoSitzungWiederherstellen(neu), contains('abgelaufen'));
      expect(neu.moodle.angemeldet, isFalse);
      expect(anfragen, ['GET /login/index.php']);
      expect(await gespeichert(), isNull);
    });
  }

  test('Moodle nicht erreichbar: bleibt gespeichert, nicht angemeldet, ein Versuch', () async {
    await anmelden(start(profil()));
    await gespeichert();
    antwort = 'stoerung';
    final neu = start(profil());
    anfragen.clear();
    expect(await ssoSitzungWiederherstellen(neu), contains('bleibt gespeichert'));
    expect(neu.moodle.angemeldet, isFalse);
    expect(anfragen, hasLength(1));
    expect(await gespeichert(), contains('gut'));
    // Abmelden oder Profil löschen räumt auch ohne Anmeldung auf.
    await neu.moodle.abmeldenInMoodle();
    expect(await gespeichert(), isNull);
  });

  test('wechselt Moodle die Sitzungskennung, hat der Speicher den neuen Stand', () async {
    final i = start(profil());
    await anmelden(i);
    neueKennung = 'frisch';
    await i.moodle.lesen('/course/view.php?id=12');
    expect(await gespeichert(), contains('frisch'));
  });

  test('Abmelden löscht; der Cookie aus der Abmeldeantwort belebt nichts wieder', () async {
    final i = start(profil());
    await anmelden(i);
    await i.moodle.abmeldenInMoodle();
    expect(await gespeichert(), isNull);
  });

  test('Haken weg löscht, Haken setzen während der Sitzung speichert', () async {
    final i = start(profil());
    await anmelden(i);
    i.moodle.ssoAufrechterhaltenAendern(false);
    expect(await gespeichert(), isNull);
    neueKennung = 'frisch';
    await i.moodle.lesen('/course/view.php?id=12');
    expect(await gespeichert(), isNull);
    i.moodle.ssoAufrechterhaltenAendern(true);
    expect(await gespeichert(), contains('frisch'));
  });

  test('Ablauf im Betrieb löscht', () async {
    final i = start(profil());
    await anmelden(i);
    i.moodle.ssoWartefrist = const Duration(milliseconds: 20);
    gueltig = 'andere';
    await expectLater(i.moodle.lesen('/course/view.php?id=12'), throwsA(isA<MoodleFehler>()));
    expect(await gespeichert(), isNull);
  });

  test('andere Adresse: nichts wird gesendet, das Gespeicherte ist weg', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final neu = start(profil(adresse: '$basis/schule'));
    anfragen.clear();
    expect(await ssoSitzungWiederherstellen(neu), isNull);
    expect(anfragen, isEmpty);
    expect(await gespeichert(), isNull);
  });

  test('Profil auf Moodle-Passwort: gelöscht, ohne Anfrage', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final neu = start(profil(art: Anmeldeart.passwort));
    anfragen.clear();
    await ssoSitzungWiederherstellen(neu);
    expect(anfragen, isEmpty);
    expect(await gespeichert(), isNull);
  });

  for (final fall in ['zweite Instanz', 'Testzugang']) {
    test('$fall liest, überschreibt und löscht die gespeicherte Sitzung nicht', () async {
      await anmelden(start(profil()));
      final vorher = await gespeichert();
      final orte = umgebungFuerOrte!;
      if (fall == 'zweite Instanz') {
        if (!Platform.isLinux) return;
        umgebungFuerOrte = {...orte, instanzVariable: 'zz'};
      } else {
        Anmeldedaten.testprofileErsatz = {'p': (datei: 'x', adresse: '$basis')};
      }
      addTearDown(() => umgebungFuerOrte = orte);
      // Die Testbindung gilt nur für https-Adressen.
      final p = fall == 'Testzugang' ? profil(adresse: 'https://moodle.schule.example') : profil();
      if (fall == 'Testzugang') {
        Anmeldedaten.testprofileErsatz = {'p': (datei: 'x', adresse: p.adresse)};
      }
      final i = start(p);
      expect(await Anmeldedaten.sitzungLaden(kennung: 'p', adresse: p.adresse), isNull);
      gueltig = 'anders';
      await anmelden(i);
      await i.moodle.abmeldenInMoodle();
      expect(await gespeichert(), vorher);
    });
  }

  test('ohne Schlüsselbund: nichts gespeichert, Hinweis, die Anmeldung gilt', () async {
    Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.fehlt;
    final i = start(profil());
    final hinweise = <Future<String?>>[];
    i.moodle.ssoStandGeaendert = (stand) => hinweise.add(ssoSitzungFesthalten(i, stand));
    await anmelden(i);
    expect(i.moodle.angemeldet, isTrue);
    expect(await hinweise.last, contains('nicht gespeichert'));
    if (Platform.isLinux) expect(await gespeichert(), isNull);
    expect(log(), isNot(contains('gut')));
  });

  test('ein Fehler des Speichers nennt keinen Wert', () async {
    FlutterSecureStoragePlatform.instance = _SchreibenScheitert();
    final i = start(profil());
    await anmelden(i);
    await gespeichert().catchError((_) => null);
    expect(log(), contains('nicht gespeichert'));
    expect(log(), isNot(contains('gut')));
  });

  test('Abmelden während der Wiederherstellung: nicht angemeldet', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final neu = start(profil());
    final lauf = ssoSitzungWiederherstellen(neu, beginnt: () => scheduleMicrotask(() => neu.moodle.abmelden()));
    expect(await lauf, isNull);
    expect(neu.moodle.angemeldet, isFalse);
  });

  test('die Deinstallation räumt auch die gespeicherte Sitzung weg', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final ordner = Directory.systemTemp.createTempSync('moocp_sso_');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final orte = InstallerOrte({'HOME': ordner.path, 'XDG_CONFIG_HOME': ordner.path});
    Directory(orte.einstellungen).createSync(recursive: true);
    File('${orte.einstellungen}/einstellungen.json').writeAsStringSync(jsonEncode({
      'profile': [profil().toJson()],
    }));
    await alleAnmeldedatenLoeschen(orte);
    expect(await gespeichert(), isNull);
  });

  // Das Lesen aus dem Schlüsselbund kann dauern (Entsperren): Was die
  // Lehrkraft inzwischen tut, geht vor.
  for (final fall in ['Haken weg', 'Adresse geändert', 'Anmeldung von Hand']) {
    test('während des Lesens $fall: keine Wiederherstellung', () async {
      await anmelden(start(profil()));
      await gespeichert();
      final speicher = _LesenWartet({_schluessel: (await gespeichert())!});
      FlutterSecureStoragePlatform.instance = speicher;
      final neu = start(profil());
      var gesperrt = false;
      final lauf = ssoSitzungWiederherstellen(neu, beginnt: () => gesperrt = true);
      await speicher.gelesen.future;
      expect(gesperrt, isTrue, reason: 'das Formular ist vor dem Lesen gesperrt');
      if (fall == 'Haken weg') {
        neu.dienst.profil = profil(haken: false);
        neu.moodle.ssoAufrechterhaltenAendern(false);
      } else if (fall == 'Adresse geändert') {
        neu.dienst.profil = profil(adresse: '$basis/schule');
      } else {
        await neu.moodle.anmelden('https://moodle.schule.example', '', '').catchError((_) {});
      }
      anfragen.clear();
      speicher.weiter.complete();
      expect(await lauf, isNull);
      expect(neu.moodle.angemeldet, isFalse);
      expect(anfragen, isEmpty);
      if (fall == 'Haken weg') expect(neu.moodle.ssoAufrechterhalten, isFalse);
    });
  }

  test('ohne gespeicherte Sitzung wird nichts gesperrt', () async {
    var gesperrt = false;
    await ssoSitzungWiederherstellen(start(profil()), beginnt: () => gesperrt = true);
    expect(gesperrt, isFalse);
  });

  test('scheitert das Löschen beim Abmelden, kommt der Hinweis zurück', () async {
    final i = start(profil());
    Future<String?>? speichern;
    i.moodle.ssoStandGeaendert = (stand) => speichern = ssoSitzungFesthalten(i, stand);
    await anmelden(i);
    await speichern;
    Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.gesperrt;
    Anmeldedaten.schluesselbundEntsperrer = () async => Schluesselbund.gesperrt;
    final hinweis = await abmeldenMitHinweis(i.moodle, () => speichern);
    expect(i.moodle.angemeldet, isFalse);
    if (Platform.isLinux) expect(hinweis, contains('nicht löschen'));
  });

  test('ein hängender Speicher hält das Abmelden nicht auf', () async {
    final hinweis = await abmeldenMitHinweis(
      start(profil()).moodle,
      () => Completer<String?>().future,
      frist: const Duration(milliseconds: 10),
    );
    expect(hinweis, contains('noch nicht gelöscht'));
  });

  test('die Startrunde stellt auch ein Profil im Hintergrund wieder her', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final hinten = start(profil());
    final beansprucht = <Instanz>[];
    await weitereProfileAnmelden([hinten], sichtbar: start(profil()), beanspruchen: (i) {
      beansprucht.add(i);
      return true;
    });
    expect(hinten.moodle.angemeldet, isTrue);
    expect(beansprucht, [hinten]);
  });
}

class _SchreibenScheitert extends FlutterSecureStoragePlatform {
  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async =>
      throw StateError('gut');
  @override
  Future<String?> read({required String key, required Map<String, String> options}) async => null;
  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {}
  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async => false;
  @override
  Future<void> deleteAll({required Map<String, String> options}) async {}
  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async => {};
}

/// Ein sicherer Speicher, dessen Lesen erst auf [weiter] antwortet.
class _LesenWartet extends TestFlutterSecureStoragePlatform {
  _LesenWartet(super.data);
  final gelesen = Completer<void>();
  final weiter = Completer<void>();
  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    final wert = await super.read(key: key, options: options);
    if (!gelesen.isCompleted) gelesen.complete();
    await weiter.future;
    return wert;
  }
}
