// filter_setzen und kurs_filter (mit cmid) über MCP gegen das Moodle-Doppel
// (#211): lesen, setzen, Freigabe, Rückleseprobe und die Abbrüche vor dem
// Schreiben.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/filter_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _speichern = '/filter/manage.php';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late FilterDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = FilterDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> eintraege(List<Map<String, Object?>> e) => {'kurs': MoodleDoppel.kurs, 'eintraege': e};
  Map<String, Object?> seite(String filter, String zustand) =>
      {'cmid': seiteCmid, 'name': seiteName, 'filter': filter, 'zustand': zustand};
  Map<String, Object?> kurs(String filter, String zustand) => {'filter': filter, 'zustand': zustand};

  group('kurs_filter', () {
    test('Kurs: wie bisher, mit Formelbefund', () async {
      final a = await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs});
      expect(a, contains('Textfilter in Kurs ${MoodleDoppel.kurs}'));
      expect(a, contains('Glossar [glossary]: aus (Standard)'));
      expect(a, contains('Formeln: JA'));
    });

    test('Aktivität: liest den Kontext der Aktivität, nicht den des Kurses', () async {
      doppel.werte[kursKontext]!['glossary'] = 1;
      doppel.werte[seiteKontext]!['glossary'] = -1;
      final a = await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      expect(a, contains('Textfilter in Aktivität $seiteCmid'));
      expect(a, contains('Glossar [glossary]: aus\n'));
      expect(a, contains('Formeln: JA, MathJax ist in diesem Kurs an'));
      expect(a, contains('Formeln in dieser Aktivität: JA'));
    });

    test('Aktivität: MathJax nur dort aus', () async {
      doppel.werte[seiteKontext]!['mathjaxloader'] = -1;
      final a = await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      expect(a, contains('Formeln: JA'));
      expect(a, contains('Formeln in dieser Aktivität: NEIN, MathJax ist in dieser Aktivität aus'));
    });

    test('Aktivität, die es im Kurs nicht gibt', () async {
      final a = await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs, 'cmid': 999});
      expect(a, contains('cmid 999 gibt es in Kurs'));
    });

    test('Abgeschalteter Filter fehlt und die Antwort sagt, wer ihn einschaltet', () async {
      doppel.abgeschaltet.add('glossary');
      final a = await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs});
      expect(a, isNot(contains('[glossary]')));
      expect(a, contains('Administrator'));
    });
  });

  group('filter_setzen', () {
    test('Aktivität: Freigabe nennt alt und neu, geschrieben, zurückgelesen, verified', () async {
      final a = await stand.mitFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]), ja: true);
      expect(a.anfrage.titel, 'Textfilter ändern?');
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.anfrage.vergleich.map((z) => z.text), [contains('Glossar: Standard (aus)'), contains('Glossar: an')]);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, [_speichern]);
      expect(doppel.werte[seiteKontext]!['glossary'], 1);
      expect(doppel.werte[kursKontext]!['glossary'], isNull);
      expect(stand.sperren, isEmpty);
    });

    test('Kurs und Aktivität in einem Aufruf: eine Freigabe, zwei Schreibschritte', () async {
      final a = await stand.mitFreigabe(
        'filter_setzen',
        eintraege([kurs('glossary', 'an'), seite('mathjaxloader', 'aus')]),
        ja: true,
      );
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, [_speichern, _speichern]);
      expect(doppel.werte[kursKontext]!['glossary'], 1);
      expect(doppel.werte[seiteKontext]!['mathjaxloader'], -1);
      // Die Aktivität übernimmt vom Kurs, was sie nicht selbst setzt.
      expect(doppel.wirksam(seiteKontext, 'glossary'), isTrue);
    });

    test('standard gibt die Entscheidung an den Kurs zurück', () async {
      doppel.werte[seiteKontext]!['glossary'] = -1;
      final a = await stand.mitFreigabe('filter_setzen', eintraege([seite('glossary', 'standard')]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.werte[seiteKontext]!['glossary'], 0);
    });

    test('Abgelehnte Freigabe: nichts geschrieben', () async {
      final a = await stand.mitFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]), ja: false);
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Schon so gesetzt: keine Freigabe, nichts geschrieben', () async {
      final antwort = await stand.ohneFreigabe('filter_setzen', eintraege([seite('glossary', 'standard')]));
      expect(antwort, startsWith('Nichts geändert'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Stufe „keine": ohne Freigabe geschrieben, die Antwort sagt es', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]));
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe ausgeführt'));
    });

    test('Eine selbst verborgen angelegte Aktivität fragt erst auf „alle"', () async {
      doppel.aktivitaet(seiteCmid, 'page', seiteName, sichtbar: false);
      stand.zugang.selbstAngelegt.add(seiteCmid);
      stand.freigaben.stufe = Bestaetigungen.mittel;
      final antwort = await stand.ohneFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]));
      expect(antwort, contains('verified: true'));
      expect(doppel.werte[seiteKontext]!['glossary'], 1);
    });

    test('Moodle meldet Erfolg ohne Wirkung: verified false mit der Abweichung', () async {
      doppel.ohneWirkung.add(seiteKontext);
      final a = await stand.mitFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Glossar'));
      expect(a.antwort, contains('gewünscht an'));
    });

    test('Abweichender Kontext wird einzeln gemeldet, der andere läuft weiter', () async {
      doppel.ohneWirkung.add(kursKontext);
      final a = await stand.mitFreigabe(
        'filter_setzen',
        eintraege([kurs('glossary', 'an'), seite('mathjaxloader', 'aus')]),
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('verified: true'));
      expect(a.antwort, contains('Gesamt: 1 von 2'));
      expect(doppel.werte[seiteKontext]!['mathjaxloader'], -1);
    });

    test('Abgelehnter Kontext: der andere wird trotzdem versucht', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'filter_setzen',
        eintraege([kurs('glossary', 'an'), seite('mathjaxloader', 'aus')]),
        ja: true,
      );
      expect(doppel.schreibversuche, [_speichern, _speichern]);
      expect(a.antwort, contains('Gesamt: 0 von 2'));
      expect(stand.sperren, isEmpty);
    });

    test('HTTP 500 beim Speichern: Ausgang unklar, Sperre, die übrigen nicht versucht', () async {
      doppel.ablehnenAb = 1;
      doppel.ablehnenSeitenStatus = 500;
      final a = await stand.mitFreigabe(
        'filter_setzen',
        eintraege([kurs('glossary', 'an'), seite('mathjaxloader', 'aus')]),
        ja: true,
      );
      expect(doppel.schreibversuche, [_speichern]);
      expect(a.antwort, contains('HTTP 500'));
      expect(a.antwort, contains('nicht versucht'));
      expect(a.antwort, contains('Gesamt: 0 von 2'));
      expect(stand.sperren, hasLength(1));
    });

    test('Kontextnummer, die nicht zum Kurs gehört: die Positivliste sperrt das Schreiben', () async {
      await stand.ohneFreigabe('kurs_filter', {'kurs': MoodleDoppel.kurs, 'cmid': seiteCmid});
      await expectLater(
        stand.zugang.senden('/filter/manage.php', [
          const MapEntry('contextid', '1'),
          const MapEntry('sesskey', MoodleDoppel.sesskey),
          const MapEntry('glossary', '1'),
          const MapEntry('savechanges', '1'),
        ]),
        throwsA(isA<AnfrageGesperrt>()),
      );
      expect(doppel.schreibversuche, isEmpty);
    });

    group('Abbruch vor dem Schreiben', () {
      Future<void> abbruch(Map<String, Object?> args, String text) async {
        final antwort = await stand.ohneFreigabe('filter_setzen', args);
        expect(antwort, contains(text));
        expect(doppel.schreibversuche, isEmpty);
        expect(stand.sperren, isEmpty);
      }

      test('Filter, den die Website abgeschaltet hat', () async {
        doppel.abgeschaltet.add('glossary');
        await abbruch(eintraege([seite('glossary', 'an')]), 'Administrator');
      });

      test('unbekannter Filter', () => abbruch(eintraege([seite('gibtesnicht', 'an')]), 'wird in'));

      test('falscher Name der Aktivität', () async {
        await abbruch(
          eintraege([
            {'cmid': seiteCmid, 'name': 'ZZ Anderer Name', 'filter': 'glossary', 'zustand': 'an'}
          ]),
          'heißt in Moodle',
        );
      });

      test('Name der Aktivität fehlt', () async {
        await abbruch(
          eintraege([
            {'cmid': seiteCmid, 'filter': 'glossary', 'zustand': 'an'}
          ]),
          'fehlt der Name',
        );
      });

      test('ungültiger Zustand', () => abbruch(eintraege([seite('glossary', 'vielleicht')]), 'an, aus oder standard'));

      test('derselbe Filter zweimal', () async {
        await abbruch(eintraege([seite('glossary', 'an'), seite('glossary', 'aus')]), 'mehrfach');
      });

      test('Aktivität aus einem anderen Kurs', () => abbruch(
            eintraege([
              {'cmid': 999, 'name': 'ZZ X', 'filter': 'glossary', 'zustand': 'an'}
            ]),
            'gibt es in Kurs',
          ));
    });

    test('Stand während der Freigabe geändert: Abbruch ohne Schreiben', () async {
      final a = await stand.mitFreigabe(
        'filter_setzen',
        eintraege([seite('glossary', 'an')]),
        ja: true,
        waehrenddessen: () => doppel.werte[seiteKontext]!['mathjaxloader'] = -1,
      );
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, contains('Seit der Freigabe'));
    });

    test('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe('filter_setzen', eintraege([seite('glossary', 'an')]), ja: true);
      expect(doppel.schreibversuche, [_speichern]);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    });
  });
}
