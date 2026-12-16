// Die Codeausnahme (lib/moodle/codeausnahme.dart, E43): codeSchranke bricht ohne
// Codeausnahme ab, mit ihr fragt sie die Lehrkraft -- auf jeder Stufe, einmal
// je Befundliste und Aufruf; Codeausnahme.sammeln fragt einmal für alle.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/codeausnahme.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

const _begruendung = 'Das Element braucht Vollbild für den Schaltungseditor.';
const _befunde = [
  CodeBefund(CodeRegel.codeImText, 'page.html: <script>geheim()</script>'),
  CodeBefund(CodeRegel.rahmen, 'page.html: Rahmen nicht abgeschottet', eigeneRisiken: ['allowfullscreen: Vollbild.']),
];

String _meldung(List<CodeBefund> b) => 'Abgebrochen: ${b.length} Befunde.';

/// Antwortet auf jede Codewarnung mit [antwort] und merkt sie sich.
List<Codewarnung> _antworten(Freigaben f, bool Function(int nr) antwort) {
  final gesehen = <Codewarnung>[];
  f.addListener(() {
    final a = f.aktuell;
    if (a != null && a.offen) {
      gesehen.add(a.codewarnung!);
      final nr = gesehen.length;
      Future.microtask(() => f.entscheiden(antwort(nr)));
    }
  });
  return gesehen;
}

