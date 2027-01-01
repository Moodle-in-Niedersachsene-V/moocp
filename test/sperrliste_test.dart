// Offline prüfbar: die Sperrliste. Die Fälle stammen aus der Prüfung der
// Browser-Skills (pruefe-sperrliste.cjs); dazu die Dateibereiche unter
// pluginfile.php und die Gegenprobe gegen die Positivliste der App.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/browserliste.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/lernlandkarte_editor.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/positivliste/attendance.dart';
import 'package:moocp/moodle/positivliste/glossar.dart';
import 'package:moocp/moodle/sperrliste.dart';
import 'package:moocp/plugin/moodle_lesen.dart' show PluginAufrufer;
import 'package:moocp/protokoll.dart';

const mussSperren = [
  '/mod/stickynotes/view.php?id=7',
  '/mod/stickynotes/note.php?id=7&action=edit&note=3',
  '/mod/stickynotes/column.php?id=7&action=delete&column=2',
  '/mod/stickynotes/export_csv.php?id=7',
  '/lib/ajax/service.php?sesskey=x&info=mod_stickynotes_get_notes_column_select',
  '/lib/ajax/service.php?sesskey=x&info=mod_stickynotes_changing_note_position',
  '/blocks/completion_progress/overview.php?instanceid=7&courseid=12',
  '/blocks/completion_progress/overview.php',
  '/lib/ajax/service.php?sesskey=x&info=block_completion_progress_get_blockinstance_data',
  // Befragung (#26): offen ist nur die Fragenübersicht; alles andere der
  // Aktivität kann Antworten, Antwortende oder Antwortstände zeigen.
  '/mod/questionnaire/view.php?id=7',
  '/mod/questionnaire/report.php?instance=7',
  '/mod/questionnaire/myreport.php?instance=7&user=45',
  '/mod/questionnaire/show_nonrespondents.php?id=7',
  '/mod/questionnaire/complete.php?id=7',
  '/mod/questionnaire/print.php?rid=1',
  '/mod/questionnaire/preview.php?id=7',
  '/mod/questionnaire/feedback.php?id=7',
  '/mod/questionnaire/grade.php?id=7',
  '/mod/questionnaire/index.php?id=43',
  '/mod/questionnaire/export.php?id=7',
  '/mod/questionnaire/qsettings.php?id=7',
  '/mod/questionnaire/fbsections.php?id=7',
  '/pluginfile.php/12/mod_questionnaire/response_file/3/blatt.pdf',
  '/mod/assign/view.php?id=123&action=grading',
  '/mod/assign/view.php?id=123&action=grader&userid=45',
  '/mod/assign/grader.php?id=123',
  '/mod/assign/grade.php?id=123&userid=45',
  '/grade/report/grader/index.php?id=43',
  // Der Notenbereich bleibt gesperrt; die Ausnahme gilt nur den drei
  // Definitionsseiten und dort nur der Regel /grade/.
  '/grade/edit/tree/index.php?id=43',
  '/grade/grading/form/rubric/preview.php?areaid=424',
  '/grade/grading/index.php?areaid=424',
  '/grade/grading/manage.php?contextid=11591&action=grading',
  '/grade/grading/form/rubric/edit.php?areaid=424&action=grader&userid=45',
  // Letter steps (#568): only the one address the app needs is open.
  '/grade/edit/letter/index.php',
  '/grade/edit/letter/index.php?id=51',
  '/grade/edit/letter/index.php?id=0&edit=1',
  '/grade/edit/letter/index.php?edit=1&id=51',
  '/grade/edit/letter/index.php?id=51&edit=1&userid=45',
  '/grade/edit/letter/index.php?id=51&edit=1&action=grading',
  '/grade/edit/letter/edit_form.php?id=51&edit=1',
  '/grade/edit/letter/index.php/grade/report/user/index.php?id=51&edit=1',
  '/grade/report/user/index.php?id=43',
  '/grade/report/overview/index.php?id=43',
  '/grade/report/singleview/index.php?id=43&item=user',
  '/grade/report/history/index.php?id=43',
  '/grade/export/txt/index.php?id=43',
  '/grade/import/csv/index.php?id=43',
  '/grade/edit/tree/grade.php?courseid=43&userid=45',
  '/grade/edit/tree/action.php?id=43',
  '/grade/edit/settings/index.php?id=43',
  '/grade/edit/scale/index.php?id=43',
  '/grade/edit/outcome/index.php?id=43',
  '/grade/index.php?id=43',
  '/user/view.php?id=105&course=43',
  '/user/profile.php?id=105',
  '/user/index.php?id=43',
  '/course/user.php?id=43&user=105',
  '/report/log/index.php?id=43',
  '/report/progress/index.php?course=43',
  '/enrol/users.php?id=43',
  '/group/members.php?group=7',
  '/group/index.php?id=43',
  '/group/overview.php?id=43',
  '/mod/quiz/report.php?id=5001&mode=overview',
  '/mod/quiz/review.php?attempt=88',
  '/mod/quiz/attempt.php?attempt=88',
  '/mod/quiz/summary.php?attempt=88',
  '/mod/quiz/startattempt.php?cmid=5001',
  // Überschreibungen: offen sind nur die Gruppenliste und das Formular für eine
  // neue Gruppenüberschreibung beim Test (#567); alles andere bleibt gesperrt.
  '/mod/quiz/overrides.php?cmid=5001&mode=user',
  '/mod/quiz/overrides.php?cmid=5001',
  '/mod/quiz/overrides.php?mode=group',
  '/mod/quiz/overrides.php?cmid=5001&mode=group&userid=45',
  '/mod/quiz/overrides.php?cmid=5001&mode=user&mode=group',
  '/mod/quiz/overrides.php?cmid=5001&mode=groupx',
  '/mod/quiz/overrideedit.php?cmid=5001',
  '/mod/quiz/overrideedit.php?cmid=5001&action=adduser',
  '/mod/quiz/overrideedit.php?cmid=5001&action=addgroup&userid=45',
  '/mod/quiz/overrideedit.php?id=7',
  '/mod/quiz/overrideedit.php?id=7&action=duplicate',
  '/mod/quiz/overrideedit.php?action=addgroup&id=7',
  '/mod/quiz/overrideedit.php',
  '/mod/quiz/overridedelete.php?id=7',
  '/mod/quiz/overridedelete.php?id=7&sesskey=abc',
  '/mod/quiz/overridedelete.php',
  '/mod/assign/overrides.php?cmid=5001&mode=group',
  '/mod/assign/overrideedit.php?cmid=5001&action=addgroup',
  '/mod/assign/overridedelete.php?id=7',
  '/mod/lesson/overrides.php?cmid=5001&mode=group',
  '/mod/quiz/processattempt.php?attempt=88',
  '/mod/quiz/reviewquestion.php?attempt=88&slot=1',
  '/mod/feedback/show_entries.php?id=5',
  '/mod/choice/report.php?id=5',
  '/mod/forum/user.php?id=105',
  '/mod/h5pactivity/report.php?a=1',
  '/mod/scorm/report.php?id=1',
  '/message/index.php',
  '/badges/view.php?type=2&id=43',
  '/admin/plugins.php',
  '/cohort/index.php',
  '/question/bank/comment/comment.php?id=1',
  '/question/type/stack/questiontestreport.php?questionid=5004',
  '/mod/checklist/report.php?id=5008&studentid=45',
  '/mod/checklist/view.php?id=5008&studentid=45',
  '/mod/wiki/history.php?pageid=90',
  '/mod/wiki/diff.php?pageid=90&comparewith=1&compare=2',
  '/mod/wiki/comments.php?pageid=90',
  '/mod/wiki/map.php?pageid=90&option=1',
  '/mod/wiki/map.php?pageid=90&option=6',
  '/mod/wiki/admin.php?pageid=90&option=2',
  '/mod/wiki/view.php?id=5015&uid=45',
  '/mod/wiki/create.php?wid=22&group=0&uid=45&title=x',
  '/mod/wiki/view.php?wid=22&title=Startseite&groupanduser=3-45',
  '/mod/board/export.php?id=5016',
  '/mod/board/download_submissions.php?id=5016',
  '/mod/board/view.php?id=5016&ownerid=45',
  '/mod/kanban/export.php?boardid=7',
  '/mod/kanban/view.php?id=5014&userid=45',
  // Dateien von Personen -- neu in der App, weil sie selbst Dateien holt
  '/pluginfile.php/5/user/icon/boost/f1?rev=1',
  '/pluginfile.php/5/user/private/0/notizen.pdf',
  '/pluginfile.php/5007/assignsubmission_file/submission_files/88/abgabe.pdf',
  '/pluginfile.php/5007/assignsubmission_onlinetext/submissions_onlinetext/88/bild.png',
  '/pluginfile.php/5007/assignfeedback_file/feedback_files/12/korrektur.pdf',
  '/pluginfile.php/5007/assignfeedback_editpdf/download/12/abgabe.pdf',
  '/pluginfile.php/9/question/response_attachments/1/2/3/datei.txt',
  '/pluginfile.php/9/mod_forum/attachment/7/anhang.pdf',
  '/pluginfile.php/9/mod_forum/post/7/bild.png',
  '/pluginfile.php/9/mod_workshop/submission_attachment/7/a.pdf',
  '/pluginfile.php/9/mod_data/content/7/foto.jpg',
  '/pluginfile.php/9/mod_lesson/essay_responses/7/a.png',
];

const mussDurchlassen = [
  '/blocks/completion_progress/css.php?v=1',
  '/mod/questionnaire/questions.php?id=7',
  '/mod/questionnaire/questions.php?id=7&action=question&qid=3',
  '/mod/questionnaire/questions.php?id=7&action=confirmdelquestion&qid=3',
  '/pluginfile.php/12/mod_questionnaire/question/3/bild.png',
  // Moodles Sitzungsdienste für die SSO-Sitzung (E41)
  '/lib/ajax/service.php?sesskey=abc&info=core_session_time_remaining&nosessionupdate=true',
  '/lib/ajax/service.php?sesskey=abc&info=core_session_touch',
  '/course/view.php?id=43',
  '/course/modedit.php?add=quiz&course=43&section=4',
  '/course/modedit.php?update=5013',
  '/mod/checklist/view.php?id=5008',
  '/mod/wiki/view.php?id=5015',
  '/mod/wiki/map.php?pageid=90&option=5',
  '/mod/wiki/create.php?action=create&wid=22&group=0&uid=0',
  '/mod/wiki/admin.php?pageid=90&delete=91&option=1&listall=1&sesskey=abc',
  '/mod/board/view.php?id=5016',
  '/mod/board/note_create_ajax.php?columnid=171&ownerid=0&groupid=0',
  '/mod/kanban/view.php?id=5014',
  '/mod/assign/view.php?id=5013',
  '/mod/quiz/edit.php?cmid=5001',
  // Gruppenüberschreibungen beim Test: Liste und Formular für eine neue (#567).
  '/mod/quiz/overrides.php?cmid=5001&mode=group',
  '/mod/quiz/overrideedit.php?cmid=5001&action=addgroup',
  '/question/edit.php?cmid=5002&cat=11,12',
  '/question/bank/editquestion/question.php?cmid=5002&id=5003',
  '/question/type/stack/questiontestrun.php?questionid=5004&cmid=5002',
  // Bewertungsschemata: die Definition, nicht die Bewertung
  '/grade/grading/manage.php?contextid=11591&component=mod_assign&area=submissions',
  '/grade/grading/form/rubric/edit.php?areaid=424',
  '/grade/grading/form/guide/edit.php?areaid=424',
  '/grade/grading/pick.php?targetid=424',
  // Letter steps of a course (#568): setup, nothing about persons
  '/grade/edit/letter/index.php?id=51&edit=1',
  '/mod/book/tool/print/index.php?id=2047',
];

