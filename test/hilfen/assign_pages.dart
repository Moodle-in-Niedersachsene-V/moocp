// Pages of the assignment activity for the tests of the submission block (E52).
//
// CONSTRUCTED, NOT CAPTURED: These pages are written by hand from the source of
// Moodle 4.5 and 5.1 (mod/assign: mod_form.php, renderer.php,
// user_submission_actionmenu.php, submission/onlinetext/locallib.php). They hold
// only the names and classes the block and the tool rely on, and they prove
// nothing about a real Moodle. During the acceptance in a test course they must
// be replaced by captured pages from Moodle 4.5 and 5.1 (with invented data).
// The editor is a stand-in for TinyMCE with the few functions the block calls.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/submission_block.dart';

const assignCmid = 101;
const assignUserId = 42;
const elementFile = 'element.html';
const elementFrame =
    '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/$elementFile" title="ZZ Element" height="200"></iframe>';

/// A block of a version older than the current one, as [knowOlderVersion] makes
/// it known to moocp.
const olderVersion = 3;
const _olderScript = '/* moocp:abgabebaustein:$olderVersion:anfang */ alt(); /* moocp:abgabebaustein:ende */';
const olderBlock = '<script>$_olderScript</script>';

/// Until the end of the test, or of the current group member.
void knowOlderVersion() {
  olderSubmissionBlockVersions[olderVersion] = _olderScript;
  addTearDown(olderSubmissionBlockVersions.clear);
}

/// An element that keeps to the channel; [extra] is further code.
String channelElement([String extra = '']) => '''
<!DOCTYPE html>
<html lang="de"><head><title>ZZ Element</title></head><body>
<script>
var answered = false;
addEventListener('message', function (e) {
  if (e.source !== parent || !e.data || e.data.moocpSubmission !== 1 || e.data.type !== 'load') { return; }
  answered = true;
});
function register() { parent.postMessage({ moocpSubmission: 1, type: 'register' }, '*'); }
function handIn(state) { parent.postMessage({ moocpSubmission: 1, type: 'submit', state: state }, '*'); }
register();
$extra
</script></body></html>''';

const _text = HtmlEscape();
const _attribute = HtmlEscape(HtmlEscapeMode.attribute);

/// The settings of an assignment as its edit form shows and sends them.
class AssignSettings {
  String name = 'ZZ Aufgabe';
  String intro = '<p>ZZ Beschreibung</p>\n$elementFrame';
  bool drafts = false;
  bool onlineText = false;
  bool wordLimit = true;
  bool alwaysShow = false;
  bool team = false;

  /// Null: the administration has not enabled time limits.
  bool? timeLimit;

  /// Moodle freezes two settings once there are submissions: the value as text and
  /// in a hidden field (HTML_QuickForm_select::getFrozenHtml).
  bool frozen = false;

  /// The form of mod_assign_mod_form, without the tag `<form>`.
  String fields(String Function(String html) forEditor) => [
        '<input type="hidden" name="modulename" value="assign">',
        '<input type="hidden" name="_qf__mod_assign_mod_form" value="1">',
        _row('name', 'Name', 'text', '<input type="text" id="id_name" name="name" value="${_attribute.convert(name)}">'),
        _row('introeditor', 'Beschreibung', 'editor',
            '<textarea name="introeditor[text]">${_text.convert(forEditor(intro))}</textarea>'
            '<input type="hidden" name="introeditor[format]" value="1">'
            '<input type="hidden" name="introeditor[itemid]" value="777">'),
        _row('alwaysshowdescription', 'Beschreibung immer anzeigen', 'checkbox', _checkbox('alwaysshowdescription', alwaysShow)),
        if (timeLimit case final on?)
          _row('timelimit', 'Zeitbegrenzung', 'duration',
              '<input type="text" id="id_timelimit_number" name="timelimit[number]" value="10">'
              '<select id="id_timelimit_timeunit" name="timelimit[timeunit]"><option value="60" selected>Minuten</option></select>'
              '${_labelled('timelimit[enabled]', 'Aktivieren', on)}'),
        _row('submissionplugins', 'Abgabetypen', 'group',
            '${_labelled('assignsubmission_onlinetext_enabled', 'Texteingabe online', onlineText)}'
            '${_labelled('assignsubmission_file_enabled', 'Dateiabgabe', false)}'),
        _row('assignsubmission_onlinetext_wordlimit_group', 'Wortgrenze', 'group',
            '<input type="text" name="assignsubmission_onlinetext_wordlimit" value="50">'
            '${_labelled('assignsubmission_onlinetext_wordlimit_enabled', 'Aktivieren', wordLimit)}'),
        _yesNo('submissiondrafts', 'Abgabetaste muss gedrückt werden', drafts),
        _yesNo('teamsubmission', 'Teilnehmer/innen geben in Gruppen ab', team),
      ].join('\n');

