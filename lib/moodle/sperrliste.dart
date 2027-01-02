// Datenschutz: die Sperrliste. Adressen, die personenbezogene Daten zeigen --
// Bewertungen, Abgaben, Versuche, Profile, Protokolle. Nie anfragen.
//
// Die Positivliste in positivliste/ lässt ohnehin nur wenige Adressen
// durch. Die Sperrliste gilt trotzdem, und zwar VOR ihr: Die Positivliste
// wächst mit jedem neuen Werkzeug, und eine zu weit gefasste Regel dort
// (etwa „jede Datei unter pluginfile.php") fiele sonst durch kein Netz. Beide
// Listen ergänzen sich; ein Test hält sie gegeneinander (keine Adresse, die
// ein Werkzeug braucht, darf gesperrt sein).
//
// Übernommen aus den Browser-Skills (gemeinsam/schutz.js, Stand 22.09.2026),
// samt der Prüffälle (test/sperrliste_test.dart). Dazugekommen sind die
// Dateibereiche unter pluginfile.php, die Abgaben und Profilbilder ausliefern:
// Die Skills haben nie selbst Dateien geholt, die App tut es.
//
// Geprüft wird Pfad samt Query, nicht nur der Pfad: /mod/assign/view.php ist
// der Aufgabentext, dieselbe Adresse mit &action=grading die
// Bewertungsübersicht mit allen Namen.

import 'positivliste/attendance.dart' show attendanceRoute;
import 'positivliste/glossar.dart' show isGlossaryExport;
import 'positivliste/ratingallocate.dart' show ratingallocateRoute;

final _attendanceRule = RegExp(r'/mod/attendance/');
final _ratingallocateRule = RegExp(r'/mod/ratingallocate/');

/// Die Regel, die den ganzen Notenbereich sperrt. Sie steht einzeln da, weil
/// sie -- und nur sie -- zwei Ausnahmen hat ([_bewertungsschema], [_letterSteps]).
final RegExp _notenRegel = RegExp(r'/grade/');

/// Alle Dateien unter user/ (Profilbild, private Dateien, Sicherungen).
final RegExp _nutzerDateien = RegExp(r'^/pluginfile\.php/\d+/user/');

/// Die eine Ausnahme bei den Nutzerdateien: die Sicherungsdatei, die Moodle
/// nach einer Aktivitätssicherung bereitstellt. Ob sie ohne Nutzerdaten ist,
/// prüft der Ablauf vor dem Herunterladen (bestaetigungFehler in
/// moodle/sicherung_regeln.dart). Nur mit genau diesem Pfad und forcedownload=1,
/// nicht mit einem Prefix.
/// Gemessen: der Link trägt kein itemid-Segment (`user/backup/<datei>`). Das
/// Segment bleibt optional, falls Moodle es anderswo mit einer Zahl setzt.
final RegExp _sicherungDatei = RegExp(r'^/pluginfile\.php/\d+/user/backup/(?:\d+/)?[^/?#]+\.mbz\?forcedownload=1$');

/// Die Regel für Seiten zu Personen. Sie steht einzeln da, weil genau sie --
/// und nur sie -- für einen einzigen Aufrufer eine Ausnahme hat
/// ([sperrregelFuerNamenssperre]).
final RegExp _personenRegel = RegExp(r'/user/(view|profile|index|files|editadvanced)\.php');

/// Die Teilnehmendenseite eines Kurses, genau in der Form, in der die App
/// selbst sie für die Datenschutzprüfung liest (E36, E33): Kursnummer, Seitengröße 5000
/// (Moodles „alle zeigen“), der Filter nach Anfangsbuchstaben leer. Nur
/// diese Adresse und nur für diesen einen Aufrufer (moodle_zugang.dart,
/// `MoodleZugang.teilnehmendenseiteLesen`); für die eingebauten Werkzeuge,
/// für Plugins und für den Browser der Bildschirmfotos bleibt sie gesperrt.
final RegExp _teilnehmendenseite = RegExp(r'^/user/index\.php\?id=[1-9]\d{0,9}&perpage=5000&tifirst=&tilast=$');

