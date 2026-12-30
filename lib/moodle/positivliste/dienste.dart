// Positivliste, Bereich Moodle-AJAX-Dienste (E3): welche Dienste mit welchen
// Argumenten aufgerufen werden dürfen.
import 'dart:convert';

import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';
import 'kursbadges.dart' show badgeServices;
import 'mootimeter.dart' show mootimeterServices, mootimeterWriteServices;

/// Moodles Dienst für die Restzeit der eigenen Sitzung.
const restzeitDienst = 'core_session_time_remaining';

/// The service that reads back the own posts of a forum.
const ownPostsService = 'mod_forum_get_discussion_posts_by_userid';

/// The course search that only site administrators may run by activity module
/// (#328), with fixed arguments: a module that does not exist, so no course is
/// found.
const systemSearchService = 'core_course_search_courses';
const systemSearchArgs = {'criterianame': 'modulelist', 'criteriavalue': 'moocpkeinmodul'};

/// Moodle's in-place editing; here only for the name of an activity.
const renameService = 'core_update_inplace_editable';

/// The course state actions that set the group mode of one activity.
const groupModeActions = ['cm_nogroups', 'cm_separategroups', 'cm_visiblegroups'];

/// Dienste, die etwas ändern -- fürs Protokoll.
const Set<String> schreibendeDienste = {
  'mod_forum_add_discussion_post',
  'core_courseformat_update_course',
  renameService,
  'mod_quiz_add_random_questions',
  'core_question_move_questions',
  'qbank_managecategories_move_category',
  'core_form_dynamic_form', //
  'mod_board_delete_column',
  'mod_board_move_column',
  'mod_board_lock_column',
  'mod_board_delete_note',
  'mod_kanban_add_column',
  'mod_kanban_delete_column',
  'mod_kanban_move_column',
  'mod_kanban_add_card',
  'mod_kanban_delete_card', 'mod_kanban_move_card',
  'mod_questionnaire_question_reorder',
  'mod_feedback_questions_reorder',
  ...badgeServices,
  ...mootimeterWriteServices,
};

/// Aktionen der Kursstruktur (core_courseformat_update_course), die die
/// Werkzeuge benutzen. Andere sind nicht gemessen. `cm_stealth` ist die Aktion,
/// mit der Moodle eine Aktivität „verfügbar, aber nicht auf der Kursseite" macht
/// (visible 1, visibleoncoursepage 0); nur `sichtbarkeit_setzen` braucht sie, um den
/// Zustand zu erhalten (kurs_aendern.dart). UNGEMESSEN: der Name der Aktion und ob die
/// Instanz ihn erlaubt (die Verwaltung kann „verfügbar ohne Link" ausschalten).
/// `cm_moveright` und `cm_moveleft` rücken eine Aktivität je Aufruf um eine Stufe ein
/// oder aus (verschieben, aktivitaet_anlegen), gemessen; die Obergrenze bestimmt die Instanz.
const Set<String> kursAktionen = {
  'section_add',
  'section_hide',
  'section_show',
  'section_move_after',
  'section_delete', //
  'section_duplicate',
  'cm_hide',
  'cm_show',
  'cm_stealth',
  'cm_move',
  'cm_moveright',
  'cm_moveleft',
  'cm_delete',
  'cm_duplicate',
};

