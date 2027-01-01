// A Moodle double with what the app looks at to find out what an instance
// offers (E47): the own courses, the activity chooser of each
// (core_course_get_course_content_items, like course/externallib.php), the
// badge overview and the course settings form. Built from the Moodle source
// (MOODLE_405_STABLE, MOODLE_501_STABLE); not measured on an instance.
import 'dart:async';

import 'course_badge_double.dart';
import 'moodle_doppel.dart';

/// The activities an instance with everything installed offers in its chooser.
/// Subsection and question bank are never listed there, also in Moodle.
const allChooserModules = {
  'assign', 'board', 'book', 'checklist', 'choice', 'choicegroup', 'collabora', 'data', 'feedback', 'folder', 'forum', 'glossary', 'h5pactivity', 'kanban', 'label', 'lesson', 'questionnaire', //
  'learningmap', 'lightboxgallery', 'page', 'quiz', 'resource', 'scorm', 'stickynotes', 'subcourse', 'url', 'wiki', 'workshop', //
  'etherpadlite', 'hotquestion', 'mootimeter', 'ratingallocate', 'attendance',
};

class InstanceOfferDouble extends CourseBadgeDouble {
  InstanceOfferDouble({Set<String> missing = const {}, super.basispfad}) {
    modules = {kursB: allChooserModules.difference(missing), MoodleDoppel.kurs: allChooserModules.difference(missing)};
    lesedienste['core_course_get_course_content_items'] = (args) async {
      await chooserGate?.future;
      final items = modules[args['courseid']];
      if (items == null) throw const MoodleFehlerAntwort(500, 'ZZ');
      return {
        'content_items': [
          for (final m in items) {'name': m, 'componentname': 'mod_$m', 'title': 'ZZ $m'}
        ]
      };
    };
    lesedienste['core_course_get_recent_courses'] = (_) => [
          for (final id in recent) {'id': id, 'fullname': 'ZZ Kurs $id', 'shortname': 'ZZ$id', 'visible': true}
        ];
    seiten['/course/edit.php'] = (q) {
      pageCourses.add('edit ${q['id']}');
      return courseEditPage();
    };
    final overview = seiten['/badges/index.php']!;
    seiten['/badges/index.php'] = (q) {
      pageCourses.add('badges ${q['id']}');
      return badgesError == null
          ? overview(q)
          : '<div class="box errorbox" data-rel="fatalerror">'
              '<a href="https://docs.moodle.org/501/en/error/badges/$badgesError">x</a></div>';
    };
  }

  /// The second own course with editing rights.
  static const kursB = 13;

  /// The activities the chooser lists per course; an empty set is a course the
  /// account may not manage.
  late final Map<int, Set<String>> modules;

  /// The own courses of the account.
  List<int> courses = [MoodleDoppel.kurs, kursB];

  /// The courses visited last, newest first.
  List<int> recent = [];

  /// The pages of one course the app opened, as `<page> <course>`.
  final pageCourses = <String>[];

  /// The chooser answers only after this completes.
  Completer<void>? chooserGate;

  /// `badgesdisabled` or `coursebadgesdisabled`, or null with badges on.
  String? badgesError;

  /// Completion tracking of the whole site.
  bool completion = true;

  String courseEditPage() => '<div id="region-main"><form class="mform">'
      '<input type="hidden" name="_qf__course_edit_form" value="1">'
      '${completion ? '<select name="enablecompletion"><option value="1" selected="selected">Ja</option></select>' : '<input type="hidden" name="enablecompletion" value="0">'}'
      '</form></div>';

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_course_get_enrolled_courses_by_timeline_classification'] = (_) => {
          'courses': [
            for (final id in courses) {'id': id, 'fullname': 'ZZ Kurs $id', 'shortname': 'ZZ$id', 'hidden': false}
          ]
        };
  }
}