/// Die Regel für Überschreibungen (je Modul `override.php`, `overrides.php`,
/// `overrideedit.php`, `overridedelete.php`). Sie steht einzeln da, weil genau
/// sie -- und nur sie -- eine enge Ausnahme für Gruppen beim Test hat (#567).
/// Überschreibungen für einzelne Personen bleiben gesperrt: Die Seiten nennen
/// Namen.
final RegExp _ueberschreibungsRegel = RegExp(r'/mod/[a-z0-9]+/override(s|edit|delete)?\.php');

/// The rule for badge pages. It stands alone because it -- and only it -- has
/// a narrow exception for course badges (#584, ADR 0048), and only for the one
/// caller that reads them ([sperrregelFuerKursbadge]). Recipients, awarding,
/// own badges, issued badges, backpacks and site badges stay blocked.
final RegExp _badgeRule = RegExp(r'/badges/');

/// The rule for `mod_lightboxgallery/view.php`. It stands alone because
/// `view.php` renders learner comments with names whenever `comments=1` (A1,
/// #862). Only the dedicated gallery caller ([sperrregelFuerBildergalerie]) may
/// pass it, and only for a gallery whose `comments=0` was freshly verified.
final RegExp _lightboxGalleryViewRule = RegExp(r'/mod/lightboxgallery/view\.php');

/// The rule for files of glossary entries and the XML export. It stands alone
/// because the export -- and only it -- is open to the one caller bound to a
/// glossary ([sperrregelFuerGlossarExport], #554). Single entries and their
/// attachments stay blocked for everyone.
final RegExp _glossaryFilesRule = RegExp(r'^/pluginfile\.php/\d+/mod_glossary/(attachment|entry|export)/');

/// The overview of a course's badges (type=2), with the page number of the
/// report. The front page course (id 1) is left out: its badges are not course
/// badges.
final RegExp _courseBadgeOverview =
    RegExp(r'^/badges/index\.php\?type=2&id=(?!1(?:&|$))[1-9]\d{0,9}(&page=[1-9]\d{0,3})?$');

/// The criterion types the app sets (#587): 1 activity completion, 2 manual
/// award by role, 4 course completion, 7 other badges. Competencies (9) and
/// every other type stay blocked.
const courseBadgeCriterionTypes = {1, 2, 4, 7};

/// The pages of one badge that name only its number: settings, message,
/// criteria and the criteria of [courseBadgeCriterionTypes] (with `edit=1` the
/// stored one, #585), and the address the two edit forms submit to, which puts
/// the number into the body (#586). Which number is allowed is decided by the
/// caller.
List<String> _courseBadgePages(int badge) => [
      '/badges/edit.php?id=$badge&action=badge',
      '/badges/edit.php?id=$badge&action=message',
      '/badges/edit.php',
      '/badges/criteria.php?id=$badge',
      for (final type in courseBadgeCriterionTypes) ...[
        '/badges/criteria_settings.php?badgeid=$badge&type=$type',
        '/badges/criteria_settings.php?badgeid=$badge&type=$type&edit=1',
      ],
    ];

/// The pages of the extras of one badge (#588): endorsement, alignments and
/// related badges, their forms and the two links that remove an entry. A related
/// badge can only be removed if it is one of [related].
List<RegExp> _courseBadgeExtraPages(int badge, Set<int> related) => [
      RegExp('^/badges/endorsement\\.php\\?id=$badge\$'),
      RegExp('^/badges/alignment\\.php\\?id=$badge'
          r'(&action=add(&alignmentid=0)?|&action=edit&alignmentid=[1-9]\d{0,9})?$'),
      RegExp('^/badges/alignment_action\\.php\\?id=$badge'
          r'&alignmentid=[1-9]\d{0,9}&action=remove&sesskey=[A-Za-z0-9]+$'),
      RegExp('^/badges/related\\.php\\?id=$badge(&action=add)?\$'),
      if (related.isNotEmpty)
        RegExp('^/badges/related_action\\.php\\?badgeid=$badge&relatedid=(${related.join('|')})'
            r'&action=remove&sesskey=[A-Za-z0-9]+$'),
    ];

