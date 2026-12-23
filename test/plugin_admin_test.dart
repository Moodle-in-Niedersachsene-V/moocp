// Ticket #433: Adminbereich über Zusatzadressen (E42, A9).
//
// Prüft alle vier Akzeptanzkriterien sowie die Review-Befunde:
// 1. Zusatzadressen unter `/admin/` laden; Muster in gesperrte Bereiche
//    (Anmeldung, Anmeldeverfahren, Web-Services, Zugangsschlüssel, Passwort-
//    und Zugangsdatenseiten sowie Querschnitts-Einstellungsseiten unter
//    `/admin/`) und `/admin/settings.php` ohne oder mit gesperrter `section`
//    bleiben gesperrt.
// 2. Schreiben über eine Admin-Zusatzadresse fragt auf jeder Freigabestufe
//    (`ab: keine` erzwungen), auch im Testbetrieb mit laufendem Lauf im
//    gebundenen Testkurs nie automatisch.
// 3. Für Plugins MIT Weg zur KI sind Admin-Seiten beim Lesen (Adresse, Datei,
//    Umleitung) und als Antwortinhalt nach dem Schreiben gesperrt, auch wenn
//    Query-Parameter wie `?id=<kurs>` oder `courseid=<kurs>` zum Lauf passen.
//    Plugins OHNE Weg zur KI dürfen angemeldete Admin-Seiten lesen.
// 4. Positivliste und eingebaute Werkzeuge betreten den Adminbereich weiter
//    nicht.
// (Zustimmungsdialoge: test/plugin_admin_dialog_test.dart.)
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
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
import 'package:moocp/plugin/downloads.dart';
import 'package:moocp/plugin/moodle_schreiben.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';
import 'package:moocp/testzugang.dart';
import 'package:path/path.dart' as p;

import 'hilfen/freigabe_warten.dart';
import 'hilfen/plugin_adresse.dart';
import 'plugin_moodle_test.dart' show PluginTestMoodle;

