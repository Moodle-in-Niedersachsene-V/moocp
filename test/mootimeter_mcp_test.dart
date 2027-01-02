import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/positivliste/mootimeter.dart';
import 'package:moocp/moodle/sperrliste.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 104;
const _instance = 17;
const _name = 'ZZ Live-Umfrage';

class _FakeOption {
  _FakeOption(this.id, this.text);

  final int id;
  String text;
  bool isCorrect = false;
}

class _FakePage {
  _FakePage({
    required this.id,
    required this.tool,
    required this.visible,
    this.question = '',
    this.anonymous = false,
    this.anonymousLocked = false,
    this.ignoreAnonymousWrite = false,
    List<_FakeOption>? options,
  }) : options = options ?? [];

  final int id;
  final String tool;
  bool visible;
  String question;
  bool anonymous;
  bool anonymousLocked;
  bool ignoreAnonymousWrite;
  int visualization = 2;
  int maxAnswers = 1;
  int maxInputs = 0;
  bool allowDuplicates = false;
  bool resultsVisible = false;
  bool correctionVisible = false;
  final List<_FakeOption> options;
}

class _MootimeterDouble extends MoodleDoppel {
  _MootimeterDouble() : super(basispfad: '/schule') {
    aktivitaet(_cmid, 'mootimeter', _name);
    modeditZusatz[_cmid] = () =>
        '<input type="hidden" name="instance" value="$_instance">';

    // Course page reflects $USER->editing via body class and handles edit=1/0.
    seiten['/course/view.php'] = (q) {
      if (q['edit'] == '1') {
        editing = true;
        editHistory.add(1);
      } else if (q['edit'] == '0') {
        editing = false;
        editHistory.add(0);
      }
      final cls = editing
          ? 'course-${MoodleDoppel.kurs} editing'
          : 'course-${MoodleDoppel.kurs}';
      return '<html><body class="$cls"></body></html>';
    };

    lesedienste[mootimeterPagesListService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {
          'code': code,
          'string': 'SECRET_STACKTRACE_SHOULD_NOT_LEAK',
          'pagelist': '',
        };
      }
      final pagelist = {
        'pageid': args['pageid'],
        'cmid': _cmid,
        'instance': _instance,
        if (editing) 'isediting': true,
        'pageslist': [
          for (var i = 0; i < pages.length; i++)
            {
              'toolicon':
                  '$basis/mod/mootimeter/tools/${pages[i].tool}/pix/${pages[i].tool}-white.svg',
              'active': '',
              'pageunvisible': pages[i].visible ? '' : 'pageunvisible',
              'pageid': pages[i].id,
              'pagenumber': i + 1,
              'width': '35px',
              'cmid': _cmid,
              'id': 'mtmt_page_${pages[i].id}',
              'tooltip': pages[i].question,
            },
        ],
      };
      return {'code': 200, 'string': 'ok', 'pagelist': jsonEncode(pagelist)};
    };

    lesedienste[mootimeterPageParamsService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {
          'code': code,
          'string': 'SECRET_STACKTRACE_IN_PAGEPARAMS',
          'pageparams': '',
        };
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      final params = <String, Object?>{
        'pageid': page.id,
        // Realistic plugin payload: pagecontent carries the logged-in user's
        // own answer/selection, which MUST be stripped by MoodleDienst.
        'pagecontent': {
          'template': 'mootimetertool_quiz/view_content',
          'answers': [
            {
              'pill': 'SENSITIVE_OWN_ANSWER_LEAK',
              'userfullname': 'Max Mustermann',
            },
          ],
          'answeroptions': {
            'rb': [
              {
                'rb_with_label_text': 'Option A',
                'rb_with_label_checked': 'checked',
              },
            ],
          },
        },
        'contentmenu': {
          'icon-eye': {'icon': page.resultsVisible ? 'fa-eye' : 'fa-eye-slash'},
          if (page.tool == 'quiz')
            'icon-check': {
              'icon': page.correctionVisible ? 'fa-check-square-o' : 'fa-square-o',
            },
        },
        if (editing) 'colsettings': _colsettingsFor(page),
      };
      return {'code': 200, 'string': 'ok', 'pageparams': jsonEncode(params)};
    };

    schreibdienste[mootimeterAddPageService] = (args) {
      final tool = args['tool'] as String;
      // Plugin sets $USER->editing = true and uses default_new_page_visibility.
      editing = true;
      final id = _nextPageId++;
      final page = _FakePage(
        id: id,
        tool: tool,
        visible: defaultNewPageVisible,
        options: tool == 'poll' || tool == 'quiz'
            ? [
                _FakeOption(_nextOptionId++, ''),
                _FakeOption(_nextOptionId++, ''),
              ]
            : [],
      );
      pages.add(page);
      return {'pageid': id, 'cmid': _cmid};
    };

