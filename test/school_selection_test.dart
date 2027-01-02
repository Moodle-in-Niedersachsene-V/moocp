// Federal state and school types (E53): which skills they bring, what survives
// in the settings file, what an earlier version chose, and the query page.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/school_selection_dialog.dart';
import 'package:path/path.dart' as p;

const _vocational = SchoolSelection('niedersachsen', {'bbs'});

void main() {
  late Directory tmp;
  late EinrichtungsUmgebung env;
  late CodexCli codex;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('moocp_school_');
    env = EinrichtungsUmgebung(variablen: {'USERPROFILE': tmp.path, 'HOME': tmp.path});
    codex = CodexCli(env);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void writeSkill(String name, String text) => File(p.join(codex.skillOrdner.path, name, 'SKILL.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  test('a general skill is always wanted, a regional one only for its federal state and school type', () async {
    SkillPaket app(String name) => SkillPaket(name, {'SKILL.md': utf8.encode(name)}, herkunft: SkillHerkunft.app);
    final skills = [app('moodle'), app('bbs-niedersachsen'), app('gymnasium-niedersachsen')];
    Future<List<String>> wanted(SchoolSelection? selection) async {
      final s = await einrichtungPruefen(umgebung: env, skills: skills, selection: selection, gefunden: [codex]);
      return [for (final x in s.gewollt) x.name];
    }

    expect(await wanted(null), ['moodle']);
    expect(await wanted(const SchoolSelection('andere', {'bbs'})), ['moodle']);
    expect(await wanted(const SchoolSelection('niedersachsen', {'andere'})), ['moodle']);
    expect(await wanted(_vocational), ['moodle', 'bbs-niedersachsen']);
    expect(await wanted(const SchoolSelection('niedersachsen', {'bbs', 'gymnasium', 'andere'})),
        ['moodle', 'bbs-niedersachsen', 'gymnasium-niedersachsen']);
  });

  test('a region names a federal state, school types or both; what it leaves out does not matter', () {
    const state = SkillRegion(federalState: 'niedersachsen');
    const type = SkillRegion(schoolTypes: {'gymnasium', 'gesamtschule'});
    const both = SkillRegion(federalState: 'niedersachsen', schoolTypes: {'gymnasium'});
    List<bool> fits(SchoolSelection? s) => [state.matches(s), type.matches(s), both.matches(s)];

    expect(fits(const SchoolSelection('niedersachsen', {'gymnasium', 'bbs'})), [true, true, true]);
    expect(fits(const SchoolSelection('niedersachsen', {'andere'})), [true, false, false]);
    expect(fits(const SchoolSelection('andere', {'gymnasium'})), [false, true, false]);
    expect(fits(const SchoolSelection('andere', {'andere'})), [false, false, false]);
    expect(fits(null), [false, false, false]);
    // „andere“ is the teacher's answer, no value a skill can aim at.
    expect(const SkillRegion(federalState: 'andere').matches(const SchoolSelection('andere', {'andere'})), isFalse);

    expect([state.description, type.description, both.description],
        ['Niedersachsen', 'Gymnasium, Gesamtschule', 'Niedersachsen: Gymnasium']);
  });

  test('the answer survives the settings file, and the former wahlSkills stay for an earlier version', () {
    Einstellungen read(Map<String, dynamic> j) => Einstellungen.aus(j, Einstellungen());
    final written = Einstellungen(
      wahlSkills: {'lernsituation'},
      schoolSelection: const SchoolSelection('niedersachsen', {'grundschule', 'bbs'}),
    ).zuJson();
    final j = jsonDecode(jsonEncode(written)) as Map<String, dynamic>;
    expect(j['wahlSkills'], ['lernsituation']);
    expect([j['federalState'], j['schoolTypes']], ['niedersachsen', ['bbs', 'grundschule']]);
    expect(read(j).schoolSelection!.schoolTypes, {'bbs', 'grundschule'});
    expect(read(j).wahlSkills, {'lernsituation'});

    final missingState = read({'federalState': 'andere', 'schoolTypes': ['gymnasium']}).schoolSelection!;
    expect([missingState.federalState, missingState.schoolTypes], ['andere', {'gymnasium'}]);

    // Never asked or damaged: ask again.
    expect(read({}).schoolSelection, isNull);
    expect(read({'federalState': 'niedersachsen', 'schoolTypes': <String>[]}).schoolSelection, isNull);
    expect(read({'federalState': 'atlantis', 'schoolTypes': ['bbs']}).schoolSelection, isNull);
    expect(read({'federalState': 'niedersachsen', 'schoolTypes': 'bbs'}).schoolSelection, isNull);
  });

  test('whoever used the skill lernsituation has Lower Saxony and vocational schools preselected', () {
    expect(schoolPreselection(env, null), isNull);
    expect(schoolPreselection(env, {'lernsituation'})!.schoolTypes, {'bbs'});

    writeSkill('lernsituation', '---\nname: lernsituation\ndescription: "Eine eigene Anleitung."\n---\n');
    expect(schoolPreselection(env, null), isNull, reason: 'a teacher\'s own skill of that name');

    writeSkill(
      'lernsituation',
      '---\r\nname: lernsituation\r\ndescription: "Handlungsorientierte Lernsituationen für berufsbildende '
          'Schulen entwerfen und ausarbeiten."\r\n---\r\n',
    );
    final preselected = schoolPreselection(env, null)!;
    expect(preselected.federalState, 'niedersachsen');
    expect(preselected.schoolTypes, {'bbs'});
  });

  testWidgets('the query page goes on only with a complete answer', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    SchoolSelection? answer;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answer = await showSchoolSelectionDialog(context, cancelLabel: 'Beenden'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    bool canGoOn() => tester.widget<FilledButton>(find.byKey(const Key('schulauswahl-weiter'))).onPressed != null;

    expect(canGoOn(), isFalse);
    await tester.tap(find.text('Niedersachsen'));
    await tester.pumpAndSettle();
    expect(canGoOn(), isFalse, reason: 'no school type yet');
    final notYet = find.widgetWithText(CheckboxListTile, 'Förderschule (zurzeit noch nicht dabei)');
    expect(tester.widget<CheckboxListTile>(notYet).onChanged, isNull);

    await tester.tap(find.text('Mein Bundesland fehlt'));
    await tester.pumpAndSettle();
    expect(canGoOn(), isFalse, reason: 'the school type counts without a federal state too');
    expect(notYet, findsOneWidget);
    await tester.tap(find.text('Niedersachsen'));
    await tester.pumpAndSettle();

    final missing = find.widgetWithText(CheckboxListTile, 'Meine Schulform fehlt');
    await tester.ensureVisible(missing);
    await tester.tap(missing);
    await tester.pumpAndSettle();
    expect(canGoOn(), isTrue, reason: 'a missing school type is a valid answer');
    expect(find.textContaining('noch keinen Schulform-Skill'), findsOneWidget);

    await tester.tap(find.byKey(const Key('schulauswahl-weiter')));
    await tester.pumpAndSettle();
    expect(answer!.federalState, 'niedersachsen');
    expect(answer!.schoolTypes, {'andere'});
  });
}
