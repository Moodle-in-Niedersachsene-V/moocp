// Ticket #433: Adminbereich über Zusatzadressen (E42, A9).
//
// Prüft alle vier Akzeptanzkriterien:
// 1. Zusatzadressen unter `/admin/` laden; Muster in gesperrte Bereiche
//    (Anmeldung, Anmeldeverfahren, Web-Services, Zugangsschlüssel, Passwort-
//    und Zugangsdatenseiten – auch unter `/admin/`) bleiben gesperrt.
// 2. Zustimmung (und Entwicklungs-Plugin-Dialog) heben Admin-Adressen hervor
//    und warnen, dass sie die ganze Instanz betreffen.
// 3. Schreiben über eine Admin-Zusatzadresse fragt auf jeder Freigabestufe
//    (`ab: keine` erzwungen), auch im Testbetrieb nie automatisch.
// 4. Positivliste und eingebaute Werkzeuge betreten den Adminbereich weiter
//    nicht.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sperrliste.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/datenschutz.dart' show DatenschutzAusgang, Datenschutzwarnung;
import 'package:moocp/plugin/moodle_schreiben.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';

import 'hilfen/plugin_adresse.dart';
import 'plugin_moodle_test.dart' show PluginTestMoodle;

PluginBeschreibung _beschreibung(List<Map<String, Object?>> zusatzadressen) => PluginBeschreibung.ausJson({
  'name': 'Admin-Werkzeug',
  'kurzname': 'adminwerk',
  'version': '2.0.0',
  'schnittstelle': 2,
  'programm': 'adminwerk.exe',
  'herkunft': 'Beispiel-Projekt',
  'zusatzadressen': zusatzadressen,
});

class _AdminTestKontext implements AufrufKontext {
  _AdminTestKontext(this.moodle, this.arbeitsordner, {this.antwort = PluginFreigabeAusgang.freigegeben});

  @override
  final MoodleZugang moodle;
  @override
  final String arbeitsordner;
  @override
  Protokoll get protokoll => moodle.protokoll;

  final PluginFreigabeAusgang antwort;
  Bestaetigungen? angefragtAb;
  int? angefragtLaufKurs;
  List<String>? angefragtPunkte;
  String? angefragtProtokolltitel;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
  }) => throw UnimplementedError();

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    String? protokolltitel,
    int? laufKurs,
  }) async {
    angefragtAb = ab;
    angefragtLaufKurs = laufKurs;
    angefragtPunkte = punkte;
    angefragtProtokolltitel = protokolltitel;
    return antwort;
  }

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => DatenschutzAusgang.sperren;

  @override
  String? get testDialogantworten => null;
}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei(Profil profil) : super(profile: [profil]);
  @override
  Future<void> speichern() async {}
}

