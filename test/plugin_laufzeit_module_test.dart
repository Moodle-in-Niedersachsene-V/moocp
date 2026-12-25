// Direkte in-process Tests der drei tiefen Plugin-Laufzeitmodule
// (MoodleLeser, LaufSteuerung, ZusatzSchreiber) ohne TCP-Server:
// Einzel-/Sammelfreigabe (E45), Codeausnahme (E43), Lauf-Sperre und
// 10-Minuten-Namen-Auffrischung.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/datenschutz.dart';
import 'package:moocp/plugin/downloads.dart';
import 'package:moocp/plugin/lauf.dart';
import 'package:moocp/plugin/moodle_lesen.dart';
import 'package:moocp/plugin/moodle_schreiben.dart';
import 'package:moocp/protokoll.dart';

Antwort _antwort(String pfad, String text, {int status = 200, String inhaltstyp = 'text/html'}) =>
    Antwort(status, Uri.parse('https://moodle.schule.example$pfad'), utf8.encode(text), inhaltstyp, pfad: pfad);

String _htmlSeite(String hauptbereich, {int kurs = 12, int kontext = 900, String sesskey = 'sitzung123'}) =>
    '<!DOCTYPE html><html><head><script>M.cfg = {"wwwroot":"https://moodle.schule.example",'
    '"sesskey":"$sesskey","courseId":$kurs,"contextid":$kontext,"userId":3};</script></head><body>'
    '<nav class="navbar">Paula Musterlehrerin</nav>'
    '<div id="region-main">$hauptbereich</div>'
    '</body></html>';

String _modeditFormular(int cmid, {int kurs = 12, int kontext = 950}) => _htmlSeite(
  '<form action="/course/modedit.php" method="post">'
  '<input type="hidden" name="coursemodule" value="$cmid">'
  '<input type="hidden" name="course" value="$kurs">'
  '</form>',
  kurs: kurs,
  kontext: kontext,
);

String _teilnehmendenseite(int kurs, List<String> namen) {
  final zeilen = [
    for (final (i, n) in namen.indexed)
      '<tr><th class="cell c1"><a href="https://moodle.schule.example/user/view.php?id=${i + 10}&amp;course=$kurs">$n</a></th></tr>',
  ].join();
  return _htmlSeite(
    '<div class="initialbar firstinitial"><nav><ul class="pagination">'
    '<li class="initialbarall page-item active"><a class="page-link">Alle</a></li>'
    '</ul></nav></div>'
    '<p data-region="participant-count">${namen.length} Teilnehmer/innen gefunden</p>'
    '<table id="participants" class="generaltable"><tbody>$zeilen</tbody></table>',
    kurs: kurs,
    kontext: 800 + kurs,
  );
}

class _FakeMoodle extends MoodleZugang {
  _FakeMoodle(super.protokoll);

  final _basis = Uri.parse('https://moodle.schule.example');

  @override
  bool get anmeldungBesteht => true;

  @override
  Uri? get basis => _basis;

  @override
  String? get sesskeyBekannt => 'sitzung123';

  @override
  List<String> get lehrkraftNamen => const ['Paula Musterlehrerin'];

  Future<Antwort> Function(String pfadMitQuery)? beimLesen;
  Future<Antwort> Function(Aufrufer aufrufer, Uri uri, int? hoechstens)? beimLesenAls;
  Future<Antwort> Function(int kurs)? beimTeilnehmendeLesen;
  Future<Antwort> Function(Aufrufer aufrufer, Uri uri, Felder formular)? beimSendenAls;
  Future<int> Function(Aufrufer aufrufer, Uri uri, File ziel)? beimHerunterladenAls;

  int teilnehmendeAufrufe = 0;
  final gesendet = <({Uri uri, Felder formular})>[];

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async =>
      beimLesen!(pfadMitQuery);

