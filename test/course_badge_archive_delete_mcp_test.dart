// kursbadge_archivieren and kursbadge_loeschen over MCP against the Moodle
// double (#590): approvals per level, refusals before and after the approval,
// the read-back, and awards that are never removed.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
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
    doppel.badges.addAll([
      DoubleBadge(31, 'ZZ Badge aus'),
      DoubleBadge(32, 'ZZ Badge an', status: 'Verfügbar', inactive: false),
      DoubleBadge(33, 'ZZ Badge verliehen', awarded: true),
      DoubleBadge(34, 'ZZ Badge alt', status: 'Archiviert', inactive: false),
      DoubleBadge(35, 'ZZ Badge unlesbar', recipientsUnreadable: true),
      DoubleBadge(36, 'ZZ Badge gesperrt', status: 'Nicht verfügbar, gesperrt'),
    ]);
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
  }

  Future<void> restart(Bestaetigungen level) async {
    await stand.stoppen();
    await start(level);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  Map<String, Object?> args(int badge, String name) => {'kurs': MoodleDoppel.kurs, 'badge': badge, 'name': name};

  DoubleBadge badge(int id) => doppel.badges.firstWhere((b) => b.id == id);

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(answer, isNot(contains(b)), reason: 'answer');
      expect(log, isNot(contains(b)), reason: 'log');
    }
    expect(log, isNot(contains(MoodleDoppel.sesskey)), reason: 'no values in the log');
  }

  Future<String> refused(String tool, int id, String name) async {
    final a = await stand.ohneFreigabe(tool, args(id, name));
    expect(doppel.removed, isEmpty, reason: a);
    expect(doppel.schreibversuche, isEmpty, reason: a);
    return a;
  }

  group('kursbadge_archivieren', () {
    const tool = 'kursbadge_archivieren';

    for (final (id, name) in [(31, 'ZZ Badge aus'), (32, 'ZZ Badge an'), (33, 'ZZ Badge verliehen')]) {
      test('archives $name: approval, read back, awards stay', () async {
        final awarded = badge(id).awarded;
        final r = await stand.mitFreigabe(tool, args(id, name), ja: true);
        final points = r.anfrage.punkte.join('\n');
        expect(r.anfrage.ab, Bestaetigungen.mittel);
        expect(r.anfrage.knopf, 'Archivieren');
        expect(points, contains('ZZ Testkurs'));
        expect(points, contains(name));
        expect(points, contains('Bisherige Verleihungen bleiben erhalten'));
        expect(points, contains('nicht mehr verliehen'));
        expect(points, contains('keinen Knopf zurück'));
        expect(points, contains('Kopie ohne die bisherigen Verleihungen'));
        expect(doppel.removed, ['archive $id']);
        expect(badge(id).awarded, awarded);
        expect(r.antwort, contains('archiviert'));
        expect(r.antwort, contains('verified: true'));
        expect(stand.sperren, isEmpty);
        expectNothingPrivate(r.antwort);
      });
    }

    test('an archived badge: said, nothing written', () async {
      expect(await refused(tool, 34, 'ZZ Badge alt'), contains('schon archiviert'));
    });

    test('a declined approval writes nothing', () async {
      final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: false);
      expect(r.antwort, abgelehnt);
      expect(doppel.removed, isEmpty);
    });

    test('a state that changed during the approval is not written', () async {
      final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'),
          ja: true, waehrenddessen: () => badge(31).awarded = true);
      expect(r.antwort, contains('geändert'));
      expect(doppel.removed, isEmpty);
    });

    for (final level in [Bestaetigungen.mittel, Bestaetigungen.alle]) {
      test('level ${level.name}: asks', () async {
        await restart(level);
        final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
        expect(r.antwort, contains('verified: true'));
      });
    }

    test('level keine: does not ask', () async {
      await restart(Bestaetigungen.keine);
      final a = await stand.ohneFreigabe(tool, args(31, 'ZZ Badge aus'));
      expect(a, contains('verified: true'));
      expect(doppel.removed, ['archive 31']);
      expectNothingPrivate(a);
    });

    test('an answer without effect: verified false', () async {
      doppel.schreibenOhneWirkung = true;
      final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
      expect(r.antwort, contains('verified: false'));
      expect(r.antwort, contains('Abweichend'));
    });
  });

  group('kursbadge_loeschen', () {
    const tool = 'kursbadge_loeschen';

    for (final level in Bestaetigungen.values) {
      test('level ${level.name}: asks, deletes and reads back', () async {
        await restart(level);
        final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
        final points = r.anfrage.punkte.join('\n');
        expect(r.anfrage.ab, Bestaetigungen.keine);
        expect(r.anfrage.knopf, 'Löschen');
        expect(points, contains('ZZ Testkurs'));
        expect(points, contains('ZZ Badge aus'));
        expect(points, contains('nie verliehen'));
        expect(points, contains('nicht rückgängig'));
        expect(doppel.removed, ['delete 31']);
        expect(doppel.badges.map((b) => b.id), isNot(contains(31)));
        expect(r.antwort, contains('gelöscht'));
        expect(r.antwort, contains('verified: true'));
        expect(stand.sperren, isEmpty);
        expectNothingPrivate(r.antwort);
      });
    }

    for (final (id, name, expected) in [
      (32, 'ZZ Badge an', ['eingeschaltet', 'kursbadge_schalten', 'kursbadge_archivieren']),
      (33, 'ZZ Badge verliehen', ['schon verliehen', 'kursbadge_archivieren']),
      (34, 'ZZ Badge alt', ['archiviert']),
      (35, 'ZZ Badge unlesbar', ['nicht lesbar', 'kursbadge_archivieren']),
      (36, 'ZZ Badge gesperrt', ['gesperrt', 'kursbadge_archivieren']),
    ]) {
      test('refuses $name before the approval', () async {
        await restart(Bestaetigungen.keine);
        final a = await refused(tool, id, name);
        for (final e in expected) {
          expect(a, contains(e));
        }
      });
    }

    for (final (change, apply) in <(String, void Function(DoubleBadge))>[
      ('awarded', (b) => b.awarded = true),
      ('switched on', (b) => b.inactive = false),
      ('archived', (b) {
        b.status = 'Archiviert';
        b.inactive = false;
      }),
      ('recipients unreadable', (b) => b.recipientsUnreadable = true),
    ]) {
      test('refuses after the approval: $change in the meantime', () async {
        final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'),
            ja: true, waehrenddessen: () => apply(badge(31)));
        expect(r.antwort, contains('nicht gelöscht'));
        expect(doppel.removed, isEmpty);
        expect(doppel.schreibversuche, isEmpty);
        expect(stand.sperren, isEmpty);
      });
    }

    test('a declined approval writes nothing', () async {
      final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: false);
      expect(r.antwort, abgelehnt);
      expect(doppel.removed, isEmpty);
    });

    test('an answer without effect: verified false', () async {
      doppel.schreibenOhneWirkung = true;
      final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
      expect(r.antwort, contains('verified: false'));
      expect(r.antwort, contains('Abweichend'));
    });
  });

  test('the access layer itself refuses to delete anything but a deletable badge', () async {
    final badges = {for (final b in await stand.zugang.readCourseBadges(MoodleDoppel.kurs)) b.id: b};
    for (final id in [32, 33, 34, 35, 36]) {
      await expectLater(stand.zugang.deleteCourseBadge(badges[id]!), throwsA(isA<MoodleFehler>()), reason: '$id');
    }
    expect(doppel.removed, isEmpty);
    expect(doppel.schreibversuche, isEmpty);
    expect(badges[31]!.deletable, isTrue);
  });

  for (final tool in ['kursbadge_archivieren', 'kursbadge_loeschen']) {
    group('$tool: Moodle answers with an error page', () {
      for (final status in [403, 404]) {
        test('a missing right ($status) is a refusal: nothing stored, no lock', () async {
          doppel.removalError = (status: status, code: 'moodle/nopermissions');
          final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
          expect(r.antwort, contains('fehlt das Recht'));
          expect(r.antwort, isNot(contains('unklar')));
          expect(stand.sperren, isEmpty);
        });
      }

      for (final status in [500, 503, 200]) {
        test('any other error ($status) leaves the outcome unclear and locks', () async {
          doppel.removalError = (status: status, code: 'moodle/dmlwriteexception');
          final r = await stand.mitFreigabe(tool, args(31, 'ZZ Badge aus'), ja: true);
          expect(r.antwort, contains('unklar'), reason: r.antwort);
          expect(stand.sperren, isNotEmpty);
        });
      }
    });

    group('$tool checks the badge', () {
      test('the name must be the one Moodle shows', () async {
        expect(await refused(tool, 31, 'ZZ anderer Name'), contains('ZZ Badge aus'));
      });

      test('a number that is not a badge of the course', () async {
        expect(await refused(tool, 99, 'ZZ Badge aus'), contains('kein Badge von Kurs ${MoodleDoppel.kurs}'));
      });

      test('site badges are never touched', () async {
        final a = await stand.ohneFreigabe(tool, {'kurs': 1, 'badge': 31, 'name': 'ZZ Badge aus'});
        expect(a, contains('nur in Kursen'));
        expect(doppel.removed, isEmpty);
      });
    });
  }
}
