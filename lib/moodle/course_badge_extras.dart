// Tool kursbadge_extras_aendern and the extras part of kursbadges_lesen (#588,
// ADR 0048): the endorsement, the alignments and the related badges of a course
// badge.
//
// Pages badges/endorsement.php, alignment.php, alignment_action.php, related.php
// and related_action.php (checked in the Moodle source, MOODLE_405_STABLE and
// MOODLE_501_STABLE; not measured on an instance). Moodle shows them for editing
// only while the badge is neither switched on nor locked, but its action links
// do not check that, so the app does. Moodle has no way to remove an
// endorsement: it can be added and changed.
//
// Related badges are only ever badges of the same course: their numbers come
// from the badge overview of that course (CourseBadge).

import 'dart:io';

import 'package:html/dom.dart' as dom;

import '../freigabe.dart';
import 'course_badge_create.dart';
import 'course_badge_pages.dart';
import 'formular.dart';
import 'kurs.dart';
import 'course_badge_client.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

typedef _Alignment = ({int id, BadgeAlignment value});

/// The extras of one badge as Moodle shows them now.
typedef BadgeExtras = ({
  BadgeEndorsement? endorsement,
  bool editable,
  List<_Alignment> alignments,
  List<RelatedBadge> related,
});

T _parsed<T>(T Function() parse, int badge) {
  try {
    return parse();
  } on FormatException catch (e) {
    throw MoodleFehler('Badge $badge ist nicht zu lesen: ${e.message}');
  }
}

/// Reads the three extras of [b] (one request each, plus one per alignment).
Future<BadgeExtras> readBadgeExtras(MoodleZugang moodle, CourseBadge b) async {
  final client = CourseBadgeClient(moodle);
  final endorsementPage = await client.endorsement(b);
  final endorsement = _parsed(() => parseBadgeEndorsement(endorsementPage.text), b.id);
  final list = await client.alignments(b);
  final alignments = <_Alignment>[];
  for (final id in parseBadgeAlignmentIds(list.text, badge: b.id)) {
    final page = await client.alignmentForm(b, alignment: id);
    alignments.add((id: id, value: _parsed(() => parseBadgeAlignment(page.text), b.id)));
  }
  final related = await client.related(b);
  return (
    endorsement: endorsement.endorsement,
    editable: endorsement.editable,
    alignments: alignments,
    related: parseRelatedBadges(related.text, badge: b.id),
  );
}

String _indent(String text) => text.split('\n').join('\n      ');

String _endorsementText(BadgeEndorsement e) => [
      'Name: ${e.name}',
      'E-Mail: ${e.email}',
      'Adresse: ${e.url}',
      'Datum: ${e.date}',
      'Nachweis-Adresse: ${e.claimUrl}',
      if (e.comment.isNotEmpty) 'Kommentar: ${_indent(e.comment)}',
    ].join('\n    ');

String _alignmentText(BadgeAlignment a) => [
      'Adresse: ${a.url}',
      if (a.framework.isNotEmpty) 'Rahmen: ${a.framework}',
      if (a.code.isNotEmpty) 'Zielcode: ${a.code}',
      if (a.description.isNotEmpty) 'Beschreibung: ${_indent(a.description)}',
    ].join('\n    ');

/// The extras for the detail of `kursbadges_lesen`. Related badges that are not
/// badges of the course (site badges added in Moodle) are marked.
List<String> badgeExtraLines(BadgeExtras x, {required Set<int> courseBadgeIds}) => [
      x.endorsement == null ? 'Empfehlung: keine' : 'Empfehlung:\n    ${_endorsementText(x.endorsement!)}',
      'Ausrichtungen:${x.alignments.isEmpty ? ' keine' : ''}',
      for (final a in x.alignments) '  ID ${a.id} „${a.value.name}“\n    ${_alignmentText(a.value)}',
      'Verwandte Badges:${x.related.isEmpty ? ' keine' : ''}',
      for (final r in x.related)
        '  ID ${r.id} „${r.name}“${courseBadgeIds.contains(r.id) ? '' : ' (nicht aus diesem Kurs)'}',
    ];