    schreibdienste[mootimeterStorePageDetailsService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {'code': code, 'string': 'SECRET_SERVER_ERROR'};
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      if (args['inputname'] == 'visible') {
        page.visible = args['inputvalue'] == '1';
      }
      return {'code': 200, 'string': 'ok'};
    };

    schreibdienste[mootimeterStoreSettingService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {'code': code, 'string': 'SECRET_STORE_SETTING_TRACE'};
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      final key = args['inputname'] as String;
      final val = args['inputvalue'] as String;
      switch (key) {
        case 'question':
          page.question = val;
        case 'anonymousmode':
          if (!page.anonymousLocked && !page.ignoreAnonymousWrite) {
            page.anonymous = val == '1';
          }
        case 'maxanswersperuser':
          page.maxAnswers = int.parse(val);
        case 'maxinputsperuser':
          page.maxInputs = int.parse(val);
        case 'allowduplicateanswers':
          page.allowDuplicates = val == '1';
      }
      return {'code': 200, 'string': 'ok'};
    };

    schreibdienste[mootimeterQuizNewOptionService] = (args) {
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      final id = _nextOptionId++;
      page.options.add(_FakeOption(id, ''));
      return {'aoid': id};
    };

    schreibdienste[mootimeterQuizStoreOptionTextService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {'code': code, 'string': 'SECRET_OPTION_TRACE'};
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      final dataset = jsonDecode(args['thisDataset'] as String) as Map;
      final aoid = dataset['aoid'] as int;
      page.options.firstWhere((o) => o.id == aoid).text =
          args['inputvalue'] as String;
      return {'code': 200, 'string': 'ok'};
    };

    schreibdienste[mootimeterQuizStoreOptionCorrectService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {'code': code, 'string': 'SECRET_CORRECT_TRACE'};
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      final dataset = jsonDecode(args['thisDataset'] as String) as Map;
      final aoid = dataset['aoid'] as int;
      page.options.firstWhere((o) => o.id == aoid).isCorrect =
          args['inputvalue'] == '1';
      return {'code': 200, 'string': 'ok'};
    };

    schreibdienste[mootimeterQuizStoreVisualizationService] = (args) {
      if (failNextCode != null) {
        final code = failNextCode!;
        failNextCode = null;
        return {'code': code, 'string': 'SECRET_VISU_TRACE'};
      }
      final page = pages.firstWhere((p) => p.id == args['pageid']);
      page.visualization = args['visuid'] as int;
      return {'code': 200, 'string': 'ok'};
    };
  }

  bool editing = false;
  bool defaultNewPageVisible = true;
  int? failNextCode;
  final List<int> editHistory = [];
  int _nextPageId = 41;
  int _nextOptionId = 201;
  final List<_FakePage> pages = [];

  Map<String, Object?> _colsettingsFor(_FakePage page) {
    if (page.tool == 'wordcloud') {
      return {
        'template': 'mootimetertool_wordcloud/view_settings',
        'pageid': page.id,
        'page_visibility-eye': {
          'icon': page.visible ? 'fa-eye' : 'fa-eye-slash',
        },
        'question': {'mtm-input-value': page.question},
        'maxinputsperuser': {'value': '${page.maxInputs}'},
        'settings': {
          'allowduplicateanswers': {
            'cb_with_label_checked': page.allowDuplicates ? 'checked' : '',
          },
          'anonymousmode': {
            'cb_with_label_checked': page.anonymous ? 'checked' : '',
            if (page.anonymousLocked) 'cb_with_label_disabled': 'disabled',
          },
        },
      };
    }
    final checkedAnon = [
      if (page.anonymous) 'checked',
      if (page.anonymousLocked) 'disabled',
    ].join(' ');
    return {
      'template': 'mootimetertool_quiz/view_settings',
      'ispoll': page.tool == 'poll',
      'pageid': page.id,
      'page_visibility-eye': {
        'icon': page.visible ? 'fa-eye' : 'fa-eye-slash',
      },
      'question': {'mtm-input-value': page.question},
      'answeroptions': [
        for (final opt in page.options)
          {
            'aoid': opt.id,
            'ispoll': page.tool == 'poll',
            'mtm-input-value': opt.text,
            'mtm-cb-without-label-checked': opt.isCorrect ? 'checked' : '',
          },
      ],
      'visualization': [
        for (final id in [1, 2, 4])
          {
            'mtm-button-icon-id': 'visualization_$id',
            'mtm-button-icon-active': page.visualization == id,
          },
      ],
      'maxanswers': {'value': '${page.maxAnswers}'},
      'anonymousmode': {'cb_with_label_checked': checkedAnon},
    };
  }
}

