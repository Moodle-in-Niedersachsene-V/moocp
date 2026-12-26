// feedback_lesen and feedback_aendern over MCP against the Moodle double (#654).
// The app never reads answers. Deleting a question or changing its choices
// only happens if the overview shows no submission and there is no page break
// (unfinished submissions are not counted anywhere).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/feedback_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in werkzeugBasispfade) {
    group(unterBasispfad(basispfad), () => _cases(basispfad));
  }
}

void _cases(String basispfad) {
  late FeedbackDoppel moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = FeedbackDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> order(List<Map<String, Object?>> actions) =>
      {'cmid': feedbackCmid, 'name': feedbackName, 'aktionen': actions};

  Future<String> change(List<Map<String, Object?>> actions) async =>
      (await stand.mitFreigabe('feedback_aendern', order(actions), ja: true)).antwort;

  Future<String> refused(List<Map<String, Object?>> actions) =>
      stand.ohneFreigabe('feedback_aendern', order(actions));

  test('reading names type, text, choices and settings', () async {
    final answer = await stand.ohneFreigabe('feedback_lesen', {'cmid': feedbackCmid});
    expect(answer, allOf(contains('[id 1] auswahl, Pflicht, kurzname f1'), contains('ZZ Wie war es?'),
        contains('Gut | Schlecht'), contains('[id 2] absatz'), contains('[id 3] beschriftung'), contains('ZZ Hinweis')));
  });

  test('every supported type is created and read back', () async {
    final answer = await change([
      {'art': 'frage_neu', 'typ': 'auswahl', 'text': 'ZZ A & B?', 'optionen': ['A & B', 'C'], 'darstellung': 'mehrfach'},
      {'art': 'frage_neu', 'typ': 'skala', 'text': 'ZZ Note', 'optionen': [
        {'wert': 1, 'text': 'schlecht'},
        {'wert': 5, 'text': 'gut'}
      ], 'pflicht': true},
      {'art': 'frage_neu', 'typ': 'zahl', 'text': 'ZZ Stunden', 'von': 0, 'bis': 40},
      {'art': 'frage_neu', 'typ': 'text', 'text': 'ZZ Wort', 'breite': 40, 'max_zeichen': 100},
      {'art': 'frage_neu', 'typ': 'absatz', 'text': 'ZZ Mehr', 'hoehe': 10},
      {'art': 'frage_neu', 'typ': 'info', 'text': 'ZZ Kurs', 'art_der_angabe': 'kursbereich'},
      {'art': 'frage_neu', 'typ': 'beschriftung', 'text': 'Danke & tschüss'},
      {'art': 'frage_neu', 'typ': 'seitenumbruch'},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    final added = moodle.items.skip(3).toList();
    expect([for (final i in added) i.typ],
        ['multichoice', 'multichoicerated', 'numeric', 'textfield', 'textarea', 'info', 'label', 'pagebreak']);
    expect(added[0].fields['values'], 'A & B\nC');
    expect(added[0].fields['subtype'], 'c');
    expect(added[1].fields['values'], '1/schlecht\n5/gut');
    expect((added[2].fields['rangefrom'], added[2].fields['rangeto']), ('0', '40'));
    expect(added[5].fields['presentation'], '3');
    expect(added[6].fields['presentation_editor[text]'], '<p>Danke &amp; tschüss</p>');
    // Fields a browser leaves out (hideIf, disabledIf) are not sent.
    expect(moodle.sent[0].containsKey('hidenoselect'), isFalse);
    expect(moodle.sent[1].containsKey('ignoreempty'), isFalse);
  });

  test('without submissions choices change and a question is deleted, asking on every level', () async {
    final a = await stand.mitFreigabe(
        'feedback_aendern',
        order([
          {'art': 'frage_aendern', 'frage': 1, 'optionen': ['Gut', 'Geht', 'Schlecht']},
          {'art': 'loeschen', 'frage': 2},
        ]),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.keine);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('ZZ Was fehlt?'), contains('endgültig')));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(moodle.item(1).fields['values'], 'Gut\nGeht\nSchlecht');
    expect(moodle.items.map((i) => i.id), [1, 3]);
  });

  for (final (was, actions) in <(String, List<Map<String, Object?>>)>[
    ('delete', [{'art': 'loeschen', 'frage': 2}]),
    ('other choices', [{'art': 'frage_aendern', 'frage': 1, 'optionen': ['Gut']}]),
    ('other presentation', [{'art': 'frage_aendern', 'frage': 1, 'darstellung': 'mehrfach'}]),
  ]) {
    test('$was with submissions: refused without asking', () async {
      moodle.completed = 1;
      final answer = await refused(actions);
      expect(answer, allOf(contains('nichts geändert'), contains('abgegeben')));
      expect(moodle.schreibversuche, isEmpty);
    });

    test('$was with a page break: unfinished submissions cannot be ruled out', () async {
      moodle.items.add(ZzItem(4, 'pagebreak'));
      expect(await refused(actions), contains('Seitenumbruch'));
      expect(moodle.schreibversuche, isEmpty);
    });
  }

  test('with submissions, text, required and new questions stay possible', () async {
    moodle.completed = 2;
    final a = await stand.mitFreigabe(
        'feedback_aendern',
        order([
          {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ Neu gefragt', 'pflicht': false},
          {'art': 'frage_aendern', 'frage': 3, 'text': 'ZZ Anders'},
          {'art': 'frage_neu', 'typ': 'text', 'text': 'ZZ Noch eine'},
        ]),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), contains('unter dem neuen Text'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('a description has no answers and is deleted even with submissions', () async {
    moodle.completed = 2;
    expect(await change([{'art': 'loeschen', 'frage': 3}]), contains('verified: true'));
  });

  test('a group menu that does not show all participants: unsure, refused', () async {
    for (final menu in [
      '<div class="groupselector">Gruppen: A</div>',
      '<div class="groupselector"><select name="group"><option value="5" selected>A</option></select></div>',
    ]) {
      moodle.groupMenu = menu;
      expect(await refused([{'art': 'loeschen', 'frage': 2}]), contains('nicht sicher'));
    }
    moodle.groupMenu = '<div class="groupselector"><select name="group">'
        '<option value="0" selected>Alle</option><option value="5">A</option></select></div>';
    expect(await change([{'art': 'loeschen', 'frage': 2}]), contains('verified: true'));
  });

  test('separate groups in a course without any group: no choice, but deletable', () async {
    moodle.groupMenu = '<div class="groupselector">Getrennte Gruppen: Alle Teilnehmer/innen</div>';
    var groups = '[{"id": 5, "name": "ZZ A"}]';
    moodle.modeditZusatz[feedbackCmid] = () =>
        '<script>M.core_availability.form.init({"group":["availability_group",true,[$groups]]});</script>';
    expect(await refused([{'art': 'loeschen', 'frage': 2}]), contains('nicht sicher'));
    groups = '[]';
    expect(await change([{'art': 'loeschen', 'frage': 2}]), contains('verified: true'));
  });

  test('a required scale: the approval says that Moodle resets ignoring empty submissions', () async {
    moodle.items.add(ZzItem(4, 'multichoicerated', {
      'name': 'ZZ Note', 'label': '', 'required': '0', 'subtype': 'r', 'horizontal': '0',
      'hidenoselect': '1', 'ignoreempty': '1', 'values': '1/schlecht\n5/gut',
    }));
    final a = await stand.mitFreigabe(
        'feedback_aendern', order([{'art': 'frage_aendern', 'frage': 4, 'pflicht': true}]), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('leere Abgaben nicht auswerten'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('a new question that does not end up last is not verified', () async {
    moodle.newItemsAt = 0;
    final answer = await change([{'art': 'frage_neu', 'typ': 'text', 'text': 'ZZ Hinten'}]);
    expect(answer, allOf(contains('verified: false'), contains('Reihenfolge')), reason: answer);
  });

  test('an overview without the number of submissions: unsure, refused', () async {
    moodle.overviewOverride = '<div>nichts</div>';
    expect(await refused([{'art': 'loeschen', 'frage': 2}]), contains('nicht sicher'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('somebody submits during the batch: the second deletion does not happen', () async {
    moodle.afterDelete = () => moodle.completed = 1;
    final answer = await change([
      {'art': 'loeschen', 'frage': 2},
      {'art': 'loeschen', 'frage': 1},
    ]);
    expect(answer, contains('verified: false'));
    expect(moodle.items.map((i) => i.id), [1, 3]);
  });

  test('a dependency the form does not show would be lost: not changed', () async {
    moodle.item(2).fields.addAll({'dependitem': '1', 'dependvalue': 'Gut'});
    // The choices of the question others depend on stay.
    expect(await refused([{'art': 'frage_aendern', 'frage': 1, 'optionen': ['A']}]), contains('Bedingung'));
    final answer = await change([{'art': 'frage_aendern', 'frage': 2, 'text': 'ZZ Neu'}]);
    expect(answer, contains('verified: true'), reason: answer);
    expect(moodle.item(2).fields['dependitem'], '1');
  });

  test('gaps and wrong requests: nothing is asked or written', () async {
    moodle.items.add(ZzItem(4, 'captcha'));
    moodle.items.add(ZzItem(5, 'pagebreak'));
    expect(await stand.ohneFreigabe('feedback_lesen', {'cmid': feedbackCmid}), allOf(contains('[id 4] nicht unterstützt (captcha)'), contains('[id 5] seitenumbruch')));
    for (final (action, part) in <(Map<String, Object?>, String)>[
      ({'art': 'loeschen', 'frage': 5}, 'Seitenumbruch'),
      ({'art': 'frage_neu', 'typ': 'captcha', 'text': 'x'}, 'nicht'),
      ({'art': 'frage_aendern', 'frage': 4, 'text': 'x'}, 'nicht ändern'),
      ({'art': 'frage_neu', 'typ': 'seitenumbruch'}, 'hinter einer Frage'),
      ({'art': 'frage_neu', 'typ': 'auswahl', 'text': 'x', 'optionen': ['a|b']}, 'optionen'),
      ({'art': 'frage_neu', 'typ': 'text', 'text': '<script>x</script>'}, 'Code'),
    ]) {
      expect(await refused([action]), contains(part), reason: '$action');
    }
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a choice Moodle does not offer: nothing is sent', () async {
    final answer = await change([
      {'art': 'frage_neu', 'typ': 'info', 'text': 'x', 'art_der_angabe': 'zeitpunkt'}
    ]);
    expect(answer, contains('art_der_angabe'));
    expect(moodle.schreibversuche, isEmpty);
  });
}
