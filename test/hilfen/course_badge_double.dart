// The badge pages of a course for [MoodleDoppel], built like badges/index.php
// (core_badges system report), edit.php and criteria.php (MOODLE_501_STABLE).
// Not measured on an instance.
//
// The pages carry bait that must never leave the app: numbers of recipients,
// links to recipients and to an issued badge, and the issuer fields.
import 'dart:convert';
import 'dart:io';

import 'moodle_doppel.dart';

/// Data on the pages that no answer and no log line may contain.
const bait = [
  '4711', // recipients in the overview
  '4712', // recipients in the badge navigation
  '4714', // awards in the answer of the enable service
  'ZZ Issuer Person',
  'issuer@example.org',
  'https://issuer.example',
  'abc4713hash',
  'recipients.php',
  'award.php',
];

/// [text] without the random operation number of a write (64 hex digits),
/// which would contain one of the [bait] numbers by chance now and then.
String withoutOperationNumber(String text) => text.replaceAll(RegExp('[0-9a-f]{64}'), '');

class DoubleBadge {
  DoubleBadge(
    this.id,
    this.name, {
    this.description = 'Fixed description',
    this.status = 'Nicht verfügbar',
    this.inactive = true,
    this.awarded = false,
    this.recipientsUnreadable = false,
    this.criteria = 'Alle abschließen: <ul><li><b>"Test - ZZ LK"</b></li></ul>',
    this.frozen = false,
    this.expiry = '1',
    this.day = '3',
    this.month = '7',
    this.year = '2027',
    this.number = '30',
    this.unit = '86400',
  });
  final int id;
  String name;
  String description;
  String status;
  bool inactive;
  bool awarded;

  /// The recipients column holds no number.
  bool recipientsUnreadable;
  String criteria;

  /// A debugging block of Moodle inside the box of the activity criterion.
  String debugging = '';

  /// Active or locked: Moodle renders the settings form as text.
  bool frozen;

  /// The checked radio of the editable form: 0 never, 1 fixed date, 2 relative.
  String expiry;
  String day, month, year, number, unit;

  /// The stored criterion "activity completion": cmids, agg 1 (all) or 2 (any),
  /// the date (year, month, day) and its description as HTML.
  List<int>? activities;
  String aggregation = '2';
  List<String>? by;
  String criterionDescription = '';

  /// The other criteria by type (2 manual, 4 course, 7 other badges) and
  /// whether all (1) or any (2) criteria have to be met.
  final more = <int, DoubleCriterion>{};
  String overall = '1';

  /// The message form (#586).
  String subject = 'Glückwunsch';
  String body = '<p>Du hast den Badge %badgename%.</p>';
  bool attachment = false;
  String notification = '1';

  /// The extras (#588): the stored endorsement (form fields), the alignments by
  /// number and the related badges.
  Map<String, String>? endorsement;
  final alignments = <int, Map<String, String>>{};
  final related = <int>{};
}

/// A stored criterion other than activity completion.
class DoubleCriterion {
  DoubleCriterion({this.ids = const [], this.agg = '2', this.by, this.grade = '', this.description = ''});

  /// Role or badge numbers.
  List<int> ids;
  String agg;
  List<String>? by;
  String grade;
  String description;
}

const _titles = {2: 'Vergabe von Hand', 4: 'Kursabschluss', 7: 'Badges', 9: 'Kompetenzen'};

class CourseBadgeDouble extends MoodleDoppel {
  CourseBadgeDouble({super.basispfad}) {
    seiten['/badges/index.php'] = (q) => _overview(int.tryParse(q['page'] ?? '') ?? 0);
    seiten['/badges/edit.php'] = (q) => switch (q['action']) {
          'new' => _newForm(),
          'message' => _message(_badge(q['id'])),
          // Without an id: the page shown again after saving a form of a badge.
          _ when q['id'] == null => _lastAction == 'message' ? _message(_badge(_lastSaved)) : _settings(_badge(_lastSaved)),
          _ => _settings(_badge(q['id'])),
        };
    seiten['/badges/criteria.php'] = (q) {
      final b = _badge(q['id']);
      if (q['update'] case final update?) {
        overallUpdates.add('${b.id} $update');
        b.overall = update;
      }
      return _criteria(b);
    };
    seiten['/badges/criteria_settings.php'] = (q) {
      opened.add(q['type']!);
      return _formOf(_badge(q['badgeid']), int.parse(q['type']!), stored: q['edit'] == '1');
    };
    // The double computes the redirect before it saves, so it names the id the
    // save is going to use.
    formulare['/badges/edit.php'] = SeitenFormular(
        (q, fields) => fields['id'] == null ? _create(fields) : _update(fields),
        ziel: (_) => '/badges/criteria.php?id=$nextId',
        zeigtSeiteWenn: (fields) {
          if (fields['id'] == null) return false;
          _lastSaved = fields['id']!.last;
          _lastAction = fields['action']!.last;
          return true;
        });
    schreibseiten['/badges/criteria_action.php'] = SchreibSeite(
        (q) => _removeCriterion(_badge(q['badgeid']), int.parse(q['type']!)),
        ziel: (q) => '/badges/criteria.php?id=${q['badgeid']}');
    schreibseiten['/badges/action.php'] =
        SchreibSeite((q) => _copy(_badge(q['id'])), ziel: (_) => '/badges/edit.php?id=$nextId&action=badge');
    formulare['/badges/criteria_settings.php'] = SeitenFormular(
        (q, fields) => _save(_badge(q['badgeid']), int.parse(q['type']!), fields),
        ziel: (q) => '/badges/criteria.php?id=${q['badgeid']}');
    schreibseiten['/badges/index.php'] = SchreibSeite(_remove,
        wenn: (q) => q.containsKey('archive') || q.containsKey('delete'),
        ziel: (q) => '/badges/index.php?type=2&id=${q['id']}');
    _extraPages();
    schreibdienste['core_badges_enable_badges'] = (args) => _switch(args, enable: true);
    schreibdienste['core_badges_disable_badges'] = (args) => _switch(args, enable: false);
  }

