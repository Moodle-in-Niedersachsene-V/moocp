// Tools kursbadge_aendern and kursbadge_kopieren (#586, ADR 0046): the
// settings, message and criterion "activity completion" of one badge, and a
// copy of a badge to correct a locked one.
//
// Moodle freezes the forms of a badge that is switched on or locked (already
// issued); such a badge is never changed. The pages are the forms of
// badges/edit.php, criteria_settings.php (edit=1 for the stored criterion),
// criteria_action.php and action.php?copy=1, checked in the Moodle source
// (MOODLE_501_STABLE); not measured on an instance. The issuer fields go back
// as the form brought them and are never shown.

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'course_badge_create.dart';
import 'course_badge_pages.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';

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
  ActivityCriterion? criterion,
  bool removeCriterion,
});

/// The badge as read before and after the approval.
typedef _State = ({
  CourseBadge badge,
  BadgeSettings settings,
  Felder settingsFields,
  Felder messageFields,
  bool attachmentOffered,
  bool hasCriterion,
  String criteria,

  /// The criterion form: the stored one, else (if one is wanted) an empty one.
  Felder? criterionFields,

  /// The activities the criterion form offers a checkbox for.
  Set<int> selectable,
});

bool _editsSettings(_Changes c) =>
    c.name != null || c.description != null || c.image != null || c.expiry != null;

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

Future<_Changes> _changesOf(Map<String, Object?> a, String workFolder) async {
  const what = 'Ändern';
  final image = '${a['bild'] ?? ''}'.trim();
  final changes = (
    name: a['neuer_name'] == null ? null : badgeNameArgument(a['neuer_name'], what),
    description: a['beschreibung'] == null ? null : badgeDescriptionArgument(a['beschreibung'], what),
    image: image.isEmpty ? null : await badgeImageArgument(image, workFolder, what),
    expiry: a['ablauf'] == null ? null : badgeExpiryArgument(a['ablauf'], what),
    message: _messageOf(a['benachrichtigung']),
    criterion: activityCriterionArgument(a['aktivitaetsabschluss'], what),
    removeCriterion: a['aktivitaetsabschluss_entfernen'] == true,
  );
  if (changes.criterion != null && changes.removeCriterion) {
    throw MoodleFehler('aktivitaetsabschluss oder aktivitaetsabschluss_entfernen, nicht beides.');
  }
  if (!_editsSettings(changes) && changes.message == null && changes.criterion == null && !changes.removeCriterion) {
    throw MoodleFehler('Nichts zu ändern angegeben.');
  }
  return changes;
}

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

Future<CourseBadge> _find(MoodleZugang moodle, int course, int id) async {
  final badge = (await moodle.readCourseBadges(course)).where((b) => b.id == id).firstOrNull;
  if (badge == null) {
    throw MoodleFehler('Badge $id ist kein Badge von Kurs $course. kursbadges_lesen nennt die Badges des Kurses.');
  }
  return badge;
}

String _last(Felder f, String name) => f.lastWhere((e) => e.key == name, orElse: () => const MapEntry('', '')).value;

dom.Element _form(String html, String marker, String what) =>
    badgeFormWith(html, marker) ?? (throw MoodleFehler('Moodle zeigt kein Formular für $what.'));

/// Reads the badge and its forms. [wantsCriterion]: also the empty criterion
/// form if there is no stored criterion.
Future<_State> _read(MoodleZugang moodle, int course, int id, {required bool wantsCriterion}) async {
  final badge = await _find(moodle, course, id);
  if (badge.active) {
    throw MoodleFehler('Badge „${badge.name}“ ist eingeschaltet; die App ändert keine aktiven Badges. Erst mit '
        'kursbadge_schalten ausschalten. Wurde er schon verliehen, bleibt er gesperrt: dann mit '
        'kursbadge_kopieren eine Kopie anlegen und diese ändern. Nichts geändert.');
  }
  MoodleFehler locked() =>
      MoodleFehler('Badge „${badge.name}“ ist gesperrt (schon verliehen) oder archiviert; Moodle lässt ihn nicht '
          'ändern. Mit kursbadge_kopieren eine Kopie anlegen und diese ändern. Nichts geändert.');
  if (badge.archived || badge.awarded == true) throw locked();
  final settingsPage = await moodle.courseBadgeSettings(badge);
  if (parseBadgeExpiryFields(settingsPage.text) == null) throw locked();
  final settings = parseBadgeSettings(settingsPage.text);
  final messagePage = await moodle.courseBadgeMessage(badge);
  final messageForm = _form(messagePage.text, _messageMarker, 'die Benachrichtigung');
  final criteriaPage = await moodle.courseBadgeCriteria(badge);
  final hasCriterion = hasActivityCriterion(criteriaPage.text);
  Felder? criterionFields;
  var selectable = const <int>{};
  if (hasCriterion || wantsCriterion) {
    final page = await moodle.courseBadgeCriterionForm(badge, stored: hasCriterion);
    final form = _form(page.text, activityCriterionMarker,
        'das Kriterium Aktivitätsabschluss. Ist die Abschlussverfolgung im Kurs eingeschaltet');
    criterionFields = formularFelder(form);
    selectable = {
      for (final box in form.querySelectorAll('input[type="checkbox"][name^="module_"]'))
        ?int.tryParse(box.attributes['name']!.substring(7)),
    };
  }
  return (
    badge: badge,
    settings: settings,
    settingsFields: formularFelder(_form(settingsPage.text, badgeFormMarker, 'den Badge')),
    messageFields: formularFelder(messageForm),
    attachmentOffered: messageForm.querySelector('input[type="checkbox"][name="attachment"]:not([disabled])') != null,
    hasCriterion: hasCriterion,
    criteria: [for (final c in parseBadgeCriteria(criteriaPage.text)) '${c.title}: ${c.details}'].join('\n'),
    criterionFields: criterionFields,
    selectable: selectable,
  );
}