  @override
  Future<Antwort> lesenAls(Aufrufer aufrufer, Uri uri, {int? hoechstens}) async {
    final regel = aufrufer.gesperrtDurch(uri);
    if (regel != null) throw AnfrageGesperrt(aufrufer.sperrmeldung(uri, regel));
    if (!aufrufer.erlaubt('GET', uri, null, null, null)) {
      throw AnfrageGesperrt(aufrufer.ablehnmeldung('GET', uri));
    }
    return beimLesenAls!(aufrufer, uri, hoechstens);
  }

  @override
  Future<Antwort> teilnehmendenseiteLesen(int kurs) async {
    teilnehmendeAufrufe++;
    return beimTeilnehmendeLesen!(kurs);
  }

  @override
  Future<String> sesskey() async => 'sitzung123';

  @override
  Future<Antwort> sendenAls(Aufrufer aufrufer, Uri uri, Felder formular, {int? hoechstens}) async {
    gesendet.add((uri: uri, formular: formular));
    return beimSendenAls!(aufrufer, uri, formular);
  }

  @override
  Uri? umleitungsziel(Antwort r) => null;

  @override
  Future<int> herunterladenAls(
    Aufrufer aufrufer,
    Uri uri,
    File ziel, {
    int maxBytes = 200 * 1024 * 1024,
    Future<void>? abbruch,
    bool groesseNoetig = true,
    bool umleitungenFolgen = false,
  }) async => beimHerunterladenAls!(aufrufer, uri, ziel);
}

class _FakeKontext implements AufrufKontext {
  _FakeKontext(this.moodle, this.arbeitsordner);

  @override
  final _FakeMoodle moodle;

  @override
  final String arbeitsordner;

  @override
  Protokoll get protokoll => moodle.protokoll;

  PluginFreigabeAusgang freigabeAusgang = PluginFreigabeAusgang.freigegeben;
  CodewarnungAusgang codeAusgang = CodewarnungAusgang.erteilt;
  int freigabeAufrufe = 0;
  int codewarnungAufrufe = 0;
  final operationsGefragt = <List<ApprovalOperation>>[];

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
    freigabeAufrufe++;
    operationsGefragt.add(operations);
    return freigabeAusgang;
  }

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async {
    codewarnungAufrufe++;
    return codeAusgang;
  }

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) => throw UnimplementedError();

  @override
  String? get testDialogantworten => null;
}