// ---------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------

/// The named parts of an endorsement; null keeps what is stored.
typedef _EndorsementChange = ({
  String? name,
  String? email,
  String? url,
  String? date,
  String? claimUrl,
  String? comment,
});

enum _Kind { add, change, remove }

typedef _AlignmentChange = ({
  _Kind kind,
  int? id,
  String? currentName,
  String? name,
  String? url,
  String? framework,
  String? code,
  String? description,
});

typedef _Removal = ({int badge, String name});

typedef _Changes = ({
  _EndorsementChange? endorsement,
  List<_AlignmentChange> alignments,
  List<int> add,
  List<_Removal> remove,
});

Map<String, Object?> _object(Object? raw, String what) {
  if (raw is! Map) throw MoodleFehler('$what muss ein Objekt sein.');
  return raw.cast<String, Object?>();
}

List<Object?> _list(Object? raw, String what) {
  if (raw == null) return const [];
  if (raw is! List) throw MoodleFehler('$what muss eine Liste sein.');
  return raw;
}

int _number(Object? raw, String what) {
  if (raw is! num || raw != raw.toInt() || raw < 1) throw MoodleFehler('$what muss eine Nummer ab 1 sein.');
  return raw.toInt();
}

/// A text of a form of Moodle, which strips tags.
String? _text(Map<String, Object?> o, String key, String what, {int? max}) {
  if (!o.containsKey(key) || o[key] == null) return null;
  final value = '${o[key]}'.replaceAll('\r\n', '\n').trim();
  if (RegExp(r'<[A-Za-z/!]').hasMatch(value)) throw MoodleFehler('$what: $key ist reiner Text ohne HTML.');
  if (max != null && value.length > max) throw MoodleFehler('$what: $key ist länger als $max Zeichen.');
  return value;
}

void _webAddress(String? value, String key, String what) {
  if (value != null && !RegExp(r'^https?://\S+$').hasMatch(value)) {
    throw MoodleFehler('$what: $key ist eine Adresse, die mit http:// oder https:// beginnt.');
  }
}

_EndorsementChange? _endorsementChange(Object? raw) {
  if (raw == null) return null;
  const what = 'empfehlung';
  final o = _object(raw, what);
  final change = (
    name: _text(o, 'name', what),
    email: _text(o, 'email', what),
    url: _text(o, 'url', what),
    date: _text(o, 'datum', what),
    claimUrl: _text(o, 'nachweis_url', what),
    comment: _text(o, 'kommentar', what),
  );
  if ([change.name, change.email, change.url, change.date, change.claimUrl].contains('')) {
    throw MoodleFehler('Moodle kann eine Empfehlung nicht entfernen; name, email, url, datum und nachweis_url '
        'sind Pflichtfelder und lassen sich nicht leeren. Nur kommentar kann leer sein.');
  }
  if (change == (name: null, email: null, url: null, date: null, claimUrl: null, comment: null)) return null;
  _webAddress(change.url, 'url', what);
  _webAddress(change.claimUrl, 'nachweis_url', what);
  if (change.email != null && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(change.email!)) {
    throw MoodleFehler('empfehlung: email ist keine E-Mail-Adresse.');
  }
  if (change.date != null) badgeDate(change.date, 'empfehlung, datum');
  return change;
}

