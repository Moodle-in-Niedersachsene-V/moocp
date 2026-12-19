// Plugin ohne Weg zur KI (Schnittstelle v2, #431, E42):
// - Erkennung aus der Beschreibungsdatei (`werkzeuge` nicht true und keine
//   Aktion mit `fuerKi` außer `fenster`).
// - Lesen und Herunterladen über Zusatzadressen ohne Lauf; Downloads werden
//   mit dem Ende der Sitzung, Aktion oder App gelöscht.
// - `/v1/arbeitsordner` und eigener Text an `/v1/protokoll` abgelehnt;
//   Anfragen an Moodle stehen weiter im Protokoll.
// - Werkzeuge in `tools/list` ohne `werkzeuge: true` verhindern das Laden.
// - Plugin mit Werkzeugen liest über Zusatzadressen weiter nur im Lauf, auch
//   in einer Plugin-Sitzung.
// - Skills ohne Werkzeuge erlaubt.
// - Zustimmungsdialog zeigt, ob das Plugin Werkzeuge für die KI hat.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/datenschutzwarnung.dart' show DatenschutzAusgang, Datenschutzwarnung;
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeug_aufrufe.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/downloads.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/skills.dart';
import 'package:moocp/plugin/verbindung.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/downloads.dart';
import 'hilfen/notbremse.dart';
import 'hilfen/plugin_adresse.dart';
import 'plugin_moodle_test.dart';

const _ohneKiSchluessel = 'schluessel-ohne-ki-plugin-0123456789abcdefghij';

Profil _profil(String kennung, String mcpName, {String? name}) => Profil(
  kennung: kennung,
  name: name ?? mcpName,
  adresse: 'https://$kennung.moodle.schule.example',
  port: 1,
  mcpName: mcpName,
);

class _TestKontext implements AufrufKontext {
  _TestKontext(this.protokoll, this.arbeitsordner, this.moodle);

  @override
  final Protokoll protokoll;
  @override
  final String arbeitsordner;
  @override
  final MoodleZugang moodle;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async => (text: 'Antwort von $name', fehlgeschlagen: false);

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
  }) async => PluginFreigabeAusgang.freigegeben;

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

class _WerkzeugTestKontext extends _TestKontext {
  _WerkzeugTestKontext(
    super.protokoll,
    super.arbeitsordner,
    super.moodle,
    this._aufrufe,
    this._server,
  );

  final WerkzeugAufrufe _aufrufe;
  final McpServer _server;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async {
    final r = await _aufrufe.direktAufrufen(
      _server,
      name,
      args,
      abbruch: abbruch,
      aufrufer: aufrufer,
      ohneWegZurKi: ohneWegZurKi,
    )!;
    return (
      text: [for (final c in r.content) if (c is TextContent) c.text].join('\n'),
      fehlgeschlagen: r.isError == true,
    );
  }
}

Map<String, Object?> _manifest({
  String kurzname = 'ohneki',
  bool? werkzeuge,
  List<Map<String, Object?>>? aktionen,
  List<String>? skills,
  int? entwicklungsPort,
}) => {
  'name': 'Ohne-KI-Plugin',
  'kurzname': kurzname,
  'version': '2.0.0',
  'schnittstelle': 2,
  'programm': 'plugin.exe',
  'herkunft': 'Test-Autor',
  'werkzeuge': ?werkzeuge,
  'aktionen': ?aktionen,
  'skills': ?skills,
  'entwicklungsPort': ?entwicklungsPort,
};

/// Startet einen kleinen lokalen MCP-Server für Verbindungstests (mit 0 oder
/// mehr Werkzeugen).
Future<({StreamableMcpServer server, int port})> _mcpTestPlugin({
  required String schluessel,
  List<String> werkzeuge = const [],
}) async {
  final port = await freierPort();
  final server = StreamableMcpServer(
    serverFactory: (_) {
      final s = McpServer(const Implementation(name: 'ohneki', version: '2.0.0'));
      for (final name in werkzeuge) {
        s.registerTool(
          name,
          description: 'Testwerkzeug',
          inputSchema: JsonSchema.object(properties: {}),
          callback: (_, _) async => CallToolResult.fromContent([const TextContent(text: 'ok')]),
        );
      }
      return s;
    },
    host: '127.0.0.1',
    port: port,
    path: '/mcp',
    enableJsonResponse: true,
    allowedHosts: const {'127.0.0.1', 'localhost'},
    authenticator: (req) => req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $schluessel',
  );
  await server.start();
  return (server: server, port: port);
}