  /// What Moodle stores from the sent [sent].
  void store(Map<String, List<String>> sent) {
    bool on(String field) => !const {null, '', '0'}.contains(sent[field]?.last);
    name = sent['name']!.last;
    intro = sent['introeditor[text]']!.last;
    alwaysShow = on('alwaysshowdescription');
    onlineText = on('assignsubmission_onlinetext_enabled');
    wordLimit = on('assignsubmission_onlinetext_wordlimit_enabled');
    if (!frozen) {
      drafts = on('submissiondrafts');
      team = on('teamsubmission');
    }
    if (timeLimit != null) timeLimit = on('timelimit[enabled]');
  }

  String _yesNo(String field, String label, bool on) => frozen
      ? _row(field, label, 'selectyesno', '${on ? 'Ja' : 'Nein'}<input type="hidden" name="$field" value="${on ? 1 : 0}" id="id_$field">')
      : _row(field, label, 'selectyesno', '<select id="id_$field" name="$field"><option value="0"${on ? '' : ' selected'}>'
          'Nein</option><option value="1"${on ? ' selected' : ''}>Ja</option></select>');

  static String _checkbox(String field, bool on) =>
      '<input type="checkbox" id="id_$field" name="$field" value="1"${on ? ' checked' : ''}>';

  static String _labelled(String field, String label, bool on) =>
      '<label class="form-check">${_checkbox(field, on)} $label</label>';

  static String _row(String field, String label, String type, String control) =>
      '<div class="fitem row" id="fitem_id_$field"><div class="col-form-label"><label for="id_$field">$label</label></div>'
      '<div class="felement" data-fieldtype="$type">$control</div></div>';
}

/// The documentation link of the edit page, as Moodle 5.1 builds it.
const assignDocsLink = '<a href="https://docs.moodle.org/501/de/mod/assign/mod">ZZ Dokumentation</a>';

/// `M.cfg` of the edit page.
const assignEditCfg = '<script>M.cfg = {"sesskey":"zz","theme":"boost"};</script>';

String _page(String body, {bool ids = true}) => '''
<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><title>ZZ Aufgabe</title>
<script>var M = {}; ${ids ? 'M.cfg = {"contextInstanceId": $assignCmid, "userId": $assignUserId, "sesskey": "zz"};' : ''}</script>
</head><body>$body</body></html>''';

/// The header of the activity: the description, wrapped by format_text, and next to
/// it the instructions, which Moodle shows on the edit page.
String _description(String intro, {String instructions = ''}) =>
    '<div class="activity-description" id="intro"><div class="box generalbox boxaligncenter">'
    '<div class="no-overflow">$intro</div>${instructions.isEmpty ? '' : '<div class="no-overflow">$instructions</div>'}</div></div>';

