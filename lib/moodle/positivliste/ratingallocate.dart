// E3: separate capability for the topic manager. General callers and plugins
// never receive these rules. A choice ID comes from the current module's list.
import 'erlaubt.dart';

const ratingallocatePath = '/mod/ratingallocate/view.php';

enum RatingallocateRoute { list, edit, save, delete }

RatingallocateRoute? ratingallocateRoute(Uri uri, int cmid, int? choice) {
  if (uri.path != ratingallocatePath || uri.hasFragment || cmid < 1) {
    return null;
  }
  // Moodle moves the parameters of a form action into hidden fields, so the
  // topic form posts to the bare page. The route alone permits nothing:
  // ratingallocateErlaubt binds the fields.
  if (!uri.hasQuery) return RatingallocateRoute.save;
  final q = uri.queryParameters;
  if (uri.queryParametersAll.values.any((values) => values.length != 1) ||
      q['id'] != '$cmid') {
    return null;
  }
  return switch (q['action']) {
    'show_choices' when q.length == 2 => RatingallocateRoute.list,
    'edit_choice' when q.length == 2 => RatingallocateRoute.edit,
    'edit_choice'
        when q.length == 3 && choice != null && q['choiceid'] == '$choice' =>
      RatingallocateRoute.edit,
    'delete_choice'
        when q.length == 4 &&
            choice != null &&
            q['choiceid'] == '$choice' &&
            istGesetzt(q['sesskey']) =>
      RatingallocateRoute.delete,
    _ => null,
  };
}

bool ratingallocateErlaubt(
  String method,
  Uri uri, {
  required int cmid,
  int? instance,
  int? choice,
  required bool deleting,
  Felder? fields,
}) {
  final route = ratingallocateRoute(uri, cmid, choice);
  if (deleting) {
    return route == RatingallocateRoute.delete &&
        method == 'GET' &&
        fields == null;
  }
  if (route == RatingallocateRoute.list || route == RatingallocateRoute.edit) {
    return method == 'GET' && fields == null;
  }
  if (route != RatingallocateRoute.save ||
      method != 'POST' ||
      fields == null ||
      instance == null) {
    return false;
  }
  final grouped = <String, List<String>>{};
  for (final entry in fields) {
    (grouped[entry.key] ??= []).add(entry.value);
  }
  const allowed = {
    'id',
    'ratingallocateid',
    'action',
    'choiceid',
    'title',
    'explanation[text]',
    'explanation[format]',
    'explanation[itemid]',
    'maxsize',
    'active',
    'usegroups',
    'groupselector[]',
    'groupselector',
    'attachments_filemanager',
    '_qf__modify_choice_form',
    'sesskey',
    'submitbutton',
  };
  if (grouped.entries.any(
    (e) =>
        !allowed.contains(e.key) ||
        (e.key == 'groupselector[]'
            ? !e.value.every(istNummer)
            : e.value.length != 1) ||
        // Moodle's hidden placeholder for an empty multi-select.
        (e.key == 'groupselector' && e.value.single != '_qf__force_multiselect_submission'),
  )) {
    return false;
  }
  final target = wertIn(fields, 'choiceid');
  return wertIn(fields, 'id') == '$cmid' &&
      wertIn(fields, 'ratingallocateid') == '$instance' &&
      wertIn(fields, 'action') == 'edit_choice' &&
      (choice == null
          ? const {null, '', '0'}.contains(target)
          : target == '$choice') &&
      istGesetzt(wertIn(fields, 'sesskey')) &&
      wertIn(fields, '_qf__modify_choice_form') == '1' &&
      wertIn(fields, 'submitbutton') != null &&
      istNummer(wertIn(fields, 'attachments_filemanager'));
}