void main() {
  group('Erkennung „ohne Weg zur KI“ in PluginBeschreibung', () {
    test('werkzeuge fehlt oder false und keine fuerKi-Aktion -> ohne Weg zur KI', () {
      final b1 = PluginBeschreibung.ausJson(_manifest());
      expect(b1.werkzeuge, isFalse);
      expect(b1.hatWegZurKi, isFalse);

      final b2 = PluginBeschreibung.ausJson(
        _manifest(
          werkzeuge: false,
          aktionen: [
            {'kennung': 'fenster', 'text': 'Fenster öffnen', 'fuerKi': true},
            {'kennung': 'einstellungen', 'text': 'Einstellungen'},
          ],
        ),
      );
      expect(b2.hatWegZurKi, isFalse);
    });

    test('werkzeuge: true oder fuerKi-Aktion außer fenster -> hat Weg zur KI', () {
      final b1 = PluginBeschreibung.ausJson(_manifest(werkzeuge: true));
      expect(b1.hatWegZurKi, isTrue);

      final b2 = PluginBeschreibung.ausJson(
        _manifest(
          werkzeuge: false,
          aktionen: [
            {'kennung': 'fenster', 'text': 'Fenster öffnen', 'fuerKi': true},
            {'kennung': 'abgleich', 'text': 'Jetzt abgleichen', 'fuerKi': true},
          ],
        ),
      );
      expect(b2.hatWegZurKi, isTrue);
    });
  });

  group('Adresse der App für Plugins ohne Weg zur KI', () {
    late Directory temp;
    late PluginTestMoodle moodleServer;
    late Protokoll appProtokoll;
    late Protokoll profilProtokoll;
    late MoodleZugang moodle;
    late PluginDownloads downloads;
    late PluginAblage ablage;
    late AppAdresse app;
    late Profil profil;
    late _TestKontext kontext;

    final zusatzadressen = [
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/bericht.php'), ZugriffsArt.lesen, 'Liest den Bericht.'),
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/export.php'), ZugriffsArt.lesen, 'Lädt den Export.'),
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert Angaben.'),
    ];

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('moocp_ohne_ki_');
      final arbeitsordner = Directory(p.join(temp.path, 'arbeit'))..createSync();
      downloads = testDownloads(p.join(temp.path, 'dl')).$1;
      ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'daten'),
        einstellungenWurzel: p.join(temp.path, 'einstellungen'),
        geheimnisse: SpeicherGeheimnisse(),
      );
      moodleServer = PluginTestMoodle();
      await moodleServer.starten();
      appProtokoll = Protokoll();
      profilProtokoll = Protokoll();
      moodle = await MoodleZugang.fuerTest(
        profilProtokoll,
        moodleServer.basis,
        benutzer: 'e.mustermann',
        passwort: 'geheim',
      );
      profil = _profil('p1', 'moodle', name: 'Moodle');
      kontext = _TestKontext(profilProtokoll, arbeitsordner.path, moodle);
      app = await AppAdresse.starten(
        appProtokoll,
        downloads: downloads,
        ablage: ablage,
        profile: () => [
          PluginProfil(profil: profil, kontext: kontext, aktiv: (_) => true),
        ],
      );
      // Plugin ohne Weg zur KI anmelden
      app.pluginAnmelden(
        'ohneki',
        'Ohne-KI-Plugin',
        _ohneKiSchluessel,
        zusatzadressen: zusatzadressen,
        hatWegZurKi: false,
      );
      // Plugin mit Weg zur KI anmelden (zum Gegenvergleich)
      app.pluginAnmelden(
        'beispiel',
        'Beispiel',
        beispielSchluessel,
        zusatzadressen: zusatzadressen,
        hatWegZurKi: true,
      );
    });

    tearDown(() async {
      await app.beenden();
      await moodleServer.server.close(force: true);
      await ordnerLoeschen(temp);
    });

    Future<String> sitzungStarten(String schluessel) async {
      final r = await anAdresse(app.adresse, pfadSitzungBeginnen, {'profil': 'moodle'}, schluessel: schluessel);
      expect(r.status, HttpStatus.ok);
      return r.json['token'] as String;
    }

    test('Lesen und Herunterladen über Zusatzadressen ohne Lauf; Download wird mit Sitzungsende gelöscht', () async {
      final sitzung = await sitzungStarten(_ohneKiSchluessel);

      // Lesen über Zusatzadresse ohne Lauf und ohne Kurs-/Aktivitätsnummer
      final lesen = await anAdresse(
        app.adresse,
        pfadZusatzLesen,
        {'pfad': '/mod/beispiel/bericht.php?ohne=nummer'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(lesen.status, HttpStatus.ok);
      expect(lesen.json['text'], contains('Erika Mustermann'));

      // Herunterladen über Zusatzadresse ohne Lauf
      final dl = await anAdresse(
        app.adresse,
        pfadZusatzDatei,
        {'pfad': '/mod/beispiel/export.php?ohne=nummer'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(dl.status, HttpStatus.ok);
      final dateiPfad = dl.json['datei'] as String;
      expect(p.isWithin(downloads.wurzel, dateiPfad), isTrue);
      expect(p.isWithin(kontext.arbeitsordner, dateiPfad), isFalse);
      expect(File(dateiPfad).existsSync(), isTrue);

      // Anfragen an Moodle stehen im Protokoll (ohne Parameternamen und Werte)
      final zeilen = profilProtokoll.eintraege.map((e) => e.text).join('\n');
      expect(zeilen, contains('/mod/beispiel/bericht.php'));
      expect(zeilen, isNot(contains('ohne=')));
      expect(zeilen, isNot(contains('nummer')));
      expect(zeilen, contains('/mod/beispiel/export.php'));

      // Ende der Sitzung löscht den Download
      final ende = await anAdresse(
        app.adresse,
        pfadSitzungBeenden,
        {},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(ende.status, HttpStatus.ok);
      expect(File(dateiPfad).existsSync(), isFalse);
    });

    test('Schreiben über Zusatzadresse ohne Weg zur KI liefert Antwort und folgt Lese-Umleitung ohne Lauf', () async {
      final sitzung = await sitzungStarten(_ohneKiSchluessel);

      // id=40 leitet im Test-Moodle auf /mod/beispiel/bericht.php?id=501 um
      final fr = await anAdresse(
        app.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=40',
          'felder': [
            {'name': 'notiz', 'wert': 'wert'},
          ],
          'titel': 'Speichern',
          'zusammenfassung': 'Speichert etwas.',
        },
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(fr.status, HttpStatus.ok);
      final kennung = fr.json['kennung'] as String;

      final schr = await anAdresse(
        app.adresse,
        pfadZusatzSchreiben,
        {
          'kennung': kennung,
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=40',
          'felder': [
            {'name': 'notiz', 'wert': 'wert'},
          ],
        },
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(schr.status, HttpStatus.ok);
      expect(schr.json['geschrieben'], isTrue);
      expect(schr.json['text'], contains('Erika Mustermann'));
    });

    test('/v1/arbeitsordner und eigener Text an /v1/protokoll werden abgelehnt; Moodle-Anfragen protokolliert', () async {
      final sitzung = await sitzungStarten(_ohneKiSchluessel);

      final arbeitsordner = await anAdresse(
        app.adresse,
        pfadArbeitsordner,
        {},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(arbeitsordner.status, HttpStatus.forbidden);
      expect(Directory(p.join(kontext.arbeitsordner, 'plugin-ohneki')).existsSync(), isFalse);

      // Eigener Text an /v1/protokoll (mit und ohne Sitzung) abgelehnt, Text landet nie im Protokoll
      final p1 = await anAdresse(
        app.adresse,
        pfadProtokoll,
        {'text': 'Geheime Zeile mit Personendaten'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(p1.status, HttpStatus.forbidden);

      final p2 = await anAdresse(
        app.adresse,
        pfadProtokoll,
        {'text': 'Noch eine eigene Zeile'},
        schluessel: _ohneKiSchluessel,
      );
      expect(p2.status, HttpStatus.forbidden);

      final alleZeilen = [
        ...appProtokoll.eintraege.map((e) => e.text),
        ...profilProtokoll.eintraege.map((e) => e.text),
      ].join('\n');
      expect(alleZeilen, isNot(contains('Geheime Zeile')));
      expect(alleZeilen, isNot(contains('Noch eine eigene Zeile')));

      // Normale Moodle-Anfrage steht weiter im Protokoll
      final lesen = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/mod/learningmap/view.php?id=1'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(lesen.status, HttpStatus.ok);
      expect(profilProtokoll.eintraege.map((e) => e.text).join('\n'), contains('/mod/learningmap/view.php'));

      // /v1/moodle/datei legt Dateien in den Datenordner (nicht in den Arbeitsordner)
      final datei = await anAdresse(
        app.adresse,
        pfadMoodleDatei,
        {'pfad': '/pluginfile.php/55/mod_folder/content/0/blatt.pdf'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(datei.status, HttpStatus.ok);
      final dateiPfad = datei.json['datei'] as String;
      final datenordner = await ablage.datenordner('ohneki');
      expect(p.isWithin(datenordner, dateiPfad), isTrue);
      expect(p.isWithin(kontext.arbeitsordner, dateiPfad), isFalse);
      expect(File(dateiPfad).existsSync(), isTrue);
    });

    test('Plugin mit Werkzeugen: Lesen und Download über Zusatzadressen weiter nur im Lauf, auch in Sitzung', () async {
      final sitzung = await sitzungStarten(beispielSchluessel);

      final lesen = await anAdresse(
        app.adresse,
        pfadZusatzLesen,
        {'pfad': '/mod/beispiel/bericht.php?id=501'},
        sitzung: sitzung,
        schluessel: beispielSchluessel,
      );
      expect(lesen.status, HttpStatus.forbidden);
      expect(lesen.json['fehler'], contains('Lauf'));

      final dl = await anAdresse(
        app.adresse,
        pfadZusatzDatei,
        {'pfad': '/mod/beispiel/export.php?id=501'},
        sitzung: sitzung,
        schluessel: beispielSchluessel,
      );
      expect(dl.status, HttpStatus.forbidden);
      expect(dl.json['fehler'], contains('Lauf'));
    });

    test('Namen im Pfad landen weder bei Lesen, Datei, Ablehnung noch Umleitung im Protokoll', () async {
      final sitzung = await sitzungStarten(_ohneKiSchluessel);

      // 1. /v1/moodle/lesen (erlaubt + abgelehnt mit Name als Parametername)
      final lesenOk = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/mod/learningmap/view.php?id=1'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(lesenOk.status, HttpStatus.ok);

      final lesenAbgelehnt = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/mod/learningmap/view.php?id=1&ErikaMustermann=1'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(lesenAbgelehnt.status, HttpStatus.forbidden);

      // 2. /v1/moodle/datei unter pluginfile.php (Dateiname darf nicht im Protokoll stehen)
      final datei = await anAdresse(
        app.adresse,
        pfadMoodleDatei,
        {'pfad': '/pluginfile.php/55/mod_folder/content/0/blatt.pdf'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(datei.status, HttpStatus.ok);

      // 3. Abgelehnte Anfrage mit unbekanntem erstem Pfadteil (Name)
      final unbekannt = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/MaxMustermann/geheim.php?Lieschen=1'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(unbekannt.status, HttpStatus.forbidden);

      // 4. Abgelehnte Methode (POST auf /v1/moodle/lesen) mit Name im Pfad
      final methode = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/PaulaMuster/aktion.php?Otto=1', 'methode': 'POST'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(methode.status, HttpStatus.methodNotAllowed);

      // 5. Umleitung (/mod/wiki/view.php?id=5 -> /mod/wiki/view.php?pageid=9)
      final umleitung = await anAdresse(
        app.adresse,
        pfadMoodleLesen,
        {'pfad': '/mod/wiki/view.php?id=5'},
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(umleitung.status, HttpStatus.ok);

      final zeilen = profilProtokoll.eintraege.map((e) => e.text).join('\n');
      expect(zeilen, contains('/mod/learningmap/view.php'));
      expect(zeilen, contains('/pluginfile.php'));
      expect(zeilen, contains('(unbekannter Pfad)'));
      expect(zeilen, contains('/mod/wiki/view.php'));
      for (final verboten in ['ErikaMustermann', 'MaxMustermann', 'Lieschen', 'PaulaMuster', 'Otto', 'blatt.pdf', 'pageid=']) {
        expect(zeilen, isNot(contains(verboten)), reason: 'Darf nicht im Protokoll stehen: $verboten');
      }
    });

    test('/v1/werkzeug ohne Weg zur KI protokolliert weder Argumente noch Ergebniszeile oder Fehlermeldung', () async {
      final werkzeugProtokoll = Protokoll();
      final aufrufe = WerkzeugAufrufe(
        werkzeugProtokoll,
        Freigaben(werkzeugProtokoll),
        ausfuehren: (_, _, f) => f(),
      );
      final server = McpServer(const Implementation(name: 'test', version: '1'));
      aufrufe.registrieren(
        server,
        'probe_ok',
        titel: 'Probe',
        beschreibung: 'Test',
        parameter: {'notiz': JsonSchema.string()},
        nurLesen: true,
        zerstoerend: false,
        ausfuehren: (a) async => 'Ergebniszeile mit Erika Mustermann\nzweite Zeile',
      );
      aufrufe.registrieren(
        server,
        'probe_fehler',
        titel: 'Probe Fehler',
        beschreibung: 'Test',
        parameter: {'notiz': JsonSchema.string()},
        nurLesen: true,
        zerstoerend: false,
        ausfuehren: (a) async => throw MoodleFehler('Fehlermeldung mit Max Mustermann'),
      );

      final wKontext = _WerkzeugTestKontext(werkzeugProtokoll, kontext.arbeitsordner, moodle, aufrufe, server);
      final wApp = await AppAdresse.starten(
        Protokoll(),
        profile: () => [PluginProfil(profil: profil, kontext: wKontext, aktiv: (_) => true)],
      );
      addTearDown(wApp.beenden);
      wApp.pluginAnmelden('ohneki', 'Ohne-KI-Plugin', _ohneKiSchluessel, hatWegZurKi: false);

      final sRes = await anAdresse(
        wApp.adresse,
        pfadSitzungBeginnen,
        {'profil': 'moodle'},
        schluessel: _ohneKiSchluessel,
      );
      final sitzung = sRes.json['token'] as String;

      final okRes = await anAdresse(
        wApp.adresse,
        pfadWerkzeug,
        {
          'name': 'probe_ok',
          'argumente': {'notiz': 'Argument mit Lieschen Müller'},
        },
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(okRes.status, HttpStatus.ok);
      expect(okRes.json['fehlgeschlagen'], isFalse);

      final errRes = await anAdresse(
        wApp.adresse,
        pfadWerkzeug,
        {
          'name': 'probe_fehler',
          'argumente': {'notiz': 'Noch ein Argument mit Otto Normal'},
        },
        sitzung: sitzung,
        schluessel: _ohneKiSchluessel,
      );
      expect(errRes.status, HttpStatus.ok);
      expect(errRes.json['fehlgeschlagen'], isTrue);

      final zeilen = werkzeugProtokoll.eintraege.map((e) => e.text).toList();
      expect(zeilen, contains('probe_ok(…) -- Aufrufer: Plugin „Ohne-KI-Plugin“'));
      expect(zeilen, contains('probe_ok: ok'));
      expect(zeilen, contains('probe_fehler(…) -- Aufrufer: Plugin „Ohne-KI-Plugin“'));
      expect(zeilen, contains('probe_fehler: Fehler'));
      final gesamt = zeilen.join('\n');
      for (final verboten in ['Lieschen', 'Erika Mustermann', 'Max Mustermann', 'Otto Normal', 'Ergebniszeile', 'Fehlermeldung']) {
        expect(gesamt, isNot(contains(verboten)), reason: 'Darf nicht im Protokoll stehen: $verboten');
      }
    });

    group('/v1/werkzeug: schreibende Werkzeuge', () {
      late Freigaben freigaben;
      late List<String> gelaufen;
      late List<FreigabeAnfrage> gefragt;
      late AppAdresse wApp;
      late bool antwort;

      setUp(() async {
        gelaufen = [];
        gefragt = [];
        antwort = true;
        freigaben = Freigaben(profilProtokoll, stufe: Bestaetigungen.keine);
        freigaben.addListener(() {
          final a = freigaben.aktuell;
          if (a == null || gefragt.contains(a)) return;
          gefragt.add(a);
          final ja = antwort;
          Future.microtask(() => freigaben.entscheiden(ja));
        });
        final aufrufe = WerkzeugAufrufe(
          profilProtokoll,
          freigaben,
          // Wie im Testbetrieb: Das Werkzeug läuft in der Zone, die automatisch freigibt.
          ausfuehren: (_, _, f) => freigaben.imTest(f, pruefen: () async => true),
        );
        final server = McpServer(const Implementation(name: 'test', version: '1'));
        for (final (name, nurLesen) in [('probe_lesen', true), ('probe_schreiben', false)]) {
          aufrufe.registrieren(
            server,
            name,
            titel: name,
            beschreibung: 'Test',
            parameter: {'notiz': JsonSchema.string()},
            nurLesen: nurLesen,
            ausfuehren: (a) async {
              gelaufen.add(name);
              return 'ok';
            },
          );
        }
        final wKontext = _WerkzeugTestKontext(profilProtokoll, kontext.arbeitsordner, moodle, aufrufe, server);
        wApp = await AppAdresse.starten(
          Protokoll(),
          profile: () => [PluginProfil(profil: profil, kontext: wKontext, aktiv: (_) => true)],
        );
        addTearDown(wApp.beenden);
        wApp.pluginAnmelden('ohneki', 'Ohne-KI-Plugin', _ohneKiSchluessel, hatWegZurKi: false);
        wApp.pluginAnmelden('beispiel', 'Beispiel', beispielSchluessel, hatWegZurKi: true);
      });

      Future<Map<String, dynamic>> rufen(String name, {String schluessel = _ohneKiSchluessel}) async {
        final s = await anAdresse(wApp.adresse, pfadSitzungBeginnen, {'profil': 'moodle'}, schluessel: schluessel);
        final r = await anAdresse(
          wApp.adresse,
          pfadWerkzeug,
          {
            'name': name,
            'argumente': {'notiz': 'Seite mit Inhalt'},
          },
          sitzung: s.json['token'] as String,
          schluessel: schluessel,
        );
        expect(r.status, HttpStatus.ok);
        return r.json.cast<String, dynamic>();
      }

      for (final stufe in Bestaetigungen.values) {
        test('ohne Weg zur KI wird auf Stufe „${stufe.text}“ vorher gefragt', () async {
          freigaben.stufe = stufe;
          final r = await rufen('probe_schreiben');
          expect(r['fehlgeschlagen'], isFalse);
          expect(gelaufen, ['probe_schreiben']);
          final a = gefragt.single;
          expect(a.ab, Bestaetigungen.keine);
          expect(a.aufrufer, 'Plugin „Ohne-KI-Plugin“');
          expect(a.punkte.join('\n'), allOf(contains('probe_schreiben'), contains('Seite mit Inhalt')));
          expect(profilProtokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains('Seite mit Inhalt')));
        });
      }

      test('abgelehnt: Das Werkzeug läuft nicht', () async {
        antwort = false;
        final r = await rufen('probe_schreiben');
        expect(r['fehlgeschlagen'], isTrue);
        expect(r['text'], contains('nicht freigegeben'));
        expect(gelaufen, isEmpty);
      });

      test('im Testbetrieb gibt es keine automatische Freigabe', () async {
        expect(testbetriebAktiv, isTrue, reason: 'sonst prüft dieser Test nichts');
        antwort = false;
        // Auch wenn weiter außen die Zone des Testbetriebs offen ist.
        final r = await freigaben.imTest(() => rufen('probe_schreiben'), pruefen: () async => true);
        expect(r['fehlgeschlagen'], isTrue);
        expect(gefragt, hasLength(1));
        expect(freigaben.testfreigaben, 0);
        expect(gelaufen, isEmpty);
      });

      test('lesende Werkzeuge fragen nicht', () async {
        final r = await rufen('probe_lesen');
        expect(r['fehlgeschlagen'], isFalse);
        expect(gefragt, isEmpty);
        expect(gelaufen, ['probe_lesen']);
      });

      test('Plugin mit Weg zur KI: keine zusätzliche Frage', () async {
        final r = await rufen('probe_schreiben', schluessel: beispielSchluessel);
        expect(r['fehlgeschlagen'], isFalse);
        expect(gefragt, isEmpty);
        expect(gelaufen, ['probe_schreiben']);
      });
    });
  });

  group('Werkzeuge in tools/list ohne werkzeuge: true', () {
    test('Plugin ohne werkzeuge: true mit leerer Werkzeugliste verbindet sich', () async {
      final testServer = await _mcpTestPlugin(schluessel: _ohneKiSchluessel);
      addTearDown(testServer.server.stop);

      final v = await PluginVerbindung.verbinden(
        port: testServer.port,
        schluessel: _ohneKiSchluessel,
        kurzname: 'ohneki',
        vergeben: const {},
        // Not under test, only an emergency brake (#486).
        frist: notbremse,
        werkzeugeErlaubt: false,
      );
      addTearDown(v.schliessen);
      expect(v.werkzeuge, isEmpty);
    });

    test('Plugin ohne werkzeuge: true mit Werkzeugen in tools/list wird mit klarem Grund abgewiesen', () async {
      final testServer = await _mcpTestPlugin(
        schluessel: _ohneKiSchluessel,
        werkzeuge: ['ohneki_versteckt'],
      );
      addTearDown(testServer.server.stop);

      await expectLater(
        PluginVerbindung.verbinden(
          port: testServer.port,
          schluessel: _ohneKiSchluessel,
          kurzname: 'ohneki',
          vergeben: const {},
          // Not under test, only an emergency brake (#486).
          frist: notbremse,
          werkzeugeErlaubt: false,
        ),
        throwsA(
          isA<PluginFehler>()
              .having((f) => f is PluginStartFehler, 'kein Startfehler (kein zweiter Versuch)', isFalse)
              .having((f) => f.grund, 'grund', allOf(contains('werkzeuge'), contains('true'))),
        ),
      );
    });

    test('LaufendePlugins startet Plugin ohne werkzeuge: true nicht, wenn es Werkzeuge meldet', () async {
      final wurzel = Directory.systemTemp.createTempSync('moocp_ohne_ki_start_');
      addTearDown(() => ordnerLoeschen(wurzel));
      final exe = p.join(wurzel.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel');
      await beispielUebersetzen(exe);

      // Beispiel-Plugin meldet Werkzeuge, aber in plugin.json fehlt `werkzeuge: true`.
      final pluginOrdner = Directory(p.join(wurzel.path, 'plugins', 'beispiel'))..createSync(recursive: true);
      final programm = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
      File(exe).copySync(p.join(pluginOrdner.path, programm));
      File(p.join(pluginOrdner.path, 'plugin.json')).writeAsStringSync(
        jsonEncode({
          'name': 'Beispiel ohne Flag',
          'kurzname': 'beispiel',
          'version': '2.0.0',
          'schnittstelle': 2,
          'programm': programm,
          'herkunft': 'Test',
        }),
      );

      final protokoll = Protokoll();
      final einstellungen = EinstellungenOhneDatei();
      final plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(wurzel.path, 'plugins')));
      final eintrag = plugins.eintraege.single;
      await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'p1'});

      final laufende = LaufendePlugins(protokoll);
      addTearDown(laufende.beenden);
      await laufende.starten(plugins, eingebaut: const {});

      expect(laufende.laeuft(eintrag), isFalse);
      expect(laufende.ausgefallen(eintrag), isFalse);
      expect(laufende.startfehler(eintrag), allOf(isNotNull, contains('werkzeuge')));
      expect(laufende.werkzeuge(_profil('p1', 'moodle')), isEmpty);
      expect(protokoll.eintraege.map((e) => e.text).join('\n'), contains('nicht gestartet'));
    });

    test('Entwicklungs-Plugin ohne werkzeuge: true mit Werkzeugen in tools/list wird nicht verbunden', () async {
      final testServer = await _mcpTestPlugin(
        schluessel: _ohneKiSchluessel,
        werkzeuge: ['ohneki_versteckt'],
      );
      addTearDown(testServer.server.stop);

      final protokoll = Protokoll();
      final dev = EntwicklungsPlugin(
        _ohneKiSchluessel,
        ordner: '/tmp/ohneki',
        beschreibung: PluginBeschreibung.ausJson(_manifest(werkzeuge: false, entwicklungsPort: testServer.port)),
        port: testServer.port,
      );
      final angehaengt = AngehaengtesPlugin(
        dev,
        protokoll,
        vergeben: () => const {},
        intervall: const Duration(seconds: 60),
        // Not under test, only an emergency brake: the log must name the
        // rule, and a timeout would name something else (#486).
        versuchsfrist: notbremse,
      );
      addTearDown(angehaengt.beenden);
      await angehaengt.starten();

      expect(angehaengt.verbunden, isFalse);
      expect(angehaengt.werkzeuge, isEmpty);
      expect(protokoll.eintraege.map((e) => e.text).join('\n'), contains('werkzeuge'));
    });
  });

  group('Skills ohne Werkzeuge', () {
    test('Plugin mit werkzeuge: false darf Skills mitbringen', () async {
      final wurzel = Directory.systemTemp.createTempSync('moocp_ohne_ki_skills_');
      addTearDown(() => ordnerLoeschen(wurzel));
      final pluginOrdner = Directory(p.join(wurzel.path, 'plugins', 'ohneki'))..createSync(recursive: true);
      File(p.join(pluginOrdner.path, 'plugin.exe')).writeAsStringSync('stub');
      File(p.join(pluginOrdner.path, 'plugin.json')).writeAsStringSync(
        jsonEncode(_manifest(kurzname: 'ohneki', werkzeuge: false, skills: ['ohneki-anleitung'])),
      );
      final skillOrdner = Directory(p.join(pluginOrdner.path, 'skills', 'ohneki-anleitung'))
        ..createSync(recursive: true);
      File(p.join(skillOrdner.path, 'SKILL.md')).writeAsStringSync('# Anleitung\n');

      final protokoll = Protokoll();
      final einstellungen = EinstellungenOhneDatei();
      final plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(wurzel.path, 'plugins')));
      final eintrag = plugins.eintraege.single;
      expect(eintrag.ladbar, isTrue);
      expect(eintrag.beschreibung!.hatWegZurKi, isFalse);
      await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'p1'});

      final skills = await pluginSkillsLesen(plugins, appNamen: const {'moodle'});
      expect(skills.fehler, isEmpty);
      expect(skills.pakete.map((s) => s.name), ['ohneki-anleitung']);
    });
  });
}