/// Was die Werkzeuge der App anfragen. Nichts davon darf gesperrt sein, und
/// die Positivliste muss es durchlassen.
const werkzeugGet = [
  '/mod/questionnaire/questions.php?id=7',
  '/mod/questionnaire/questions.php?id=7&action=question&qid=3',
  '/mod/questionnaire/questions.php?id=7&action=question&typeid=4',
  '/mod/questionnaire/questions.php?id=7&action=confirmdelquestion&qid=3',
  '/mod/questionnaire/questions.php?id=7&lasttypeid=1&lastrequired=y',
  '/mod/quiz/overrides.php?cmid=15731&mode=group',
  '/mod/quiz/overrideedit.php?cmid=15731&action=addgroup',
  '/login/index.php',
  '/login/index.php?testsession=5',
  '/login/logout.php?sesskey=abc123',
  '/course/modedit.php?update=15271',
  '/mod/learningmap/view.php?id=15731',
  '/course/modedit.php?add=assign&type=&course=43&section=0&return=0&sr=0',
  '/course/editsection.php?id=812',
  '/filter/manage.php?contextid=11591',
  '/draftfile.php/2393/user/draft/905327642/bild.svg',
  '/pluginfile.php/6520/mod_folder/content/0/a.odt',
  '/pluginfile.php/7000/mod_page/content/3/zeichnung.svg',
  '/pluginfile.php/7001/mod_assign/introattachment/0/vorlage.pdf',
  '/pluginfile.php/7001/mod_assign/intro/bild.png',
  '/pluginfile.php/7449/question/questiontext/1/2/3/bild.png',
  '/question/type/stack/adminui/caschat.php?questionid=5005&cmid=5002',
  '/question/type/stack/deploy.php?questionid=5005&cmid=5002&sesskey=abc&deploymany=5&deploymanybtn=1&deployhalt=on',
  '/question/type/stack/deploy.php?questionid=5005&cmid=5002&sesskey=abc&deploy=667371&deploysinglebtn=1',
  '/question/bank/deletequestion/delete.php?cmid=5002&deleteselected=1&deleteall=1&returnurl=%2Fquestion%2Fedit.php%3Fcmid%3D5002&q5006=1&q5009=1',
  // Rundlaufprobe und neue Fragenversion (E38)
  '/question/bank/previewquestion/preview.php?id=5006&cmid=5002',
  '/question/bank/previewquestion/preview.php?id=5006&cmid=5002&previewid=77',
  '/question/bank/importasversion/import.php?id=5006&cmid=5002',
];

