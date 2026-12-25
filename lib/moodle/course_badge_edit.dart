// Tools kursbadge_aendern and kursbadge_kopieren (#586, #587, ADR 0048): the
// settings, message and criteria of one badge, and a copy of a badge to correct
// a locked one.
//
// Moodle freezes the forms of a badge that is switched on or locked (already
// issued); such a badge is never changed. The pages are the forms of
// badges/edit.php, criteria_settings.php (edit=1 for a stored criterion),
// criteria_action.php and action.php?copy=1, checked in the Moodle source
// (MOODLE_501_STABLE); not measured on an instance. The issuer fields go back
// as the form brought them and are never shown.

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'course_badge_create.dart';
import 'course_badge_criteria.dart';
import 'course_badge_pages.dart';
import 'course_badges.dart';
import 'formular.dart';
import 'kurs.dart';
import 'course_badge_client.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

/// Moodle's values of the field "notification" (badgeslib.php).
const _frequencies = {'nie': '0', 'immer': '1', 'taeglich': '2', 'woechentlich': '3', 'monatlich': '4'};

const _frequencyNames = {
  '0': 'nie',
  '1': 'bei jeder Verleihung',
  '2': 'täglich',
  '3': 'wöchentlich',
  '4': 'monatlich',
};

const _messageMarker = '_qf__core_badges_form_message';

typedef _Message = ({String? subject, String? html, bool? attachment, String? notification});

typedef _Changes = ({
  String? name,
  String? description,
  BadgeImage? image,
  BadgeExpiry? expiry,
  _Message? message,
  CriteriaArguments criteria,

  /// The types of the criteria to remove.
  Set<int> remove,
});

/// The badge as read before and after the approval.
typedef _State = ({
  CourseBadge badge,
  BadgeSettings settings,
  Felder settingsFields,
  Felder messageFields,
  bool attachmentOffered,
  /// The types of all criteria the badge has.
  Set<int> types,
  String criteria,
  bool? overallAll,

  /// The stored criteria of the types the app sets.
  Map<int, CriterionSpec> stored,

  /// The wanted criteria as their forms take them.
  List<CriterionSpec> wanted,

  /// Name of the role numbers the forms offer and name of the course's badges.
  Map<int, String> roles,
  List<CourseBadge> courseBadges,
});

bool _editsSettings(_Changes c) =>
    c.name != null || c.description != null || c.image != null || c.expiry != null;

bool _editsCriteria(_Changes c) =>
    c.criteria.criteria.isNotEmpty || c.criteria.overallAll != null || c.remove.isNotEmpty;

// ---------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------

_Message? _messageOf(Object? raw) {
  if (raw == null) return null;
  if (raw is! Map) throw MoodleFehler('benachrichtigung muss ein Objekt sein.');
  final subject = raw['betreff'] == null ? null : '${raw['betreff']}'.trim();
  if (subject != null && (subject.isEmpty || subject.length > 255)) {
    throw MoodleFehler('benachrichtigung.betreff: 1 bis 255 Zeichen.');
  }
  if (raw['text'] != null && raw['html'] != null) {
    throw MoodleFehler('benachrichtigung: text oder html angeben, nicht beides.');
  }
  String? html;
  final given = raw['html'] ?? raw['text'];
  if (given != null) {
    final body = '$given'.replaceAll('\r\n', '\n').trim();
    if (body.isEmpty) throw MoodleFehler('benachrichtigung: Die Nachricht ist leer.');
    html = raw['html'] != null
        ? body
        : [
            for (final paragraph in body.split(RegExp(r'\n\s*\n')))
              '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(paragraph.trim()).replaceAll('\n', '<br>')}</p>',
          ].join();
  }
  final attachment = raw['anhang'];
  if (attachment != null && attachment is! bool) throw MoodleFehler('benachrichtigung.anhang ist true oder false.');
  final frequency = raw['haeufigkeit'];
  if (frequency != null && !_frequencies.containsKey(frequency)) {
    throw MoodleFehler('benachrichtigung.haeufigkeit ist ${_frequencies.keys.join(', ')}.');
  }
  if (subject == null && html == null && attachment == null && frequency == null) {
    throw MoodleFehler('benachrichtigung: betreff, text oder html, anhang oder haeufigkeit angeben.');
  }
  return (subject: subject, html: html, attachment: attachment as bool?, notification: _frequencies[frequency]);
}

