part of 'ratingallocate.dart';

/// Only this caller may access the topic pages, scoped to one verified module
/// and, for an existing topic, a choice found in its own list.
class _TopicCaller extends EingebauterAufrufer {
  _TopicCaller(
    super.zugang,
    this.cmid, {
    this.instance,
    this.choice,
    this.deleting = false,
  });

  final int cmid;
  final int? instance;
  final int? choice;
  final bool deleting;

  @override
  String? gesperrtDurch(Uri uri) =>
      sperrregelFuerVerteilung(uri, cmid: cmid, choice: choice);

  @override
  bool erlaubt(
    String methode,
    Uri uri,
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ) =>
      rumpf == null &&
      anhang == null &&
      ratingallocateErlaubt(
        methode,
        uri,
        cmid: cmid,
        instance: instance,
        choice: choice,
        deleting: deleting,
        fields: formular,
      );
}

typedef _Topic = ({
  String title,
  String description,
  int capacity,
  bool active,
});
typedef _Editor = ({Uri action, Felder fields, Set<int> groups});

class _Topics {
  _Topics(this.moodle, this.cmid);

  final MoodleZugang moodle;
  final int cmid;

  Uri uri(String action, [Map<String, String> extra = const {}]) => Uri(
    path: ratingallocatePath,
    queryParameters: {'id': '$cmid', 'action': action, ...extra},
  );

  Future<Formular> settings() async {
    if (cmid < 1) throw MoodleFehler('Die cmid muss positiv sein.');
    final form = await formularHolen(
      moodle,
      '/course/modedit.php?update=$cmid',
    );
    if (form.modul != 'ratingallocate' ||
        wertIn(form.felder, 'update') != '$cmid' ||
        !istNummer(wertIn(form.felder, 'instance')) ||
        form.kurs == null) {
      throw MoodleFehler(
        'cmid $cmid ist keine eindeutig lesbare Gerechte Verteilung.',
      );
    }
    return form;
  }

  Future<Map<int, _Topic>> list() async {
    final path = uri('show_choices');
    final response = await moodle.lesenAls(_TopicCaller(moodle, cmid), path);
    if (response.status != 200 ||
        ratingallocateRoute(Uri.parse(response.pfad), cmid, null) !=
            RatingallocateRoute.list) {
      throw MoodleFehler(
        'Moodle liefert die Themenliste von cmid $cmid nicht.',
      );
    }
    final doc = html.parse(response.text);
    final table = doc.querySelector('#mod_ratingallocateshowoptions');
    if (table == null) {
      // The plugin omits the table if there are no topics. The new-topic
      // button distinguishes this from a page without the required rights.
      final hasNewButton = doc
          .querySelectorAll('form')
          .any(
            (form) =>
                form.querySelector(
                      'input[name="action"][value="edit_choice"]',
                    ) !=
                    null &&
                form.querySelector('input[name="id"][value="$cmid"]') != null,
          );
      if (hasNewButton) return {};
      throw MoodleFehler(
        'Themenliste fehlt. Darf das angemeldete Konto Themen pflegen?',
      );
    }
    final topics = <int, _Topic>{};
    for (final row in table.querySelectorAll('tbody tr')) {
      // Moodle pads short tables up to the page size with empty rows.
      if (row.classes.contains('emptyrow')) continue;
      final cells = row.querySelectorAll('td');
      final capacity = cells.length == 6
          ? int.tryParse(cells[2].text.trim())
          : null;
      if (capacity == null) {
        throw MoodleFehler('Moodle liefert eine unerwartete Themenzeile.');
      }
      final tools = <String, int>{};
      for (final link in cells.last.querySelectorAll('a[href]')) {
        final target = Uri.tryParse(
          response.moodlePfadVon(link.attributes['href']!) ?? '',
        );
        if (target?.path != ratingallocatePath ||
            target?.queryParameters['id'] != '$cmid') {
          continue;
        }
        final action = target!.queryParameters['action'];
        final id = int.tryParse(target.queryParameters['choiceid'] ?? '');
        if (action != null && id != null && id > 0) tools[action] = id;
      }
      final id = tools['edit_choice'];
      final active = tools['disable_choice'] == id;
      if (id == null ||
          topics.containsKey(id) ||
          active == (tools['enable_choice'] == id)) {
        throw MoodleFehler(
          'Ein Thema lässt sich seiner Nummer oder seinem Aktivstatus nicht eindeutig zuordnen.',
        );
      }
      topics[id] = (
        title: cells[0].text.trim(),
        description: cells[1].innerHtml,
        capacity: capacity,
        active: active,
      );
    }
    return topics;
  }