/// Moodle-AJAX-Dienste, die aufgerufen werden dürfen, mit einer Prüfung
/// ihrer Argumente. Keiner liefert Daten anderer Personen.
Map<String, bool Function(Map a)> dienste(PositivStand stand) => {
  // The own posts of one forum, to read back a new topic (A3). The answer
  // also carries parent posts and names; `MoodleZugang._dienst` drops them.
  ownPostsService: (a) =>
      a.length == 2 &&
      stand.eigeneId != null &&
      a['userid'] == stand.eigeneId &&
      a['cmid'] is int &&
      (a['cmid'] as int) > 0,
  // Reply only to an explicitly supplied parent. No subscriptions, private
  // replies, attachments or immediate mail; no other forum reading service.
  'mod_forum_add_discussion_post': (a) =>
      a.length == 5 &&
      a['postid'] is int && (a['postid'] as int) > 0 &&
      a['subject'] is String && a['message'] is String &&
      a['messageformat'] == 1 && a['options'] is List && (a['options'] as List).isEmpty,
  // Moodles eigene Sitzungsdienste (E41): Restzeit und Verlängern der
  // eigenen Sitzung; Moodles Seiten senden sie mit leeren Argumenten.
  restzeitDienst: (a) => a.isEmpty,
  'core_session_touch': (a) => a.isEmpty,
  // Which blocks the account may add to a course page: names of block kinds.
  'core_block_fetch_addable_blocks': (a) =>
      a.length == 5 &&
      a['pagecontextid'] is int &&
      RegExp(r'^course-view-[a-z0-9_]+$').hasMatch('${a['pagetype']}') &&
      a['pagelayout'] == 'course' &&
      a['subpage'] == '' &&
      a['pagehash'] == '',
  // Kursstruktur: Abschnitte und Aktivitäten mit Name, Typ, Sichtbarkeit.
  'core_courseformat_get_state': (a) => _nur(a, {'courseid'}),
  // Kursstruktur ändern, nur mit den gemessenen Aktionen.
  'core_courseformat_update_course': (a) =>
      _nur(a, {
        'action',
        'courseid',
        'ids',
        'targetsectionid',
        'targetcmid',
      }) &&
      (groupModeActions.contains(a['action'])
          // Exactly one activity, and no target.
          ? a.length == 3 && a['courseid'] is int && a['ids'] is List && (a['ids'] as List).length == 1 && (a['ids'] as List).single is int
          : kursAktionen.contains(a['action']) && a['ids'] is List),
  renameService: (a) =>
      a.length == 4 &&
      a['component'] == 'core_course' &&
      a['itemtype'] == 'activityname' &&
      a['itemid'] is int && (a['itemid'] as int) > 0 &&
      a['value'] is String && (a['value'] as String).trim().isNotEmpty,
  // Whether the account is a site administrator (#328): only these arguments.
  systemSearchService: (a) =>
      a.length == systemSearchArgs.length && systemSearchArgs.entries.every((e) => a[e.key] == e.value),
  // Die eigenen Kurse (wie im Block „Meine Kurse") -- Name und Nummer.
  'core_course_get_enrolled_courses_by_timeline_classification': (a) =>
      _nur(a, {'classification', 'limit', 'offset', 'sort'}),
  // The activity chooser of a course: which activities the account may add
  // there, for the instance offer (E47). No data about people.
  'core_course_get_course_content_items': (a) => _nur(a, {'courseid'}) && a['courseid'] is int,
  // Die eigenen zuletzt besuchten Kurse, nur mit der eigenen userid.
  'core_course_get_recent_courses': (a) =>
      _nur(a, {'userid', 'limit', 'offset', 'sort'}) &&
      stand.eigeneId != null &&
      a['userid'] == stand.eigeneId,
  // Zufallsfragen in einen Test.
  'mod_quiz_add_random_questions': (a) =>
      _nur(a, {'cmid', 'addonpage', 'randomcount', 'filtercondition'}),
  // Fragen verschieben (fragen_verschieben, einziger Aufrufer): genau eine
  // Frage je Aufruf (bei mehreren Versionen desselben Eintrags hängt Moodle
  // der Sachnummer einen Suffix an) und die lokale Platzhalteradresse, die
  // Moodle 5.1 verlangt und die nie abgerufen wird.
  'core_question_move_questions': (a) =>
      _nur(a, {'newcontextid', 'newcategoryid', 'questionids', 'returnurl'}) &&
      a['newcontextid'] is int &&
      a['newcategoryid'] is int &&
      a['questionids'] is String &&
      istZahl(a['questionids'] as String) &&
      a['returnurl'] is String &&
      RegExp(r'^/question/edit\.php\?cmid=\d+$').hasMatch(a['returnurl'] as String),
  // Fragenkategorie verschieben (kategorie_aendern, einziger Aufrufer), mit
  // ihren Unterkategorien und Fragen, auch in eine andere Fragensammlung:
  // genau diese vier Schlüssel, Nummern als Zahlen, der Vorgänger ohne Wert
  // oder Zahl (ganz oben). Moodle schützt weder vor Zyklen noch vor gleichen
  // Namen; das prüft die App vorher.
  'qbank_managecategories_move_category': (a) =>
      _nur(a, {'pagecontextid', 'categoryid', 'targetparentid', 'precedingsiblingid'}) &&
      a['pagecontextid'] is int &&
      a['categoryid'] is int &&
      a['targetparentid'] is int &&
      a.containsKey('precedingsiblingid') &&
      (a['precedingsiblingid'] == null || a['precedingsiblingid'] is int),
  // Board: lesen (Notizen anderer gibt die App nicht heraus), Spalten
  // löschen, verschieben, sperren, eigene Notizen löschen.
  'mod_board_get_board': (a) =>
      _nur(a, {'id', 'ownerid', 'groupid'}) && a['ownerid'] == 0,
  'mod_board_delete_column': (a) => _nur(a, {'id'}),
  'mod_board_move_column': (a) => _nur(a, {'id', 'sortorder'}),
  'mod_board_lock_column': (a) => _nur(a, {'id', 'status'}),
  'mod_board_delete_note': (a) => _nur(a, {'id'}),
  // Befragung: Fragen umsortieren (#26).
  'mod_questionnaire_question_reorder': (a) =>
      _nur(a, {'cmid', 'itemorder'}) &&
      a['cmid'] is int &&
      RegExp(r'^\d+(,\d+)*$').hasMatch('${a['itemorder']}'),
  // Feedback: reorder the questions (#654).
  'mod_feedback_questions_reorder': (a) =>
      _nur(a, {'cmid', 'itemorder'}) &&
      a['cmid'] is int &&
      RegExp(r'^\d+(,\d+)*$').hasMatch('${a['itemorder']}'),
  // Kanban: das gemeinsame Kursboard.
  'mod_kanban_get_kanban_content_init': (a) =>
      _nur(a, {'cmid', 'boardid', 'timestamp'}),
  for (final k in const [
    'add_column',
    'delete_column',
    'move_column',
    'add_card',
    'delete_card',
    'move_card',
  ])
    'mod_kanban_$k': (a) => _nur(a, {'cmid', 'boardid', 'data'}),
  // Dynamische Formulare, nur die gemessenen Klassen.
  'core_form_dynamic_form': (a) =>
      _nur(a, {'form', 'formdata'}) &&
      dynamischeFormulare.contains(a['form']),
  // Sicherung: Fortschritt lesen.
  // Operation „restore" ist UNGEMESSEN; ohne Schlüssel gilt die Sicherung.
  'core_backup_get_async_backup_progress': (a) =>
      _nur(a, {'backupids', 'contextid', 'operation'}) &&
      a['backupids'] is List &&
      a['contextid'] is num &&
      (a['operation'] == null ||
          a['operation'] == 'backup' ||
          a['operation'] == 'restore'),
  ...mootimeterServices(stand),
};

