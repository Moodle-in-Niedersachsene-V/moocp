// What moocp remembers about the teacher (E54): the consent gate, partial
// changes, operator lists, a damaged file, the log and the settings page.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung/school_selection.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/teacher_memory.dart';
import 'package:moocp/teacher_memory_section.dart';
import 'package:path/path.dart' as p;

import 'mcp_client.dart';

void main() {
  late Directory folder;
  late TeacherMemoryStore store;
  late Protokoll log;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('teacher-memory-');
    store = TeacherMemoryStore(File(p.join(folder.path, 'teacher-memory.json')));
    log = Protokoll();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  group('tools', () {
    late McpDienst server;
    late McpTestClient client;

    setUp(() async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final settings = Einstellungen()..schoolSelection = const SchoolSelection('niedersachsen', {'grundschule'});
      server = McpDienst(
        settings,
        MoodleZugang(log),
        log,
        Freigaben(log),
        '',
        profil: Profil(kennung: 'test', name: 'Test', adresse: 'https://moodle.schule.example', port: port, mcpName: 'test'),
        teacherMemory: store,
      );
      await server.starten();
      client = McpTestClient(port);
      await client.initialize();
    });
    tearDown(() async {
      await client.schliessen();
      await server.stoppen();
    });

    Future<String> read([Map<String, Object?> args = const {}]) => client.tool('lehrkraft_lesen', args);
    Future<String> remember(Map<String, Object?> args) => client.tool('lehrkraft_merken', args);

    test('without consent nothing is written or read', () async {
      expect(await read(), allOf(contains('Grundschule (id grundschule)'), contains('Zustimmung zum Merken: ungefragt')));
      expect(await remember({'art': 'angaben', 'faecher': ['Mathematik']}), contains('nichts gespeichert'));
      expect(store.file.existsSync(), isFalse);

      // Stored by the teacher, then consent withdrawn: kept, but not handed out.
      await remember({'art': 'zustimmung', 'zustimmung': 'ja'});
      await remember({'art': 'angaben', 'faecher': ['Mathematik']});
      expect(await remember({'art': 'zustimmung', 'zustimmung': 'nein'}), contains('noch gespeichert'));
      expect(await read(), isNot(contains('Mathematik')));
      expect(store.read().subjects, ['Mathematik']);
    });

    test('partial change, replacing and deleting a list, and a log without contents', () async {
      await remember({'art': 'zustimmung', 'zustimmung': 'ja'});
      await remember({'art': 'angaben', 'faecher': ['Mathematik'], 'arbeitsweise': 'Wochenplan'});
      await remember({'art': 'angaben', 'faecher': ['Deutsch']});
      expect(await read(), allOf(contains('Fächer: Deutsch'), contains('Arbeitsweise: Wochenplan')));

      final list = {'art': 'operatorenliste', 'fach': 'Deutsch', 'schulform': 'gymnasium', 'quelle': 'Beispielquelle', 'stand': '2025', 'text': 'Altwortlaut'};
      expect(await remember(list), contains('angelegt'));
      expect(await remember({...list, 'fach': 'deutsch', 'text': 'Neuwortlaut'}), contains('ersetzt'));
      expect(await read({'fach': 'Deutsch', 'schulform': 'gymnasium'}), allOf(contains('Neuwortlaut'), isNot(contains('Altwortlaut'))));
      await remember({'art': 'loeschen', 'angabe': 'operatorenliste', 'fach': 'Deutsch', 'schulform': 'gymnasium'});
      expect(store.read().operatorLists, isEmpty);

      final lines = log.eintraege.map((e) => e.text).join('\n');
      expect(lines, contains('lehrkraft_merken(art: operatorenliste)'));
      for (final content in ['Mathematik', 'Deutsch', 'deutsch', 'Wochenplan', 'Beispielquelle', 'wortlaut']) {
        expect(lines, isNot(contains(content)));
      }
    });

    test('a damaged file is reported and left as it is', () async {
      store.file.writeAsStringSync('{"version": 1, "consent": "ja"');
      expect(await read(), contains('beschädigt'));
      expect(await remember({'art': 'zustimmung', 'zustimmung': 'ja'}), contains('beschädigt'));
      expect(store.file.readAsStringSync(), '{"version": 1, "consent": "ja"');
    });

    test('plugins get neither tool', () async {
      final result = await server.eingebautAufrufen('lehrkraft_lesen', {}, abbruch: Future.any([]), aufrufer: 'Beispiel');
      expect(result.fehlgeschlagen, isTrue);
    });
  });

  testWidgets('settings: consent, details, lists and deleting everything; typed text survives a change by the AI', (
    tester,
  ) async {
    store.update(
      (m) => m.withOperatorList(
        OperatorList(subject: 'Deutsch', schoolType: 'gymnasium', source: 'Beispielquelle', asOf: '2025', text: 'Wortlaut'),
      ),
    );
    final form = TeacherMemoryForm(store);
    addTearDown(form.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: SingleChildScrollView(child: TeacherMemorySection(form: form, log: log)))),
    );

    await tester.tap(find.byKey(const Key('memory-consent')));
    await tester.pump();
    expect(store.read().consent, MemoryConsent.ja);

    await tester.enterText(find.byKey(const Key('memory-subjects')), 'Mathematik');
    store.update((m) => m.withDetails(subjects: ['Sport']));
    await tester.pump();
    expect(find.text('Mathematik'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('memory-save'))).onPressed, isNull);
    expect(() => form.save(), throwsA(isA<TeacherMemoryException>()));
    expect(store.read().subjects, ['Sport']);
    await tester.tap(find.text('Meine Eingabe speichern'));
    await tester.pump();
    expect(store.read().subjects, ['Mathematik']);

    await tester.tap(find.text('Deutsch · Gymnasium'));
    await tester.pumpAndSettle();
    expect(find.text('Wortlaut'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('memory-delete-all')));
    await tester.tap(find.byKey(const Key('memory-delete-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memory-confirm')));
    await tester.pumpAndSettle();
    expect(store.read().hasContent, isFalse);
    expect(store.read().consent, MemoryConsent.ja);
  });
}