Future<_Changes> _changesOf(Map<String, Object?> a, int course, String workFolder) async {
  const what = 'Ändern';
  final image = '${a['bild'] ?? ''}'.trim();
  final changes = (
    name: a['neuer_name'] == null ? null : badgeNameArgument(a['neuer_name'], what),
    description: a['beschreibung'] == null ? null : badgeDescriptionArgument(a['beschreibung'], what),
    image: image.isEmpty ? null : await badgeImageArgument(image, workFolder, what),
    expiry: a['ablauf'] == null ? null : badgeExpiryArgument(a['ablauf'], what),
    message: _messageOf(a['benachrichtigung']),
    criteria: criteriaArguments(a, what, course: course, date: badgeDate),
    remove: {
      for (final MapEntry(key: type, value: name) in criterionArgumentNames.entries)
        if (a['${name}_entfernen'] == true) type,
    },
  );
  for (final c in changes.criteria.criteria) {
    if (changes.remove.contains(c.type)) {
      final name = criterionArgumentNames[c.type];
      throw MoodleFehler('$name oder ${name}_entfernen, nicht beides.');
    }
  }
  if (!_editsSettings(changes) && changes.message == null && !_editsCriteria(changes)) {
    throw MoodleFehler('Nichts zu ändern angegeben.');
  }
  return changes;
}

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

String _last(Felder f, String name) => f.lastWhere((e) => e.key == name, orElse: () => const MapEntry('', '')).value;

dom.Element _form(String html, String marker, String what) =>
    badgeFormWith(html, marker) ?? (throw MoodleFehler('Moodle zeigt kein Formular für $what.'));

/// Reads the badge and its forms. [wanted]: the criteria to set, which are
/// checked against their forms.
Future<_State> _read(MoodleZugang moodle, int course, int id, {List<CriterionSpec> wanted = const []}) async {
  final courseBadges = await CourseBadgeClient(moodle).readBadges(course);
  final badge = courseBadges.where((b) => b.id == id).firstOrNull ??
      (throw MoodleFehler('Badge $id ist kein Badge von Kurs $course. kursbadges_lesen nennt die Badges des Kurses.'));
  if (badge.active) {
    throw MoodleFehler('Badge „${badge.name}“ ist eingeschaltet; die App ändert keine aktiven Badges. Erst mit '
        'kursbadge_schalten ausschalten. Wurde er schon verliehen, bleibt er gesperrt: dann mit '
        'kursbadge_kopieren eine Kopie anlegen und diese ändern. Nichts geändert.');
  }
  MoodleFehler locked() =>
      MoodleFehler('Badge „${badge.name}“ ist gesperrt (schon verliehen) oder archiviert; Moodle lässt ihn nicht '
          'ändern. Mit kursbadge_kopieren eine Kopie anlegen und diese ändern. Nichts geändert.');
  if (badge.archived || badge.awarded == true) throw locked();
  final settingsPage = await CourseBadgeClient(moodle).settings(badge);
  if (parseBadgeExpiryFields(settingsPage.text) == null) throw locked();
  final settings = parseBadgeSettings(settingsPage.text);
  final messagePage = await CourseBadgeClient(moodle).message(badge);
  final messageForm = _form(messagePage.text, _messageMarker, 'die Benachrichtigung');
  final criteriaPage = await CourseBadgeClient(moodle).criteria(badge);
  final types = storedCriterionTypes(criteriaPage.text);
  final stored = <int, CriterionSpec>{};
  final roles = <int, String>{};
  for (final type in criterionArgumentNames.keys.where(types.contains)) {
    final read = await readStoredCriterion(moodle, badge, type);
    stored[type] = read.criterion;
    roles.addAll(read.roles);
  }
  final bound = <CriterionSpec>[];
  for (final c in wanted) {
    final page = await CourseBadgeClient(moodle).criterionForm(badge, c.type, stored: types.contains(c.type));
    final form = criterionForm(page.text, c.type);
    try {
      bound.add(c.bind(form));
    } on MoodleFehler catch (e) {
      throw MoodleFehler('${e.meldung} Nichts geändert.');
    }
    if (c.type == manualType) roles.addAll(offeredRoles(form));
  }
  return (
    badge: badge,
    settings: settings,
    settingsFields: formularFelder(_form(settingsPage.text, badgeFormMarker, 'den Badge')),
    messageFields: formularFelder(messageForm),
    attachmentOffered: messageForm.querySelector('input[type="checkbox"][name="attachment"]:not([disabled])') != null,
    types: types,
    criteria: [for (final c in parseBadgeCriteria(criteriaPage.text)) '${c.title}: ${c.details}'].join('\n'),
    overallAll: overallAggregation(criteriaPage.text),
    stored: stored,
    wanted: bound,
    roles: roles,
    courseBadges: courseBadges,
  );
}