void main() {
  late Directory tmp;
  late Protokoll protokoll;
  late _FakeMoodle moodle;
  late _FakeKontext aufrufKontext;
  late Datenschutzpruefung pruefung;
  late MoodleLeser leser;

  final plugin = PluginInfo(
    kurzname: 'beispiel',
    name: 'Beispiel',
    zusatzadressen: [
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/bericht.php'), ZugriffsArt.lesen, 'Liest den Bericht.'),
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/export.php'), ZugriffsArt.lesen, 'Lädt den Export.'),
      Zusatzadresse(Adressmuster.parsen('/mod/beispiel/speichern.php'), ZugriffsArt.schreiben, 'Speichert die Notiz.'),
    ],
  );

  PluginKontext neuerKontext({KontextArt art = KontextArt.aufruf}) => PluginKontext(
    art: art,
    kurzname: plugin.kurzname,
    profil: 'standard',
    werkzeug: art == KontextArt.aufruf ? 'beispiel_aktion' : null,
    kontext: aufrufKontext,
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('moocp_plugin_modul_test_');
    protokoll = Protokoll();
    moodle = _FakeMoodle(protokoll);
    aufrufKontext = _FakeKontext(moodle, tmp.path);
    pruefung = Datenschutzpruefung();
    leser = MoodleLeser(pruefung: pruefung);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('MoodleLeser (in-process)', () {
    test('extrahiert nur den Hauptbereich, entfernt sesskey und sperrt Lehrkraftnamen', () async {
      moodle.beimLesenAls = (_, uri, _) async =>
          _antwort(uri.toString(), _htmlSeite('<p>Inhalt mit <a href="/x?sesskey=sitzung123">Link</a></p>'));
      final k = neuerKontext();
      final r = await leser.lesen(plugin, k, {'pfad': '/mod/learningmap/view.php?id=5'});
      expect(r.status, 200);
      final text = r.json['text'] as String;
      expect(text, contains('Inhalt mit'));
      expect(text, isNot(contains('Paula Musterlehrerin')));
      expect(text, isNot(contains('sitzung123')));
      expect(pruefung.trifft(plugin.kurzname, ['Paula Musterlehrerin']).name, isTrue);
    });

    test('lehnt HTML ohne Hauptbereich mit 502 und Namen im Pfad mit 422 ab', () async {
      pruefung.namenHinzufuegen(plugin.kurzname, ['Erika Mustermann']);
      final k = neuerKontext();
      final gesperrt = await leser.lesen(plugin, k, {'pfad': '/mod/learningmap/view.php?erika=1'});
      expect(gesperrt.status, 422);

      final nichtErlaubt = await leser.lesen(plugin, k, {'pfad': '/course/view.php?id=12'});
      expect(nichtErlaubt.status, 403);

      moodle.beimLesenAls = (_, uri, _) async =>
          _antwort(uri.toString(), '<html><body><p>Kein Hauptbereich</p></body></html>');
      final ohne = await leser.lesen(plugin, k, {'pfad': '/mod/learningmap/view.php?id=5'});
      expect(ohne.status, 502);
    });
  });

  group('LaufSteuerung (in-process)', () {
    test('Gleichzeitigkeits-Sperre weist zweiten Beginn während Start und aktivem Lauf mit 409 ab', () async {
      final blockiert = Completer<Antwort>();
      moodle.beimLesen = (_) => blockiert.future;
      moodle.beimTeilnehmendeLesen = (kurs) async =>
          _antwort('/user/index.php?id=$kurs', _teilnehmendenseite(kurs, ['Erika Mustermann']));
      final (downloads, _) = PluginDownloads.einrichten(basis: tmp.path, linux: false);
      final steuerung = LaufSteuerung(leser: leser, downloads: downloads);
      final k = neuerKontext();

      final erster = steuerung.beginnen(plugin, k, {'cmid': 501});
      final waehrendStart = await steuerung.beginnen(plugin, k, {'cmid': 502});
      expect(waehrendStart.status, 409);

      blockiert.complete(_antwort('/course/modedit.php?update=501', _modeditFormular(501)));
      final begonnen = await erster;
      expect(begonnen.status, 200);
      expect(begonnen.json['kurs'], 12);
      expect(steuerung.laufend?.cmid, 501);

      final waehrendAktiv = await steuerung.beginnen(plugin, k, {'cmid': 502});
      expect(waehrendAktiv.status, 409);

      // Heruntergeladene Datei wird beim Beenden des Laufs gelöscht.
      moodle.beimHerunterladenAls = (_, _, ziel) async {
        ziel.writeAsBytesSync([1, 2, 3]);
        return 3;
      };
      final dl = await steuerung.zusatzDatei(plugin, k, {'pfad': '/mod/beispiel/export.php?id=501'});
      expect(dl.status, 200);
      final datei = File(dl.json['datei'] as String);
      expect(datei.existsSync(), isTrue);

      final beendet = steuerung.beenden(plugin, k);
      expect(beendet.status, 200);
      expect(steuerung.laufend, isNull);
      expect(datei.existsSync(), isFalse);
    });

    test('10-Minuten-Namen-Auffrischung in Plugin-Sitzung lädt nach Ablauf nach und teilt paralleles Laden', () async {
      var uhr = DateTime(2026, 6, 1, 10, 0);
      var namen = ['Erika Mustermann'];
      Completer<Antwort>? halten;
      moodle.beimLesen = (_) async => _antwort('/course/modedit.php?update=501', _modeditFormular(501));
      moodle.beimTeilnehmendeLesen = (kurs) async {
        if (halten != null) return halten.future;
        return _antwort('/user/index.php?id=$kurs', _teilnehmendenseite(kurs, namen));
      };
      moodle.beimLesenAls = (_, uri, _) async => _antwort(uri.toString(), 'Bericht', inhaltstyp: 'text/plain');

      final steuerung = LaufSteuerung(leser: leser, jetzt: () => uhr);
      final sitzung = neuerKontext(art: KontextArt.sitzung);

      expect((await steuerung.beginnen(plugin, sitzung, {'cmid': 501})).status, 200);
      expect(moodle.teilnehmendeAufrufe, 1);

      // Vor Ablauf der 10 Minuten kein Nachladen.
      uhr = uhr.add(const Duration(minutes: 9, seconds: 59));
      expect((await steuerung.zusatzLesen(plugin, sitzung, {'pfad': '/mod/beispiel/bericht.php?id=501'})).status, 200);
      expect(moodle.teilnehmendeAufrufe, 1);

      // Ab 10 Minuten teilen sich zwei gleichzeitige Leseanfragen genau ein Nachladen.
      uhr = uhr.add(const Duration(seconds: 1));
      namen = ['Erika Mustermann', 'Max Neubauer'];
      halten = Completer<Antwort>();
      final r1 = steuerung.zusatzLesen(plugin, sitzung, {'pfad': '/mod/beispiel/bericht.php?id=501'});
      final r2 = steuerung.zusatzLesen(plugin, sitzung, {'pfad': '/mod/beispiel/bericht.php?id=501'});
      expect(moodle.teilnehmendeAufrufe, 2);
      halten.complete(_antwort('/user/index.php?id=12', _teilnehmendenseite(12, namen)));
      expect((await r1).status, 200);
      expect((await r2).status, 200);
      expect(pruefung.trifft(plugin.kurzname, ['Max Neubauer']).name, isTrue);

      // In einem normalen KI-Aufruf findet keine 10-Minuten-Auffrischung statt.
      halten = null;
      final aufrufSteuerung = LaufSteuerung(leser: leser, jetzt: () => uhr);
      final aufruf = neuerKontext(art: KontextArt.aufruf);
      expect((await aufrufSteuerung.beginnen(plugin, aufruf, {'cmid': 501})).status, 200);
      final vorher = moodle.teilnehmendeAufrufe;
      uhr = uhr.add(const Duration(minutes: 20));
      expect((await aufrufSteuerung.zusatzLesen(plugin, aufruf, {'pfad': '/mod/beispiel/bericht.php?id=501'})).status, 200);
      expect(moodle.teilnehmendeAufrufe, vorher);
    });
  });

  group('ZusatzSchreiber (in-process)', () {
    test('Einzelfreigabe bindet Kennung einmalig, zählt Schreibvorgänge und rollt bei Nicht-Geschrieben zurück', () async {
      moodle.beimSendenAls = (_, uri, _) async => _antwort(uri.toString(), 'ok', inhaltstyp: 'text/plain');
      final schreiber = ZusatzSchreiber(leser: leser);
      final kiAufrufSchreiber = ZusatzSchreiber(leser: leser);
      final k = neuerKontext(art: KontextArt.sitzung);

      final anfrage = <String, Object?>{
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=501',
        'felder': [
          {'name': 'notiz', 'wert': 'Hallo'},
        ],
        'titel': 'Notiz speichern',
        'zusammenfassung': 'Speichert eine Notiz.',
      };
      final freigabe = await schreiber.freigabeAnfragen(plugin, k, anfrage);
      expect(freigabe.status, 200);
      final kennung = freigabe.json['kennung'] as String;

      // Abweichende Felder werden abgewiesen und verbrauchen die Kennung.
      final falsch = await schreiber.schreiben(plugin, k, {
        'kennung': kennung,
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=501',
        'felder': [
          {'name': 'notiz', 'wert': 'Geändert'},
        ],
      });
      expect(falsch.status, 403);
      expect(moodle.gesendet, isEmpty);

      // Zweite Freigabe + erfolgreiches Schreiben zählt auf eigenem und mitbetroffenem Schreiber.
      final k2 = (await schreiber.freigabeAnfragen(plugin, k, anfrage)).json['kennung'] as String;
      final geschrieben = await schreiber.schreiben(
        plugin,
        k,
        {
          'kennung': k2,
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
        },
        mitbetroffen: () => [kiAufrufSchreiber],
      );
      expect(geschrieben.status, 200);
      expect(geschrieben.json['geschrieben'], isTrue);
      expect(schreiber.schreibvorgaenge, 1);
      expect(kiAufrufSchreiber.schreibvorgaenge, 1);

      // Bei SitzungAbgelaufen (sicher nicht geschrieben) wird der Zähler zurückgerollt.
      final k3 = (await schreiber.freigabeAnfragen(plugin, k, anfrage)).json['kennung'] as String;
      moodle.beimSendenAls = (_, _, _) => throw SitzungAbgelaufen();
      final abgelaufen = await schreiber.schreiben(
        plugin,
        k,
        {
          'kennung': k3,
          'methode': 'POST',
          'pfad': '/mod/beispiel/speichern.php?id=501',
          'felder': [
            {'name': 'notiz', 'wert': 'Hallo'},
          ],
        },
        mitbetroffen: () => [kiAufrufSchreiber],
      );
      expect(abgelaufen.status, 503);
      expect(schreiber.schreibvorgaenge, 1);
      expect(kiAufrufSchreiber.schreibvorgaenge, 1);

      // verfallen() macht offene Kennungen ungültig, behält aber die Zähler.
      final k4 = (await schreiber.freigabeAnfragen(plugin, k, anfrage)).json['kennung'] as String;
      schreiber.verfallen();
      final danach = await schreiber.schreiben(plugin, k, {
        'kennung': k4,
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=501',
        'felder': [
          {'name': 'notiz', 'wert': 'Hallo'},
        ],
      });
      expect(danach.status, 403);
      expect(schreiber.schreibvorgaenge, 1);
    });

    test('Sammelfreigabe (E45) bindet jede Kennung einzeln, nennt Vorgang N bei Fehler und erlaubt keine Codeausnahme', () async {
      moodle.beimSendenAls = (_, uri, _) async => _antwort(uri.toString(), 'ok', inhaltstyp: 'text/plain');
      final schreiber = ZusatzSchreiber(leser: leser);
      final k = neuerKontext();

      // Fehler in Vorgang 2 bricht vor dem Dialog mit „Vorgang 2:“ ab.
      final mitFehler = await schreiber.sammelfreigabeAnfragen(plugin, k, {
        'titel': 'Zwei Notizen',
        'zusammenfassung': 'Speichert zwei Notizen.',
        'vorgaenge': [
          {
            'methode': 'POST',
            'pfad': '/mod/beispiel/speichern.php?id=501',
            'felder': [
              {'name': 'notiz', 'wert': 'A'},
            ],
            'zeile': 'Notiz A',
          },
          {
            'methode': 'POST',
            'pfad': '/mod/beispiel/speichern.php?id=502',
            'felder': [
              {'name': 'notiz', 'wert': '<script>alert(1)</script>'},
            ],
            'zeile': 'Notiz B',
            'code_ausnahme': 'Soll nicht greifen',
          },
        ],
      });
      expect(mitFehler.status, 403);
      expect(mitFehler.json['fehler'], startsWith('Vorgang 2: '));
      expect(aufrufKontext.freigabeAufrufe, 0);

      // Gültige Sammelfreigabe liefert je Vorgang eine gebundene Kennung.
      final ok = await schreiber.sammelfreigabeAnfragen(plugin, k, {
        'titel': 'Zwei Notizen',
        'zusammenfassung': 'Speichert zwei Notizen.',
        'vorgaenge': [
          {
            'methode': 'POST',
            'pfad': '/mod/beispiel/speichern.php?id=501',
            'felder': [
              {'name': 'notiz', 'wert': 'A'},
            ],
            'zeile': 'Notiz A',
          },
          {
            'methode': 'POST',
            'pfad': '/mod/beispiel/speichern.php?id=502',
            'felder': [
              {'name': 'notiz', 'wert': 'B'},
            ],
            'zeile': 'Notiz B',
          },
        ],
      });
      expect(ok.status, 200);
      final kennungen = (ok.json['kennungen'] as List).cast<String>();
      expect(kennungen, hasLength(2));
      expect(aufrufKontext.operationsGefragt.single, hasLength(2));

      // Kennung 0 darf nicht für Vorgang 1 verwendet werden.
      final vertauscht = await schreiber.schreiben(plugin, k, {
        'kennung': kennungen[0],
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=502',
        'felder': [
          {'name': 'notiz', 'wert': 'B'},
        ],
      });
      expect(vertauscht.status, 403);

      // Kennung 1 funktioniert für Vorgang 1.
      final passend = await schreiber.schreiben(plugin, k, {
        'kennung': kennungen[1],
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=502',
        'felder': [
          {'name': 'notiz', 'wert': 'B'},
        ],
      });
      expect(passend.status, 200);
      expect(passend.json['geschrieben'], isTrue);
    });

    test('Codeausnahme (E43) lehnt ohne Begründung ab und fragt mit Begründung zuerst die Codewarnung', () async {
      final schreiber = ZusatzSchreiber(leser: leser);
      final k = neuerKontext();
      final basisAnfrage = <String, Object?>{
        'methode': 'POST',
        'pfad': '/mod/beispiel/speichern.php?id=501',
        'felder': [
          {'name': 'notiz', 'wert': '<script>alert(1)</script>'},
        ],
        'titel': 'Mit Skript',
        'zusammenfassung': 'Enthält ein Skript.',
      };

      // Ohne code_ausnahme: 403 ohne Dialog.
      final ohne = await schreiber.freigabeAnfragen(plugin, k, basisAnfrage);
      expect(ohne.status, 403);
      expect(aufrufKontext.codewarnungAufrufe, 0);
      expect(aufrufKontext.freigabeAufrufe, 0);

      // Mit code_ausnahme, aber Codewarnung abgelehnt: keine Freigabe gefragt.
      aufrufKontext.codeAusgang = CodewarnungAusgang.abgelehnt;
      final abgelehnt = await schreiber.freigabeAnfragen(plugin, k, {
        ...basisAnfrage,
        'code_ausnahme': 'Lehrkraft möchte ein kurzes Beispielskript einbetten.',
      });
      expect(abgelehnt.status, 200);
      expect(abgelehnt.json['ausgang'], 'abgelehnt');
      expect(abgelehnt.json.containsKey('kennung'), isFalse);
      expect(aufrufKontext.codewarnungAufrufe, 1);
      expect(aufrufKontext.freigabeAufrufe, 0);

      // Mit code_ausnahme und erteilter Codewarnung: fragt Freigabe und liefert code_ausnahme: true.
      aufrufKontext.codeAusgang = CodewarnungAusgang.erteilt;
      final erteilt = await schreiber.freigabeAnfragen(plugin, k, {
        ...basisAnfrage,
        'code_ausnahme': 'Lehrkraft möchte ein kurzes Beispielskript einbetten.',
      });
      expect(erteilt.status, 200);
      expect(erteilt.json['ausgang'], 'freigegeben');
      expect(erteilt.json['code_ausnahme'], isTrue);
      expect(erteilt.json['kennung'], isA<String>());
      expect(aufrufKontext.codewarnungAufrufe, 2);
      expect(aufrufKontext.freigabeAufrufe, 1);
    });
  });
}
