// The course page with blocks and the settings form of block_completion_progress
// for [MoodleDoppel], built like the pages of Moodle 5.1 and the block version
// 2026101200: blocks are only configured while editing is on, the form is
// course/view.php?bui_editid, adding and deleting are links with the sesskey.
import 'dart:io';

import 'moodle_doppel.dart';

const coursePath = '/course/view.php';

/// What the block shows about completion; it must never reach the AI.
const blockContent = 'ZZ Fortschritt 37 %';

/// A group of the course in the form; its name must never reach the AI.
const blockGroup = 'ZZ Gruppe Mustermann';

class CourseBlockDouble extends MoodleDoppel {
  CourseBlockDouble({super.basispfad}) {
    seiten[coursePath] = _page;
    seiten['/course/edit.php'] = (_) => _courseForm();
    formulare[coursePath] = SeitenFormular(_save, ziel: (q) => '$coursePath?id=${q['id']}');
    schreibseiten[coursePath] = SchreibSeite(
      _act,
      wenn: (q) => q.containsKey('bui_addblock') || q.containsKey('bui_deleteid'),
      ziel: (q) => '$coursePath?id=${q['id']}',
    );
    lesedienste['core_block_fetch_addable_blocks'] = (_) => [
          {'name': 'html', 'title': 'Text'},
          if (addable) {'name': 'completion_progress', 'title': 'Fortschrittsbalken'},
        ];
  }

  /// Block number -> settings of the form.
  final blocks = <int, Map<String, String>>{};

  bool addable = true;
  bool completion = true;

  /// Completion tracking of the whole site is off: the course form only holds a
  /// hidden field.
  bool completionOffOnSite = false;
  bool editing = false;

  /// Every switch of the editing mode, in order.
  final toggles = <bool>[];

  /// The site forces icons in the bar (forceiconsinbar): the form has no field.
  bool forcedIcons = false;

  /// Fields of the last save.
  Map<String, List<String>> submitted = {};

  static Map<String, String> defaults() => {
        'config_orderby': 'orderbytime',
        'config_longbars': 'squeeze',
        'config_progressBarIcons': '0',
        'config_showpercentage': '0',
        'config_progressTitle': '',
        'config_activitiesincluded': 'activitycompletion',
        'config_group': 'group-7',
        'bui_pagetypepattern': 'course-view-*',
        'bui_defaultregion': 'side-pre',
        'bui_defaultweight': '0',
        'bui_visible': '1',
        'bui_region': 'side-pre',
        'bui_weight': '0',
      };

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad != coursePath || !query.containsKey('edit')) return false;
    editing = query['edit'] == '1';
    toggles.add(editing);
    r.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set(HttpHeaders.locationHeader, '$basis$coursePath?id=${query['id']}');
    await r.response.close();
    return true;
  }

  void _act(Map<String, String> q) {
    if (!editing) return;
    if (q['bui_addblock'] case final name?) {
      if (name == 'completion_progress' && addable) {
        blocks[70 + blocks.length] = defaults();
      }
    } else if (q['bui_confirm'] == '1') {
      blocks.remove(int.parse(q['bui_deleteid']!));
    }
  }

  void _save(Map<String, String> query, Map<String, List<String>> f) {
    submitted = f;
    final block = blocks[int.parse(query['bui_editid']!)];
    if (block == null || !editing) return;
    for (final key in block.keys.toList()) {
      if (f[key] case final value?) block[key] = value.last;
    }
  }

  String _page(Map<String, String> q) {
    final id = int.tryParse(q['bui_editid'] ?? '');
    return '<html><head><script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","contextid":55,"courseId":${q['id']}};</script></head>'
        '<body class="format-topics path-course-view course-${q['id']} context-55${editing ? ' editing' : ''}">'
        '<div id="region-main">${id != null && editing && blocks.containsKey(id) ? _form(id) : ''}</div>'
        '<aside data-blockregion="side-pre">${[
          for (final e in blocks.entries)
            if (editing || e.value['bui_visible'] == '1')
              '<section data-block="completion_progress" data-instance-id="${e.key}"><h3>Fortschritt</h3>$blockContent</section>',
        ].join()}</aside></body></html>';
  }

  String _form(int id) {
    final v = blocks[id]!;
    const options = {
      'config_orderby': ['orderbytime', 'orderbycourse'],
      'config_longbars': ['squeeze', 'scroll', 'wrap'],
      'config_progressBarIcons': ['0', '1'],
      'config_showpercentage': ['0', '1'],
      'config_activitiesincluded': ['activitycompletion', 'selectedactivities'],
      'config_group': ['0', 'group-7'],
      'bui_pagetypepattern': ['*', 'course-*', 'course-view-*'],
      'bui_defaultregion': ['side-pre'],
      'bui_defaultweight': ['0'],
      'bui_visible': ['0', '1'],
      'bui_region': ['side-pre'],
      'bui_weight': ['0'],
    };
    String hidden(String name, String value) => '<input type="hidden" name="$name" value="$value">';
    return '<form action="$basis$coursePath?id=${MoodleDoppel.kurs}&amp;bui_editid=$id" method="post">'
        '${hidden('blockid', '$id')}${hidden('blockname', 'completion_progress')}${hidden('blockregion', '')}'
        '${hidden('pagehash', '')}${hidden('sesskey', MoodleDoppel.sesskey)}'
        '${hidden('_qf__block_completion_progress_edit_form', '1')}${hidden('mform_isexpanded_id_configheader', '1')}'
        '${[
          for (final e in options.entries)
            if (!(forcedIcons && e.key == 'config_progressBarIcons'))
            '<select name="${e.key}">${[
              for (final o in e.value)
                '<option value="$o"${v[e.key] == o ? ' selected' : ''}>${o == 'group-7' ? blockGroup : o}</option>',
            ].join()}</select>',
        ].join()}'
        '<input type="text" name="config_progressTitle" value="${v['config_progressTitle']}">'
        '<input type="submit" name="submitbutton" value="Änderungen speichern">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }

  String _courseForm() => completionOffOnSite
      ? '<form><input type="hidden" name="enablecompletion" value="0"></form>'
      : '<form><select name="enablecompletion">'
      '<option value="0"${completion ? '' : ' selected'}>Nein</option>'
      '<option value="1"${completion ? ' selected' : ''}>Ja</option></select></form>';
}
