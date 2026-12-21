// Bildschirmfoto und SSO-Anmeldung über ihre Eingänge gegen einen nachgebauten
// Adapter: fail closed, Fähigkeiten, Freigabe und das Aufräumen auf jedem
// Ausgang. Wie der Adapter für Edge und Chrome spricht, prüft
// browser_pipe_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/anmelde_browser_gesteuert.dart';
import 'package:moocp/moodle/bildschirmfoto.dart';
import 'package:moocp/moodle/browser_adapter.dart';
import 'package:moocp/moodle/browser_entscheidung.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sso_anmeldung.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/fake_browser_adapter.dart';

const _basis = 'https://moodle.schule.example';
const _seite = '/mod/page/view.php?id=7';

void main() {
  late Directory ordner;
  late FakeBrowserStarter starter;
  late Protokoll protokoll;
  setUp(() {
    ordner = Directory.systemTemp.createTempSync('moocp_gesteuert_');
    starter = FakeBrowserStarter();
    protokoll = Protokoll();
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  void aufgeraeumt(FakeAdapter a) {
    expect(a.log.last, 'beenden');
    expect(starter.prozess!.beendet_, isTrue, reason: 'Browser beendet');
    expect(ordner.listSync().whereType<Directory>(), isEmpty, reason: 'Profil gelöscht');
  }

  group('Bildschirmfoto', () {
    final geholt = <String>[];
    setUp(geholt.clear);

    Future<Aufnahme> lauf(FakeAdapter a, {bool druck = false, Future<void>? abbruch}) => aufnehmen(
      basis: Instanzadresse.ausEingabe(_basis)!,
      holen: (methode, adresse, {required seiten, rumpf, dokument = false}) async {
        geholt.add('$methode $adresse');
        return Antwort(200, Uri.parse(adresse), Uint8List.fromList(utf8.encode('<html></html>')), 'text/html');
      },
      protokoll: protokoll,
      pfad: _seite,
      inhalt: ('#region-main', null),
      arbeitsordner: ordner.path,
      druck: druck,
      starter: starter,
      adapter: a.bau,
      browserWahl: fakeWahl,
      abbruch: abbruch,
      hartBeenden: (_, _) async => 0,
    );

    test('Erfolg: Kanal, dann Anhalten, dann erst die Seite; danach aufgeräumt', () async {
      final a = FakeAdapter();
      expect((await lauf(a)).bilder, hasLength(1));
      expect(a.log, [
        'verbinden',
        'fenster 1280x900',
        'anfragenHalten',
        'vorJederSeite',
        'navigieren $_basis$_seite',
        'aufnehmen',
        'beenden',
      ]);
      expect(a.antworten.single.$2, isA<Beantworten>());
      aufgeraeumt(a);
    });

    test('Lange Seite: Fenster so hoch wie die Seite, bevor gemessen wird (#34)', () async {
      final a = FakeAdapter()..seitenhoehe = 2500;
      await lauf(a);
      expect(a.log.where((z) => z.startsWith('fenster')), ['fenster 1280x900', 'fenster 1280x2500']);
    });

    test('Seite scrollt in einem Kasten: das Fenster wächst nach der Lage des Inhalts (#34)', () async {
      final a = FakeAdapter(messungen: ['{"x":0,"y":800,"w":100,"h":500,"sperren":[]}']);
      await lauf(a);
      expect(a.log.where((z) => z.startsWith('fenster')), ['fenster 1280x900', 'fenster 1280x1300']);
    });

    String lage(num x) => '{"x":$x,"y":0,"w":100,"h":50,"sperren":[]}';

    test('Layout bewegt sich noch: erst die ruhige Lage wird aufgenommen (#34)', () async {
      final a = FakeAdapter(messungen: [lage(0), lage(40), lage(40), lage(40)]);
      expect((await lauf(a)).bilder, hasLength(1));
      expect(a.log.where((z) => z == 'aufnehmen'), hasLength(1));
    });

    test('Lage ändert sich während der Aufnahme: neuer Versuch, dann ein gültiges Bild (#34)', () async {
      final a = FakeAdapter(messungen: [lage(0), lage(0), lage(40), lage(40), lage(40), lage(40)]);
      final r = await lauf(a);
      expect(r.bilder, hasLength(1));
      expect(a.log.where((z) => z == 'aufnehmen'), hasLength(2));
    });

    test('Lage ändert sich bei jedem Versuch: kein Bild statt eines verschobenen (#34)', () async {
      final a = FakeAdapter(messungen: [
        for (var i = 0; i < 3; i++) ...[lage(i * 100), lage(i * 100), lage(i * 100 + 50)],
      ]);
      await expectLater(lauf(a), throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('Layout'))));
      aufgeraeumt(a);
    });

    test('unbekannter Inhalt wird gesperrt und nie an die App gegeben', () async {
      final a = FakeAdapter(anfragen: const [
        BrowserAnfrage(
          methode: 'POST',
          adresse: '$_basis/lib/ajax/service.php',
          art: RessourcenArt.sonstiges,
          rumpf: RumpfUnbekannt(),
        ),
      ]);
      final bild = await lauf(a);
      expect(geholt, ['GET $_basis$_seite']);
      expect(a.antworten.last.$2, isA<Sperren>());
      expect(bild.gesperrt.single, contains(rumpfUnbekannt));
    });

    test('der Browser nimmt die Antwort nicht an: sperren und als Befund nennen', () async {
      final a = FakeAdapter(antwortenScheitern: true);
      // Das Dokument bleibt ungeladen; die Aufnahme läuft trotzdem zu Ende.
      final bild = await lauf(a);
      expect(a.antworten.last.$2, isA<Sperren>().having((e) => e.gescheitert, 'gescheitert', isTrue));
      expect(bild.gesperrt.single, contains('Invalid InterceptionId'));
      aufgeraeumt(a);
    });

    test('Steuerkanal kommt nicht zustande: nichts geladen, aufgeräumt', () async {
      final a = FakeAdapter(kanalFehler: 'kein Kanal');
      await expectLater(lauf(a), throwsA(isA<MoodleFehler>()));
      expect(a.log, ['verbinden', 'beenden']);
      expect(geholt, isEmpty);
      aufgeraeumt(a);
    });

    test('Browser geht beim Laden zu: Fehler, aufgeräumt', () async {
      final a = FakeAdapter(endetBeimLaden: true);
      await expectLater(
        lauf(a),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('Verbindung beendet'))),
      );
      aufgeraeumt(a);
    });

    test('Client bricht ab: MoodleAbgebrochen, aufgeräumt', () async {
      final a = FakeAdapter(haengtBeimLaden: true);
      final abbruch = Completer<void>();
      final f = lauf(a, abbruch: abbruch.future);
      f.ignore();
      while (!a.log.any((l) => l.startsWith('navigieren'))) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      abbruch.complete();
      await expectLater(f, throwsA(isA<MoodleAbgebrochen>()));
      aufgeraeumt(a);
    });

    test('„wie gedruckt“ ohne Druckmedium: klare Meldung statt eines anderen Bilds', () async {
      final a = FakeAdapter(
        faehigkeiten: const BrowserFaehigkeiten(
          druckEmulation: false,
          anfrageRumpf: true,
          cookieZugriff: true,
          abgeschotteteRahmen: true,
        ),
      );
      await expectLater(
        lauf(a, druck: true),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('kann „wie gedruckt“ nicht'))),
      );
      expect(geholt, isEmpty);
      expect(a.log, isNot(contains('aufnehmen')));
      aufgeraeumt(a);
    });

    test('ohne Anhalten abgeschotteter Rahmen gibt es kein Bild (A1)', () async {
      final a = FakeAdapter(
        faehigkeiten: const BrowserFaehigkeiten(
          druckEmulation: true,
          anfrageRumpf: true,
          cookieZugriff: true,
          abgeschotteteRahmen: false,
        ),
      );
      await expectLater(
        lauf(a),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('abgeschottete Rahmen'))),
      );
      expect(a.log.where((l) => l.startsWith('navigieren')), isEmpty);
      aufgeraeumt(a);
    });

    test('Freigabe abgelehnt: Browser und Profil schon vorher weg, kein Bild abgelegt', () async {
      final a = FakeAdapter();
      final fg = Freigaben(protokoll);
      final f = aufnahmeAnbieten(
        aufnahme: () => lauf(a),
        kursZeile: () async => null,
        freigaben: fg,
        wozu: 'Prüfen, ob die Formeln gesetzt werden',
        seite: 'Textseite „Muster“ (cmid 7)',
        adresse: Uri.parse('$_basis$_seite'),
        druck: false,
        name: 'cm-7',
        arbeitsordner: ordner.path,
      );
      while (fg.aktuell == null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      aufgeraeumt(a);
      fg.entscheiden(false);
      expect(await f, contains('Nicht freigegeben'));
      expect(ordner.listSync(), isEmpty);
    });
  });

  group('SSO-Anmeldung', () {
    GesteuerterAnmeldeStarter anmeldung(FakeAdapter a) => GesteuerterAnmeldeStarter(
      arbeitsordner: ordner.path,
      protokoll: protokoll,
      starter: starter,
      adapter: a.bau,
      browserWahl: fakeWahl,
      hartBeenden: (_, _) async => 0,
    );

    test('Erfolg: sichtbar, Cookies nur des Instanz-Rechners, danach aufgeräumt', () async {
      final a = FakeAdapter(
        navigationBeimOeffnen: '$_basis/my/',
        cookieListe: const [
          (name: 'MoodleSession', wert: 'w', domain: 'moodle.schule.example'),
          (name: 'idp', wert: 'geheim', domain: 'idp.example'),
        ],
      );
      final cookies = await ssoBrowserAnmelden(basis: Uri.parse(_basis), starter: anmeldung(a));
      expect(cookies, {'MoodleSession': 'w'});
      expect(a.log, ['verbinden', 'navigationenVerfolgen', 'navigieren $_basis/login/index.php', 'beenden']);
      expect(a.cookieAbfragen.single.toString(), startsWith('$_basis/'));
      expect(starter.schalter, isNot(contains('--headless=new')));
      expect(starter.schalter, contains('--remote-debugging-pipe'));
      aufgeraeumt(a);
    });

    test('unter /schule: Anmeldeseite und Cookie-Abfrage unter dem Basispfad (#197)', () async {
      final a = FakeAdapter(
        navigationBeimOeffnen: '$_basis/schule/my/',
        cookieListe: const [(name: 'MoodleSession', wert: 'w', domain: 'moodle.schule.example')],
      );
      final cookies = await ssoBrowserAnmelden(basis: Uri.parse('$_basis/schule'), starter: anmeldung(a));
      expect(cookies, {'MoodleSession': 'w'});
      expect(a.log, contains('navigieren $_basis/schule/login/index.php'));
      expect(a.cookieAbfragen.single.path, '/schule/',
          reason: 'Moodle setzt das Sitzungscookie auf den Pfad der wwwroot; an / sendet der Browser es nicht');
      aufgeraeumt(a);
    });

    test('Fenster zu: abgebrochen, aufgeräumt', () async {
      final a = FakeAdapter()..seiteZu.complete();
      await expectLater(
        ssoBrowserAnmelden(basis: Uri.parse(_basis), starter: anmeldung(a)),
        throwsA(isA<SsoAbgebrochen>().having((e) => e.grund, 'grund', SsoAbbruchGrund.browserGeschlossen)),
      );
      aufgeraeumt(a);
    });

    test('in der App abgebrochen: aufgeräumt', () async {
      final a = FakeAdapter();
      await expectLater(
        ssoBrowserAnmelden(basis: Uri.parse(_basis), starter: anmeldung(a), abbruch: Future<void>.value()),
        throwsA(isA<SsoAbgebrochen>()),
      );
      aufgeraeumt(a);
    });

    test('Steuerkanal kommt nicht zustande: nichts geladen, aufgeräumt', () async {
      final a = FakeAdapter(kanalFehler: 'kein Kanal');
      await expectLater(
        ssoBrowserAnmelden(basis: Uri.parse(_basis), starter: anmeldung(a)),
        throwsA(isA<MoodleFehler>()),
      );
      expect(a.log, ['verbinden', 'beenden']);
      aufgeraeumt(a);
    });

    test('ohne Zugriff auf Cookies: Meldung, bevor die Anmeldeseite lädt', () async {
      final a = FakeAdapter(
        faehigkeiten: const BrowserFaehigkeiten(
          druckEmulation: true,
          anfrageRumpf: true,
          cookieZugriff: false,
          abgeschotteteRahmen: true,
        ),
      );
      await expectLater(
        ssoBrowserAnmelden(basis: Uri.parse(_basis), starter: anmeldung(a)),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('Cookies'))),
      );
      expect(a.log.where((l) => l.startsWith('navigieren ')), isEmpty);
      aufgeraeumt(a);
    });
  });
}
