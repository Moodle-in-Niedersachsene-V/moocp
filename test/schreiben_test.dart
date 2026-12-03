// Der Schreibvorgang an seiner Schnittstelle (#243): welcher Fehler beim Senden
// das Objekt sperrt (E37), und was der Bericht eines Auftrags mit mehreren
// Aktionen sagt. Die Aktionen sind erfunden und werfen den Fehler selbst; Moodle
// braucht nur die Anmeldung.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreiben.dart';
import 'package:moocp/moodle/schreibvorgang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

late MoodleDoppel _doppel;
late MoodleZugang _zugang;
late Freigaben _freigaben;
late Directory _ordner;

/// Was die erfundenen Aktionen getan haben, in der Reihenfolge.
final _getan = <String>[];

/// Der erfundene Stand in Moodle; Änderungen „von Hand" setzen ihn.
var _inhalt = 'alt';

Schreibaktion _aktion(String name, {Object? beimVorbereiten, Object? beimSenden}) => Schreibaktion(name, () async {
      if (beimVorbereiten != null) throw beimVorbereiten;
      return () async {
        _getan.add(name);
        if (beimSenden != null) throw beimSenden;
      };
    });

Schreibauftrag<String> _auftrag(
  List<Schreibaktion> aktionen, {
  Namenspruefung<String> name = const OhneNamenspruefung('erfundenes Objekt'),
  Future<Rueckprobe> Function()? pruefen,
}) =>
    Schreibauftrag<String>(
      ziel: Formularziel.inhalt(7),
      name: name,
      lesen: () async => _inhalt,
      stand: (s) => {'inhalt': s},
      zielstand: (_) => {'inhalt': 'neu'},
      anfrage: (_) async => FreigabeAnfrage(titel: 'ZZ schreiben?', punkte: const [], vergleich: const []),
      aktionen: (_) => aktionen,
      pruefen: (_) => pruefen?.call() ?? Future.value(const Rueckprobe()),
      meldung: (_, wieGeplant) => wieGeplant ? 'Geschrieben.' : 'Nicht wie geplant.',
    );

/// Führt [auftrag] auf Stufe „keine" aus.
Future<Schreibergebnis> _ausfuehren(Schreibauftrag<String> auftrag) => schreibvorgang(_zugang, _freigaben, auftrag);