_AlignmentChange _alignmentChange(Object? raw, int index) {
  final what = 'Ausrichtung ${index + 1}';
  final o = _object(raw, what);
  final kind = switch (o['aktion']) {
    'hinzufuegen' => _Kind.add,
    'aendern' => _Kind.change,
    'entfernen' => _Kind.remove,
    _ => throw MoodleFehler('$what: aktion ist hinzufuegen, aendern oder entfernen.'),
  };
  final change = (
    kind: kind,
    id: kind == _Kind.add ? null : _number(o['id'], '$what, id'),
    currentName: _text(o, 'bisheriger_name', what),
    name: _text(o, 'name', what, max: 255),
    url: _text(o, 'url', what, max: 255),
    framework: _text(o, 'rahmen', what, max: 255),
    code: _text(o, 'code', what, max: 255),
    description: _text(o, 'beschreibung', what),
  );
  final named = [change.name, change.url, change.framework, change.code, change.description].any((v) => v != null);
  if (kind != _Kind.add && (change.currentName ?? '').isEmpty) {
    throw MoodleFehler('$what: bisheriger_name fehlt (der Name, wie ihn kursbadges_lesen jetzt nennt).');
  }
  if (kind == _Kind.add && ((change.name ?? '').isEmpty || (change.url ?? '').isEmpty)) {
    throw MoodleFehler('$what: name und url sind Pflicht.');
  }
  if (kind == _Kind.change && !named) throw MoodleFehler('$what: Es ist nichts zum Ändern genannt.');
  if (kind == _Kind.change && (change.name == '' || change.url == '')) {
    throw MoodleFehler('$what: name und url lassen sich nicht leeren.');
  }
  if (kind == _Kind.remove && named) throw MoodleFehler('$what: Beim Entfernen keine neuen Werte angeben.');
  if (kind != _Kind.remove) _webAddress(change.url, 'url', what);
  return change;
}

_Changes _changesOf(Map<String, Object?> args) {
  final alignments = [
    for (final (i, raw) in _list(args['ausrichtungen'], 'ausrichtungen').indexed) _alignmentChange(raw, i),
  ];
  final ids = [for (final a in alignments) ?a.id];
  if (ids.length != ids.toSet().length) throw MoodleFehler('Dieselbe Ausrichtung ist mehrfach genannt.');
  final add = {
    for (final raw in _list(args['verwandte_hinzufuegen'], 'verwandte_hinzufuegen'))
      _number(raw, 'verwandte_hinzufuegen'),
  };
  final remove = [
    for (final raw in _list(args['verwandte_entfernen'], 'verwandte_entfernen'))
      (
        badge: _number(_object(raw, 'verwandte_entfernen')['badge'], 'verwandte_entfernen, badge'),
        name: '${_object(raw, 'verwandte_entfernen')['name'] ?? ''}',
      ),
  ];
  if (remove.map((r) => r.badge).toSet().length != remove.length || remove.any((r) => add.contains(r.badge))) {
    throw MoodleFehler('Ein verwandter Badge ist mehrfach genannt.');
  }
  final changes = (
    endorsement: _endorsementChange(args['empfehlung']),
    alignments: alignments,
    add: [...add],
    remove: remove,
  );
  if (changes.endorsement == null && alignments.isEmpty && add.isEmpty && remove.isEmpty) {
    throw MoodleFehler('Es ist nichts zum Ändern genannt (empfehlung, ausrichtungen, verwandte_hinzufuegen '
        'oder verwandte_entfernen).');
  }
  return changes;
}

// ---------------------------------------------------------------------------
// The planned state
// ---------------------------------------------------------------------------

/// The badge, the badges of its course and its extras, read together.
typedef _State = ({CourseBadge badge, Map<int, CourseBadge> course, BadgeExtras extras});

/// The endorsement after [change] on [stored]; a new one needs every value
/// Moodle requires.
BadgeEndorsement _merged(BadgeEndorsement? stored, _EndorsementChange change) {
  if (stored == null) {
    final missing = [
      for (final (key, value) in [
        ('name', change.name),
        ('email', change.email),
        ('url', change.url),
        ('datum', change.date),
        ('nachweis_url', change.claimUrl),
      ])
        if (value == null) key,
    ];
    if (missing.isNotEmpty) {
      throw MoodleFehler('Der Badge hat noch keine Empfehlung. Für eine neue fehlen: ${missing.join(', ')}. '
          'Alle Werte nennt die Lehrkraft.');
    }
  }
  return (
    name: change.name ?? stored!.name,
    email: change.email ?? stored!.email,
    url: change.url ?? stored!.url,
    date: change.date ?? stored!.date,
    claimUrl: change.claimUrl ?? stored!.claimUrl,
    comment: change.comment ?? stored?.comment ?? '',
  );
}