void main() {
  group('Mootimeter privacy and allowlist boundaries (A1, E3)', () {
    test('blocks /mod/mootimeter/ pages and forbidden AJAX services', () {
      final access = MoodleZugang(Protokoll());
      for (final path in [
        '/mod/mootimeter/view.php?id=104',
        '/mod/mootimeter/index.php?id=12',
        '/lib/ajax/service.php?sesskey=k&info=mod_mootimeter_delete_page',
        '/lib/ajax/service.php?sesskey=k&info=mod_mootimeter_delete_all_answers',
        '/lib/ajax/service.php?sesskey=k&info=mod_mootimeter_get_mootimeterstate',
        '/lib/ajax/service.php?sesskey=k&info=mootimetertool_quiz_get_answers',
        '/lib/ajax/service.php?sesskey=k&info=mootimetertool_quiz_remove_answeroption',
        '/lib/ajax/service.php?sesskey=k&info=mootimetertool_wordcloud_get_answers',
      ]) {
        expect(gesperrt(Uri.parse('https://m.example$path')), isTrue, reason: path);
      }

      bool serviceAllowed(String name, Map<String, Object?> args) => access.erlaubt(
            'POST',
            Uri.parse('https://m.example/lib/ajax/service.php?sesskey=k&info=$name'),
            null,
            jsonEncode([
              {'index': 0, 'methodname': name, 'args': args},
            ]),
          );

      // A1: get_pagecontentparams MUST reject any non-empty dataset.
      expect(
        serviceAllowed(mootimeterPageParamsService, {
          'pageid': 41,
          'cmid': _cmid,
          'dataset': '',
        }),
        isTrue,
      );
      for (final badDataset in [
        '{"r":1}',
        '{"o":1}',
        '{"action":"showresults"}',
        '{"action":"showansweroverview"}',
      ]) {
        expect(
          serviceAllowed(mootimeterPageParamsService, {
            'pageid': 41,
            'cmid': _cmid,
            'dataset': badDataset,
          }),
          isFalse,
          reason: 'dataset $badDataset must be rejected',
        );
      }

      // store_page_details may only hide (visible=0) or set title.
      expect(
        serviceAllowed(mootimeterStorePageDetailsService, {
          'pageid': 41,
          'inputname': 'visible',
          'inputvalue': '0',
          'thisDataset': '',
        }),
        isTrue,
      );
      expect(
        serviceAllowed(mootimeterStorePageDetailsService, {
          'pageid': 41,
          'inputname': 'visible',
          'inputvalue': '1',
          'thisDataset': '',
        }),
        isFalse,
      );
      expect(
        serviceAllowed(mootimeterStorePageDetailsService, {
          'pageid': 41,
          'inputname': 'sortorder',
          'inputvalue': '1',
          'thisDataset': '',
        }),
        isFalse,
      );
      expect(
        serviceAllowed(mootimeterAddPageService, {
          'tool': 'unknown',
          'instance': _instance,
        }),
        isFalse,
      );
    });
  });

  group('Mootimeter MCP workflow under /schule (#868)', () {
    test('creates hidden anonymous poll page, hides despite admin default, strips own answers', () async {
      final server = _MootimeterDouble();
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      final created = await stand.mitFreigabe(
        'mootimeter_seite_setzen',
        {
          'cmid': _cmid,
          'name': _name,
          'modus': 'poll',
          'frage': 'Wie sicher fühlst du dich im Thema?',
          'darstellung': 'saeulen',
          'max_antworten': 2,
          'optionen': [
            {'text': 'Sehr sicher'},
            {'text': 'Geht so'},
            {'text': 'Unsicher'},
          ],
        },
        ja: true,
      );

      expect(created.antwort, contains('verified: true'));
      expect(created.antwort, contains('verborgen angelegt'));
      expect(server.editing, isFalse, reason: 'editing mode must be restored');
      expect(server.pages, hasLength(1));
      final page = server.pages.single;
      expect(page.visible, isFalse, reason: 'new page must be hidden immediately');
      expect(page.anonymous, isTrue, reason: 'anonymous mode is the default');
      expect(page.visualization, 1);
      expect(page.maxAnswers, 2);
      expect(page.options.map((o) => o.text), ['Sehr sicher', 'Geht so', 'Unsicher']);

      final readJson = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      expect(readJson, isNot(contains('SENSITIVE_OWN_ANSWER_LEAK')));
      expect(readJson, isNot(contains('Max Mustermann')));
      final decoded = jsonDecode(readJson) as Map<String, Object?>;
      expect(decoded['unterstuetzte_modi'], contains('poll'));
      final pages = decoded['seiten'] as List;
      expect(pages, hasLength(1));
      final readPage = pages.single as Map<String, Object?>;
      expect(readPage['verborgen'], isTrue);
      expect(readPage['anonym'], isTrue);
      expect(readPage['darstellung'], 'saeulen');
      expect(readPage['max_antworten'], 2);
    });

    test('blocks anonymous change when locked and blocks option removal', () async {
      final server = _MootimeterDouble();
      server.pages.add(
        _FakePage(
          id: 41,
          tool: 'poll',
          visible: false,
          question: 'Alte Frage',
          anonymous: true,
          anonymousLocked: true,
          options: [_FakeOption(201, 'A'), _FakeOption(202, 'B')],
        ),
      );
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      final readJson = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      final readPage = ((jsonDecode(readJson) as Map)['seiten'] as List).single as Map;
      expect(readPage['anonym_gesperrt'], isTrue);

      final anonError = await stand.ohneFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'seite': 41,
        'anonym': false,
      });
      expect(anonError, contains('bereits Antworten vorliegen'));

      final removeError = await stand.ohneFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'seite': 41,
        'optionen': [
          {'text': 'Nur noch eine'},
        ],
      });
      expect(removeError, contains('nicht entfernen'));
    });

    test('asks even without approvals before answered options get new texts', () async {
      final server = _MootimeterDouble();
      server.pages.add(
        _FakePage(
          id: 41,
          tool: 'poll',
          visible: false,
          question: 'Frage',
          anonymous: true,
          anonymousLocked: true,
          options: [_FakeOption(201, 'A'), _FakeOption(202, 'B')],
        ),
      );
      final stand = await SchreibPruefstand.starten(server, stufe: Bestaetigungen.keine);
      addTearDown(stand.stoppen);

      final result = await stand.mitFreigabe(
        'mootimeter_seite_setzen',
        {
          'cmid': _cmid,
          'name': _name,
          'seite': 41,
          'optionen': [
            {'text': 'B'},
            {'text': 'A'},
          ],
        },
        ja: false,
      );
      expect(result.antwort, isNot(contains('verified: true')));
      expect(server.pages.single.options.first.text, 'A');
    });

    test('reports verified: false if server silently ignores anonymousmode change', () async {
      final server = _MootimeterDouble();
      server.pages.add(
        _FakePage(
          id: 41,
          tool: 'poll',
          visible: false,
          question: 'Frage',
          anonymous: false,
          ignoreAnonymousWrite: true,
          options: [_FakeOption(201, 'A'), _FakeOption(202, 'B')],
        ),
      );
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      final result = await stand.mitFreigabe(
        'mootimeter_seite_setzen',
        {
          'cmid': _cmid,
          'name': _name,
          'seite': 41,
          'anonym': true,
        },
        ja: true,
      );
      expect(result.antwort, contains('verified: false'));
      expect(result.antwort, contains('Anonymmodus weicht ab'));
    });

    test('checks in-payload error code 500 and 403 without leaking stacktrace or unknown fields', () async {
      final server = _MootimeterDouble();
      server.pages.add(
        _FakePage(
          id: 41,
          tool: 'poll',
          visible: false,
          question: 'Frage',
          anonymous: true,
          options: [_FakeOption(201, 'A'), _FakeOption(202, 'B')],
        ),
      );
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      server.failNextCode = 500;
      final readError = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      expect(readError, contains('Fehlercode 500'));
      expect(readError, isNot(contains('SECRET_STACKTRACE')));
      expect(stand.protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains('SECRET_STACKTRACE')));

      server.failNextCode = 403;
      final forbiddenError = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      expect(forbiddenError, contains('403'));
      expect(forbiddenError, isNot(contains('SECRET_STACKTRACE')));
      expect(stand.protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains('SECRET_STACKTRACE')));
    });

    test('creates hidden anonymous wordcloud page and rejects poll-only options (#871)', () async {
      final server = _MootimeterDouble();
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      final created = await stand.mitFreigabe(
        'mootimeter_seite_setzen',
        {
          'cmid': _cmid,
          'name': _name,
          'modus': 'wordcloud',
          'frage': 'Welche Begriffe verbindest du mit VLANs?',
          'max_eingaben': 3,
          'doppelte_erlaubt': true,
        },
        ja: true,
      );

      expect(created.antwort, contains('verified: true'));
      expect(server.pages, hasLength(1));
      final page = server.pages.single;
      expect(page.tool, 'wordcloud');
      expect(page.visible, isFalse);
      expect(page.anonymous, isTrue);
      expect(page.maxInputs, 3);
      expect(page.allowDuplicates, isTrue);

      final readJson = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      expect(readJson, isNot(contains('SENSITIVE_OWN_ANSWER_LEAK')));
      final decoded = jsonDecode(readJson) as Map<String, Object?>;
      expect(decoded['unterstuetzte_modi'], containsAll(['poll', 'wordcloud']));
      final readPage = (decoded['seiten'] as List).single as Map<String, Object?>;
      expect(readPage['modus'], 'wordcloud');
      expect(readPage['max_eingaben'], 3);
      expect(readPage['doppelte_erlaubt'], isTrue);

      final badArgs = await stand.ohneFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'modus': 'wordcloud',
        'frage': 'Test',
        'optionen': [
          {'text': 'A'},
          {'text': 'B'},
        ],
      });
      expect(badArgs, contains('gelten nicht für den Modus wordcloud'));
    });

    test('creates hidden anonymous live quiz with correct answer and keeps correction off (#872)', () async {
      final server = _MootimeterDouble();
      final stand = await SchreibPruefstand.starten(server);
      addTearDown(stand.stoppen);

      final created = await stand.mitFreigabe(
        'mootimeter_seite_setzen',
        {
          'cmid': _cmid,
          'name': _name,
          'modus': 'quiz',
          'frage': 'Auf welcher Schicht arbeitet ein Switch?',
          'darstellung': 'balken',
          'optionen': [
            {'text': 'Schicht 1 (Bitübertragung)', 'richtig': false},
            {'text': 'Schicht 2 (Sicherung)', 'richtig': true},
            {'text': 'Schicht 3 (Vermittlung)', 'richtig': false},
          ],
        },
        ja: true,
      );

      expect(created.antwort, contains('verified: true'));
      expect(created.anfrage.punkte.join('\n'), contains('Auflösung bleiben aus'));
      expect(server.pages, hasLength(1));
      final page = server.pages.single;
      expect(page.tool, 'quiz');
      expect(page.visible, isFalse);
      expect(page.anonymous, isTrue);
      expect(page.correctionVisible, isFalse);
      expect(page.options.map((o) => o.isCorrect), [false, true, false]);

      final readJson = await stand.ohneFreigabe('mootimeter_lesen', {'cmid': _cmid});
      final decoded = jsonDecode(readJson) as Map<String, Object?>;
      expect(decoded['unterstuetzte_modi'], containsAll(['poll', 'wordcloud', 'quiz']));
      final readPage = (decoded['seiten'] as List).single as Map<String, Object?>;
      expect(readPage['modus'], 'quiz');
      expect(readPage['aufloesung_freigegeben'], isFalse);
      final readOptions = (readPage['optionen'] as List).cast<Map>();
      expect(readOptions.map((o) => o['richtig']), [false, true, false]);

      final missingCorrect = await stand.ohneFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'modus': 'quiz',
        'frage': 'Ohne richtige Antwort?',
        'optionen': [
          {'text': 'A', 'richtig': false},
          {'text': 'B', 'richtig': false},
        ],
      });
      expect(missingCorrect, contains('mindestens eine richtige Antwort'));

      // A typo fix without "richtig" keeps the marks and published results.
      page.resultsVisible = true;
      final typo = await stand.mitFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'seite': page.id,
        'optionen': [
          {'text': 'Schicht 1'},
          {'text': 'Schicht 2'},
          {'text': 'Schicht 3'},
        ],
      }, ja: true);
      expect(typo.antwort, contains('verified: true'), reason: typo.antwort);
      expect(page.options.map((o) => o.isCorrect), [false, true, false]);

      final pollWithCorrect = await stand.ohneFreigabe('mootimeter_seite_setzen', {
        'cmid': _cmid,
        'name': _name,
        'modus': 'poll',
        'frage': 'Umfrage mit richtig?',
        'optionen': [
          {'text': 'A', 'richtig': true},
          {'text': 'B'},
        ],
      });
      expect(pollWithCorrect, contains('gilt nur für den Modus quiz'));
    });
  });
}
