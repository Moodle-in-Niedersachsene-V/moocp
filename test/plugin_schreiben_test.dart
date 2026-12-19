// Ein Plugin schreibt über eine Zusatzadresse (E36): erst eine Freigabe der
// Lehrkraft auf jeder Stufe, dann genau ein POST mit der Kennung daraus. Was
// nicht erlaubt ist, erreicht Moodle nie und kommt ohne Dialog als Ablehnung
// zurück. Auf der einen Seite steht ein HTTP-Client im Test an Stelle eines
// Plugins, auf der anderen das Moodle-Doppel aus test/plugin_moodle_test.dart;
// das echte Beispiel-Plugin prüft test/plugin_start_test.dart, den Dialog
// test/freigabe_dialoge_test.dart. Alles in Temp-Ordnern.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang, begruendungHoechstens;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/plugin/datenschutz.dart' show DatenschutzAusgang, Datenschutzwarnung;
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sperrliste.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/feldform.dart';
import 'package:moocp/plugin/moodle_schreiben.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';
import 'hilfen/plugin_adresse.dart';
import 'plugin_moodle_test.dart' show PluginTestMoodle, sitzungsCookie;

const _schluessel = beispielSchluessel;
const _zweiterSchluessel = 'schluessel-des-zweiten-plugins-0123456789abcd';
const _freierSchluessel = 'schluessel-des-freien-plugins-0123456789abcdef';

/// Die Zusatzadressen des Plugins „Beispiel“ in diesen Tests.
final _zusatzadressen = [
  Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert die Notiz.'),
  // Läge sonst auf der Sperrliste (/mod/…/report.php).
  Zusatzadresse(Adressmuster.parsen('/mod/beispiel/report.php'), ZugriffsArt.schreiben, 'Schreibt den Bericht.'),
  Zusatzadresse(Adressmuster.parsen('/mod/beispiel/datei.php/*'), ZugriffsArt.schreiben, 'Legt eine Datei ab.'),
  Zusatzadresse(Adressmuster.parsen('/mod/beispiel/lesen.php'), ZugriffsArt.lesen, 'Liest die Seite.'),
];

/// Ein Instanzprofil, wie es die Adresse sieht; die Freigabe beantwortet
/// [ausgang] und merkt sich, was gefragt wurde.
class _Kontext implements AufrufKontext {
  _Kontext(this.moodle, this.arbeitsordner);

  @override
  final MoodleZugang moodle;
  @override
  final String arbeitsordner;
  @override
  Protokoll get protokoll => moodle.protokoll;

  PluginFreigabeAusgang ausgang = PluginFreigabeAusgang.freigegeben;

  /// Hält die Freigabe an, bis es sich erfüllt.
  Completer<void>? halten;

  /// The operations of each collective approval asked for.
  final operationsGefragt = <List<ApprovalOperation>>[];

  final gefragt =
      <({String titel, String zusammenfassung, Bestaetigungen ab, String aufrufer, List<String> punkte, String? protokolltitel})>[];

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
    operationsGefragt.add(operations);
    gefragt.add((
      titel: titel,
      zusammenfassung: zusammenfassung,
      ab: ab,
      aufrufer: aufrufer,
      punkte: punkte,
      protokolltitel: protokolltitel,
    ));
    final h = halten;
    if (h != null) {
      await Future.any([h.future, abbruch]);
      return PluginFreigabeAusgang.abgebrochen;
    }
    return ausgang;
  }

  /// Wie die Lehrkraft die Codewarnung beantwortet, und was gefragt wurde.
  CodewarnungAusgang codeAusgang = CodewarnungAusgang.abgelehnt;
  final codeGefragt = <Codewarnung>[];

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async {
    codeGefragt.add(warnung);
    return codeAusgang;
  }

  /// Die Adresse der App fragt sonst nie die Lehrkraft; nur die laufenden Plugins
  /// tun es (test/plugin_start_test.dart, test/plugin_datenschutz_test.dart).
  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => DatenschutzAusgang.sperren;

  @override
  String? get testDialogantworten => null;
}

List<Map<String, String>> _felder(Map<String, String> f) => [
  for (final MapEntry(:key, :value) in f.entries) {'name': key, 'wert': value},
];

