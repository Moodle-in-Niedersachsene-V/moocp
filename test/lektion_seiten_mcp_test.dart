// lektion_lesen and lektion_aendern over MCP against the Moodle double (#389).
// The app never reads attempts. What can destroy answers of learners only
// happens in a lesson the app created hidden in this session.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/lesson_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in werkzeugBasispfade) {
    group(unterBasispfad(basispfad), () => _cases(basispfad));
  }
}

void _cases(String basispfad) {
  late LessonDoppel moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = LessonDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => stand.stoppen());

  /// As if aktivitaet_anlegen had created the lesson, hidden.
  void created() => stand.zugang.selbstAngelegt.add(lessonCmid);

  Map<String, Object?> order(List<Map<String, Object?>> actions) =>
      {'cmid': lessonCmid, 'name': lessonName, 'aktionen': actions};

  Future<String> change(List<Map<String, Object?>> actions) async =>
      (await stand.mitFreigabe('lektion_aendern', order(actions), ja: true)).antwort;

  Future<String> refused(List<Map<String, Object?>> actions) =>
      stand.ohneFreigabe('lektion_aendern', order(actions));

  Future<String> read() => stand.ohneFreigabe('lektion_lesen', {'cmid': lessonCmid});

  test('reading names order, type, text, answers, points and jumps, in both list views', () async {
    for (final mode in ['collapsed', 'full']) {
      moodle.listMode = mode;
      final answer = await read();
      expect(answer, allOf(
          contains('1. [id 1] inhaltsseite „ZZ Start", waagerecht, im_menue'),
          contains('Antwort 1: Weiter · Sprung: nächste (-1)'),
          contains('2. [id 2] multiple_choice „ZZ Frage"'),
          contains('Antwort 1: <p>Rot</p> · Rückmeldung: <p>Richtig</p> · Punkte: 1 · Sprung: nächste (-1)'),
          contains('Antwort 3: <p>Grün</p> · Punkte: 0 · Sprung: Seite „ZZ Start" (1)')),
          reason: answer);
    }
  });

  test('every page type is created and read back, also in an empty lesson', () async {
    moodle.pages.clear();
    final answer = await change([
      {'art': 'seite_neu', 'typ': 'inhaltsseite', 'titel': 'ZZ A & B', 'text': 'Wähle', 'antworten': [
        {'text': 'Los', 'sprung': '@mc'}
      ]},
      {'art': 'seite_neu', 'typ': 'multiple_choice', 'verweis': 'mc', 'titel': 'ZZ MC', 'text': '<p>Wahl?</p>',
        'mehrere_antworten': true, 'antworten': [
          {'text': 'A & B', 'rueckmeldung': 'Ja', 'punkte': 2, 'sprung': 'nächste'},
          {'text': 'C', 'sprung': 'diese'},
        ]},
      {'art': 'seite_neu', 'typ': 'wahr_falsch', 'titel': 'ZZ WF', 'text': 'Stimmt?', 'antworten': [
        {'text': 'Wahr'},
        {'text': 'Falsch', 'sprung': '@mc'},
      ]},
      {'art': 'seite_neu', 'typ': 'kurzantwort', 'titel': 'ZZ Kurz', 'text': 'Wort?', 'regulaere_ausdruecke': true,
        'antworten': [{'text': 'Haus', 'punkte': 1}], 'andere_antworten': {'rueckmeldung': 'Nein', 'sprung': 'ende'}},
      {'art': 'seite_neu', 'typ': 'numerisch', 'titel': 'ZZ Zahl', 'text': 'Wie viel?', 'antworten': [{'text': '3.5:4,5'}]},
      {'art': 'seite_neu', 'typ': 'zuordnung', 'titel': 'ZZ Paare', 'text': 'Ordne', 'antworten': [
        {'text': 'Hund', 'passt': 'bellt'},
        {'text': 'Katze', 'passt': 'miaut'},
      ], 'richtig': {'rueckmeldung': 'Gut', 'punkte': 3}, 'falsch': {'sprung': 'ende'}},
      {'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Frei', 'text': 'Schreib', 'punkte': 5, 'sprung': 'ende'},
      {'art': 'seite_neu', 'typ': 'zweigende'},
      {'art': 'seite_neu', 'typ': 'cluster', 'nach': 0, 'titel': 'ZZ Pool'},
      {'art': 'seite_neu', 'typ': 'clusterende', 'sprung': '@mc'},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    expect([for (final p in moodle.pages) p.qtype], [30, 20, 3, 2, 1, 8, 5, 10, 21, 31]);
    final mc = moodle.pages[2];
    expect(moodle.pages[1].answers.single.jumpto, mc.id);
    expect(moodle.pages[3].answers.last.jumpto, mc.id);
    expect(moodle.pages.last.answers.single.jumpto, mc.id);
    expect(mc.answers.first.answer, '<p>A &amp; B</p>');
    expect(mc.options, {'qoption'});
    expect(moodle.pages[4].answers.last.jumpto, -9);
    expect(moodle.pages.first.title, 'ZZ Pool');
  });

  test('a page at a given place; jumps a form does not offer yet are set afterwards', () async {
    final answer = await change([
      {'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Vorn', 'text': 'x', 'nach': 0, 'sprung': 2},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    expect(moodle.pages.first.title, 'ZZ Vorn');
    expect(moodle.pages.first.answers.single.jumpto, 2);
  });

  test('an existing lesson: texts, points, jumps, new answers and the order change; other answers stay', () async {
    moodle.attempts.add(2);
    final request = order([
      {'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Neu', 'antworten': [
        {'nr': 2, 'text': 'Gelb', 'punkte': 3, 'sprung': 'ende'},
        {'text': 'Lila'},
      ]},
      {'art': 'ordnen', 'reihenfolge': [2, 1]},
    ]);
    final r = await stand.mitFreigabe('lektion_aendern', request, ja: true);
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect(r.anfrage.ab, Bestaetigungen.mittel);
    expect(r.anfrage.punkte.join('\n'), contains('gespeicherte Noten rechnet Moodle nicht neu'));
    expect([for (final p in moodle.pages) p.id], [2, 1]);
    final answers = moodle.page(2).answers;
    expect([for (final a in answers) a.id].take(3), [21, 22, 23]);
    expect([for (final a in answers) a.answer], ['<p>Rot</p>', '<p>Gelb</p>', '<p>Grün</p>', '<p>Lila</p>']);
    expect(answers[1].score, 3);
    expect(answers[1].jumpto, -9);
    expect(moodle.attempts, {2});
  });

  test('deleting and removing is refused in a lesson the app did not create', () async {
    for (final action in <Map<String, Object?>>[
      {'art': 'loeschen', 'seite': 2},
      {'art': 'seite_aendern', 'seite': 2, 'antworten': [{'nr': 1, 'entfernen': true}]},
    ]) {
      final answer = await refused([action]);
      expect(answer, allOf(contains('Abgebrochen, nichts geändert'), contains('/mod/lesson/edit.php?id=401')),
          reason: answer);
    }
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a lesson that was shown meanwhile is no longer untouched', () async {
    created();
    stand.zugang.gezeigt.add(lessonCmid);
    expect(await refused([{'art': 'loeschen', 'seite': 2}]), contains('Abgebrochen, nichts geändert'));
  });

  test('a visible lesson is no longer untouched', () async {
    created();
    moodle.aktivitaet(lessonCmid, 'lesson', lessonName, sichtbar: true);
    expect(await refused([{'art': 'loeschen', 'seite': 2}]), contains('Abgebrochen, nichts geändert'));
  });

  test('a lesson created hidden: removing and deleting asks on every level and is read back', () async {
    created();
    final r = await stand.mitFreigabe(
        'lektion_aendern',
        order([
          {'art': 'seite_aendern', 'seite': 2, 'antworten': [{'nr': 2, 'entfernen': true}]},
          {'art': 'loeschen', 'seite': 1},
        ]),
        ja: true);
    expect(r.anfrage.ab, Bestaetigungen.keine);
    expect(r.anfrage.punkte.join('\n'), contains('samt allen Antworten von Lernenden'));
    expect(r.anfrage.punkte.join('\n'), contains('Sprünge darauf von „ZZ Frage"'));
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect([for (final p in moodle.pages) p.id], [2]);
    expect([for (final a in moodle.page(2).answers) a.answer], ['<p>Rot</p>', '<p>Grün</p>']);
  });

  test('a page with „other answers" below the maximum: every save would recreate that answer', () async {
    moodle.pages.add(ZzPage(3, 1, 'ZZ Kurz', answers: [
      ZzAnswer(31, answer: 'Haus', jumpto: -1),
      ZzAnswer(32, answer: '@#wronganswer#@', jumpto: 0),
    ]));
    final answer = await refused([{'art': 'seite_aendern', 'seite': 3, 'titel': 'ZZ Anders'}]);
    expect(answer, contains('andere Antworten'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a page with „other answers" at a lowered maximum: the save would hit a hidden answer', () async {
    moodle.maxAnswers = 2;
    moodle.pages.add(ZzPage(3, 1, 'ZZ Kurz', answers: [
      for (final (i, a) in ['a', 'b', 'c'].indexed) ZzAnswer(31 + i, answer: a, jumpto: -1),
      ZzAnswer(34, answer: '@#wronganswer#@', jumpto: 0),
    ]));
    final answer = await refused([{'art': 'seite_aendern', 'seite': 3, 'titel': 'ZZ Anders'}]);
    expect(answer, contains('andere Antworten'), reason: answer);
    expect([for (final a in moodle.page(3).answers) a.answer].take(3), ['a', 'b', 'c']);
  });

  test('switches and structure pages hold no answers of learners: allowed in an existing lesson', () async {
    moodle.pages.add(ZzPage(3, 21, 'ZZ Zweigende', answers: [ZzAnswer(31, jumpto: 1)]));
    final r = await stand.mitFreigabe(
        'lektion_aendern',
        order([
          {'art': 'seite_aendern', 'seite': 2, 'mehrere_antworten': true},
          {'art': 'loeschen', 'seite': 3},
        ]),
        ja: true);
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect(r.anfrage.ab, Bestaetigungen.mittel);
    expect(r.anfrage.punkte.join('\n'), allOf(contains('neue Antworten auswertet'), isNot(contains('von Lernenden auf'))));
  });

  test('a button without a jump leads on', () async {
    final answer = await change([
      {'art': 'seite_neu', 'typ': 'inhaltsseite', 'titel': 'ZZ Mehr', 'text': 'x', 'antworten': [{'text': 'Weiter'}]},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    expect(moodle.pages.last.answers.single.jumpto, -1);
  });

  test('what Moodle will refuse is refused before the first page is written', () async {
    final first = {'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Eins', 'text': 'x'};
    expect(await refused([first, {'art': 'seite_neu', 'typ': 'multiple_choice', 'titel': 'a', 'text': 'b', 'antworten': [
      for (var i = 0; i < 5; i++) {'text': '$i'}
    ]}]), contains('maxanswers'));
    moodle.pages.clear();
    expect(await refused([{'art': 'seite_neu', 'typ': 'zweigende'}]), contains('nie am Anfang'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('removing the first of all answers and adding one: the others move up with their jumps', () async {
    created();
    moodle.maxAnswers = 3;
    final answer = await change([
      {'art': 'seite_aendern', 'seite': 2, 'antworten': [
        {'nr': 1, 'entfernen': true},
        {'nr': 3, 'rueckmeldung': 'Nein'},
        {'text': 'Lila', 'sprung': 'ende'},
      ]},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    final answers = moodle.page(2).answers;
    expect([for (final a in answers) (a.answer, a.jumpto)], [('<p>Blau</p>', 0), ('<p>Grün</p>', 1), ('<p>Lila</p>', -9)]);
    expect(answers[1].response, '<p>Nein</p>');
  });

  test('a jump the form cannot show is not overwritten silently', () async {
    moodle.page(2).answers[2].jumpto = 999;
    expect(await read(), contains('Ziel, das Moodle hier nicht mehr anbietet'));
    final answer = await change([{'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Anders'}]);
    expect(answer, contains('Sprung, den das Formular nicht mehr zeigt'), reason: answer);
    expect(moodle.page(2).answers[2].jumpto, 999);
    final fixed = await change([
      {'art': 'seite_aendern', 'seite': 2, 'titel': 'ZZ Anders', 'antworten': [{'nr': 3, 'sprung': 'ende'}]}
    ]);
    expect(fixed, contains('verified: true'), reason: fixed);
  });

  test('a lost jump of a page without answers or of „wrong" is not overwritten either', () async {
    moodle.pages.addAll([
      ZzPage(3, 10, 'ZZ Frei', answers: [ZzAnswer(31, jumpto: 999)]),
      ZzPage(4, 5, 'ZZ Paare', answers: [
        ZzAnswer(41, jumpto: -1),
        ZzAnswer(42, jumpto: 999),
        ZzAnswer(43, answer: '<p>a</p>', response: 'b'),
        ZzAnswer(44, answer: '<p>c</p>', response: 'd'),
      ]),
    ]);
    for (final page in [3, 4]) {
      final answer = await change([{'art': 'seite_aendern', 'seite': page, 'titel': 'ZZ Anders'}]);
      expect(answer, contains('Sprung, den das Formular nicht mehr zeigt'), reason: answer);
    }
    final fixed = await change([
      {'art': 'seite_aendern', 'seite': 3, 'sprung': 'ende'},
      {'art': 'seite_aendern', 'seite': 4, 'falsch': {'sprung': 'diese'}},
    ]);
    expect(fixed, contains('verified: true'), reason: fixed);
  });

  test('points need custom scoring; code, images and unknown types are refused', () async {
    moodle.custom = false;
    expect(await refused([{'art': 'seite_aendern', 'seite': 2, 'antworten': [{'nr': 1, 'punkte': 2}]}]),
        contains('custom'));
    expect(await refused([{'art': 'seite_aendern', 'seite': 2, 'text': '<p onclick="x()">a</p>'}]), contains('Code'));
    expect(await refused([{'art': 'seite_aendern', 'seite': 2, 'text': '<p><img src="@@PLUGINFILE@@/a.png"></p>'}]),
        contains('Bilder und Dateien'));
    expect(await refused([{'art': 'seite_neu', 'typ': 'lueckentext', 'titel': 'a', 'text': 'b'}]), contains('typ'));
    expect(await refused([{'art': 'seite_aendern', 'seite': 9, 'titel': 'a'}]), contains('gibt es nicht'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a new page that does not end up where asked is not verified', () async {
    moodle.newPagesFirst = true;
    final answer = await change([{'art': 'seite_neu', 'typ': 'freitext', 'titel': 'ZZ Hinten', 'text': 'x'}]);
    expect(answer, allOf(contains('verified: false'), contains('nicht am Ende')), reason: answer);
  });

  test('a success that changes nothing is not verified', () async {
    moodle.schreibenOhneWirkung = true;
    final answer = await change([{'art': 'seite_aendern', 'seite': 1, 'titel': 'ZZ Anders'}]);
    expect(answer, contains('verified: false'), reason: answer);
  });
}
