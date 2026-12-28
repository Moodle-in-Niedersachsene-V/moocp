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
import 'package:moocp/profil_sitzungen.dart';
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

  /// Eine neu gestartete App: neuer Zugang in [ProfilSitzungen], verdrahtet wie
  /// in main.dart.
  ProfilSitzungen start(Profil p, {List<Profil> weitere = const []}) {
    final alle = [p, ...weitere];
    final einstellungen = _EinstellungenOhneDatei(profile: alle);
    final instanzen = [
      for (final pr in alle)
        () {
          final zugang = MoodleZugang.fuerTestOhneAnmeldung(protokoll, basis)
            ..ssoAufrechterhalten = pr.anmeldungAufrechterhalten;
          zugaenge.add(zugang);
          final freigaben = Freigaben(protokoll);
          final dienst = McpDienst(einstellungen, zugang, protokoll, freigaben, 'test-arbeitsordner', profil: pr);
          return Instanz(zugang, freigaben, dienst);
        }(),
    ];
    final s = ProfilSitzungen(einstellungen: einstellungen, protokoll: protokoll, instanzen: instanzen);
    addTearDown(s.dispose);
    return s;
  }

  Future<void> anmelden(ProfilSitzungen s) => s.aktiv.moodle.ssoAnmeldenFuerTest(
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
    await neu.startAnmeldung();
    expect(neu.meldung, isNull);
    expect(neu.aktiv.moodle.angemeldet, isTrue);
    expect(neu.aktiv.moodle.ssoSitzung, isTrue);
    expect(neu.aktiv.moodle.eigeneId, 42);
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
    await neu.startAnmeldung();
    expect(neu.meldung, isNull);
    expect(neu.aktiv.moodle.angemeldet, isFalse);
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
      await neu.startAnmeldung();
      expect(neu.meldung?.text, contains('abgelaufen'));
      expect(neu.aktiv.moodle.angemeldet, isFalse);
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
    await neu.startAnmeldung();
    expect(neu.meldung?.text, contains('bleibt gespeichert'));
    expect(neu.aktiv.moodle.angemeldet, isFalse);
    expect(anfragen, hasLength(1));
    expect(await gespeichert(), contains('gut'));
    // Abmelden oder Profil löschen räumt auch ohne Anmeldung auf.
    await neu.abmelden();
    expect(await gespeichert(), isNull);
  });

  test('wechselt Moodle die Sitzungskennung, hat der Speicher den neuen Stand', () async {
    final s = start(profil());
    await anmelden(s);
    neueKennung = 'frisch';
    await s.aktiv.moodle.lesen('/course/view.php?id=12');
    expect(await gespeichert(), contains('frisch'));
  });

  test('Abmelden löscht; der Cookie aus der Abmeldeantwort belebt nichts wieder', () async {
    final s = start(profil());
    await anmelden(s);
    await s.abmelden();
    expect(await gespeichert(), isNull);
  });

  test('Haken weg löscht, Haken setzen während der Sitzung speichert', () async {
    final s = start(profil());
    await anmelden(s);
    await s.aufrechterhaltenAendern(false);
    expect(await gespeichert(), isNull);
    neueKennung = 'frisch';
    await s.aktiv.moodle.lesen('/course/view.php?id=12');
    expect(await gespeichert(), isNull);
    await s.aufrechterhaltenAendern(true);
    expect(await gespeichert(), contains('frisch'));
  });

  test('Ablauf im Betrieb löscht', () async {
    final s = start(profil());
    await anmelden(s);
    s.aktiv.moodle.ssoWartefrist = const Duration(milliseconds: 20);
    gueltig = 'andere';
    await expectLater(s.aktiv.moodle.lesen('/course/view.php?id=12'), throwsA(isA<MoodleFehler>()));
    expect(await gespeichert(), isNull);
  });

  test('andere Adresse: nichts wird gesendet, das Gespeicherte ist weg', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final neu = start(profil(adresse: '$basis/schule'));
    anfragen.clear();
    await neu.startAnmeldung();
    expect(neu.meldung, isNull);
    expect(anfragen, isEmpty);
    expect(await gespeichert(), isNull);
  });

  test('Profil auf Moodle-Passwort: gelöscht, ohne Anfrage', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final neu = start(profil(art: Anmeldeart.passwort));
    anfragen.clear();
    await neu.startAnmeldung();
    expect(anfragen, isEmpty);
    // Beim Wechsel auf Passwort löscht die Sitzungs-Wiederherstellung bei SSO-Wechsel.
    await neu.anmeldeartWechseln(Anmeldeart.passwort);
    await Anmeldedaten.sitzungLoeschen(kennung: 'p', adresse: neu.profil.adresse);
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
      final s = start(p);
      expect(await Anmeldedaten.sitzungLaden(kennung: 'p', adresse: p.adresse), isNull);
      gueltig = 'anders';
      await anmelden(s);
      await s.abmelden();
      expect(await gespeichert(), vorher);
    });
  }

  test('ohne Schlüsselbund: nichts gespeichert, Hinweis, die Anmeldung gilt', () async {
    Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.fehlt;
    final s = start(profil());
    await anmelden(s);
    await Future<void>.delayed(Duration.zero);
    expect(s.aktiv.moodle.angemeldet, isTrue);
    expect(s.meldung?.text, contains('nicht gespeichert'));
    expect(await gespeichert(), isNull);
    expect(log(), isNot(contains('gut')));
  }, skip: Platform.isLinux ? false : 'Nur unter Linux kann der Schlüsselbund fehlen');

  test('ein Fehler des Speichers nennt keinen Wert', () async {
    FlutterSecureStoragePlatform.instance = _SchreibenScheitert();
    final s = start(profil());
    await anmelden(s);
    await gespeichert().catchError((_) => null);
    expect(log(), contains('nicht gespeichert'));
    expect(log(), isNot(contains('gut')));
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
    final zugang = (benutzer: 'e.mustermann', passwort: 'erfunden', herkunft: null, knopf: null);
    await Anmeldedaten.anbieterSpeichern(zugang, kennung: 'p', adresse: profil().adresse);
    expect(await Anmeldedaten.anbieterLaden(kennung: 'p', adresse: profil().adresse), isNotNull);
    await alleAnmeldedatenLoeschen(orte);
    expect(await gespeichert(), isNull);
    expect(await Anmeldedaten.anbieterLaden(kennung: 'p', adresse: profil().adresse), isNull);
  }, skip: Platform.isWindows ? 'Die Orte des Linux-Installers brauchen absolute POSIX-Pfade' : null);

  // Das Lesen aus dem Schlüsselbund kann dauern (Entsperren): Was die
  // Lehrkraft inzwischen tut, geht vor.
  for (final fall in ['Haken weg', 'Adresse geändert', 'Anmeldung von Hand']) {
    test('während des Lesens $fall: keine Wiederherstellung', () async {
      await anmelden(start(profil()));
      await gespeichert();
      final speicher = _LesenWartet({_schluessel: (await gespeichert())!});
      FlutterSecureStoragePlatform.instance = speicher;
      final neu = start(profil());
      final lauf = neu.startAnmeldung();
      await speicher.gelesen.future;
      expect(neu.wartet, isTrue, reason: 'das Formular ist vor dem Lesen gesperrt');
      if (fall == 'Haken weg') {
        await neu.aufrechterhaltenAendern(false);
      } else if (fall == 'Adresse geändert') {
        neu.aktiv.dienst.profil = profil(adresse: '$basis/schule');
      } else {
        await neu.aktiv.moodle.anmelden('https://moodle.schule.example', '', '').catchError((_) {});
      }
      anfragen.clear();
      speicher.weiter.complete();
      await lauf;
      expect(neu.aktiv.moodle.angemeldet, isFalse);
      expect(anfragen, isEmpty);
      if (fall == 'Haken weg') expect(neu.aktiv.moodle.ssoAufrechterhalten, isFalse);
    });
  }

  test('scheitert das Löschen beim Abmelden, kommt der Hinweis zurück', () async {
    final s = start(profil());
    await anmelden(s);
    await gespeichert();
    Anmeldedaten.schluesselbundPruefer = () async => Schluesselbund.gesperrt;
    Anmeldedaten.schluesselbundEntsperrer = () async => Schluesselbund.gesperrt;
    await s.abmelden();
    expect(s.aktiv.moodle.angemeldet, isFalse);
    if (Platform.isLinux) expect(s.meldung?.text, contains('nicht löschen'));
  });

  test('die Startrunde stellt auch ein Profil im Hintergrund wieder her', () async {
    await anmelden(start(profil()));
    await gespeichert();
    final sichtbar = Profil(
      kennung: 's',
      name: 's',
      adresse: '$basis',
      port: 47812,
      mcpName: 's',
    );
    final s = start(sichtbar, weitere: [profil()]);
    await s.startAnmeldung();
    expect(s.instanzen[1].moodle.angemeldet, isTrue);
  });
}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei({super.profile});
  @override
  Future<void> speichern() async {}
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