void main() {
  setUp(() async {
    _getan.clear();
    _inhalt = 'alt';
    _doppel = MoodleDoppel();
    await _doppel.starten();
    _ordner = Directory.systemTemp.createTempSync('schreibvorgang-');
    final protokoll = Protokoll();
    _freigaben = Freigaben(protokoll, stufe: Bestaetigungen.keine);
    _zugang = await MoodleZugang.fuerTest(protokoll, _doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort, schreibvorgaengeOrdner: '${_ordner.path}/v');
  });

  tearDown(() async {
    await _doppel.stoppen();
    _ordner.deleteSync(recursive: true);
  });

  group('Fehler beim Senden', () {
    final nichtGesendetOderAbgelehnt = <String, Object Function()>{
      'AnfrageGesperrt': () => AnfrageGesperrt('ZZ gesperrt'),
      'NichtAngemeldet': NichtAngemeldet.new,
      'FormularAbgelehnt': () => FormularAbgelehnt('ZZ abgelehnt'),
    };
    for (final MapEntry(key: art, value: fehler) in nichtGesendetOderAbgelehnt.entries) {
      test('$art: berichtet, keine Sperre', () async {
        final e = await _ausfuehren(_auftrag([_aktion('ZZ', beimSenden: fehler())]));
        expect(e.verified, isFalse);
        expect(e.text, contains('verified: false'));
        expect(e.sperrhinweis, isNull);
        expect(offeneSperren(_zugang), isEmpty);
      });
    }

    final weitergereicht = <String, Object Function()>{
      'SitzungAbgelaufen': SitzungAbgelaufen.new,
      'SchutzPruefung': SchutzPruefung.new,
    };
    for (final MapEntry(key: art, value: fehler) in weitergereicht.entries) {
      test('$art: weitergereicht, keine Sperre', () async {
        final x = fehler();
        await expectLater(_ausfuehren(_auftrag([_aktion('ZZ', beimSenden: x)])), throwsA(same(x)));
        expect(offeneSperren(_zugang), isEmpty);
      });
    }

    final unklar = <String, Object Function()>{
      'MoodleNichtErreichbar': () => MoodleNichtErreichbar('ZZ keine Antwort'),
      'sonstiger MoodleFehler': () => MoodleFehler('ZZ unbekannt'),
      'Fehler ohne MoodleFehler': () => StateError('ZZ'),
    };
    for (final MapEntry(key: art, value: fehler) in unklar.entries) {
      test('$art: Ausgang unklar, gesperrt, kein zweiter Versuch', () async {
        final auftrag = _auftrag([_aktion('ZZ', beimSenden: fehler())]);
        final e = await _ausfuehren(auftrag);
        expect(e.verified, isFalse);
        expect(e.sperrhinweis, contains('aendern_status'));
        expect(e.text, contains(e.sperrhinweis!));
        expect(offeneSperren(_zugang), hasLength(1));
        final zweite = await _ausfuehren(auftrag);
        expect(zweite.text, contains('aendern_status'));
        expect(_getan, ['ZZ']);
      });
    }
  });

  group('Mehrere Aktionen', () {
    test('alle ausgeführt: eine Zeile je Aktion, verified', () async {
      final e = await _ausfuehren(_auftrag([_aktion('ZZ eins'), _aktion('ZZ zwei')]));
      expect(e.verified, isTrue);
      expect(e.text, startsWith('Geschrieben. verified: true'));
      erwarteStatusJeAktion(e.text, [AktionsStatus.ausgefuehrt, AktionsStatus.ausgefuehrt]);
    });

    test('abgelehnt in der Mitte: zurückgelesen, Rest nicht versucht, keine Sperre', () async {
      var gelesen = false;
      final e = await _ausfuehren(_auftrag(
        [_aktion('ZZ eins'), _aktion('ZZ zwei', beimSenden: FormularAbgelehnt('ZZ nein')), _aktion('ZZ drei')],
        pruefen: () async {
          gelesen = true;
          return const Rueckprobe(abweichungen: ['ZZ fehlt'], nichtGeprueft: ['ZZ Rest']);
        },
      ));
      expect(gelesen, isTrue);
      expect(_getan, ['ZZ eins', 'ZZ zwei']);
      expect(e.text, allOf(contains('verified: false'), contains('ZZ fehlt'), contains('ZZ Rest'), contains('ZZ nein')));
      erwarteStatusJeAktion(
          e.text, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
      expect(offeneSperren(_zugang), isEmpty);
    });

    test('ohne Antwort in der Mitte: unklar, gesperrt', () async {
      final e = await _ausfuehren(_auftrag(
          [_aktion('ZZ eins'), _aktion('ZZ zwei', beimSenden: MoodleNichtErreichbar('ZZ')), _aktion('ZZ drei')]));
      erwarteStatusJeAktion(e.text, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
      expect(offeneSperren(_zugang), hasLength(1));
    });

    test('Sitzung nach der ersten Aktion abgelaufen: berichtet statt weitergereicht, keine Sperre', () async {
      final e = await _ausfuehren(_auftrag([_aktion('ZZ eins'), _aktion('ZZ zwei', beimSenden: SitzungAbgelaufen())]));
      erwarteStatusJeAktion(e.text, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(offeneSperren(_zugang), isEmpty);
    });

    test('Vorbereiten der zweiten scheitert: nichts davon gesendet, gescheitert, keine Sperre', () async {
      final e = await _ausfuehren(
          _auftrag([_aktion('ZZ eins'), _aktion('ZZ zwei', beimVorbereiten: MoodleNichtErreichbar('ZZ'))]));
      erwarteStatusJeAktion(e.text, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(offeneSperren(_zugang), isEmpty);
    });
  });

  test('Vorbereiten der ersten Aktion scheitert: weitergereicht, nichts gesendet, keine Sperre', () async {
    await expectLater(_ausfuehren(_auftrag([_aktion('ZZ', beimVorbereiten: MoodleNichtErreichbar('ZZ weg'))])),
        throwsA(isA<MoodleNichtErreichbar>()));
    expect(_getan, isEmpty);
    expect(offeneSperren(_zugang), isEmpty);
  });

  test('Abweichungen nach dem Zurücklesen: verified: false, keine Sperre', () async {
    final e = await _ausfuehren(
        _auftrag([_aktion('ZZ')], pruefen: () async => const Rueckprobe(abweichungen: ['ZZ anders'])));
    expect(e.verified, isFalse);
    expect(e.abweichungen, ['ZZ anders']);
    expect(e.text, startsWith('Nicht wie geplant. verified: false'));
    expect(offeneSperren(_zugang), isEmpty);
  });

  test('Fehler beim Zurücklesen: gesperrt, ohne Behauptung über den Stand', () async {
    final e = await _ausfuehren(_auftrag([_aktion('ZZ')], pruefen: () async => throw SitzungAbgelaufen()));
    expect(e.verified, isFalse);
    expect(e.text, isNot(contains('Geschrieben.')));
    expect(offeneSperren(_zugang), hasLength(1));
  });

  test('Stand nach der Freigabe ein anderer: Abbruch vor dem Schreiben', () async {
    _freigaben.stufe = Bestaetigungen.mittel;
    void aendern() {
      if (_freigaben.aktuell == null) return;
      _inhalt = 'von Hand';
      Future.microtask(() => _freigaben.entscheiden(true));
    }

    _freigaben.addListener(aendern);
    await expectLater(_ausfuehren(_auftrag([_aktion('ZZ')])),
        throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'meldung', contains('Seit der Freigabe'))));
    _freigaben.removeListener(aendern);
    expect(_getan, isEmpty);
    expect(offeneSperren(_zugang), isEmpty);
  });

  test('Falscher Name: Abbruch, bevor gefragt wird', () async {
    final auftrag = _auftrag([_aktion('ZZ')],
        name: NameGeprueft(genannt: 'ZZ anders', inMoodle: (_) => 'ZZ Objekt', was: 'Objekt 7'));
    await expectLater(_ausfuehren(auftrag),
        throwsA(isA<MoodleFehler>().having((x) => x.meldung, 'meldung', contains('Abgebrochen, nichts geändert'))));
    expect(_getan, isEmpty);
  });
}