/// The writing addresses of one badge that carry the sesskey: removing a
/// criterion (#586), how its criteria combine (#587) and copying it. Exactly
/// these parameters in this order; no other action of action.php (no delete, no
/// award) is ever open.
List<RegExp> _courseBadgeActions(int badge) => [
      RegExp('^/badges/criteria_action\\.php\\?badgeid=$badge&delete=1&type=[${courseBadgeCriterionTypes.join()}]'
          '&confirm=1&sesskey=[A-Za-z0-9]+\$'),
      RegExp('^/badges/criteria\\.php\\?id=$badge&sesskey=[A-Za-z0-9]+&update=[12]\$'),
      RegExp('^/badges/action\\.php\\?id=$badge&copy=1&sesskey=[A-Za-z0-9]+\$'),
    ];

/// The form for a new badge of the course [course] (#585) and the address the
/// form submits to (Moodle puts the course into the body). Course 0 and the
/// front page course 1 mean a site badge and are never open.
List<String> _newCourseBadgePages(int course) =>
    course < 2 ? const [] : ['/badges/edit.php?courseid=$course&action=new', '/badges/edit.php'];

/// Removing a badge in one of two ways (#590): archiving or deleting it.
enum BadgeRemovalAction { archive, delete }

/// [course] is the course the app found the badge in.
typedef BadgeRemoval = ({BadgeRemovalAction action, int course});

/// The request of the overview that archives or deletes exactly the badge
/// [badge] of the course: with `confirm=1` and the session key, in the order the
/// app sends it. Without `confirm` Moodle would only show the question.
RegExp _courseBadgeRemoval(BadgeRemoval r, int badge) => RegExp(
    '^/badges/index\\.php\\?type=2&id=${r.course}&${r.action.name}=$badge&confirm=1&sesskey=[A-Za-z0-9]+\$');

/// Die zwei Seiten zu Gruppenüberschreibungen beim Test, die ohne Weiteres
/// offen sind (geprüft am Moodle-Quelltext: nur Gruppennamen): die Liste im
/// Gruppenmodus und das Formular für eine neue Gruppenüberschreibung.
final List<RegExp> _gruppenUeberschreibungen = [
  RegExp(r'^/mod/quiz/overrides\.php\?cmid=[1-9]\d{0,9}&mode=group$'),
  RegExp(r'^/mod/quiz/overrideedit\.php\?cmid=[1-9]\d{0,9}&action=addgroup$'),
];

