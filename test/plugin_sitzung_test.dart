// Plugin-Sitzung (Schnittstelle v2, #429): /v1/profile, /v1/sitzung/beginnen,
// /v1/sitzung/beenden, Kopf Moocp-Sitzung, Lebenszyklus-Ereignisse, alle
// Grenzen wie im Aufruf, Lesen ohne Datenschutzwarnung und Test mit dem
// Beispiel-Plugin. Alles in Temp-Ordnern, mit erfundenen Angaben.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:moocp/datenschutzwarnung.dart' show DatenschutzAusgang, Datenschutzwarnung, protokollPlatzhalterName;
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/kindprozess.dart' show prozessStarten;
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/plugin/downloads.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/verbindung.dart' show schluesselVariable;
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/downloads.dart';
import 'hilfen/echte_ein_ausgabe.dart' show bisWahr;
import 'hilfen/plugin_adresse.dart';
import 'plugin_moodle_test.dart';

const _fremderSchluessel = 'schluessel-eines-anderen-plugins-0123456789abc';

Profil _profil(String kennung, String mcpName, {String? name}) => Profil(
  kennung: kennung,
  name: name ?? mcpName,
  adresse: 'https://$kennung.moodle.schule.example',
  port: 1,
  mcpName: mcpName,
);

/// Minimaler [AufrufKontext] für Tests der Plugin-Sitzung, mit echtem
/// [MoodleZugang] (gegen [PluginTestMoodle]) und wählbarer Freigabestufe.
class _TestKontext implements AufrufKontext {
  _TestKontext(
    this.protokoll,
    this.arbeitsordner,
    this.moodle, {
    this.stufe = Bestaetigungen.mittel,
  });

  @override
  final Protokoll protokoll;
  @override
  final String arbeitsordner;
  @override
  final MoodleZugang moodle;
  Bestaetigungen stufe;

  int datenschutzwarnungen = 0;
  final aufgerufen = <({String name, Map<String, dynamic> args, String aufrufer})>[];
  final freigaben = <({String titel, Bestaetigungen ab, String aufrufer})>[];

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async {
    aufgerufen.add((name: name, args: args, aufrufer: aufrufer));
    return (text: 'Antwort von $name', fehlgeschlagen: false);
  }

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
    freigaben.add((titel: titel, ab: ab, aufrufer: aufrufer));
    if (!ab.fragtBei(stufe)) return PluginFreigabeAusgang.ohneFrage;
    return PluginFreigabeAusgang.freigegeben;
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
  }) async {
    datenschutzwarnungen++;
    return DatenschutzAusgang.sperren;
  }

  @override
  String? get testDialogantworten => null;
}

extension on Bestaetigungen {
  /// Ob bei der eingestellten Stufe [eingestellt] gefragt wird, wenn eine
  /// Aktion ab [this] fragt.
  bool fragtBei(Bestaetigungen eingestellt) => switch (this) {
    Bestaetigungen.keine => true,
    Bestaetigungen.mittel => eingestellt != Bestaetigungen.keine,
    Bestaetigungen.alle => eingestellt == Bestaetigungen.alle,
  };
}

/// Eine Anfrage an die Adresse der App mit wählbaren Köpfen.
Future<({int status, Map json})> _anfrage(
  Uri adresse,
  String pfad,
  Map<String, Object?> daten, {
  String? schluessel = beispielSchluessel,
  String? aufruf,
  String? sitzung,
}) async {
  final http = HttpClient();
  try {
    final r = await http.postUrl(adresse.resolve(pfad));
    if (schluessel != null) r.headers.set(HttpHeaders.authorizationHeader, 'Bearer $schluessel');
    if (aufruf != null) r.headers.set(aufrufKopf, aufruf);
    if (sitzung != null) r.headers.set(sitzungKopf, sitzung);
    r.headers.contentType = ContentType.json;
    r.add(utf8.encode(jsonEncode(daten)));
    final antwort = await r.close();
    final text = await utf8.decoder.bind(antwort).join();
    return (status: antwort.statusCode, json: text.isEmpty ? const {} : jsonDecode(text) as Map);
  } finally {
    http.close(force: true);
  }
}