// ---------------------------------------------------------------------------
// State for the stale check
// ---------------------------------------------------------------------------

Map<String, String> _stateOf(_State s) {
  String pick(Felder f, List<String> names) => [for (final n in names) '$n=${_last(f, n)}'].join('\n');
  final settings = s.settingsFields;
  final expiry = _last(settings, 'expiry');
  return {
    'status': '${s.badge.name}\n${s.badge.status}\n${s.badge.awarded}',
    'settings': [
      pick(settings, const [
        'name', 'description', 'version', 'language', 'imagecaption', //
        'issuername', 'issuerurl', 'issuercontact', 'expiry',
      ]),
      // Moodle presets a date a year ahead for badges without a fixed one.
      if (expiry == '1') pick(settings, const ['expiredate[day]', 'expiredate[month]', 'expiredate[year]']),
      if (expiry == '2') pick(settings, const ['expireperiod[number]', 'expireperiod[timeunit]']),
      for (final f in settings)
        if (f.key == 'tags[]') f.value,
    ].join('\n'),
    'message': pick(s.messageFields, const ['messagesubject', 'message_editor[text]', 'attachment', 'notification']),
    'criteria': '${s.criteria}\n${s.overallAll}',
    'criterion': [for (final c in s.stored.values) '${c.type} ${c.key} ${c.description}'].join('\n'),
  };
}

// ---------------------------------------------------------------------------
// Approval
// ---------------------------------------------------------------------------

/// Before and after of the changed fields, one paragraph each.
(String, String) _comparison(_State s, _Changes c, Map<int, KursAktivitaet> activities) {
  final before = <String>[], after = <String>[];
  void line(String label, String old, String now) {
    before.add('$label: $old');
    after.add('$label: $now');
  }

  if (c.name case final name?) line('Name', s.badge.name, name);
  if (c.description case final d?) line('Beschreibung', s.settings.description, d);
  if (c.image case final image?) line('Bild', 'das bisherige', image.name);
  if (c.expiry case final e?) line('Ablauf', s.settings.expiry, badgeExpiryText(e));
  if (c.message case final m?) {
    if (m.subject != null) line('Betreff', _last(s.messageFields, 'messagesubject'), m.subject!);
    if (m.html != null) {
      line('Nachricht', badgeMessagePlain(_last(s.messageFields, 'message_editor[text]')), badgeMessagePlain(m.html!));
    }
    String yesNo(bool b) => b ? 'ja' : 'nein';
    if (m.attachment != null) {
      line('Badge als Anhang', yesNo(_last(s.messageFields, 'attachment') == '1'), yesNo(m.attachment!));
    }
    if (m.notification != null) {
      line('Benachrichtigung an Ersteller', _frequencyNames[_last(s.messageFields, 'notification')] ?? '?',
          _frequencyNames[m.notification]!);
    }
  }
  final CriterionNames names =
      (activities: activities, badges: {for (final b in s.courseBadges) b.id: b.name}, roles: s.roles);
  String words(CriterionSpec c, String description) =>
      '${c.words(names)}${description.isEmpty ? '' : ', Beschreibung: „$description“'}';
  for (final criterion in s.wanted) {
    final stored = s.stored[criterion.type];
    final old = badgeMessagePlain(stored?.description ?? '');
    line(
      criterion.label,
      stored == null ? 'keiner' : words(stored, old),
      // Without a new description the stored one stays.
      words(criterion, criterion.description.isEmpty ? old : criterion.description),
    );
  }
  for (final type in c.remove) {
    line(criterionLabel(type), s.stored[type]!.words(names), 'wird entfernt');
  }
  if (c.criteria.overallAll case final all?) {
    line('Gesamt-Verknüpfung', s.overallAll == null ? 'keine' : overallWords(s.overallAll!), overallWords(all));
  }
  return (before.join('\n'), after.join('\n'));
}