final List<RegExp> _gesperrt = [
  // Bewertungen, Abgaben, Versuche
  _notenRegel,
  RegExp(r'/mod/assign/(grader|grade)\.php'),
  RegExp(r'[?&]action=grad(ing|er|e)\b'),
  RegExp(r'/mod/[a-z0-9]+/report\.php'),
  // mod_checklist hängt den Teilnehmer an die Adresse; report.php sperrt die
  // Regel darüber, dies fängt jede andere Seite zu einer einzelnen Person.
  RegExp(r'[?&]studentid='),
  RegExp(r'/mod/[a-z0-9]+/submissions\.php'),
  // mod_wiki: Die Seiten sind Kursinhalt; WER sie schrieb, steht im Verlauf,
  // in den Kommentaren und in zwei Ansichten der Wiki-Struktur (option=1
  // Mitwirkung, option=6 Aktualisierte Seiten -- beide mit Namen, gemessen
  // 22.09.2026). Ein persönliches Wiki trägt uid=<userid> in der Adresse,
  // mit Gruppen groupanduser=<groupid>-<userid> (mod/wiki/renderer.php,
  // wiki_print_subwiki_selector).
  RegExp(r'/mod/wiki/(history|diff|viewversion|comments|editcomments|lock)\.php'),
  RegExp(r'/mod/wiki/map\.php\?.*[?&]option=[16](&|$)'),
  RegExp(r'/mod/wiki/admin\.php\?.*[?&]option=2(&|$)'),
  RegExp(r'/mod/wiki/.*[?&]uid=(?!0(&|$))\d'),
  RegExp(r'/mod/wiki/.*[?&]groupanduser='),
  // mod_board: Notizen sind Beiträge einzelner Personen; der Export nennt sie
  // mit Namen, ownerid=<userid> ist das Board EINER Person.
  RegExp(r'/mod/board/(export|download_board|download_submissions)\.php'),
  RegExp(r'/mod/board/.*[?&]ownerid=(?!0(&|$))\d'),
  // mod_kanban: persönliche Boards und der Export mit Erstellern.
  RegExp(r'/mod/kanban/export\.php'),
  RegExp(r'/mod/kanban/.*[?&]userid=(?!0(&|$))\d'),
  // mod_questionnaire (#26): Offen ist allein die Fragenübersicht. view.php
  // nennt Antwortstände, report, myreport, show_nonrespondents, print und
  // complete Antworten und Antwortende; alles andere braucht niemand.
  RegExp(r'/mod/questionnaire/(?!questions\.php(\?|$))'),
  // mod_lightboxgallery (#862): comment.php and search.php are always blocked;
  // view.php renders learner comments with names when comments=1 and is only
  // open to the dedicated caller after freshly checking comments=0.
  RegExp(r'/mod/lightboxgallery/(comment|search)\.php'),
  _lightboxGalleryViewRule,
  // Opening the pad can create an Etherpad author and session. The activity
  // form is under /course/modedit.php, so no plugin page is needed.
  RegExp(r'/mod/etherpadlite/'),
  // Only the core activity form is needed. Plugin pages contain participants'
  // questions and reactions. The view can also change the current round.
  RegExp(r'/mod/hotquestion/'),
  // Configuration uses core modedit.php only. Plugin pages and both AJAX
  // services expose or change contributions, including their authors.
  RegExp(r'/mod/stickynotes/'),
  RegExp(r'[?&]info=mod_stickynotes_'),
  // mod_mootimeter (#868): view.php is never loaded; configuration runs via
  // narrow allowlisted AJAX services. Answer/delete services stay blocked.
  RegExp(r'/mod/mootimeter/'),
  RegExp(
    r'[?&]info=(?:mod_mootimeter_(?:delete_|get_mootimeterstate|toggle_state|get_state)'
    r'|mootimetertool_[a-z0-9_]+_(?:get_answers|store_answer(?:$|&)|remove_answeroption))',
  ),
  _ratingallocateRule,
  // mod_attendance (#869): take.php, reports, exports, user views and all
  // other plugin pages stay blocked; only the dedicated attendance caller may
  // reach manage.php, sessions.php (add/update) and preferences.php.
  _attendanceRule,
  _ueberschreibungsRegel,
  RegExp(r'/mod/quiz/(review|attempt|summary|startattempt|processattempt|comment|reviewquestion)\.php'),
  RegExp(r'/mod/feedback/(show_entries|analysis)\.php'),
  RegExp(r'/mod/choice/report\.php'),
  RegExp(r'/mod/forum/user\.php'),
  RegExp(r'/question/bank/comment/'),
  // STACK: „Antworten analysieren" wertet echte Abgaben aus. questiontestrun,
  // deploy und caschat arbeiten nur mit der Frage und bleiben offen.
  RegExp(r'/question/type/stack/questiontestreport\.php'),
  // Personen
  _personenRegel,
  RegExp(r'/course/user\.php'),
  RegExp(r'/message/'),
  _badgeRule,
  // Completion Progress (#216): the overview lists the learners with their
  // progress, and the service returns the bar of a person. Only the block's
  // stylesheet stays open.
  RegExp(r'/blocks/completion_progress/(?!css\.php)'),
  RegExp(r'[?&]info=block_completion_progress_'),
  // Protokolle und Berichte
  RegExp(r'/report/'),
  // Einschreibung, Gruppen, Serververwaltung
  RegExp(r'/enrol/'),
  RegExp(r'/group/(members|index|overview)\.php'),
  RegExp(r'/cohort/'),
  RegExp(r'/admin/'),
  // Dateien, die Personen gehören oder von ihnen stammen (pluginfile.php/
  // <Kontext>/<Komponente>/<Bereich>/…). Die Namen der Bereiche sind die des
  // Moodle-Kerns. Der eigene Entwurfsbereich liegt unter draftfile.php und
  // bleibt offen; die Dateien einer Aktivität (mod_page/content,
  // mod_assign/intro, mod_folder/content …) ebenso.
  _nutzerDateien, // Profilbild, private Dateien
  RegExp(r'^/pluginfile\.php/\d+/assign(submission|feedback)_'), // Abgaben, Feedback
  RegExp(r'^/pluginfile\.php/\d+/question/response_'), // Antworten im Test
  RegExp(r'^/pluginfile\.php/\d+/mod_questionnaire/response_file/'), // Antworten einer Befragung
  RegExp(r'^/pluginfile\.php/\d+/mod_forum/(post|attachment)/'), // Forenbeiträge
  RegExp(r'^/pluginfile\.php/\d+/mod_workshop/(submission_|overallfeedback_)'),
  RegExp(r'^/pluginfile\.php/\d+/mod_data/content/'), // Datenbankeinträge
  RegExp(r'^/pluginfile\.php/\d+/mod_lesson/essay_'), // Freitextantworten
  _glossaryFilesRule, // Glossary entries and XML export
  RegExp(r'^/pluginfile\.php/\d+/blog/(attachment|post)/'), // Blog posts and attachments
  RegExp(r'^/pluginfile\.php/\d+/mod_journal/(entry|feedback)/'), // Journal entries and feedback
  RegExp(r'^/pluginfile\.php/\d+/mod_board/(images|files)/'), // Board note images and files (intro and background stay open)
  RegExp(r'^/pluginfile\.php/\d+/mod_kanban/attachments/'), // Kanban card attachments and embedded card files (intro stays open)
  // Note on mod_wiki/attachments/: intentionally kept open because wiki_lesen
  // reads embedded images from collaborative wikis via this area. The address
  // does not show whose wiki a file belongs to: this list blocks only the pages
  // of personal and group wikis. For their files, wiki.dart checks the kind of
  // wiki first, and plugins need an additional address (plugin/moodle_lesen.dart).
];

