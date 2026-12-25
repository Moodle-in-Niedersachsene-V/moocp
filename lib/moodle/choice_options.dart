// The answer options of a choice (mod_choice): one setting for the repeated
// fields `option[n]`, `limit[n]` and `optionid[n]`, so reading, writing, the
// read-back check and the check after an unclear write (E37) treat them like
// any other. An option is bound to its `optionid`, never to its slot: Moodle
// shows them in the order they were added, and an emptied option takes its
// answers with it (choice_update_instance).

import 'dart:convert' show HtmlEscape, HtmlEscapeMode;

import 'package:html/dom.dart' as dom;

import 'artbeschreibung/arten.dart' show artbeschreibung;
import 'formular.dart';
import 'moodle_antwort.dart';

const String choiceOptionsKey = 'antwortoptionen';

/// Counter and button with which Moodle adds further options to the form.
const String choiceOptionsCounter = 'option_repeats';
const String choiceOptionsButton = 'option_add_fields';

const _label = 'Antwortoptionen';

final _field = RegExp(r'^(?:option|limit)\[\d+\]$');

bool hasChoiceOptions(dom.Element form) =>
    form.querySelector('input[name="modulename"]')?.attributes['value'] == 'choice' &&
    form.querySelector('input[name="$choiceOptionsCounter"]') != null;

bool isChoiceOptionField(String name) => _field.hasMatch(name);

/// [text] as Moodle stores it: HTML, in which `&` and `<` are escaped.
typedef _Option = ({int id, String text, int limit});

const _escape = HtmlEscape(HtmlEscapeMode.element);

/// Moodle cleans the text as HTML and stores `a & b` as `a &amp; b`. A bare
/// `<title>` would be cleaned away, and Moodle deletes an option without text
/// together with its answers. So texts go out escaped and come back plain.
String _plain(String stored) =>
    stored.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&amp;', '&');

final _tag = RegExp(r'<[a-zA-Z/!?]');

_Option _slot(Felder fields, int i) => (
      id: int.tryParse(wertIn(fields, 'optionid[$i]') ?? '') ?? 0,
      text: (wertIn(fields, 'option[$i]') ?? '').trim(),
      limit: int.tryParse(wertIn(fields, 'limit[$i]') ?? '') ?? 0,
    );

/// The slots of the form in their order; new ones have no number (id 0).
List<_Option> _slots(Felder fields) =>
    [for (var i = 0; wertIn(fields, 'option[$i]') != null; i++) _slot(fields, i)];

String _text(String text, int limit) => limit > 0 ? '$text [max. $limit]' : text;

/// As Moodle shows them: existing ones by number, new ones behind.
String _shown(Iterable<_Option> options) {
  final used = [for (final o in options) if (o.text.isNotEmpty) o];
  final ordered = [
    ...used.where((o) => o.id != 0).toList()..sort((a, b) => a.id - b.id),
    ...used.where((o) => o.id == 0),
  ];
  return ordered.isEmpty ? 'keine' : [for (final o in ordered) _text(_plain(o.text), o.limit)].join(' · ');
}

Einstellung readChoiceOptions(Felder fields) {
  final used = [for (final o in _slots(fields)) if (o.text.isNotEmpty) o];
  final shown = _shown(used);
  return Einstellung(choiceOptionsKey, _label, shown, auswahlwert: shown, optionen: [
    for (final o in used) {'id': o.id, 'text': _plain(o.text), 'obergrenze': o.limit},
  ]);
}

Never _fail(String message) => throw MoodleFehler('$choiceOptionsKey: $message Nichts gespeichert.');

const _form = 'erwartet eine Liste: ["Text", …] für neue Optionen, {"id": 12, "text": "…", "obergrenze": 5} zum '
    'Ändern (id wie in einstellungen.json), {"id": 12, "entfernen": true} zum Entfernen.';

typedef _Entry = ({int? id, String? text, int? limit, bool remove});

List<_Entry> _entries(Object? value) {
  if (value is! List || value.isEmpty) _fail(_form);
  return [
    for (final v in value)
      if (v is String)
        (id: null, text: v.trim(), limit: null, remove: false)
      else if (v is Map && v.keys.every(const {'id', 'text', 'obergrenze', 'entfernen'}.contains))
        (
          id: v['id'] == null ? null : int.tryParse('${v['id']}') ?? _fail('„${v['id']}" ist keine Nummer.'),
          text: v['text'] == null ? null : '${v['text']}'.trim(),
          limit: v['obergrenze'] == null ? null : _limit(v['obergrenze']),
          remove: v['entfernen'] == true,
        )
      else
        _fail(_form),
  ];
}

int _limit(Object? v) {
  final n = int.tryParse('$v'.trim());
  if (n == null || n < 0) _fail('Obergrenze „$v" ist keine ganze Zahl ab 0.');
  return n;
}

