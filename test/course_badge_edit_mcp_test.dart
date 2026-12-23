// kursbadge_aendern and kursbadge_kopieren over MCP against the Moodle double
// (#586): settings, message and activity criterion, state check, active and
// locked badges, copying, approval levels, nothing about the issuer.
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
    doppel.badges.add(DoubleBadge(31, 'ZZ Badge', expiry: '0', criteria: ''));
    stand = await SchreibPruefstand.starten(doppel, stufe: level);
    Directory(stand.workFolder).createSync(recursive: true);
    File('${stand.workFolder}/star.png').writeAsBytesSync([137, 80, 78, 71, 1, 2, 3]);
  }

  setUp(start);
  tearDown(() => stand.stoppen());

  DoubleBadge badge() => doppel.badges.first;

  void withCriterion() => badge()
    ..activities = [101]
    ..criteria = 'Alle abschließen: <ul><li>ZZ</li></ul>';

  Map<String, Object?> args([Map<String, Object?> more = const {}]) =>
      {'kurs': MoodleDoppel.kurs, 'badge': 31, 'name': 'ZZ Badge', ...more};

  /// Calls the edit tool, approving the dialog of level "mittel".
  Future<String> change(Map<String, Object?> more, {void Function()? meanwhile}) async =>
      (await stand.mitFreigabe('kursbadge_aendern', args(more), ja: true, waehrenddessen: meanwhile)).antwort;

  Future<String> copy() => stand.ohneFreigabe('kursbadge_kopieren', args());

  void expectNothingPrivate(String answer) {
    final log = [for (final a in Art.values) ...stand.zeilen(a)].join('\n');
    for (final b in bait) {
      expect(withoutOperationNumber(answer), isNot(contains(b)), reason: 'answer');
      expect(withoutOperationNumber(log), isNot(contains(b)), reason: 'log');
    }
  }

  group('changing', () {
    test('name, description, image and expiry; the issuer goes back unchanged', () async {
      final r = await stand.mitFreigabe(
          'kursbadge_aendern',
          args({
            'neuer_name': 'ZZ Neu',
            'beschreibung': 'Neue Beschreibung',
            'bild': 'star.png',
            'ablauf': {'art': 'relativ', 'dauer': 14, 'einheit': 'tage'},
          }),
          ja: true);
      final points = [...r.anfrage.punkte, for (final l in r.anfrage.vergleich) l.text].join('\n');
      expect(points, contains('ZZ Neu'));
      expect(points, contains('Neue Beschreibung'));
      expect(points, contains('star.png'));
      expect(points, contains('14 Tage'));
      expect(r.antwort, contains('verified: true'));
      expect(r.antwort, contains('Nicht geprüft: Bild'));
      expect([badge().name, badge().description], ['ZZ Neu', 'Neue Beschreibung']);
      expect([badge().expiry, badge().number, badge().unit], ['2', '2', '604800']);
      expect(doppel.uploads, [(itemid: '778', name: 'badge.png', length: 7)]);
      final sent = doppel.updated.single;
      expect(sent['id'], everyElement('31'));
      expect(sent['issuername'], ['ZZ Issuer Person']);
      expect(sent['issuercontact'], ['issuer@example.org']);
      expect(sent['issuerurl'], ['https://issuer.example']);
      for (final b in bait) {
        expect(points, isNot(contains(b)));
      }
      expectNothingPrivate(r.antwort);
    });

    test('a fixed date, and back to never', () async {
      var a = await change({'ablauf': {'art': 'fest', 'datum': '2031-03-09'}});
      expect(a, contains('verified: true'));
      expect([badge().expiry, badge().year, badge().month, badge().day], ['1', '2031', '3', '9']);
      a = await change({'ablauf': {'art': 'nie'}});
      expect(a, contains('verified: true'));
      expect(badge().expiry, '0');
    });

    test('the message: subject, text, attachment and how often the creator is told', () async {
      final a = await change({
        'benachrichtigung': {
          'betreff': 'Geschafft',
          'text': 'Erste Zeile <b> & Co.\n\nZweite Zeile',
          'anhang': true,
          'haeufigkeit': 'woechentlich',
        },
      });
      expect(a, contains('verified: true'));
      expect(badge().subject, 'Geschafft');
      expect(badge().body, '<p>Erste Zeile &lt;b&gt; &amp; Co.</p><p>Zweite Zeile</p>');
      expect([badge().attachment, badge().notification], [true, '3']);
      expect(doppel.schreibversuche, ['/badges/edit.php']);
      expectNothingPrivate(a);
    });

    test('only the given message fields change', () async {
      final a = await change({'benachrichtigung': {'betreff': 'Neu'}});
      expect(a, contains('verified: true'));
      expect(badge().body, '<p>Du hast den Badge %badgename%.</p>');
      expect([badge().attachment, badge().notification], [false, '1']);
    });

    test('an HTML message is taken as it is', () async {
      const html = '<p>Sieh in <a href="https://moodle.schule.example/badges/mybadges.php">deine Badges</a>.</p>';
      final a = await change({'benachrichtigung': {'html': html}});
      expect(a, contains('verified: true'));
      expect(badge().body, html);
    });

    test('a stored criterion is changed in place', () async {
      withCriterion();
      badge().criterionDescription = '<p>Alt</p>';
      final a = await change({
        'aktivitaetsabschluss': {'aktivitaeten': [102], 'verknuepfung': 'eines', 'frist': '2030-12-31'},
      });
      expect(a, contains('verified: true'));
      expect(badge().activities, [102]);
      expect(badge().aggregation, '2');
      expect(badge().by, ['2030', '12', '31']);
      expect(badge().criterionDescription, '<p>Alt</p>');
      expect(doppel.schreibversuche, ['/badges/criteria_settings.php?badgeid=31&type=1&edit=1']);
      expectNothingPrivate(a);
    });

    test('a badge without criterion gets one', () async {
      final a = await change({'aktivitaetsabschluss': {'aktivitaeten': [101]}});
      expect(a, contains('verified: true'));
      expect(badge().activities, [101]);
      expect(doppel.schreibversuche, ['/badges/criteria_settings.php?badgeid=31&type=1']);
    });

    test('the criterion is removed', () async {
      withCriterion();
      final a = await change({'aktivitaetsabschluss_entfernen': true});
      expect(a, contains('verified: true'));
      expect(badge().activities, isNull);
      expect(doppel.schreibversuche.single, startsWith('/badges/criteria_action.php?badgeid=31&delete=1&type=1'));
      expectNothingPrivate(a);
    });

    test('several changes at once: one approval, a line per step', () async {
      withCriterion();
      final a = await change({
        'neuer_name': 'ZZ Neu',
        'benachrichtigung': {'betreff': 'Neu'},
        'aktivitaetsabschluss_entfernen': true,
      });
      expect(a, contains('verified: true'));
      erwarteStatusJeAktion(a, [for (var i = 0; i < 3; i++) AktionsStatus.ausgefuehrt]);
    });

    for (final (name, change_) in <(String, void Function(DoubleBadge))>[
      ('the description', (b) => b.description = 'Elsewhere changed'),
      ('the message', (b) => b.subject = 'Elsewhere changed'),
      ('the criterion', (b) => b.activities = [102]),
      ('the status', (b) => b.status = 'Changed elsewhere'),
    ]) {
      test('$name changes during the approval: nothing is written', () async {
        withCriterion();
        final a = await change({'neuer_name': 'ZZ Neu'}, meanwhile: () => change_(badge()));
        expect(a, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
        expect(doppel.schreibversuche, isEmpty);
      });
    }

    test('a wrong name stops before anything', () async {
      final a = await stand.ohneFreigabe('kursbadge_aendern', args({'name': 'ZZ anders', 'neuer_name': 'ZZ Neu'}));
      expect(a, contains('ZZ Badge'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('a number that is no badge of this course', () async {
      final a = await stand.ohneFreigabe('kursbadge_aendern', args({'badge': 99, 'neuer_name': 'ZZ'}));
      expect(a, contains('kein Badge von Kurs 12'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('an active badge stays as it is; the answer names the way', () async {
      badge()
        ..inactive = false
        ..frozen = true
        ..status = 'Verfügbar';
      final a = await stand.ohneFreigabe('kursbadge_aendern', args({'neuer_name': 'ZZ Neu'}));
      expect(a, contains('eingeschaltet'));
      expect(a, contains('kursbadge_schalten'));
      expect(a, contains('kursbadge_kopieren'));
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.uploads, isEmpty);
    });

    test('a locked badge stays as it is; the answer says to copy it', () async {
      badge()
        ..frozen = true
        ..awarded = true
        ..status = 'Nicht verfügbar (gesperrt)';
      final a = await stand.ohneFreigabe('kursbadge_aendern', args({'neuer_name': 'ZZ Neu'}));
      expect(a, contains('gesperrt'));
      expect(a, contains('kursbadge_kopieren'));
      expect(doppel.schreibversuche, isEmpty);
      expectNothingPrivate(a);
    });

    for (final (name, more, text) in <(String, Map<String, Object?>, String)>[
      ('nothing to change', {}, 'Nichts zu ändern'),
      ('removing a criterion that is not there', {'aktivitaetsabschluss_entfernen': true}, 'kein Kriterium'),
      (
        'changing and removing at once',
        {'aktivitaetsabschluss_entfernen': true, 'aktivitaetsabschluss': {'aktivitaeten': [101]}},
        'nicht beides'
      ),
      ('unknown activity', {'aktivitaetsabschluss': {'aktivitaeten': [999]}}, 'Nicht in Kurs 12'),
      ('image outside the work folder', {'bild': '../star.png'}, 'im Arbeitsordner'),
      ('description with HTML', {'beschreibung': '<b>x</b>'}, 'ohne HTML'),
      ('empty message block', {'benachrichtigung': <String, Object?>{}}, 'benachrichtigung'),
      ('text and html at once', {'benachrichtigung': {'text': 'a', 'html': '<p>a</p>'}}, 'nicht beides'),
    ]) {
      test('refused before anything is written: $name', () async {
        final a = await stand.ohneFreigabe('kursbadge_aendern', args(more));
        expect(a, contains(text));
        expect(doppel.schreibversuche, isEmpty);
        expect(doppel.uploads, isEmpty);
      });
    }

    test('an activity without completion tracking: nothing is written', () async {
      doppel.aktivitaet(103, 'page', 'ZZ Seite');
      final a = await stand.ohneFreigabe('kursbadge_aendern',
          args({'neuer_name': 'ZZ Neu', 'aktivitaetsabschluss': {'aktivitaeten': [103]}}));
      expect(a, contains('Abschlussverfolgung'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Moodle refuses the name: said so, nothing locked', () async {
      doppel.rejectedNames.add('ZZ Nein');
      final a = await change({'neuer_name': 'ZZ Nein'});
      expect(a, contains('nicht angenommen'));
      expect(a, contains('ZZ Name abgelehnt'));
      expect(stand.sperren, isEmpty);
      expectNothingPrivate(a);
    });

    test('Moodle reports success but saves nothing: not verified', () async {
      doppel.schreibenOhneWirkung = true;
      expect(await change({'neuer_name': 'ZZ Neu'}), contains('verified: false'));
    });

    test('only the picture: nothing to read back, so not verified', () async {
      final a = await change({'bild': 'star.png'});
      expect(a, contains('verified: false'));
      expect(a, contains('Nicht geprüft: Bild'));
      expect(doppel.uploads, hasLength(1));
    });

    test('only the criterion description changes: the approval shows both', () async {
      withCriterion();
      badge().criterionDescription = '<p>Old text</p>';
      final r = await stand.mitFreigabe(
          'kursbadge_aendern',
          args({
            'aktivitaetsabschluss': {'aktivitaeten': [101], 'beschreibung': 'New text'},
          }),
          ja: false);
      final shown = [...r.anfrage.punkte, for (final l in r.anfrage.vergleich) l.text].join('\n');
      expect(shown, contains('Old text'));
      expect(shown, contains('New text'));
    });

    test('an unclear criterion change also blocks switching the badge on', () async {
      withCriterion();
      doppel.ohneAntwortAb = 1;
      expect(
          await change({
            'aktivitaetsabschluss': {'aktivitaeten': [102]},
          }),
          contains('Ausgang unklar'));
      doppel.ohneAntwortAb = null;
      expect(
          await stand.ohneFreigabe(
              'kursbadge_schalten', {'kurs': MoodleDoppel.kurs, 'badge': 31, 'name': 'ZZ Badge', 'aktiv': true}),
          contains('Nicht erneut schreiben'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('unclear outcome: locked, not written again', () async {
      doppel.ohneAntwortAb = 1;
      expect(await change({'neuer_name': 'ZZ Neu'}), contains('Ausgang unklar'));
      expect(stand.sperren, hasLength(1));
      doppel.ohneAntwortAb = null;
      expect(await stand.ohneFreigabe('kursbadge_aendern', args({'neuer_name': 'ZZ Neu'})),
          contains('Nicht erneut schreiben'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    group('approval', () {
      for (final level in [Bestaetigungen.mittel, Bestaetigungen.alle]) {
        test('${level.name}: asks; refused writes nothing', () async {
          await stand.stoppen();
          await start(level);
          final r = await stand.mitFreigabe('kursbadge_aendern', args({'neuer_name': 'ZZ Neu'}), ja: false);
          expect(r.antwort, abgelehnt);
          expect(doppel.schreibversuche, isEmpty);
        });
      }

      test('keine: no dialog', () async {
        await stand.stoppen();
        await start(Bestaetigungen.keine);
        expect(await stand.ohneFreigabe('kursbadge_aendern', args({'neuer_name': 'ZZ Neu'})), contains('verified: true'));
      });
    });
  });

  group('copying', () {
    test('a locked badge: a new one, switched off and never issued', () async {
      withCriterion();
      badge()
        ..frozen = true
        ..awarded = true
        ..status = 'Nicht verfügbar (gesperrt)';
      final a = await copy();
      expect(a, contains('ID 41'));
      expect(a, contains('„Kopie von ZZ Badge“'));
      expect(a, contains('ausgeschaltet'));
      expect(a, contains('verified: true'));
      expect(doppel.badges.last.inactive, isTrue);
      expect(doppel.badges.last.awarded, isFalse);
      expect(doppel.schreibversuche.single, startsWith('/badges/action.php?id=31&copy=1&sesskey='));
      expectNothingPrivate(a);
    });

    test('a copy that Moodle leaves issued or switched on is not verified', () async {
      doppel.copyIsIssued = true;
      final a = await copy();
      expect(a, contains('verified: false'));
      expect(a, contains('schon verliehen'));
    });

    test('a copy that a saved filter hides is reported as copied', () async {
      doppel.filteredOut = {'Kopie von ZZ Badge'};
      final answer = await copy();
      expect(answer, contains('kopiert (ID 41), aber die Kopie ist in der Übersicht nicht auffindbar'));
      expect(answer, contains('verified: false'));
      expect(answer, isNot(contains('nicht kopiert')));
    });

    test('Moodle reports success but copies nothing: not verified', () async {
      doppel.schreibenOhneWirkung = true;
      expect(await copy(), contains('verified: false'));
    });

    test('a wrong name copies nothing', () async {
      final a = await stand.ohneFreigabe('kursbadge_kopieren', args({'name': 'ZZ anders'}));
      expect(a, contains('ZZ Badge'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('unclear outcome: locked', () async {
      doppel.ohneAntwortAb = 1;
      expect(await copy(), contains('Ausgang unklar'));
      expect(stand.sperren, hasLength(1));
    });

    for (final level in [Bestaetigungen.mittel, Bestaetigungen.keine]) {
      test('${level.name}: no dialog', () async {
        await stand.stoppen();
        await start(level);
        expect(await copy(), contains('verified: true'));
      });
    }

    test('alle: asks; refused copies nothing', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      final r = await stand.mitFreigabe('kursbadge_kopieren', args(), ja: false);
      expect(r.antwort, abgelehnt);
      expect(r.anfrage.punkte.join('\n'), contains('ZZ Badge'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('alle, the badge changes during the approval: nothing is copied', () async {
      await stand.stoppen();
      await start(Bestaetigungen.alle);
      final r = await stand.mitFreigabe('kursbadge_kopieren', args(),
          ja: true, waehrenddessen: () => badge().awarded = true);
      expect(r.antwort, contains('Seit der Freigabe'));
      expect(doppel.schreibversuche, isEmpty);
    });
  });
}
