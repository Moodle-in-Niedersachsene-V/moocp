// kursbadges_lesen over MCP against the Moodle double (#584): list and single
// view, only "issued: yes or no", no numbers, names or issuer details, and
// clear refusals.
import 'package:flutter_test/flutter_test.dart';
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

  setUp(() async {
    doppel = CourseBadgeDouble(basispfad: basispfad);
    doppel.badges.addAll([
      DoubleBadge(31, 'ZZ Badge eins'),
      DoubleBadge(32, 'ZZ Badge zwei', status: 'Verfügbar (Kriterien gesperrt)', inactive: false, awarded: true, frozen: true),
    ]);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<String> read([int? badge, int kurs = MoodleDoppel.kurs]) =>
      stand.ohneFreigabe('kursbadges_lesen', {'kurs': kurs, 'badge': ?badge});

  /// Neither the answer nor the log contains the bait, and no forbidden page
  /// was asked.
  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(answer, isNot(contains(b)), reason: 'answer');
      expect(log, isNot(contains(b)), reason: 'log');
    }
    expect(doppel.schreibversuche, isEmpty);
    expect(
        doppel.lesezugriffe.map((z) => z.was).where((w) => w.startsWith('/badges/')).toSet(),
        everyElement(isIn([
          '/badges/index.php',
          '/badges/edit.php',
          '/badges/criteria.php',
          '/badges/endorsement.php',
          '/badges/alignment.php',
          '/badges/related.php',
        ])));
  }

  test('list: id, name, status, criteria, issued yes or no, from the overview alone', () async {
    final a = await read();
    expect(a, contains('Kursbadges in Kurs 12 „ZZ Testkurs": 2'));
    expect(a, contains('31 „ZZ Badge eins“'));
    expect(a, contains('Status: Nicht verfügbar (inaktiv)'));
    expect(a, contains('32 „ZZ Badge zwei“'));
    expect(a, contains('Status: Verfügbar (Kriterien gesperrt) (aktiv, gesperrt)'));
    expect(a, contains('schon_verliehen: nein'));
    expect(a, contains('schon_verliehen: ja'));
    expect(a, contains('"Test - ZZ LK"'));
    expect(a, isNot(contains('Beschreibung:')));
    expect(a, isNot(contains('Ablauf:')));
    final asked = doppel.lesezugriffe.map((z) => z.was).where((w) => w.startsWith('/badges/'));
    expect(asked, ['/badges/index.php'], reason: 'no page per badge');
    expectNothingPrivate(a);
  });

  test('a filter saved in Moodle is named, in the list and the single view', () async {
    expect(await read(), isNot(contains('Filter auf der Badge-Liste')));
    doppel.filteredOut = {'ZZ Badge zwei'};
    final list = await read();
    expect(list, contains('Filter auf der Badge-Liste dieses Kurses aktiv'));
    expect(list, isNot(contains('ZZ Badge zwei')));
    expect(await read(31), contains('Filter auf der Badge-Liste dieses Kurses aktiv'));
    expect(await read(32), contains('Filter auf der Badge-Liste dieses Kurses aktiv'));
    doppel.filteredOut = {'ZZ Badge eins', 'ZZ Badge zwei'};
    final empty = await read();
    expect(empty, contains('zeigt keine Kursbadges'));
    expect(empty, contains('Filter auf der Badge-Liste'));
  });

  test('list: all pages of the overview', () async {
    doppel.perPage = 1;
    final a = await read();
    expect(a, contains('ZZ Badge eins'));
    expect(a, contains('ZZ Badge zwei'));
    expectNothingPrivate(a);
  });

  test('list: no badges', () async {
    doppel.badges.clear();
    expect(await read(), contains('keine Kursbadges'));
  });

  test('single view: settings, criteria and message', () async {
    final a = await read(31);
    expect(a, contains('31 „ZZ Badge eins“'));
    expect(a, contains('Beschreibung: Fixed description'));
    expect(a, contains('Ablauf: fest bis 3 Juli 2027'));
    expect(a, contains('Aktivitätsabschluss'));
    expect(a, contains('Folgende Aktivität ist abzuschließen:'));
    expect(a, contains('- "Test - ZZ LK"'));
    expect(a, contains('Betreff: Glückwunsch'));
    expect(a, contains('Du hast den Badge %badgename%.'));
    expect(a, contains('Benachrichtigung an Ersteller: Bei jeder Verleihung'));
    expect(a, contains('Bildbeschreibung: Ein Stern'));
    expect(a, isNot(contains('Hilfe')));
    expectNothingPrivate(a);
  });

  test('single view: debugging blocks of Moodle never reach the answer', () async {
    doppel.badges.first.debugging = '<div class="notifytiny debuggingmessage" data-rel="debugging">'
        'Warning: Undefined array key in /srv/zz-moodle/badges/criteria/award_criteria.php on line 12'
        '<ul style="text-align: left"><li>line 12 of /badges/criteria.php: call to debugging()</li></ul></div>';
    final a = await read(31);
    expect(a, contains('Folgende Aktivität ist abzuschließen:'));
    for (final part in ['Warning', '/srv/zz-moodle', 'award_criteria', 'debugging()']) {
      expect(a, isNot(contains(part)));
    }
  });

  test('single view of an active, locked badge: frozen form read as text', () async {
    final a = await read(32);
    expect(a, contains('Beschreibung: Fixed description'));
    expect(a, contains('schon_verliehen: ja'));
    expect(a, contains('Ablauf: wie Moodle es anzeigt: Nie: Dieser Badge läuft nie ab.'));
    expectNothingPrivate(a);
  });

  test('expiry: never', () async {
    doppel.badges.first.expiry = '0';
    expect(await read(31), contains('Ablauf: läuft nie ab'));
  });

  test('expiry: relative to the day of issue', () async {
    doppel.badges.first.expiry = '2';
    expect(await read(31), contains('Ablauf: läuft ab 30 Tage nach der Verleihung'));
  });

  test('an archived badge is named archived even if Moodle greys it out', () async {
    doppel.badges.first.status = 'Archiviert';
    expect(await read(), contains('Status: Archiviert (archiviert)'));
  });

  test('a badge that the course does not list is never opened', () async {
    final a = await read(99);
    expect(a, contains('Badge 99 ist kein Badge von Kurs 12'));
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/badges/edit.php')));
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/badges/criteria.php')));
  });

  test('the front page course has no course badges', () async {
    final a = await read(null, 1);
    expect(a, contains('Website-Badges'));
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/badges/index.php')));
  });

  test('an overview of another course than asked is not used', () async {
    expect(await read(null, 13), contains('gehört nicht zu Kurs 13'));
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/badges/edit.php')));
  });

  for (final (code, text) in [
    ('badges/badgesdisabled', 'Badges sind auf dieser Instanz abgeschaltet'),
    ('badges/coursebadgesdisabled', 'Badges für Kurse sind auf dieser Instanz abgeschaltet'),
    ('moodle/nopermissions', 'fehlt das Recht'),
  ]) {
    test('error page $code: clear message', () async {
      doppel.errorCode = code;
      expect(await read(), contains(text));
    });
  }

  test('no right to manage badges: the list without status is refused', () async {
    doppel.viewerOnly = true;
    expect(await read(), contains('fehlt das Recht, die Badges dieses Kurses zu verwalten'));
  });

  test('redirect to the front page (no capability): refused, not followed', () async {
    doppel.schreibseiten['/badges/index.php'] = SchreibSeite((_) {}, wenn: (_) => true, ziel: (_) => '/');
    final a = await read();
    expect(a, contains('fehlt das Recht'));
  });
}