PluginBeschreibung _beschreibung(List<Map<String, Object?>> zusatzadressen) => PluginBeschreibung.ausJson({
  'name': 'Admin-Werkzeug',
  'shortName': 'adminwerk',
  'version': '2.0.0',
  'apiVersion': 3,
  'program': 'adminwerk.exe',
  'publisher': 'Beispiel-Projekt',
  'additionalAddresses': zusatzadressen,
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
    bool ohneWegZurKi = false,
  }) => throw UnimplementedError();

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
  }) async {
    angefragtAb = ab;
    angefragtLaufKurs = laufKurs;
    angefragtPunkte = punkte;
    angefragtProtokolltitel = protokolltitel;
    return antwort;
  }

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
        {'pattern': '/admin/index.php', 'access': 'lesen', 'reason': 'Liest die Übersicht.'},
        {'pattern': '/admin/plugins.php', 'access': 'lesen', 'reason': 'Liest installierte Plugins.'},
        {'pattern': '/admin/settings.php', 'access': 'schreiben', 'reason': 'Ändert eine Einstellung.'},
        {'pattern': '/admin/tool/task/*', 'access': 'schreiben', 'reason': 'Steuert geplante Aufgaben.'},
        {'pattern': '/mod/beispiel/view.php', 'access': 'lesen', 'reason': 'Liest eine Aktivität.'},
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
        '/admin/tool/mobile/launch.php',
        '/admin/tool/mobile/*',
        '/admin/tool/uploaduser/index.php',
        '/admin/tool/uploaduser/*',
        '/admin/user/user_bulk_forcepasswordchange.php',
        '/admin/search.php',
        '/admin/category.php',
        '/admin/upgradesettings.php',
        '/ADMIN/SEARCH.PHP',
        '/%61dmin/tool/%6dobile/launch.php',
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
            {'pattern': muster, 'access': 'lesen', 'reason': 'Test.'},
          ]),
          throwsA(isA<PluginFehler>()),
          reason: muster,
        );
      }
    });

    test('adminSettingsGesperrt prüft section in Query und Formularfeldern inkl. Groß-/Kleinschreibung und Kodierung', () {
      // Ohne section (oder leer): gesperrt.
      expect(adminSettingsGesperrt(Uri.parse('/admin/settings.php')), isNotNull);
      expect(adminSettingsGesperrt(Uri.parse('/admin/settings.php?section=')), isNotNull);
      expect(adminSettingsGesperrt(Uri.parse('/ADMIN/SETTINGS.PHP')), isNotNull);
      expect(adminSettingsGesperrt(Uri.parse('/admin/settings.php'), felder: const [MapEntry('a', 'b')]), isNotNull);

      // Gesperrte sections in Query, inkl. Groß-/Kleinschreibung und Prozentkodierung.
      for (final section in [
        'authsettingldap',
        'authsettingdb',
        'AuthSettingOAuth2',
        '%61uthsettingldap',
        'manageauths',
        'ManageAuths',
        'externalservices',
        'webservices',
        'webserviceprotocols',
        'webservicesoverview',
        'mobilesettings',
        'mobileauthentication',
        'outgoingmailconfig',
        'OutgoingMailConfig',
        'managemfa',
        'mfasettings',
        'factor_totp',
      ]) {
        expect(adminSettingsGesperrt(Uri.parse('/admin/settings.php?section=$section')), isNotNull, reason: section);
        expect(
          adminSettingsGesperrt(Uri.parse('/admin/settings.php?%73ection=$section')),
          isNotNull,
          reason: 'kodierter Name $section',
        );
        expect(
          adminSettingsGesperrt(
            Uri.parse('/admin/settings.php?section=frontpagesettings'),
            felder: [MapEntry('section', section)],
          ),
          isNotNull,
          reason: 'Feld $section trotz sicherer Query',
        );
      }

      // Unkritische sections (inkl. sitepolicies: nur Regeln, keine Zugangsdaten): erlaubt.
      for (final section in ['frontpagesettings', 'sitepolicies', 'coursesettings']) {
        expect(adminSettingsGesperrt(Uri.parse('/admin/settings.php?section=$section')), isNull, reason: section);
        expect(
          adminSettingsGesperrt(Uri.parse('/admin/settings.php'), felder: [MapEntry('section', section)]),
          isNull,
          reason: 'Feld $section ohne Query',
        );
      }

      // Andere Pfade sind nicht betroffen.
      expect(adminSettingsGesperrt(Uri.parse('/admin/plugins.php')), isNull);
    });
  });

  group('Schreiben über eine Admin-Zusatzadresse fragt immer', () {
    late PluginTestMoodle moodle;
    late MoodleZugang zugang;
    late Protokoll protokoll;
    late AppAdresse app;
    late Directory wurzel;

    setUp(() async {
      wurzel = Directory.systemTemp.createTempSync('moocp_plugin_admin_');
      moodle = PluginTestMoodle();
      await moodle.starten();
      protokoll = Protokoll();
      zugang = await MoodleZugang.fuerTest(protokoll, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
      await zugang.sesskey();
      moodle.angefragt.clear();
      app = await AppAdresse.starten(
        protokoll,
        downloads: PluginDownloads.einrichten(basis: wurzel.path, linux: false).$1,
      );
      app.pluginAnmelden(
        'adminwerk',
        'Admin-Werkzeug',
        'schluessel-admin',
        zusatzadressen: [
          Zusatzadresse(Adressmuster.parsen('/admin/settings.php'), ZugriffsArt.schreiben, 'Ändert eine Einstellung.'),
          Zusatzadresse(Adressmuster.parsen('/admin/settings.php'), ZugriffsArt.lesen, 'Liest eine Einstellung.'),
          Zusatzadresse(Adressmuster.parsen('/admin/user.php'), ZugriffsArt.lesen, 'Liest Nutzerliste.'),
          Zusatzadresse(Adressmuster.parsen('/admin/tool/task/*'), ZugriffsArt.lesen, 'Lädt Aufgabenexport.'),
          Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert Notiz.'),
          Zusatzadresse(Adressmuster.parsen('/mod/beispiel/bericht.php'), ZugriffsArt.lesen, 'Liest Bericht.'),
        ],
      );
      app.pluginAnmelden(
        'adminohneki',
        'Admin ohne KI',
        'schluessel-ohne-ki',
        hatWegZurKi: false,
        zusatzadressen: [
          Zusatzadresse(Adressmuster.parsen('/admin/settings.php'), ZugriffsArt.lesen, 'Liest eine Einstellung.'),
          Zusatzadresse(Adressmuster.parsen('/admin/user.php'), ZugriffsArt.lesen, 'Liest Nutzerliste.'),
        ],
      );
    });

    tearDown(() async {
      await app.beenden();
      await moodle.server.close(force: true);
      wurzel.deleteSync(recursive: true);
    });

    ({String token, AngemeldeterAufruf angemeldet}) aufruf(
      AufrufKontext kontext, {
      String kurzname = 'adminwerk',
      Profil? profil,
    }) {
      final token = aufrufToken();
      final prof =
          profil ??
          Profil(
            kennung: 'standard',
            name: 'Moodle',
            adresse: moodle.basis.toString(),
            port: 47811,
            mcpName: 'moodle',
          );
      final angemeldet = app.aufrufAnmelden(
        kurzname,
        WerkzeugAufruf(
          name: '${kurzname}_setzen',
          args: const {},
          profil: prof,
          token: token,
          abbruch: Completer<void>().future,
          kontext: kontext,
        ),
      );
      return (token: token, angemeldet: angemeldet);
    }

    test('erzwingt ab: keine unabhängig vom Wunsch des Plugins', () async {
      for (final gewuenscht in [null, 'mittel', 'keine']) {
        final kontext = _AdminTestKontext(zugang, wurzel.path);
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

    test('collective approval: one operation in the admin area forces ab: keine, no run, with a warning', () async {
      for (final gewuenscht in [null, 'mittel']) {
        final kontext = _AdminTestKontext(zugang, wurzel.path);
        final a = aufruf(kontext);
        final r = await anAdresse(
          app.adresse,
          pathCollectiveApproval,
          {
            'titel': 'Einstellungen speichern',
            'zusammenfassung': 'Setzt den Namen und speichert eine Notiz.',
            'ab': ?gewuenscht,
            'vorgaenge': [
              {
                'methode': 'POST',
                'pfad': '/mod/beispiel/speichern.php?id=7',
                'felder': <Object?>[],
                'zeile': 'Notiz speichern',
              },
              {
                'methode': 'POST',
                'pfad': '/admin/settings.php?section=frontpagesettings',
                'felder': [
                  {'name': 's__fullname', 'wert': 'Schule'},
                ],
                'zeile': 'Namen der Instanz setzen',
              },
            ],
          },
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(r.status, 200, reason: 'ab=$gewuenscht');
        expect(r.json['ausgang'], 'freigegeben', reason: 'ab=$gewuenscht');
        expect((r.json['kennungen'] as List), hasLength(2), reason: 'ab=$gewuenscht');
        expect(r.json['ohneFrage'], isNull, reason: 'ab=$gewuenscht');
        expect(r.json['testbetrieb'], isNull, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtAb, Bestaetigungen.keine, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtLaufKurs, isNull, reason: 'ab=$gewuenscht');
        expect(kontext.angefragtPunkte!.first, contains('Adminbereich'));
        expect(kontext.angefragtProtokolltitel, contains('Adminbereich'));
        a.angemeldet.ende();
      }
    });

    test('collective approval: a blocked admin section fails the whole request and names the place', () async {
      final kontext = _AdminTestKontext(zugang, wurzel.path);
      final a = aufruf(kontext);
      final r = await anAdresse(
        app.adresse,
        pathCollectiveApproval,
        {
          'titel': 'T',
          'zusammenfassung': 'Z',
          'vorgaenge': [
            {
              'methode': 'POST',
              'pfad': '/mod/beispiel/speichern.php?id=7',
              'felder': <Object?>[],
              'zeile': 'Notiz speichern',
            },
            {
              'methode': 'POST',
              'pfad': '/admin/settings.php?section=authsettingldap',
              'felder': <Object?>[],
              'zeile': 'Anmeldung ändern',
            },
          ],
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );
      expect(r.status, 403);
      expect(r.json['fehler'], startsWith('Vorgang 2: '));
      expect(kontext.angefragtAb, isNull);
      a.angemeldet.ende();
    });

    test('POST /admin/settings.php lehnt fehlende oder gesperrte section in Query oder Feldern ohne Dialog ab', () async {
      final kontext = _AdminTestKontext(zugang, wurzel.path);
      final a = aufruf(kontext);
      for (final (pfad, felder) in [
        ('/admin/settings.php', const <Map<String, String>>[]),
        ('/admin/settings.php?section=authsettingldap', const <Map<String, String>>[]),
        ('/admin/settings.php?section=outgoingmailconfig', const <Map<String, String>>[]),
        (
          '/admin/settings.php?section=frontpagesettings',
          const [
            {'name': 'section', 'wert': 'authsettingdb'},
          ],
        ),
      ]) {
        kontext.angefragtAb = null;
        final r = await anAdresse(
          app.adresse,
          pfadZusatzFreigabe,
          {
            'methode': 'POST',
            'pfad': pfad,
            'felder': felder,
            'titel': 'Einstellung speichern',
            'zusammenfassung': 'Test.',
          },
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(r.status, 403, reason: '$pfad / $felder');
        expect(r.json['fehler'], contains('Gesperrt für jedes Plugin'), reason: '$pfad / $felder');
        expect(kontext.angefragtAb, isNull, reason: 'kein Dialog bei gesperrter section');
      }

      // Gegenprobe: section nur im Formularfeld mit sicherem Wert geht durch.
      final ok = await anAdresse(
        app.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/admin/settings.php',
          'felder': [
            {'name': 'section', 'wert': 'frontpagesettings'},
          ],
          'titel': 'Einstellung speichern',
          'zusammenfassung': 'Test.',
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );
      expect(ok.status, 200);
      expect(ok.json['ausgang'], 'freigegeben');
      a.angemeldet.ende();
    });

    test('weist ohneFrage und automatisch ab, selbst wenn der Aufrufkontext sie meldet', () async {
      for (final antwort in [PluginFreigabeAusgang.ohneFrage, PluginFreigabeAusgang.automatisch]) {
        final kontext = _AdminTestKontext(zugang, wurzel.path, antwort: antwort);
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
            'ab': 'mittel',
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

    test('Stufe „keine“ in echtem Freigaben-Objekt fragt trotzdem', () async {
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
        wurzel.path,
        profil: profil,
      );
      final a = aufruf(dienst, profil: profil);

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
          'ab': 'mittel',
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );

      final gefragt = await bisFreigabe(
        freigaben,
        was: 'The approval for the admin area, asked even on level „keine“',
        vorgang: antwortFuture,
      );
      expect(gefragt.ab, Bestaetigungen.keine);
      freigaben.entscheiden(true);

      final r = await antwortFuture;
      expect(r.status, 200);
      expect(r.json['ausgang'], 'freigegeben');
      expect(r.json['ohneFrage'], isNull);
      expect(r.json['testbetrieb'], isNull);
      a.angemeldet.ende();
    });

    test('Testbetrieb: laufender Lauf im gebundenen Testkurs gibt Admin-POST nie automatisch frei (Gegenprobe Kurs-POST automatisch)', () async {
      expect(testbetriebAktiv, isTrue);
      final freigaben = Freigaben(protokoll, stufe: Bestaetigungen.alle);
      final profil = Profil(
        kennung: 'test',
        name: 'Test',
        adresse: moodle.basis.toString(),
        port: 47811,
        mcpName: 'test',
      );
      final dienst = McpDienst(
        _EinstellungenOhneDatei(profil),
        zugang,
        protokoll,
        freigaben,
        wurzel.path,
        profil: profil,
        testzugang: Testzugang(
          kennung: 'test',
          datei: p.join(wurzel.path, 'testzugang.env'),
          adresse: profil.adresse,
          kurse: const {12},
        ),
      );
      final a = aufruf(dienst, profil: profil);

      // Lauf im gebundenen Testkurs 12 (Aktivität 501) beginnen.
      final laufStart = await anAdresse(
        app.adresse,
        pfadLaufBeginnen,
        {'cmid': 501},
        schluessel: 'schluessel-admin',
        token: a.token,
      );
      expect(laufStart.status, 200);
      expect(laufStart.json['kurs'], 12);

      // Gegenprobe: Nicht-Admin-Adresse im laufenden Lauf des gebundenen Testkurses → automatisch freigegeben.
      final kursFreigabe = await anAdresse(
        app.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
          'titel': 'Notiz speichern',
          'zusammenfassung': 'Speichert im Testkurs.',
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );
      expect(kursFreigabe.status, 200);
      expect(kursFreigabe.json['ausgang'], 'freigegeben');
      expect(kursFreigabe.json['testbetrieb'], isTrue);

      // Admin-Adresse mit ?id=12 (oder courseid=12) im selben Lauf → Dialog, kein testbetrieb: true.
      final adminFuture = anAdresse(
        app.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/admin/settings.php?section=frontpagesettings&id=12',
          'felder': [
            {'name': 's__fullname', 'wert': 'Schule'},
          ],
          'titel': 'Admin-Einstellung',
          'zusammenfassung': 'Ändert Instanz.',
        },
        schluessel: 'schluessel-admin',
        token: a.token,
      );
      await bisFreigabe(
        freigaben,
        was: 'The dialog for an admin POST, also in a run in the test course',
        vorgang: adminFuture,
      );
      freigaben.entscheiden(true);

      final adminFreigabe = await adminFuture;
      expect(adminFreigabe.status, 200);
      expect(adminFreigabe.json['ausgang'], 'freigegeben');
      expect(adminFreigabe.json['testbetrieb'], isNull);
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

    group('Lesen im Adminbereich für Plugins MIT Weg zur KI gesperrt (auch im Lauf)', () {
      test('ZusatzLeser lehnt Admin-Adressen mit ?id=<kurs> und courseid=<kurs> beim Lesen, Download und Umleiten ab', () async {
        final kontext = _AdminTestKontext(zugang, wurzel.path);
        final a = aufruf(kontext);
        final laufStart = await anAdresse(
          app.adresse,
          pfadLaufBeginnen,
          {'cmid': 501},
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(laufStart.status, 200);
        moodle.angefragt.clear();

        // 1. Direktes Lesen über /v1/moodle/zusatz/lesen mit ?id=12 und courseid=12.
        for (final pfad in [
          '/admin/user.php?id=12',
          '/admin/settings.php?section=frontpagesettings&courseid=12',
          '/admin/settings.php?section=frontpagesettings&id=501',
        ]) {
          final r = await anAdresse(
            app.adresse,
            pfadZusatzLesen,
            {'pfad': pfad},
            schluessel: 'schluessel-admin',
            token: a.token,
          );
          expect(r.status, 403, reason: pfad);
          expect(r.json['fehler'], contains('Admin-Seiten'), reason: pfad);
        }
        expect(moodle.angefragt, isEmpty);

        // 2. Download über /v1/moodle/zusatz/datei mit courseid=12.
        final dl = await anAdresse(
          app.adresse,
          pfadZusatzDatei,
          {'pfad': '/admin/tool/task/export.php?courseid=12'},
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(dl.status, 403);
        expect(dl.json['fehler'], contains('Admin-Seiten'));
        expect(moodle.angefragt, isEmpty);

        // 3. Umleitung von erlaubter Lese-Zusatzadresse auf /admin/user.php?id=12 (case '5').
        final umleitung = await anAdresse(
          app.adresse,
          pfadZusatzLesen,
          {'pfad': '/mod/beispiel/bericht.php?id=501&umleitung=5'},
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(umleitung.status, 403);
        expect(umleitung.json['fehler'], contains('Admin-Seiten'));
        expect(moodle.angefragt, ['GET /mod/beispiel/bericht.php?id=501&umleitung=5']);
        a.angemeldet.ende();
      });

      test('Schreiben im Lauf liefert keinen Inhalt bei Admin-POST und folgt keiner Admin-Lese-Umleitung', () async {
        final kontext = _AdminTestKontext(zugang, wurzel.path);
        final a = aufruf(kontext);
        expect(
          (await anAdresse(
            app.adresse,
            pfadLaufBeginnen,
            {'cmid': 501},
            schluessel: 'schluessel-admin',
            token: a.token,
          )).status,
          200,
        );
        moodle.angefragt.clear();

        // 1. POST direkt an Admin-Adresse mit courseid=12: geschrieben, aber KEIN Inhalt (`text` fehlt).
        final datenAdmin = {
          'methode': 'POST',
          'pfad': '/admin/settings.php?section=frontpagesettings&courseid=12',
          'felder': [
            {'name': 's__fullname', 'wert': 'Schule'},
          ],
          'titel': 'Einstellung',
          'zusammenfassung': 'Speichert.',
        };
        final f1 = await anAdresse(
          app.adresse,
          pfadZusatzFreigabe,
          datenAdmin,
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(f1.status, 200);
        final s1 = await anAdresse(
          app.adresse,
          pfadZusatzSchreiben,
          {...datenAdmin, 'kennung': f1.json['kennung']},
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(s1.status, 200);
        expect(s1.json['geschrieben'], isTrue);
        expect(s1.json['text'], isNull, reason: 'Admin-POST darf für Plugin mit Weg zur KI keinen Inhalt liefern');
        expect(s1.roh, isNot(contains('Vertrauliche Admin-Antwort')));

        // 2. POST an Kurs-Adresse, die auf /admin/user.php?id=12 umleitet (case '44'): Umleitung nicht gefolgt.
        moodle.angefragt.clear();
        final datenKurs = {
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=44&courseid=12',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
          'titel': 'Notiz',
          'zusammenfassung': 'Speichert.',
        };
        final f2 = await anAdresse(
          app.adresse,
          pfadZusatzFreigabe,
          datenKurs,
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        final s2 = await anAdresse(
          app.adresse,
          pfadZusatzSchreiben,
          {...datenKurs, 'kennung': f2.json['kennung']},
          schluessel: 'schluessel-admin',
          token: a.token,
        );
        expect(s2.status, 200);
        expect(s2.json['geschrieben'], isTrue);
        expect(s2.json['umleitungNichtGelesen'], isNotNull);
        expect(moodle.angefragt, ['POST /mod/beispiel/speichern.php?id=44&courseid=12']);
        a.angemeldet.ende();
      });

      test('Gegenprobe: Plugin OHNE Weg zur KI darf angemeldete Admin-Seiten lesen (gesperrte section bleibt zu)', () async {
        final kontext = _AdminTestKontext(zugang, wurzel.path);
        final a = aufruf(kontext, kurzname: 'adminohneki');

        final ok = await anAdresse(
          app.adresse,
          pfadZusatzLesen,
          {'pfad': '/admin/settings.php?section=frontpagesettings'},
          schluessel: 'schluessel-ohne-ki',
          token: a.token,
        );
        expect(ok.status, 200);
        expect(ok.json['text'], contains('Admin-Einstellungen'));

        final gesperrtSection = await anAdresse(
          app.adresse,
          pfadZusatzLesen,
          {'pfad': '/admin/settings.php?section=authsettingldap'},
          schluessel: 'schluessel-ohne-ki',
          token: a.token,
        );
        expect(gesperrtSection.status, 403);
        expect(gesperrtSection.json['fehler'], contains('Gesperrt für jedes Plugin'));
        a.angemeldet.ende();
      });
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
