// The extras of a course badge over MCP against the Moodle double (#588):
// endorsement, alignments and related badges of the same course, read in the
// detail of kursbadges_lesen and written with kursbadge_extras_aendern.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/course_badge_double.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _endorsement = {
  'name': 'ZZ Kammer',
  'email': 'zz@kammer.example',
  'url': 'https://kammer.example',
  'datum': '2026-03-05',
  'nachweis_url': 'https://kammer.example/nachweis/1',
  'kommentar': 'ZZ anerkannt',
};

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
      DoubleBadge(31, 'ZZ Badge'),
      DoubleBadge(32, 'ZZ Zweiter'),
      DoubleBadge(33, 'ZZ Dritter'),
      DoubleBadge(34, 'ZZ an', status: 'Verfügbar', inactive: false),
      DoubleBadge(35, 'ZZ gesperrt', status: 'Nicht verfügbar (gesperrt)', frozen: true, awarded: true),
      DoubleBadge(36, 'ZZ alt', status: 'Archiviert', inactive: false),
    ]);
    doppel.siteBadges[90] = 'ZZ Website';
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  DoubleBadge badge(int id) => doppel.badges.firstWhere((b) => b.id == id);

  Map<String, Object?> args(Map<String, Object?> changes, {int id = 31, String name = 'ZZ Badge'}) =>
      {'kurs': MoodleDoppel.kurs, 'badge': id, 'name': name, ...changes};

  Future<String> read(int id) async =>
      stand.ohneFreigabe('kursbadges_lesen', {'kurs': MoodleDoppel.kurs, 'badge': id});

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(answer, isNot(contains(b)), reason: 'answer');
      expect(log, isNot(contains(b)), reason: 'log');
    }
    expect(log, isNot(contains(MoodleDoppel.sesskey)));
  }

  Future<String> refused(Map<String, Object?> arguments) async {
    final a = await stand.ohneFreigabe('kursbadge_extras_aendern', arguments);
    expect(doppel.schreibversuche, isEmpty, reason: a);
    return a;
  }

  Future<({FreigabeAnfrage anfrage, String antwort})> approved(Map<String, Object?> arguments) async {
    final r = await stand.mitFreigabe('kursbadge_extras_aendern', arguments, ja: true);
    expectNothingPrivate(r.antwort);
    return (anfrage: r.anfrage, antwort: r.antwort);
  }

  test('a badge without extras says so', () async {
    final a = await read(31);
    expect(a, contains('Empfehlung: keine'));
    expect(a, contains('Ausrichtungen: keine'));
    expect(a, contains('Verwandte Badges: keine'));
    expectNothingPrivate(a);
  });

  test('the detail shows the three extras; badges outside the course are marked', () async {
    badge(31).endorsement = {
      'issuername': 'ZZ Kammer',
      'issueremail': 'zz@kammer.example',
      'issuerurl': 'https://kammer.example',
      'claimid': 'https://kammer.example/n',
      'claimcomment': 'ZZ anerkannt',
      'dateissued[day]': '5',
      'dateissued[month]': '3',
      'dateissued[year]': '2026',
    };
    badge(31).alignments[7] = {
      'targetname': 'ZZ Ziel',
      'targeturl': 'https://rahmen.example/1',
      'targetframework': 'ZZ Rahmen',
      'targetcode': 'Z-1',
      'targetdescription': 'ZZ Beschreibung des Ziels',
    };
    doppel.relate(31, 32);
    doppel.relate(31, 90);
    final a = await read(31);
    for (final text in ['ZZ Kammer', 'zz@kammer.example', 'https://kammer.example/n', '2026-03-05', 'ZZ anerkannt',
        'ID 7 „ZZ Ziel“', 'https://rahmen.example/1', 'ZZ Rahmen', 'Z-1', 'ZZ Beschreibung des Ziels',
        'ID 32 „ZZ Zweiter“', 'ID 90 „ZZ Website“ (nicht aus diesem Kurs)']) {
      expect(a, contains(text), reason: text);
    }
    expectNothingPrivate(a);
  });

  test('the list without badge reads no extras', () async {
    await stand.ohneFreigabe('kursbadges_lesen', {'kurs': MoodleDoppel.kurs});
    expect(stand.zeilen(Art.moodle).join('\n'), isNot(matches(RegExp('endorsement|alignment|related'))));
  });

  test('an endorsement is added from the values of the teacher only', () async {
    final r = await approved(args({'empfehlung': _endorsement}));
    expect(r.anfrage.ab, Bestaetigungen.mittel);
    final points = r.anfrage.punkte.join('\n');
    for (final v in _endorsement.values) {
      expect(points, contains(v));
    }
    expect(points, contains('nicht entfernen'));
    expect(badge(31).endorsement, containsPair('issuername', 'ZZ Kammer'));
    // The hidden fields of formslib go back as the page gave them.
    expect(doppel.extrasSent.single.$2, containsPair('id', ['31']));
    expect(badge(31).endorsement, containsPair('dateissued[day]', '5'));
    expect(badge(31).endorsement, containsPair('claimid', 'https://kammer.example/nachweis/1'));
    expect(r.antwort, contains('verified: true'));
    expect(stand.sperren, isEmpty);
  });

  test('a new endorsement needs every required value', () async {
    for (final missing in ['name', 'email', 'url', 'datum', 'nachweis_url']) {
      final a = await refused(args({'empfehlung': {..._endorsement}..remove(missing)}));
      expect(a, contains(missing));
    }
  });

  test('changing an endorsement keeps what is not named; the comment can be emptied', () async {
    await approved(args({'empfehlung': _endorsement}));
    final r = await approved(args({'empfehlung': {'name': 'ZZ Innung', 'kommentar': ''}}));
    expect(badge(31).endorsement, containsPair('issuername', 'ZZ Innung'));
    expect(badge(31).endorsement, containsPair('issueremail', 'zz@kammer.example'));
    expect(badge(31).endorsement, containsPair('claimcomment', ''));
    expect(badge(31).endorsement, containsPair('dateissued[day]', '5'));
    expect(r.antwort, contains('verified: true'));
  });

  test('Moodle cannot remove an endorsement: required values cannot be emptied', () async {
    await approved(args({'empfehlung': _endorsement}));
    doppel.schreibversuche.clear();
    final a = await refused(args({'empfehlung': {'name': ''}}));
    expect(a, contains('nicht entfernen'));
  });

  test('a form Moodle refuses is reported, nothing stays locked', () async {
    doppel.rejectedNames.add('ZZ Kammer');
    final r = await approved(args({'empfehlung': _endorsement}));
    expect(r.antwort, contains('nicht angenommen'));
    expect(r.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('alignments are added, changed and removed', () async {
    final added = await approved(args({
      'ausrichtungen': [
        {'aktion': 'hinzufuegen', 'name': 'ZZ Ziel', 'url': 'https://rahmen.example/1', 'rahmen': 'ZZ Rahmen',
          'code': 'Z-1', 'beschreibung': 'ZZ Text'},
      ],
    }));
    expect(added.antwort, contains('verified: true'));
    expect(badge(31).alignments[501], containsPair('targetcode', 'Z-1'));
    expect(doppel.extrasSent.last.$2, allOf(containsPair('action', ['add']), containsPair('alignmentid', ['0'])));

    final changed = await approved(args({
      'ausrichtungen': [
        {'aktion': 'aendern', 'id': 501, 'bisheriger_name': 'ZZ Ziel', 'name': 'ZZ Ziel neu', 'code': ''},
      ],
    }));
    expect(changed.antwort, contains('verified: true'));
    expect(badge(31).alignments[501], containsPair('targetname', 'ZZ Ziel neu'));
    expect(badge(31).alignments[501], containsPair('targeturl', 'https://rahmen.example/1'));
    expect(badge(31).alignments[501], containsPair('targetcode', ''));
    expect(doppel.extrasSent.last.$2, allOf(containsPair('action', ['edit']), containsPair('alignmentid', ['501'])));

    final removed = await approved(args({
      'ausrichtungen': [
        {'aktion': 'entfernen', 'id': 501, 'bisheriger_name': 'ZZ Ziel neu'},
      ],
    }));
    expect(removed.anfrage.punkte.join('\n'), contains('entfernen'));
    expect(removed.antwort, contains('verified: true'));
    expect(badge(31).alignments, isEmpty);
  });

  test('an alignment needs its current name and an existing number', () async {
    badge(31).alignments[7] = {
      'targetname': 'ZZ Ziel', 'targeturl': 'https://rahmen.example/1', 'targetframework': '',
      'targetcode': '', 'targetdescription': '',
    };
    final wrong = await refused(args({
      'ausrichtungen': [
        {'aktion': 'entfernen', 'id': 7, 'bisheriger_name': 'ZZ anders'},
      ],
    }));
    expect(wrong, contains('ZZ Ziel'));
    final unknown = await refused(args({
      'ausrichtungen': [
        {'aktion': 'entfernen', 'id': 8, 'bisheriger_name': 'ZZ Ziel'},
      ],
    }));
    expect(unknown, contains('8'));
  });

  test('related badges of the same course are added and removed', () async {
    final added = await approved(args({'verwandte_hinzufuegen': [32, 33]}));
    expect(badge(31).related, {32, 33});
    expect(doppel.extrasSent.single.$2, allOf(containsPair('id', ['31']), containsPair('action', ['add'])));
    expect(added.antwort, contains('verified: true'));

    final removed = await approved(args({
      'verwandte_entfernen': [
        {'badge': 32, 'name': 'ZZ Zweiter'},
      ],
    }));
    expect(removed.anfrage.punkte.join('\n'), contains('ZZ Zweiter'));
    expect(badge(31).related, {33});
    expect(removed.antwort, contains('verified: true'));
  });

  test('a badge of another course or of the site is never related', () async {
    for (final other in [90, 999]) {
      final a = await refused(args({'verwandte_hinzufuegen': [other]}));
      expect(a, contains('kein Badge von Kurs'));
    }
    doppel.relate(31, 90);
    final a = await refused(args({
      'verwandte_entfernen': [
        {'badge': 90, 'name': 'ZZ Website'},
      ],
    }));
    expect(a, contains('kein Badge von Kurs'));
    expect(await refused(args({'verwandte_hinzufuegen': [31]})), contains('sich selbst'));
  });

  test('a wrong badge name changes nothing', () async {
    final a = await refused(args({'verwandte_hinzufuegen': [32]}, name: 'ZZ anders'));
    expect(a, contains('ZZ Badge'));
  });

  test('a change in Moodle between approval and writing stops the call', () async {
    final a = await stand.mitFreigabe('kursbadge_extras_aendern', args({'verwandte_hinzufuegen': [32]}),
        ja: true, waehrenddessen: () => doppel.relate(31, 33));
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('active, locked and archived badges keep their extras', () async {
    for (final (id, name, reason) in [
      (34, 'ZZ an', 'eingeschaltet'),
      (35, 'ZZ gesperrt', 'gesperrt'),
      (36, 'ZZ alt', 'archiviert'),
    ]) {
      final a = await refused(args({'verwandte_hinzufuegen': [32]}, id: id, name: name));
      expect(a, contains(reason), reason: '$id');
    }
  });

  test('without any change the call writes nothing', () async {
    expect(await refused(args({})), contains('nichts'));
  });

  test('the level „alle“ asks, „keine“ writes without asking', () async {
    await stand.stoppen();
    await start(Bestaetigungen.alle);
    final r = await approved(args({'verwandte_hinzufuegen': [32]}));
    expect(r.antwort, contains('verified: true'));
    await stand.stoppen();
    await start(Bestaetigungen.keine);
    final a = await stand.ohneFreigabe('kursbadge_extras_aendern', args({'verwandte_hinzufuegen': [32]}));
    expect(a, contains('verified: true'));
    expect(badge(31).related, {32});
  });

  test('without write effect the answer is not verified', () async {
    doppel.schreibenOhneWirkung = true;
    final r = await approved(args({'verwandte_hinzufuegen': [32]}));
    expect(r.antwort, contains('verified: false'));
  });
}
