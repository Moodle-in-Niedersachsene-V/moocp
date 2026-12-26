// Handlers of mod_lesson for the [MoodleDoppel]: the list of pages (edit.php),
// the form of a page (editpage.php) and deleting and moving (lesson.php). Built
// after the source of Moodle 5.1, not measured: answers are saved by position,
// an emptied one is deleted, a jump the form does not offer is shown
// unselected, scores are frozen without custom scoring, and three page types
// are created without a form. No page shows attempts.
import 'dart:convert';

import 'moodle_doppel.dart';

const lessonCmid = 401;
const lessonName = 'ZZ Lektion';

const _list = '/mod/lesson/edit.php';
const _form = '/mod/lesson/editpage.php';
const _action = '/mod/lesson/lesson.php';

const _other = '@#wronganswer#@';

/// An answer row of lesson_answers.
class ZzAnswer {
  ZzAnswer(this.id, {this.answer = '', this.response = '', this.jumpto = 0, this.score = 0});
  int id;
  String answer;
  String response;
  int jumpto;
  int score;
}

class ZzPage {
  ZzPage(this.id, this.qtype, this.title, {this.contents = '<p>ZZ Text</p>', List<ZzAnswer>? answers})
      : answers = answers ?? [];
  final int id;
  final int qtype;
  String title;
  String contents;
  final options = <String>{};
  List<ZzAnswer> answers;
}

class LessonDoppel extends MoodleDoppel {
  LessonDoppel({super.basispfad}) {
    aktivitaet(lessonCmid, 'lesson', lessonName);
    modeditZusatz[lessonCmid] = () => '<select name="custom"><option value="${custom ? 1 : 0}" selected>x</option></select>'
        '<select name="maxanswers"><option value="$maxAnswers" selected>$maxAnswers</option></select>';
    seiten[_list] = (_) => _overview();
    seiten[_form] = (q) => _editForm(q);
    formulare[_form] = SeitenFormular(_save, ziel: (_) => '$_list?id=$lessonCmid');
    formulare[_action] = SeitenFormular(_act, ziel: (_) => '$_list?id=$lessonCmid');
    pages.addAll([
      ZzPage(1, 20, 'ZZ Start', answers: [ZzAnswer(11, answer: 'Weiter', jumpto: -1)])
        ..options.addAll(['layout', 'display']),
      ZzPage(2, 3, 'ZZ Frage', answers: [
        ZzAnswer(21, answer: '<p>Rot</p>', response: '<p>Richtig</p>', jumpto: -1, score: 1),
        ZzAnswer(22, answer: '<p>Blau</p>', jumpto: 0),
        ZzAnswer(23, answer: '<p>Grün</p>', jumpto: 1),
      ]),
    ]);
  }

  final pages = <ZzPage>[];
  bool custom = true;

  /// Moodle puts new pages first instead of where the request says.
  bool newPagesFirst = false;
  int maxAnswers = 4;

  /// The list as the user last chose to see it.
  String listMode = 'collapsed';

  /// Page ids somebody has answered; deleting the page loses them.
  final attempts = <int>{};

  /// The fields of every saved page form.
  final sent = <Map<String, String>>[];

  int _next = 100;

  ZzPage page(int id) => pages.firstWhere((p) => p.id == id);

  static String _esc(String s) => const HtmlEscape().convert(s);
  static String _attr(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);

  String _overview() {
    if (pages.isEmpty) return '<div class="generalbox firstpageoptions">Womit beginnen?</div>';
    final rows = [
      for (final p in pages)
        listMode == 'collapsed'
            ? '<tr><td><a href="$basis$_list?id=$lessonCmid&mode=single&pageid=${p.id}" id="lesson-${p.id}">'
                '${_esc(p.title)}</a></td></tr>'
            : '<table><thead><tr><th scope="col"><a id="lesson-${p.id}"></a>${_esc(p.title)}</th></tr></thead>'
                '<tbody><tr><td>${p.contents}</td></tr></tbody></table>',
    ].join();
    return '<table class="generaltable">$rows</table>';
  }

  static const _types = {20: 'branchtable', 3: 'multichoice', 2: 'truefalse', 1: 'shortanswer', 8: 'numerical',
      5: 'matching', 10: 'essay', 21: 'endofbranch', 30: 'cluster', 31: 'endofcluster'};

  /// The number of answer fields of the form, matching with its two extra ones.
  int _slots(int qtype) => switch (qtype) { 2 => 2, 5 => maxAnswers + 2, 10 || 21 || 30 || 31 => 0, _ => maxAnswers };