// ---------------------------------------------------------------------------
// Writing
// ---------------------------------------------------------------------------

/// A form of an existing badge is answered with the page itself: saved unless
/// Moodle shows a field error. Everything else is judged by [badgeFormRefused].
void _saved(Antwort response, String marker, String what, Set<String> fields) {
  final form = response.status == 200 ? badgeFormWith(response.text, marker) : null;
  if (form != null && form.querySelector('.fitem.has-danger') == null) return;
  badgeFormRefused(response, marker, what, fields);
}

/// Reads the form of [page] and returns it for sending.
Formular _formular(Antwort page, String marker, String what) {
  final form = _form(page.text, marker, what);
  final action = form.attributes['action'];
  if (action == null) throw MoodleFehler('Moodle zeigt kein Formular für $what.');
  return Formular(form, formularFelder(form), aktionsPfad(page, action), Seitenangaben.aus(page.text), const {}, page);
}

Future<Future<void> Function()> _prepareSettings(MoodleZugang moodle, CourseBadge badge, _Changes c) async {
  final form = _formular(await CourseBadgeClient(moodle).settings(badge), badgeFormMarker, 'den Badge');
  if (c.image case final image?) {
    final itemid = wertIn(form.felder, 'image');
    if (itemid == null) throw MoodleFehler('Im Formular fehlt das Feld für das Bild.');
    // A fixed name: Moodle only keeps the picture.
    await hochladen(moodle, form, itemid, '/', 'badge${image.extension}', image.bytes);
  }
  final fields = [...form.felder];
  if (c.name case final name?) setze(fields, 'name', name);
  if (c.description case final description?) setze(fields, 'description', description);
  if (c.expiry case final expiry?) setExpiryFields(fields, expiry);
  setze(fields, 'submitbutton', 'Speichern');
  return () async => _saved(await CourseBadgeClient(moodle).update(badge, form.aktion, fields), badgeFormMarker, 'den Badge',
      const {'name', 'description', 'image', 'expirydategr', 'version', 'language', 'imagecaption'});
}

Future<Future<void> Function()> _prepareMessage(MoodleZugang moodle, CourseBadge badge, _Message m) async {
  final form = _formular(await CourseBadgeClient(moodle).message(badge), _messageMarker, 'die Benachrichtigung');
  final fields = [...form.felder];
  if (m.subject != null) setze(fields, 'messagesubject', m.subject!);
  if (m.html != null) setze(fields, 'message_editor[text]', m.html!);
  if (m.attachment != null) setze(fields, 'attachment', m.attachment! ? '1' : '0');
  if (m.notification != null) setze(fields, 'notification', m.notification!);
  setze(fields, 'submitbutton', 'Speichern');
  return () async => _saved(await CourseBadgeClient(moodle).update(badge, form.aktion, fields), _messageMarker,
      'die Benachrichtigung', const {'messagesubject', 'message_editor', 'attachment', 'notification'});
}

Future<Future<void> Function()> _prepareCriterion(MoodleZugang moodle, _State s, CriterionSpec c) async {
  final stored = s.types.contains(c.type);
  final page = await CourseBadgeClient(moodle).criterionForm(s.badge, c.type, stored: stored);
  final fields = c.fields(formularFelder(criterionForm(page.text, c.type)));
  return sendCriterion(moodle, s.badge, c.type, fields,
      stored: stored,
      others: s.courseBadges,
      refused: (r) => badgeFormRefused(r, criterionFormMarker, 'das Kriterium', criterionFields));
}