// ---------------------------------------------------------------------------
// State for the stale check
// ---------------------------------------------------------------------------

/// The stored criterion, without the parts Moodle renders anew each time.
ActivityCriterion? _storedCriterion(_State s) {
  final fields = s.criterionFields;
  if (!s.hasCriterion || fields == null) return null;
  final activities = [
    for (final f in fields)
      if (RegExp(r'^module_(\d+)$').firstMatch(f.key) case final m? when f.value == m[1]) int.parse(m[1]!),
  ];
  DateTime? by;
  for (final cmid in activities) {
    if (_last(fields, 'bydate_$cmid[enabled]') != '1') continue;
    final y = int.tryParse(_last(fields, 'bydate_$cmid[year]'));
    final m = int.tryParse(_last(fields, 'bydate_$cmid[month]'));
    final d = int.tryParse(_last(fields, 'bydate_$cmid[day]'));
    if (y != null && m != null && d != null) by = DateTime(y, m, d);
  }
  return (
    activities: activities,
    all: _last(fields, 'agg') == '1',
    by: by,
    description: _last(fields, 'description[text]'),
  );
}

Map<String, String> _stateOf(_State s) {
  String pick(Felder f, List<String> names) => [for (final n in names) '$n=${_last(f, n)}'].join('\n');
  final settings = s.settingsFields;
  final expiry = _last(settings, 'expiry');
  final criterion = _storedCriterion(s);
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
    'criteria': s.criteria,
    'criterion': criterion == null
        ? ''
        : '${criterion.activities.join(',')}\n${criterion.all}\n${criterion.by}\n${criterion.description}',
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
  final stored = _storedCriterion(s);
  if (c.criterion case final criterion?) {
    String words(ActivityCriterion a, String description) =>
        '${activityCriterionText(a, activities)}${description.isEmpty ? '' : ', Beschreibung: „$description“'}';
    final old = badgeMessagePlain(stored?.description ?? '');
    line(
      'Aktivitätsabschluss',
      stored == null ? 'keiner' : words(stored, old),
      // Without a new description the stored one stays.
      words(criterion, criterion.description.isEmpty ? old : criterion.description),
    );
  }
  if (c.removeCriterion) line('Aktivitätsabschluss', activityCriterionText(stored!, activities), 'wird entfernt');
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
  final form = _formular(await moodle.courseBadgeSettings(badge), badgeFormMarker, 'den Badge');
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
  return () async => _saved(await moodle.updateCourseBadge(badge, form.aktion, fields), badgeFormMarker, 'den Badge',
      const {'name', 'description', 'image', 'expirydategr', 'version', 'language', 'imagecaption'});
}

Future<Future<void> Function()> _prepareMessage(MoodleZugang moodle, CourseBadge badge, _Message m) async {
  final form = _formular(await moodle.courseBadgeMessage(badge), _messageMarker, 'die Benachrichtigung');
  final fields = [...form.felder];
  if (m.subject != null) setze(fields, 'messagesubject', m.subject!);
  if (m.html != null) setze(fields, 'message_editor[text]', m.html!);
  if (m.attachment != null) setze(fields, 'attachment', m.attachment! ? '1' : '0');
  if (m.notification != null) setze(fields, 'notification', m.notification!);
  setze(fields, 'submitbutton', 'Speichern');
  return () async => _saved(await moodle.updateCourseBadge(badge, form.aktion, fields), _messageMarker,
      'die Benachrichtigung', const {'messagesubject', 'message_editor', 'attachment', 'notification'});
}

Future<Future<void> Function()> _prepareCriterion(
    MoodleZugang moodle, CourseBadge badge, ActivityCriterion c, bool stored) async {
  final page = await moodle.courseBadgeCriterionForm(badge, stored: stored);
  final fields = activityCriterionFields(
      formularFelder(_form(page.text, activityCriterionMarker, 'das Kriterium Aktivitätsabschluss')), c);
  return () async {
    final response = await moodle.saveCourseBadgeCriterion(badge, fields, stored: stored);
    final target = moodle.umleitungsziel(response);
    if (target != null && target.path.endsWith('/badges/criteria.php')) return;
    badgeFormRefused(response, activityCriterionMarker, 'das Kriterium', const {'description', 'methodgr', 'agg'});
  };
}

