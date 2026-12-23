// Tool kursbadge_anlegen (#585, ADR 0046): new course badges, switched off, one
// or many in one call with one approval.
//
// Moodle's form is badges/edit.php?courseid=<course>&action=new; the criterion
// "activity completion" is badges/criteria_settings.php?type=1 (both checked in
// the Moodle source, MOODLE_501_STABLE; not measured on an instance). The issuer
// fields of the form go back as the form brought them and are never read or
// shown. The badge image is uploaded to the draft area of the form and never
// read back.

import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'course_badge_pages.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';

/// The most badges of one call.
const maxBadgesPerCall = 50;

/// Moodle's limit for a badge image (form of MOODLE_501_STABLE).
const _maxImageBytes = 256 * 1024;

const _imageTypes = {'.png', '.jpg', '.jpeg', '.gif'};

const _units = {'minuten': 60, 'stunden': 3600, 'tage': 86400, 'wochen': 604800};

/// Singular and plural of [_units] for the approval.
const _unitNames = {
  'minuten': ('Minute', 'Minuten'),
  'stunden': ('Stunde', 'Stunden'),
  'tage': ('Tag', 'Tage'),
  'wochen': ('Woche', 'Wochen'),
};

typedef BadgeExpiry = ({String kind, DateTime? date, int? number, String? unit});

typedef ActivityCriterion = ({List<int> activities, bool all, DateTime? by, String description});

class _Badge {
  _Badge(this.name, this.description, this.imageName, this.image, this.extension, this.expiry, this.criterion);
  final String name;
  final String description;

  /// The file name the teacher sees; the upload uses a fixed one.
  final String imageName;
  final List<int> image;
  final String extension;
  final BadgeExpiry expiry;
  final ActivityCriterion? criterion;
}

/// The progress of one badge while it is written.
class _Progress {
  int? id;
}

// ---------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------

/// A date given as `JJJJ-MM-TT`.
DateTime badgeDate(Object? raw, String what) {
  final text = '${raw ?? ''}'.trim();
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  if (m != null) {
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    if (_isoDate(d) == text) return d;
  }
  throw MoodleFehler('$what: ein Datum in der Form JJJJ-MM-TT angeben.');
}

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Moodle takes a date as its midnight and refuses one that has passed.
DateTime _futureDate(Object? raw, String what) {
  final d = badgeDate(raw, what);
  if (!d.isAfter(DateTime.now())) throw MoodleFehler('$what: Das Datum muss in der Zukunft liegen.');
  return d;
}

Map<String, Object?> _object(Object? raw, String what) {
  if (raw is! Map) throw MoodleFehler('$what muss ein Objekt sein.');
  return raw.cast<String, Object?>();
}

BadgeExpiry badgeExpiryArgument(Object? raw, String what) {
  if (raw == null) return (kind: '0', date: null, number: null, unit: null);
  final o = _object(raw, '$what, ablauf');
  switch (o['art']) {
    case 'nie':
      return (kind: '0', date: null, number: null, unit: null);
    case 'fest':
      return (kind: '1', date: _futureDate(o['datum'], '$what, ablauf.datum'), number: null, unit: null);
    case 'relativ':
      final number = o['dauer'];
      final unit = o['einheit'] ?? 'tage';
      if (number is! num || number != number.toInt() || number < 1) {
        throw MoodleFehler('$what: ablauf.dauer ist eine ganze Zahl ab 1.');
      }
      if (!_units.containsKey(unit)) throw MoodleFehler('$what: ablauf.einheit ist ${_units.keys.join(', ')}.');
      return (kind: '2', date: null, number: number.toInt(), unit: '$unit');
  }
  throw MoodleFehler('$what: ablauf.art ist nie, fest (mit datum) oder relativ (mit dauer und einheit).');
}

ActivityCriterion? activityCriterionArgument(Object? raw, String what) {
  if (raw == null) return null;
  final o = _object(raw, '$what, aktivitaetsabschluss');
  final list = o['aktivitaeten'];
  if (list is! List || list.isEmpty || list.any((c) => c is! num || c != c.toInt() || c < 1)) {
    throw MoodleFehler('$what: aktivitaetsabschluss.aktivitaeten ist eine Liste von cmids (mindestens eine).');
  }
  final method = o['verknuepfung'] ?? 'alle';
  if (method != 'alle' && method != 'eines') throw MoodleFehler('$what: verknuepfung ist alle oder eines.');
  return (
    activities: {for (final c in list) (c as num).toInt()}.toList(),
    all: method == 'alle',
    by: o['frist'] == null ? null : badgeDate(o['frist'], '$what, aktivitaetsabschluss.frist'),
    description: '${o['beschreibung'] ?? ''}'.trim(),
  );
}