Future<Future<void> Function()> _prepareRemoval(MoodleZugang moodle, CourseBadge badge, int type) async {
  final sesskey = await moodle.sesskey();
  return () async {
    final response = await CourseBadgeClient(moodle).removeCriterion(badge, type, sesskey);
    final target = moodle.umleitungsziel(response);
    if (target != null && target.path.endsWith('/badges/criteria.php')) return;
    if (response.status == 403) throw FormularAbgelehnt('Moodle hat das Entfernen nicht erlaubt (HTTP 403).');
    throw MoodleFehler('Moodle antwortete beim Entfernen des Kriteriums mit HTTP ${response.status}. '
        'Der Schreibausgang ist unklar.');
  };
}

// ---------------------------------------------------------------------------
// Read-back
// ---------------------------------------------------------------------------

Set<String> _links(String html) => {
      for (final a in html_parser.parseFragment(html).querySelectorAll('a[href]')) a.attributes['href']!,
    };

Future<Rueckprobe> _readBack(MoodleZugang moodle, int course, int id, _Changes c, _State planned) async {
  const image = 'Bild (wird nicht zurückgelesen)';
  // Only the picture: there is nothing to read back.
  if (c.image != null &&
      c.name == null &&
      c.description == null &&
      c.expiry == null &&
      c.message == null &&
      !_editsCriteria(c)) {
    return const Rueckprobe.antwort(nichtGeprueft: [image]);
  }
  final s = await _read(moodle, course, id);
  final deviations = <String>[];
  if (c.name case final name? when nameNormal(s.settings.name) != nameNormal(name)) {
    deviations.add('Name: „${s.settings.name}“');
  }
  if (c.description case final d? when s.settings.description.replaceAll('\r\n', '\n') != d) {
    deviations.add('Beschreibung nicht wie verlangt');
  }
  if (c.expiry case final wanted?) {
    final page = await CourseBadgeClient(moodle).settings(s.badge);
    if (!badgeExpiryMatches(parseBadgeExpiryFields(page.text), wanted)) deviations.add('Ablauf nicht wie verlangt');
  }
  if (c.message case final m?) {
    final body = _last(s.messageFields, 'message_editor[text]');
    if (m.subject != null && _last(s.messageFields, 'messagesubject') != m.subject) {
      deviations.add('Betreff nicht wie verlangt');
    }
    if (m.html != null &&
        (badgeMessagePlain(body) != badgeMessagePlain(m.html!) || !_links(body).containsAll(_links(m.html!)))) {
      deviations.add('Nachricht nicht wie verlangt');
    }
    if (m.attachment != null && (_last(s.messageFields, 'attachment') == '1') != m.attachment) {
      deviations.add('Anhang nicht wie verlangt');
    }
    if (m.notification != null && _last(s.messageFields, 'notification') != m.notification) {
      deviations.add('Häufigkeit nicht wie verlangt');
    }
  }
  deviations.addAll(await criteriaDeviations(moodle, s.badge, planned.wanted, c.criteria.overallAll));
  for (final type in c.remove) {
    if (s.types.contains(type)) deviations.add('Kriterium ${criterionLabel(type)} ist noch da');
  }
  return Rueckprobe(
    abweichungen: deviations,
    nichtGeprueft: [if (c.image != null) image],
  );
}

// ---------------------------------------------------------------------------
// The calls
// ---------------------------------------------------------------------------

void _courseOnly(int course) {
  if (course < 2) throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges ändert die App nicht.');
}