  /// The roles the manual criterion offers.
  final roles = <int, String>{3: 'Trainer/in', 4: 'Trainer/in ohne Bearbeitungsrecht'};

  /// Course completion is enabled in the course.
  bool courseCompletion = true;

  /// The criterion types whose forms were opened, and the overall updates.
  final opened = <String>[];
  final overallUpdates = <String>[];

  int _count(DoubleBadge b) => (b.activities == null && (b.criteria.isEmpty || b.more.isNotEmpty) ? 0 : 1) + b.more.length;

  void _removeCriterion(DoubleBadge b, int type) {
    if (type == 1) {
      b.activities = null;
    } else {
      b.more.remove(type);
    }
    if (b.activities == null && b.more.isEmpty) b.criteria = '';
    // Moodle drops the overall criterion with the last but one.
    if (_count(b) < 2) b.overall = '1';
  }

  String _formOf(DoubleBadge b, int type, {required bool stored}) {
    if (type == 1) return _criterionForm(b, stored: stored);
    final c = stored ? b.more[type]! : DoubleCriterion();
    String box(int id, String name) => '${_hidden('role_$id', '0')}<label class="form-check">'
        '<input type="checkbox" name="role_$id" value="$id"${c.ids.contains(id) ? ' checked="checked"' : ''}> '
        '${_escape.convert(name)}</label>';
    String radios() => [
          for (final v in ['1', '2']) '<input type="radio" name="agg" value="$v"${v == c.agg ? ' checked="checked"' : ''}>',
        ].join();
    final choices = switch (type) {
      2 => '${[for (final r in roles.entries) box(r.key, r.value)].join()}${radios()}',
      4 => !courseCompletion
          ? null
          : '<input type="text" name="grade_$course" value="${c.grade}">'
              '<select name="bydate_$course[day]"><option value="${c.by?[2] ?? '1'}" selected="selected">d</option></select>'
              '<select name="bydate_$course[month]"><option value="${c.by?[1] ?? '1'}" selected="selected">m</option></select>'
              '<select name="bydate_$course[year]"><option value="${c.by?[0] ?? '2030'}" selected="selected">y</option></select>'
              '<input type="checkbox" name="bydate_$course[enabled]" value="1"${c.by != null ? ' checked="checked"' : ''}>'
              '${_hidden('course_$course', '$course')}${_hidden('agg', '1')}',
      7 => '<select name="badge_badges[]" multiple="multiple">${[
          for (final other in badges)
            if (!other.inactive && other.id != b.id)
              '<option value="${other.id}"${c.ids.contains(other.id) ? ' selected="selected"' : ''}>'
                  '${_escape.convert(other.name)}</option>',
        ].join()}</select>${radios()}',
      _ => throw StateError('type $type'),
    };
    return '<div id="region-main"><form class="mform" method="post">'
        '${choices ?? 'Abschlussverfolgung ist ausgeschaltet<input type="submit" name="cancel" value="Weiter">'}'
        '${choices == null ? '' : '<textarea name="description[text]">${_escape.convert(c.description)}</textarea>'
            '<input type="hidden" name="description[format]" value="1">'}'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden('_qf__edit_criteria_form', '1')}'
        '<input type="submit" name="submitbutton" value="Speichern"></form></div>';
  }

  void _save(DoubleBadge b, int type, Map<String, List<String>> fields) {
    if (type == 1) return _saveCriterion(b, fields);
    String last(String name) => fields[name]?.last ?? '';
    final c = DoubleCriterion(
      agg: last('agg'),
      description: last('description[text]'),
      ids: switch (type) {
        2 => [for (final id in roles.keys) if (last('role_$id') == '$id') id],
        7 => [for (final v in fields['badge_badges[]']!) int.parse(v)],
        _ => const [],
      },
    );
    if (type == 4) {
      c.grade = last('grade_$course');
      c.by = fields['bydate_$course[enabled]'] == null
          ? null
          : [for (final p in ['year', 'month', 'day']) last('bydate_$course[$p]')];
    }
    b.more[type] = c;
    b.criteria = 'Alle abschließen: <ul><li>ZZ</li></ul>';
  }

  /// The archive and delete requests of the overview, as action and badge id.
  final removed = <String>[];

  /// Instead of archiving or deleting: a Moodle error page.
  ({int status, String code})? removalError;

  /// Like badges/index.php with confirm=1: deleting also takes the awards away.
  void _remove(Map<String, String> q) {
    if (q['confirm'] != '1' || q['sesskey'] != MoodleDoppel.sesskey) throw const SeitenFehler(403, 'ZZ sesskey');
    if (removalError case final error?) {
      throw SeitenFehler(
          error.status,
          '<div class="box errorbox" data-rel="fatalerror">'
          '<a href="https://docs.moodle.org/501/en/error/${error.code}">x</a></div>');
    }
    final action = q.containsKey('delete') ? 'delete' : 'archive';
    final b = _badge(q[action]);
    removed.add('$action ${b.id}');
    if (action == 'delete') {
      badges.remove(b);
    } else {
      b.status = 'Archiviert';
      b.inactive = false;
    }
  }

  // ---- Extras (#588): endorsement.php, alignment.php, related.php and the two
  // action links, built like MOODLE_501_STABLE.

  /// Badges of the site that the related form offers too.
  final siteBadges = <int, String>{};

  int nextAlignment = 501;

  /// The fields of each sent extras form, by page.
  final extrasSent = <(String, Map<String, List<String>>)>[];

  /// Moodle freezes the extras of an active or locked badge.
  bool _editable(DoubleBadge b) => b.inactive && !b.frozen;

  void _extraPages() {
    seiten['/badges/endorsement.php'] = (q) => _endorsement(_badge(q['id']));
    formulare['/badges/endorsement.php'] = SeitenFormular(zeigtSeite: true, (q, fields) {
      extrasSent.add(('endorsement', fields));
      final b = _badge(q['id']);
      if (rejectedNames.contains(fields['issuername']!.last)) {
        throw MoodleFehlerAntwort(200, _endorsement(b, error: 'ZZ E-Mail ungültig'));
      }
      b.endorsement = {
        for (final k in ['issuername', 'issueremail', 'issuerurl', 'claimid', 'claimcomment',
            'dateissued[day]', 'dateissued[month]', 'dateissued[year]', 'dateissued[hour]', 'dateissued[minute]'])
          k: fields[k]!.last,
      };
    });
    seiten['/badges/alignment.php'] = (q) => q['action'] == null
        ? _alignments(_badge(q['id']))
        : _alignmentForm(_badge(q['id']), int.tryParse(q['alignmentid'] ?? ''));
    formulare['/badges/alignment.php'] = SeitenFormular((q, fields) {
      extrasSent.add(('alignment', fields));
      final b = _badge(q['id']);
      final id = int.parse(q['alignmentid']!);
      b.alignments[id == 0 ? nextAlignment++ : id] = {
        for (final k in ['targetname', 'targeturl', 'targetframework', 'targetcode', 'targetdescription'])
          k: fields[k]!.last,
      };
    }, ziel: (q) => '/badges/alignment.php?id=${q['id']}');
    schreibseiten['/badges/alignment_action.php'] = SchreibSeite(
        (q) => _badge(q['id']).alignments.remove(int.parse(q['alignmentid']!)),
        ziel: (q) => '/badges/alignment.php?id=${q['id']}');
    seiten['/badges/related.php'] =
        (q) => q['action'] == 'add' ? _relatedForm(_badge(q['id'])) : _relatedList(_badge(q['id']));
    formulare['/badges/related.php'] = SeitenFormular((q, fields) {
      extrasSent.add(('related', fields));
      final b = _badge(q['id']);
      for (final id in fields['relatedbadgeids[]']!.map(int.parse)) {
        _relate(b, id);
      }
    }, ziel: (q) => '/badges/related.php?id=${q['id']}');
    schreibseiten['/badges/related_action.php'] = SchreibSeite((q) {
      final b = _badge(q['badgeid']);
      final other = int.parse(q['relatedid']!);
      b.related.remove(other);
      badges.where((o) => o.id == other).firstOrNull?.related.remove(b.id);
    }, ziel: (q) => '/badges/related.php?id=${q['badgeid']}');
  }

  void _relate(DoubleBadge b, int other) {
    b.related.add(other);
    badges.where((o) => o.id == other).firstOrNull?.related.add(b.id);
  }

  /// Relates two badges as if it had been done in Moodle.
  void relate(int a, int b) => _relate(_badge('$a'), b);

  String _input(DoubleBadge b, String name, String value) => _editable(b)
      ? _row(name, '<input type="text" name="$name" value="${_escape.convert(value)}">')
      : _row(name, '<div class="form-control-static">${_escape.convert(value)}</div>', type: 'static');

  String _area(DoubleBadge b, String name, String value) => _editable(b)
      ? _row(name, '<textarea name="$name">${_escape.convert(value)}</textarea>')
      : _input(b, name, value);

  String _formTail(DoubleBadge b, String marker) => _editable(b)
      ? '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden(marker, '1')}'
          '<input type="submit" name="submitbutton" value="Änderungen speichern">'
          '<input type="submit" name="cancel" value="Abbrechen">'
      : _hidden('sesskey', MoodleDoppel.sesskey);

  /// Like formslib (`input_hidden_params`): the query of the form address as
  /// hidden fields.
  String _addressFields(Map<String, String> query) =>
      [for (final MapEntry(:key, :value) in query.entries) _hidden(key, value)].join();

  String _endorsement(DoubleBadge b, {String error = ''}) {
    final e = b.endorsement ?? const {};
    final date = {'day': '9', 'month': '9', 'year': '2026', 'hour': '9', 'minute': '41'};
    final selects = [
      for (final part in date.entries)
        '<select name="dateissued[${part.key}]"><option value="${e['dateissued[${part.key}]'] ?? part.value}" '
            'selected="selected">x</option></select>',
    ].join();
    return '<div id="region-main">${_navigation(b)}<form class="mform" method="post">'
        '${_addressFields({'id': '${b.id}'})}'
        '${error.isEmpty ? _input(b, 'issuername', e['issuername'] ?? '') : '<div id="fitem_id_issuername" class="fitem has-danger"><input type="text" name="issuername" value=""><div class="invalid-feedback" id="id_error_issuername">$error</div></div>'}'
        '${_input(b, 'issueremail', e['issueremail'] ?? '')}'
        '${_input(b, 'issuerurl', e['issuerurl'] ?? '')}'
        '${_editable(b) ? _row('dateissued', selects) : _row('dateissued', '${e['dateissued[day]'] ?? '9'}.9.2026', type: 'static')}'
        '${_input(b, 'claimid', e['claimid'] ?? '')}'
        '${_area(b, 'claimcomment', e['claimcomment'] ?? '')}'
        '${_formTail(b, '_qf__core_badges_form_endorsement')}</form></div>';
  }

  String _alignments(DoubleBadge b) {
    final url = '$basis/badges';
    return '<div id="region-main">${_navigation(b)}'
        '${b.alignments.isEmpty ? '<div class="alert alert-info">Keine Ausrichtung</div>' : '<table class="generaltable">'
            '${[
              for (final a in b.alignments.entries)
                '<tr><td><a href="alignment.php?id=${b.id}&amp;alignmentid=${a.key}">${_escape.convert(a.value['targetname']!)}</a></td>'
                    '<td><a href="${_escape.convert(a.value['targeturl']!)}">x</a></td>'
                    '<td>${_editable(b) ? '<a href="$url/alignment_action.php?id=${b.id}&amp;alignmentid=${a.key}&amp;sesskey=${MoodleDoppel.sesskey}&amp;action=remove">x</a>' : ''}</td></tr>',
            ].join()}</table>'}</div>';
  }

  String _alignmentForm(DoubleBadge b, int? id) {
    final a = b.alignments[id] ?? const {};
    return '<div id="region-main">${_navigation(b)}<form class="mform" method="post">'
        '${_addressFields({'id': '${b.id}', 'action': id == null || id == 0 ? 'add' : 'edit', 'alignmentid': '${id ?? 0}'})}'
        '${_input(b, 'targetname', a['targetname'] ?? '')}'
        '${_input(b, 'targeturl', a['targeturl'] ?? '')}'
        '${_input(b, 'targetframework', a['targetframework'] ?? '')}'
        '${_input(b, 'targetcode', a['targetcode'] ?? '')}'
        '${_area(b, 'targetdescription', a['targetdescription'] ?? '')}'
        '${_formTail(b, '_qf__core_badges_form_alignment')}</form></div>';
  }

  String _nameOf(int id) => siteBadges[id] ?? _badge('$id').name;

  String _relatedList(DoubleBadge b) => '<div id="region-main">${_navigation(b)}'
      '${b.related.isEmpty ? '<div class="alert alert-info">Keine verwandten Badges</div>' : '<table class="generaltable">'
          '<tr><th>Name</th><th>Version</th><th>Sprache</th><th>Typ</th></tr>'
          '${[
            for (final id in b.related)
              '<tr><td><a href="$basis/badges/overview.php?id=$id"><img src="x.png" alt=""> <span>${_escape.convert(_nameOf(id))}</span></a></td>'
                  '<td>1.0</td><td>Deutsch</td><td>${siteBadges.containsKey(id) ? 'Website-Badge' : 'Kursbadge'}</td>'
                  '<td>${_editable(b) ? '<a href="$basis/badges/related_action.php?badgeid=${b.id}&amp;relatedid=$id&amp;sesskey=${MoodleDoppel.sesskey}&amp;action=remove">x</a>' : ''}</td></tr>',
          ].join()}</table>'}</div>';

  String _relatedForm(DoubleBadge b) {
    final options = {
      for (final o in badges)
        if (o.id != b.id && !b.related.contains(o.id)) o.id: o.name,
      for (final s in siteBadges.entries)
        if (!b.related.contains(s.key)) s.key: s.value,
    };
    return '<div id="region-main">${_navigation(b)}<form class="mform" method="post">'
        '${_addressFields({'id': '${b.id}', 'action': 'add'})}'
        '${_hidden('relatedbadgeids', '_qf__force_multiselect_submission')}'
        '<select name="relatedbadgeids[]" multiple="multiple"${options.isEmpty ? ' disabled="disabled"' : ''}>'
        '${[for (final o in options.entries) '<option value="${o.key}">${_escape.convert(o.value)}</option>'].join()}'
        '</select>${_formTail(b, '_qf__core_badges_form_related')}</form></div>';
  }

  /// The warning code the switching services answer with instead of switching.
  String? switchWarning;

  /// The calls of the switching services, as service name and badge ids.
  final switched = <String>[];

  /// Like enable_badges / disable_badges: the enabling answer names the number
  /// of awards.
  Object _switch(Map<String, Object?> args, {required bool enable}) {
    final ids = args['badgeids'] as List;
    switched.add('${enable ? 'enable' : 'disable'} ${ids.join(',')}');
    if (switchWarning case final code?) {
      return {
        if (enable) 'result': <Object>[] else 'result': false,
        'warnings': [
          {'item': ids.single, 'warningcode': code, 'message': 'ZZ 4714 Warnung'},
        ],
      };
    }
    final b = _badge('${ids.single}');
    b.inactive = !enable;
    b.status = enable ? 'Verfügbar' : 'Nicht verfügbar';
    if (enable) b.awarded = true;
    return {
      if (enable) 'result': [{'badgeid': b.id, 'awards': '4714'}] else 'result': true,
      'warnings': <Object>[],
    };
  }

  int nextId = 41;

  String? _lastSaved;
  String? _lastAction;

  /// The fields of each sent form of an existing badge.
  final updated = <Map<String, List<String>>>[];

  /// The copy comes out issued, as it never should.
  bool copyIsIssued = false;

  void _update(Map<String, List<String>> fields) {
    String one(String n) => fields[n]!.last;
    final b = _badge(one('id'));
    if (one('action') == 'message') {
      updated.add(fields);
      b.subject = one('messagesubject');
      b.body = one('message_editor[text]');
      b.attachment = one('attachment') == '1';
      b.notification = one('notification');
      return;
    }
    if (rejectedNames.contains(one('name'))) {
      throw MoodleFehlerAntwort(200, _settings(b, error: 'ZZ Name abgelehnt'));
    }
    updated.add(fields);
    final (number, unit) = _durationOf(one('expireperiod[number]'), one('expireperiod[timeunit]'));
    b
      ..name = one('name')
      ..description = one('description')
      ..expiry = one('expiry');
    if (b.expiry == '1') {
      b
        ..day = one('expiredate[day]')
        ..month = one('expiredate[month]')
        ..year = one('expiredate[year]');
    }
    if (b.expiry == '2') {
      b
        ..number = number
        ..unit = unit;
    }
  }

  void _copy(DoubleBadge b) {
    badges.add(DoubleBadge(nextId, 'Kopie von ${b.name}',
        description: b.description, awarded: copyIsIssued, criteria: b.criteria, expiry: b.expiry)
      ..activities = b.activities == null ? null : [...b.activities!]
      ..more.addAll(b.more));
    nextId++;
  }

  /// Activities with completion tracking: only these are offered as criteria.
  final completionActivities = <int>{};

  /// Names Moodle refuses, with the form shown again.
  final rejectedNames = <String>{};

  /// Names for which Moodle shows the form again without any field error.
  final silentNames = <String>{};

  /// Moodle's `seconds_to_unit`: the largest unit that divides the duration.
  static (String, String) _durationOf(String number, String unit) {
    final seconds = (int.tryParse(number) ?? 0) * (int.tryParse(unit) ?? 0);
    for (final u in [604800, 86400, 3600, 60, 1]) {
      if (seconds > 0 && seconds % u == 0) return ('${seconds ~/ u}', '$u');
    }
    return (number, unit);
  }

  /// The fields of each sent new-badge form and each uploaded file.
  final created = <Map<String, List<String>>>[];
  final uploads = <({String itemid, String name, int length})>[];

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad != '/repository/repository_ajax.php') return false;
    final body = latin1.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)));
    String part(String name) => RegExp('name="$name"\r\n\r\n([^\r]*)').firstMatch(body)![1]!;
    final file = RegExp(r'filename="[^"]+"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--').firstMatch(body)![1]!;
    uploads.add((itemid: part('itemid'), name: part('title'), length: file.length));
    r.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/${part('itemid')}/${part('title')}'}));
    await r.response.close();
    return true;
  }

  String _hidden(String name, String value) => '<input type="hidden" name="$name" value="${_escape.convert(value)}">';

  String _newForm({String error = ''}) {
    if (errorCode case final code?) {
      throw SeitenFehler(errorStatus,
          '<div class="box errorbox" data-rel="fatalerror"><a href="https://docs.moodle.org/501/en/error/$code">x</a></div>');
    }
    return '<div id="region-main"><form class="mform" action="$basis/badges/edit.php" method="post">'
        '${_hidden('courseid', '$course')}'
        '${error.isEmpty ? _row('name', '<input type="text" name="name" value="">') : '<div id="fitem_id_name" class="row fitem has-danger">'
            '<input type="text" name="name" value=""><div class="invalid-feedback" id="id_error_name">$error</div></div>'}'
        '<input type="text" name="version" value="">'
        '<select name="language"><option value="de" selected="selected">Deutsch</option></select>'
        '<textarea name="description"></textarea>'
        '<input type="hidden" name="image" value="777">'
        '<input type="text" name="imagecaption" value="">'
        '${_row('issuername', '<input type="text" name="issuername" value="ZZ Issuer Person">')}'
        '<input type="text" name="issuercontact" value="issuer@example.org">'
        '<input type="hidden" name="issuerurl" value="https://issuer.example">'
        '<input type="radio" name="expiry" value="0" checked="checked"><input type="radio" name="expiry" value="1">'
        '<input type="radio" name="expiry" value="2">'
        '<input type="text" name="expireperiod[number]" value=""><select name="expireperiod[timeunit]">'
        '<option value="86400" selected="selected">Tage</option></select>'
        '<select name="expiredate[day]"><option value="1" selected="selected">1</option></select>'
        '<select name="expiredate[month]"><option value="1" selected="selected">Januar</option></select>'
        '<select name="expiredate[year]"><option value="2030" selected="selected">2030</option></select>'
        '${_hidden('action', 'new')}${_hidden('courseid', '$course')}${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${_hidden('_qf__core_badges_form_badge', '1')}'
        '<input type="submit" name="submitbutton" value="Badge anlegen"><input type="submit" name="cancel" value="x">'
        '</form><script>var repo = [{"id":"4","name":"Datei hochladen","type":"upload"}];</script></div>';
  }

  /// The course of the pages: the double has only one.
  int course = MoodleDoppel.kurs;

  void _create(Map<String, List<String>> fields) {
    String one(String n) => fields[n]!.last;
    final name = one('name');
    if (rejectedNames.contains(name)) {
      throw MoodleFehlerAntwort(200, _newForm(error: 'ZZ Name abgelehnt'));
    }
    if (silentNames.contains(name)) throw MoodleFehlerAntwort(200, _newForm());
    final (number, unit) = _durationOf(one('expireperiod[number]'), one('expireperiod[timeunit]'));
    created.add(fields);
    badges.add(DoubleBadge(nextId++, name,
        description: one('description'),
        criteria: '',
        expiry: one('expiry'),
        day: one('expiredate[day]'),
        month: one('expiredate[month]'),
        year: one('expiredate[year]'),
        number: number,
        unit: unit));
  }

  String _criterionForm(DoubleBadge b, {required bool stored}) {
    final activities = [
      for (final cmid in completionActivities)
        '${_hidden('module_$cmid', '0')}<input type="checkbox" name="module_$cmid" value="$cmid"'
            '${stored && (b.activities?.contains(cmid) ?? false) ? ' checked="checked"' : ''}>'
            '<select name="bydate_$cmid[day]"><option value="${b.by?[2] ?? '1'}" selected="selected">d</option></select>'
            '<select name="bydate_$cmid[month]"><option value="${b.by?[1] ?? '1'}" selected="selected">m</option></select>'
            '<select name="bydate_$cmid[year]"><option value="${b.by?[0] ?? '2030'}" selected="selected">y</option></select>'
            '<input type="checkbox" name="bydate_$cmid[enabled]" value="1"${stored && b.by != null ? ' checked="checked"' : ''}>',
    ].join();
    final agg = stored ? b.aggregation : '2';
    return '<div id="region-main"><form class="mform" method="post">$activities'
        '${[for (final v in ['1', '2']) '<input type="radio" name="agg" value="$v"${v == agg ? ' checked="checked"' : ''}>'].join()}'
        '<textarea name="description[text]">${stored ? _escape.convert(b.criterionDescription) : ''}</textarea>'
        '<input type="hidden" name="description[format]" value="1">'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden('_qf__edit_criteria_form', '1')}'
        '<input type="submit" name="submitbutton" value="Speichern"></form></div>';
  }

  void _saveCriterion(DoubleBadge b, Map<String, List<String>> fields) {
    b.activities = [
      for (final cmid in completionActivities)
        if (fields['module_$cmid']?.last == '$cmid') cmid,
    ];
    b.aggregation = fields['agg']!.last;
    final first = b.activities!.first;
    b.by = fields['bydate_$first[enabled]'] == null
        ? null
        : [for (final p in ['year', 'month', 'day']) fields['bydate_$first[$p]']!.last];
    b.criterionDescription = fields['description[text]']?.last ?? '';
    b.criteria = 'Alle abschließen: <ul><li>ZZ</li></ul>';
  }

  final badges = <DoubleBadge>[];

  /// A filter saved in Moodle: the overview shows it on its filter button and
  /// leaves out the badges with these names.
  Set<String>? filteredOut;

  /// Badges a page of the overview shows.
  int perPage = 30;

  /// Instead of the overview: a Moodle error page with this errorcode.
  String? errorCode;
  int errorStatus = 404;

  /// The account does not manage badges: no status and recipients columns.
  bool viewerOnly = false;

  DoubleBadge _badge(String? id) => badges.firstWhere((b) => '${b.id}' == id);

  static const _escape = HtmlEscape();

  String _overview(int page) {
    if (errorCode case final code?) {
      throw SeitenFehler(
          errorStatus,
          '<div class="box errorbox alert alert-danger" data-rel="fatalerror"><p class="errormessage">ZZ Fehler</p>'
          '<p><a href="https://docs.moodle.org/501/en/error/$code">Mehr Informationen</a></p></div>');
    }
    final listed = [for (final b in badges) if (!(filteredOut?.contains(b.name) ?? false)) b];
    final pages = (listed.length + perPage - 1) ~/ perPage;
    final shown = listed.skip(page * perPage).take(perPage);
    final url = '$basis/badges';
    return '<div id="region-main"><div data-region="core_reportbuilder/report">'
        '<button type="button"><span data-region="filter-button-label">'
        '${filteredOut == null ? 'Filter' : 'Filter (1)'}</span></button>'
        '<table class="reportbuilder-table"><tbody>'
        '${[
          for (final b in shown)
            viewerOnly
                ? '<tr><td><img src="$url/x.png" alt=""> <a href="$url/overview.php?id=${b.id}">${_escape.convert(b.name)}</a></td>'
                    '<td>${b.criteria}</td><td></td></tr>'
                : '<tr class="${b.inactive ? 'text-muted' : ''}">'
                    '<td><img src="$basis/pluginfile.php/55/badges/badgeimage/${b.id}/f2" alt=""> '
                    '<a href="$url/overview.php?id=${b.id}">${_escape.convert(b.name)}</a></td>'
                    '<td>${b.status}</td><td>${b.criteria}</td>'
                    '<td><a href="$url/recipients.php?id=${b.id}">${b.recipientsUnreadable ? '-' : b.awarded ? '4711' : '0'}</a></td>'
                    '<td>${b.awarded ? '<a href="$url/badge.php?hash=abc4713hash">✓</a>' : ''}</td>'
                    '<td><a href="$url/edit.php?id=${b.id}&amp;action=badge">Bearbeiten</a>'
                    '<a href="$url/index.php?delete=${b.id}&amp;type=2&amp;id=12">Löschen</a></td></tr>',
        ].join()}'
        '</tbody></table>'
        '${pages > 1 ? [for (var p = 0; p < pages; p++) '<a href="$url/index.php?type=2&amp;id=12&amp;page=$p">${p + 1}</a>'].join() : ''}'
        '</div></div>';
  }

  String _row(String name, String inner, {String type = 'text'}) =>
      '<div id="fitem_id_$name" class="row fitem"><label class="col-form-label">$name</label>'
      '<div class="felement" data-fieldtype="$type">$inner</div></div>';

  /// The tertiary navigation of one badge, with the number of recipients.
  String _navigation(DoubleBadge b) =>
      '<select><option value="$basis/badges/recipients.php?id=${b.id}">Empfänger/innen (4712)</option></select>';

  String _settings(DoubleBadge b, {String error = ''}) {
    String text(String name, String value) => b.frozen
        ? _row(name, '<div class="form-control-static">${_escape.convert(value)}</div>', type: 'static')
        : _row(name, '<input type="text" name="$name" value="${_escape.convert(value)}">');
    final expiry = b.frozen
        ? '<div id="fgroup_id_expirydategr" class="row fitem"><div class="felement" data-fieldtype="group">'
            '(x) Nie: Dieser Badge läuft nie ab. ( ) Fester Zeitpunkt ( ) Relativ</div></div>'
        : '${[
                for (final v in ['0', '1', '2'])
                  '<input type="radio" name="expiry" value="$v"${v == b.expiry ? ' checked="checked"' : ''}>',
              ].join()}'
            '<input type="text" name="expireperiod[number]" value="${b.number}">'
            '<select name="expireperiod[timeunit]"><option value="${b.unit}" selected="selected">Tage</option></select>'
            '<select name="expiredate[day]"><option value="${b.day}" selected="selected">${b.day}</option></select>'
            '<select name="expiredate[month]"><option value="${b.month}" selected="selected">'
            '${b.month == '7' ? 'Juli' : b.month}</option></select>'
            '<select name="expiredate[year]"><option value="${b.year}" selected="selected">${b.year}</option></select>';
    return '<div id="region-main">${_navigation(b)}<form class="mform" action="$basis/badges/edit.php" method="post">'
        '${error.isEmpty ? '' : '<div id="fitem_id_name" class="row fitem has-danger"><div class="invalid-feedback" id="id_error_name">$error</div></div>'}'
        '${_hidden('id', '${b.id}')}${_hidden('action', 'badge')}${_hidden('sesskey', MoodleDoppel.sesskey)}'
        '${_hidden('_qf__core_badges_form_badge', '1')}'
        '${text('name', b.name)}'
        '${text('version', '1.0')}'
        '${b.frozen ? text('description', b.description) : _row('description', '<textarea name="description">${_escape.convert(b.description)}</textarea>')}'
        '${b.frozen ? '' : '<input type="hidden" name="image" value="778">'}'
        '${text('imagecaption', 'Ein Stern')}'
        '${text('issuername', 'ZZ Issuer Person')}'
        '${text('issuercontact', 'issuer@example.org')}'
        '<input type="hidden" name="issuerurl" value="https://issuer.example">'
        '$expiry<input type="submit" name="submitbutton" value="Speichern"></form>'
        '<script>var repo = [{"id":"4","name":"Datei hochladen","type":"upload"}];</script></div>';
  }

  String _message(DoubleBadge b) => '<div id="region-main">${_navigation(b)}'
      '<form class="mform" action="$basis/badges/edit.php" method="post">'
      '${_hidden('id', '${b.id}')}${_hidden('action', 'message')}${_hidden('sesskey', MoodleDoppel.sesskey)}'
      '${_hidden('_qf__core_badges_form_message', '1')}'
      '${_row('messagesubject', '<input type="text" name="messagesubject" value="${_escape.convert(b.subject)}">')}'
      '<textarea name="message_editor[text]">${_escape.convert(b.body)}</textarea>'
      '<input type="hidden" name="message_editor[format]" value="1">'
      '<input type="hidden" name="attachment" value="0">'
      '<input type="checkbox" name="attachment" value="1"${b.attachment ? ' checked="checked"' : ''}>'
      '<select name="notification">'
      '${[
        for (final (v, label) in [
          ('0', 'Nie'),
          ('1', 'Bei jeder Verleihung'),
          ('2', 'Täglich'),
          ('3', 'Wöchentlich'),
          ('4', 'Monatlich'),
        ])
          '<option value="$v"${v == b.notification ? ' selected="selected"' : ''}>$label</option>',
      ].join()}'
      '</select></form></div>';

  String _removeLink(DoubleBadge b, int type) => '<div class="box criteria-header">'
      '<a href="$basis/badges/criteria_action.php?badgeid=${b.id}&amp;delete=1&amp;type=$type">x</a></div>';

  String _criteria(DoubleBadge b) {
    final activity = b.activities != null || b.criteria.isNotEmpty && b.more.isEmpty;
    final boxes = [
      if (activity)
        '<div class="box generalbox">'
            '${b.activities == null ? '' : _removeLink(b, 1)}'
            '<h3>Aktivitätsabschluss <a class="btn btn-link" role="button"><span class="sr-only">Hilfe</span></a></h3>'
            '${b.debugging}<div class="box clearfix">Folgende Aktivität ist abzuschließen:</div>'
            '<div class="box clearfix"><ul><li><b>"Test - ZZ LK"</b></li></ul></div></div>',
      for (final MapEntry(key: type, value: c) in b.more.entries)
        '<div class="box generalbox">${_removeLink(b, type)}<h3>${_titles[type]}</h3>'
            '<div class="box clearfix">${_escape.convert(switch (type) {
              2 => c.ids.map((id) => roles[id]).join(', '),
              7 => c.ids.map((id) => _badge('$id').name).join(', '),
              _ => 'Kurs ${c.grade} ${c.by?.join('-') ?? ''}',
            })}</div></div>',
    ];
    return '<div id="region-main">${_navigation(b)}'
        '<a href="$basis/badges/award.php?id=${b.id}">Badge verleihen</a>'
        '<div class="box generalbox statusbox inactive">Dieser Badge ist nicht verfügbar.</div>'
        '${boxes.length < 2 ? '' : '<div class="box generalbox"><h2>Gesamt</h2>'
            '<form method="get" action="$basis/badges/criteria.php">${_hidden('id', '${b.id}')}'
            '${_hidden('sesskey', MoodleDoppel.sesskey)}<select name="update">${[
              for (final (v, label) in [('1', 'Alle'), ('2', 'Eines')])
                '<option value="$v"${v == b.overall ? ' selected="selected"' : ''}>$label</option>',
            ].join()}</select></form></div>'}'
        '${boxes.isEmpty ? '<div class="box">Noch keine Kriterien</div>' : boxes.join()}'
        '</div>';
  }
}
