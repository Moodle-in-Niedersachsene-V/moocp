// Der Schreibvorgang an seiner Schnittstelle: welcher Fehler beim Senden
// das Objekt sperrt (E37), und was der Bericht eines Auftrags mit mehreren
// Aktionen sagt. Die Aktionen sind erfunden und werfen den Fehler selbst; Moodle
// braucht nur die Anmeldung.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeug_aufrufe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreiben.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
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

Schreibaktion _aktion(String name, {Object? beimVorbereiten, Object? beimSenden, bool teilweise = false}) {
  late final Schreibaktion aktion;
  aktion = Schreibaktion(name, () async {
    if (beimVorbereiten != null) throw beimVorbereiten;
    return () async {
      _getan.add(name);
      aktion.teilweise = teilweise;
      if (beimSenden != null) throw beimSenden;
    };
  });
  return aktion;
}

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
      'SsoSitzungAbgelaufen': SsoSitzungAbgelaufen.new,
      'SchutzPruefung': SchutzPruefung.new,
    };
    for (final MapEntry(key: art, value: fehler) in weitergereicht.entries) {
      test('$art: weitergereicht, keine Sperre', () async {
        final x = fehler();
        await expectLater(_ausfuehren(_auftrag([_aktion('ZZ', beimSenden: x)])), throwsA(same(x)));
        expect(offeneSperren(_zugang), isEmpty);
      });
    }

    test('SitzungAbgelaufen nach dem ersten Teil eines Schritts: mit Bericht weitergereicht', () async {
      late final Schreibaktion aktion;
      aktion = Schreibaktion('ZZ zweiteilig', () async => () async {
            aktion.teilweise = true;
            throw SitzungAbgelaufen();
          });
      await expectLater(_ausfuehren(_auftrag([aktion])),
          throwsA(isA<SitzungAbgelaufen>().having((x) => (x as SchreibfehlerMitBericht).bericht.verified, 'verified', isFalse)));
      expect(offeneSperren(_zugang), isEmpty);
    });

    test('SsoSitzungAbgelaufen nach dem ersten Teil eines Schritts: mit Bericht weitergereicht', () async {
      late final Schreibaktion aktion;
      aktion = Schreibaktion('ZZ zweiteilig', () async => () async {
            aktion.teilweise = true;
            throw SsoSitzungAbgelaufen();
          });
      await expectLater(_ausfuehren(_auftrag([aktion])),
          throwsA(isA<SsoSitzungAbgelaufen>().having((x) => (x as SchreibfehlerMitBericht).bericht.verified, 'verified', isFalse)));
      expect(offeneSperren(_zugang), isEmpty);
    });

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

  group('Eine Aktion aus mehreren Anfragen, die erste angekommen', () {
    test('Ablehnung der zweiten: gescheitert, zurückgelesen, keine Sperre', () async {
      var gelesen = false;
      final e = await _ausfuehren(_auftrag(
        [_aktion('ZZ', beimSenden: FormularAbgelehnt('ZZ nein'), teilweise: true)],
        pruefen: () async {
          gelesen = true;
          return const Rueckprobe(abweichungen: ['ZZ halb']);
        },
      ));
      expect(gelesen, isTrue);
      expect(e.verified, isFalse);
      expect(e.text, allOf(contains('ZZ halb'), contains('ZZ nein')));
      expect(offeneSperren(_zugang), isEmpty);
    });

    test('abgelaufene Sitzung: typisierter Fehler mit Bericht; ohne Rücklesen gesperrt', () async {
      final auftrag = _auftrag([_aktion('ZZ', beimSenden: SitzungAbgelaufen(), teilweise: true)],
          pruefen: () async => throw MoodleNichtErreichbar('ZZ Rücklesen ohne Antwort'));
      await expectLater(
          _ausfuehren(auftrag),
          throwsA(isA<SitzungAbgelaufen>().having(
              (x) => (x as SchreibfehlerMitBericht).bericht.text, 'Bericht', contains('ZZ Rücklesen ohne Antwort'))));
      expect(offeneSperren(_zugang), hasLength(1));
    });

    test('ohne Antwort auf die zweite: unklar, gesperrt', () async {
      final e = await _ausfuehren(_auftrag([_aktion('ZZ', beimSenden: MoodleNichtErreichbar('ZZ'), teilweise: true)]));
      expect(e.sperrhinweis, isNotNull);
      expect(offeneSperren(_zugang), hasLength(1));
    });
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

    for (final (fehler, typ, beimVorbereiten) in [
      (SitzungAbgelaufen(), isA<SitzungAbgelaufen>(), false),
      (SchutzPruefung(sperre: true), isA<SchutzPruefung>().having((x) => x.sperre, 'sperre', isTrue), true),
    ]) {
      test('${fehler.runtimeType} nach der ersten Aktion: typisierter Fehler mit Teilbericht', () async {
        final auftrag = _auftrag([
          _aktion('ZZ eins'),
          _aktion('ZZ zwei', beimVorbereiten: beimVorbereiten ? fehler : null, beimSenden: beimVorbereiten ? null : fehler),
          _aktion('ZZ drei'),
        ], pruefen: () async => throw MoodleNichtErreichbar('ZZ Rücklesen ohne Antwort'));
        final aufrufe = WerkzeugAufrufe(Protokoll(), _freigaben, ausfuehren: (_, _, aufruf) => aufruf());
        final server = McpServer(const Implementation(name: 'moocp', version: 'test'));
        Object? weitergereicht;
        aufrufe.registrieren(server, 'probe', titel: 'Probe', beschreibung: 'Probe', ausfuehren: (_) async {
          try {
            return (await _ausfuehren(auftrag)).text;
          } catch (x) {
            weitergereicht = x;
            rethrow;
          }
        });
        final antwort = await aufrufe.direktAufrufen(
          server,
          'probe',
          {},
          abbruch: Completer<void>().future,
          aufrufer: 'test',
        )!;
        expect(weitergereicht, typ);
        expect(antwort.isError, isTrue);
        final text = (antwort.content.single as TextContent).text;
        expect(text, allOf(contains(fehler.meldung), contains('ZZ Rücklesen ohne Antwort'), contains('verified: false')));
        erwarteStatusJeAktion(text, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
        expect(offeneSperren(_zugang), hasLength(1));
        expect(text, contains('aendern_status'));
      });

      test('${fehler.runtimeType} nach der ersten Aktion, Rücklesen gelingt: keine Sperre', () async {
        final auftrag = _auftrag([
          _aktion('ZZ eins'),
          _aktion('ZZ zwei', beimVorbereiten: beimVorbereiten ? fehler : null, beimSenden: beimVorbereiten ? null : fehler),
          _aktion('ZZ drei'),
        ], pruefen: () async => const Rueckprobe(abweichungen: ['ZZ zwei fehlt']));
        await expectLater(_ausfuehren(auftrag), throwsA(typ));
        expect(offeneSperren(_zugang), isEmpty);
      });
    }

    // Abgelaufene Sitzung schon bei Aktion 1 von mehreren (Abschnitt sichtbar
    // machen samt „ohne Link", abschnitt_anlegen, kategorie_aendern): Teilbericht,
    // nie verified; gesperrt nur, wenn eine Aktion etwas ausgeführt hat und das
    // Zurücklesen scheitert.
    for (final (name, fehler) in <(String, Object Function())>[
      ('SitzungAbgelaufen', SitzungAbgelaufen.new),
      ('SsoSitzungAbgelaufen', SsoSitzungAbgelaufen.new),
    ]) {
      test('$name bei der ersten von drei Aktionen: Teilbericht, nicht verified, keine Sperre', () async {
        final auftrag = _auftrag(
          [_aktion('ZZ eins', beimSenden: fehler()), _aktion('ZZ zwei'), _aktion('ZZ drei')],
          pruefen: () async => throw MoodleNichtErreichbar('ZZ Rücklesen ohne Antwort'),
        );
        await expectLater(
            _ausfuehren(auftrag),
            throwsA(allOf(
              isA<SchreibfehlerMitBericht>().having((x) => x.bericht.verified, 'verified', isFalse),
              isA<SchreibfehlerMitBericht>().having((x) => x.bericht.text, 'Bericht', contains('verified: false')),
              isA<SchreibfehlerMitBericht>().having((x) => x.bericht.sperrhinweis, 'sperrhinweis', isNull),
              isA<SchreibfehlerMitBericht>().having((x) => x.bericht.aktionen,
                  'aktionen', [Aktionsstatus.gescheitert, Aktionsstatus.nichtVersucht, Aktionsstatus.nichtVersucht]),
            )));
        expect(_getan, ['ZZ eins']);
        expect(offeneSperren(_zugang), isEmpty);
      });

      test('$name bei der ersten von drei Aktionen, schon teilweise angenommen: gesperrt nur ohne Rücklesen', () async {
        Schreibaktion teilweise() =>
            Schreibaktion('ZZ in Teilen', () async => () async => throw fehler())..teilweise = true;
        await expectLater(
            _ausfuehren(_auftrag([teilweise(), _aktion('ZZ zwei'), _aktion('ZZ drei')],
                pruefen: () async => const Rueckprobe(abweichungen: ['ZZ Rest fehlt']))),
            throwsA(isA<SchreibfehlerMitBericht>()
                .having((x) => x.bericht.text, 'Bericht', contains('ZZ Rest fehlt'))));
        expect(offeneSperren(_zugang), isEmpty);
        _inhalt = 'alt';
        await expectLater(
            _ausfuehren(_auftrag([teilweise(), _aktion('ZZ zwei'), _aktion('ZZ drei')],
                pruefen: () async => throw MoodleNichtErreichbar('ZZ weg'))),
            throwsA(isA<SchreibfehlerMitBericht>()
                .having((x) => x.bericht.sperrhinweis, 'sperrhinweis', isNotNull)));
        expect(offeneSperren(_zugang), hasLength(1));
      });
    }

    test('Vorbereiten der ersten von mehreren Aktionen scheitert: Rückleseprobe und Bericht ohne Vorgang', () async {
      final auftrag = _auftrag(
        [_aktion('ZZ eins', beimVorbereiten: MoodleNichtErreichbar('ZZ weg')), _aktion('ZZ zwei')],
        pruefen: () async => const Rueckprobe(abweichungen: ['ZZ alter Stand']),
      );
      final e = await _ausfuehren(auftrag);
      expect(e.verified, isFalse);
      expect(e.text, allOf(contains('ZZ weg'), contains('ZZ alter Stand')));
      erwarteStatusJeAktion(e.text, [AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
      expect(_getan, isEmpty);
      expect(Schreibdatensatz(_zugang, auftrag.ziel).lesen(), isNull);
    });

    test('einzige Aktion, schon teilweise angenommen: zurückgelesen, typisierter Fehler mit Teilbericht', () async {
      var gelesen = false;
      final auftrag = _auftrag(
        [
          Schreibaktion('ZZ in Teilen', () async => () async => throw SitzungAbgelaufen())..teilweise = true,
        ],
        pruefen: () async {
          gelesen = true;
          return const Rueckprobe(abweichungen: ['ZZ Rest fehlt']);
        },
      );
      await expectLater(
          _ausfuehren(auftrag),
          throwsA(allOf(isA<SitzungAbgelaufen>(),
              isA<SchreibfehlerMitBericht>().having((x) => x.bericht.text, 'Bericht', contains('ZZ Rest fehlt')))));
      expect(gelesen, isTrue);
      expect(offeneSperren(_zugang), isEmpty);
    });

    test('einzige Aktion, teilweise angenommen, Rücklesen ohne Antwort: gesperrt', () async {
      final auftrag = _auftrag(
        [
          Schreibaktion('ZZ in Teilen', () async => () async => throw FormularAbgelehnt('ZZ nein'))..teilweise = true,
        ],
        pruefen: () async => throw MoodleNichtErreichbar('ZZ'),
      );
      final e = await _ausfuehren(auftrag);
      expect(e.sperrhinweis, isNotNull);
      expect(offeneSperren(_zugang), hasLength(1));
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

  test('Keine Aktionen: Laufzeitfehler vor der Rückleseprobe, älterer Vorgang bleibt bestätigt', () async {
    final auftrag = _auftrag([_aktion('ZZ')]);
    expect((await _ausfuehren(auftrag)).verified, isTrue);
    final alterVorgang = Schreibdatensatz(_zugang, auftrag.ziel);
    final alteNummer = alterVorgang.id;
    var rueckgelesen = false;
    final leer = _auftrag([], pruefen: () async {
      rueckgelesen = true;
      return const Rueckprobe();
    });
    await expectLater(_ausfuehren(leer), throwsArgumentError);
    expect(rueckgelesen, isFalse);
    expect(alterVorgang.id, alteNummer);
    expect(alterVorgang.lesen()?.status, Schreibstatus.bestaetigt);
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