/// A badge image from the work folder: its file name, bytes and type.
typedef BadgeImage = ({String name, List<int> bytes, String extension});

Future<BadgeImage> badgeImageArgument(String given, String workFolder, String what) async {
  final file = File(imArbeitsordner(given, workFolder));
  if (!file.existsSync()) throw MoodleFehler('$what: Die Bilddatei $given gibt es nicht.');
  final extension = p.extension(file.path).toLowerCase();
  if (!_imageTypes.contains(extension)) {
    throw MoodleFehler('$what: bild ist eine Datei mit ${_imageTypes.join(', ')}.');
  }
  if (await file.length() > _maxImageBytes) {
    throw MoodleFehler('$what: Das Bild ist größer als 256 KB, mehr nimmt Moodle nicht.');
  }
  return (name: p.basename(file.path), bytes: await file.readAsBytes(), extension: extension);
}

/// The name of a badge, from the arguments.
String badgeNameArgument(Object? raw, String what) {
  final name = '${raw ?? ''}'.trim();
  if (name.isEmpty || name.length > 1333) throw MoodleFehler('$what: name fehlt oder ist zu lang.');
  return name;
}

/// The description of a badge, from the arguments. Moodle strips tags from it.
String badgeDescriptionArgument(Object? raw, String what) {
  final description = '${raw ?? ''}'.replaceAll('\r\n', '\n').trim();
  if (description.isEmpty) throw MoodleFehler('$what: beschreibung fehlt.');
  if (RegExp(r'<[A-Za-z/!]').hasMatch(description)) {
    throw MoodleFehler('$what: beschreibung ist reiner Text ohne HTML.');
  }
  return description;
}

Future<_Badge> _badgeOf(Map<String, Object?> raw, int index, String workFolder) async {
  final what = 'Badge ${index + 1}';
  final name = badgeNameArgument(raw['name'], what);
  final description = badgeDescriptionArgument(raw['beschreibung'], '$what „$name“');
  final given = '${raw['bild'] ?? ''}'.trim();
  if (given.isEmpty) throw MoodleFehler('$what „$name“: bild fehlt (Datei im Arbeitsordner).');
  final image = await badgeImageArgument(given, workFolder, '$what „$name“');
  return _Badge(name, description, image.name, image.bytes, image.extension,
      badgeExpiryArgument(raw['ablauf'], '$what „$name“'),
      activityCriterionArgument(raw['aktivitaetsabschluss'], '$what „$name“'));
}

// ---------------------------------------------------------------------------
// The forms
// ---------------------------------------------------------------------------

dom.Element? badgeFormWith(String html, String marker) => html_parser
    .parse(html)
    .querySelectorAll('form')
    .where((f) => f.querySelector('input[name="$marker"]') != null)
    .firstOrNull;

const badgeFormMarker = '_qf__core_badges_form_badge';
const activityCriterionMarker = '_qf__edit_criteria_form';

Future<Formular> _newBadgeForm(MoodleZugang moodle, int course) async {
  final page = await moodle.courseBadgeNewForm(course);
  final form = badgeFormWith(page.text, badgeFormMarker);
  final details = Seitenangaben.aus(page.text);
  final action = form?.attributes['action'];
  if (form == null || action == null || details.kurs != course) {
    throw MoodleFehler('Moodle zeigt für Kurs $course kein Formular für einen neuen Badge.');
  }
  return Formular(form, formularFelder(form), aktionsPfad(page, action), details, const {}, page);
}