  Map<int, String> _jumpOptions(int qtype, int pageid) => {
        0: 'Diese Seite',
        -1: 'Nächste Seite',
        -40: 'Vorherige Seite',
        -9: 'Ende',
        // Only the content page builds its own list; the other forms take
        // lesson_page::get_jumptooptions.
        if (qtype == 20) ...{-50: 'Ungesehen', -60: 'Zufall', -70: 'Zweig'},
        if (qtype == 30) -80: 'Cluster',
        // Which offers no other pages at the start.
        if (qtype == 20 || pageid != 0) for (final p in pages) p.id: p.title,
      };

  String _editForm(Map<String, String> q) {
    final edit = q['edit'] == '1';
    final pageid = int.parse(q['pageid']!);
    final old = edit ? page(pageid) : null;
    final qtype = old?.qtype ?? int.parse(q['qtype']!);
    final type = _types[qtype]!;
    String hidden(String n, String v) => '<input type="hidden" name="$n" value="${_attr(v)}">';
    String input(String n, String v) => '<input type="text" name="$n" value="${_attr(v)}">';
    String editor(String n, String v) => '<textarea name="$n[text]">${_esc(v)}</textarea>'
        '${hidden('$n[format]', '1')}${hidden('$n[itemid]', '700')}';
    String box(String n) => '<input type="checkbox" name="$n" value="1"'
        '${(old == null ? n != 'qoption' && n != 'enableotheranswers' : old.options.contains(n)) ? ' checked' : ''}>';
    String jump(int slot, int? value, int fallback) {
      final wanted = old == null ? fallback : value ?? fallback;
      return '<select name="jumpto[$slot]">${[
        for (final o in _jumpOptions(qtype, pageid).entries)
          '<option value="${o.key}"${o.key == wanted ? ' selected' : ''}>${_esc(o.value)}</option>'
      ].join()}</select>';
    }

    String score(int slot, int value) => custom ? input('score[$slot]', '$value') : '<span>$value</span>';

    var answers = [...?old?.answers];
    ZzAnswer? otherAnswer;
    if (answers.isNotEmpty && answers.last.answer == _other) otherAnswer = answers.removeLast();
    ZzAnswer? row(int i) => i < answers.length ? answers[i] : null;

    final body = StringBuffer();
    if (const {1, 3}.contains(qtype)) body.write(box('qoption'));
    if (qtype == 20) body.write('${box('layout')}${box('display')}');
    for (var i = 0; i < _slots(qtype); i++) {
      final a = row(i);
      final value = a?.answer ?? '';
      body.write(const {2, 3, 5}.contains(qtype)
          ? editor('answer_editor[$i]', value)
          : input('answer_editor[$i]', value));
      if (qtype == 5 && i >= 2) body.write(input('response_editor[$i]', a?.response ?? ''));
      if (const {1, 2, 3, 8}.contains(qtype)) body.write(editor('response_editor[$i]', a?.response ?? ''));
      if (qtype == 5 && i >= 2) continue;
      body.write(jump(i, a?.jumpto, i == 0 || qtype == 20 && i > 0 ? (qtype == 20 && i == 0 ? 0 : -1) : 0));
      if (qtype != 20) body.write(score(i, a?.score ?? (i == 0 ? 1 : 0)));
    }
    if (const {1, 8}.contains(qtype)) {
      final slot = maxAnswers + 1;
      body.write(hidden('enableotheranswers', '0'));
      body.write('<input type="checkbox" name="enableotheranswers" value="1"${otherAnswer != null ? ' checked' : ''}>');
      body.write(editor('response_editor[$slot]', otherAnswer?.response ?? ''));
      body.write(jump(slot, otherAnswer?.jumpto, -1));
      body.write(score(slot, otherAnswer?.score ?? 0));
    }
    if (const {10, 21, 30, 31}.contains(qtype)) {
      body.write(jump(0, row(0)?.jumpto, -1));
      if (qtype == 10) body.write(score(0, row(0)?.score ?? 1));
    }
    return '<form class="mform" method="post" action="editpage.php">'
        '${hidden('sesskey', MoodleDoppel.sesskey)}${hidden('_qf__lesson_add_page_form_$type', '1')}'
        '${hidden('returnto', '$basis$_list?id=$lessonCmid#lesson-$pageid')}'
        '${hidden('id', '$lessonCmid')}${hidden('pageid', '$pageid')}${hidden('qtype', '$qtype')}'
        '${input('title', old?.title ?? '')}${editor('contents_editor', old?.contents ?? '')}$body'
        '${edit ? hidden('edit', '1') : ''}'
        '<input type="submit" name="submitbutton" value="Seite speichern">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }

  void _save(Map<String, String> q, Map<String, List<String>> felder) {
    final f = {for (final e in felder.entries) e.key: e.value.last};
    final qtype = int.parse(f['qtype']!);
    final pageid = int.parse(f['pageid']!);
    final edit = f['edit'] == '1';
    // construction_override: these types are created at once.
    if (!edit && const {21, 30, 31}.contains(qtype)) {
      _createDirect(qtype, pageid);
      return;
    }
    sent.add(f);
    final ZzPage p;
    if (edit) {
      p = page(pageid);
    } else {
      p = ZzPage(_next++, qtype, '');
      pages.insert(pageid == 0 || newPagesFirst ? 0 : pages.indexOf(page(pageid)) + 1, p);
    }
    if (const {20, 1, 2, 3, 5, 8, 10}.contains(qtype) && (f['title'] ?? '').isEmpty) {
      throw const MoodleFehlerAntwort(200, '<form><input name="_qf__lesson_add_page_form_x">Pflichtfeld</form>');
    }
    // The form requires the first answers (add_answer(…, true)).
    final firstAnswer = qtype == 5 ? 2 : 0;
    for (var i = firstAnswer; i < firstAnswer + (const {2: 2, 3: 2, 5: 2, 1: 1, 8: 1, 20: 1}[qtype] ?? 0); i++) {
      if ((f['answer_editor[$i][text]'] ?? f['answer_editor[$i]'] ?? '').isEmpty) {
        throw const MoodleFehlerAntwort(200, '<form><input name="_qf__lesson_add_page_form_x">Pflichtfeld</form>');
      }
    }
    p.title = (f['title'] ?? '').replaceAll(RegExp(r'<[^>]*>'), '');
    p.contents = f['contents_editor[text]'] ?? '';
    p.options
      ..clear()
      ..addAll([for (final o in const ['qoption', 'layout', 'display']) if (f[o] == '1') o]);

    String? posted(int i) => f['answer_editor[$i][text]'] ?? f['answer_editor[$i]'];
    void write(ZzAnswer a, int i, {String? answer}) {
      a.answer = answer ?? posted(i) ?? a.answer;
      a.response = f['response_editor[$i][text]'] ?? f['response_editor[$i]'] ?? a.response;
      a.jumpto = int.tryParse(f['jumpto[$i]'] ?? '') ?? a.jumpto;
      if (custom) a.score = int.tryParse(f['score[$i]'] ?? '') ?? a.score;
    }

    if (const {10, 21, 30, 31}.contains(qtype)) {
      if (p.answers.isEmpty) p.answers.add(ZzAnswer(_next++));
      write(p.answers.first, 0);
      return;
    }
    final other = f['enableotheranswers'] == '1';
    final slots = _slots(qtype);
    final rows = [...p.answers];
    final kept = <ZzAnswer>[];
    for (var i = 0; i < slots; i++) {
      final existing = i < rows.length ? rows[i] : null;
      final text = posted(i) ?? '';
      // Matching keeps the two rows of right and wrong even when empty.
      if (text.isEmpty && !(qtype == 5 && i < 2)) continue;
      final a = existing ?? ZzAnswer(_next++);
      write(a, i);
      kept.add(a);
    }
    if (other) {
      // The „other" row sits at the maximum: below it, it is deleted and new.
      final a = rows.length > slots ? rows[slots] : ZzAnswer(_next++);
      write(a, maxAnswers + 1, answer: _other);
      kept.add(a);
    }
    // Rows beyond the fields of the form stay.
    if (!other && rows.length > slots) kept.addAll(rows.sublist(slots));
    p.answers = kept;
  }

  void _createDirect(int qtype, int pageid) {
    final at = pageid == 0 ? 0 : pages.indexOf(page(pageid)) + 1;
    if (qtype == 21 && !pages.take(at).any((p) => p.qtype == 20)) return;
    final title = const {21: 'Ende des Zweigs', 30: 'Cluster', 31: 'Ende des Clusters'}[qtype]!;
    pages.insert(
        at,
        ZzPage(_next++, qtype, title, contents: title, answers: [
          ZzAnswer(_next++, jumpto: qtype == 30 ? -80 : (qtype == 31 ? -1 : pages.take(at).lastWhere((p) => p.qtype == 20).id))
        ]));
  }

  void _act(Map<String, String> q, Map<String, List<String>> felder) {
    final f = {for (final e in felder.entries) e.key: e.value.last};
    final p = page(int.parse(f['pageid']!));
    pages.remove(p);
    if (f['action'] == 'delete') {
      attempts.remove(p.id);
      return;
    }
    final after = int.parse(f['after']!);
    pages.insert(after == 0 ? 0 : pages.indexOf(page(after)) + 1, p);
  }
}