void main() {
  test('ohne Codeausnahme bricht codeSchranke mit der Meldung und dem Hinweis ab', () async {
    await expectLater(
      Codeausnahme.angeboten(() => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>().having(
          (e) => e.meldung, 'meldung', allOf(startsWith('Abgebrochen: 2 Befunde.'), contains(codeAusnahmeHinweis)))),
    );
    await codeSchranke(const [], _meldung);
  });

  test('ohne angebotenen Parameter nennt die Meldung code_ausnahme nicht', () async {
    await expectLater(
      codeSchranke(_befunde, _meldung),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', isNot(contains('code_ausnahme')))),
    );
  });

  test('mit Codeausnahme fragt sie, und ein Ja lässt den Vorgang durch', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'aendern', f, (a) async {
      await codeSchranke(_befunde, _meldung);
      expect(a.erteilt, 1);
      expect(a.befunde, 2);
    });
    expect(gesehen, hasLength(1));
    expect(gesehen.single.werkzeug, 'aendern');
    expect(gesehen.single.befunde, _befunde);
    expect(gesehen.single.begruendung, _begruendung);
  });

  test('ein Nein bricht mit „Abgelehnt" ab', () async {
    final f = Freigaben(Protokoll());
    _antworten(f, (_) => false);
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', startsWith('Abgelehnt'))),
    );
  });

  test('die Stufe „keine" fragt trotzdem', () async {
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung));
    expect(gesehen, hasLength(1));
    expect(f.ausgelassen, 0);
  });

  test('dieselbe Befundliste fragt im selben Aufruf nur einmal, eine andere noch einmal', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'uebertragen', f, (a) async {
      await codeSchranke(_befunde, _meldung);
      await codeSchranke(List.of(_befunde), _meldung);
      expect(gesehen, hasLength(1));
      await codeSchranke(const [CodeBefund(CodeRegel.dokumentdatei, 'x.html: <script>')], _meldung);
      expect(gesehen, hasLength(2));
      expect(a.erteilt, 2);
    });
    // Ein neuer Aufruf merkt sich nichts.
    await Codeausnahme.mit(_begruendung, 'uebertragen', f, (_) => codeSchranke(_befunde, _meldung));
    expect(gesehen, hasLength(3));
  });

  test('abgelaufene Frist: „Ohne Entscheidung"', () async {
    final f = Freigaben(Protokoll(), frist: const Duration(milliseconds: 20));
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', startsWith('Ohne Entscheidung'))),
    );
  });

  test('das Protokoll nennt den Ausgang, aber weder Fundstelle noch Begründung', () async {
    final p = Protokoll();
    final f = Freigaben(p);
    _antworten(f, (nr) => nr == 1);
    await Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung));
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>()),
    );
    final text = p.eintraege.map((e) => e.text).join('\n');
    expect(text, contains('Codeausnahme erteilt: aendern: Code im Text 1, Rahmen ohne volle Abschottung 1'));
    expect(text, contains('Codeausnahme abgelehnt'));
    expect(text, isNot(contains('geheim')));
    expect(text, isNot(contains('page.html')));
    expect(text, isNot(contains('Vollbild')));
  });

  test('die Meldung nach Ablehnung und Verfallen nennt Art und Zahl, keinen Auszug', () async {
    final f = Freigaben(Protokoll());
    _antworten(f, (_) => false);
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>().having(
        (e) => e.meldung,
        'meldung',
        'Abgelehnt: Die Lehrkraft hat die Codeausnahme nicht erteilt (Code im Text 1, Rahmen ohne volle Abschottung 1). '
            'Nichts geschrieben.',
      )),
    );
    final g = Freigaben(Protokoll(), frist: const Duration(milliseconds: 20));
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', g, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<MoodleFehler>().having(
        (e) => e.meldung,
        'meldung',
        'Ohne Entscheidung: Die Codeausnahme ist nicht erteilt (Code im Text 1, Rahmen ohne volle Abschottung 1). '
            'Nichts geschrieben.',
      )),
    );
  });

  test('abgelehnt heißt abgelehnt im Aufruf: dieselbe Liste fragt nicht noch einmal', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => false);
    await Codeausnahme.mit(_begruendung, 'uebertragen', f, (a) async {
      await expectLater(codeSchranke(_befunde, _meldung), throwsA(isA<MoodleFehler>()));
      await expectLater(
        codeSchranke(List.of(_befunde), _meldung),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', startsWith('Abgelehnt'))),
      );
      expect(gesehen, hasLength(1));
      expect(a.erteilt, 0);
    });
  });

  test('derselbe Befund in zwei Ordnern (neu gelesen, anderer Name): eine Frage im Aufruf', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'aktivitaet_anlegen', f, (_) async {
      await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'cm-0/page.html: <script>x()</script>', ordner: 'cm-0')], _meldung);
      await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'cm-101/page.html: <script>x()</script>', ordner: 'cm-101')], _meldung);
      await expectLater(
        codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'cm-101/page.html: <script>y()</script>', ordner: 'cm-101')], _meldung),
        completes,
      );
    });
    expect(gesehen, hasLength(2), reason: 'der zweite Befund ist ein anderer Inhalt');
  });

  test('ohne Ordner in den Befunden bleiben verschiedene Zeilen verschieden', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'aendern', f, (_) async {
      await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'cm-0/page.html: <script>x()</script>')], _meldung);
      await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'cm-101/page.html: <script>x()</script>')], _meldung);
    });
    expect(gesehen, hasLength(2));
  });

  test('gleiche Befunde, gleiche Bindung: eine Frage; andere Bindung: eine zweite', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'uebertragen', f, (_) async {
      await codeSchranke(_befunde, _meldung, bindung: 'aaa');
      await codeSchranke(List.of(_befunde), _meldung, bindung: 'aaa');
      expect(gesehen, hasLength(1));
      await codeSchranke(_befunde, _meldung, bindung: 'bbb');
      expect(gesehen, hasLength(2));
    });
  });

  test('Abbruch an der Schranke ist ein CodeGesperrt, auch bei Ablehnung', () async {
    await expectLater(codeSchranke(_befunde, _meldung), throwsA(isA<CodeGesperrt>()));
    final f = Freigaben(Protokoll());
    _antworten(f, (_) => false);
    await expectLater(
      Codeausnahme.mit(_begruendung, 'aendern', f, (_) => codeSchranke(_befunde, _meldung)),
      throwsA(isA<CodeGesperrt>()),
    );
  });

  test('sammeln: andere Bindung ist eine neue Frage', () async {
    final f = Freigaben(Protokoll());
    final gesehen = _antworten(f, (_) => true);
    await Codeausnahme.mit(_begruendung, 'aendern', f, (_) async {
      await Codeausnahme.sammeln(() => codeSchranke(_befunde, _meldung, bindung: 'aaa'));
      await Codeausnahme.sammeln(() => codeSchranke(_befunde, _meldung, bindung: 'aaa'));
      expect(gesehen, hasLength(1));
      await Codeausnahme.sammeln(() => codeSchranke(_befunde, _meldung, bindung: 'bbb'));
      expect(gesehen, hasLength(2));
    });
  });

  group('sammeln', () {
    const mehr = [CodeBefund(CodeRegel.dokumentdatei, 'zweiter/x.html: <script>')];

    test('mehrere Schranken in einem Aufruf: eine Codewarnung mit allen Befunden, erst nach f', () async {
      final f = Freigaben(Protokoll());
      final gesehen = _antworten(f, (_) => true);
      var nachF = false;
      await Codeausnahme.mit(_begruendung, 'aendern_mehrere', f, (a) async {
        await Codeausnahme.sammeln(() async {
          await codeSchranke(_befunde, _meldung);
          await codeSchranke(mehr, _meldung);
          expect(gesehen, isEmpty, reason: 'in f wird nur vorgemerkt');
        });
        nachF = true;
        expect(gesehen, hasLength(1));
        expect(gesehen.single.anzahl, 3);
        expect(a.erteilt, 1);
        expect(a.befunde, 3);
      });
      expect(nachF, isTrue);
    });

    test('ein Nein bricht nach f ab, bevor der Aufrufer weitermacht', () async {
      final f = Freigaben(Protokoll());
      final gesehen = _antworten(f, (_) => false);
      var weiter = false;
      await expectLater(
        Codeausnahme.mit(_begruendung, 'aendern_mehrere', f, (_) async {
          await Codeausnahme.sammeln(() async {
            await codeSchranke(_befunde, _meldung);
            await codeSchranke(mehr, _meldung);
          });
          weiter = true;
        }),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', startsWith('Abgelehnt'))),
      );
      expect(weiter, isFalse);
      expect(gesehen, hasLength(1));
    });

    test('ohne Codeausnahme bricht die erste Schranke sofort ab', () async {
      var weiter = false;
      await expectLater(
        Codeausnahme.angeboten(() => Codeausnahme.sammeln(() async {
          await codeSchranke(_befunde, _meldung);
          weiter = true;
        })),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains(codeAusnahmeHinweis))),
      );
      expect(weiter, isFalse);
    });

    test('ohne Befunde fragt sammeln nicht', () async {
      final f = Freigaben(Protokoll());
      final gesehen = _antworten(f, (_) => true);
      final r = await Codeausnahme.mit(_begruendung, 'aendern_mehrere', f, (_) => Codeausnahme.sammeln(() async => 7));
      expect(r, 7);
      expect(gesehen, isEmpty);
    });
  });

  group('begruendungAus', () {
    test('nimmt Text an und fasst Leerraum zusammen', () {
      expect(begruendungAus('  Das Element  braucht\n\tVollbild, sonst nichts.  '), 'Das Element braucht Vollbild, sonst nichts.');
    });

    test('lehnt leer, zu lang und Nicht-Text ab; ein Zeichen genügt', () {
      expect(begruendungAus('x'), 'x');
      expect(() => begruendungAus(' \n\t '), throwsA(isA<MoodleFehler>()));
      expect(() => begruendungAus(''), throwsA(isA<MoodleFehler>()));
      expect(begruendungAus('x' * begruendungHoechstens), hasLength(begruendungHoechstens));
      expect(() => begruendungAus('x' * (begruendungHoechstens + 1)), throwsA(isA<MoodleFehler>()));
      expect(() => begruendungAus(null), throwsA(isA<MoodleFehler>()));
      expect(() => begruendungAus(42), throwsA(isA<MoodleFehler>()));
      expect(() => begruendungAus(['a']), throwsA(isA<MoodleFehler>()));
    });
  });
}