/// A Moodle form answered without redirect: throws [FormularAbgelehnt] only if
/// the form came back with a field error (or a filter refused it), which proves
/// nothing was saved (E37, as in `absenden`). Only errors of fields the caller
/// set are quoted.
Never badgeFormRefused(Antwort response, String marker, String what, Set<String> fields) {
  final form = response.status == 200 ? badgeFormWith(response.text, marker) : null;
  final rows = [
    for (final row in form?.querySelectorAll('.fitem.has-danger') ?? const <dom.Element>[])
      (
        name: row.id.replaceFirst(RegExp(r'^f(item|group)_id_'), ''),
        text: row.querySelector('.invalid-feedback[id^="id_error_"]')?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '',
      ),
  ].where((r) => r.text.isNotEmpty).toList();
  if (response.status != 403 && rows.isEmpty) {
    throw MoodleFehler('Moodle antwortete beim Speichern ($what) mit HTTP ${response.status}. Der Schreibausgang ist unklar.');
  }
  final errors = <String>{};
  var other = false;
  for (final row in rows) {
    if (fields.contains(row.name)) {
      errors.add('${row.name}: ${row.text}');
    } else {
      other = true;
    }
  }
  throw FormularAbgelehnt([
    'Moodle hat $what nicht angenommen (HTTP ${response.status}).',
    ...errors,
    if (other) 'Fehler in weiteren Feldern, etwa den Angaben der Instanz.',
  ].join(' '));
}

void setExpiryFields(Felder fields, BadgeExpiry expiry) {
  setze(fields, 'expiry', expiry.kind);
  if (expiry.date case final d?) {
    setze(fields, 'expiredate[day]', '${d.day}');
    setze(fields, 'expiredate[month]', '${d.month}');
    setze(fields, 'expiredate[year]', '${d.year}');
  }
  if (expiry.number case final n?) {
    setze(fields, 'expireperiod[number]', '$n');
    setze(fields, 'expireperiod[timeunit]', '${_units[expiry.unit]}');
  }
}

/// The fields of the new-badge form with the values of [badge]; everything else,
/// the issuer included, stays as Moodle preset it.
Felder _badgeFields(Felder read, _Badge badge) {
  final fields = [...read];
  setze(fields, 'name', badge.name);
  setze(fields, 'description', badge.description);
  setExpiryFields(fields, badge.expiry);
  setze(fields, 'submitbutton', 'Badge anlegen');
  return fields;
}

Felder activityCriterionFields(Felder read, ActivityCriterion c) {
  // A stored criterion carries its own activities and dates: only the wanted
  // ones remain.
  final fields = [
    for (final f in read)
      if (!RegExp(r'^(module_\d+|bydate_\d+\[enabled\])$').hasMatch(f.key)) f,
  ];
  for (final cmid in c.activities) {
    setze(fields, 'module_$cmid', '$cmid');
    final prefix = 'bydate_$cmid';
    if (c.by case final d?) {
      setze(fields, '$prefix[day]', '${d.day}');
      setze(fields, '$prefix[month]', '${d.month}');
      setze(fields, '$prefix[year]', '${d.year}');
      setze(fields, '$prefix[enabled]', '1');
    }
  }
  setze(fields, 'agg', c.all ? '1' : '2');
  if (c.description.isNotEmpty) {
    setze(fields, 'description[text]', '<p>${_escaped(c.description)}</p>');
  }
  setze(fields, 'submitbutton', 'Speichern');
  return fields;
}