/// Formularklassen für core_form_dynamic_form.
const Set<String> dynamischeFormulare = {
  r'qbank_managecategories\form\question_category_edit_form',
  r'mod_kanban\form\edit_card_form',
  r'mod_kanban\form\edit_column_form',
};

bool _nur(Map a, Set<String> schluessel) =>
    a.keys.every(schluessel.contains);

bool _dienstAufruf(PositivStand stand, Map<String, String> q, String rumpf) {
  final name = q['info'];
  final pruefen = dienste(stand)[name];
  if (pruefen == null) return false;
  try {
    final l = jsonDecode(rumpf);
    if (l is! List || l.length != 1) return false;
    final a = l.single;
    return a is Map &&
        a['methodname'] == name &&
        a['args'] is Map &&
        pruefen(a['args'] as Map);
  } catch (_) {
    return false;
  }
}

List<Erlaubt> dienstRegeln(PositivStand stand) => [
  Erlaubt(
    'POST',
    r'^/lib/ajax/service\.php$',
    'Moodle-Dienst (nur lesend, siehe dienste)',
    parameter: (q) =>
        nurSchluessel(q, {'sesskey', 'info', 'nosessionupdate'}) &&
        (q['sesskey'] ?? '').isNotEmpty &&
        dienste(stand).containsKey(q['info']) &&
        // Genau die Frage nach der Restzeit, und nie ohne den Parameter.
        q['nosessionupdate'] == (q['info'] == restzeitDienst ? 'true' : null),
    inhalt: (q, rumpf) => _dienstAufruf(stand, q, rumpf),
  ),
];