void main() {
  group('Admin-Zusatzadressen und gesperrte Bereiche', () {
    test('konkrete Admin-Zusatzadressen laden und werden als Admin-Adresse erkannt', () {
      final b = _beschreibung([
        {'muster': '/admin/index.php', 'art': 'lesen', 'grund': 'Liest die Übersicht.'},
        {'muster': '/admin/plugins.php', 'art': 'lesen', 'grund': 'Liest installierte Plugins.'},
        {'muster': '/admin/settings.php', 'art': 'schreiben', 'grund': 'Ändert eine Einstellung.'},
        {'muster': '/admin/tool/task/*', 'art': 'schreiben', 'grund': 'Steuert geplante Aufgaben.'},
        {'muster': '/mod/beispiel/view.php', 'art': 'lesen', 'grund': 'Liest eine Aktivität.'},
      ]);
      expect(b.zusatzadressen, hasLength(5));
      for (var i = 0; i < 4; i++) {
        expect(b.zusatzadressen[i].istAdmin, isTrue, reason: b.zusatzadressen[i].muster.text);
      }
      expect(b.zusatzadressen[4].istAdmin, isFalse);
    });

    test('istAdminMuster und istAdminPfad erkennen /admin/ und /admin, aber keine anderen Pfade', () {
      for (final m in ['/admin/settings.php', '/admin/tool/task/*', '/admin', '/ADMIN/plugins.php', '/%61dmin/x.php']) {
        expect(istAdminMuster(Adressmuster.parsen(m)), isTrue, reason: m);
      }
      for (final m in ['/administration/x.php', '/mod/wiki/admin.php', '/course/admin/x.php', '/mod/page/view.php']) {
        expect(istAdminMuster(Adressmuster.parsen(m)), isFalse, reason: m);
      }
      for (final pfad in ['/admin/settings.php', '/admin', '/admin/', '/ADMIN/x.php', '/%61dmin/x.php']) {
        expect(istAdminPfad(pfad), isTrue, reason: pfad);
      }
      for (final pfad in ['/administration/x.php', '/mod/wiki/admin.php', '/course/view.php']) {
        expect(istAdminPfad(pfad), isFalse, reason: pfad);
      }
    });

    test('gesperrte Bereiche (auch unter /admin/) und breite Platzhalter bleiben abgewiesen', () {
      for (final muster in [
        '/admin/*',
        '/admin/tool/*',
        '/admin/webservice/tokens.php',
        '/admin/webservice/*',
        '/admin/auth.php',
        '/admin/oauth2callback.php',
        '/admin/tool/oauth2/issuers.php',
        '/admin/tool/oauth2/*',
        '/admin/tool/mfa/index.php',
        '/admin/tool/mfa/*',
        '/user/editadvanced.php',
        '/user/managetoken.php',
        '/login/index.php',
        '/auth/oauth2/login.php',
        '/webservice/rest/server.php',
        '/*',
        '/a*',
        '/ad*',
      ]) {
        expect(
          () => _beschreibung([
            {'muster': muster, 'art': 'lesen', 'grund': 'Test.'},
          ]),
          throwsA(isA<PluginFehler>()),
          reason: muster,
        );
      }
    });
  });

  group('Schreiben über eine Admin-Zusatzadresse fragt immer', () {
    late PluginTestMoodle moodle;
    late MoodleZugang zugang;
    late Protokoll protokoll;
    late AppAdresse app;

    setUp(() async {
      moodle = PluginTestMoodle();
      await moodle.starten();
      protokoll = Protokoll();
      zugang = await MoodleZugang.fuerTest(protokoll, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
      moodle.angefragt.clear();
      app = await AppAdresse.starten(protokoll);
      app.pluginAnmelden(
        'adminwerk',
        'Admin-Werkzeug',
        'schluessel-admin',
        zusatzadressen: [
          Zusatzadresse(Adressmuster.parsen('/admin/settings.php'), ZugriffsArt.schreiben, 'Ändert eine Einstellung.'),
        ],
      );
    });

    tearDown(() async {
      await app.beenden();
      await moodle.server.close(force: true);
    });

    ({String token, AngemeldeterAufruf angemeldet}) aufruf(AufrufKontext kontext, {Profil? profil}) {
      final token = aufrufToken();
      final p = profil ??
          Profil(
            kennung: 'standard',
            name: 'Moodle',
            adresse: moodle.basis.toString(),
            port: 47811,
            mcpName: 'moodle',
          );
      final angemeldet = app.aufrufAnmelden(
        'adminwerk',
        WerkzeugAufruf(
          name: 'adminwerk_setzen',
          args: const {},
          profil: p,
          token: token,
          abbruch: Completer<void>().future,
          kontext: kontext,
        ),
      );
      return (token: token, angemeldet: angemeldet);
    }

    test('erzwingt ab: keine unabhängig vom Wunsch des Plugins', () async {
      for (final gewuenscht in [null, 'mittel', 'alle', 'keine']) {
        final kontext = _AdminTestKontext(zugang, Directory.systemTemp.path);
        final a = aufruf(kontext);
        final r = await anAdresse(
          app.adresse,
          pfadZusatzFreigabe,
          {
            'methode': 'POST',
            'pfad': '/admin/settings.php?section=frontpagesettings',
            'felder': [
              {'name': 's__fullname', 'wert': 'Schule'},
            ],
            'titel': 'Einstellung speichern',
            'zusammenfassung': 'Setzt den Namen.',
            'ab': ?gewuenscht,
          },
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(r.status, 200, reason: 'ab=$gewuenscht');
        expect(r.json['ausgang'], 'freigegeben', reason: 'ab=$gewuenscht');
        expect(r.json['ohneFrage'], isNull, reason: 'ab=$gewuenscht');
        expect(r.json['testbetrieb'], isNull, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtAb, Bestaetigungen.keine, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtLaufKurs, isNull, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtPunkte!.first, contains('Adminbereich'));
        a.angemeldet.ende();
      }
    });

    test('weist ohneFrage und automatisch ab, selbst wenn der Aufrufkontext sie meldet', () async {
      for (final antwort in [PluginFreigabeAusgang.ohneFrage, PluginFreigabeAusgang.automatisch]) {
        final kontext = _AdminTestKontext(zugang, Directory.systemTemp.path, antwort: antwort);
        final a = aufruf(kontext);
        final r = await anAdresse(
          app.adresse,
          pfadZusatzFreigabe,
          {
            'methode': 'POST',
            'pfad': '/admin/settings.php?section=frontpagesettings',
            'felder': [
              {'name': 's__fullname', 'wert': 'Schule'},
            ],
            'titel': 'Einstellung speichern',
            'zusammenfassung': 'Setzt den Namen.',
            'ab': 'alle',
          },
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(r.status, 200, reason: '$antwort');
        expect(r.json['ausgang'], isNot('freigegeben'), reason: '$antwort');
        expect(r.json['kennung'], isNull, reason: '$antwort');
        a.angemeldet.ende();
      }
    });

    test('Stufe „keine“ in echtem Freigaben-Objekt fragt trotzdem (auch im Testbetrieb)', () async {
      expect(testbetriebAktiv, isTrue);
      final freigaben = Freigaben(protokoll, stufe: Bestaetigungen.keine);
      final profil = Profil(
        kennung: 'standard',
        name: 'Moodle',
        adresse: moodle.basis.toString(),
        port: 47811,
        mcpName: 'moodle',
      );
      final dienst = McpDienst(
        _EinstellungenOhneDatei(profil),
        zugang,
        protokoll,
        freigaben,
        Directory.systemTemp.path,
        profil: profil,
      );
      final a = aufruf(dienst);

      final antwortFuture = anAdresse(
        app.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/admin/settings.php?section=frontpagesettings',
          'felder': [
            {'name': 's__fullname', 'wert': 'Schule'},
          ],
          'titel': 'Einstellung speichern',
          'zusammenfassung': 'Setzt den Namen.',
          'ab': 'alle',
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );

      for (var i = 0; i < 40 && freigaben.aktuell == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(freigaben.aktuell, isNotNull, reason: 'Auf Stufe „keine“ muss für Adminbereich trotzdem gefragt werden');
      expect(freigaben.aktuell!.ab, Bestaetigungen.keine);
      freigaben.entscheiden(true);

      final r = await antwortFuture;
      expect(r.status, 200);
      expect(r.json['ausgang'], 'freigegeben');
      expect(r.json['ohneFrage'], isNull);
      expect(r.json['testbetrieb'], isNull);
      a.angemeldet.ende();
    });

    test('zusatzFreigabePunkte nennt Adminbereich-Warnung nur bei Admin-Adressen', () {
      final adminAdresse = Zusatzadresse(Adressmuster.parsen('/admin/settings.php'), ZugriffsArt.schreiben, 'Grund.');
      final kursAdresse = Zusatzadresse(Adressmuster.parsen('/mod/beispiel/save.php'), ZugriffsArt.schreiben, 'Grund.');
      expect(
        zusatzFreigabePunkte(Uri.parse('/admin/settings.php'), const [], adminAdresse).first,
        contains('Adminbereich'),
      );
      expect(
        zusatzFreigabePunkte(Uri.parse('/mod/beispiel/save.php'), const [], kursAdresse).join('\n'),
        isNot(contains('Adminbereich')),
      );
    });
  });

  group('Positivliste und eingebaute Werkzeuge bleiben ohne Adminbereich (A9)', () {
    test('Sperrliste sperrt den Adminbereich unverändert', () {
      for (final pfad in [
        '/admin/index.php',
        '/admin/settings.php?section=frontpagesettings',
        '/admin/plugins.php',
        '/admin/tool/task/scheduledtasks.php',
      ]) {
        expect(gesperrt(Uri.parse(pfad)), isTrue, reason: pfad);
      }
    });

    test('Positivliste erlaubt keine Adresse im Adminbereich (weder GET noch POST)', () {
      final zugang = MoodleZugang(Protokoll());
      for (final pfad in [
        '/admin',
        '/admin/',
        '/admin/index.php',
        '/admin/settings.php?section=frontpagesettings',
        '/admin/plugins.php',
        '/admin/tool/task/scheduledtasks.php',
      ]) {
        final uri = Uri.parse(pfad);
        expect(zugang.erlaubt('GET', uri), isFalse, reason: 'GET $pfad');
        expect(zugang.erlaubt('POST', uri), isFalse, reason: 'POST $pfad');
        expect(zugang.erlaubtZumLesen(uri), isFalse, reason: 'lesend $pfad');
      }
    });

    test('MoodleZugang lehnt Anfragen in den Adminbereich ohne Netzverkehr ab', () async {
      final moodle = PluginTestMoodle();
      await moodle.starten();
      addTearDown(() => moodle.server.close(force: true));
      final protokoll = Protokoll();
      final zugang = await MoodleZugang.fuerTest(protokoll, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
      moodle.angefragt.clear();

      await expectLater(zugang.lesen('/admin/index.php'), throwsA(isA<AnfrageGesperrt>()));
      await expectLater(zugang.lesen('/admin'), throwsA(isA<AnfrageGesperrt>()));
      await expectLater(
        zugang.senden('/admin/settings.php', const [MapEntry('a', 'b')]),
        throwsA(isA<AnfrageGesperrt>()),
      );
      expect(moodle.angefragt, isEmpty);
    });
  });
}