/// Die eine gemessene Ausnahme: die DEFINITION von Bewertungsschemata.
///
/// Eine Rubrik ist das Raster, nicht die Bewertung. Auf der Zielinstanz
/// nachgesehen: Der Inhaltsbereich dieser Seiten ist so personenfrei wie die
/// Kursseite. Ausgefüllte Rubriken liegen unter
/// /mod/assign/view.php?…&action=grading und bleiben gesperrt.
///
/// Die Ausnahme hebt NUR [_notenRegel] auf, nicht die Prüfung insgesamt --
/// ein einfaches „erlaubt" hätte auch …/manage.php?…&action=grading
/// durchgelassen.
final List<RegExp> _bewertungsschema = [
  RegExp(r'/grade/grading/manage\.php'),
  RegExp(r'/grade/grading/pick\.php'),
  RegExp(r'/grade/grading/form/[a-z_]+/edit\.php'),
];

/// The letter steps of a course ("Notenstufen", #568): only the form with which
/// the app reads and saves them. Checked in the Moodle source
/// (grade/edit/letter, MOODLE_501_STABLE): the page loads only the steps of the
/// context, nothing about persons. Exactly this form, anchored: without
/// `edit=1`, with further parameters and every other page under /grade/ stays
/// blocked. Which context it may name (only a course the app determined) is
/// checked by the allowlist (positivliste/).
final RegExp _letterSteps = RegExp(r'^/grade/edit/letter/index\.php\?id=[1-9]\d*&edit=1$');

/// Die Regel, die [uri] sperrt, oder null. Nur Pfad und Query zählen.
String? sperrregel(Uri uri) => _sperrregel(uri, namenssperre: false);