void main() {
  late Directory wurzel;
  late Protokoll protokoll;
  late PluginTestMoodle doppel;
  late MoodleZugang moodleA;
  late MoodleZugang moodleB;
  late _TestKontext kontextA;
  late _TestKontext kontextB;
  late Profil profilA;
  late Profil profilB;
  late List<PluginProfil> profilListe;
  late Set<String> aktivInA;
  late Set<String> aktivInB;
  late PluginDialoge dialoge;
  late PluginDownloads downloads;
  late AppAdresse adresse;

  setUp(() async {
    wurzel = Directory.systemTemp.createTempSync('moocp_plugin_sitzung_test_');
    protokoll = Protokoll();
    doppel = PluginTestMoodle();
    await doppel.starten();

    profilA = _profil('p1', 'moodle', name: 'Moodle');
    profilB = _profil('p2', 'schule', name: 'Schule');
    moodleA = await MoodleZugang.fuerTest(
      protokoll.fuer(profilA.name),
      doppel.basis,
      benutzer: 'e.mustermann',
      passwort: 'geheim',
    );
    moodleB = MoodleZugang(protokoll.fuer(profilB.name));

    kontextA = _TestKontext(protokoll.fuer(profilA.name), p.join(wurzel.path, 'ao-a'), moodleA);
    kontextB = _TestKontext(protokoll.fuer(profilB.name), p.join(wurzel.path, 'ao-b'), moodleB);
    aktivInA = {'beispiel'};
    aktivInB = {};

    profilListe = [
      PluginProfil(profil: profilA, kontext: kontextA, aktiv: (k) => aktivInA.contains(k)),
      PluginProfil(profil: profilB, kontext: kontextB, aktiv: (k) => aktivInB.contains(k)),
    ];

    dialoge = PluginDialoge();
    final (dl, _) = testDownloads(wurzel.path);
    downloads = dl;
    adresse = await AppAdresse.starten(
      protokoll,
      dialoge: dialoge,
      downloads: downloads,
      profile: () => profilListe,
    );
    adresse.pluginAnmelden(
      'beispiel',
      'Beispiel',
      beispielSchluessel,
      zusatzadressen: [
        Zusatzadresse(Adressmuster.parsen('/mod/beispiel/bericht.php'), ZugriffsArt.lesen, 'Liest den Bericht.'),
        Zusatzadresse(Adressmuster.parsen('/mod/beispiel/export.php'), ZugriffsArt.lesen, 'Lädt eine Datei.'),
        Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert Daten.'),
      ],
    );
  });

  tearDown(() async {
    await adresse.beenden();
    await doppel.server.close(force: true);
    await ordnerLoeschen(wurzel);
  });

  group('/v1/profile', () {
    test('liefert eingeschaltete Profile mit technischem Namen, Kennung, Name und Anmeldestatus', () async {
      final r = await _anfrage(adresse.adresse, pfadProfile, const {});
      expect(r.status, HttpStatus.ok);
      expect(r.json['profile'], [
        {'profil': 'moodle', 'kennung': 'p1', 'name': 'Moodle', 'angemeldet': true},
      ]);

      aktivInB.add('beispiel');
      final r2 = await _anfrage(adresse.adresse, pfadProfile, const {});
      expect(r2.status, HttpStatus.ok);
      expect(r2.json['profile'], [
        {'profil': 'moodle', 'kennung': 'p1', 'name': 'Moodle', 'angemeldet': true},
        {'profil': 'schule', 'kennung': 'p2', 'name': 'Schule', 'angemeldet': false},
      ]);
    });

    test('weist fehlenden oder falschen Schlüssel mit 401 ab', () async {
      final r = await _anfrage(adresse.adresse, pfadProfile, const {}, schluessel: null);
      expect(r.status, HttpStatus.unauthorized);
    });
  });

  group('/v1/sitzung/beginnen und /beenden', () {
    test('beginnt nur in einem Profil, in dem das Plugin eingeschaltet und angemeldet ist', () async {
      // Fehlendes profil -> 400
      final ohne = await _anfrage(adresse.adresse, pfadSitzungBeginnen, const {});
      expect(ohne.status, HttpStatus.badRequest);

      // Ausgeschaltetes Profil -> 403
      final aus = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'schule'});
      expect(aus.status, HttpStatus.forbidden);

      // Unbekanntes Profil -> 403
      final fremd = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'unbekannt'});
      expect(fremd.status, HttpStatus.forbidden);

      // Eingeschaltet, aber nicht angemeldet -> 503
      aktivInB.add('beispiel');
      final nichtAngemeldet = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'schule'});
      expect(nichtAngemeldet.status, HttpStatus.serviceUnavailable);

      // Eingeschaltet und angemeldet -> 200 mit Token (nicht im Protokoll)
      final ok = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      expect(ok.status, HttpStatus.ok);
      final token = ok.json['token'] as String;
      expect(token, isNotEmpty);
      expect(protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains(token)));
    });

    test('endet mit /v1/sitzung/beenden (Kopf oder Rumpf); danach 403', () async {
      final start1 = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token1 = start1.json['token'] as String;

      final ende1 = await _anfrage(adresse.adresse, pfadSitzungBeenden, const {}, sitzung: token1);
      expect(ende1.status, HttpStatus.ok);
      expect(ende1.json, isEmpty);

      // Danach ungültig -> 403
      final danach1 = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: token1);
      expect(danach1.status, HttpStatus.forbidden);

      // Nochmal beenden -> 403
      final nochmal = await _anfrage(adresse.adresse, pfadSitzungBeenden, const {}, sitzung: token1);
      expect(nochmal.status, HttpStatus.forbidden);

      // Beenden über Rumpf {"token": ...} ohne Kopf
      final start2 = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token2 = start2.json['token'] as String;
      final ende2 = await _anfrage(adresse.adresse, pfadSitzungBeenden, {'token': token2});
      expect(ende2.status, HttpStatus.ok);
      final danach2 = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: token2);
      expect(danach2.status, HttpStatus.forbidden);
    });

    test('ids of a collective approval in a plugin session expire with the session', () async {
      final start = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token = start.json['token'] as String;
      final operation = {
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=7',
        'felder': [
          {'name': 'notiz', 'wert': 'Hallo'},
        ],
      };
      final f = await _anfrage(adresse.adresse, pathCollectiveApproval, {
        'titel': 'Speichern?',
        'zusammenfassung': 'Speichert.',
        'vorgaenge': [
          {...operation, 'zeile': 'Notiz speichern'},
        ],
      }, sitzung: token);
      expect(f.status, HttpStatus.ok, reason: '${f.json}');
      final id = (f.json['kennungen'] as List).single as String;
      await _anfrage(adresse.adresse, pfadSitzungBeenden, const {}, sitzung: token);
      final danach = await _anfrage(adresse.adresse, pfadZusatzSchreiben, {...operation, 'kennung': id}, sitzung: token);
      expect(danach.status, HttpStatus.forbidden);
    });

    test('Köpfe Moocp-Sitzung und Moocp-Aufruf sind getrennt und schließen sich gegenseitig aus', () async {
      final start = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final sitzung = start.json['token'] as String;
      final aufruf = WerkzeugAufruf(
        name: 'beispiel_echo',
        args: const {},
        profil: profilA,
        token: aufrufToken(),
        abbruch: Completer<void>().future,
        kontext: kontextA,
      );
      final angemeldet = adresse.aufrufAnmelden('beispiel', aufruf);
      addTearDown(angemeldet.ende);

      // Sitzungstoken im falschen Kopf -> 403
      final falsch1 = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, aufruf: sitzung);
      expect(falsch1.status, HttpStatus.forbidden);

      // Aufruf-Token im falschen Kopf -> 403
      final falsch2 = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: aufruf.token);
      expect(falsch2.status, HttpStatus.forbidden);

      // Beide Köpfe zugleich -> 400
      final beide = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, aufruf: aufruf.token, sitzung: sitzung);
      expect(beide.status, HttpStatus.badRequest);
    });

    test('Sitzungstoken gehört genau einem Plugin', () async {
      adresse.pluginAnmelden('anderes', 'Anderes', _fremderSchluessel);
      final start = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token = start.json['token'] as String;

      final fremd = await _anfrage(
        adresse.adresse,
        pfadArbeitsordner,
        const {},
        schluessel: _fremderSchluessel,
        sitzung: token,
      );
      expect(fremd.status, HttpStatus.forbidden);

      final fremdBeenden = await _anfrage(
        adresse.adresse,
        pfadSitzungBeenden,
        {'token': token},
        schluessel: _fremderSchluessel,
      );
      expect(fremdBeenden.status, HttpStatus.forbidden);
    });
  });

  group('Lebenszyklus: Ende der Sitzung bei allen Ereignissen', () {
    test('endet beim Abmelden des Profils; danach 403', () async {
      final start = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token = start.json['token'] as String;

      moodleA.abmelden();

      final danach = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: token);
      expect(danach.status, HttpStatus.forbidden);
    });

    test('endet beim Entfernen des Profils; danach 403', () async {
      final start = await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'});
      final token = start.json['token'] as String;

      profilListe.removeWhere((x) => x.profil.kennung == profilA.kennung);
      adresse.sitzungenFuerProfilBeenden(profilA.kennung);

      final danach = await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: token);
      expect(danach.status, HttpStatus.forbidden);
    });

    test('endet beim Ausschalten des Plugins in diesem Profil; anderes Profil bleibt offen', () async {
      doppel.eingeloggt = false;
      final moodleBAn = await MoodleZugang.fuerTest(
        protokoll.fuer(profilB.name),
        doppel.basis,
        benutzer: 'e.mustermann',
        passwort: 'geheim',
      );
      final kontextBAn = _TestKontext(protokoll.fuer(profilB.name), p.join(wurzel.path, 'ao-b-an'), moodleBAn);
      profilListe = [
        PluginProfil(profil: profilA, kontext: kontextA, aktiv: (k) => aktivInA.contains(k)),
        PluginProfil(profil: profilB, kontext: kontextBAn, aktiv: (k) => aktivInB.contains(k)),
      ];
      aktivInB.add('beispiel');
      final sA = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;
      final sB = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'schule'})).json['token'] as String;

      aktivInA.remove('beispiel');
      adresse.sitzungenAbgleichen();

      expect((await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: sA)).status, HttpStatus.forbidden);
      expect((await _anfrage(adresse.adresse, pfadArbeitsordner, const {}, sitzung: sB)).status, HttpStatus.ok);
    });

    test('endet beim Ende oder Neustart des Plugins; danach 403', () async {
      final s1 = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;

      // Neustart mit neuem Schlüssel
      const neuerSchluessel = 'neuer-schluessel-nach-neustart-0123456789abcdef';
      adresse.pluginAnmelden('beispiel', 'Beispiel', neuerSchluessel);

      final danach = await _anfrage(
        adresse.adresse,
        pfadArbeitsordner,
        const {},
        schluessel: neuerSchluessel,
        sitzung: s1,
      );
      expect(danach.status, HttpStatus.forbidden);

      // Ende des Plugins (pluginAbmelden)
      final s2 = (await _anfrage(
        adresse.adresse,
        pfadSitzungBeginnen,
        {'profil': 'moodle'},
        schluessel: neuerSchluessel,
      )).json['token'] as String;
      adresse.pluginAbmelden('beispiel', neuerSchluessel);
      // Wieder anmelden mit demselben Schlüssel: s2 ist trotzdem weg
      adresse.pluginAnmelden('beispiel', 'Beispiel', neuerSchluessel);
      final danach2 = await _anfrage(
        adresse.adresse,
        pfadArbeitsordner,
        const {},
        schluessel: neuerSchluessel,
        sitzung: s2,
      );
      expect(danach2.status, HttpStatus.forbidden);
    });

    test('endet beim Ende der App (offener Dialog wird abgebrochen)', () async {
      final token = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;
      final dialogAntwort = _anfrage(
        adresse.adresse,
        pfadHinweis,
        {'titel': 'Hinweis', 'text': 'Läuft'},
        sitzung: token,
      );
      await bisWahr(
        () => dialoge.aktuell != null,
        was: 'The dialog of the session being open',
        diagnose: () => 'waiting: ${dialoge.wartend}',
      );

      await adresse.beenden();
      expect(dialoge.aktuell, isNull);
      await dialogAntwort.catchError((_) => (status: 0, json: const {}));
    });
  });

  group('Grenzen und Datenschutz in der Sitzung', () {
    test('Positivliste, Sperrliste, gesperrte Bereiche, Protokoll, Freigaben nach Stufe und ohne Datenschutzwarnung', () async {
      final kKeine = _TestKontext(
        protokoll.fuer(profilA.name),
        p.join(wurzel.path, 'ao-keine'),
        moodleA,
        stufe: Bestaetigungen.keine,
      );
      profilListe = [
        PluginProfil(profil: profilA, kontext: kKeine, aktiv: (k) => aktivInA.contains(k)),
      ];

      final token = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;

      // 1. Lesender Teil der Positivliste erlaubt Lesen (ohne Datenschutzwarnung!)
      final gelesen = await _anfrage(
        adresse.adresse,
        pfadMoodleLesen,
        {'pfad': '/mod/learningmap/view.php?id=1'},
        sitzung: token,
      );
      expect(gelesen.status, HttpStatus.ok);
      expect(kKeine.datenschutzwarnungen, 0);

      // 1b. Nicht-lesender Pfad (/course/view.php) -> 403
      final nichtLesend = await _anfrage(
        adresse.adresse,
        pfadMoodleLesen,
        {'pfad': '/course/view.php?id=12'},
        sitzung: token,
      );
      expect(nichtLesend.status, HttpStatus.forbidden);

      // 2. Gesperrter Bereich (/login/) -> 403
      final login = await _anfrage(
        adresse.adresse,
        pfadMoodleLesen,
        {'pfad': '/login/index.php'},
        sitzung: token,
      );
      expect(login.status, HttpStatus.forbidden);

      // 3. Sperrliste (/user/index.php) -> 403
      final sperre = await _anfrage(
        adresse.adresse,
        pfadMoodleLesen,
        {'pfad': '/user/index.php?id=12'},
        sitzung: token,
      );
      expect(sperre.status, HttpStatus.forbidden);

      // 4. Freigabe nach Stufe: mittel bei Stufe keine -> ohneFrage: true; ab: keine fragt immer
      final fMittel = await _anfrage(
        adresse.adresse,
        pfadFreigabe,
        {'titel': 'Aktion', 'zusammenfassung': 'Etwas tun', 'ab': 'mittel'},
        sitzung: token,
      );
      expect(fMittel.status, HttpStatus.ok);
      expect(fMittel.json['ausgang'], 'freigegeben');
      expect(fMittel.json['ohneFrage'], isTrue);

      final fKeine = await _anfrage(
        adresse.adresse,
        pfadFreigabe,
        {'titel': 'Wichtig', 'zusammenfassung': 'Immer fragen', 'ab': 'keine'},
        sitzung: token,
      );
      expect(fKeine.status, HttpStatus.ok);
      expect(fKeine.json['ausgang'], 'freigegeben');
      expect(fKeine.json['ohneFrage'], isFalse);

      // 5. Zusatzadresse lesen nur im Lauf; im Lauf keine Datenschutzwarnung; Downloads beim Sitzungsende gelöscht
      final ohneLauf = await _anfrage(
        adresse.adresse,
        pfadZusatzLesen,
        {'pfad': '/mod/beispiel/bericht.php?id=501'},
        sitzung: token,
      );
      expect(ohneLauf.status, HttpStatus.forbidden);

      final lauf = await _anfrage(adresse.adresse, pfadLaufBeginnen, {'cmid': 501}, sitzung: token);
      expect(lauf.status, HttpStatus.ok);
      expect(lauf.json['kurs'], 12);

      final zusatz = await _anfrage(
        adresse.adresse,
        pfadZusatzLesen,
        {'pfad': '/mod/beispiel/bericht.php?id=501'},
        sitzung: token,
      );
      expect(zusatz.status, HttpStatus.ok);
      expect(zusatz.json['text'], contains('Erika Mustermann'));
      expect(kKeine.datenschutzwarnungen, 0);

      final dl = await _anfrage(
        adresse.adresse,
        pfadZusatzDatei,
        {'pfad': '/mod/beispiel/export.php?id=501'},
        sitzung: token,
      );
      expect(dl.status, HttpStatus.ok);
      final datei = File(dl.json['datei'] as String);
      expect(datei.existsSync(), isTrue);

      // Protokollzeile mit geladenem Namen wird zum Platzhalter
      final zeile = await _anfrage(
        adresse.adresse,
        pfadProtokoll,
        {'text': 'Gelesen für Erika Mustermann'},
        sitzung: token,
      );
      expect(zeile.status, HttpStatus.ok);
      expect(protokoll.eintraege.any((e) => e.text.contains(protokollPlatzhalterName)), isTrue);
      expect(protokoll.eintraege.any((e) => e.text.contains('Erika Mustermann')), isFalse);

      // Namen aus dem Lauf bleiben in der Datenschutzprüfung für spätere Antworten an die KI
      expect(adresse.pruefung.pruefen('beispiel', ['Hallo Erika Mustermann']), isNotEmpty);

      // Ende der Sitzung beendet den Lauf und löscht den Download
      await _anfrage(adresse.adresse, pfadSitzungBeenden, const {}, sitzung: token);
      expect(datei.existsSync(), isFalse);
    });

    test('Lauf in einer Sitzung lädt Teilnehmendennamen nach 10 Minuten bei /zusatz/lesen und /datei neu', () async {
      var uhr = DateTime(2026, 12, 15, 10, 0);
      final uhrAdresse = await AppAdresse.starten(
        protokoll,
        dialoge: dialoge,
        downloads: downloads,
        profile: () => profilListe,
        jetzt: () => uhr,
      );
      addTearDown(uhrAdresse.beenden);
      uhrAdresse.pluginAnmelden(
        'beispiel',
        'Beispiel',
        beispielSchluessel,
        zusatzadressen: [
          Zusatzadresse(Adressmuster.parsen('/mod/beispiel/bericht.php'), ZugriffsArt.lesen, 'Liest den Bericht.'),
          Zusatzadresse(Adressmuster.parsen('/mod/beispiel/export.php'), ZugriffsArt.lesen, 'Lädt eine Datei.'),
        ],
      );

      final token = (await _anfrage(uhrAdresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;
      expect((await _anfrage(uhrAdresse.adresse, pfadLaufBeginnen, {'cmid': 501}, sitzung: token)).status, HttpStatus.ok);
      int teilnehmendeAnfragen() => doppel.angefragt.where((z) => z.contains('/user/index.php')).length;
      final startStand = teilnehmendeAnfragen();

      // Zweiter Lauf in derselben Sitzung nennt „Plugin-Sitzung“ statt „Aufruf“
      final doppelt = await _anfrage(uhrAdresse.adresse, pfadLaufBeginnen, {'cmid': 501}, sitzung: token);
      expect(doppelt.status, HttpStatus.conflict);
      expect(doppelt.json['fehler'], contains('Plugin-Sitzung'));

      // Nach 5 Minuten: kein Nachladen
      doppel.teilnehmende[12] = [...teilnehmendeKurs12, (id: 10, name: 'Klara Nachzügler', bild: '')];
      uhr = uhr.add(const Duration(minutes: 5));
      expect(
        (await _anfrage(uhrAdresse.adresse, pfadZusatzLesen, {'pfad': '/mod/beispiel/bericht.php?id=501'}, sitzung: token)).status,
        HttpStatus.ok,
      );
      expect(teilnehmendeAnfragen(), startStand);
      expect(uhrAdresse.pruefung.pruefen('beispiel', ['Klara Nachzügler']), isEmpty);

      // Nach weiteren 6 Minuten (gesamt 11 Minuten): Nachladen bei /zusatz/lesen
      uhr = uhr.add(const Duration(minutes: 6));
      expect(
        (await _anfrage(uhrAdresse.adresse, pfadZusatzLesen, {'pfad': '/mod/beispiel/bericht.php?id=501'}, sitzung: token)).status,
        HttpStatus.ok,
      );
      expect(teilnehmendeAnfragen(), startStand + 1);
      expect(uhrAdresse.pruefung.pruefen('beispiel', ['Klara Nachzügler']), isNotEmpty);

      // Nach weiteren 11 Minuten: Nachladen auch bei /zusatz/datei
      doppel.teilnehmende[12] = [...doppel.teilnehmende[12]!, (id: 11, name: 'Anton Spät', bild: '')];
      uhr = uhr.add(const Duration(minutes: 11));
      expect(
        (await _anfrage(uhrAdresse.adresse, pfadZusatzDatei, {'pfad': '/mod/beispiel/export.php?id=501'}, sitzung: token)).status,
        HttpStatus.ok,
      );
      expect(teilnehmendeAnfragen(), startStand + 2);
      expect(uhrAdresse.pruefung.pruefen('beispiel', ['Anton Spät']), isNotEmpty);

      // Scheitert das Nachladen nach weiteren 11 Minuten, wird nichts geliefert (502)
      doppel.teilnehmendenseite[12] = 'fehler';
      uhr = uhr.add(const Duration(minutes: 11));
      final fehler = await _anfrage(
        uhrAdresse.adresse,
        pfadZusatzLesen,
        {'pfad': '/mod/beispiel/bericht.php?id=501'},
        sitzung: token,
      );
      expect(fehler.status, HttpStatus.badGateway);
    });

    test('Schreiben über Zusatzadresse in einer Sitzung zählt für laufende KI-Aufrufe im selben Profil mit', () async {
      adresse.pluginAnmelden('anderes', 'Anderes', _fremderSchluessel);
      final aufrufA = adresse.aufrufAnmelden(
        'beispiel',
        WerkzeugAufruf(
          name: 'beispiel_echo',
          args: const {},
          profil: profilA,
          token: aufrufToken(),
          abbruch: Completer<void>().future,
          kontext: kontextA,
        ),
      );
      final aufrufB = adresse.aufrufAnmelden(
        'beispiel',
        WerkzeugAufruf(
          name: 'beispiel_echo',
          args: const {},
          profil: profilB,
          token: aufrufToken(),
          abbruch: Completer<void>().future,
          kontext: kontextB,
        ),
      );
      final aufrufFremd = adresse.aufrufAnmelden(
        'anderes',
        WerkzeugAufruf(
          name: 'anderes_echo',
          args: const {},
          profil: profilA,
          token: aufrufToken(),
          abbruch: Completer<void>().future,
          kontext: kontextA,
        ),
      );
      addTearDown(() {
        aufrufA.ende();
        aufrufB.ende();
        aufrufFremd.ende();
      });

      final token = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;
      final freigabe = await _anfrage(
        adresse.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
          'titel': 'Speichern',
          'zusammenfassung': 'Notiz speichern',
        },
        sitzung: token,
      );
      expect(freigabe.status, HttpStatus.ok);
      final kennung = freigabe.json['kennung'] as String;

      final geschrieben = await _anfrage(
        adresse.adresse,
        pfadZusatzSchreiben,
        {
          'kennung': kennung,
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
        },
        sitzung: token,
      );
      expect(geschrieben.status, HttpStatus.ok);
      expect(aufrufA.zusatzSchreibvorgaenge, 1);
      expect(aufrufA.zusatzOhneFrageSchreibvorgaenge, 0);
      expect(aufrufB.zusatzSchreibvorgaenge, 0);
      expect(aufrufFremd.zusatzSchreibvorgaenge, 0);
    });

    test('Schreiben ohne Frage in einer Sitzung parallel zu einem KI-Aufruf zählt ohneFrage im Aufruf mit', () async {
      kontextA.stufe = Bestaetigungen.keine;
      final aufrufA = adresse.aufrufAnmelden(
        'beispiel',
        WerkzeugAufruf(
          name: 'beispiel_test',
          args: const {},
          profil: profilA,
          token: aufrufToken(),
          abbruch: Completer<void>().future,
          kontext: kontextA,
        ),
      );
      addTearDown(aufrufA.ende);

      final token = (await _anfrage(adresse.adresse, pfadSitzungBeginnen, {'profil': 'moodle'})).json['token'] as String;
      final freigabe = await _anfrage(
        adresse.adresse,
        pfadZusatzFreigabe,
        {
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
          'titel': 'Speichern',
          'zusammenfassung': 'Notiz speichern',
        },
        sitzung: token,
      );
      expect(freigabe.status, HttpStatus.ok);
      expect(freigabe.json['ohneFrage'], isTrue);
      final kennung = freigabe.json['kennung'] as String;

      final geschrieben = await _anfrage(
        adresse.adresse,
        pfadZusatzSchreiben,
        {
          'kennung': kennung,
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
        },
        sitzung: token,
      );
      expect(geschrieben.status, HttpStatus.ok);
      expect(aufrufA.zusatzSchreibvorgaenge, 1);
      expect(aufrufA.zusatzOhneFrageSchreibvorgaenge, 1);
    });
  });

  group('Beispiel-Plugin als echter Prozess', () {
    late Directory pluginTemp;
    late String exePfad;

    setUpAll(() async {
      pluginTemp = Directory.systemTemp.createTempSync('moocp_beispiel_sitzung_exe_');
      exePfad = p.join(pluginTemp.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel');
      await beispielUebersetzen(exePfad);
    });

    tearDownAll(() async {
      await ordnerLoeschen(pluginTemp);
    });

    test('Beispiel-Plugin nutzt /v1/profile und Plugin-Sitzung (Moocp-Sitzung ohne Moocp-Aufruf)', () async {
      final pluginsDir = Directory(p.join(wurzel.path, 'plugins'))..createSync(recursive: true);
      final ordner = Directory(p.join(pluginsDir.path, 'beispiel'))..createSync();
      File(exePfad).copySync(p.join(ordner.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel'));
      final beschreibung = jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map;
      beschreibung['programm'] = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(beschreibung));

      final einstellungen = EinstellungenOhneDatei(profile: [profilA]);
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      await plugins.entscheiden(plugins.eintraege.single, zugestimmt: true, profile: {profilA.kennung});

      final freigaben = Freigaben(protokoll.fuer(profilA.name));
      final laufende = LaufendePlugins(protokoll, dialoge: dialoge, downloads: downloads);
      final dienst = McpDienst(
        einstellungen,
        moodleA,
        protokoll.fuer(profilA.name),
        freigaben,
        p.join(wurzel.path, 'ao-e2e'),
        profil: profilA,
        werkzeugquellen: [laufende],
      );
      laufende.profileSetzen(() => [(profil: dienst.profil, kontext: dienst)]);
      addTearDown(laufende.beenden);

      await laufende.starten(plugins, eingebaut: await eingebauteWerkzeuge());

      final antwort = await laufende.aufrufen(
        WerkzeugAufruf(
          name: 'beispiel_sitzung',
          args: const {'profil': 'moodle', 'pfad': '/mod/learningmap/view.php?id=1'},
          profil: profilA,
          token: aufrufToken(),
          abbruch: Completer<void>().future,
          kontext: dienst,
        ),
      );
      expect(antwort, contains('Profile: moodle'));
      expect(antwort, contains('Status: 200'));
      expect(antwort, contains('Sitzung beendet'));
      expect(protokoll.eintraege.any((e) => e.text.contains('Plugin-Sitzung begonnen')), isTrue);
      expect(protokoll.eintraege.any((e) => e.text.contains('Plugin-Sitzung beendet')), isTrue);
    });

    test('Verdrahtung: plugins.profilSchalten und Absturz des echten Beispiel-Plugins beenden die Sitzung (403)', () async {
      final pluginsDir = Directory(p.join(wurzel.path, 'plugins-verdrahtung'))..createSync(recursive: true);
      final ordner = Directory(p.join(pluginsDir.path, 'beispiel'))..createSync();
      File(exePfad).copySync(p.join(ordner.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel'));
      final beschreibung = jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map;
      beschreibung['programm'] = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
      File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(beschreibung));

      final einstellungen = EinstellungenOhneDatei(profile: [profilA]);
      final plugins = await Plugins.laden(einstellungen, protokoll, pluginsDir);
      final eintrag = plugins.eintraege.single;
      await plugins.entscheiden(eintrag, zugestimmt: true, profile: {profilA.kennung});

      String? letzterSchluessel;
      final freigaben = Freigaben(protokoll.fuer(profilA.name));
      final laufende = LaufendePlugins(
        protokoll,
        dialoge: dialoge,
        downloads: downloads,
        starter: (prog, args, {required umgebung, required arbeitsordner}) {
          letzterSchluessel = umgebung[schluesselVariable];
          return prozessStarten(prog, args, dazu: umgebung, arbeitsordner: arbeitsordner);
        },
      );
      final dienst = McpDienst(
        einstellungen,
        moodleA,
        protokoll.fuer(profilA.name),
        freigaben,
        p.join(wurzel.path, 'ao-verdrahtung'),
        profil: profilA,
        werkzeugquellen: [laufende],
      );
      laufende.profileSetzen(() => [(profil: dienst.profil, kontext: dienst)]);
      addTearDown(laufende.beenden);

      await laufende.starten(plugins, eingebaut: await eingebauteWerkzeuge());
      final appUri = laufende.appAdresse!;
      final schluessel1 = letzterSchluessel!;

      // 1. Sitzung beginnen, dann Plugin im Profil über plugins.profilSchalten ausschalten -> 403
      final s1 = (await _anfrage(
        appUri,
        pfadSitzungBeginnen,
        {'profil': 'moodle'},
        schluessel: schluessel1,
      )).json['token'] as String;
      expect(
        (await _anfrage(appUri, pfadArbeitsordner, const {}, schluessel: schluessel1, sitzung: s1)).status,
        HttpStatus.ok,
      );

      await plugins.profilSchalten(eintrag, profilA.kennung, false);
      expect(
        (await _anfrage(appUri, pfadArbeitsordner, const {}, schluessel: schluessel1, sitzung: s1)).status,
        HttpStatus.forbidden,
      );

      // 2. Wieder einschalten, neue Sitzung beginnen, dann echtes Plugin abstürzen lassen -> 403 nach Neustart
      await plugins.profilSchalten(eintrag, profilA.kennung, true);
      final s2 = (await _anfrage(
        appUri,
        pfadSitzungBeginnen,
        {'profil': 'moodle'},
        schluessel: schluessel1,
      )).json['token'] as String;
      expect(
        (await _anfrage(appUri, pfadArbeitsordner, const {}, schluessel: schluessel1, sitzung: s2)).status,
        HttpStatus.ok,
      );

      await expectLater(
        laufende.aufrufen(
          WerkzeugAufruf(
            name: 'beispiel_absturz',
            args: const {},
            profil: profilA,
            token: aufrufToken(),
            abbruch: Completer<void>().future,
            kontext: dienst,
          ),
        ),
        throwsA(isA<MoodleFehler>()),
      );
      // Auf Neustart mit neuem Schlüssel warten
      await bisWahr(
        () => letzterSchluessel != schluessel1 && laufende.laeuft(eintrag),
        was: 'The plugin restarting with a new key',
        diagnose: () => 'new key: ${letzterSchluessel != schluessel1}; running: ${laufende.laeuft(eintrag)}',
      );
      final schluessel2 = letzterSchluessel!;
      expect(schluessel2, isNot(schluessel1));

      // Altes Sitzungstoken gilt mit neuem Schlüssel nicht mehr (403)
      expect(
        (await _anfrage(appUri, pfadArbeitsordner, const {}, schluessel: schluessel2, sitzung: s2)).status,
        HttpStatus.forbidden,
      );
    });
  });
}