/// The options as an approval shows a new choice, before Moodle's form is read.
String choiceOptionsText(Object? value) => _shown([
      for (final e in _entries(value)) (id: 0, text: _escape.convert(e.text ?? ''), limit: e.limit ?? 0),
    ]);

Never _failOrder() => _fail('Die Reihenfolge lässt sich nicht ändern: Moodle zeigt die Optionen in der Reihenfolge, '
    'in der sie angelegt wurden. Bekommt eine andere Option einen schon benutzten Text, zählen die abgegebenen '
    'Antworten für das Falsche.');

/// The slots after the change: existing options stay in their slot, a removed
/// one empty; new ones follow. [data]: the form shows that answers exist.
({List<_Option> slots, List<String> removed}) _plan(dom.Element form, Felder fields, Object? value) {
  final slots = _slots(fields);
  final existing = {for (final (i, o) in slots.indexed) if (o.id != 0) o.id: i};
  final sign = artbeschreibung('choice')!.einstellung(choiceOptionsKey)!.ohneDaten!;
  final data = form.querySelector(sign) == null;
  final before = {for (final i in existing.values) _plain(slots[i].text)};
  final next = [...slots.take(existing.isEmpty ? 0 : existing.values.reduce((a, b) => a > b ? a : b) + 1)];
  final removed = <String>[];
  final named = <int>{};
  final added = <_Option>[];
  for (final e in _entries(value)) {
    final id = e.id;
    if (id == null) {
      if (e.remove || (e.text ?? '').isEmpty) _fail('Eine neue Option braucht einen Text.');
      added.add((id: 0, text: _escape.convert(e.text!), limit: e.limit ?? 0));
      continue;
    }
    final i = existing[id] ?? _fail('Eine Option mit der Nummer $id gibt es nicht.');
    if (!named.add(id)) _fail('Die Nummer $id steht doppelt.');
    final old = slots[i];
    if (e.remove || e.text == '') {
      removed.add(_plain(old.text));
      next[i] = (id: id, text: '', limit: old.limit);
      continue;
    }
    final now = _plain(old.text);
    final text = e.text ?? now;
    if (text != now) {
      if (data && before.contains(text)) _failOrder();
      if (_tag.hasMatch(old.text)) _fail('Die Option „$now" enthält HTML; ihren Text nur in Moodle ändern.');
    }
    next[i] = (id: id, text: text == now ? old.text : _escape.convert(text), limit: e.limit ?? old.limit);
  }
  final texts = {for (final o in next) if (o.text.isNotEmpty) _plain(o.text)};
  for (final o in added) {
    if (!texts.add(_plain(o.text))) {
      _fail('Die Option „${_plain(o.text)}" gibt es schon; zum Ändern ihre id angeben.');
    }
  }
  // Not in use any more, so the option was renamed: its answers stay with it.
  if (data && added.any((o) => before.contains(_plain(o.text)))) _failOrder();
  next.addAll(added);
  // Moodle requires a text in the first slot; which option stands there does
  // not matter, it is bound to its number.
  final first = next.indexWhere((o) => o.text.isNotEmpty);
  if (first < 0) _fail('Eine Abstimmung braucht mindestens eine Antwortoption.');
  if (first > 0) {
    final swap = next[first];
    next[first] = next[0];
    next[0] = swap;
  }
  return (slots: next, removed: removed);
}

/// How many slots the form needs for [value]; checks it first, before any request.
int choiceSlotsNeeded(dom.Element form, Felder fields, Object? value) => _plan(form, fields, value).slots.length;

Gesetzt setChoiceOptions(dom.Element form, Felder fields, Object? value) {
  if (!hasChoiceOptions(form)) _fail('Das gibt es nur im Formular einer Abstimmung.');
  final before = _shown(_slots(fields));
  final plan = _plan(form, fields, value);
  for (final (i, o) in plan.slots.indexed) {
    setze(fields, 'option[$i]', o.text);
    setze(fields, 'limit[$i]', '${o.limit}');
    setze(fields, 'optionid[$i]', '${o.id}');
  }
  final after = _shown(plan.slots);
  return Gesetzt(choiceOptionsKey, _label, before, after, const [], auswahlwert: after, entfernt: plan.removed);
}

/// What is not obvious about the limits after a change of options or limits.
String? choiceLimitHint(Felder fields) {
  final used = [for (final o in _slots(fields)) if (o.text.isNotEmpty) o];
  if (wertIn(fields, 'limitanswers') != '1') {
    return used.any((o) => o.limit > 0)
        ? 'Hinweis: Die Obergrenzen wirken erst, wenn „limitanswers“ auf „Ja“ steht.'
        : null;
  }
  return used.any((o) => o.limit == 0) ? 'Hinweis: Obergrenze 0 heißt, diese Option kann niemand wählen.' : null;
}