Future<Future<void> Function()> _prepareRemoval(MoodleZugang moodle, CourseBadge badge) async {
  final sesskey = await moodle.sesskey();
  return () async {
    final response = await moodle.removeCourseBadgeCriterion(badge, sesskey);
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

Future<Rueckprobe> _readBack(MoodleZugang moodle, int course, int id, _Changes c) async {
  const image = 'Bild (wird nicht zurückgelesen)';
  // Only the picture: there is nothing to read back.
  if (c.image != null &&
      c.name == null &&
      c.description == null &&
      c.expiry == null &&
      c.message == null &&
      c.criterion == null &&
      !c.removeCriterion) {
    return const Rueckprobe.antwort(nichtGeprueft: [image]);
  }
  final s = await _read(moodle, course, id, wantsCriterion: false);
  final deviations = <String>[];
  if (c.name case final name? when nameNormal(s.settings.name) != nameNormal(name)) {
    deviations.add('Name: „${s.settings.name}“');
  }
  if (c.description case final d? when s.settings.description.replaceAll('\r\n', '\n') != d) {
    deviations.add('Beschreibung nicht wie verlangt');
  }
  if (c.expiry case final wanted?) {
    final page = await moodle.courseBadgeSettings(s.badge);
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
  if (c.criterion case final criterion?) {
    deviations.addAll(await activityCriterionDeviations(moodle, s.badge, criterion));
  }
  if (c.removeCriterion && s.hasCriterion) deviations.add('Kriterium Aktivitätsabschluss ist noch da');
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
  final changes = await _changesOf(arguments, workFolder);
  final activities = <int, KursAktivitaet>{};
  if (changes.criterion != null || changes.removeCriterion) {
    activities.addAll((await kursLesen(moodle, course)).nachCmid);
    final unknown = [
      for (final id in changes.criterion?.activities ?? const <int>[])
        if (!activities.containsKey(id)) id,
    ];
    if (unknown.isNotEmpty) throw MoodleFehler('Nicht in Kurs $course: cmid ${unknown.join(', ')}. Nichts geändert.');
  }

  /// Also refuses what the badge cannot take, before and after the approval.
  Future<_State> read() async {
    final s = await _read(moodle, course, badge, wantsCriterion: changes.criterion != null);
    if (changes.removeCriterion && !s.hasCriterion) {
      throw MoodleFehler('Badge „${s.badge.name}“ hat kein Kriterium Aktivitätsabschluss. Nichts geändert.');
    }
    if (changes.message?.attachment != null && !s.attachmentOffered) {
      throw MoodleFehler('Den Badge als Anhang zu senden, bietet diese Instanz nicht an. Nichts geändert.');
    }
    final missing = [
      for (final id in changes.criterion?.activities ?? const <int>[])
        if (!s.selectable.contains(id)) id,
    ];
    if (missing.isNotEmpty) {
      throw MoodleFehler('Ohne Abschlussverfolgung ist cmid ${missing.join(', ')} kein mögliches Kriterium. '
          'Nichts geändert.');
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
        if (changes.criterion case final c?)
          Schreibaktion('Kriterium Aktivitätsabschluss speichern',
              () => _prepareCriterion(moodle, s.badge, c, s.hasCriterion)),
        if (changes.removeCriterion)
          Schreibaktion('Kriterium Aktivitätsabschluss entfernen', () => _prepareRemoval(moodle, s.badge)),
      ],
      pruefen: (_) => _readBack(moodle, course, badge, changes),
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
    final badges = await moodle.readCourseBadges(course);
    before = {for (final b in badges) b.id};
    return badges.where((b) => b.id == badge).firstOrNull ??
        (throw MoodleFehler('Badge $badge ist kein Badge von Kurs $course. kursbadges_lesen nennt die Badges des '
            'Kurses.'));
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
            final response = await moodle.copyCourseBadge(b, sesskey);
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
        final badges = await moodle.readCourseBadges(course);
        final fresh = [for (final b in badges) if (!before.contains(b.id)) b];
        final found = copyId == null
            ? (fresh.length == 1 ? fresh.single : null)
            : fresh.where((b) => b.id == copyId).firstOrNull;
        copy = found;
        if (found == null) return const Rueckprobe(abweichungen: ['kein neuer Badge im Kurs']);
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
          ? 'Badge „${source.name}“ nicht kopiert.'
          : 'Badge „${source.name}“ kopiert: neuer Badge „${copy!.name}“ (ID ${copy!.id})'
              '${asPlanned ? ', ausgeschaltet, noch nie verliehen' : ', aber nicht wie erwartet'}.',
    ),
  );
  return result.text;
}
