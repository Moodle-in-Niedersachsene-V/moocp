// kursbadge_schalten over MCP against the Moodle double (#589): switching a
// course badge on and off, the approval with its consequences, the refusals
// before the approval and the number of awards that never leaves the app.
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
    doppel.badges.addAll([
      DoubleBadge(31, 'ZZ Badge aus'),
      DoubleBadge(32, 'ZZ Badge an', status: 'Verfügbar', inactive: false),
      DoubleBadge(33, 'ZZ Badge leer', criteria: ''),
      DoubleBadge(34, 'ZZ Badge alt', status: 'Archiviert', inactive: false),
    ]);
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  Map<String, Object?> args(int badge, String name, bool active) =>
      {'kurs': MoodleDoppel.kurs, 'badge': badge, 'name': name, 'aktiv': active};

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(withoutOperationNumber(answer), isNot(contains(b)), reason: 'answer');
      expect(withoutOperationNumber(log), isNot(contains(b)), reason: 'log');
    }
  }

  Future<String> refusedBeforeApproval(int badge, String name, bool active) async {
    final a = await stand.ohneFreigabe('kursbadge_schalten', args(badge, name, active));
    expect(doppel.switched, isEmpty, reason: a);
    expect(doppel.schreibversuche, isEmpty, reason: a);
    return a;
  }

  test('switch on: the approval names the consequences, the state is read back', () async {
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true), ja: true);
    final points = r.anfrage.punkte.join('\n');
    expect(r.anfrage.ab, Bestaetigungen.mittel);
    expect(r.anfrage.knopf, 'Einschalten');
    expect(points, contains('ZZ Testkurs'));
    expect(points, contains('ZZ Badge aus'));
    expect(points, contains('sofort an alle Lernenden, die die Kriterien bereits erfüllen'));
    expect(points, contains('Benachrichtigungen'));
    expect(doppel.switched, ['enable 31']);
    expect(r.antwort, contains('„ZZ Badge aus“ (ID 31)'));
    expect(r.antwort, contains('eingeschaltet'));
    expect(r.antwort, contains('schon_verliehen: ja'));
    expect(r.antwort, contains('verified: true'));
    expect(stand.sperren, isEmpty);
    expectNothingPrivate(r.antwort);
  });

  test('switch off: the approval says that earlier awards stay', () async {
    final r = await stand.mitFreigabe('kursbadge_schalten', args(32, 'ZZ Badge an', false), ja: true);
    final points = r.anfrage.punkte.join('\n');
    expect(r.anfrage.knopf, 'Ausschalten');
    expect(points, contains('nicht mehr automatisch verliehen'));
    expect(points, contains('bisherige Verleihungen bleiben erhalten'));
    expect(doppel.switched, ['disable 32']);
    expect(r.antwort, contains('ausgeschaltet'));
    expect(r.antwort, contains('schon_verliehen: nein'));
    expect(r.antwort, contains('verified: true'));
    expectNothingPrivate(r.antwort);
  });

  test('a badge without criterion is not switched on', () async {
    final a = await refusedBeforeApproval(33, 'ZZ Badge leer', true);
    expect(a, contains('kein Kriterium'));
    expect(a, contains('nicht eingeschaltet'));
  });

  test('an archived badge is not switched at all', () async {
    for (final active in [true, false]) {
      final a = await refusedBeforeApproval(34, 'ZZ Badge alt', active);
      expect(a, contains('archiviert'));
      expect(a, contains('kopieren'));
    }
  });

  test('the name must be the one Moodle shows', () async {
    final a = await refusedBeforeApproval(31, 'ZZ anderer Name', true);
    expect(a, contains('ZZ Badge aus'));
  });

  test('a number that is not a badge of the course', () async {
    final a = await refusedBeforeApproval(99, 'ZZ Badge aus', true);
    expect(a, contains('kein Badge von Kurs ${MoodleDoppel.kurs}'));
  });

  test('site badges are never switched', () async {
    final a = await stand.ohneFreigabe(
        'kursbadge_schalten', {'kurs': 1, 'badge': 31, 'name': 'ZZ Badge aus', 'aktiv': true});
    expect(a, contains('nur in Kursen'));
    expect(doppel.switched, isEmpty);
  });

  test('already in the wanted state: said, nothing written', () async {
    expect(await refusedBeforeApproval(31, 'ZZ Badge aus', false), contains('schon ausgeschaltet'));
    expect(await refusedBeforeApproval(32, 'ZZ Badge an', true), contains('schon eingeschaltet'));
  });

  test('a declined approval writes nothing', () async {
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true), ja: false);
    expect(r.antwort, abgelehnt);
    expect(doppel.switched, isEmpty);
  });

  test('a state that changed during the approval is not written', () async {
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true),
        ja: true, waehrenddessen: () => doppel.badges.first.criteria = '');
    expect(r.antwort, contains('kein Kriterium'));
    expect(doppel.switched, isEmpty);
  });

  for (final level in [Bestaetigungen.mittel, Bestaetigungen.alle]) {
    test('level ${level.name}: asks', () async {
      await stand.stoppen();
      await start(level);
      final r = await stand.mitFreigabe('kursbadge_schalten', args(32, 'ZZ Badge an', false), ja: true);
      expect(r.antwort, contains('verified: true'));
    });
  }

  test('level keine: does not ask', () async {
    await stand.stoppen();
    await start(Bestaetigungen.keine);
    final a = await stand.ohneFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true));
    expect(a, contains('verified: true'));
    expect(doppel.switched, ['enable 31']);
    expectNothingPrivate(a);
  });

  test('a warning of Moodle: nothing switched, no lock, its text is not passed on', () async {
    doppel.switchWarning = 'nocriteria';
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true), ja: true);
    expect(r.antwort, contains('nocriteria'));
    expect(stand.sperren, isEmpty);
    expectNothingPrivate(r.antwort);
  });

  test('an answer without effect: verified false', () async {
    doppel.schreibenOhneWirkung = true;
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true), ja: true);
    expect(r.antwort, contains('verified: false'));
    expect(r.antwort, contains('Abweichend'));
  });

  test('an error after the write leaves the outcome unclear and locks', () async {
    doppel.dienstFehlerNachSchreiben = 'zzerror';
    final r = await stand.mitFreigabe('kursbadge_schalten', args(31, 'ZZ Badge aus', true), ja: true);
    expect(r.antwort, contains('unklar'), reason: r.antwort);
    expect(stand.sperren, isNotEmpty);
    expectNothingPrivate(r.antwort);
  });
}