/// Changes the badge [badge] of the course [course] after one approval ("mittel"
/// and "alle"). [name] is its name as it stands in Moodle now; [arguments] holds
/// what is to change.
Future<String> editCourseBadge(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
  required Map<String, Object?> arguments,
  required String workFolder,
}) async {
  _courseOnly(course);
  final changes = await _changesOf(arguments, course, workFolder);
  final activities = <int, KursAktivitaet>{};
  if (_editsCriteria(changes)) {
    activities.addAll((await kursLesen(moodle, course)).nachCmid);
    final unknown = [
      for (final c in changes.criteria.criteria.whereType<ActivityCriterion>())
        for (final id in c.activities)
          if (!activities.containsKey(id)) id,
    ];
    if (unknown.isNotEmpty) throw MoodleFehler('Nicht in Kurs $course: cmid ${unknown.join(', ')}. Nichts geändert.');
  }

  /// Also refuses what the badge cannot take, before and after the approval.
  Future<_State> read() async {
    checkOtherBadges(changes.criteria.criteria, await CourseBadgeClient(moodle).readBadges(course), self: badge);
    final s = await _read(moodle, course, badge, wanted: changes.criteria.criteria);
    for (final type in changes.remove) {
      if (!s.types.contains(type) || !s.stored.containsKey(type)) {
        throw MoodleFehler('Badge „${s.badge.name}“ hat kein Kriterium ${criterionLabel(type)}. Nichts geändert.');
      }
    }
    if (changes.message?.attachment != null && !s.attachmentOffered) {
      throw MoodleFehler('Den Badge als Anhang zu senden, bietet diese Instanz nicht an. Nichts geändert.');
    }
    final count = {...s.types, for (final c in s.wanted) c.type}.difference({0, ...changes.remove}).length;
    if (changes.criteria.overallAll != null && count < 2) {
      throw MoodleFehler('gesamt_verknuepfung braucht mindestens zwei Kriterien. Nichts geändert.');
    }
    return s;
  }

  final courseName = await kursBezeichnung(moodle, course);
  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_State>(
      // Per course like creating, copying and switching: after an unclear
      // criterion change kursbadge_schalten must not switch the badge on.
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.badge.name, was: 'Badge $badge'),
      lesen: read,
      stand: _stateOf,
      zielstand: (s) => {
        ..._stateOf(s),
        'change': _comparison(s, changes, activities).$2,
      },
      anfrage: (s) async {
        final (before, after) = _comparison(s, changes, activities);
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [course]),
          titel: 'Kursbadge ändern?',
          punkte: [
            courseName,
            'Badge „${s.badge.name}“, ausgeschaltet; er bleibt ausgeschaltet.',
            ...after.split('\n'),
          ],
          vergleich: zeilenVergleich(before, after).zeilen,
          knopf: 'Ändern',
          ohneEntscheidung: 'wird nichts geändert',
          ab: Bestaetigungen.mittel,
        );
      },
      aktionen: (s) => [
        if (_editsSettings(changes))
          Schreibaktion('Angaben von „${s.badge.name}“ speichern', () => _prepareSettings(moodle, s.badge, changes)),
        if (changes.message case final m?)
          Schreibaktion('Benachrichtigung speichern', () => _prepareMessage(moodle, s.badge, m)),
        // Saved before removed: with only one criterion left Moodle would drop
        // the overall method.
        for (final c in s.wanted)
          Schreibaktion('Kriterium ${c.label} speichern', () => _prepareCriterion(moodle, s, c)),
        for (final type in changes.remove)
          Schreibaktion('Kriterium ${criterionLabel(type)} entfernen', () => _prepareRemoval(moodle, s.badge, type)),
        if (changes.criteria.overallAll case final all?)
          Schreibaktion('Gesamt-Verknüpfung setzen', () => prepareOverall(moodle, s.badge, all)),
      ],
      pruefen: (s) => _readBack(moodle, course, badge, changes, s),
      meldung: (s, asPlanned) => 'Badge „${changes.name ?? s.badge.name}“ (ID $badge) '
          '${asPlanned ? 'geändert' : 'nicht wie verlangt geändert'}.',
    ),
  );
  return result.text;
}

