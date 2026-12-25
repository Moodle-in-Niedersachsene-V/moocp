// Tool kursbadge_anlegen (#585, ADR 0048): new course badges, switched off, one
// or many in one call with one approval.
//
// Moodle's form is badges/edit.php?courseid=<course>&action=new (checked in the
// Moodle source, MOODLE_501_STABLE; not measured on an instance); the criteria
// are in course_badge_criteria.dart. The issuer
// fields of the form go back as the form brought them and are never read or
// shown. The badge image is uploaded to the draft area of the form and never
// read back.

import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'course_badge_criteria.dart';
import 'course_badge_pages.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'course_badge_client.dart';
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

class _Badge {
  _Badge(this.name, this.description, this.imageName, this.image, this.extension, this.expiry, this.criteria);
  final String name;
  final String description;

  /// The file name the teacher sees; the upload uses a fixed one.
  final String imageName;
  final List<int> image;
  final String extension;
  final BadgeExpiry expiry;
  final CriteriaArguments criteria;
}

/// The progress of one badge while it is written.
class _Progress {
  int? id;

  /// Moodle named the new badge, but the overview does not show it: a filter
  /// saved in Moodle may hide it.
  bool notListed = false;

  /// The criteria as their forms took them.
  final criteria = <CriterionSpec>[];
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

Future<_Badge> _badgeOf(Map<String, Object?> raw, int index, int course, String workFolder) async {
  final what = 'Badge ${index + 1}';
  final name = badgeNameArgument(raw['name'], what);
  final description = badgeDescriptionArgument(raw['beschreibung'], '$what „$name“');
  final given = '${raw['bild'] ?? ''}'.trim();
  if (given.isEmpty) throw MoodleFehler('$what „$name“: bild fehlt (Datei im Arbeitsordner).');
  final image = await badgeImageArgument(given, workFolder, '$what „$name“');
  final criteria = criteriaArguments(raw, '$what „$name“', course: course, date: badgeDate);
  if (criteria.overallAll != null && criteria.criteria.length < 2) {
    throw MoodleFehler('$what „$name“: gesamt_verknuepfung braucht mindestens zwei Kriterien.');
  }
  return _Badge(name, description, image.name, image.bytes, image.extension,
      badgeExpiryArgument(raw['ablauf'], '$what „$name“'), criteria);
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

Future<Formular> _newBadgeForm(MoodleZugang moodle, int course) async {
  final page = await CourseBadgeClient(moodle).newForm(course);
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

Future<void> _createBadge(MoodleZugang moodle, int course, Formular form, Felder fields, _Progress progress) async {
  final response = await CourseBadgeClient(moodle).create(course, form.aktion, fields);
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

Future<CourseBadge?> _courseBadge(MoodleZugang moodle, int course, int? id) async =>
    (await CourseBadgeClient(moodle).readBadges(course)).where((b) => b.id == id).firstOrNull;

/// Reads the form of [criterion] of the new badge and returns the sending of it.
Future<Future<void> Function()> _prepareCriterion(MoodleZugang moodle, int course, CriterionSpec criterion,
    _Progress progress) async {
  final id = progress.id;
  final badges = await CourseBadgeClient(moodle).readBadges(course);
  final created = badges.where((b) => b.id == id).firstOrNull;
  if (created == null) throw MoodleFehler(_notListed);
  final page = await CourseBadgeClient(moodle).criterionForm(created, criterion.type);
  final form = criterionForm(page.text, criterion.type);
  final CriterionSpec bound;
  try {
    bound = criterion.bind(form);
  } on MoodleFehler catch (e) {
    throw MoodleFehler('Kriterium nicht gespeichert: ${e.meldung}');
  }
  progress.criteria.add(bound);
  return sendCriterion(moodle, created, bound.type, bound.fields(formularFelder(form)),
      stored: false,
      others: badges,
      refused: (r) => badgeFormRefused(r, criterionFormMarker, 'das Kriterium', criterionFields));
}

const _notListed = 'Der neue Badge steht nicht in der Übersicht des Kurses (möglicherweise ist in Moodle ein '
    'Filter auf der Badge-Liste aktiv).';

const criterionFields = {'description', 'methodgr', 'agg', 'badge_badges'};

// ---------------------------------------------------------------------------
// Read-back
// ---------------------------------------------------------------------------

bool _sameDate(String day, String month, String year, DateTime d) =>
    day == '${d.day}' && month == '${d.month}' && year == '${d.year}';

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
  final badges = await CourseBadgeClient(moodle).readBadges(course);
  // Without an answer to the write the badge may still be there.
  if (progress.id == null) {
    final fresh = [for (final b in badges) if (!before.contains(b.id) && b.name == nameNormal(badge.name)) b.id];
    if (fresh.length == 1) progress.id = fresh.single;
  }
  final created = badges.where((b) => b.id == progress.id).firstOrNull;
  if (created == null) {
    if (progress.id == null) return const Rueckprobe(abweichungen: ['nicht angelegt']);
    progress.notListed = true;
    return const Rueckprobe(abweichungen: ['in der Übersicht nicht auffindbar']);
  }
  final page = await CourseBadgeClient(moodle).settings(created);
  final BadgeSettings settings;
  try {
    settings = parseBadgeSettings(page.text);
  } on FormatException catch (e) {
    throw MoodleFehler('Badge ${created.id} ist nicht zu lesen: ${e.message}');
  }
  final expiryMatches = badgeExpiryMatches(parseBadgeExpiryFields(page.text), badge.expiry);
  // A criterion that was never sent counts as missing, with the names given.
  final sent = {for (final c in progress.criteria) c.type: c};
  final criteria = [for (final c in badge.criteria.criteria) sent[c.type] ?? c];
  return Rueckprobe(
    abweichungen: [
      if (nameNormal(settings.name) != nameNormal(badge.name)) 'Name: „${settings.name}“',
      if (!created.inactive) 'Badge ist nicht ausgeschaltet',
      if (settings.description.replaceAll('\r\n', '\n') != badge.description) 'Beschreibung nicht wie verlangt',
      if (!expiryMatches) 'Ablauf nicht wie verlangt',
      ...await criteriaDeviations(moodle, created, criteria, badge.criteria.overallAll),
    ],
    nichtGeprueft: const ['Bild (wird nicht zurückgelesen)'],
  );
}

// ---------------------------------------------------------------------------
// The call
// ---------------------------------------------------------------------------

String _approvalLine(_Badge b, CriterionNames names) {
  final criteria = b.criteria.criteria;
  return [
    '„${b.name}“: ${b.description}',
    'Bild ${b.imageName}',
    badgeExpiryText(b.expiry),
    if (criteria.isEmpty) 'ohne Kriterium',
    for (final c in criteria) '${c.label}: ${c.words(names)}',
    if (b.criteria.overallAll case final all?) 'Gesamt-Verknüpfung: ${overallWords(all)}',
  ].join(' – ');
}

String badgeExpiryText(BadgeExpiry e) => switch (e.kind) {
      '1' => 'läuft ab am ${_isoDate(e.date!)}',
      '2' => 'läuft ${e.number} '
          '${e.number == 1 ? _unitNames[e.unit]!.$1 : _unitNames[e.unit]!.$2} nach der Verleihung ab',
      _ => 'läuft nie ab',
    };

Schreibauftrag<Set<int>> _order(
    MoodleZugang moodle, int course, _Badge badge, _Progress progress, Formularziel target) {
  Set<int> before = const {};
  return Schreibauftrag<Set<int>>(
    ziel: target,
    name: const OhneNamenspruefung('Der Badge entsteht erst.'),
    lesen: () async => before = {for (final b in await CourseBadgeClient(moodle).readBadges(course)) b.id},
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
      for (final c in badge.criteria.criteria)
        Schreibaktion('Kriterium ${c.label} für „${badge.name}“ speichern',
            () => _prepareCriterion(moodle, course, c, progress)),
      if (badge.criteria.overallAll case final all?)
        Schreibaktion('Gesamt-Verknüpfung für „${badge.name}“ setzen', () async {
          final created = await _courseBadge(moodle, course, progress.id);
          if (created == null) throw MoodleFehler(_notListed);
          return prepareOverall(moodle, created, all);
        }),
    ],
    pruefen: (_) => _readBack(moodle, course, badge, before, progress),
    meldung: (_, asPlanned) => progress.id == null
        ? 'Badge „${badge.name}“ nicht angelegt.'
        : progress.notListed
        ? 'Badge „${badge.name}“ angelegt (ID ${progress.id}), aber in der Übersicht nicht auffindbar '
            '(möglicherweise ist in Moodle ein Filter auf der Badge-Liste aktiv). Nicht erneut anlegen.'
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
  final wanted = [for (final (i, raw) in badges.indexed) await _badgeOf(raw, i, course, workFolder)];
  final target = Formularziel.kursbadges(course);
  final record = Schreibdatensatz(moodle, target);
  if (record.offen) return record.hinweis;

  // All before asking: rights, switched-off badges, unknown activities and
  // other badges that are not switched-on badges of this course.
  final existing = await CourseBadgeClient(moodle).readBadges(course);
  await _newBadgeForm(moodle, course);
  final all = [for (final b in wanted) ...b.criteria.criteria];
  checkOtherBadges(all, existing);
  final activities = <int, KursAktivitaet>{};
  if (all.any((c) => c is ActivityCriterion)) {
    activities.addAll((await kursLesen(moodle, course)).nachCmid);
    final unknown = {
      for (final c in all.whereType<ActivityCriterion>())
        for (final id in c.activities)
          if (!activities.containsKey(id)) id,
    };
    if (unknown.isNotEmpty) {
      throw MoodleFehler('Nicht in Kurs $course: cmid ${unknown.join(', ')}. Nichts angelegt.');
    }
  }
  final CriterionNames names = (activities: activities, badges: {for (final b in existing) b.id: b.name}, roles: {});
  final courseName = await kursBezeichnung(moodle, course);
  final approved = await freigaben.anfragen(FreigabeAnfrage(
    testziel: Testziel(kurse: [course]),
    titel: wanted.length == 1 ? 'Kursbadge anlegen?' : '${wanted.length} Kursbadges anlegen?',
    punkte: [
      courseName,
      'Neue Badges sind ausgeschaltet. Die Angaben zur ausstellenden Stelle kommen aus den Vorgaben der Instanz.',
      for (final b in wanted) _approvalLine(b, names),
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
      } else if (progress.notListed) {
        stopped = 'Solange die Übersicht neue Badges nicht zeigt, legt die App nichts weiter an.';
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