/// The assignment page of a learner. [saved]: the saved online text; [shortened]:
/// Moodle shows a shortened text next to the full one. [link]: the button as a
/// link instead of a small form. [canSubmit]: Moodle's button for the final
/// submission is there. [otherCells]: further rows of the status table.
String assignViewPage(
  String intro, {
  String? saved,
  bool shortened = false,
  bool canEdit = true,
  bool table = true,
  bool link = false,
  bool ids = true,
  bool canSubmit = false,
  String otherCells = '',
}) =>
    _page([
      _description(intro),
      if (canEdit && link) '<a href="?id=$assignCmid&amp;action=editsubmission">Abgabe bearbeiten</a>',
      if (canEdit && !link)
        '<form method="get" action="/mod/assign/view.php"><input type="hidden" name="id" value="$assignCmid">'
            '<input type="hidden" name="action" value="editsubmission"><button>Abgabe bearbeiten</button></form>',
      if (canSubmit)
        '<form method="get" action="/mod/assign/view.php"><input type="hidden" name="action" value="submit">'
            '<button>Aufgabe abgeben</button></form>',
      if (table)
        '<div class="submissionstatustable"><table class="generaltable">$otherCells<tr><th>Texteingabe online</th><td>'
            '${shortened && saved != null ? '<div class="box boxaligncenter plugincontentsummary summary_assignsubmission_onlinetext_7">'
                '<div class="no-overflow">${saved.substring(0, saved.length - 20)}...</pre></div></div>'
                '<div class="box boxaligncenter hidefull full_assignsubmission_onlinetext_7"><div class="no-overflow">$saved</div></div>'
                : '<div class="box boxaligncenter plugincontentsummary summary_assignsubmission_onlinetext_7">'
                    '<div class="no-overflow">${saved ?? ''}</div></div>'}'
            '</td></tr></table></div>',
    ].join('\n'), ids: ids);

/// How the stand-in for the editor behaves.
enum EditorKind {
  /// A plain text area.
  none,

  /// Starts after the page and takes over the content of the text area.
  tiny,

  /// Is there with the page but starts late, with what the server had sent.
  late,

  /// Starts and then puts its own content in, as if it lost what was entered.
  forgetful,
}

/// The page „Abgabe bearbeiten". [field]: what Moodle has put into the field;
/// [person]: whose submission the form holds, null: the form does not say.
String assignEditPage(
  String intro, {
  String field = '',
  EditorKind editor = EditorKind.none,
  bool withField = true,
  int? person = assignUserId,
  String instructions = '',
  bool saveButton = true,
}) =>
    _page([
      _description(intro, instructions: instructions),
      '<form class="mform" method="post" action="/mod/assign/view.php"><input type="hidden" name="action" value="savesubmission">',
      if (person != null) '<input type="hidden" name="userid" value="$person">',
      if (withField)
        '<textarea id="id_onlinetext_editor" name="onlinetext_editor[text]">${_text.convert(field)}</textarea>',
      '<input type="checkbox" name="submissionstatement" value="1">',
      // Far below the description, as on a real page; the label is the instance's.
      '<div style="height:1500px"></div>',
      if (saveButton)
        '<div class="fitem" data-groupname="buttonar">'
            '<input type="submit" name="submitbutton" value="Änderungen sichern"></div>',
      '<input type="submit" name="cancel" value="Abbrechen"></form>',
      if (editor == EditorKind.late)
        '<script>(function () { var area = document.getElementById("id_onlinetext_editor"), content = "", todo = [];'
            'var it = { initialized: false, getContent: function () { return content; }, setContent: function (h) { content = h; },'
            'once: function (name, f) { todo.push(f); } };'
            'window.tinyMCE = { get: function (id) { return id === area.id ? it : null; } };'
            'setTimeout(function () { content = area.defaultValue; it.initialized = true; todo.forEach(function (f) { f(); }); }, 1500);'
            '})();</script>'
      else if (editor != EditorKind.none)
        '<script>addEventListener("load", function () { var area = document.getElementById("id_onlinetext_editor");'
            'var content = ${editor == EditorKind.forgetful ? '""' : 'area.value'};'
            'var it = { initialized: true, getContent: function () { return content; }, setContent: function (h) { content = h; } };'
            'window.tinyMCE = { get: function (id) { return id === area.id ? it : null; } }; });</script>',
    ].join('\n'));