BadgeAlignment _changed(BadgeAlignment? stored, _AlignmentChange c) => (
      name: c.name ?? stored?.name ?? '',
      url: c.url ?? stored?.url ?? '',
      framework: c.framework ?? stored?.framework ?? '',
      code: c.code ?? stored?.code ?? '',
      description: c.description ?? stored?.description ?? '',
    );

/// The stored alignment [c] names, checked against its current name.
_Alignment _named(BadgeExtras x, _AlignmentChange c, int badge) {
  final found = x.alignments.where((a) => a.id == c.id).firstOrNull;
  if (found == null) throw MoodleFehler('Badge $badge hat keine Ausrichtung mit der Nummer ${c.id}.');
  nameBestaetigen(c.currentName!, found.value.name, 'Ausrichtung ${c.id}');
  return found;
}

/// What can be compared and recorded of extras: without the numbers of
/// alignments, which Moodle gives only when it saves.
Map<String, String> _comparable(BadgeEndorsement? e, Iterable<BadgeAlignment> alignments, Iterable<int> related) => {
      'empfehlung': e == null ? '' : _endorsementText(e),
      'ausrichtungen': ([for (final a in alignments) '${a.name}\n${_alignmentText(a)}']..sort()).join('\n'),
      'verwandte': ([...related]..sort()).join(', '),
    };

Map<String, String> _comparableOf(BadgeExtras x) =>
    _comparable(x.endorsement, [for (final a in x.alignments) a.value], [for (final r in x.related) r.id]);

Map<String, String> _expected(_State s, _Changes c) {
  final x = s.extras;
  final removed = {for (final a in c.alignments) if (a.kind == _Kind.remove) a.id};
  final changed = {for (final a in c.alignments) if (a.kind == _Kind.change) a.id: a};
  return _comparable(
    c.endorsement == null ? x.endorsement : _merged(x.endorsement, c.endorsement!),
    [
      for (final a in x.alignments)
        if (!removed.contains(a.id)) changed[a.id] == null ? a.value : _changed(a.value, changed[a.id]!),
      for (final a in c.alignments)
        if (a.kind == _Kind.add) _changed(null, a),
    ],
    {
      for (final r in x.related)
        if (!c.remove.any((o) => o.badge == r.id)) r.id,
      ...c.add,
    },
  );
}

/// Refuses what cannot be done before anything is asked.
void _check(_State s, _Changes c) {
  final badge = s.badge.id;
  if (c.endorsement != null) _merged(s.extras.endorsement, c.endorsement!);
  for (final a in c.alignments) {
    if (a.kind != _Kind.add) _named(s.extras, a, badge);
  }
  CourseBadge other(int id) {
    if (id == badge) throw MoodleFehler('Ein Badge ist nicht mit sich selbst verwandt.');
    final found = s.course[id];
    if (found == null) {
      throw MoodleFehler('Badge $id ist kein Badge von Kurs ${s.badge.course}. Verwandte Badges gibt es in moocp '
          'nur zwischen Badges desselben Kurses.');
    }
    return found;
  }

  final related = {for (final r in s.extras.related) r.id};
  for (final id in c.add) {
    final found = other(id);
    if (related.contains(id)) throw MoodleFehler('„${found.name}“ (ID $id) ist schon als verwandt eingetragen.');
  }
  for (final r in c.remove) {
    final found = other(r.badge);
    nameBestaetigen(r.name, found.name, 'Verwandter Badge ${r.badge}');
    if (!related.contains(r.badge)) {
      throw MoodleFehler('„${found.name}“ (ID ${r.badge}) ist bei Badge $badge nicht als verwandt eingetragen.');
    }
  }
}

// ---------------------------------------------------------------------------
// Writing
// ---------------------------------------------------------------------------