  Future<_Editor> editor(
    Formular settings,
    Map<int, _Topic> topics,
    int? id,
  ) async {
    if (id != null && !topics.containsKey(id)) {
      throw MoodleFehler(
        'Thema $id steht nicht in der Themenliste von cmid $cmid.',
      );
    }
    final instance = int.parse(wertIn(settings.felder, 'instance')!);
    final caller = _TopicCaller(moodle, cmid, instance: instance, choice: id);
    final path = uri('edit_choice', {if (id != null) 'choiceid': '$id'});
    final response = await moodle.lesenAls(caller, path);
    final form =
        response.status == 200 &&
            Uri.parse(response.pfad).queryParameters['choiceid'] ==
                id?.toString()
        ? html
              .parse(response.text)
              .querySelectorAll('form')
              .where(
                (form) =>
                    form.querySelector(
                      'input[name="_qf__modify_choice_form"]',
                    ) !=
                    null,
              )
              .firstOrNull
        : null;
    final actionPath = form == null
        ? null
        : response.moodlePfadVon(form.attributes['action'] ?? '');
    final actualAction = actionPath == null ? null : Uri.parse(actionPath);
    final submit = form?.querySelector('[name="submitbutton"]');
    if (form == null ||
        submit == null ||
        actualAction == null ||
        ratingallocateRoute(actualAction, cmid, id) !=
            RatingallocateRoute.save ||
        actualAction.queryParameters['ratingallocateid'] != '$instance') {
      throw MoodleFehler('Moodle liefert kein passendes Themenformular.');
    }
    final fields = formularFelder(form);
    final formId = wertIn(fields, 'choiceid');
    if (id == null
        ? !const {null, '0', ''}.contains(formId)
        : formId != '$id') {
      throw MoodleFehler('Das Themenformular gehört zu einer anderen Nummer.');
    }
    // Group names stay in the document. Only ID values cross this boundary.
    final groups = form
        .querySelectorAll('select[name="groupselector[]"] option[value]')
        .map((option) => int.tryParse(option.attributes['value']!))
        .whereType<int>()
        .where((id) => id > 0)
        .toSet();
    for (final name in ['active', 'usegroups']) {
      final value = fields
          .where((field) => field.key == name)
          .lastOrNull
          ?.value;
      if (value == null || !const {'0', '1'}.contains(value)) {
        throw MoodleFehler('Themenformular ohne passenden Schalter $name.');
      }
      fields.removeWhere((field) => field.key == name);
      fields.add(MapEntry(name, value));
    }
    if (const [
      'title',
      'maxsize',
      'explanation[text]',
    ].any((name) => wertIn(fields, name) == null)) {
      throw MoodleFehler('Das Themenformular ist unvollständig.');
    }
    fields.add(MapEntry('submitbutton', submit.attributes['value'] ?? ''));
    if (!ratingallocateErlaubt(
      'POST',
      actualAction,
      cmid: cmid,
      instance: instance,
      choice: id,
      deleting: false,
      fields: fields,
    )) {
      throw MoodleFehler('Moodle liefert ein unbekanntes Themenformular.');
    }
    return (action: actualAction, fields: fields, groups: groups);
  }

  Future<void> checkAnswer(Antwort response) async {
    verbotenAblehnen(response);
    final target = response.ort == null
        ? null
        : response.moodlePfadVon(response.ort!);
    if (response.status >= 300 &&
        response.status < 400 &&
        target != null &&
        ratingallocateRoute(Uri.parse(target), cmid, null) ==
            RatingallocateRoute.list) {
      return;
    }
    if (response.status == 200 &&
        html
                .parse(response.text)
                .querySelector('form [name="_qf__modify_choice_form"]') !=
            null) {
      throw FormularAbgelehnt(
        'Moodle hat das Themenformular erneut angezeigt. Angaben in Moodle prüfen.',
      );
    }
    throw MoodleFehler(
      'Moodle hat die Themenänderung nicht eindeutig beantwortet (HTTP ${response.status}).',
    );
  }
}