String _escaped(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

Future<void> _createBadge(MoodleZugang moodle, int course, Formular form, Felder fields, _Progress progress) async {
  final response = await moodle.createCourseBadge(course, form.aktion, fields);
  final target = moodle.umleitungsziel(response);
  if (target == null) {
    badgeFormRefused(response, badgeFormMarker, 'den Badge',
        const {'name', 'description', 'image', 'expirydategr', 'version', 'language', 'imagecaption'});
  }
  // Moodle goes on to the criteria page of the new badge, or its overview.
  final id = int.tryParse(target.queryParameters['id'] ?? '');
  if (!RegExp(r'/badges/(criteria|overview)\.php$').hasMatch(target.path) || id == null || id < 1) {
    throw MoodleFehler('Moodle leitet nach dem Anlegen unerwartet um. Der Schreibausgang ist unklar.');
  }
  progress.id = id;
}

Future<CourseBadge?> _courseBadge(MoodleZugang moodle, int course, int id) async =>
    (await moodle.readCourseBadges(course)).where((b) => b.id == id).firstOrNull;

/// Reads the criterion form of the new badge [id] and returns the sending of it.
Future<Future<void> Function()> _prepareCriterion(MoodleZugang moodle, int course, _Badge badge, _Progress progress) async {
  final c = badge.criterion!;
  final id = progress.id;
  final created = id == null ? null : await _courseBadge(moodle, course, id);
  if (created == null) throw MoodleFehler('Der neue Badge steht nicht in der Liste des Kurses.');
  final page = await moodle.courseBadgeCriterionForm(created);
  final form = badgeFormWith(page.text, activityCriterionMarker);
  if (form == null) {
    throw MoodleFehler('Moodle zeigt kein Formular für das Kriterium Aktivitätsabschluss. '
        'Ist die Abschlussverfolgung im Kurs eingeschaltet?');
  }
  final missing = [
    for (final cmid in c.activities)
      if (form.querySelector('input[type="checkbox"][name="module_$cmid"]') == null) cmid,
  ];
  if (missing.isNotEmpty) {
    throw MoodleFehler('Kriterium nicht gespeichert: Ohne Abschlussverfolgung ist cmid ${missing.join(', ')} kein '
        'mögliches Kriterium.');
  }
  final fields = activityCriterionFields(formularFelder(form), c);
  return () async {
    final response = await moodle.saveCourseBadgeCriterion(created, fields);
    final target = moodle.umleitungsziel(response);
    if (target != null && target.path.endsWith('/badges/criteria.php')) return;
    badgeFormRefused(response, activityCriterionMarker, 'das Kriterium', const {'description', 'methodgr', 'agg'});
  };
}

// ---------------------------------------------------------------------------
// Read-back
// ---------------------------------------------------------------------------

String _plain(String html) => (html_parser.parseFragment(html).text ?? '').trim();

bool _sameDate(String day, String month, String year, DateTime d) =>
    day == '${d.day}' && month == '${d.month}' && year == '${d.year}';

Future<List<String>> activityCriterionDeviations(MoodleZugang moodle, CourseBadge created, ActivityCriterion c) async {
  final page = await moodle.courseBadgeCriteria(created);
  if (!hasActivityCriterion(page.text)) return ['Kriterium fehlt'];
  final stored = await moodle.courseBadgeCriterionForm(created, stored: true);
  final form = badgeFormWith(stored.text, activityCriterionMarker);
  if (form == null) throw MoodleFehler('Das gespeicherte Kriterium ist nicht zu lesen.');
  final fields = formularFelder(form);
  final ticked = {
    for (final f in fields)
      if (RegExp(r'^module_(\d+)$').firstMatch(f.key) case final m? when f.value == m[1]) int.parse(m[1]!),
  };
  return [
    if (ticked.length != c.activities.length || !ticked.containsAll(c.activities))
      'Aktivitäten im Kriterium: ${ticked.join(', ')}',
    if (wertIn(fields, 'agg') != (c.all ? '1' : '2')) 'Verknüpfung nicht wie verlangt',
    for (final cmid in c.activities)
      if (!switch (c.by) {
        null => wertIn(fields, 'bydate_$cmid[enabled]') != '1',
        final d => wertIn(fields, 'bydate_$cmid[enabled]') == '1' &&
            _sameDate(wertIn(fields, 'bydate_$cmid[day]') ?? '', wertIn(fields, 'bydate_$cmid[month]') ?? '',
                wertIn(fields, 'bydate_$cmid[year]') ?? '', d),
      })
        'Frist bei cmid $cmid nicht wie verlangt',
    if (c.description.isNotEmpty && _plain(wertIn(fields, 'description[text]') ?? '') != c.description)
      'Beschreibung des Kriteriums nicht wie verlangt',
  ];
}

/// Whether the stored expiry [e] is what [wanted] asks for. Moodle shows a
/// duration in the largest unit that divides it (14 days are 2 weeks), so the
/// seconds are compared.
bool badgeExpiryMatches(BadgeExpiryFields? e, BadgeExpiry wanted) {
  if (e == null || e.kind != wanted.kind) return false;
  if (wanted.date case final d?) return _sameDate(e.day, e.month, e.year, d);
  if (wanted.number case final n?) {
    final number = int.tryParse(e.number) ?? 0, unit = int.tryParse(e.unit) ?? 0;
    return number > 0 && unit > 0 && number * unit == n * _units[wanted.unit]!;
  }
  return true;
}

Future<Rueckprobe> _readBack(
    MoodleZugang moodle, int course, _Badge badge, Set<int> before, _Progress progress) async {
  final badges = await moodle.readCourseBadges(course);
  // Without an answer to the write the badge may still be there.
  if (progress.id == null) {
    final fresh = [for (final b in badges) if (!before.contains(b.id) && b.name == nameNormal(badge.name)) b.id];
    if (fresh.length == 1) progress.id = fresh.single;
  }
  final created = badges.where((b) => b.id == progress.id).firstOrNull;
  if (created == null) return const Rueckprobe(abweichungen: ['nicht angelegt']);
  final page = await moodle.courseBadgeSettings(created);
  final BadgeSettings settings;
  try {
    settings = parseBadgeSettings(page.text);
  } on FormatException catch (e) {
    throw MoodleFehler('Badge ${created.id} ist nicht zu lesen: ${e.message}');
  }
  final expiryMatches = badgeExpiryMatches(parseBadgeExpiryFields(page.text), badge.expiry);
  final criterion = badge.criterion;
  return Rueckprobe(
    abweichungen: [
      if (nameNormal(settings.name) != nameNormal(badge.name)) 'Name: „${settings.name}“',
      if (!created.inactive) 'Badge ist nicht ausgeschaltet',
      if (settings.description.replaceAll('\r\n', '\n') != badge.description) 'Beschreibung nicht wie verlangt',
      if (!expiryMatches) 'Ablauf nicht wie verlangt',
      if (criterion != null) ...await activityCriterionDeviations(moodle, created, criterion),
    ],
    nichtGeprueft: const ['Bild (wird nicht zurückgelesen)'],
  );
}

// ---------------------------------------------------------------------------
// The call
// ---------------------------------------------------------------------------

String _approvalLine(_Badge b, Map<int, KursAktivitaet> activities) {
  final c = b.criterion;
  return [
    '„${b.name}“: ${b.description}',
    'Bild ${b.imageName}',
    badgeExpiryText(b.expiry),
    if (c == null) 'ohne Kriterium' else activityCriterionText(c, activities),
  ].join(' – ');
}

String badgeExpiryText(BadgeExpiry e) => switch (e.kind) {
      '1' => 'läuft ab am ${_isoDate(e.date!)}',
      '2' => 'läuft ${e.number} '
          '${e.number == 1 ? _unitNames[e.unit]!.$1 : _unitNames[e.unit]!.$2} nach der Verleihung ab',
      _ => 'läuft nie ab',
    };

/// The criterion in words; an activity the course no longer has keeps its
/// number.
String activityCriterionText(ActivityCriterion c, Map<int, KursAktivitaet> activities) =>
    'Abschluss ${c.all ? 'aller' : 'einer'} von: '
    '${c.activities.map((id) => activities[id] == null ? 'cmid $id' : '„${activities[id]!.name}“').join(', ')}'
    '${c.by == null ? '' : ' bis ${_isoDate(c.by!)}'}';

Schreibauftrag<Set<int>> _order(
    MoodleZugang moodle, int course, _Badge badge, _Progress progress, Formularziel target) {
  Set<int> before = const {};
  return Schreibauftrag<Set<int>>(
    ziel: target,
    name: const OhneNamenspruefung('Der Badge entsteht erst.'),
    lesen: () async => before = {for (final b in await moodle.readCourseBadges(course)) b.id},
    stand: (_) => {'badge': badge.name},
    zielstand: (_) => {'badge': '${badge.name}\n${badge.description}'},
    anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
    aktionen: (_) => [
      Schreibaktion('Badge „${badge.name}“ anlegen', () async {
        final form = await _newBadgeForm(moodle, course);
        final itemid = wertIn(form.felder, 'image');
        if (itemid == null) throw MoodleFehler('Im Formular fehlt das Feld für das Bild.');
        // A fixed name: Moodle only keeps the picture.
        await hochladen(moodle, form, itemid, '/', 'badge${badge.extension}', badge.image);
        final fields = _badgeFields(form.felder, badge);
        return () => _createBadge(moodle, course, form, fields, progress);
      }),
      if (badge.criterion != null)
        Schreibaktion('Kriterium Aktivitätsabschluss für „${badge.name}“ speichern',
            () => _prepareCriterion(moodle, course, badge, progress)),
    ],
    pruefen: (_) => _readBack(moodle, course, badge, before, progress),
    meldung: (_, asPlanned) => progress.id == null
        ? 'Badge „${badge.name}“ nicht angelegt.'
        : 'Badge „${badge.name}“ (ID ${progress.id}) angelegt, ausgeschaltet'
            '${asPlanned ? '' : ', aber nicht wie verlangt'}.',
  );
}

/// Creates the [badges] in the course [course] after one approval (only on the
/// level "alle"). Each badge is written and read back on its own; a refused one
/// does not stop the others, an unclear outcome does (E37).
Future<String> createCourseBadges(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required List<Map<String, Object?>> badges,
  required String workFolder,
}) async {
  if (course < 2) throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges legt die App nicht an.');
  if (badges.isEmpty || badges.length > maxBadgesPerCall) {
    throw MoodleFehler('badges: 1 bis $maxBadgesPerCall Badges je Aufruf.');
  }
  final wanted = [for (final (i, raw) in badges.indexed) await _badgeOf(raw, i, workFolder)];
  final target = Formularziel.kursbadges(course);
  final record = Schreibdatensatz(moodle, target);
  if (record.offen) return record.hinweis;

  // Both before asking: rights, switched-off badges and unknown activities.
  await moodle.readCourseBadges(course);
  await _newBadgeForm(moodle, course);
  final activities = <int, KursAktivitaet>{};
  if (wanted.any((b) => b.criterion != null)) {
    activities.addAll((await kursLesen(moodle, course)).nachCmid);
    final unknown = {
      for (final b in wanted)
        for (final id in b.criterion?.activities ?? const <int>[])
          if (!activities.containsKey(id)) id,
    };
    if (unknown.isNotEmpty) {
      throw MoodleFehler('Nicht in Kurs $course: cmid ${unknown.join(', ')}. Nichts angelegt.');
    }
  }
  final courseName = await kursBezeichnung(moodle, course);
  final approved = await freigaben.anfragen(FreigabeAnfrage(
    titel: wanted.length == 1 ? 'Kursbadge anlegen?' : '${wanted.length} Kursbadges anlegen?',
    punkte: [
      courseName,
      'Neue Badges sind ausgeschaltet. Die Angaben zur ausstellenden Stelle kommen aus den Vorgaben der Instanz.',
      for (final b in wanted) _approvalLine(b, activities),
    ],
    vergleich: const [],
    knopf: 'Anlegen',
    ohneEntscheidung: 'wird nichts angelegt',
    ab: Bestaetigungen.alle,
  ));
  if (!approved) return nichtAusgefuehrt;

  final blocks = <String>[];
  var verified = 0;
  String? stopped;
  for (final (i, badge) in wanted.indexed) {
    final head = 'Badge ${i + 1} von ${wanted.length} „${badge.name}“';
    if (stopped != null) {
      blocks.add('$head: nicht versucht.');
      continue;
    }
    final progress = _Progress();
    String id() => progress.id == null ? '' : ' (ID ${progress.id})';
    try {
      final result = await schreibvorgangNachFreigabe<Set<int>>(
        moodle,
        _order(moodle, course, badge, progress, target),
        freigegeben: {'badge': badge.name},
      );
      if (result.verified) verified++;
      blocks.add('$head${id()}:\n${result.text}');
      if (result.sperrhinweis != null || result.aktionen.contains(Aktionsstatus.unklar)) {
        stopped = 'Nach einem unklaren Ausgang legt die App nichts weiter an.';
      }
    } on MoodleFehler catch (e) {
      final report = e is SchreibfehlerMitBericht ? '\n${(e as SchreibfehlerMitBericht).bericht.text}' : '';
      blocks.add('$head${id()}: ${progress.id == null ? 'nicht angelegt' : 'angelegt, aber nicht fertig'}. '
          'verified: false. ${e.meldung}$report');
      if (e is SitzungAbgelaufen || e is SsoSitzungAbgelaufen || e is SchutzPruefung) {
        stopped = 'Ohne gültige Sitzung legt die App nichts weiter an.';
      }
    } catch (e) {
      blocks.add('$head${id()}: unerwarteter Fehler (${e.runtimeType}). verified: false.');
      stopped = 'Nach einem unerwarteten Fehler legt die App nichts weiter an.';
    }
  }
  return [
    '$courseName: ${wanted.length} ${wanted.length == 1 ? 'Badge' : 'Badges'} verlangt, $verified davon verified.',
    ...blocks,
    ?stopped,
  ].join('\n');
}