/// The form of the page that carries one of the class markers of 4.5 and 5.x.
({dom.Element form, String marker}) _form(Antwort page, List<String> markers, String what) {
  for (final marker in markers) {
    if (badgeFormWith(page.text, marker) case final form?) return (form: form, marker: marker);
  }
  throw MoodleFehler('Moodle zeigt kein Formular für $what.');
}

const _endorsementMarkers = ['_qf__core_badges_form_endorsement', '_qf__endorsement_form'];
const _alignmentMarkers = ['_qf__core_badges_form_alignment', '_qf__alignment_form'];
const _relatedMarkers = ['_qf__core_badges_form_related', '_qf__edit_relatedbadge_form'];

/// Moodle redirects back to [script] once saved.
void _redirected(MoodleZugang moodle, Antwort response, String script, String marker, String what,
    Set<String> fields) {
  final target = moodle.umleitungsziel(response);
  if (target != null && target.path.endsWith(script)) return;
  badgeFormRefused(response, marker, what, fields);
}

Schreibaktion _endorsementAction(MoodleZugang moodle, CourseBadge badge, BadgeEndorsement? stored, BadgeEndorsement e) =>
    Schreibaktion('Empfehlung speichern', () async {
      final page = await CourseBadgeClient(moodle).endorsement(badge);
      final (:form, :marker) = _form(page, _endorsementMarkers, 'die Empfehlung');
      final fields = formularFelder(form);
      setze(fields, 'issuername', e.name);
      setze(fields, 'issueremail', e.email);
      setze(fields, 'issuerurl', e.url);
      setze(fields, 'claimid', e.claimUrl);
      setze(fields, 'claimcomment', e.comment);
      final date = badgeDate(e.date, 'empfehlung, datum');
      setze(fields, 'dateissued[day]', '${date.day}');
      setze(fields, 'dateissued[month]', '${date.month}');
      setze(fields, 'dateissued[year]', '${date.year}');
      // A new endorsement: noon, so that the day stays the day in any time zone
      // of the server. A stored time is kept.
      if (stored == null) {
        setze(fields, 'dateissued[hour]', '12');
        setze(fields, 'dateissued[minute]', '0');
      }
      setze(fields, 'submitbutton', 'Speichern');
      return () async {
        // Moodle shows the form again after saving.
        final response = await CourseBadgeClient(moodle).saveEndorsement(badge, fields);
        final shown = response.status == HttpStatus.ok ? badgeFormWith(response.text, marker) : null;
        if (shown != null && shown.querySelector('.has-danger') == null) return;
        badgeFormRefused(response, marker, 'die Empfehlung',
            const {'issuername', 'issueremail', 'issuerurl', 'dateissued', 'claimid', 'claimcomment'});
      };
    });

Schreibaktion _saveAlignmentAction(MoodleZugang moodle, CourseBadge badge, BadgeAlignment a, {int? id}) =>
    Schreibaktion('Ausrichtung „${a.name}“ ${id == null ? 'hinzufügen' : 'ändern'}', () async {
      final page = await CourseBadgeClient(moodle).alignmentForm(badge, alignment: id);
      final (:form, :marker) = _form(page, _alignmentMarkers, 'die Ausrichtung');
      final fields = formularFelder(form);
      setze(fields, 'targetname', a.name);
      setze(fields, 'targeturl', a.url);
      setze(fields, 'targetframework', a.framework);
      setze(fields, 'targetcode', a.code);
      setze(fields, 'targetdescription', a.description);
      setze(fields, 'submitbutton', 'Speichern');
      return () async => _redirected(
          moodle,
          await CourseBadgeClient(moodle).saveAlignment(badge, fields, alignment: id),
          '/badges/alignment.php',
          marker,
          'die Ausrichtung',
          const {'targetname', 'targeturl', 'targetframework', 'targetcode', 'targetdescription'});
    });

