// notenstufen_lesen and notenstufen_setzen over MCP against the Moodle double
// (#568): read, set, return to the site default, confirmation, read-back and
// the refusals before writing.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/letter_steps_double.dart';
import 'hilfen/schreib_pruefstand.dart';

const _speichern = '$letterPath?id=$letterContext&edit=1';
const _neu = [
  {'stufe': 'sehr gut', 'ab': 92},
  {'stufe': 'gut', 'ab': 81.5},
  {'stufe': 'ungenügend', 'ab': 0},
];

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late LetterStepsDouble doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = LetterStepsDouble(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> setzen({List<Map<String, Object?>>? stufen, bool? standard}) =>
      {'kurs': MoodleDoppel.kurs, 'stufen': ?stufen, 'standard': ?standard};

  group('notenstufen_lesen', () {
    test('site default, highest first', () async {
      final a = await stand.ohneFreigabe('notenstufen_lesen', {'kurs': MoodleDoppel.kurs});
      expect(a, contains('Standard der Website'));
      expect(a, contains('A: ab 90 %\n  B: ab 50 %\n  F: ab 0 %'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('own steps of the course', () async {
      doppel.eigene.addAll({75.5: 'bestanden', 0.0: 'offen'});
      final a = await stand.ohneFreigabe('notenstufen_lesen', {'kurs': MoodleDoppel.kurs});
      expect(a, contains('eigene Stufen des Kurses'));
      expect(a, contains('bestanden: ab 75,5 %\n  offen: ab 0 %'));
    });
  });

  group('notenstufen_setzen', () {
    test('confirmation shows old and new, written, read back, verified', () async {
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu), ja: true);
      expect(a.anfrage.titel, 'Notenstufen ändern?');
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      final zeilen = a.anfrage.vergleich.map((z) => z.text).join('\n');
      expect(zeilen, contains('A: ab 90 %'));
      expect(zeilen, contains('sehr gut: ab 92 %'));
      expect(a.anfrage.punkte.join('\n'), contains('Darstellung'));
      expect(a.antwort, contains('verified: true'));
      expect(doppel.schreibversuche, [_speichern]);
      expect(doppel.eigene, {92.0: 'sehr gut', 81.5: 'gut', 0.0: 'ungenügend'});
      expect(doppel.gesendet['gradeentrycount'], ['3']);
      expect(doppel.gesendet.keys, isNot(contains('gradeentryadd')));
      expect(stand.sperren, isEmpty);
    });

    test('more steps than the form offered: all of them are sent', () async {
      final viele = [for (var i = 0; i < 6; i++) <String, Object?>{'stufe': 'Stufe $i', 'ab': i * 10}];
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: viele), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.eigene, hasLength(6));
    });

    test('standard removes the own steps', () async {
      doppel.eigene.addAll({60.0: 'bestanden'});
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(standard: true), ja: true);
      expect(a.anfrage.punkte.join('\n'), contains('Standard der Website'));
      expect(a.antwort, contains('verified: true'));
      expect(doppel.gesendet.keys, isNot(contains('override')));
      expect(doppel.eigene, isEmpty);
    });

    test('already as wanted: no confirmation, nothing written', () async {
      final a = await stand.ohneFreigabe('notenstufen_setzen', setzen(standard: true));
      expect(a, startsWith('Nichts geändert'));
      doppel.eigene.addAll({92.0: 'sehr gut', 81.5: 'gut', 0.0: 'ungenügend'});
      final b = await stand.ohneFreigabe('notenstufen_setzen', setzen(stufen: _neu));
      expect(b, startsWith('Nichts geändert'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('declined: nothing written', () async {
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu), ja: false);
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('level „keine": written without confirmation, the answer says so', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final a = await stand.ohneFreigabe('notenstufen_setzen', setzen(stufen: _neu));
      expect(a, contains('verified: true'));
      expect(a, contains('Ohne Freigabe ausgeführt'));
    });

    test('changed while the confirmation is open: nothing written', () async {
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu),
          ja: true, waehrenddessen: () => doppel.eigene.addAll({60.0: 'bestanden'}));
      expect(a.antwort, contains('Seit der Freigabe'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Moodle reports success without effect: verified false', () async {
      doppel.ohneWirkung = true;
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Abweichend'));
    });

    for (final (fall, status) in [('form shown again', 200), ('refused by a filter', 403)]) {
      test('$fall: rejected, no lock', () async {
        doppel.ablehnenAb = 1;
        doppel.ablehnenSeitenStatus = status;
        final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu), ja: true);
        expect(a.antwort, contains('nicht angenommen'));
        expect(stand.sperren, isEmpty);
      });
    }

    test('signing out forgets the course contexts', () async {
      await stand.ohneFreigabe('notenstufen_lesen', {'kurs': MoodleDoppel.kurs});
      expect(stand.zugang.letterContexts, {letterContext});
      stand.zugang.abmelden();
      expect(stand.zugang.letterContexts, isEmpty);
    });

    test('HTTP 500: outcome unclear, locked', () async {
      doppel.ablehnenAb = 1;
      doppel.ablehnenSeitenStatus = 500;
      final a = await stand.mitFreigabe('notenstufen_setzen', setzen(stufen: _neu), ja: true);
      expect(a.antwort, contains('HTTP 500'));
      expect(stand.sperren, hasLength(1));
    });

    for (final (fall, args, text) in [
      ('neither steps nor standard', setzen(), 'stufen oder standard'),
      ('both', setzen(stufen: _neu, standard: true), 'stufen oder standard'),
      ('empty list', setzen(stufen: const []), 'stufen oder standard'),
      ('boundary above 100', setzen(stufen: const [{'stufe': 'A', 'ab': 101}]), '0 bis 100'),
      ('boundary below 0', setzen(stufen: const [{'stufe': 'A', 'ab': -1}]), '0 bis 100'),
      ('same boundary twice', setzen(stufen: const [{'stufe': 'A', 'ab': 50}, {'stufe': 'B', 'ab': 50}]), 'doppelt'),
      ('empty name', setzen(stufen: const [{'stufe': ' ', 'ab': 50}]), 'stufe'),
    ]) {
      test('refused before reading: $fall', () async {
        final a = await stand.ohneFreigabe('notenstufen_setzen', args);
        expect(a, contains(text));
        expect(doppel.schreibversuche, isEmpty);
      });
    }
  });
}