/// Die Regel, die [uri] für den einen Aufrufer sperrt, der die Namen der
/// Teilnehmenden für die Datenschutzprüfung liest (E36): wie [sperrregel], nur dass
/// die Regel für Seiten zu Personen die Teilnehmendenseite in genau der einen
/// Form durchlässt, in der die App sie liest. Jede andere Regel gilt weiter,
/// und jede andere Adresse unter /user/ bleibt gesperrt.
String? sperrregelFuerNamenssperre(Uri uri) => _sperrregel(uri, namenssperre: true);

/// Die Regel, die [uri] für den Aufrufer sperrt, der die bestehende
/// Gruppenüberschreibung [id] eines Tests ändert oder löscht (#567): wie
/// [sperrregel], nur dass die Überschreibungsregel das Formular genau dieser
/// Nummer und die Löschadresse ohne Parameter durchlässt. An der Adresse allein
/// ist nicht zu erkennen, ob eine Nummer zu einer Gruppe oder zu einer Person
/// gehört; [id] darf deshalb nur aus der Gruppenliste stammen
/// (moodle_zugang.dart, `Gruppenueberschreibung`).
String? sperrregelFuerGruppenueberschreibung(Uri uri, int id) => _sperrregel(uri, namenssperre: false, gruppenId: id);

/// The rule that blocks [uri] for the one caller that reads course badges
/// (#584): like [sperrregel], except that the badge rule lets through the
/// overview of a course and, with [badge], the pages of exactly that badge. A
/// badge number does not say whether the badge belongs to a course or to the
/// site; [badge] may therefore only come from the overview of a course
/// (moodle_zugang.dart, `CourseBadge`). The services that switch a badge on and
/// off (#589) run over lib/ajax/service.php, which no rule here blocks; which
/// badge they may name, the allowlist checks. With [newBadgeCourse] the form for a
/// new badge of that course is open too (#585). The extras of [badge] (#588) come
/// with it; [related] are the other badges of the same course whose relation to
/// [badge] may be removed. With [removal] the one request that archives or
/// deletes [badge] is open (#590).
String? sperrregelFuerKursbadge(Uri uri,
        {int? badge, int? newBadgeCourse, Set<int> related = const {}, BadgeRemoval? removal}) =>
    _sperrregel(uri,
        namenssperre: false,
        courseBadges: true,
        badgeId: badge,
        newBadgeCourse: newBadgeCourse,
        related: related,
        removal: removal);

/// The rule that blocks [uri] for the dedicated Lightbox Gallery caller (#862):
/// like [sperrregel], except that [_lightboxGalleryViewRule] lets through
/// `view.php?id=<cmid>` (with optional `&page=<n>`) for the exact [cmid] whose
/// `comments=0` was freshly verified. Every other rule stays active.
String? sperrregelFuerBildergalerie(Uri uri, {required int cmid}) =>
    _sperrregel(uri, namenssperre: false, galleryCmid: cmid);

/// The rule that blocks [uri] for the one caller that exports a glossary (#554,
/// E29): like [sperrregel], except that the glossary rule lets through the XML
/// export of exactly the glossary with the module context [context].
String? sperrregelFuerGlossarExport(Uri uri, {required int context}) =>
    _sperrregel(uri, namenssperre: false, glossaryExport: isGlossaryExport(uri, context));

/// Nur die Themenverwaltung für den gebundenen Aufrufer (E3).
String? sperrregelFuerVerteilung(Uri uri, {required int cmid, int? choice}) =>
    _sperrregel(uri, namenssperre: false, ratingallocate: ratingallocateRoute(uri, cmid, choice) != null);

/// Nur Terminliste, Terminformular (anlegen/ändern) und Statussatz für den
/// gebundenen Aufrufer (E3).
String? sperrregelFuerAnwesenheit(
  Uri uri, {
  required int cmid,
  int? sessionId,
  int statusSet = 0,
}) => _sperrregel(
  uri,
  namenssperre: false,
  attendance:
      attendanceRoute(uri, cmid, sessionId: sessionId, statusSet: statusSet) !=
          null,
);