/// Sends one of the links that remove an entry; Moodle redirects back to
/// [script].
Schreibaktion _removeAction(MoodleZugang moodle, String description, String script, Future<Antwort> Function() send) =>
    Schreibaktion(description, () async {
      // Before sending: a failure here has not reached the action.
      await moodle.sesskey();
      return () async {
        final response = await send();
        if (moodle.umleitungsziel(response)?.path.endsWith(script) ?? false) return;
        if (response.status == 403) throw FormularAbgelehnt('Moodle hat das Entfernen nicht erlaubt (HTTP 403).');
        throw MoodleFehler('Moodle antwortete beim Entfernen mit HTTP ${response.status}. Der Schreibausgang ist unklar.');
      };
    });

Schreibaktion _addRelatedAction(MoodleZugang moodle, CourseBadge badge, List<CourseBadge> others) =>
    Schreibaktion('Verwandte Badges eintragen', () async {
      final page = await CourseBadgeClient(moodle).relatedForm(badge);
      final (:form, :marker) = _form(page, _relatedMarkers, 'verwandte Badges');
      final offered = {
        for (final o in form.querySelectorAll('select[name="relatedbadgeids[]"] option')) o.attributes['value'],
      };
      final missing = [for (final o in others) if (!offered.contains('${o.id}')) '„${o.name}“'];
      if (missing.isNotEmpty) throw MoodleFehler('Moodle bietet ${missing.join(', ')} nicht als verwandten Badge an.');
      final fields = formularFelder(form)..removeWhere((f) => f.key == 'relatedbadgeids[]');
      fields.addAll([for (final o in others) MapEntry('relatedbadgeids[]', '${o.id}')]);
      setze(fields, 'submitbutton', 'Speichern');
      return () async => _redirected(moodle, await CourseBadgeClient(moodle).addRelated(badge, others, fields),
          '/badges/related.php', marker, 'die verwandten Badges', const {'relatedbadgeids'});
    });

List<Schreibaktion> _actions(MoodleZugang moodle, _State s, _Changes c) {
  final badge = s.badge;
  final x = s.extras;
  return [
    if (c.endorsement case final change?) _endorsementAction(moodle, badge, x.endorsement, _merged(x.endorsement, change)),
    for (final a in c.alignments)
      if (a.kind == _Kind.remove)
        _removeAction(moodle, 'Ausrichtung „${a.currentName}“ entfernen', '/badges/alignment.php',
            () => CourseBadgeClient(moodle).removeAlignment(badge, a.id!)),
    for (final a in c.alignments)
      if (a.kind == _Kind.change)
        _saveAlignmentAction(moodle, badge, _changed(_named(x, a, badge.id).value, a), id: a.id),
    for (final a in c.alignments)
      if (a.kind == _Kind.add) _saveAlignmentAction(moodle, badge, _changed(null, a)),
    for (final r in c.remove)
      _removeAction(moodle, 'Verwandten Badge „${s.course[r.badge]!.name}“ lösen', '/badges/related.php',
          () => CourseBadgeClient(moodle).removeRelated(badge, s.course[r.badge]!)),
    if (c.add.isNotEmpty) _addRelatedAction(moodle, badge, [for (final id in c.add) s.course[id]!]),
  ];
}

List<String> _approvalLines(_State s, _Changes c) => [
      if (c.endorsement case final change?) ...[
        s.extras.endorsement == null ? 'Empfehlung eintragen:' : 'Empfehlung ändern auf:',
        _endorsementText(_merged(s.extras.endorsement, change)),
        'Moodle kann eine Empfehlung später ändern, aber nicht entfernen.',
      ],
      for (final a in c.alignments)
        switch (a.kind) {
          _Kind.add => 'Ausrichtung hinzufügen: „${a.name}“\n    ${_alignmentText(_changed(null, a))}',
          _Kind.change => 'Ausrichtung „${a.currentName}“ ändern auf: „${_changed(_named(s.extras, a, s.badge.id).value, a).name}“\n'
              '    ${_alignmentText(_changed(_named(s.extras, a, s.badge.id).value, a))}',
          _Kind.remove => 'Ausrichtung „${a.currentName}“ entfernen',
        },
      for (final id in c.add) 'Verwandten Badge eintragen: „${s.course[id]!.name}“ (ID $id)',
      for (final r in c.remove) 'Verwandtschaft mit „${s.course[r.badge]!.name}“ (ID ${r.badge}) lösen',
    ];

