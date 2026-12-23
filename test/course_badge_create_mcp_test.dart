// kursbadge_anlegen over MCP against the Moodle double (#585): one and many
// badges, image from the work folder, expiry, activity criterion, approval only
// on "alle", partial failures, unclear outcome, nothing about the issuer.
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
    doppel.aktivitaet(102, 'assign', 'ZZ Test zwei');
    doppel.completionActivities.addAll([101, 102]);
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
    Directory(stand.workFolder).createSync(recursive: true);
    File('${stand.workFolder}/star.png').writeAsBytesSync([137, 80, 78, 71, 1, 2, 3]);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  Map<String, Object?> badge(String name, [Map<String, Object?> more = const {}]) =>
      {'name': name, 'beschreibung': 'Fixed description', 'bild': 'star.png', ...more};

  Map<String, Object?> args(List<Map<String, Object?>> badges) => {'kurs': MoodleDoppel.kurs, 'badges': badges};

  Future<String> create(List<Map<String, Object?>> badges) => stand.ohneFreigabe('kursbadge_anlegen', args(badges));

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(withoutOperationNumber(answer), isNot(contains(b)), reason: 'answer');
      expect(withoutOperationNumber(log), isNot(contains(b)), reason: 'log');
    }
  }

  test('one badge: switched off, image uploaded, issuer passed through, verified', () async {
    final a = await create([badge('ZZ Badge')]);
    expect(a, contains('1 Badge verlangt, 1 davon verified.'));
    expect(a, contains('Badge „ZZ Badge“ (ID 41) angelegt, ausgeschaltet. verified: true'));
    expect(a, contains('Nicht geprüft: Bild (wird nicht zurückgelesen)'));
    expect(doppel.uploads, [(itemid: '777', name: 'badge.png', length: 7)]);
    final sent = doppel.created.single;
    expect(sent['image'], ['777']);
    expect(sent['courseid'], everyElement('12'));
    expect(sent['action'], ['new']);
    expect(sent['issuername'], ['ZZ Issuer Person']);
    expect(sent['issuercontact'], ['issuer@example.org']);
    expect(sent['issuerurl'], ['https://issuer.example']);
    expect(sent['expiry'], ['0']);
    expect(doppel.schreibversuche, ['/badges/edit.php']);
    expect(doppel.badges.single.inactive, isTrue);
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/pluginfile.php')));
    expectNothingPrivate(a);
  });

  test('many badges in one call, with expiry and activity criteria', () async {
    final a = await create([
      badge('ZZ Fest', {
        'ablauf': {'art': 'fest', 'datum': '2031-03-09'},
        'aktivitaetsabschluss': {
          'aktivitaeten': [101, 102],
          'frist': '2030-12-31',
          'beschreibung': 'Beide <Tests>',
        },
      }),
      badge('ZZ Relativ', {
        'ablauf': {'art': 'relativ', 'dauer': 2, 'einheit': 'wochen'},
        'aktivitaetsabschluss': {
          'aktivitaeten': [102],
          'verknuepfung': 'eines',
        },
      }),
      badge('ZZ Nie', {'ablauf': {'art': 'nie'}}),
    ]);
    expect(a, contains('3 Badges verlangt, 3 davon verified.'));
    expect(a, contains('Aktion 2: ausgeführt – Kriterium Aktivitätsabschluss für „ZZ Fest“ speichern'));
    final [fixed, relative, never] = doppel.badges;
    expect([fixed.expiry, fixed.year, fixed.month, fixed.day], ['1', '2031', '3', '9']);
    expect(fixed.activities, [101, 102]);
    expect(fixed.aggregation, '1');
    expect(fixed.by, ['2030', '12', '31']);
    expect(fixed.criterionDescription, '<p>Beide &lt;Tests&gt;</p>');
    expect([relative.expiry, relative.number, relative.unit], ['2', '2', '604800']);
    expect(relative.activities, [102]);
    expect(relative.aggregation, '2');
    expect(relative.by, isNull);
    expect(never.activities, isNull);
    expectNothingPrivate(a);
  });

  test('a relative expiry that Moodle shows in a larger unit is still verified', () async {
    final a = await create([
      badge('ZZ Wochen', {'ablauf': {'art': 'relativ', 'dauer': 14, 'einheit': 'tage'}}),
    ]);
    expect([doppel.badges.single.number, doppel.badges.single.unit], ['2', '604800']);
    expect(a, contains('verified: true'));
  });

  test('the form shown again without a field error is unclear, not a refusal', () async {
    doppel.silentNames.add('ZZ Still');
    final a = await create([badge('ZZ Still'), badge('ZZ Zwei')]);
    expect(a, contains('Ausgang unklar'));
    expect(a, contains('Badge 2 von 2 „ZZ Zwei“: nicht versucht.'));
    expect(stand.sperren, hasLength(1));
  });

  test('a refused badge and a criterion without completion: each badge named, the rest goes on', () async {
    doppel.aktivitaet(103, 'page', 'ZZ Seite');
    doppel.rejectedNames.add('ZZ Nein');
    final a = await create([
      badge('ZZ Eins'),
      badge('ZZ Nein'),
      badge('ZZ Ohne', {'aktivitaetsabschluss': {'aktivitaeten': [103]}}),
      badge('ZZ Vier'),
    ]);
    expect(a, contains('4 Badges verlangt, 2 davon verified.'));
    expect(a, contains('Badge 2 von 4 „ZZ Nein“:'));
    expect(a, contains('Moodle hat den Badge nicht angenommen'));
    expect(a, contains('name: ZZ Name abgelehnt'));
    expect(a, contains('Badge 3 von 4 „ZZ Ohne“ (ID 42):'));
    expect(a, contains('(ID 42) angelegt, ausgeschaltet, aber nicht wie verlangt. verified: false'));
    expect(a, contains('Abschlussverfolgung'));
    expect(a, contains('Kriterium Aktivitätsabschluss fehlt'));
    expect(a, contains('Badge 4 von 4 „ZZ Vier“ (ID 43):'));
    expect(doppel.badges.map((b) => b.name), ['ZZ Eins', 'ZZ Ohne', 'ZZ Vier']);
    expect(stand.sperren, isEmpty);
    expectNothingPrivate(a);
  });

  test('unclear outcome: locked, nothing further is created', () async {
    doppel.ohneAntwortAb = 1;
    final a = await create([badge('ZZ Eins'), badge('ZZ Zwei')]);
    expect(a, contains('Ausgang unklar'));
    expect(a, contains('Badge 2 von 2 „ZZ Zwei“: nicht versucht.'));
    expect(doppel.schreibversuche, hasLength(1));
    expect(stand.sperren, hasLength(1));
    doppel.ohneAntwortAb = null;
    expect(await create([badge('ZZ Drei')]), contains('Nicht erneut schreiben'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('a new badge that a saved filter hides is reported as created, and nothing more is created', () async {
    doppel.filteredOut = {'ZZ Eins'};
    final a = await create([
      badge('ZZ Eins', {'aktivitaetsabschluss': {'aktivitaeten': [101]}}),
      badge('ZZ Zwei'),
    ]);
    expect(a, contains('Badge „ZZ Eins“ angelegt (ID 41), aber in der Übersicht nicht auffindbar'));
    expect(a, contains('Filter auf der Badge-Liste aktiv'));
    expect(a, contains('Badge 2 von 2 „ZZ Zwei“: nicht versucht.'));
    expect(a, isNot(contains('nicht angelegt')));
    expect(doppel.badges.map((b) => b.name), ['ZZ Eins']);
  });

  test('Moodle reports success but saves nothing: not verified', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await create([badge('ZZ Badge')]);
    expect(a, contains('verified: false'));
    // Moodle named an id, so the badge is not claimed to be missing (it may only be hidden).
    expect(a, contains('in der Übersicht nicht auffindbar'));
  });

  group('refused before anything is written', () {
    for (final (name, change, text) in <(String, Map<String, Object?>, String)>[
      ('image outside the work folder', {'bild': '../star.png'}, 'im Arbeitsordner'),
      ('image with an absolute path elsewhere', {'bild': '/etc/hostname'}, 'im Arbeitsordner'),
      ('missing image', {'bild': 'nothing.png'}, 'gibt es nicht'),
      ('description with HTML', {'beschreibung': '<b>x</b>'}, 'ohne HTML'),
      ('expiry in the past', {'ablauf': {'art': 'fest', 'datum': '2000-01-01'}}, 'Zukunft'),
      ('impossible date', {'ablauf': {'art': 'fest', 'datum': '2031-02-30'}}, 'JJJJ-MM-TT'),
      ('relative without a number', {'ablauf': {'art': 'relativ'}}, 'dauer'),
      ('unknown activity', {'aktivitaetsabschluss': {'aktivitaeten': [999]}}, 'Nicht in Kurs 12'),
    ]) {
      test(name, () async {
        final a = await create([badge('ZZ Gut'), {...badge('ZZ Schlecht'), ...change}]);
        expect(a, contains(text));
        expect(doppel.schreibversuche, isEmpty);
        expect(doppel.uploads, isEmpty);
      });
    }

    test('image too large', () async {
      File('${stand.workFolder}/big.png').writeAsBytesSync(List.filled(256 * 1024 + 1, 0));
      expect(await create([badge('ZZ', {'bild': 'big.png'})]), contains('256 KB'));
      expect(doppel.uploads, isEmpty);
    });

    test('the front page course', () async {
      final a = await stand.ohneFreigabe('kursbadge_anlegen', {'kurs': 1, 'badges': [badge('ZZ')]});
      expect(a, contains('Website-Badges'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('badges switched off', () async {
      doppel.errorCode = 'badges/coursebadgesdisabled';
      expect(await create([badge('ZZ')]), contains('Badges für Kurse sind auf dieser Instanz abgeschaltet'));
      expect(doppel.uploads, isEmpty);
    });
  });

  group('approval', () {
    for (final level in [Bestaetigungen.mittel, Bestaetigungen.keine]) {
      test('${level.name}: no dialog', () async {
        await stand.stoppen();
        await start(level);
        expect(await create([badge('ZZ')]), contains('verified: true'));
      });
    }

    test('alle: one dialog for the whole call', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      final r = await stand.mitFreigabe(
          'kursbadge_anlegen',
          args([
            badge('ZZ Eins', {'aktivitaetsabschluss': {'aktivitaeten': [101]}}),
            badge('ZZ Zwei'),
          ]),
          ja: true);
      final points = r.anfrage.punkte.join('\n');
      expect(points, contains('ZZ Eins'));
      expect(points, contains('ZZ Zwei'));
      expect(points, contains('„ZZ Test eins“'));
      expect(points, contains('ausgeschaltet'));
      for (final b in bait) {
        expect(points, isNot(contains(b)));
      }
      expect(r.antwort, contains('2 davon verified'));
    });

    test('alle: a relative expiry in singular and plural', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      Map<String, Object?> relative(String name, int number, String unit) =>
          badge(name, {'ablauf': {'art': 'relativ', 'dauer': number, 'einheit': unit}});
      final r = await stand.mitFreigabe(
          'kursbadge_anlegen', args([relative('ZZ Eins', 1, 'tage'), relative('ZZ Zwei', 2, 'wochen')]),
          ja: false);
      final points = r.anfrage.punkte.join('\n');
      expect(points, contains('läuft 1 Tag nach der Verleihung ab'));
      expect(points, contains('läuft 2 Wochen nach der Verleihung ab'));
    });

    test('alle, refused: nothing written', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      final r = await stand.mitFreigabe('kursbadge_anlegen', args([badge('ZZ')]), ja: false);
      expect(r.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.uploads, isEmpty);
    });
  });
}