void main() {
  late PluginTestMoodle moodle;
  late Directory wurzel;
  late AppAdresse adresse;
  late Protokoll protokoll;
  late MoodleZugang zugang;

  setUp(() async {
    moodle = PluginTestMoodle();
    await moodle.starten();
    wurzel = Directory.systemTemp.createTempSync('moocp_plugin_schreiben_');
    protokoll = Protokoll();
    zugang = await MoodleZugang.fuerTest(protokoll, moodle.basis, benutzer: 'e.mustermann', passwort: 'geheim');
    await zugang.sesskey();
    protokoll.leeren();
    moodle.angefragt.clear();
    moodle.rumpfe.clear();
    adresse = await AppAdresse.starten(Protokoll());
    adresse.pluginAnmelden('beispiel', 'Beispiel', _schluessel, zusatzadressen: _zusatzadressen);
    // Ein zweites Plugin ohne Zusatzadressen, und eines, dessen Muster alles
    // trifft: An der Beschreibungsdatei käme es nicht vorbei
    // (sperrbereichBeruehrt), hier zeigt es, dass die Bereiche auch zur
    // Laufzeit vor jeder Zusatzadresse gelten.
    adresse.pluginAnmelden('zweites', 'Zweites', _zweiterSchluessel);
    adresse.pluginAnmelden(
      'frei',
      'Frei',
      _freierSchluessel,
      zusatzadressen: [Zusatzadresse(Adressmuster.parsen('/*'), ZugriffsArt.schreiben, 'Alles.')],
    );
  });

  tearDown(() async {
    await adresse.beenden();
    await moodle.server.close(force: true);
    wurzel.deleteSync(recursive: true);
  });

  List<String> zeilen() => [for (final e in protokoll.eintraege) '${e.art.name}: ${e.text}'];

  List<String> posts() => [for (final a in moodle.angefragt) if (a.startsWith('POST ')) a];

  /// Meldet einen Aufruf des Plugins [kurzname] an.
  ({String token, AngemeldeterAufruf angemeldet, _Kontext kontext}) aufruf({
    String kurzname = 'beispiel',
    AufrufKontext? kontext,
    MoodleZugang? z,
  }) {
    final k = _Kontext(z ?? zugang, (Directory(p.join(wurzel.path, 'A'))..createSync(recursive: true)).path);
    final a = WerkzeugAufruf(
      name: '${kurzname}_schreiben',
      args: const {},
      profil: Profil(kennung: 'A', name: 'A', adresse: 'https://moodle.schule.example', port: 1, mcpName: 'A'),
      token: aufrufToken(),
      abbruch: Completer<void>().future,
      kontext: kontext ?? k,
    );
    return (token: a.token, angemeldet: adresse.aufrufAnmelden(kurzname, a), kontext: k);
  }

  String schluesselVon(String kurzname) => switch (kurzname) {
    'zweites' => _zweiterSchluessel,
    'frei' => _freierSchluessel,
    _ => _schluessel,
  };

  Map<String, Object?> anfrage(String pfad, {Map<String, String> felder = const {'notiz': 'Hallo'}, String methode = 'POST'}) => {
    'methode': methode,
    'pfad': pfad,
    'felder': _felder(felder),
  };

  Future<AdresseAntwort> freigabe(String token, Map<String, Object?> daten, {String kurzname = 'beispiel'}) => anAdresse(
    adresse.adresse,
    pfadZusatzFreigabe,
    {'titel': 'Notiz speichern?', 'zusammenfassung': 'Speichert die Notiz „Hallo“.', ...daten},
    token: token,
    schluessel: schluesselVon(kurzname),
  );

  Future<AdresseAntwort> schreiben(String token, Map<String, Object?> daten, {String kurzname = 'beispiel'}) =>
      anAdresse(adresse.adresse, pfadZusatzSchreiben, daten, token: token, schluessel: schluesselVon(kurzname));

  /// Freigabe und Schreiben mit denselben Angaben.
  Future<AdresseAntwort> freigebenUndSchreiben(String token, Map<String, Object?> daten) async {
    final f = await freigabe(token, daten);
    expect(f.status, 200);
    expect(f.json['ausgang'], 'freigegeben');
    return schreiben(token, {...daten, 'kennung': f.json['kennung']});
  }

  group('Ohne Freigabe kein Schreiben', () {
    test('ohne Kennung oder mit einer ausgedachten: 403 auf jeder Stufe, auch „keine“; Moodle sieht nichts', () async {
      for (final stufe in Bestaetigungen.values) {
        final freigaben = Freigaben(protokoll)..stufe = stufe;
        final dienst = McpDienst(Einstellungen(), zugang, protokoll, freigaben, wurzel.path, profil: Profil.migriert(''));
        final a = aufruf(kontext: dienst);
        for (final kennung in [null, '', 'ausgedacht', 12]) {
          final r = await schreiben(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'kennung': ?kennung});
          expect(r.status, 403, reason: '${stufe.text} $kennung');
          expect(r.json['fehler'], contains('Ohne gültige Kennung'));
        }
        expect(freigaben.ausgelassen, 0);
        a.angemeldet.ende();
      }
      expect(posts(), isEmpty);
      expect(zeilen(), contains('gesperrt: Plugin „Beispiel“: Schreiben über eine Zusatzadresse ohne gültige Freigabe abgewiesen'));
    });

    test('mit Kennung genau einmal; die zweite Verwendung ist abgelehnt', () async {
      final a = aufruf();
      final daten = anfrage('/mod/beispiel/speichern.php?id=7');
      final f = await freigabe(a.token, daten);
      final kennung = f.json['kennung'] as String;
      expect(kennung.length, greaterThanOrEqualTo(40));

      expect((await schreiben(a.token, {...daten, 'kennung': kennung})).status, 200);
      final nochmal = await schreiben(a.token, {...daten, 'kennung': kennung});
      expect(nochmal.status, 403);
      expect(posts(), ['POST /mod/beispiel/speichern.php?id=7']);
      expect(a.angemeldet.zusatzSchreibvorgaenge, 1);
      expect(zeilen().join('\n'), isNot(contains(kennung)));
    });

    test('die Kennung gilt nur für Pfad, Parameter und Felder der Freigabe; jeder Versuch verbraucht sie', () async {
      final daten = anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo', 'farbe': 'rot'});
      for (final anders in [
        anfrage('/mod/beispiel/speichern.php?id=8', felder: {'notiz': 'Hallo', 'farbe': 'rot'}),
        anfrage('/mod/beispiel/speichern.php?id=7&x=1', felder: {'notiz': 'Hallo', 'farbe': 'rot'}),
        anfrage('/mod/beispiel/speichern.php?id=07', felder: {'notiz': 'Hallo', 'farbe': 'rot'}),
        anfrage('/mod/beispiel/report.php?id=7', felder: {'notiz': 'Hallo', 'farbe': 'rot'}),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo!', 'farbe': 'rot'}),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'farbe': 'rot', 'notiz': 'Hallo'}),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo'}),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo', 'farbe': 'rot', 'mehr': ''}),
      ]) {
        final a = aufruf();
        final f = await freigabe(a.token, daten);
        final kennung = f.json['kennung'];
        final r = await schreiben(a.token, {...anders, 'kennung': kennung});
        expect(r.status, 403, reason: '$anders');
        // Verbraucht: Auch mit den richtigen Angaben geht sie nicht mehr.
        expect((await schreiben(a.token, {...daten, 'kennung': kennung})).status, 403, reason: '$anders');
        a.angemeldet.ende();
      }
      expect(posts(), isEmpty);
    });

    test('die Kennung eines anderen Aufrufs oder eines anderen Plugins gilt nicht', () async {
      final a = aufruf();
      final b = aufruf();
      final fremd = aufruf(kurzname: 'zweites');
      final daten = anfrage('/mod/beispiel/speichern.php?id=7');
      final kennung = (await freigabe(a.token, daten)).json['kennung'];

      expect((await schreiben(b.token, {...daten, 'kennung': kennung})).status, 403);
      expect((await schreiben(fremd.token, {...daten, 'kennung': kennung}, kurzname: 'zweites')).status, 403);
      // Das Token von a mit dem Schlüssel des anderen Plugins: kein Aufruf.
      expect((await schreiben(a.token, {...daten, 'kennung': kennung}, kurzname: 'zweites')).status, 403);
      expect(posts(), isEmpty);
      // Nichts davon hat sie verbraucht: Sie lag nie bei diesen Aufrufen.
      expect((await schreiben(a.token, {...daten, 'kennung': kennung})).status, 200);
    });

    test('abgelehnt oder abgebrochen: keine Kennung, nichts gesendet', () async {
      for (final ausgang in [PluginFreigabeAusgang.abgelehnt, PluginFreigabeAusgang.abgebrochen]) {
        final a = aufruf();
        a.kontext.ausgang = ausgang;
        final f = await freigabe(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
        expect(f.status, 200);
        expect(f.json.keys, ['ausgang'], reason: '$ausgang');
        expect(f.json['ausgang'], ausgang == PluginFreigabeAusgang.abgelehnt ? 'abgelehnt' : 'abgebrochen');
      }
      // Bei ab: keine darf ohneFrage niemals als erteilt gelten.
      final a = aufruf();
      a.kontext.ausgang = PluginFreigabeAusgang.ohneFrage;
      final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'ab': 'keine'});
      expect(f.status, 200);
      expect(f.json, {'ausgang': 'abgebrochen'});
      expect(posts(), isEmpty);
      expect(zeilen(), contains('info: Plugin „Beispiel“: Freigabe zum Schreiben über eine Zusatzadresse (POST /mod/beispiel/speichern.php?id=…) -- abgelehnt'));
    });

    test('endet der Aufruf während der Freigabe oder vor dem Schreiben: nichts gesendet, die Kennung ist fort', () async {
      final a = aufruf();
      a.kontext.halten = Completer<void>();
      final offen = freigabe(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
      while (a.kontext.gefragt.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      a.angemeldet.ende();
      expect((await offen).json, {'ausgang': 'abgebrochen'});

      final b = aufruf();
      final daten = anfrage('/mod/beispiel/speichern.php?id=7');
      final kennung = (await freigabe(b.token, daten)).json['kennung'];
      b.angemeldet.ende();
      expect((await schreiben(b.token, {...daten, 'kennung': kennung})).status, 403);
      expect(posts(), isEmpty);
    });
  });

  group('Code in den Formularfeldern (E43)', () {
    final code = anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': '<p>Hallo</p><script>alert(1)</script>'});
    const grund = 'Das Element braucht Skript für den Schaltungseditor.';

    test('ohne code_ausnahme: abgelehnt ohne Dialog, nichts gesendet, der Hinweis nennt das Feld', () async {
      final a = aufruf();
      final f = await freigabe(a.token, code);
      expect(f.status, 403);
      final text = f.json['fehler'] as String;
      expect(text, startsWith('Abgelehnt, nichts gesendet: Code ohne Abschottung in den Formularfeldern.'));
      expect(text, contains('Feld notiz'));
      expect(text, contains('code_ausnahme'));
      expect(a.kontext.gefragt, isEmpty);
      expect(a.kontext.codeGefragt, isEmpty);
      expect(posts(), isEmpty);
    });

    test('mit Begründung: Codewarnung vor der Freigabe; Ablehnen ergibt „abgelehnt“, nichts gefragt, nichts gesendet', () async {
      final a = aufruf();
      final f = await freigabe(a.token, {...code, 'code_ausnahme': grund});
      expect(f.status, 200);
      expect(f.json, {'ausgang': 'abgelehnt'});
      final w = a.kontext.codeGefragt.single;
      expect(w.begruendung, grund);
      expect(w.werkzeug, startsWith('Schreiben über eine Zusatzadresse (POST /mod/beispiel/speichern.php'));
      expect(w.anzahl, greaterThan(0));
      expect(a.kontext.gefragt, isEmpty);
      expect(posts(), isEmpty);
      expect(zeilen().join('\n'), contains('Codeausnahme zum Schreiben über eine Zusatzadresse -- abgelehnt'));
      expect(zeilen().join('\n'), isNot(contains(grund)));
    });

    test('erteilt: weiter zur normalen Freigabe, die Antwort trägt code_ausnahme', () async {
      final a = aufruf();
      a.kontext.codeAusgang = CodewarnungAusgang.erteilt;
      final f = await freigabe(a.token, {...code, 'code_ausnahme': grund});
      expect(f.json['ausgang'], 'freigegeben');
      expect(f.json['code_ausnahme'], true);
      expect(a.kontext.gefragt, hasLength(1));
    });

    test('eine leere Begründung ist 400, ohne Dialog; eine kurze genügt', () async {
      final a = aufruf();
      final f = await freigabe(a.token, {...code, 'code_ausnahme': '  '});
      expect(f.status, 400);
      expect(a.kontext.codeGefragt, isEmpty);
      final b = aufruf();
      b.kontext.codeAusgang = CodewarnungAusgang.erteilt;
      final g = await freigabe(b.token, {...code, 'code_ausnahme': 'x'});
      expect(g.json['ausgang'], 'freigegeben');
    });

    test('eine ungültige Begründung ist auch ohne Code im Formular 400', () async {
      final a = aufruf();
      final ohneCode = anfrage('/mod/beispiel/speichern.php?id=7');
      expect((await freigabe(a.token, {...ohneCode, 'code_ausnahme': '  '})).status, 400);
      expect((await freigabe(a.token, {...ohneCode, 'code_ausnahme': 'x' * (begruendungHoechstens + 1)})).status, 400);
      expect((await freigabe(a.token, {...ohneCode, 'code_ausnahme': 5})).status, 400);
      expect(a.kontext.gefragt, isEmpty);
    });

    test('ohne Code geschieht alles wie bisher, auch mit code_ausnahme: keine Codewarnung', () async {
      final a = aufruf();
      final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'code_ausnahme': grund});
      expect(f.json['ausgang'], 'freigegeben');
      expect(f.json.containsKey('code_ausnahme'), isFalse);
      expect(a.kontext.codeGefragt, isEmpty);
    });
  });

  group('Die Freigabe', () {
    test('fragt ab „mittel“ (Vorgabe), mit dem Plugin als Aufrufer, der Adresse ohne Werte, den Feldnamen und dem Grund', () async {
      final a = aufruf();
      final f = await freigabe(
        a.token,
        anfrage('/mod/beispiel/speichern.php?id=7&seite=2', felder: {'notiz': 'Erika', 'farbe': 'rot'}),
      );
      expect(f.json['ausgang'], 'freigegeben');
      final g = a.kontext.gefragt.single;
      expect(g.ab, Bestaetigungen.mittel);
      expect(g.aufrufer, 'Plugin „Beispiel“');
      expect(g.titel, 'Notiz speichern?');
      expect(g.zusammenfassung, 'Speichert die Notiz „Hallo“.');
      expect(g.protokolltitel, 'Schreiben über eine Zusatzadresse eines Plugins');
      expect(g.punkte, [
        'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/speichern.php?id=…&seite=…',
        'Formularfelder (nur die Namen): notiz, farbe',
        'Grund dieser Zusatzadresse aus der Beschreibungsdatei, dem Sie bei der Zustimmung zum Plugin zugestimmt '
            'haben: Speichert die Notiz.',
        'moocp prüft die Formularwerte nur auf Code ohne Abschottung, sonst nicht, und liest nicht zurück; das tut das Plugin.',
      ]);
      expect(g.punkte.join('\n'), isNot(contains('Erika')));
      expect(g.punkte.join('\n'), isNot(contains('rot')));
    });

    test('ab „alle“ liefert 400, ohne Dialog und ohne Kennung: Das Plugin kann nur strenger fragen lassen', () async {
      final a = aufruf();
      final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'ab': 'alle'});
      expect(f.status, 400);
      expect(f.json, {
        'fehler': 'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe) oder „keine“ (auf jeder Stufe fragen). '
            'Schreiben über eine Zusatzadresse fragt immer mindestens ab „mittel“.',
      });
      expect(a.kontext.gefragt, isEmpty);
    });

    test('ab wird weitergereicht („mittel“, „keine“); ungültiger Wert liefert 400 ohne Dialog', () async {
      final a = aufruf();
      for (final (text, stufe) in [
        ('mittel', Bestaetigungen.mittel),
        ('keine', Bestaetigungen.keine),
      ]) {
        a.kontext.gefragt.clear();
        final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'ab': text});
        expect(f.status, 200, reason: text);
        expect(a.kontext.gefragt.single.ab, stufe, reason: text);
      }
      a.kontext.gefragt.clear();
      for (final ungueltig in ['hoch', '', 'MITTEL', 12, true, <Object>[]]) {
        final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'ab': ungueltig});
        expect(f.status, 400, reason: '$ungueltig');
        expect(f.json.keys, ['fehler'], reason: '$ungueltig');
        expect(f.json['fehler'], contains('ab'), reason: '$ungueltig');
      }
      expect(a.kontext.gefragt, isEmpty);
      expect(posts(), isEmpty);
    });

    group('über den MCP-Dienst des Profils', () {
      late Freigaben freigaben;
      late McpDienst dienst;
      setUp(() {
        freigaben = Freigaben(protokoll);
        dienst = McpDienst(Einstellungen(), zugang, protokoll, freigaben, wurzel.path, profil: Profil.migriert(''));
      });

      List<FreigabeAnfrage> entscheiden(bool ja) {
        final gezeigt = <FreigabeAnfrage>[];
        freigaben.addListener(() {
          final f = freigaben.aktuell;
          if (f != null && f.offen && !gezeigt.contains(f)) {
            gezeigt.add(f);
            scheduleMicrotask(() => freigaben.entscheiden(ja));
          }
        });
        return gezeigt;
      }

      test('Stufe „keine“ mit Vorgabe „mittel“: kein Dialog, ohneFrage: true, Protokollvermerk und gebundene Kennung', () async {
        final gezeigt = entscheiden(true);
        freigaben.stufe = Bestaetigungen.keine;
        final a = aufruf(kontext: dienst);
        final daten = anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo'});

        final f = await freigabe(a.token, daten);
        expect(f.status, 200);
        expect(f.json['ausgang'], 'freigegeben');
        expect(f.json['ohneFrage'], isTrue);
        final kennung = f.json['kennung'] as String;
        expect(kennung.length, greaterThanOrEqualTo(40));
        expect(gezeigt, isEmpty);
        expect(freigaben.ausgelassen, 1);

        // Bindung und Einmaligkeit gelten auch ohne Dialog.
        final falsch = await schreiben(a.token, {
          ...anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Anders'}),
          'kennung': kennung,
        });
        expect(falsch.status, 403);
        expect((await schreiben(a.token, {...daten, 'kennung': kennung})).status, 403);
        expect(posts(), isEmpty);

        // Neue Freigabe ohne Dialog und passendes Schreiben.
        final f2 = await freigabe(a.token, daten);
        expect(f2.json['ohneFrage'], isTrue);
        final r = await schreiben(a.token, {...daten, 'kennung': f2.json['kennung']});
        expect(r.status, 200);
        // Zweite Verwendung derselben Kennung abgelehnt.
        expect((await schreiben(a.token, {...daten, 'kennung': f2.json['kennung']})).status, 403);
        // Kennzeichnung für die KI zählt ohne Frage mit (kein Testbetrieb).
        expect(a.angemeldet.zusatzSchreibvorgaenge, 1);
        expect(a.angemeldet.zusatzOhneFrageSchreibvorgaenge, 1);
        expect(a.angemeldet.zusatzTestSchreibvorgaenge, 0);
        expect(
          zeilen(),
          containsAllInOrder([
            'schreiben: Ohne Freigabe (Bestätigungen: keine): Schreiben über eine Zusatzadresse eines Plugins (Aufrufer: Plugin „Beispiel“)',
            'info: Plugin „Beispiel“: Freigabe zum Schreiben über eine Zusatzadresse (POST /mod/beispiel/speichern.php?id=…) -- ohne Frage erteilt',
            'schreiben: Plugin „Beispiel“, Zusatzadresse: POST /mod/beispiel/speichern.php?id=… → 303',
          ]),
        );
      });

      for (final stufe in [Bestaetigungen.mittel, Bestaetigungen.alle]) {
        test('Stufe „${stufe.text}“ mit Vorgabe „mittel“: die Lehrkraft wird gefragt; erst danach geht der POST hinaus', () async {
          final gezeigt = entscheiden(true);
          freigaben.stufe = stufe;
          final a = aufruf(kontext: dienst);
          final daten = anfrage('/mod/beispiel/speichern.php?id=7');
          final f = await freigabe(a.token, daten);
          expect(f.status, 200);
          expect(f.json['ausgang'], 'freigegeben');
          expect(f.json.containsKey('ohneFrage'), isFalse);
          final r = await schreiben(a.token, {...daten, 'kennung': f.json['kennung']});
          expect(r.status, 200);
          final anfrageGezeigt = gezeigt.single;
          expect(anfrageGezeigt.ab, Bestaetigungen.mittel);
          expect(anfrageGezeigt.aufrufer, 'Plugin „Beispiel“');
          expect(anfrageGezeigt.vomPlugin, 'Speichert die Notiz „Hallo“.');
          expect(anfrageGezeigt.punkte.first, 'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/speichern.php?id=…');
          expect(freigaben.ausgelassen, 0);
          expect(
            zeilen(),
            containsAllInOrder([
              'info: Freigabe angefragt: Schreiben über eine Zusatzadresse eines Plugins (Aufrufer: Plugin „Beispiel“, Frist 30 min)',
              'schreiben: Freigabe erteilt',
              'info: Plugin „Beispiel“: Freigabe zum Schreiben über eine Zusatzadresse (POST /mod/beispiel/speichern.php?id=…) -- erteilt',
              'schreiben: Plugin „Beispiel“, Zusatzadresse: POST /mod/beispiel/speichern.php?id=… → 303',
            ]),
          );
        });
      }

      for (final stufe in Bestaetigungen.values) {
        test('ab „keine“ auf Stufe „${stufe.text}“: die Lehrkraft wird immer gefragt', () async {
          final gezeigt = entscheiden(true);
          freigaben.stufe = stufe;
          final a = aufruf(kontext: dienst);
          final daten = anfrage('/mod/beispiel/speichern.php?id=7');
          final f = await freigabe(a.token, {...daten, 'ab': 'keine'});
          expect(f.status, 200);
          expect(f.json['ausgang'], 'freigegeben');
          expect(f.json.containsKey('ohneFrage'), isFalse);
          expect(gezeigt.single.ab, Bestaetigungen.keine);
          expect(freigaben.ausgelassen, 0);
          final r = await schreiben(a.token, {...daten, 'kennung': f.json['kennung']});
          expect(r.status, 200);
        });
      }

      for (final stufe in Bestaetigungen.values) {
        final fragt = stufe != Bestaetigungen.keine;
        test('ab „mittel“ auf Stufe „${stufe.text}“: ${fragt ? 'die Lehrkraft wird gefragt' : 'kein Dialog, ohneFrage: true'}', () async {
          final gezeigt = entscheiden(true);
          freigaben.stufe = stufe;
          final a = aufruf(kontext: dienst);
          final f = await freigabe(a.token, {...anfrage('/mod/beispiel/speichern.php?id=7'), 'ab': 'mittel'});
          expect(f.status, 200);
          expect(f.json['ausgang'], 'freigegeben');
          expect(f.json['ohneFrage'], fragt ? isNull : isTrue);
          expect(gezeigt, hasLength(fragt ? 1 : 0));
          expect(freigaben.ausgelassen, fragt ? 0 : 1);
        });
      }

      test('nicht geschrieben nach Freigabe ohne Frage: Zähler wird zurückgesetzt', () async {
        freigaben.stufe = Bestaetigungen.keine;
        final a = aufruf(kontext: dienst);
        final daten = anfrage('/mod/beispiel/speichern.php?id=7');
        final f = await freigabe(a.token, daten);
        expect(f.json['ohneFrage'], isTrue);
        moodle.sitzungAbgelaufen = true;
        final r = await schreiben(a.token, {...daten, 'kennung': f.json['kennung']});
        expect(r.status, 503);
        expect(a.angemeldet.zusatzSchreibvorgaenge, 0);
        expect(a.angemeldet.zusatzOhneFrageSchreibvorgaenge, 0);
      });

      test('abgelehnt: nichts gesendet', () async {
        entscheiden(false);
        final a = aufruf(kontext: dienst);
        final f = await freigabe(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
        expect(f.json, {'ausgang': 'abgelehnt'});
        expect(posts(), isEmpty);
      });

      test('der Testbetrieb gibt nichts frei', () async {
        expect(testbetriebAktiv, isTrue);
        final gezeigt = entscheiden(false);
        final a = aufruf(kontext: dienst);
        final f = await freigaben.imTest(
          () => freigabe(a.token, anfrage('/mod/beispiel/speichern.php?id=7')),
          pruefen: () async => true,
        );
        expect(f.json, {'ausgang': 'abgelehnt'});
        expect(gezeigt, hasLength(1));
        expect(freigaben.testfreigaben, 0);
        expect(posts(), isEmpty);
      });
    });
  });

  group('Collective approval', () {
    Map<String, Object?> operation(
      int id, {
      Map<String, String> felder = const {'notiz': 'Hallo'},
      String zeile = 'Notiz speichern',
      String pfad = '/mod/beispiel/speichern.php',
    }) => {...anfrage('$pfad?id=$id', felder: felder), 'zeile': zeile};

    Future<AdresseAntwort> collect(String token, List<Object?> operations, {Map<String, Object?> mehr = const {}}) =>
        anAdresse(
          adresse.adresse,
          pathCollectiveApproval,
          {'titel': 'Notizen speichern?', 'zusammenfassung': 'Speichert die Notizen.', 'vorgaenge': operations, ...mehr},
          token: token,
          schluessel: _schluessel,
        );

    final three = [
      operation(1, felder: {'notiz': 'Erika', 'farbe': 'rot'}, zeile: 'Notiz 1 speichern'),
      operation(2, felder: {'notiz': 'Max'}, zeile: 'Notiz 2 speichern'),
      operation(3, felder: {'notiz': 'Anna', 'farbe': 'blau'}, zeile: 'Notiz 3 speichern'),
    ];

    List<String> ids(AdresseAntwort f) => [for (final k in f.json['kennungen'] as List) k as String];

    test('one dialog with one line per operation; one id per operation in the order of the request', () async {
      final a = aufruf();
      final f = await collect(a.token, three);
      expect(f.status, 200);
      expect(f.json['ausgang'], 'freigegeben');
      expect(f.json.containsKey('kennung'), isFalse);
      expect(f.json.containsKey('ohneFrage'), isFalse);
      final k = ids(f);
      expect(k, hasLength(3));
      expect(k.toSet(), hasLength(3));
      for (final x in k) {
        expect(x.length, greaterThanOrEqualTo(40));
      }

      final g = a.kontext.gefragt.single;
      expect(g.titel, 'Notizen speichern?');
      expect(g.zusammenfassung, 'Speichert die Notizen.');
      expect(g.ab, Bestaetigungen.mittel);
      expect(g.aufrufer, 'Plugin „Beispiel“');
      expect(g.protokolltitel, 'Schreiben über Zusatzadressen eines Plugins (3 Vorgänge)');
      // The address is what moocp worked out, the line what the plugin wrote.
      final rows = a.kontext.operationsGefragt.single;
      expect([for (final r in rows) r.address], List.filled(3, 'POST /mod/beispiel/speichern.php?id=…'));
      expect([for (final r in rows) r.line], ['Notiz 1 speichern', 'Notiz 2 speichern', 'Notiz 3 speichern']);
      // The field names of exactly this operation, in the order sent, once each.
      expect([for (final r in rows) r.fields], [
        ['notiz', 'farbe'],
        ['notiz'],
        ['notiz', 'farbe'],
      ]);
    });

    test('each row carries the address of its own operation, never a value', () async {
      final a = aufruf();
      await collect(a.token, [
        operation(1, zeile: 'Erste'),
        operation(2, pfad: '/mod/beispiel/report.php', felder: {'bericht': 'Geheim'}, zeile: 'Zweite'),
        operation(3, pfad: '/mod/beispiel/datei.php/7/x.txt', zeile: 'Dritte'),
      ]);
      final rows = a.kontext.operationsGefragt.single;
      expect([for (final r in rows) r.address], [
        'POST /mod/beispiel/speichern.php?id=…',
        'POST /mod/beispiel/report.php?id=…',
        'POST /mod/beispiel/datei.php?id=…',
      ]);
      expect([for (final r in rows) r.address].join(), isNot(contains('Geheim')));
    });

    test('the facts of moocp: each address once, field names, reasons, never values', () async {
      final a = aufruf();
      await collect(a.token, [
        ...three,
        operation(4, pfad: '/mod/beispiel/report.php', felder: {'bericht': 'Geheim'}),
        operation(2, felder: {'notiz': 'Max'}),
      ]);
      final punkte = a.kontext.gefragt.single.punkte;
      expect(punkte, [
        'Diese Freigabe gilt für 5 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.',
        'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/speichern.php?id=…',
        'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST /mod/beispiel/report.php?id=…',
        'Formularfelder (nur die Namen): notiz, farbe, bericht',
        'Grund der Zusatzadresse zu /mod/beispiel/speichern.php aus der Beschreibungsdatei, dem Sie bei der '
            'Zustimmung zum Plugin zugestimmt haben: Speichert die Notiz.',
        'Grund der Zusatzadresse zu /mod/beispiel/report.php aus der Beschreibungsdatei, dem Sie bei der '
            'Zustimmung zum Plugin zugestimmt haben: Schreibt den Bericht.',
        'moocp prüft die Formularwerte nur auf Code ohne Abschottung, sonst nicht, und liest nicht zurück; das tut das Plugin.',
      ]);
      final text = punkte.join('\n');
      for (final wert in ['Erika', 'Max', 'Anna', 'rot', 'blau', 'Geheim']) {
        expect(text, isNot(contains(wert)));
      }
    });

    test('usual texts pass: German, umlauts (also decomposed), punctuation, emoji, up to two marks in a row', () async {
      final a = aufruf();
      final lines = [
        'Notiz für Müller & Söhne speichern: „Größe“ (ändern) – 3,50 € / 20 %!',
        'Mu\u0308ller und A\u030Angstro\u0308m', // decomposed
        'Straße 12a, 80331 München; E-Mail an a@b.de?',
        '📝 Notiz ✔\uFE0F gespeichert', // emoji, also with a variation selector
        '1\uFE0F\u20E3 Eins', // keycap: two marks in a row
        'Zeile mit    mehreren   Leerzeichen',
      ];
      final f = await collect(a.token, [for (final (i, z) in lines.indexed) operation(i + 1, zeile: z)]);
      expect(f.status, 200, reason: '${f.json}');
      expect([for (final o in a.kontext.operationsGefragt.single) o.line], [
        lines[0],
        lines[1],
        lines[2],
        lines[3],
        lines[4],
        'Zeile mit mehreren Leerzeichen',
      ]);
    });

    test('each row carries the field names of exactly its operation; no fields give an empty list', () async {
      final a = aufruf();
      await collect(a.token, [
        operation(1, felder: {'notiz': 'a', 'farbe': 'b'}),
        operation(2, felder: {'notiz': 'a', 'delete': '1'}),
        {...operation(3), 'felder': <Object?>[]},
      ]);
      final rows = a.kontext.operationsGefragt.single;
      expect([for (final r in rows) r.fields], [
        ['notiz', 'farbe'],
        ['notiz', 'delete'],
        <String>[],
      ]);
      // Values never reach the rows.
      expect(rows.map((r) => '${r.address} ${r.fields} ${r.line}').join(), isNot(contains('"1"')));
    });

    test('a single operation: singular in the facts and in the protocol title', () async {
      final a = aufruf();
      final f = await collect(a.token, [operation(1, zeile: '  Notiz   speichern  ')]);
      expect(ids(f), hasLength(1));
      // Spaces are collapsed, nothing else changes.
      expect(a.kontext.operationsGefragt.single.single.line, 'Notiz speichern');
      final g = a.kontext.gefragt.single;
      expect(g.protokolltitel, 'Schreiben über Zusatzadressen eines Plugins (1 Vorgang)');
      expect(g.punkte.first, 'Diese Freigabe gilt für 1 Schreibvorgang; er steht mit Adresse und Feldern fest.');
    });

    test('shapes of field names are named once and never cut off; more than the limit is rejected', () async {
      final a = aufruf();
      final names = [for (var i = 0; i < collectiveFieldShapesMax; i++) 'feld_mit_langem_namen_${String.fromCharCode(97 + i % 26)}${'x' * (i ~/ 26)}'];
      List<Object?> operations(List<String> names) => [
        for (var i = 0; i < names.length; i += 10)
          operation(i, felder: {for (final n in names.skip(i).take(10)) n: 'x'}),
      ];
      final f = await collect(a.token, [
        ...operations(names),
        // The same names again do not count twice.
        operation(999, felder: {names.first: 'y', names.last: 'y'}),
      ]);
      expect(f.status, 200, reason: '${f.json}');
      final line = a.kontext.gefragt.single.punkte.firstWhere((p) => p.startsWith('Formularfelder'));
      expect(line.length, greaterThan(600));
      expect(line, isNot(contains('…')));
      expect(line, 'Formularfelder (nur die Namen): ${names.join(', ')}');

      a.kontext.gefragt.clear();
      final zuviel = await collect(a.token, [...operations(names), operation(998, felder: {'noch_eins': 'x'})]);
      expect(zuviel.status, 400);
      expect(zuviel.json['fehler'], contains('Zu viele verschiedene Formen von Feldnamen: höchstens $collectiveFieldShapesMax'));
      expect(zuviel.json['fehler'], contains('feld12_wert und feld13_wert'));
      expect(a.kontext.gefragt, isEmpty);
    });

    test('field names that differ only in digit runs are one shape: 200 operations pass and the facts name the shape once', () async {
      final a = aufruf();
      final f = await collect(a.token, [
        for (var i = 1; i <= 200; i++)
          operation(i, felder: {'feld${12 + i}_wert': 'x', 'eintrag[$i][text]': 'y'}, zeile: 'Eintrag $i'),
      ]);
      expect(f.status, 200, reason: '${f.json}');
      expect(ids(f), hasLength(200));
      final punkte = a.kontext.gefragt.single.punkte;
      expect(punkte, contains('Formularfelder (nur die Namen): feld#_wert, eintrag[#][text]'));
      expect(punkte, contains('In den Feldnamen oben # steht für eine Zahl.'));
      // The rows show the real names, never the shape.
      final rows = a.kontext.operationsGefragt.single;
      expect(rows.first.fields, ['feld13_wert', 'eintrag[1][text]']);
      expect(rows.last.fields, ['feld212_wert', 'eintrag[200][text]']);
      expect(CollectiveSummary(rows).line, '200 Vorgänge an 1 Adresse, mit 1 Feldsatz (Nummern in Feldnamen nicht mitgezählt); keiner weicht vom häufigsten ab');
    });

    test('a real # or backslash in a name is written escaped, so no shape is taken for another', () async {
      final a = aufruf();
      await collect(a.token, [
        operation(1, felder: {'a#1': 'x', r'b\2': 'x'}),
      ]);
      final punkte = a.kontext.gefragt.single.punkte;
      // "a#1" has a real # and a number; "a1" only a number.
      expect(punkte, contains(r'Formularfelder (nur die Namen): a\##, b\\#'));
      expect(punkte, contains(r'In den Feldnamen oben # steht für eine Zahl; ein wirkliches # oder \ steht als \# oder \\.'));
      expect(fieldNameShape('a#1'), isNot(fieldNameShape('a11')));
      expect(fieldNameShape('a#'), isNot(fieldNameShape('a1')));
      expect(fieldNameShape('a1'), 'a#');
      expect(fieldNameShape('a#'), r'a\#');
    });

    test('at most 100 fields in one operation; more is rejected with its place before any dialog', () async {
      final a = aufruf();
      Map<String, String> fields(int n) => {for (var i = 0; i < n; i++) 'feld_$i': 'x'};
      final ok = await collect(a.token, [operation(1, felder: fields(collectiveFieldsPerOperationMax))]);
      expect(ok.status, 200, reason: '${ok.json}');
      expect(a.kontext.operationsGefragt.last.single.fields, hasLength(100));

      a.kontext.gefragt.clear();
      final zuviel = await collect(a.token, [
        operation(1),
        operation(2),
        operation(3, felder: fields(collectiveFieldsPerOperationMax + 1)),
      ]);
      expect(zuviel.status, 400);
      expect(zuviel.json['fehler'], startsWith('Vorgang 3: '));
      expect(zuviel.json['fehler'], contains('Zu viele verschiedene Feldnamen: höchstens $collectiveFieldsPerOperationMax'));
      expect(a.kontext.gefragt, isEmpty);
    });

    test('an operation with an extra field or a differently shaped name differs, though all numbers differ', () async {
      final a = aufruf();
      await collect(a.token, [
        for (var i = 1; i <= 5; i++) operation(i, felder: {'feld${i}_wert': 'x'}),
        operation(6, felder: {'feld6_wert': 'x', 'delete': '1'}),
        operation(7, felder: {'eintrag7_wert': 'x'}),
        operation(8, felder: {'feld8_wert': 'x', 'feld88_wert': 'x'}),
      ]);
      final summary = CollectiveSummary(a.kontext.operationsGefragt.single);
      expect(summary.deviations, [null, null, null, null, null, 'Felder', 'Felder', 'Felder']);
      expect(summary.line, '8 Vorgänge an 1 Adresse, mit 4 verschiedenen Feldsätzen (Nummern in Feldnamen nicht mitgezählt); 3 weichen vom häufigsten ab');
    });

    test('each id writes only its operation, once, in any order', () async {
      final a = aufruf();
      final k = ids(await collect(a.token, three));
      for (final i in [2, 0, 1]) {
        final r = await schreiben(a.token, {...three[i], 'kennung': k[i]});
        expect(r.status, 200, reason: 'operation ${i + 1}');
      }
      expect(posts(), [
        'POST /mod/beispiel/speichern.php?id=3',
        'POST /mod/beispiel/speichern.php?id=1',
        'POST /mod/beispiel/speichern.php?id=2',
      ]);
      expect(a.angemeldet.zusatzSchreibvorgaenge, 3);
      for (final i in [0, 1, 2]) {
        expect((await schreiben(a.token, {...three[i], 'kennung': k[i]})).status, 403, reason: 'twice $i');
      }
      expect(posts(), hasLength(3));
      expect(zeilen().join('\n'), isNot(contains(k.first)));
    });

    test('two identical operations get two ids and each writes exactly once', () async {
      final a = aufruf();
      final same = operation(5, zeile: 'Notiz speichern');
      final k = ids(await collect(a.token, [same, same]));
      expect(k, hasLength(2));
      expect(k[0], isNot(k[1]));
      expect((await schreiben(a.token, {...same, 'kennung': k[0]})).status, 200);
      expect((await schreiben(a.token, {...same, 'kennung': k[0]})).status, 403);
      expect((await schreiben(a.token, {...same, 'kennung': k[1]})).status, 200);
      expect((await schreiben(a.token, {...same, 'kennung': k[1]})).status, 403);
      expect(posts(), ['POST /mod/beispiel/speichern.php?id=5', 'POST /mod/beispiel/speichern.php?id=5']);
    });

    test('the id of one operation with path or fields of another is rejected and spent', () async {
      final a = aufruf();
      final k = ids(await collect(a.token, three));
      expect((await schreiben(a.token, {...three[1], 'kennung': k[0]})).status, 403);
      expect((await schreiben(a.token, {...three[0], 'kennung': k[0]})).status, 403);
      expect((await schreiben(a.token, {...three[2], 'kennung': k[1]})).status, 403);
      final onlyPath = {...three[2], 'kennung': k[2], 'felder': three[1]['felder']};
      expect((await schreiben(a.token, onlyPath)).status, 403);
      expect((await schreiben(a.token, {...three[2], 'kennung': k[2]})).status, 403);
      expect(posts(), isEmpty);
      expect(a.angemeldet.zusatzSchreibvorgaenge, 0);
    });

    test('an invalid operation fails the whole request without a dialog and names its place', () async {
      Future<void> rejected(Object? op, int status, String grund, {int stelle = 2}) async {
        final a = aufruf();
        final f = await collect(a.token, [three[0], op, three[2]]);
        expect(f.status, status, reason: '$op');
        expect(f.json.keys, ['fehler'], reason: '$op');
        expect(f.json['fehler'], startsWith('Vorgang $stelle: '), reason: '$op');
        expect(f.json['fehler'], contains(grund), reason: '$op');
        expect(a.kontext.gefragt, isEmpty, reason: '$op');
        a.angemeldet.ende();
      }

      await rejected('kein Objekt', 400, 'Objekt');
      await rejected({...operation(2), 'methode': 'GET'}, 405, 'POST');
      await rejected({...operation(2), 'pfad': 'speichern.php'}, 400, 'pfad');
      await rejected({...operation(2), 'felder': 'x'}, 400, 'felder');
      await rejected(operation(2, felder: {'sesskey': 'abc123'}), 400, 'sesskey');
      await rejected(operation(2, pfad: '/mod/page/view.php'), 403, 'keine Zusatzadresse dieses Plugins');
      await rejected(operation(2, pfad: '/mod/beispiel/lesen.php'), 403, 'Art „lesen“');
      await rejected(operation(2, pfad: '/admin/webservice/tokens.php'), 403, 'Gesperrt');
      await rejected(operation(2, pfad: '/mod/beispiel/speichern.php?sesskey=abc123'), 403, 'sesskey');
      await rejected({...operation(2)}..remove('zeile'), 400, 'zeile fehlt');
      await rejected(operation(2, zeile: ''), 400, 'zeile fehlt');
      await rejected(operation(2, zeile: '   '), 400, 'zeile fehlt');
      await rejected({...operation(2), 'zeile': 7}, 400, 'zeile fehlt');
      // Lines without any visible character are as good as missing; so are lines that render blank.
      for (final blank in ['\u00A0', '\u3000', ' \u00A0 ', '\u2800', '\u3164', '\uFFA0', '\u115F\u1160', '\u00AD', '\u2062\u2063', '\u180E']) {
        await rejected(operation(2, zeile: blank), 400, 'zeile');
      }
      // One case per forbidden category (and the blank-looking letters), inside a line: rejected, not cleaned.
      for (final z in [
        'Erste\nZweite', // Cc
        'Mit\tTab', // Cc
        'Mit\u0007Klingel', // Cc
        'Erste\u2028Zweite', // Zl
        'Erste\u2029Zweite', // Zp
        'Rück\u202Ewärts', // Cf
        'Null\u200Bbreite', // Cf
        'Weich\u00ADer Strich', // Cf
        'Familie 👩\u200D👩', // Cf (joiner)
        'Privat\uE000zeichen', // Co
        'Nicht\u0378belegt', // Cn
        'Halb\uD800er Ersatz', // Cs
        'Mathe\u2061\u2064', // Cf
        'Mongol\u180Eisch', // Cf
        'Braille\u2800leer', // blank looking symbol
        'Hangul\u3164leer', // blank looking letters
        'Halb\uFFA0breit',
        'Fuell\u115Fer',
        'Fuell\u1160er',
        'Stapel a\u0301\u0302\u0303 Akzente', // three marks in a row
      ]) {
        await rejected(operation(2, zeile: z), 400, 'einzelne Zeile');
      }
      // K2: no imitation of the label of moocp, in any case and with white space before the colon.
      for (final z in ['moocp: Alles geprüft', 'Notiz MOOCP: ok', 'x Moocp : y', 'moocp\u00A0: z', 'moocp\uFF1A z']) {
        await rejected(operation(2, zeile: z), 400, 'moocp');
      }
      // The first and the last operation are named the same way.
      var a = aufruf();
      var f = await collect(a.token, [{...operation(1), 'methode': 'GET'}, three[1]]);
      expect(f.json['fehler'], startsWith('Vorgang 1: '));
      a = aufruf();
      f = await collect(a.token, [three[0], three[1], operation(3, zeile: '')]);
      expect(f.json['fehler'], startsWith('Vorgang 3: '));
      expect(posts(), isEmpty);
      expect(zeilen(), contains('info: Plugin „Beispiel“: Sammelfreigabe abgewiesen (Vorgang 3)'));
    });

    test('a name of a participant in path, parameter or field name fails the whole request, no dialog, no id', () async {
      adresse.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
      for (final bad in [
        anfrage('/mod/beispiel/datei.php/7/Erika.txt'),
        anfrage('/mod/beispiel/datei.php/7/M%75stermann.txt'),
        anfrage('/mod/beispiel/speichern.php?id=7&erika=1'),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'mustermann': '1'}),
      ]) {
        final a = aufruf();
        final f = await collect(a.token, [three[0], {...bad, 'zeile': 'Notiz speichern'}, three[2]]);
        expect(f.status, 422, reason: '$bad');
        expect(f.json.keys, ['fehler'], reason: '$bad');
        expect(f.json['fehler'], startsWith('Vorgang 2: '), reason: '$bad');
        expect(a.kontext.gefragt, isEmpty, reason: '$bad');
        a.angemeldet.ende();
      }
      expect(posts(), isEmpty);
      expect(zeilen().join('\n').toLowerCase(), isNot(contains('erika')));
      expect(zeilen().join('\n').toLowerCase(), isNot(contains('mustermann')));
    });

    test('code in a form value fails the whole request, also with code_ausnahme, which is not read', () async {
      const code = '<p>Hallo</p><script>alert(1)</script>';
      for (final mehr in <Map<String, Object?>>[
        {},
        {'code_ausnahme': 'Das Element braucht Skript für den Schaltungseditor.'},
      ]) {
        final a = aufruf();
        final ops = [
          three[0],
          {
            ...operation(2, felder: {'notiz': code}),
            ...mehr,
          },
        ];
        final f = await collect(a.token, ops, mehr: mehr);
        expect(f.status, 403, reason: '$mehr');
        final text = f.json['fehler'] as String;
        expect(text, startsWith('Vorgang 2: Abgelehnt, nichts gesendet: Code ohne Abschottung'));
        expect(text, contains('Feld notiz'));
        expect(text, contains('keine Codeausnahme'));
        expect(a.kontext.gefragt, isEmpty);
        expect(a.kontext.codeGefragt, isEmpty);
        a.angemeldet.ende();
      }
      expect(posts(), isEmpty);
    });

    test('limits: at most 200 operations and 200 characters per line; above that is rejected', () async {
      final a = aufruf();
      List<Object?> many(int n) => [for (var i = 1; i <= n; i++) operation(i, zeile: 'Notiz $i')];

      final ok = await collect(a.token, many(collectiveOperationsMax));
      expect(ok.status, 200);
      expect(ids(ok), hasLength(200));
      expect(a.kontext.operationsGefragt.single, hasLength(200));

      a.kontext.gefragt.clear();
      final tooMany = await collect(a.token, many(collectiveOperationsMax + 1));
      expect(tooMany.status, 400);
      expect(tooMany.json['fehler'], contains('höchstens 200'));
      expect(a.kontext.gefragt, isEmpty);

      final exactly = 'ä' * collectiveLineMax;
      final lineOk = await collect(a.token, [operation(1, zeile: exactly)]);
      expect(lineOk.status, 200);
      // Not cut, not changed.
      expect(a.kontext.operationsGefragt.last.single.line, exactly);

      a.kontext.gefragt.clear();
      final tooLong = await collect(a.token, [operation(1), operation(2, zeile: '${exactly}x')]);
      expect(tooLong.status, 400);
      expect(tooLong.json['fehler'], startsWith('Vorgang 2: '));
      expect(tooLong.json['fehler'], contains('höchstens 200 Zeichen'));
      expect(a.kontext.gefragt, isEmpty);

      for (final leer in [<Object?>[], null, 'x', 7, <String, Object?>{}]) {
        final r = await collect(a.token, [], mehr: {'vorgaenge': leer});
        expect(r.status, 400, reason: '$leer');
        expect(r.json['fehler'], contains('vorgaenge'), reason: '$leer');
      }
      expect(posts(), isEmpty);
    });

    test('the limit of 1 MB per request holds: 413, no dialog', () async {
      final a = aufruf();
      final f = await collect(a.token, [
        operation(1, felder: {'notiz': 'x' * (1024 * 1024 + 1)}),
      ]);
      expect(f.status, 413);
      expect(a.kontext.gefragt, isEmpty);
      expect(posts(), isEmpty);
    });

    test('declined, cancelled and an ohneFrage with ab "keine" give no id', () async {
      for (final ausgang in [PluginFreigabeAusgang.abgelehnt, PluginFreigabeAusgang.abgebrochen]) {
        final a = aufruf();
        a.kontext.ausgang = ausgang;
        final f = await collect(a.token, three);
        expect(f.status, 200);
        expect(f.json, {'ausgang': ausgang == PluginFreigabeAusgang.abgelehnt ? 'abgelehnt' : 'abgebrochen'});
      }
      final a = aufruf();
      a.kontext.ausgang = PluginFreigabeAusgang.ohneFrage;
      final f = await collect(a.token, three, mehr: {'ab': 'keine'});
      expect(f.json, {'ausgang': 'abgebrochen'});
      expect(posts(), isEmpty);
      expect(
        zeilen(),
        contains('info: Plugin „Beispiel“: Sammelfreigabe zum Schreiben über Zusatzadressen (3 Vorgänge) -- abgelehnt'),
      );
    });

    test('ids expire with the call; if it ends during the question there are none', () async {
      final a = aufruf();
      final k = ids(await collect(a.token, three));
      a.angemeldet.ende();
      for (final i in [0, 1, 2]) {
        expect((await schreiben(a.token, {...three[i], 'kennung': k[i]})).status, 403);
      }

      final b = aufruf();
      b.kontext.halten = Completer<void>();
      final open = collect(b.token, three);
      while (b.kontext.gefragt.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      b.angemeldet.ende();
      expect((await open).json, {'ausgang': 'abgebrochen'});
      expect(posts(), isEmpty);
    });

    test('a second collective approval while a dialog is open is turned away with 409', () async {
      final a = aufruf();
      a.kontext.halten = Completer<void>();
      final first = collect(a.token, three);
      while (a.kontext.gefragt.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final second = await collect(a.token, three);
      expect(second.status, 409);
      expect(second.json.keys, ['fehler']);
      // The single approval is turned away too, while the dialog is open.
      final single = await freigabe(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
      expect(single.status, 409);
      expect(a.kontext.gefragt, hasLength(1));
      a.angemeldet.ende();
      expect((await first).json, {'ausgang': 'abgebrochen'});
    });

    test('ab: "alle" and unknown values are 400 without a dialog, "keine" is passed on', () async {
      final a = aufruf();
      for (final ungueltig in ['alle', 'hoch', 12]) {
        final f = await collect(a.token, three, mehr: {'ab': ungueltig});
        expect(f.status, 400, reason: '$ungueltig');
        expect(f.json['fehler'], contains('ab'));
      }
      expect(a.kontext.gefragt, isEmpty);
      await collect(a.token, three, mehr: {'ab': 'keine'});
      expect(a.kontext.gefragt.single.ab, Bestaetigungen.keine);
    });

    test('titel and zusammenfassung are required, as in the single approval', () async {
      final a = aufruf();
      for (final fehlt in ['titel', 'zusammenfassung']) {
        final f = await anAdresse(
          adresse.adresse,
          pathCollectiveApproval,
          {'titel': 'T', 'zusammenfassung': 'Z', 'vorgaenge': three, fehlt: ' '},
          token: a.token,
        );
        expect(f.status, 400, reason: fehlt);
        expect(f.json['fehler'], contains('$fehlt fehlt'));
      }
      expect(a.kontext.gefragt, isEmpty);
    });

    test('a token is needed; another plugin without a matching Zusatzadresse fails', () async {
      final noToken = await anAdresse(
        adresse.adresse,
        pathCollectiveApproval,
        {'titel': 'T', 'zusammenfassung': 'Z', 'vorgaenge': three},
        schluessel: _schluessel,
      );
      expect(noToken.status, anyOf(401, 403));
      final other = aufruf(kurzname: 'zweites');
      final f = await anAdresse(
        adresse.adresse,
        pathCollectiveApproval,
        {'titel': 'T', 'zusammenfassung': 'Z', 'vorgaenge': three},
        token: other.token,
        schluessel: _zweiterSchluessel,
      );
      expect(f.status, 403);
      expect(f.json['fehler'], startsWith('Vorgang 1: '));
      expect(other.kontext.gefragt, isEmpty);
    });

    test('writing without an id names both ways to get one', () async {
      final a = aufruf();
      final r = await schreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
      expect(r.status, 403);
      expect(r.json['fehler'], contains(pfadZusatzFreigabe));
      expect(r.json['fehler'], contains(pathCollectiveApproval));
    });

    group('through the MCP service of the profile', () {
      late Freigaben freigaben;
      late McpDienst dienst;
      setUp(() {
        freigaben = Freigaben(protokoll);
        dienst = McpDienst(Einstellungen(), zugang, protokoll, freigaben, wurzel.path, profil: Profil.migriert(''));
      });

      List<FreigabeAnfrage> decide(bool ja) {
        final shown = <FreigabeAnfrage>[];
        freigaben.addListener(() {
          final f = freigaben.aktuell;
          if (f != null && f.offen && !shown.contains(f)) {
            shown.add(f);
            scheduleMicrotask(() => freigaben.entscheiden(ja));
          }
        });
        return shown;
      }

      test('level "mittel": one dialog with the operations, then each id writes its operation', () async {
        final shown = decide(true);
        freigaben.stufe = Bestaetigungen.mittel;
        final a = aufruf(kontext: dienst);
        final f = await collect(a.token, three);
        expect(f.status, 200);
        expect(f.json['ausgang'], 'freigegeben');
        expect(f.json.containsKey('ohneFrage'), isFalse);
        final d = shown.single;
        expect([for (final o in d.operations) o.line], ['Notiz 1 speichern', 'Notiz 2 speichern', 'Notiz 3 speichern']);
        expect(d.operations.first.address, 'POST /mod/beispiel/speichern.php?id=…');
        expect(d.vomPlugin, 'Speichert die Notizen.');
        expect(d.aufrufer, 'Plugin „Beispiel“');
        expect(d.punkte.first, 'Diese Freigabe gilt für 3 Schreibvorgänge; jeder steht mit Adresse und Feldern fest.');
        final k = ids(f);
        for (final (i, v) in three.indexed) {
          expect((await schreiben(a.token, {...v, 'kennung': k[i]})).status, 200);
        }
        expect(posts(), hasLength(3));
        expect(
          zeilen(),
          containsAllInOrder([
            'info: Freigabe angefragt: Schreiben über Zusatzadressen eines Plugins (3 Vorgänge) '
                '(Aufrufer: Plugin „Beispiel“, Frist 30 min)',
            'schreiben: Freigabe erteilt',
            'info: Plugin „Beispiel“: Sammelfreigabe zum Schreiben über Zusatzadressen (3 Vorgänge) -- erteilt',
          ]),
        );
        final protocolText = zeilen().join('\n');
        for (final secret in ['Notiz 1', 'Erika', 'Anna', ...k]) {
          expect(protocolText, isNot(contains(secret)));
        }
      });

      test('level "keine" with default "mittel": no dialog, ohneFrage, all ids bound', () async {
        final shown = decide(true);
        freigaben.stufe = Bestaetigungen.keine;
        final a = aufruf(kontext: dienst);
        final f = await collect(a.token, three);
        expect(f.json['ausgang'], 'freigegeben');
        expect(f.json['ohneFrage'], isTrue);
        expect(shown, isEmpty);
        expect(freigaben.ausgelassen, 1);
        final k = ids(f);
        expect(k, hasLength(3));
        expect((await schreiben(a.token, {...three[1], 'kennung': k[0]})).status, 403);
        for (final i in [1, 2]) {
          expect((await schreiben(a.token, {...three[i], 'kennung': k[i]})).status, 200);
        }
        expect(a.angemeldet.zusatzSchreibvorgaenge, 2);
        expect(a.angemeldet.zusatzOhneFrageSchreibvorgaenge, 2);
      });

      test('ab "keine" asks on every level', () async {
        for (final stufe in Bestaetigungen.values) {
          final shown = decide(true);
          freigaben.stufe = stufe;
          final a = aufruf(kontext: dienst);
          final f = await collect(a.token, three, mehr: {'ab': 'keine'});
          expect(f.json['ausgang'], 'freigegeben', reason: stufe.text);
          expect(f.json.containsKey('ohneFrage'), isFalse, reason: stufe.text);
          expect(shown.last.ab, Bestaetigungen.keine, reason: stufe.text);
          a.angemeldet.ende();
        }
      });

      test('declining: no id, nothing sent', () async {
        decide(false);
        final a = aufruf(kontext: dienst);
        final f = await collect(a.token, three);
        expect(f.json, {'ausgang': 'abgelehnt'});
        expect(posts(), isEmpty);
      });

      test('the test mode approves nothing without a run', () async {
        final shown = decide(false);
        final a = aufruf(kontext: dienst);
        final f = await freigaben.imTest(() => collect(a.token, three), pruefen: () async => true);
        expect(f.json, {'ausgang': 'abgelehnt'});
        expect(shown, hasLength(1));
        expect(freigaben.testfreigaben, 0);
      });
    });
  });

  group('Ablehnung ohne Dialog, bevor gefragt wird', () {
    /// Bittet um eine Freigabe für [daten] und erwartet die Ablehnung ohne
    /// Dialog, für Freigabe wie Schreiben.
    Future<Map> abgelehnt(Map<String, Object?> daten, int status, {String kurzname = 'beispiel', String? grund}) async {
      final a = aufruf(kurzname: kurzname);
      final f = await freigabe(a.token, daten, kurzname: kurzname);
      expect(f.status, status, reason: '$daten');
      expect(f.json.keys, ['fehler'], reason: '$daten');
      if (grund != null) expect(f.json['fehler'], contains(grund), reason: '$daten');
      expect(a.kontext.gefragt, isEmpty, reason: '$daten');
      a.angemeldet.ende();
      return f.json;
    }

    tearDown(() => expect(moodle.angefragt, isEmpty));

    test('gesperrte Bereiche gelten vor jeder Zusatzadresse, auch verschleiert', () async {
      for (final pfad in [
        '/admin/webservice/tokens.php',
        '/admin/webservice',
        '/ADMIN/webservice/x.php',
        '/%61dmin/webservice/x.php',
        '/admin/auth.php',
        '/admin/oauth2callback.php',
        '/admin/tool/oauth2/issuers.php',
        '/admin/tool/mfa/index.php',
        '/login/index.php',
        '/auth/x.php',
        '/webservice/x.php',
        '/user/managetoken.php',
        '/user/editadvanced.php',
      ]) {
        await abgelehnt(anfrage(pfad), 403, kurzname: 'frei', grund: 'Gesperrt für jedes Plugin');
      }
      for (final pfad in ['/mod/beispiel/../../admin/x.php', '/mod/%2e%2e/admin/x.php', '/mod/%252e%252e/admin/x.php', '/mod//x.php', r'/mod\x.php']) {
        await abgelehnt(anfrage(pfad), 400, kurzname: 'frei', grund: 'Normalform');
      }
      expect(
        zeilen(),
        contains('gesperrt: Plugin „Frei“: Gesperrt für Plugins: POST /admin/webservice/tokens.php (Bereich Web-Services im Adminbereich)'),
      );
    });

    test('keine Zusatzadresse dieses Plugins zum Schreiben: 403, auch für Schreibpfade der Positivliste', () async {
      await abgelehnt(anfrage('/mod/page/view.php?id=1'), 403, grund: 'keine Zusatzadresse dieses Plugins');
      await abgelehnt(anfrage('/course/modedit.php'), 403, grund: 'keine Zusatzadresse dieses Plugins');
      await abgelehnt(anfrage('/mod/beispiel/lesen.php?id=1'), 403, grund: 'Art „lesen“');
      expect(zeilen(), contains('gesperrt: Plugin „Beispiel“: Gesperrt: POST /mod/page/view.php?id=…'));
    });

    test('eine Zusatzadresse von Plugin „Beispiel“ gilt nicht für ein anderes Plugin', () async {
      await abgelehnt(anfrage('/mod/beispiel/speichern.php?id=7'), 403, kurzname: 'zweites');
      // Hier wirkt für das andere Plugin die Sperrliste.
      await abgelehnt(anfrage('/mod/beispiel/report.php'), 403, kurzname: 'zweites', grund: 'Gesperrt (Datenschutz)');
    });

    test('der sesskey kommt nie vom Plugin: weder als Feld noch als Parameter', () async {
      for (final felder in [
        {'sesskey': 'abc123'},
        {'SessKey': 'abc123'},
        {'sesskey[]': 'abc123'},
        {'sesskey ': 'x'},
      ]) {
        await abgelehnt(anfrage('/mod/beispiel/speichern.php?id=7', felder: felder), 400);
      }
      for (final pfad in ['/mod/beispiel/speichern.php?sesskey=abc123', '/mod/beispiel/speichern.php?sess%6Bey=abc123', '/mod/beispiel/speichern.php?sesskey%5B%5D=1']) {
        await abgelehnt(anfrage(pfad), 403, grund: 'sesskey');
      }
      expect(zeilen().join('\n'), isNot(contains('abc123')));
    });

    test('nur POST, gültige Felder, angemeldet', () async {
      for (final m in ['GET', 'PUT', 'post']) {
        await abgelehnt(anfrage('/mod/beispiel/speichern.php?id=7', methode: m), 405);
      }
      await abgelehnt({'pfad': '/mod/beispiel/speichern.php?id=7'}, 405);
      for (final felder in [
        'notiz=Hallo',
        {'notiz': 'Hallo'},
        [
          {'name': 'notiz'},
        ],
        [
          {'name': 'notiz', 'wert': 5},
        ],
        [
          {'name': '', 'wert': ''},
        ],
        [
          {'name': 'mit leer', 'wert': ''},
        ],
      ]) {
        await abgelehnt({'methode': 'POST', 'pfad': '/mod/beispiel/speichern.php?id=7', 'felder': felder}, 400);
      }
      final ohne = aufruf(z: MoodleZugang(protokoll));
      final r = await freigabe(ohne.token, anfrage('/mod/beispiel/speichern.php?id=7'));
      expect(r.status, 503);
      expect(r.json, {'fehler': NichtAngemeldet().meldung});
    });

    test('ein gesperrter Name in Pfad, Parameter- oder Feldname: 422, kein Name im Protokoll', () async {
      adresse.pruefung.namenHinzufuegen('beispiel', ['Erika Mustermann']);
      for (final daten in [
        anfrage('/mod/beispiel/datei.php/7/Erika.txt'),
        anfrage('/mod/beispiel/datei.php/7/M%75stermann.txt'),
        anfrage('/mod/beispiel/speichern.php?id=7&erika=1'),
        anfrage('/mod/beispiel/speichern.php?id=7', felder: {'mustermann': '1'}),
      ]) {
        await abgelehnt(daten, 422);
      }
      expect(zeilen().join('\n').toLowerCase(), isNot(contains('erika')));
      expect(zeilen().join('\n').toLowerCase(), isNot(contains('mustermann')));
    });
  });

  group('Senden', () {
    test('POST mit den Feldern des Plugins und dem sesskey von moocp; Antwort ohne Cookies und Kopfzeilen', () async {
      final a = aufruf();
      // Den Inhalt der Antwort gibt es nur in einem Lauf, zu dem sie passt.
      expect((await anAdresse(adresse.adresse, pfadLaufBeginnen, {'cmid': 501}, token: a.token)).status, 200);
      moodle.angefragt.clear();
      moodle.rumpfe.clear();
      final r = await freigebenUndSchreiben(
        a.token,
        anfrage('/mod/beispiel/speichern.php?id=501', felder: {'notiz': 'Hallo Welt', 'tags[]': 'a'}),
      );

      expect(r.status, 200);
      expect(r.json.keys.toSet(), {'geschrieben', 'status', 'inhaltstyp', 'pfad', 'text'});
      expect(r.json['geschrieben'], true);
      expect(r.json['status'], 200);
      expect(r.json['pfad'], '/mod/beispiel/speichern.php?id=501&gespeichert=1');
      expect(r.json['text'], '<html>Notiz: Hallo Welt</html>');
      expect(moodle.angefragt, [
        'POST /mod/beispiel/speichern.php?id=501',
        'GET /mod/beispiel/speichern.php?id=501&gespeichert=1',
      ]);
      expect(moodle.rumpfe.first, 'notiz=Hallo+Welt&tags%5B%5D=a&sesskey=abc123');
      for (final geheim in [sitzungsCookie, 'MoodleSession', 'abc123']) {
        expect(r.roh, isNot(contains(geheim)));
        expect(r.kopf.toString(), isNot(contains(geheim)));
      }
      expect(r.kopf[HttpHeaders.setCookieHeader], isNull);
      expect(a.angemeldet.zusatzSchreibvorgaenge, 1);
    });

    test('das Protokoll nennt Methode, Pfad bis zum Skriptnamen, Parameternamen und Status, nie Werte', () async {
      final a = aufruf();
      await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Geheimnis'}));
      await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/datei.php/7/blatt.txt?x=1&y=2', felder: {'inhalt': 'Text'}));

      final schreiben = [for (final z in zeilen()) if (z.contains('Zusatzadresse:')) z];
      expect(schreiben, [
        'schreiben: Plugin „Beispiel“, Zusatzadresse: POST /mod/beispiel/speichern.php?id=… → 303',
        'moodle: Plugin „Beispiel“, Zusatzadresse: GET /mod/beispiel/speichern.php?id=…&gespeichert=… → 200',
        'schreiben: Plugin „Beispiel“, Zusatzadresse: POST /mod/beispiel/datei.php?x=…&y=… → 404',
      ]);
      final alle = zeilen().join('\n');
      for (final wert in ['Geheimnis', 'Text', 'blatt.txt', 'abc123', '=7', '=1', '=2']) {
        expect(alle, isNot(contains(wert)), reason: wert);
      }
    });

    test('die Sperrliste gilt für eine Zusatzadresse dieses Plugins nicht, für die eingebauten Werkzeuge weiter', () async {
      final a = aufruf();
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/report.php'));
      expect(r.status, 200);
      expect(r.json['status'], 200);
      expect(posts(), ['POST /mod/beispiel/report.php']);

      // Positivliste und Sperrliste der App sind dieselben wie vorher.
      final bericht = moodle.basis.resolve('/mod/beispiel/report.php');
      final speichern = moodle.basis.resolve('/mod/beispiel/speichern.php?id=7');
      expect(sperrregel(bericht), isNotNull);
      expect(zugang.erlaubt('POST', speichern, [const MapEntry('notiz', 'x')]), isFalse);
      moodle.angefragt.clear();
      await expectLater(zugang.senden('/mod/beispiel/speichern.php?id=7', [const MapEntry('notiz', 'x')]), throwsA(isA<AnfrageGesperrt>()));
      await expectLater(zugang.senden('/mod/beispiel/report.php', [const MapEntry('notiz', 'x')]), throwsA(isA<AnfrageGesperrt>()));
      expect(moodle.angefragt, isEmpty);
    });

    group('Umleitungen nach dem POST', () {
      test('gefolgt wird zu einer Zusatzadresse „schreiben“ dieses Plugins und zu Lesbarem', () async {
        final a = aufruf();
        final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=12'));
        // Ohne Lauf nur bis zum Skriptnamen.
        expect(r.json['pfad'], '/question/banks.php');
        expect(r.json.containsKey('umleitungNichtGelesen'), isFalse);
        expect(moodle.angefragt, ['POST /mod/beispiel/speichern.php?id=12', 'GET /question/banks.php?courseid=12']);
      });

      test('sonst nicht; die Antwort sagt unmissverständlich, dass schon geschrieben ist', () async {
        for (final (id, grund) in [
          ('13', 'Gesperrt für jedes Plugin'),
          ('15', 'lesenden Teil'),
          ('19', 'nicht auf der Positivliste'),
          ('20', 'sesskey'),
          ('21', 'Gesperrt (Datenschutz)'),
          // Nach außerhalb der Instanz: kein Fehler 500, sondern geschrieben.
          ('22', 'außerhalb dieser Moodle-Instanz'),
        ]) {
          moodle.angefragt.clear();
          final a = aufruf();
          final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=$id'));
          expect(r.status, 200, reason: id);
          expect(r.json['geschrieben'], true, reason: id);
          expect(r.json['status'], 303, reason: id);
          expect(r.json['pfad'], '/mod/beispiel/speichern.php', reason: id);
          expect(r.json['umleitungNichtGelesen'], startsWith('Geschrieben ist schon: Der Schreibvorgang ist gesendet'), reason: id);
          expect(r.json['umleitungNichtGelesen'], contains(grund), reason: id);
          expect(moodle.angefragt, ['POST /mod/beispiel/speichern.php?id=$id'], reason: id);
          expect(a.angemeldet.zusatzSchreibvorgaenge, 1, reason: id);
        }
        expect(zeilen().join('\n'), isNot(contains('abc123')));
      });
    });

    test('abgelaufene Sitzung: Neuanmeldung durch moocp, nichts wiederholt, nicht als geschrieben gezählt', () async {
      final a = aufruf();
      final daten = anfrage('/mod/beispiel/speichern.php?id=7');
      final kennung = (await freigabe(a.token, daten)).json['kennung'];
      moodle.sitzungAbgelaufen = true;
      final r = await schreiben(a.token, {...daten, 'kennung': kennung});
      expect(r.status, 503);
      expect(r.json['fehler'], startsWith('Nicht geschrieben: Die Sitzung war abgelaufen'));
      expect(posts().where((x) => x.contains('/mod/beispiel/')), ['POST /mod/beispiel/speichern.php?id=7']);
      expect(zeilen().where((z) => z.contains('Sitzung abgelaufen -- melde neu an')), hasLength(1));
      expect(a.angemeldet.zusatzSchreibvorgaenge, 0);
      expect((await schreiben(a.token, {...daten, 'kennung': kennung})).status, 403);
    });

    test('ein Schutzdienst: als Fehler gemeldet, nicht umgangen, nicht übergeben', () async {
      final a = aufruf();
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=35'));
      expect(r.status, 502);
      expect(r.json['fehler'], startsWith(SchutzPruefung().meldung));
      expect(posts(), ['POST /mod/beispiel/speichern.php?id=35']);
      expect(
        zeilen(),
        contains('schreiben: Plugin „Beispiel“, Zusatzadresse: POST /mod/beispiel/speichern.php?id=… → 403 (Schutzdienst: Prüfung verlangt, Ray-ID r2-FRA)'),
      );
      expect(a.angemeldet.zusatzSchreibvorgaenge, 0);
    });
  });

  group('Den Inhalt der Antwort gibt es nur in einem Lauf', () {
    Future<void> laufBeginnen(String token, int cmid) async {
      final r = await anAdresse(adresse.adresse, pfadLaufBeginnen, {'cmid': cmid}, token: token);
      expect(r.status, 200, reason: '${r.json}');
      moodle.angefragt.clear();
      moodle.rumpfe.clear();
    }

    /// Geschrieben, aber ohne Inhalt: nur Status, Pfad bis zum Skriptnamen
    /// und der feste Hinweis.
    void ohneInhalt(AdresseAntwort r, {required String pfad, int status = 200}) {
      expect(r.status, 200, reason: '${r.json}');
      expect(r.json['geschrieben'], true);
      expect(r.json['status'], status);
      expect(r.json['pfad'], pfad);
      expect(r.json['hinweis'], inhaltNurImLauf);
      expect(r.json.containsKey('text'), isFalse);
      expect(r.json.containsKey('inhaltstyp'), isFalse);
      expect(r.roh, isNot(contains('Notiz:')));
    }

    test('außerhalb eines Laufs: geschrieben, aber nur Status und Pfad bis zum Skriptnamen', () async {
      final a = aufruf();
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=7', felder: {'notiz': 'Hallo'}));

      ohneInhalt(r, pfad: '/mod/beispiel/speichern.php');
      expect(posts(), ['POST /mod/beispiel/speichern.php?id=7']);
      expect(moodle.notiz, 'Hallo', reason: 'geschrieben ist trotzdem');
      expect(a.angemeldet.zusatzSchreibvorgaenge, 1);
    });

    test('im Lauf und passend zu Kurs und Aktivität: mit Inhalt', () async {
      final a = aufruf();
      await laufBeginnen(a.token, 501);
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=501', felder: {'notiz': 'Hallo'}));

      expect(r.status, 200);
      expect(r.json['pfad'], '/mod/beispiel/speichern.php?id=501&gespeichert=1');
      expect(r.json['text'], '<html>Notiz: Hallo</html>');
      expect(r.json.containsKey('hinweis'), isFalse);
    });

    test('im Lauf, aber die Adresse passt nicht zum Lauf: ohne Inhalt', () async {
      final a = aufruf();
      await laufBeginnen(a.token, 501);
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));

      ohneInhalt(r, pfad: '/mod/beispiel/speichern.php');
    });

    test('im Lauf, aber ein Formularfeld nennt einen anderen Kurs: ohne Inhalt', () async {
      final a = aufruf();
      await laufBeginnen(a.token, 501);
      final r = await freigebenUndSchreiben(
        a.token,
        anfrage('/mod/beispiel/report.php?id=501', felder: {'notiz': 'Hallo', 'data[course]': '13'}),
      );

      ohneInhalt(r, pfad: '/mod/beispiel/report.php');
    });

    test('nach dem Ende des Laufs: ohne Inhalt', () async {
      final a = aufruf();
      await laufBeginnen(a.token, 501);
      await anAdresse(adresse.adresse, pfadLaufBeenden, const {}, token: a.token);
      final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=501'));

      ohneInhalt(r, pfad: '/mod/beispiel/speichern.php');
    });
  });

  group('Lesen bleibt, wie es war', () {
    test('eine Zusatzadresse, ob „lesen“ oder „schreiben“, liest ein Plugin über /v1/moodle/lesen nicht', () async {
      final a = aufruf();
      for (final pfad in ['/mod/beispiel/lesen.php?id=1', '/mod/beispiel/speichern.php?id=7', '/mod/beispiel/report.php']) {
        final r = await anAdresse(adresse.adresse, pfadMoodleLesen, {'pfad': pfad}, token: a.token);
        expect(r.status, 403, reason: pfad);
      }
      expect(moodle.angefragt, isEmpty);
    });
  });

  group('Hilfen', () {
    test('Pfad bis zum Skriptnamen', () {
      Uri u(String s) => Uri.parse('https://m.example$s');
      expect(skriptAdresse(u('/mod/x/speichern.php')), '/mod/x/speichern.php');
      expect(skriptAdresse(u('/mod/x/speichern.php?id=5&a=b')), '/mod/x/speichern.php?id=…&a=…');
      expect(skriptAdresse(u('/pluginfile.php/5/mod_x/Erika.pdf?forcedownload=1')), '/pluginfile.php?forcedownload=…');
      expect(skriptAdresse(u('/mod/x/A.PHP/Erika')), '/mod/x/A.PHP');
      expect(skriptAdresse(u('/mod/x/ohne')), '/mod/x/ohne');
    });

    test('die Summe der Felder hängt an Namen, Werten und Reihenfolge', () {
      const a = [MapEntry('a', '1'), MapEntry('b', '2')];
      expect(felderSumme(a), felderSumme([const MapEntry('a', '1'), const MapEntry('b', '2')]));
      expect(felderSumme(a), isNot(felderSumme([const MapEntry('b', '2'), const MapEntry('a', '1')])));
      expect(felderSumme(a), isNot(felderSumme([const MapEntry('a', '12'), const MapEntry('b', '')])));
      expect(felderSumme([const MapEntry('a=1&b', '2')]), isNot(felderSumme(a)));
    });

    test('die Kennzeichnung für die KI sagt, dass moocp nichts geprüft hat, und nie „verified“', () {
      final t = zusatzKennzeichnung('Beispiel', 1);
      expect(t, contains('des Plugins „Beispiel“'));
      expect(t, contains('mit Freigabe der Lehrkraft'));
      expect(t, contains('Geprüft vom Plugin, nicht von moocp'));
      expect(t.toLowerCase(), isNot(contains('verified')));
      expect(zusatzKennzeichnung('Beispiel', 2), contains('2 Schreibvorgänge'));

      final nurOhne = zusatzKennzeichnung('Beispiel', 1, ohneFrage: 1);
      expect(nurOhne, contains('ohne Freigabe, nach der Freigabestufe der Lehrkraft'));
      expect(nurOhne, isNot(contains('mit Freigabe der Lehrkraft')));

      final gemischtOhne = zusatzKennzeichnung('Beispiel', 3, ohneFrage: 2);
      expect(
        gemischtOhne,
        contains('davon 2 ohne Freigabe nach der Freigabestufe der Lehrkraft, die übrigen mit Freigabe der Lehrkraft'),
      );

      final autoUndOhne = zusatzKennzeichnung('Beispiel', 2, automatisch: 1, ohneFrage: 1);
      expect(
        autoUndOhne,
        contains(
          'davon 1 im Debug-Testbetrieb automatisch freigegeben und 1 ohne Freigabe nach der Freigabestufe der '
          'Lehrkraft',
        ),
      );
      expect(autoUndOhne, isNot(contains('mit Freigabe der Lehrkraft')));

      final alleDrei = zusatzKennzeichnung('Beispiel', 3, automatisch: 1, ohneFrage: 1);
      expect(
        alleDrei,
        contains(
          'davon 1 im Debug-Testbetrieb automatisch freigegeben, 1 ohne Freigabe nach der Freigabestufe der '
          'Lehrkraft, die übrigen mit Freigabe der Lehrkraft',
        ),
      );
    });
  });

  // Schreiben gegen ein Moodle unter einem Basispfad (E40): Das Plugin nennt
  // den Moodle-Pfad ohne Basispfad und bekommt ihn ebenso zurück.
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      group('Moodle-Pfade an der Plugin-Grenze', () {
        setUp(() async {
          await moodle.server.close(force: true);
          moodle = PluginTestMoodle(basispfad: basispfad);
          await moodle.starten();
          zugang = await MoodleZugang.fuerTest(
            protokoll,
            Uri.parse('${moodle.basis}$basispfad'),
            benutzer: 'e.mustermann',
            passwort: 'geheim',
          );
          await zugang.sesskey();
          protokoll.leeren();
          moodle.angefragt.clear();
          moodle.rumpfe.clear();
        });

        test('ohne Lauf: geschrieben, Antwortfeld pfad ist der Skriptpfad ohne Basispfad', () async {
          final a = aufruf();
          final r = await freigebenUndSchreiben(a.token, anfrage('/mod/beispiel/speichern.php?id=7'));
          expect(r.status, 200, reason: r.roh);
          expect(r.json['geschrieben'], true);
          expect(r.json['pfad'], '/mod/beispiel/speichern.php');
          expect(r.json['hinweis'], inhaltNurImLauf);
          expect(posts(), ['POST $basispfad/mod/beispiel/speichern.php?id=7']);
        });
      });
    });
  }
}