/// Changes the extras of the badge [badge] of the course [course], named [name]
/// in Moodle, after one approval from the level "mittel".
Future<String> changeCourseBadgeExtras(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int course,
  required int badge,
  required String name,
  required Map<String, Object?> args,
}) async {
  if (course < 2) throw MoodleFehler('Kursbadges gibt es nur in Kursen; Website-Badges ändert die App nicht.');
  final changes = _changesOf(args);
  final what = 'Badge $badge';

  Future<_State> read() async {
    final all = {for (final b in await CourseBadgeClient(moodle).readBadges(course)) b.id: b};
    final current = all[badge];
    if (current == null) {
      throw MoodleFehler('Badge $badge ist kein Badge von Kurs $course. Die Liste zeigt ihn nicht; '
          'kursbadges_lesen ohne badge nennt die Badges des Kurses.');
    }
    nameBestaetigen(name, current.name, what);
    if (current.archived) {
      throw MoodleFehler('Badge „${current.name}“ ist archiviert; seine Extras ändert die App nicht.');
    }
    if (current.active) {
      throw MoodleFehler('Badge „${current.name}“ ist eingeschaltet. Moodle lässt die Extras nur bei einem '
          'ausgeschalteten Badge ändern (kursbadge_schalten).');
    }
    final extras = await readBadgeExtras(moodle, current);
    if (!extras.editable) {
      throw MoodleFehler('Badge „${current.name}“ ist gesperrt (er wurde schon verliehen). Moodle lässt seine '
          'Extras nicht mehr ändern; zum Korrigieren den Badge mit kursbadge_kopieren kopieren.');
    }
    final state = (badge: current, course: all, extras: extras);
    _check(state, changes);
    return state;
  }

  final courseName = await kursBezeichnung(moodle, course);
  final result = await schreibvorgang<_State>(
    moodle,
    freigaben,
    Schreibauftrag<_State>(
      ziel: Formularziel.kursbadges(course),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.badge.name, was: what),
      lesen: read,
      stand: (s) => {'name': s.badge.name, ..._comparableOf(s.extras)},
      zielstand: (s) => {'name': s.badge.name, ..._expected(s, changes)},
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(
          kurse: [course],
          loescht: [for (final a in changes.alignments) if (a.kind == _Kind.remove) a.currentName ?? ''],
        ),
        titel: 'Kursbadge ändern?',
        punkte: [courseName, 'Badge „${s.badge.name}“ (ID $badge)', ..._approvalLines(s, changes)],
        vergleich: const [],
        knopf: 'Ändern',
        ohneEntscheidung: 'wird nichts geändert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (s) => _actions(moodle, s, changes),
      pruefen: (s) async {
        final current = (await CourseBadgeClient(moodle).readBadges(course)).where((b) => b.id == badge).firstOrNull;
        if (current == null) return const Rueckprobe(abweichungen: ['Badge steht nicht mehr in der Liste']);
        final actual = _comparableOf(await readBadgeExtras(moodle, current));
        final expected = _expected(s, changes);
        return Rueckprobe(abweichungen: [
          for (final (key, label) in const [
            ('empfehlung', 'Empfehlung'),
            ('ausrichtungen', 'Ausrichtungen'),
            ('verwandte', 'Verwandte Badges'),
          ])
            if (actual[key] != expected[key]) '$label nicht wie verlangt',
        ]);
      },
      meldung: (s, asPlanned) => 'Badge „${s.badge.name}“ (ID $badge) in $courseName: Extras '
          '${asPlanned ? 'geändert' : 'nicht wie verlangt geändert'}.',
    ),
  );
  return result.text;
}