void main() {
  test('Befragung (#26): Endgültiges Löschen, Vorlagen und Kopien bleiben zu', () {
    final z = MoodleZugang(Protokoll());
    final ziel = Uri.parse('https://m.example/mod/questionnaire/questions.php');
    for (final f in [
      'delpermanentlyq=3&id=7&sesskey=x',
      'restoreq=3&id=7&sesskey=x',
      'togglerequired=3&id=7&sesskey=x',
      '_qf__mod_questionnaire_edit_question_form=1&action=question&id=7&qid=3&typeid=1&sesskey=x&makecopy=1',
    ]) {
      final felder = [for (final e in Uri.splitQueryString(f).entries) MapEntry(e.key, e.value)];
      expect(z.erlaubt('POST', ziel, felder), isFalse, reason: f);
    }
    for (final q in ['id=7&action=question&typeid=12', 'id=7&action=confirmdelpermanentlyq&qid=3',
        'id=7&delq=3&sesskey=x', 'id=7&action=question&typeid=99']) {
      expect(z.erlaubt('GET', ziel.replace(query: q)), isFalse, reason: q);
    }
  });

  test('Sperrliste sperrt, was Personendaten zeigt', () {
    final durch = [
      for (final a in mussSperren)
        if (!gesperrt(Uri.parse(a))) a,
    ];
    expect(durch, isEmpty);
  });

  test('Sperrliste lässt Kursinhalte und Bewertungsschemata durch', () {
    final gesperrteDabei = [
      for (final a in mussDurchlassen)
        if (gesperrt(Uri.parse(a))) '$a ← ${sperrregel(Uri.parse(a))}',
    ];
    expect(gesperrteDabei, isEmpty);
  });

  test(
    'Gegenprobe: was die Werkzeuge brauchen, ist erlaubt und nicht gesperrt',
    () {
      final z = MoodleZugang(Protokoll());
      for (final a in werkzeugGet) {
        final u = Uri.parse('https://m.example$a');
        expect(gesperrt(u), isFalse, reason: '$a ← ${sperrregel(u)}');
        expect(z.erlaubt('GET', u), isTrue, reason: a);
      }
    },
  );

  test('Basispfad (E40): jede Regel ist am Anfang des Moodle-Pfads verankert, ein doppelter Basispfad passt auf keine', () {
    final z = MoodleZugang(Protokoll());
    for (final e in z.positivliste) {
      // ^/ und danach ein fester Buchstabe: Kein Ordner davor passt.
      expect(e.pfad, matches(r'^\^/[a-z]'), reason: e.pfad);
    }
    // Was die Werkzeuge an der Wurzel lesen, unter einem zweiten /schule davor.
    for (final a in werkzeugGet) {
      expect(z.erlaubt('GET', Uri.parse('https://m.example/schule$a')), isFalse, reason: a);
      expect(z.erlaubtZumLesen(Uri.parse('https://m.example/schule$a')), isFalse, reason: a);
    }
  });

  test('theme stylesheet (E44): only exactly this script, without a query, for the app only', () {
    final z = MoodleZugang(Protokoll());
    Uri u(String a) => Uri.parse('https://m.example$a');
    for (final a in [
      '/theme/styles.php/boost/1700000000_1/all',
      '/theme/styles.php/classic/17_2/all',
      '/theme/styles.php/boost/1700000000/all-rtl',
    ]) {
      expect(gesperrt(u(a)), isFalse, reason: a);
      expect(z.erlaubt('GET', u(a)), isTrue, reason: a);
      expect(z.erlaubtZumLesen(u(a)), isFalse, reason: '$a: kein Lesen für Plugins');
    }
    for (final a in [
      '/theme/styles.php/boost/1700000000_1/all?x=1',
      '/theme/styles.php/boost/../../../admin/index.php',
      '/theme/styles.php/boost/1700000000_1/../all',
      '/theme/styles.php/boost/1700000000_1/all/x',
      '/theme/styles.php/boost/-1/all',
      '/theme/styles.php/Boost/1700000000_1/all',
      '/theme/styles_debug.php?type=all&theme=boost',
      '/theme/styles.php',
      '/theme/yui_combo.php?x.css',
      '/theme/image.php/boost/core/1/logo',
    ]) {
      expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
    }
    expect(z.erlaubt('POST', u('/theme/styles.php/boost/1700000000_1/all')), isFalse);
    expect(z.erlaubt('GET', u('/schule/theme/styles.php/boost/1700000000_1/all')), isFalse);
  });

  test('map editor (#808): only its two modules, each alone, for the app only', () {
    final z = MoodleZugang(Protokoll());
    Uri u(String a) => Uri.parse('https://m.example$a');
    for (final module in mapEditorModules) {
      final a = mapEditorModulePath(module);
      expect(gesperrt(u(a)), isFalse, reason: a);
      expect(z.erlaubt('GET', u(a)), isTrue, reason: a);
      expect(z.erlaubtZumLesen(u(a)), isFalse, reason: '$a: kein Lesen für Plugins');
      expect(z.erlaubt('POST', u(a)), isFalse, reason: a);
    }
    for (final a in [
      // The real revision would deliver every module of the instance.
      '/lib/requirejs.php/1700000000/mod_learningmap/learningmap.js',
      '/lib/requirejs.php/-1/mod_learningmap/renderer.js',
      '/lib/requirejs.php/-1/mod_learningmap/linkmodal.js',
      '/lib/requirejs.php/-1/mod_learningmap/learningmap-lazy.js',
      '/lib/requirejs.php/-1/mod_forum/discussion.js',
      '/lib/requirejs.php/-1/core/first.js',
      '/lib/requirejs.php/-1/mod_learningmap/learningmap.js?x=1',
      '/lib/requirejs.php/-1/mod_learningmap/learningmap.js/x',
      '/lib/requirejs.php?file=/-1/mod_learningmap/learningmap.js',
      '/lib/jssourcemap.php/mod_learningmap/learningmap.js',
    ]) {
      expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
    }
  });

  test('letter steps (#568): only course contexts the app determined itself, only the form', () {
    final z = MoodleZugang(Protokoll());
    Uri u(String a) => Uri.parse('https://m.example$a');
    const seite = '/grade/edit/letter/index.php?id=51&edit=1';
    List<MapEntry<String, String>> felder({String id = '51', List<MapEntry<String, String>> mehr = const []}) => [
          MapEntry('id', id),
          const MapEntry('sesskey', 'abc'),
          const MapEntry('_qf__edit_letter_form', '1'),
          const MapEntry('mform_isexpanded_id_gradeletters', '1'),
          const MapEntry('gradeentrycount', '2'),
          const MapEntry('override', '1'),
          const MapEntry('gradeletter[0]', 'A'),
          const MapEntry('gradeboundary[0]', '90'),
          const MapEntry('gradeletter[1]', 'B'),
          const MapEntry('gradeboundary[1]', '0'),
          const MapEntry('submitbutton', '1'),
          ...mehr,
        ];
    expect(z.erlaubt('GET', u(seite)), isFalse, reason: 'context not determined');
    expect(z.erlaubt('POST', u(seite), felder()), isFalse, reason: 'context not determined');

    z.letterContexts.add('51');
    expect(z.erlaubt('GET', u(seite)), isTrue);
    expect(z.erlaubt('POST', u(seite), felder()), isTrue);
    expect(z.erlaubtZumLesen(u(seite)), isFalse, reason: 'no reading for plugins');

    for (final a in [
      '/grade/edit/letter/index.php?id=1&edit=1',
      '/grade/edit/letter/index.php?id=51',
      '/grade/edit/letter/index.php?id=51&edit=1&action=x',
    ]) {
      expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
    }
    expect(z.erlaubt('POST', u(seite), felder(id: '1')), isFalse);
    expect(z.erlaubt('POST', u(seite), felder(mehr: const [MapEntry('userid', '45')])), isFalse);
    expect(z.erlaubt('POST', u(seite), felder()..removeWhere((e) => e.key == '_qf__edit_letter_form')), isFalse);
  });

  test('Die Fragenübersicht und der Verlauf einer Frage bleiben ungelesen (Namen, A1); das Plugin hat nur seine eine Seite', () {
    final z = MoodleZugang(Protokoll());
    for (final a in [
      '/question/edit.php?cmid=5002',
      '/question/bank/history/history.php?entryid=5&cmid=5002',
      '/question/bank/importasversion/import.php?id=5006',
      '/question/bank/importasversion/import.php?id=5006&cmid=5002&x=1',
      '/question/bank/importasversion/andere.php?id=5006&cmid=5002',
      '/question/bank/previewquestion/preview.php?id=5006&cmid=5002&x=1',
    ]) {
      expect(z.erlaubt('GET', Uri.parse('https://m.example$a')), isFalse, reason: a);
    }
  });

  test('STACK-Einsetzen: nur das Formular der Testseite, nicht jede Variante von deploy.php', () {
    final z = MoodleZugang(Protokoll());
    const basis = 'https://m.example/question/type/stack/deploy.php?questionid=5005&cmid=5002&sesskey=abc';
    for (final a in [
      '&deploymany=5&deploymanybtn=1',
      '&deploymany=5&deploymanybtn=1&deployhalt=off',
      '&deploy=667371',
      '&deploy=667371&deploysinglebtn=0',
      '&deploy=667371&deploysinglebtn=1&extra=1',
    ]) {
      expect(z.erlaubt('GET', Uri.parse('$basis$a')), isFalse, reason: a);
    }
  });

  group('write access for activities with restricted editing (E3)', () {
    final z = MoodleZugang(Protokoll());
    final speichern = Uri.parse('https://m.example/course/modedit.php');
    bool post(String modul, {
      String? update,
      String? add,
      String? section,
      Map<String, String> fields = const {},
    }) => z.erlaubt('POST', speichern, [
      const MapEntry('course', '12'),
      MapEntry('modulename', modul),
      MapEntry('_qf__mod_${modul}_mod_form', '1'),
      if (update != null) MapEntry('update', update),
      if (add != null) MapEntry('add', add),
      if (section != null) MapEntry('section', section),
      ...fields.entries,
    ]);

    for (final modul in ['choicegroup', 'lightboxgallery', 'etherpadlite', 'hotquestion']) {
      test('$modul: editing requires the ID of an existing activity', () {
        expect(post(modul, update: '7'), isTrue);
        expect(post(modul, update: '0'), isFalse, reason: 'update=0 ist kein Bearbeiten');
        expect(post(modul), isFalse, reason: 'Neither a creation nor an edit form');
        expect(post(modul, update: 'x'), isFalse);
        expect(post(modul, update: '7', add: modul, section: '0'), isFalse);
      });
    }

    test('native creation is limited to the matching add forms of supported modules', () {
      for (final modul in ['choicegroup', 'lightboxgallery', 'collabora', 'etherpadlite', 'hotquestion']) {
        final fields = switch (modul) {
          'collabora' => {'visible': '0', 'format': 'upload', 'initialfile_filemanager': '91'},
          'lightboxgallery' => {'visible': '0'},
          _ => const <String, String>{},
        };
        final create = speichern.replace(queryParameters: {'add': modul, 'course': '12', 'section': '0'});
        expect(z.erlaubt('GET', create), isTrue, reason: modul);
        expect(post(modul, add: modul, section: '0', fields: fields), isTrue, reason: modul);
        expect(post(modul, add: modul, section: '0', update: '0', fields: fields), isTrue, reason: modul);
        expect(post(modul, add: modul, fields: fields), isFalse, reason: modul);
      }
      expect(post('lightboxgallery', add: 'lightboxgallery', section: '0', fields: {'visible': '1'}), isFalse);
      expect(post('lightboxgallery', add: 'lightboxgallery', section: '0'), isFalse);
      expect(post('choicegroup', add: 'lightboxgallery', section: '0'), isFalse);
      expect(post('lightboxgallery', add: 'choicegroup', section: '0'), isFalse);
      expect(z.erlaubt('GET', Uri.parse('https://m.example/mod/lightboxgallery/view.php?id=7')), isFalse);
      expect(gesperrt(Uri.parse('https://m.example/mod/lightboxgallery/view.php?id=7')), isTrue);
    });

    test('Etherpad Lite can be configured without opening the pad', () {
      final view = Uri.parse('https://m.example/mod/etherpadlite/view.php?id=7');
      expect(gesperrt(view), isTrue);
      expect(z.erlaubt('GET', view), isFalse);
      expect(z.erlaubt('GET', speichern.replace(queryParameters: {'update': '7'})), isTrue);
    });

    test('Hot Question pages with contributions and reactions stay blocked', () {
      for (final script in ['view.php', 'whovoted.php']) {
        final page = Uri.parse('https://m.example/mod/hotquestion/$script?id=7');
        expect(gesperrt(page), isTrue);
        expect(z.erlaubt('GET', page), isFalse);
      }
    });

    test('Lightbox Gallery pages are restricted to the verified gallery caller (#862)', () {
      const view = 'https://m.example/mod/lightboxgallery/view.php?id=7';
      const viewPage = 'https://m.example/mod/lightboxgallery/view.php?id=7&page=1';
      const otherView = 'https://m.example/mod/lightboxgallery/view.php?id=8';
      const comment = 'https://m.example/mod/lightboxgallery/comment.php?id=7';
      const search = 'https://m.example/mod/lightboxgallery/search.php?id=7';
      const addGet = 'https://m.example/mod/lightboxgallery/imageadd.php?id=7';
      const addPost = 'https://m.example/mod/lightboxgallery/imageadd.php';
      const editCaption = 'https://m.example/mod/lightboxgallery/imageedit.php?id=7&image=a.png&tab=caption';
      const editDeleteGet = 'https://m.example/mod/lightboxgallery/imageedit.php?id=7&image=a.png&tab=delete';
      const editTag = 'https://m.example/mod/lightboxgallery/imageedit.php?id=7&image=a.png&tab=tag';
      const editPost = 'https://m.example/mod/lightboxgallery/imageedit.php';

      // General caller and plugins stay blocked.
      for (final url in [view, viewPage, comment, search, addGet, editCaption, editTag]) {
        expect(z.erlaubt('GET', Uri.parse(url)), isFalse, reason: url);
        expect(z.erlaubtZumLesen(Uri.parse(url)), isFalse, reason: 'plugin: $url');
      }
      expect(gesperrt(Uri.parse(comment)), isTrue);
      expect(gesperrt(Uri.parse(search)), isTrue);
      expect(sperrregelFuerBildergalerie(Uri.parse(comment), cmid: 7), isNotNull);
      expect(sperrregelFuerBildergalerie(Uri.parse(search), cmid: 7), isNotNull);

      // Dedicated caller opens view.php only for the exact verified cmid.
      expect(sperrregelFuerBildergalerie(Uri.parse(view), cmid: 7), isNull);
      expect(sperrregelFuerBildergalerie(Uri.parse(viewPage), cmid: 7), isNull);
      expect(sperrregelFuerBildergalerie(Uri.parse(otherView), cmid: 7), isNotNull);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(view), cmid: 7), isTrue);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(viewPage), cmid: 7), isTrue);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(otherView), cmid: 7), isFalse);

      // imageadd.php and imageedit.php stay narrow (GET only caption; POST only caption and delete).
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(addGet), cmid: 7), isTrue);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(editCaption), cmid: 7), isTrue);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(editDeleteGet), cmid: 7), isFalse);
      expect(z.erlaubtFuerBildergalerie('GET', Uri.parse(editTag), cmid: 7), isFalse);
      expect(
        z.erlaubtFuerBildergalerie('POST', Uri.parse(addPost), cmid: 7, formular: const [
          MapEntry('id', '7'),
          MapEntry('_qf__mod_lightboxgallery_imageadd_form', '1'),
          MapEntry('image', '42'),
          MapEntry('sesskey', 'abc'),
        ]),
        isTrue,
      );
      expect(
        z.erlaubtFuerBildergalerie('POST', Uri.parse(editPost), cmid: 7, formular: const [
          MapEntry('id', '7'),
          MapEntry('image', 'a.png'),
          MapEntry('tab', 'caption'),
          MapEntry('process', '1'),
          MapEntry('caption', 'Neu'),
          MapEntry('sesskey', 'abc'),
        ]),
        isTrue,
      );
      expect(
        z.erlaubtFuerBildergalerie('POST', Uri.parse(editPost), cmid: 7, formular: const [
          MapEntry('id', '7'),
          MapEntry('image', 'a.png'),
          MapEntry('tab', 'delete'),
          MapEntry('process', '1'),
          MapEntry('sesskey', 'abc'),
        ]),
        isTrue,
      );
      expect(
        z.erlaubtFuerBildergalerie('POST', Uri.parse(editPost), cmid: 7, formular: const [
          MapEntry('id', '7'),
          MapEntry('image', 'a.png'),
          MapEntry('tab', 'rotate'),
          MapEntry('process', '1'),
          MapEntry('sesskey', 'abc'),
        ]),
        isFalse,
      );
    });

    test('Collabora only accepts a hidden add with a template and blocks the document view', () {
      const fields = {'visible': '0', 'format': 'upload', 'initialfile_filemanager': '91'};
      for (final invalid in [{'visible': '1'}, {'format': 'wordprocessor'}, {'initialfile_filemanager': '0'}]) {
        expect(post('collabora', add: 'collabora', section: '0', fields: {...fields, ...invalid}), isFalse);
      }
      expect(post('collabora', add: 'collabora', section: '0', update: '7', fields: fields), isFalse);
      for (final script in ['view', 'repair', 'callback']) {
        expect(z.erlaubt('GET', Uri.parse('https://m.example/mod/collabora/$script.php?id=7')), isFalse);
      }
    });

    test('Voraussetzungen an jeder Aktivität nur für ihren eigenen Aufrufer, nur bestehend (#566)', () {
      List<MapEntry<String, String>> felder({String modul = 'lti', String? update = '7', String? add, bool feld = true}) => [
        const MapEntry('course', '12'),
        MapEntry('modulename', modul),
        MapEntry('_qf__mod_${modul}_mod_form', '1'),
        if (update != null) MapEntry('update', update),
        if (add != null) MapEntry('add', add),
        if (feld) const MapEntry('availabilityconditionsjson', ''),
      ];
      bool eigen(List<MapEntry<String, String>> f) => z.erlaubtFuerVoraussetzungen('POST', speichern, f);

      expect(z.erlaubt('POST', speichern, felder()), isFalse, reason: 'aendern bleibt beschränkt');
      expect(eigen(felder()), isTrue);
      expect(eigen(felder(add: '0')), isTrue);
      expect(eigen(felder(add: 'lti')), isFalse, reason: 'kein Anlegen');
      expect(eigen(felder(update: null)), isFalse);
      expect(eigen(felder(update: '0')), isFalse);
      expect(eigen(felder(feld: false)), isFalse);
      expect(eigen(felder(modul: '../x')), isFalse);
      expect(eigen(felder()..removeWhere((e) => e.key.startsWith('_qf__'))), isFalse);
      expect(z.erlaubtFuerVoraussetzungen('POST', Uri.parse('https://m.example/course/mod.php'), felder()), isFalse);
      expect(z.erlaubtFuerVoraussetzungen('GET', speichern, felder()), isFalse);
    });

    test('Einrücken und Ausrücken: genau die beiden gemessenen Aktionen', () {
      final dienst = z.dienste['core_courseformat_update_course']!;
      for (final a in ['cm_moveright', 'cm_moveleft']) {
        expect(dienst({'action': a, 'courseid': 5, 'ids': [11]}), isTrue, reason: a);
      }
      for (final a in ['cm_moveup', 'cm_moveright2', 'cm_duplicate_all']) {
        expect(dienst({'action': a, 'courseid': 5, 'ids': [11]}), isFalse, reason: a);
      }
    });
  });

  test('Die Positivliste allein ließe Abgaben unter pluginfile.php durch -- darum die Sperrliste', () {
    final z = MoodleZugang(Protokoll());
    final u = Uri.parse(
      'https://m.example/pluginfile.php/5007/assignsubmission_file/submission_files/88/abgabe.pdf',
    );
    expect(z.erlaubt('GET', u), isTrue);
    expect(gesperrt(u), isTrue);
  });

  group('course badges (#584, ADR 0048): open for their own caller only', () {
    Uri u(String a) => Uri.parse('https://m.example$a');
    const open = [
      '/badges/index.php?type=2&id=43',
      '/badges/index.php?type=2&id=43&page=1',
      '/badges/edit.php?id=31&action=badge',
      '/badges/edit.php?id=31&action=message',
      '/badges/criteria.php?id=31',
    ];

    test('the general blocklist keeps every badge page shut', () {
      for (final a in open) {
        expect(gesperrt(u(a)), isTrue, reason: a);
      }
    });

    test('the badge caller opens exactly the measured pages of that badge', () {
      for (final a in open) {
        expect(sperrregelFuerKursbadge(u(a), badge: 31), isNull, reason: a);
      }
      // Without a badge number only the overview of a course is open.
      expect(sperrregelFuerKursbadge(u(open.first)), isNull);
      expect(sperrregelFuerKursbadge(u(open[2])), isNotNull);
      for (final a in [
        '/badges/edit.php?id=32&action=badge',
        '/badges/edit.php?id=31&action=new',
        '/badges/edit.php?id=31',
        '/badges/edit.php?id=31&action=badge&userid=45',
        '/badges/edit.php?courseid=43&action=new',
        '/badges/criteria.php?id=32',
        '/badges/criteria.php?id=31&update=1',
      ]) {
        expect(sperrregelFuerKursbadge(u(a), badge: 31), isNotNull, reason: a);
      }
    });

    for (final (name, address) in [
      ('recipients', '/badges/recipients.php?id=31'),
      ('award', '/badges/award.php?id=31'),
      ('own badges', '/badges/mybadges.php'),
      ('one issued badge', '/badges/badge.php?hash=abc123'),
      ('backpack settings', '/badges/mybackpack.php'),
      ('backpack connection', '/badges/backpack-connect.php'),
      ('backpack export', '/badges/backpack-add.php?hash=abc123'),
      ('site badges', '/badges/index.php?type=1'),
      ('site badges with a course number', '/badges/index.php?type=1&id=43'),
      ('course number 0', '/badges/index.php?type=2&id=0'),
      ('the front page course', '/badges/index.php?type=2&id=1'),
      ('the delete address of the overview', '/badges/index.php?type=2&id=43&delete=31'),
      ('overview of a badge', '/badges/overview.php?id=31'),
      ('badge image', '/pluginfile.php/55/badges/badgeimage/31/f1'),
      ('user badge image', '/pluginfile.php/55/badges/userbadge/31/abc123'),
    ]) {
      test('stays blocked: $name', () {
        expect(gesperrt(u(address)), isTrue);
        expect(sperrregelFuerKursbadge(u(address), badge: 31), isNotNull);
      });
    }

    const extras = [
      '/badges/endorsement.php?id=31',
      '/badges/alignment.php?id=31',
      '/badges/alignment.php?id=31&action=add',
      '/badges/alignment.php?id=31&action=add&alignmentid=0',
      '/badges/alignment.php?id=31&action=edit&alignmentid=5',
      '/badges/alignment_action.php?id=31&alignmentid=5&action=remove&sesskey=abc123',
      '/badges/related.php?id=31',
      '/badges/related.php?id=31&action=add',
      '/badges/related_action.php?badgeid=31&relatedid=32&action=remove&sesskey=abc123',
    ];

    test('the extras open only for the badge and its related badges of the course (#588)', () {
      for (final a in extras) {
        expect(gesperrt(u(a)), isTrue, reason: a);
        expect(sperrregelFuerKursbadge(u(a), badge: 31, related: const {32}), isNull, reason: a);
        expect(sperrregelFuerKursbadge(u(a), badge: 33, related: const {32}), isNotNull, reason: a);
        expect(sperrregelFuerKursbadge(u(a)), isNotNull, reason: a);
      }
      for (final a in [
        '/badges/related_action.php?badgeid=31&relatedid=90&action=remove&sesskey=abc123',
        '/badges/related_action.php?badgeid=31&relatedid=32&action=add&sesskey=abc123',
        '/badges/related.php?id=31&action=add&userid=45',
        '/badges/alignment.php?id=31&action=add&alignmentid=5',
        '/badges/alignment_action.php?id=31&alignmentid=5&action=remove',
        '/badges/endorsement.php?id=31&msg=x',
      ]) {
        expect(sperrregelFuerKursbadge(u(a), badge: 31, related: const {32}), isNotNull, reason: a);
      }
      expect(
          sperrregelFuerKursbadge(u(extras.last), badge: 31), isNotNull, reason: 'no related badge of the course');
    });

    test('the allowlist of the extras: no foreign badge in address or form (#588)', () {
      final z = MoodleZugang(Protokoll());
      bool may(String method, String a, {Felder? form, Set<int> related = const {32}}) =>
          z.erlaubtFuerKursbadge(method, u(a), badge: 31, related: related, formular: form);
      for (final a in extras.where((a) => !a.contains('alignmentid=0'))) {
        expect(may('GET', a), isTrue, reason: a);
        expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
        expect(z.erlaubtZumLesen(u(a)), isFalse, reason: a);
        expect(PluginAufrufer(z, 'zz').gesperrtDurch(u(a)), isNotNull, reason: a);
      }
      Felder form(String marker, List<MapEntry<String, String>> more) =>
          [MapEntry(marker, '1'), const MapEntry('sesskey', 's'), ...more];
      const related = '/badges/related.php?id=31&action=add';
      const marker = '_qf__core_badges_form_related';
      expect(may('POST', related, form: form(marker, const [MapEntry('relatedbadgeids[]', '32')])), isTrue);
      expect(may('POST', related, form: form(marker, const [MapEntry('relatedbadgeids[]', '90')])), isFalse);
      expect(may('POST', related, form: form(marker, const [])), isFalse);
      expect(
          may('POST', related,
              form: form(marker, const [MapEntry('relatedbadgeids[]', '32'), MapEntry('relatedbadgeids', '90')])),
          isFalse);
      const endorsement = '/badges/endorsement.php?id=31';
      expect(may('POST', endorsement, form: form('_qf__endorsement_form', const [])), isTrue);
      expect(may('POST', endorsement, form: form('_qf__endorsement_form', const [MapEntry('id', '32')])), isFalse);
      expect(may('POST', '/badges/alignment.php?id=31&action=add&alignmentid=0',
          form: form('_qf__alignment_form', const [MapEntry('alignmentid', '5')])), isFalse);

      // The hidden fields of formslib repeat the address; anything else is refused.
      for (final (address, marker, hidden, more) in [
        (endorsement, '_qf__endorsement_form', {'id': '31'}, <MapEntry<String, String>>[]),
        ('/badges/alignment.php?id=31&action=add&alignmentid=0', '_qf__alignment_form',
            {'id': '31', 'action': 'add', 'alignmentid': '0'}, <MapEntry<String, String>>[]),
        ('/badges/alignment.php?id=31&action=edit&alignmentid=5', '_qf__alignment_form',
            {'id': '31', 'action': 'edit', 'alignmentid': '5'}, <MapEntry<String, String>>[]),
        (related, '_qf__core_badges_form_related', {'id': '31', 'action': 'add'},
            const [MapEntry('relatedbadgeids[]', '32')]),
      ]) {
        bool post(Map<String, String> fields) =>
            may('POST', address, form: form(marker, [...fields.entries, ...more]));
        expect(post(hidden), isTrue, reason: address);
        for (final key in hidden.keys) {
          expect(post({...hidden, key: key == 'action' ? 'remove' : '32'}), isFalse, reason: '$address $key');
        }
        for (final key in ['badgeid', 'relatedid', 'cancel']) {
          expect(post({...hidden, key: '31'}), isFalse, reason: '$address $key');
        }
      }
      expect(may('POST', endorsement, form: form('_qf__endorsement_form', const [MapEntry('action', 'add')])), isFalse);
    });

    test('plugins do not get them from the allowlist of the app', () {
      final z = MoodleZugang(Protokoll());
      for (final a in open) {
        expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
        expect(z.erlaubtZumLesen(u(a)), isFalse, reason: a);
        expect(PluginAufrufer(z, 'zz').gesperrtDurch(u(a)), isNotNull, reason: a);
      }
    });

    test('the allowlist of the badge caller: GET of that badge only', () {
      final z = MoodleZugang(Protokoll());
      for (final a in open) {
        expect(z.erlaubtFuerKursbadge('GET', u(a), badge: 31), isTrue, reason: a);
        expect(z.erlaubtFuerKursbadge('POST', u(a), badge: 31), isFalse, reason: a);
      }
      expect(z.erlaubtFuerKursbadge('GET', u('/badges/edit.php?id=32&action=badge'), badge: 31), isFalse);
      expect(z.erlaubtFuerKursbadge('GET', u('/badges/edit.php?id=31&action=badge&id=32'), badge: 31), isFalse);
      expect(z.erlaubtFuerKursbadge('GET', u('/badges/criteria.php?id=31'), badge: null), isFalse);
      expect(z.erlaubtFuerKursbadge('GET', u('/course/view.php?id=43'), badge: 31), isFalse);
    });
  });

  group('course badges (#587): further criteria of one badge', () {
    Uri u(String a) => Uri.parse('https://m.example$a');
    String settings(int type, {bool stored = false}) =>
        '/badges/criteria_settings.php?badgeid=31&type=$type${stored ? '&edit=1' : ''}';
    String remove(int type) => '/badges/criteria_action.php?badgeid=31&delete=1&type=$type&confirm=1&sesskey=abc';
    const overall = '/badges/criteria.php?id=31&sesskey=abc&update=2';
    final open = [
      for (final type in [1, 2, 4, 7]) ...[settings(type), settings(type, stored: true), remove(type)],
      overall,
    ];

    test('activity, manual, course and other badges, and the overall method: that badge only', () {
      for (final a in open) {
        expect(gesperrt(u(a)), isTrue, reason: a);
        expect(sperrregelFuerKursbadge(u(a), badge: 31), isNull, reason: a);
        expect(sperrregelFuerKursbadge(u(a), badge: 32), isNotNull, reason: a);
        expect(sperrregelFuerKursbadge(u(a)), isNotNull, reason: a);
      }
    });

    for (final type in [0, 3, 5, 6, 8, 9, 10, 12, 71]) {
      test('criterion type $type stays blocked', () {
        final z = MoodleZugang(Protokoll());
        for (final a in [settings(type), settings(type, stored: true), remove(type)]) {
          expect(sperrregelFuerKursbadge(u(a), badge: 31), isNotNull, reason: a);
          expect(z.erlaubtFuerKursbadge('GET', u(a), badge: 31), isFalse, reason: a);
        }
      });
    }

    for (final (name, address) in [
      ('award by hand', '/badges/award.php?id=31'),
      ('overall method without sesskey', '/badges/criteria.php?id=31&update=1'),
      ('overall method 3', '/badges/criteria.php?id=31&sesskey=abc&update=3'),
      ('add a course to a course set', '/badges/criteria_settings.php?badgeid=31&type=4&addcourse=1'),
    ]) {
      test('stays blocked: $name', () {
        expect(sperrregelFuerKursbadge(u(address), badge: 31), isNotNull);
      });
    }

    const base = [MapEntry('_qf__edit_criteria_form', '1'), MapEntry('sesskey', 'k')];
    const bodies = {
      1: [MapEntry('module_101', '101')],
      2: [MapEntry('role_3', '3')],
      4: [MapEntry('course_12', '12')],
      7: [MapEntry('badge_badges[]', '32')],
    };

    test('the allowlist: saving takes only the fields of its own type', () {
      final z = MoodleZugang(Protokoll());
      for (final MapEntry(key: type, value: body) in bodies.entries) {
        for (final other in bodies.entries) {
          expect(
              z.erlaubtFuerKursbadge('POST', u(settings(type)),
                  badge: 31, course: 12, otherBadges: {32}, formular: [...other.value, ...base]),
              other.key == type,
              reason: '$type ${other.value}');
        }
        expect(z.erlaubtFuerKursbadge('POST', u(settings(type)), badge: 31, course: 12, formular: base), isFalse);
        expect(body, isNotEmpty);
      }
    });

    test('the allowlist: only the own course and other badges of that course', () {
      final z = MoodleZugang(Protokoll());
      bool save(int type, List<MapEntry<String, String>> body) => z.erlaubtFuerKursbadge('POST', u(settings(type)),
          badge: 31, course: 12, otherBadges: {32}, formular: [...body, ...base]);
      expect(save(4, const [MapEntry('course_13', '13')]), isFalse);
      expect(save(4, const [MapEntry('course_12', '12'), MapEntry('course_13', '13')]), isFalse);
      expect(save(7, const [MapEntry('badge_badges[]', '99')]), isFalse);
      expect(save(7, const [MapEntry('badge_badges[]', '32'), MapEntry('badge_badges[]', '99')]), isFalse);
      expect(save(7, const [MapEntry('badge_badges[]', '32')]), isTrue);
    });
  });

  group('course badges (#590): archiving and deleting, one badge of one course', () {
    Uri u(String a) => Uri.parse('https://m.example$a');
    String address(String action, {int course = 43, int badge = 31}) =>
        '/badges/index.php?type=2&id=$course&$action=$badge&confirm=1&sesskey=abc123';
    const removals = ['archive', 'delete'];
    BadgeRemoval removalOf(String action, int course) =>
        (action: BadgeRemovalAction.values.byName(action), course: course);

    test('only the caller made for that removal may send it', () {
      final z = MoodleZugang(Protokoll());
      for (final action in removals) {
        final a = u(address(action));
        final removal = removalOf(action, 43);
        final other = removalOf(removals.firstWhere((x) => x != action), 43);
        expect(gesperrt(a), isTrue, reason: action);
        expect(sperrregelFuerKursbadge(a, badge: 31, removal: removal), isNull, reason: action);
        expect(z.erlaubtFuerKursbadge('GET', a, badge: 31, removal: removal), isTrue, reason: action);
        expect(z.erlaubtFuerKursbadge('POST', a, badge: 31, removal: removal), isFalse, reason: action);
        for (final r in [null, other]) {
          expect(sperrregelFuerKursbadge(a, badge: 31, removal: r), isNotNull, reason: '$action $r');
          expect(z.erlaubtFuerKursbadge('GET', a, badge: 31, removal: r), isFalse, reason: '$action $r');
        }
        expect(sperrregelFuerKursbadge(a, removal: removal), isNotNull);
        expect(z.erlaubt('GET', a), isFalse, reason: action);
        expect(z.erlaubtZumLesen(a), isFalse, reason: action);
        expect(PluginAufrufer(z, 'zz').gesperrtDurch(a), isNotNull, reason: action);
      }
    });

    for (final action in removals) {
      for (final (name, address) in [
        ('a foreign badge', address(action, badge: 32)),
        ('another course', address(action, course: 44)),
        ('site badges', '/badges/index.php?type=1&$action=31&confirm=1&sesskey=abc'),
        ('the front page course', address(action, course: 1)),
        ('without confirm', '/badges/index.php?type=2&id=43&$action=31&sesskey=abc'),
        ('confirm 0', '/badges/index.php?type=2&id=43&$action=31&confirm=0&sesskey=abc'),
        ('without sesskey', '/badges/index.php?type=2&id=43&$action=31&confirm=1'),
        ('both actions', '${address(action)}&${action == 'delete' ? 'archive' : 'delete'}=31'),
        ('a repeated parameter', '${address(action)}&$action=32'),
      ]) {
        test('$action stays blocked: $name', () {
          final z = MoodleZugang(Protokoll());
          final removal = removalOf(action, name == 'the front page course' ? 1 : 43);
          expect(sperrregelFuerKursbadge(u(address), badge: 31, removal: removal), isNotNull);
          expect(z.erlaubtFuerKursbadge('GET', u(address), badge: 31, removal: removal), isFalse);
        });
      }
    }
  });

  group('course badges (#586): changing and copying one badge', () {
    Uri u(String a) => Uri.parse('https://m.example$a');
    const copy = '/badges/action.php?id=31&copy=1&sesskey=abc';
    const remove = '/badges/criteria_action.php?badgeid=31&delete=1&type=1&confirm=1&sesskey=abc';
    const save = '/badges/edit.php';
    const stored = '/badges/criteria_settings.php?badgeid=31&type=1&edit=1';

    test('closed for everyone else, open for the caller of that badge', () {
      for (final a in [copy, remove, save, stored]) {
        expect(gesperrt(u(a)), isTrue, reason: a);
        expect(sperrregelFuerKursbadge(u(a), badge: 31), isNull, reason: a);
      }
      for (final a in [copy, remove, stored]) {
        expect(sperrregelFuerKursbadge(u(a), badge: 32), isNotNull, reason: a);
        expect(sperrregelFuerKursbadge(u(a)), isNotNull, reason: a);
      }
    });

    for (final (name, address) in [
      ('action without copy', '/badges/action.php?id=31&sesskey=abc'),
      ('action copy=0', '/badges/action.php?id=31&copy=0&sesskey=abc'),
      ('action delete', '/badges/action.php?id=31&delete=1&sesskey=abc'),
      ('action award', '/badges/action.php?id=31&copy=1&award=1&sesskey=abc'),
      ('copy without sesskey', '/badges/action.php?id=31&copy=1'),
      ('copy with a return address', '/badges/action.php?id=31&copy=1&sesskey=abc&return=/x'),
      ('copy of another badge', '/badges/action.php?id=32&copy=1&sesskey=abc'),
      ('remove without confirm', '/badges/criteria_action.php?badgeid=31&delete=1&type=1&sesskey=abc'),
      ('remove a competency criterion', '/badges/criteria_action.php?badgeid=31&delete=1&type=9&confirm=1&sesskey=abc'),
      ('remove on another badge', '/badges/criteria_action.php?badgeid=32&delete=1&type=1&confirm=1&sesskey=abc'),
      ('delete a badge', '/badges/index.php?type=2&id=43&delete=31&confirm=1&sesskey=abc'),
    ]) {
      test('stays blocked: $name', () {
        expect(sperrregelFuerKursbadge(u(address), badge: 31), isNotNull);
      });
    }

    const sesskey = MapEntry('sesskey', 'k');
    const settings = [
      MapEntry('id', '31'),
      MapEntry('action', 'badge'),
      MapEntry('_qf__core_badges_form_badge', '1'),
      sesskey,
    ];
    const message = [
      MapEntry('id', '31'),
      MapEntry('action', 'message'),
      MapEntry('_qf__core_badges_form_message', '1'),
      sesskey,
    ];

    test('the allowlist: the two forms of that badge, its criterion, copying', () {
      final z = MoodleZugang(Protokoll());
      expect(z.erlaubtFuerKursbadge('POST', u(save), badge: 31, formular: settings), isTrue);
      expect(z.erlaubtFuerKursbadge('POST', u(save), badge: 31, formular: message), isTrue);
      expect(z.erlaubtFuerKursbadge('GET', u(copy), badge: 31), isTrue);
      expect(z.erlaubtFuerKursbadge('GET', u(remove), badge: 31), isTrue);
      expect(z.erlaubtFuerKursbadge('POST', u(copy), badge: 31, formular: settings), isFalse);
      expect(z.erlaubtFuerKursbadge('GET', u(save), badge: 31), isFalse);
      for (final form in [
        [...settings, const MapEntry('id', '32')],
        [for (final f in settings) f.key == 'id' ? const MapEntry('id', '32') : f],
        [for (final f in settings) f.key == 'action' ? const MapEntry('action', 'new') : f],
        [for (final f in settings) if (f.key != 'id') f],
        [...message, const MapEntry('action', 'badge')],
        [...settings, const MapEntry('cancel', 'x')],
        [...settings.take(3)],
      ]) {
        expect(z.erlaubtFuerKursbadge('POST', u(save), badge: 31, formular: form), isFalse, reason: '$form');
      }
      expect(z.erlaubtFuerKursbadge('POST', u(save), badge: null, formular: settings), isFalse);
    });

    test('the caller for a new badge cannot save an existing one', () {
      final z = MoodleZugang(Protokoll());
      const course = MapEntry('courseid', '12');
      for (final form in [
        [...settings, course],
        [...message, course],
        [...settings.skip(1), course],
      ]) {
        expect(z.erlaubtFuerKursbadge('POST', u(save), newBadgeCourse: 12, formular: form), isFalse, reason: '$form');
      }
    });

    test('plugins reach none of it', () {
      final z = MoodleZugang(Protokoll());
      for (final a in [copy, remove, save, stored]) {
        expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
        expect(z.erlaubtZumLesen(u(a)), isFalse, reason: a);
        expect(PluginAufrufer(z, 'zz').gesperrtDurch(u(a)), isNotNull, reason: a);
      }
    });
  });

  group('course badges (#589): the switching services, for one badge only', () {
    Uri u(String service) => Uri.parse('https://m.example/lib/ajax/service.php?sesskey=k&info=$service');
    String body(String service, Object ids) => jsonEncode([
          {'index': 0, 'methodname': service, 'args': {'badgeids': ids}},
        ]);
    const services = ['core_badges_enable_badges', 'core_badges_disable_badges'];

    test('the badge caller may switch exactly its badge', () {
      final z = MoodleZugang(Protokoll());
      for (final s in services) {
        expect(sperrregelFuerKursbadge(u(s), badge: 31), isNull, reason: s);
        expect(z.erlaubtFuerKursbadge('POST', u(s), badge: 31, rumpf: body(s, [31])), isTrue, reason: s);
        for (final ids in [
          [32],
          [31, 32],
          <int>[],
          ['31'],
          31,
        ]) {
          expect(z.erlaubtFuerKursbadge('POST', u(s), badge: 31, rumpf: body(s, ids)), isFalse, reason: '$s $ids');
        }
        expect(z.erlaubtFuerKursbadge('POST', u(s), badge: null, rumpf: body(s, [31])), isFalse);
        expect(z.erlaubtFuerKursbadge('POST', u(s), badge: 31), isFalse);
        expect(z.erlaubtFuerKursbadge('GET', u(s), badge: 31), isFalse);
      }
      // The method name of the body has to be the one of the address.
      expect(z.erlaubtFuerKursbadge('POST', u(services.first), badge: 31, rumpf: body(services.last, [31])), isFalse);
      expect(z.erlaubtFuerKursbadge('POST', u('core_badges_get_badge'), badge: 31,
          rumpf: body('core_badges_get_badge', [31])), isFalse);
    });

    test('nobody else: neither the tools nor a plugin', () {
      final z = MoodleZugang(Protokoll());
      for (final s in services) {
        expect(z.dienste.keys, isNot(contains(s)));
        expect(z.erlaubt('POST', u(s), null, body(s, [31])), isFalse, reason: s);
        expect(z.erlaubtZumLesen(u(s)), isFalse, reason: s);
      }
    });
  });

  group('course badges (#585): creating a badge and its activity criterion', () {
    Uri u(String a) => Uri.parse('https://m.example$a');
    const sesskey = MapEntry('sesskey', 'k');
    final newBadge = [
      const MapEntry('courseid', '43'),
      const MapEntry('action', 'new'),
      const MapEntry('_qf__core_badges_form_badge', '1'),
      sesskey,
    ];
    final criterion = [
      const MapEntry('_qf__edit_criteria_form', '1'),
      const MapEntry('module_101', '101'),
      const MapEntry('agg', '1'),
      sesskey,
    ];

    test('the caller for a new badge opens the form of exactly that course', () {
      for (final a in ['/badges/edit.php?courseid=43&action=new', '/badges/edit.php']) {
        expect(gesperrt(u(a)), isTrue, reason: a);
        expect(sperrregelFuerKursbadge(u(a), newBadgeCourse: 43), isNull, reason: a);
      }
      // The bare address is also where the edit forms of one badge go (#586);
      // the form for a new badge stays with its own caller.
      expect(sperrregelFuerKursbadge(u('/badges/edit.php?courseid=43&action=new'), badge: 31), isNotNull);
    });

    for (final (name, address) in [
      ('site badge, course 0', '/badges/edit.php?courseid=0&action=new'),
      ('front page course', '/badges/edit.php?courseid=1&action=new'),
      ('another course', '/badges/edit.php?courseid=44&action=new'),
      ('the old new-badge page', '/badges/newbadge.php?type=2&id=43'),
      ('extra parameter', '/badges/edit.php?courseid=43&action=new&userid=45'),
      ('site badge form', '/badges/edit.php?action=new'),
      ('a foreign badge', '/badges/edit.php?id=32&action=badge'),
      ('recipients', '/badges/recipients.php?id=31'),
    ]) {
      test('stays blocked for the new-badge caller: $name', () {
        expect(sperrregelFuerKursbadge(u(address), newBadgeCourse: 43), isNotNull);
        expect(sperrregelFuerKursbadge(u(address), newBadgeCourse: 1), isNotNull);
      });
    }

    test('the address a new badge is saved to: no site badge, no plugin', () {
      final z = MoodleZugang(Protokoll());
      final site = [for (final f in newBadge) f.key == 'courseid' ? const MapEntry('courseid', '1') : f];
      expect(sperrregelFuerKursbadge(u('/badges/edit.php'), newBadgeCourse: 1), isNotNull);
      expect(z.erlaubtFuerKursbadge('POST', u('/badges/edit.php'), newBadgeCourse: 1, formular: site), isFalse);
      expect(z.erlaubtFuerKursbadge('POST', u('/badges/edit.php'), newBadgeCourse: 43, formular: site), isFalse);
      expect(PluginAufrufer(z, 'zz').gesperrtDurch(u('/badges/edit.php')), isNotNull);
    });

    test('the allowlist: GET the forms, POST only with the fields of this badge', () {
      final z = MoodleZugang(Protokoll());
      const form = '/badges/edit.php?courseid=43&action=new';
      expect(z.erlaubtFuerKursbadge('GET', u(form), newBadgeCourse: 43), isTrue);
      expect(z.erlaubtFuerKursbadge('POST', u(form), newBadgeCourse: 43, formular: newBadge), isFalse);
      expect(z.erlaubtFuerKursbadge('GET', u('/badges/edit.php'), newBadgeCourse: 43), isFalse);
      expect(z.erlaubtFuerKursbadge('POST', u('/badges/edit.php'), newBadgeCourse: 43, formular: newBadge), isTrue);
      for (final (name, fields) in [
        ('an existing badge', [...newBadge, const MapEntry('id', '7')]),
        ('another course', [...newBadge, const MapEntry('courseid', '44')]),
        ('a site badge', [for (final f in newBadge) if (f.key != 'courseid') f]),
        ('another action', [...newBadge, const MapEntry('action', 'badge')]),
        ('no form marker', [for (final f in newBadge) if (!f.key.startsWith('_qf__')) f]),
      ]) {
        expect(z.erlaubtFuerKursbadge('POST', u('/badges/edit.php'), newBadgeCourse: 43, formular: fields), isFalse,
            reason: name);
      }

      const settings = '/badges/criteria_settings.php?badgeid=31&type=1';
      expect(z.erlaubtFuerKursbadge('GET', u(settings), badge: 31), isTrue);
      expect(z.erlaubtFuerKursbadge('POST', u(settings), badge: 31, formular: criterion), isTrue);
      // A stored criterion is saved to the address with edit=1 (#586).
      expect(z.erlaubtFuerKursbadge('POST', u('$settings&edit=1'), badge: 31, formular: criterion), isTrue);
      expect(z.erlaubtFuerKursbadge('POST', u('$settings&edit=2'), badge: 31, formular: criterion), isFalse);
      expect(z.erlaubtFuerKursbadge('POST', u(settings), badge: 32, formular: criterion), isFalse);
      for (final (name, fields) in [
        ('another badge in the body', [...criterion, const MapEntry('badgeid', '32')]),
        ('another type in the body', [...criterion, const MapEntry('type', '2')]),
        ('editing in the body', [...criterion, const MapEntry('edit', '1')]),
        ('adding a course', [...criterion, const MapEntry('addcourse', 'x')]),
        ('no activity ticked', [for (final f in criterion) f.key == 'module_101' ? const MapEntry('module_101', '0') : f]),
        ('no form marker', [for (final f in criterion) if (!f.key.startsWith('_qf__')) f]),
      ]) {
        expect(z.erlaubtFuerKursbadge('POST', u(settings), badge: 31, formular: fields), isFalse, reason: name);
      }
    });

    test('plugins and the general allowlist get none of them', () {
      final z = MoodleZugang(Protokoll());
      for (final a in [
        '/badges/edit.php?courseid=43&action=new',
        '/badges/criteria_settings.php?badgeid=31&type=1',
        '/badges/criteria_settings.php?badgeid=31&type=1&edit=1',
      ]) {
        expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
        expect(z.erlaubtZumLesen(u(a)), isFalse, reason: a);
        expect(PluginAufrufer(z, 'zz').gesperrtDurch(u(a)), isNotNull, reason: a);
      }
      expect(z.erlaubt('POST', u('/badges/edit.php'), newBadge), isFalse);
      expect(z.erlaubt('POST', u('/badges/criteria_settings.php?badgeid=31&type=1'), criterion), isFalse);
    });
  });

  group('Ausnahme Sicherungsdatei unter user/backup', () {
    const basis = 'https://m.example';

    test('die Sicherung mit forcedownload=1 ist erlaubt, mit und ohne Zahlen-Segment', () {
      for (final a in [
        '/pluginfile.php/5001/user/backup/kurs-k12-2026-10-18_090507.mbz?forcedownload=1',
        '/pluginfile.php/5001/user/backup/12/kurs-k12.mbz?forcedownload=1',
      ]) {
        expect(gesperrt(Uri.parse('$basis$a')), isFalse, reason: a);
      }
    });

    test('andere Nutzerpfade bleiben gesperrt, auch mit forcedownload=1', () {
      for (final a in [
        '/pluginfile.php/5001/user/private/abgabe.mbz?forcedownload=1',
        '/pluginfile.php/5001/user/icon/f1.mbz?forcedownload=1',
        '/pluginfile.php/5001/user/backupx/kurs.mbz?forcedownload=1',
      ]) {
        expect(gesperrt(Uri.parse('$basis$a')), isTrue, reason: a);
      }
    });

    test('andere Dateitypen unter user/backup bleiben gesperrt', () {
      for (final a in [
        '/pluginfile.php/5001/user/backup/notiz.pdf?forcedownload=1',
        '/pluginfile.php/5001/user/backup/liste.zip?forcedownload=1',
        '/pluginfile.php/5001/user/backup/kurs.mbz.html?forcedownload=1',
      ]) {
        expect(gesperrt(Uri.parse('$basis$a')), isTrue, reason: a);
      }
    });

    test('ohne forcedownload=1 bleibt die Sicherung gesperrt', () {
      for (final a in [
        '/pluginfile.php/5001/user/backup/kurs.mbz',
        '/pluginfile.php/5001/user/backup/kurs.mbz?forcedownload=0',
        '/pluginfile.php/5001/user/backup/kurs.mbz?forcedownload=1&x=1',
      ]) {
        expect(gesperrt(Uri.parse('$basis$a')), isTrue, reason: a);
      }
    });

    test(
      'Pfade mit .. bleiben gesperrt, auch wenn sie auf eine Sicherung enden',
      () {
        for (final a in [
          '/pluginfile.php/5001/user/backup/../private/abgabe.mbz?forcedownload=1',
          '/pluginfile.php/5001/user/backup/../../user/private/kurs.mbz?forcedownload=1',
          '/pluginfile.php/5001/user/backup/%2e%2e/private/kurs.mbz?forcedownload=1',
        ]) {
          expect(gesperrt(Uri.parse('$basis$a')), isTrue, reason: a);
        }
      },
    );
  });

  group('Ausnahme Teilnehmendenseite, nur für die Datenschutzprüfung (E36)', () {
    const basis = 'https://m.example';
    const genau = '/user/index.php?id=12&perpage=5000&tifirst=&tilast=';
    Uri u(String a) => Uri.parse('$basis$a');

    test('genau diese Form: für die Datenschutzprüfung erlaubt, für alle anderen gesperrt', () {
      final z = MoodleZugang(Protokoll());
      expect(sperrregelFuerNamenssperre(u(genau)), isNull);
      expect(z.erlaubtFuerNamenssperre(u(genau)), isTrue);
      // Die eingebauten Werkzeuge, Plugins (roh und als lesende Regel) und
      // der Browser der Bildschirmfotos bekommen sie nicht.
      expect(gesperrt(u(genau)), isTrue);
      expect(z.erlaubt('GET', u(genau)), isFalse);
      expect(z.erlaubtZumLesen(u(genau)), isFalse);
      final plugin = PluginAufrufer(z, 'Plugin „Beispiel“');
      expect(plugin.gesperrtDurch(u(genau)), isNotNull);
      final (weg, _) = browserPruefen('GET', '$basis$genau', instanz: Instanzadresse.ausEingabe(basis)!, seiten: {genau}, dokument: true);
      expect(weg, isNot(BrowserWeg.ueberApp));
    });

    test('jede andere Form und jede andere Seite zu Personen bleibt auch für die Datenschutzprüfung gesperrt', () {
      final z = MoodleZugang(Protokoll());
      for (final a in [
        '/user/index.php?id=12',
        '/user/index.php?id=12&perpage=5000',
        '/user/index.php?id=12&perpage=20&tifirst=&tilast=',
        '/user/index.php?id=12&perpage=5000&tifirst=A&tilast=',
        '/user/index.php?id=12&perpage=5000&tifirst=&tilast=&roleid=5',
        '/user/index.php?id=0&perpage=5000&tifirst=&tilast=',
        '/user/index.php?perpage=5000&id=12&tifirst=&tilast=',
        '/user/index.php?id=12&id=13&perpage=5000&tifirst=&tilast=',
        '/user/view.php?id=7&course=12',
        '/user/profile.php?id=7',
        '/user/index.php/x?id=12&perpage=5000&tifirst=&tilast=',
        '/grade/report/grader/index.php?id=12',
        '/enrol/users.php?id=12',
      ]) {
        expect(sperrregelFuerNamenssperre(u(a)), isNotNull, reason: a);
      }
      // Die Positivliste für die Datenschutzprüfung ist ebenso eng.
      for (final a in [
        '/user/index.php?id=12&perpage=5000',
        '/user/index.php?id=12&perpage=5000&tifirst=&tilast=&x=1',
        '/user/index.php?id=12&id=13&perpage=5000&tifirst=&tilast=',
        '/user/index.php?id=x&perpage=5000&tifirst=&tilast=',
        '/course/view.php?id=12',
      ]) {
        expect(z.erlaubtFuerNamenssperre(u(a)), isFalse, reason: a);
      }
    });

    test('genau eine Regel der Positivliste ist für die Datenschutzprüfung, und sie gilt für sonst niemanden', () {
      final regeln = MoodleZugang(Protokoll()).positivliste.where((e) => e.nurNamenssperre).toList();
      expect(regeln, hasLength(1));
      expect(regeln.single.methode, 'GET');
      expect(regeln.single.pfad, r'^/user/index\.php$');
      expect(regeln.single.lesend, isFalse);
      // Keine Adresse, die die Werkzeuge brauchen, hängt an ihr.
      final z = MoodleZugang(Protokoll());
      for (final a in werkzeugGet) {
        expect(z.erlaubtFuerNamenssperre(u(a)), isFalse, reason: a);
      }
    });
  });

  test('Protokoll ohne Parameterwerte', () {
    expect(
      adresseOhneWerte(
        Uri.parse(
          'https://m.example/mod/checklist/view.php?id=5008&studentid=45',
        ),
      ),
      '/mod/checklist/view.php?id=…&studentid=…',
    );
    expect(
      adresseOhneWerte(Uri.parse('https://m.example/user/index.php')),
      '/user/index.php',
    );
  });

  test(
    'Personenfelder werden entfernt, auch verschachtelt; idnumber bleibt',
    () {
      final aus = ohnePersonenfelder({
        'itemid': 5,
        'author': 'Erika Mustermann',
        'idnumber': 'LS2-A1',
        'list': [
          {'filename': 'a.pdf', 'author': 'Erika Mustermann', 'userid': 7},
        ],
      });
      expect(
        aus,
        isA<Map<String, Object?>>(),
        reason: 'dateibereiche() prüft genau diesen Typ',
      );
      expect(aus, {
        'itemid': 5,
        'idnumber': 'LS2-A1',
        'list': [
          {'filename': 'a.pdf'},
        ],
      });
    },
  );

  test('Fortschrittsliste: Fälligkeitsdatum nur mit editdates und gültiger Kombination', () {
    final z = MoodleZugang(Protokoll());
    final ziel = Uri.parse('https://m.example/mod/checklist/edit.php');
    const basis = [
      MapEntry('id', '103'),
      MapEntry('itemid', '1'),
      MapEntry('sesskey', 'abc'),
      MapEntry('displaytext', 'ZZ Planen'),
      MapEntry('linkurl', ''),
      MapEntry('updateitem', '1'),
    ];
    expect(z.erlaubt('POST', ziel, basis), isTrue);
    expect(
      z.erlaubt('POST', ziel, [
        ...basis,
        const MapEntry('editdates', '1'),
        const MapEntry('duetime[day]', '15'),
        const MapEntry('duetime[month]', '5'),
        const MapEntry('duetime[year]', '2026'),
      ]),
      isTrue,
    );
    expect(
      z.erlaubt('POST', ziel, [
        ...basis,
        const MapEntry('editdates', '1'),
        const MapEntry('duetimedisable', '1'),
      ]),
      isTrue,
    );
    expect(
      z.erlaubt('POST', ziel, [...basis, const MapEntry('openlinkinnewwindow', '1')]),
      isTrue,
    );
    expect(
      z.erlaubt('POST', ziel, [...basis, const MapEntry('openlinkinnewwindow', '0')]),
      isFalse,
    );
    // Ohne editdates sind Datumsfelder nicht erlaubt.
    expect(
      z.erlaubt('POST', ziel, [...basis, const MapEntry('duetimedisable', '1')]),
      isFalse,
    );
    expect(
      z.erlaubt('POST', ziel, [
        ...basis,
        const MapEntry('duetime[day]', '15'),
        const MapEntry('duetime[month]', '5'),
        const MapEntry('duetime[year]', '2026'),
      ]),
      isFalse,
    );
    // editdates ohne Datum und ohne duetimedisable oder gemischt ist nicht erlaubt.
    expect(z.erlaubt('POST', ziel, [...basis, const MapEntry('editdates', '1')]), isFalse);
    expect(
      z.erlaubt('POST', ziel, [
        ...basis,
        const MapEntry('editdates', '1'),
        const MapEntry('duetimedisable', '1'),
        const MapEntry('duetime[day]', '15'),
        const MapEntry('duetime[month]', '5'),
        const MapEntry('duetime[year]', '2026'),
      ]),
      isFalse,
    );
  });

  test('Fortschrittsliste: Bearbeitungsformular (action=edititem) eng erlaubt', () {
    final z = MoodleZugang(Protokoll());
    for (final a in [
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=edititem',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=edititem&editdates=on',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=edititem&editdates=1',
    ]) {
      final u = Uri.parse('https://m.example$a');
      expect(gesperrt(u), isFalse, reason: a);
      expect(z.erlaubt('GET', u), isTrue, reason: a);
      expect(z.erlaubtZumLesen(u), isFalse, reason: 'mit sesskey kein Plugin-Lesen: $a');
    }
    for (final a in [
      '/mod/checklist/edit.php?id=103&itemid=1&action=edititem',
      '/mod/checklist/edit.php?id=103&sesskey=abc&action=edititem',
      '/mod/checklist/edit.php?id=103&itemid=x&sesskey=abc&action=edititem',
      '/mod/checklist/edit.php?id=x&itemid=1&sesskey=abc&action=edititem',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=&action=edititem',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=edititem&editdates=off',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=edititem&editdates=on&extra=1',
      '/mod/checklist/edit.php?id=103&itemid=1&sesskey=abc&action=deleteitem&editdates=on',
    ]) {
      expect(z.erlaubt('GET', Uri.parse('https://m.example$a')), isFalse, reason: a);
    }
  });

  group('Gruppenüberschreibungen beim Test (#567)', () {
    final z = MoodleZugang(Protokoll());
    Uri u(String a) => Uri.parse('https://m.example$a');

    test('Liste und neues Gruppenformular: nur für die eingebauten Werkzeuge, nie für Plugins', () {
      for (final a in [
        '/mod/quiz/overrides.php?cmid=5001&mode=group',
        '/mod/quiz/overrideedit.php?cmid=5001&action=addgroup',
      ]) {
        expect(gesperrt(u(a)), isFalse, reason: a);
        expect(z.erlaubt('GET', u(a)), isTrue, reason: a);
        expect(z.erlaubtZumLesen(u(a)), isFalse, reason: a);
      }
    });

    test('Ändern und Löschen: Sperrliste und Positivliste der Werkzeuge bleiben zu', () {
      for (final a in [
        '/mod/quiz/overrideedit.php?id=7',
        '/mod/quiz/overridedelete.php',
      ]) {
        expect(gesperrt(u(a)), isTrue, reason: a);
        expect(z.erlaubt('GET', u(a)), isFalse, reason: a);
      }
    });

    test('Ändern und Löschen nur für die Nummer, die die App in der Gruppenliste gefunden hat', () {
      expect(sperrregelFuerGruppenueberschreibung(u('/mod/quiz/overrideedit.php?id=7'), 7), isNull);
      expect(sperrregelFuerGruppenueberschreibung(u('/mod/quiz/overridedelete.php'), 7), isNull);
      for (final a in [
        '/mod/quiz/overrideedit.php?id=8',
        '/mod/quiz/overrideedit.php?id=70',
        '/mod/quiz/overrideedit.php?id=7&action=duplicate',
        '/mod/quiz/overrideedit.php?id=7&userid=45',
        '/mod/quiz/overridedelete.php?id=7',
        '/mod/quiz/overrides.php?cmid=5001&mode=user',
        '/mod/assign/overrideedit.php?id=7',
        '/user/view.php?id=45',
      ]) {
        expect(sperrregelFuerGruppenueberschreibung(u(a), 7), isNotNull, reason: a);
      }
    });

    test('Speichern: nur Gruppenfelder, nie ein userid; Nummern nur in der Adresse', () {
      final ziel = u('/mod/quiz/overrideedit.php?cmid=5001&action=addgroup');
      const gut = [
        MapEntry('_qf__mod_quiz_form_edit_override_form', '1'),
        MapEntry('sesskey', 'abc'),
        MapEntry('groupid', '3'),
        MapEntry('submitbutton', 'Speichern'),
      ];
      expect(z.erlaubt('POST', ziel, gut), isTrue);
      for (final feld in const [
        MapEntry('userid', '45'),
        MapEntry('id', '7'),
        MapEntry('cmid', '5002'),
        MapEntry('action', 'adduser'),
        MapEntry('reset', '1'),
      ]) {
        expect(z.erlaubt('POST', ziel, [...gut, feld]), isFalse, reason: feld.key);
      }
      expect(z.erlaubt('POST', ziel, [
        for (final e in gut) e.key == 'groupid' ? const MapEntry('groupid', '0') : e,
      ]), isFalse);
      expect(z.erlaubt('POST', ziel, [
        for (final e in gut)
          if (e.key != 'groupid') e,
      ]), isFalse);
      expect(z.erlaubt('POST', u('/mod/quiz/overrideedit.php?cmid=5001&action=adduser'), gut), isFalse);
      expect(z.erlaubt('POST', u('/mod/quiz/overrideedit.php?id=7'), gut), isFalse,
          reason: 'bestehende nur über die Gruppenliste');
    });

    test('Die Regel je Nummer: auch die Positivliste prüft die Nummer', () {
      const formular = [
        MapEntry('_qf__mod_quiz_form_edit_override_form', '1'),
        MapEntry('sesskey', 'abc'),
      ];
      final ziel = u('/mod/quiz/overrideedit.php?id=7');
      expect(z.erlaubtFuerGruppenueberschreibung('GET', ziel, null, 7), isTrue);
      expect(z.erlaubtFuerGruppenueberschreibung('POST', ziel, formular, 7), isTrue);
      expect(z.erlaubtFuerGruppenueberschreibung('GET', ziel, null, 8), isFalse);
      expect(z.erlaubtFuerGruppenueberschreibung('POST', ziel, [...formular, const MapEntry('userid', '45')], 7), isFalse);
      final loeschen = u('/mod/quiz/overridedelete.php');
      const bestaetigung = [MapEntry('id', '7'), MapEntry('confirm', '1'), MapEntry('sesskey', 'abc')];
      expect(z.erlaubtFuerGruppenueberschreibung('POST', loeschen, bestaetigung, 7), isTrue);
      expect(z.erlaubtFuerGruppenueberschreibung('POST', loeschen, bestaetigung, 8), isFalse);
      expect(z.erlaubtFuerGruppenueberschreibung('GET', u('/mod/quiz/overridedelete.php?id=7'), null, 7), isFalse);
    });
  });

  group('learner-upload pluginfile areas (#24)', () {
    Uri u(String path) => Uri.parse('https://m.example$path');

    test('blocks learner-upload file areas for glossary, blog, journal, board, and kanban', () {
      for (final path in const [
        '/pluginfile.php/12/mod_glossary/attachment/7/beleg.pdf',
        '/pluginfile.php/12/mod_glossary/entry/7/skizze.png',
        '/pluginfile.php/12/mod_glossary/export/0/glossar.xml',
        '/pluginfile.php/1/blog/attachment/4/notiz.pdf',
        '/pluginfile.php/1/blog/post/4/bild.jpg',
        '/pluginfile.php/12/mod_journal/entry/5/eintrag.png',
        '/pluginfile.php/12/mod_journal/feedback/5/hinweis.pdf',
        '/pluginfile.php/12/mod_board/images/9/foto.jpg',
        '/pluginfile.php/12/mod_board/files/9/anhang.pdf',
        '/pluginfile.php/12/mod_kanban/attachments/3/karte.pdf',
      ]) {
        expect(gesperrt(u(path)), isTrue, reason: path);
      }
    });

    test('the glossary export is open to its own caller only, for exactly one address (#554)', () {
      final z = MoodleZugang(Protokoll());
      final export = u(glossaryExportAddress(12));
      expect(sperrregelFuerGlossarExport(export, context: 12), isNull);
      expect(glossaryExportAllowed('GET', export, context: 12), isTrue);
      // Tools, the browser for screenshots and plugins: The general rule for
      // files in the allowlist would match, so the blocklist has to hold.
      expect(gesperrt(export), isTrue);
      expect(EingebauterAufrufer(z).gesperrtDurch(export), isNotNull);
      expect(PluginAufrufer(z, 'zz').gesperrtDurch(export), isNotNull);
      for (final path in const [
        '/pluginfile.php/13/mod_glossary/export/0/0/export.xml?forcedownload=1',
        '/pluginfile.php/12/mod_glossary/export/0/0/export.xml',
        '/pluginfile.php/12/mod_glossary/export/0/7/export.xml?forcedownload=1',
        '/pluginfile.php/12/mod_glossary/export/0/0/export.xml?forcedownload=1&x=1',
        '/pluginfile.php/12/mod_glossary/entry/7/skizze.png',
        '/pluginfile.php/12/mod_glossary/attachment/7/beleg.pdf',
        '/user/index.php?id=12',
      ]) {
        expect(sperrregelFuerGlossarExport(u(path), context: 12), isNotNull, reason: path);
        expect(glossaryExportAllowed('GET', u(path), context: 12), isFalse, reason: path);
      }
      expect(glossaryExportAllowed('POST', export, context: 12), isFalse);
    });

    test('keeps activity intro, board background, and collaborative wiki attachments open', () {
      final z = MoodleZugang(Protokoll());
      for (final path in const [
        '/pluginfile.php/12/mod_glossary/intro/bild.png',
        '/pluginfile.php/12/mod_journal/intro/bild.png',
        '/pluginfile.php/12/mod_board/intro/bild.png',
        '/pluginfile.php/12/mod_board/background/0/hintergrund.jpg',
        '/pluginfile.php/12/mod_kanban/intro/bild.png',
        '/pluginfile.php/12/mod_wiki/attachments/4/diagramm.png',
      ]) {
        expect(gesperrt(u(path)), isFalse, reason: '$path ← ${sperrregel(u(path))}');
        expect(z.erlaubt('GET', u(path)), isTrue, reason: path);
      }
    });
  });

  group('mod_attendance (#869)', () {
    Uri u(String path) => Uri.parse('https://m.example$path');

    test('blocks all /mod/attendance/ pages for general callers and plugins', () {
      final z = MoodleZugang(Protokoll());
      for (final path in const [
        '/mod/attendance/view.php?id=104',
        '/mod/attendance/take.php?id=104&sessionid=10&grouptype=0',
        '/mod/attendance/report.php?id=104',
        '/mod/attendance/export.php?id=104',
        '/mod/attendance/absentee.php?id=104',
        '/mod/attendance/coursesummary.php?id=104',
        '/mod/attendance/tempusers.php?id=104',
        '/mod/attendance/manage.php?id=104&view=5',
        '/mod/attendance/sessions.php?id=104&action=1',
        '/mod/attendance/preferences.php?id=104',
      ]) {
        expect(gesperrt(u(path)), isTrue, reason: path);
        expect(z.erlaubt('GET', u(path)), isFalse, reason: path);
      }
    });

    test('dedicated attendance caller allows only narrow setup routes and safe POST fields', () {
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/manage.php?id=104&view=5'), cmid: 104), isNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/manage.php?id=105&view=5'), cmid: 104), isNotNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/take.php?id=104&sessionid=10&grouptype=0'), cmid: 104), isNotNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/sessions.php?id=104&action=1'), cmid: 104), isNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/sessions.php?id=104&action=2&sessionid=10'), cmid: 104, sessionId: 10), isNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/sessions.php?id=104&action=2&sessionid=11'), cmid: 104, sessionId: 10), isNotNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/sessions.php?id=104&action=3&sessionid=10'), cmid: 104, sessionId: 10), isNotNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/preferences.php?id=104'), cmid: 104), isNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/preferences.php?id=104&action=2&statusid=1'), cmid: 104), isNotNull);
      expect(sperrregelFuerAnwesenheit(u('/mod/attendance/preferences.php?id=104&action=3&statusid=1'), cmid: 104), isNotNull);

      final baseAdd = <MapEntry<String, String>>[
        const MapEntry('id', '104'),
        const MapEntry('action', '1'),
        const MapEntry('sesskey', 'abc'),
        const MapEntry('_qf__mod_attendance_form_addsession', '1'),
        const MapEntry('sessiontype', '0'),
        const MapEntry('submitbutton', 'Hinzufügen'),
      ];
      expect(attendanceErlaubt('POST', u('/mod/attendance/sessions.php'), cmid: 104, fields: baseAdd), isTrue);
      for (final allowedExtra in const [
        MapEntry('studentscanmark', '1'),
        MapEntry('includeqrcode', '1'),
        MapEntry('rotateqrcode', '1'),
        MapEntry('studentpassword', 'konf2027'),
        MapEntry('automark', '1'),
        MapEntry('usedefaultsubnet', '1'),
        MapEntry('subnet', '10.0.0.0/8'),
        MapEntry('preventsharedip', '2'),
      ]) {
        expect(
          attendanceErlaubt('POST', u('/mod/attendance/sessions.php'), cmid: 104, fields: [...baseAdd, allowedExtra]),
          isTrue,
          reason: '${allowedExtra.key}=${allowedExtra.value}',
        );
      }
      for (final forbidden in const [
        MapEntry('addmultiply', '1'),
        MapEntry('unknown_field', '1'),
      ]) {
        expect(
          attendanceErlaubt('POST', u('/mod/attendance/sessions.php'), cmid: 104, fields: [...baseAdd, forbidden]),
          isFalse,
          reason: '${forbidden.key}=${forbidden.value}',
        );
      }
      final baseGroupAdd = <MapEntry<String, String>>[
        const MapEntry('id', '104'),
        const MapEntry('action', '1'),
        const MapEntry('sesskey', 'abc'),
        const MapEntry('_qf__mod_attendance_form_addsession', '1'),
        const MapEntry('sessiontype', '1'),
        const MapEntry('submitbutton', 'Hinzufügen'),
      ];
      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/sessions.php'),
          cmid: 104,
          fields: [
            ...baseGroupAdd,
            const MapEntry('groups[]', '7'),
            const MapEntry('groups[]', '8'),
          ],
        ),
        isTrue,
        reason: 'group session with numeric groups[] is allowed',
      );
      expect(
        attendanceErlaubt('POST', u('/mod/attendance/sessions.php'), cmid: 104, fields: baseGroupAdd),
        isFalse,
        reason: 'group session without groups[] is blocked',
      );
      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/sessions.php'),
          cmid: 104,
          fields: [...baseGroupAdd, const MapEntry('groups[]', 'abc')],
        ),
        isFalse,
        reason: 'non-numeric groups[] is blocked',
      );

      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/preferences.php'),
          cmid: 104,
          allowedStatusIds: {1},
          fields: const [
            MapEntry('id', '104'),
            MapEntry('statusset', '0'),
            MapEntry('sesskey', 'abc'),
            MapEntry('action', '2'),
            MapEntry('statusid', '1'),
          ],
        ),
        isFalse,
        reason: 'delete status without confirm=1 must stay blocked',
      );
      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/preferences.php'),
          cmid: 104,
          allowedStatusIds: {1},
          fields: const [
            MapEntry('id', '104'),
            MapEntry('statusset', '0'),
            MapEntry('sesskey', 'abc'),
            MapEntry('action', '2'),
            MapEntry('statusid', '1'),
            MapEntry('confirm', '1'),
          ],
        ),
        isTrue,
        reason: 'delete status with confirm=1 for allowed status id',
      );
      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/preferences.php'),
          cmid: 104,
          allowedStatusIds: {1},
          fields: const [
            MapEntry('id', '104'),
            MapEntry('statusset', '0'),
            MapEntry('sesskey', 'abc'),
            MapEntry('action', '2'),
            MapEntry('statusid', '99'),
            MapEntry('confirm', '1'),
          ],
        ),
        isFalse,
        reason: 'delete status for unknown status id must stay blocked',
      );
      expect(
        attendanceErlaubt(
          'POST',
          u('/mod/attendance/preferences.php'),
          cmid: 104,
          allowedStatusIds: {1},
          fields: const [
            MapEntry('id', '104'),
            MapEntry('statusset', '0'),
            MapEntry('sesskey', 'abc'),
            MapEntry('action', '3'),
            MapEntry('statusid', '1'),
          ],
        ),
        isTrue,
        reason: 'hide status for allowed status id',
      );
    });
  });
}