String? _sperrregel(Uri uri,
    {required bool namenssperre,
    int? gruppenId,
    bool courseBadges = false,
    int? badgeId,
    int? newBadgeCourse,
    Set<int> related = const {},
    BadgeRemoval? removal,
    int? galleryCmid,
    bool ratingallocate = false,
    bool attendance = false,
    bool glossaryExport = false}) {
  final u = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
  final einrichtung = _bewertungsschema.any((r) => r.hasMatch(u)) || _letterSteps.hasMatch(u);
  final sicherung = _sicherungDatei.hasMatch(u);
  final teilnehmende = namenssperre && _teilnehmendenseite.hasMatch(u);
  final gruppe = _gruppenUeberschreibungen.any((r) => r.hasMatch(u)) ||
      gruppenId != null && (u == '/mod/quiz/overrideedit.php?id=$gruppenId' || u == '/mod/quiz/overridedelete.php');
  final badge = courseBadges &&
      (_courseBadgeOverview.hasMatch(u) ||
          badgeId != null &&
              (_courseBadgePages(badgeId).contains(u) ||
                  _courseBadgeActions(badgeId).any((r) => r.hasMatch(u)) ||
                  _courseBadgeExtraPages(badgeId, related).any((r) => r.hasMatch(u)) ||
                  removal != null && removal.course > 1 && _courseBadgeRemoval(removal, badgeId).hasMatch(u)) ||
          newBadgeCourse != null && _newCourseBadgePages(newBadgeCourse).contains(u));
  final galleryView = galleryCmid != null &&
      galleryCmid > 0 &&
      RegExp('^/mod/lightboxgallery/view\\.php\\?id=$galleryCmid(&page=\\d+)?\$').hasMatch(u);
  for (final r in _gesperrt) {
    if (badge && identical(r, _badgeRule)) continue;
    if (ratingallocate && identical(r, _ratingallocateRule)) continue;
    if (attendance && identical(r, _attendanceRule)) continue;
    if (glossaryExport && identical(r, _glossaryFilesRule)) continue;
    if (galleryView && identical(r, _lightboxGalleryViewRule)) continue;
    if (gruppe && identical(r, _ueberschreibungsRegel)) continue;
    if (einrichtung && identical(r, _notenRegel)) continue;
    if (sicherung && identical(r, _nutzerDateien)) continue;
    if (teilnehmende && identical(r, _personenRegel)) continue;
    if (r.hasMatch(u)) return r.pattern;
  }
  return null;
}

bool gesperrt(Uri uri) => sperrregel(uri) != null;

/// Die Adresse für ein Protokoll: Pfad und die NAMEN der Parameter, nie ihre
/// Werte. Aus id=14084&studentid=45 wird id=…&studentid=… -- der Name ist der
/// Befund, der Wert wäre das Datum, um das es geht.
String adresseOhneWerte(Uri uri) {
  if (!uri.hasQuery) return uri.path;
  final namen = uri.query.split('&').map((p) => '${p.split('=').first}=…');
  return '${uri.path}?${namen.join('&')}';
}

/// Feldnamen, die Personendaten tragen und in keine Ausgabe gehören.
/// 'idnumber' gehört NICHT hierher: Bei Aktivitäten und Fragen ist das eine
/// Sachnummer.
const Set<String> personenfelder = {
  'author', 'createdby', 'modifiedby', 'creatorname', 'modifiername', 'createdbyname', //
  'ownerid', 'firstname', 'lastname', 'fullname', 'email', 'username', 'userid',
};

/// Entfernt [personenfelder] rekursiv aus JSON-Daten, bevor sie abgelegt oder
/// ausgegeben werden.
Object? ohnePersonenfelder(Object? o) => switch (o) {
      // Schlüssel als Text: Wer das Ergebnis als Map<String, Object?> prüft,
      // soll es auch als solche bekommen.
      Map() => <String, Object?>{
          for (final e in o.entries)
            if (!personenfelder.contains(e.key)) '${e.key}': ohnePersonenfelder(e.value),
        },
      List() => [for (final x in o) ohnePersonenfelder(x)],
      _ => o,
    };
