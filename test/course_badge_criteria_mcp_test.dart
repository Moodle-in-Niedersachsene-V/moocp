// The further criteria of course badges over MCP against the Moodle double
// (#587): course completion, other badges of the same course, manual award by
// role and how the criteria combine. Competencies stay out, and no page for
// awarding is ever opened.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/course_badge_double.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _cases(basispfad));
  }
}

void _cases(String basispfad) {
  late CourseBadgeDouble doppel;
  late SchreibPruefstand stand;

  Future<void> start([Bestaetigungen level = Bestaetigungen.mittel]) async {
    doppel = CourseBadgeDouble(basispfad: basispfad);
    doppel.aktivitaet(101, 'quiz', 'ZZ Test eins');
    doppel.completionActivities.add(101);
    doppel.badges.addAll([
      DoubleBadge(31, 'ZZ Badge', expiry: '0', criteria: ''),
      DoubleBadge(32, 'ZZ Aktiv', inactive: false, status: 'Verfügbar', criteria: ''),
      DoubleBadge(33, 'ZZ Aus', criteria: ''),
    ]);
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
    Directory(stand.workFolder).createSync(recursive: true);
    File('${stand.workFolder}/star.png').writeAsBytesSync([137, 80, 78, 71, 1, 2, 3]);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  DoubleBadge badge() => doppel.badges.first;

  Future<String> create(Map<String, Object?> more) => stand.ohneFreigabe('kursbadge_anlegen', {
        'kurs': MoodleDoppel.kurs,
        'badges': [
          {'name': 'ZZ Neu', 'beschreibung': 'Fixed description', 'bild': 'star.png', ...more},
        ],
      });

  Map<String, Object?> args(Map<String, Object?> more) =>
      {'kurs': MoodleDoppel.kurs, 'badge': 31, 'name': 'ZZ Badge', ...more};

  Future<String> change(Map<String, Object?> more) async =>
      (await stand.mitFreigabe('kursbadge_aendern', args(more), ja: true)).antwort;

  Future<String> read([int? id]) =>
      stand.ohneFreigabe('kursbadges_lesen', {'kurs': MoodleDoppel.kurs, 'badge': ?id});

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(withoutOperationNumber(answer), isNot(contains(b)), reason: 'answer');
      expect(withoutOperationNumber(log), isNot(contains(b)), reason: 'log');
    }
    expect(doppel.lesezugriffe.map((z) => z.was).where((w) => w.contains('award')), isEmpty);
  }

  const course = {'mindestbewertung': 60, 'frist': '2030-06-30', 'beschreibung': 'Kurs <fertig>'};
  const manual = {
    'rollen': ['trainer/in'],
    'verknuepfung': 'eines',
  };
  const others = {
    'badges': [32],
  };

  group('creating', () {
    test('all four criteria and the overall method, each read back', () async {
      final a = await create({
        'aktivitaetsabschluss': {'aktivitaeten': [101]},
        'kursabschluss': course,
        'andere_badges': others,
        'vergabe_von_hand': manual,
        'gesamt_verknuepfung': 'eines',
      });
      expect(a, contains('verified: true'));
      final created = doppel.badges.last;
      expect(created.activities, [101]);
      expect([created.more[4]!.grade, created.more[4]!.by], ['60', ['2030', '6', '30']]);
      expect(created.more[4]!.description, '<p>Kurs &lt;fertig&gt;</p>');
      expect([created.more[7]!.ids, created.more[7]!.agg], [[32], '1']);
      expect([created.more[2]!.ids, created.more[2]!.agg], [[3], '2']);
      expect(created.overall, '2');
      expect(doppel.overallUpdates, ['41 2']);
      expectNothingPrivate(a);
    });

    test('the approval names each criterion', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      final r = await stand.mitFreigabe('kursbadge_anlegen', {
        'kurs': MoodleDoppel.kurs,
        'badges': [
          {
            'name': 'ZZ Neu',
            'beschreibung': 'x',
            'bild': 'star.png',
            'kursabschluss': course,
            'andere_badges': others,
            'vergabe_von_hand': {'rollen': ['4']},
          },
        ],
      }, ja: true);
      final points = r.anfrage.punkte.join('\n');
      expect(points, contains('Kursabschluss: Abschluss dieses Kurses mit Mindestbewertung 60 bis 2030-06-30'));
      expect(points, contains('Andere Badges: alle der Badges: „ZZ Aktiv“'));
      expect(points, contains('Vergabe von Hand: Vergabe durch alle der Rollen: Rolle 4'));
    });

    for (final (name, argument, message) in [
      ('a badge of another course', {'badges': [99]}, 'Kein Badge dieses Kurses: 99'),
      ('a switched-off badge', {'badges': [33]}, 'nur eingeschaltete'),
    ]) {
      test('other badges: $name is refused before anything is written', () async {
        final a = await create({'andere_badges': argument});
        expect(a, contains(message));
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('the overall method needs two criteria', () async {
      final a = await create({'kursabschluss': course, 'gesamt_verknuepfung': 'eines'});
      expect(a, contains('mindestens zwei Kriterien'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('an unknown role: the badge stays without that criterion and the answer names the roles', () async {
      final a = await create({'vergabe_von_hand': {'rollen': ['Gibt es nicht']}});
      expect(a, contains('verified: false'));
      expect(a, contains('3 „Trainer/in“'));
      expect(doppel.badges.last.more, isEmpty);
    });

    test('course completion without completion tracking is not saved', () async {
      doppel.courseCompletion = false;
      final a = await create({'kursabschluss': <String, Object?>{}});
      expect(a, contains('Abschlussverfolgung'));
      expect(a, contains('verified: false'));
      expect(doppel.badges.last.more, isEmpty);
    });

    test('competencies are no criterion and their page is never opened', () async {
      final a = await create({'kompetenzen': {'kompetenzen': [5]}});
      expect(a, contains('verified: true'));
      expect(doppel.badges.last.more, isEmpty);
      expect(doppel.opened, isEmpty);
    });
  });

  group('changing', () {
    void withCourse() => badge()
      ..more[4] = DoubleCriterion(grade: '50', description: '<p>alt</p>')
      ..criteria = 'Alle abschließen: <ul><li>ZZ</li></ul>';

    test('adds other badges and a role to a badge with course completion', () async {
      withCourse();
      final a = await change({'andere_badges': others, 'vergabe_von_hand': manual, 'gesamt_verknuepfung': 'eines'});
      expect(a, contains('verified: true'));
      expect(badge().more.keys, containsAll([4, 7, 2]));
      expect(badge().overall, '2');
      expectNothingPrivate(a);
    });

    test('replaces a stored criterion as a whole: unticked roles and no grade', () async {
      badge()
        ..more[2] = DoubleCriterion(ids: [3, 4], agg: '1')
        ..more[4] = DoubleCriterion(grade: '50', by: ['2030', '1', '2'])
        ..criteria = 'x';
      final a = await change({'vergabe_von_hand': {'rollen': ['4']}, 'kursabschluss': <String, Object?>{}});
      expect(a, contains('verified: true'));
      expect(badge().more[2]!.ids, [4]);
      expect([badge().more[4]!.grade, badge().more[4]!.by], ['', null]);
    });

    test('the approval shows old and new; a description stays without a new one', () async {
      withCourse();
      final r = await stand.mitFreigabe('kursbadge_aendern', args({'kursabschluss': {'mindestbewertung': 70}}), ja: true);
      final compare = r.anfrage.vergleich.map((l) => l.text).join('\n');
      expect(compare, contains('Mindestbewertung 50, Beschreibung: „alt“'));
      expect(compare, contains('Mindestbewertung 70, Beschreibung: „alt“'));
      expect(badge().more[4]!.description, '<p>alt</p>');
    });

    test('swaps criteria: saves first, so the overall method stays', () async {
      withCourse();
      badge()
        ..more[2] = DoubleCriterion(ids: [3])
        ..overall = '2';
      final a = await change({'andere_badges': others, 'kursabschluss_entfernen': true});
      expect(a, contains('verified: true'));
      expect(badge().more.keys, [2, 7]);
      expect(badge().overall, '2');
    });

    for (final (type, name) in [(2, 'vergabe_von_hand'), (4, 'kursabschluss'), (7, 'andere_badges')]) {
      test('removes $name', () async {
        badge()
          ..more[type] = DoubleCriterion(ids: [if (type == 2) 3 else if (type == 7) 32])
          ..criteria = 'x';
        final a = await change({'${name}_entfernen': true});
        expect(a, contains('verified: true'));
        expect(badge().more, isEmpty);
      });
    }

    test('only the overall method', () async {
      withCourse();
      badge().more[2] = DoubleCriterion(ids: [3]);
      final a = await change({'gesamt_verknuepfung': 'eines'});
      expect(a, contains('verified: true'));
      expect(doppel.overallUpdates, ['31 2']);
    });

    for (final (name, more, message) in [
      ('a criterion that is not there', {'kursabschluss_entfernen': true}, 'kein Kriterium Kursabschluss'),
      ('set and remove at once', {'kursabschluss': <String, Object?>{}, 'kursabschluss_entfernen': true}, 'nicht beides'),
      ('the badge itself', {'andere_badges': {'badges': [31]}}, 'sich selbst'),
      ('a badge of another course', {'andere_badges': {'badges': [99]}}, 'Kein Badge dieses Kurses'),
      ('an overall method for one criterion', {'kursabschluss': <String, Object?>{}, 'gesamt_verknuepfung': 'alle'}, 'mindestens zwei'),
      ('an unknown role', {'vergabe_von_hand': {'rollen': ['99']}}, 'Zur Wahl stehen'),
    ]) {
      test('refuses $name and writes nothing', () async {
        final a = await stand.ohneFreigabe('kursbadge_aendern', args(more));
        expect(a, contains(message));
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('nothing is written if the criteria change while the approval is open', () async {
      withCourse();
      final r = await stand.mitFreigabe('kursbadge_aendern', args({'kursabschluss': {'mindestbewertung': 70}}),
          ja: true, waehrenddessen: () => badge().more[4]!.grade = '80');
      expect(badge().more[4]!.grade, '80');
      expect(doppel.schreibversuche, isEmpty);
      expect(r.antwort, isNot(contains('verified: true')));
    });

    test('a competency criterion made in Moodle is neither opened nor touched', () async {
      withCourse();
      badge().more[9] = DoubleCriterion();
      final a = await change({'kursabschluss': {'mindestbewertung': 70}});
      expect(a, contains('verified: true'));
      expect(doppel.opened, isNot(contains('9')));
      expect(badge().more.keys, contains(9));
    });
  });

  test('reading shows the criteria and the overall method, never awarding', () async {
    badge()
      ..more[2] = DoubleCriterion(ids: [3])
      ..more[7] = DoubleCriterion(ids: [32])
      ..overall = '2'
      ..criteria = 'x';
    final a = await read(31);
    expect(a, contains('Vergabe von Hand'));
    expect(a, contains('Trainer/in'));
    expect(a, contains('ZZ Aktiv'));
    expect(a, contains('Gesamt-Verknüpfung: eines der Kriterien'));
    expectNothingPrivate(a);
  });
}