/// Copies the badge [badge] of the course [course] after one approval (only on
/// the level "alle"). The copy is switched off and not issued.
Future<String> copyCourseBadge(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
}) async {
  _courseOnly(course);
  Set<int> before = const {};
  Future<CourseBadge> read() async {
    final (:badges, :filtered) = await CourseBadgeClient(moodle).readBadgeList(course);
    before = {for (final b in badges) b.id};
    return badges.where((b) => b.id == badge).firstOrNull ??
        (throw MoodleFehler('Badge $badge ist kein Badge von Kurs $course. kursbadges_lesen nennt die Badges des '
            'Kurses.${filtered ? ' $badgeFilterHint' : ''}'));
  }

  int? copyId;
  CourseBadge? copy;
  final courseName = await kursBezeichnung(moodle, course);
  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<CourseBadge>(
      // Like a new badge: the copy has no number yet.
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (b) => b.name, was: 'Badge $badge'),
      lesen: read,
      stand: (b) => {'badge': '${b.name}\n${b.status}\n${b.inactive}\n${b.awarded}\n${b.criteria}'},
      zielstand: (b) => {'badge': 'copy of ${b.id}'},
      anfrage: (b) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [course]),
        titel: 'Kursbadge kopieren?',
        punkte: [
          courseName,
          'Badge „${b.name}“ kopieren.',
          'Moodle legt einen neuen, ausgeschalteten Badge ohne Verleihungen an; der bisherige bleibt, wie er ist.',
        ],
        vergleich: const [],
        knopf: 'Kopieren',
        ohneEntscheidung: 'wird nichts kopiert',
        ab: Bestaetigungen.alle,
      ),
      aktionen: (b) => [
        Schreibaktion('Badge „${b.name}“ kopieren', () async {
          final sesskey = await moodle.sesskey();
          return () async {
            final response = await CourseBadgeClient(moodle).copy(b, sesskey);
            final target = moodle.umleitungsziel(response);
            if (target == null || !RegExp(r'/badges/(edit|overview)\.php$').hasMatch(target.path)) {
              if (response.status == 403) throw FormularAbgelehnt('Moodle hat das Kopieren nicht erlaubt (HTTP 403).');
              throw MoodleFehler('Moodle antwortete beim Kopieren mit HTTP ${response.status}. Der Schreibausgang '
                  'ist unklar.');
            }
            copyId = int.tryParse(target.queryParameters['id'] ?? '');
          };
        }),
      ],
      pruefen: (source) async {
        final badges = await CourseBadgeClient(moodle).readBadges(course);
        final fresh = [for (final b in badges) if (!before.contains(b.id)) b];
        final found = copyId == null
            ? (fresh.length == 1 ? fresh.single : null)
            : fresh.where((b) => b.id == copyId).firstOrNull;
        copy = found;
        if (found == null) {
          return Rueckprobe(abweichungen: [
            copyId == null ? 'kein neuer Badge im Kurs' : 'die Kopie (ID $copyId) steht nicht in der Übersicht',
          ]);
        }
        return Rueckprobe(
          abweichungen: [
            if (!found.inactive) 'Kopie ist nicht ausgeschaltet',
            if (found.awarded != false)
              found.awarded == true ? 'Kopie gilt als schon verliehen' : 'schon_verliehen nicht lesbar',
            if (found.criteria != source.criteria) 'Kriterien weichen vom Original ab',
          ],
          nichtGeprueft: const ['Bild, Beschreibung und Benachrichtigung (von Moodle mitkopiert)'],
        );
      },
      meldung: (source, asPlanned) => copy == null
          ? copyId == null
              ? 'Badge „${source.name}“ nicht kopiert.'
              : 'Badge „${source.name}“ kopiert (ID $copyId), aber die Kopie ist in der Übersicht nicht auffindbar '
                  '(möglicherweise ist in Moodle ein Filter auf der Badge-Liste aktiv). Nicht erneut kopieren.'
          : 'Badge „${source.name}“ kopiert: neuer Badge „${copy!.name}“ (ID ${copy!.id})'
              '${asPlanned ? ', ausgeschaltet, noch nie verliehen' : ', aber nicht wie erwartet'}. '
              'Empfehlung, Ausrichtungen und verwandte Badges kopiert Moodle nicht mit.',
    ),
  );
  return result.text;
}
