// Does the read back of a writing tool see every field the tool wrote? The helper
// runs the same write once untouched (`verified: true`) and then once per
// written field, with Moodle storing exactly that field differently
// (`verified: false`). A failure names the fields that slipped through.
//
//   await expectEveryWrittenFieldRead(
//     moodle: PageDouble.new,
//     form: (_) => '/course/modedit.php?update=101',
//     write: (app, moodle) async => (await app.mitFreigabe('aendern', {…}, ja: true)).antwort,
//     exceptions: {'x': 'why nobody can compare it'},
//   );
//
// The fields come from the sent form: every field whose value differs from what
// [form] offered before the write, so a new field takes part by itself. A JSON
// field is split into one part per written key (list entries by their `id`), an
// SVG field into one per written attribute and text. What the write removed is
// put back. Left out are the sesskey, draft area ids and file areas; what Moodle
// stores beside the form (file bytes, generated styles) goes into [stored].
//
// The double has to save what it gets and show it again: a field it forgets
// looks like one that slipped through.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_transport.dart';
import 'package:xml/xml.dart';

import 'moodle_doppel.dart';
import 'schreib_pruefstand.dart';

typedef _Fields = Map<String, List<String>>;
typedef _Tampering = void Function(_Fields fields);

const _savePath = '/course/modedit.php';

/// An entry of [exceptions] has to slip through, so that it is removed once the
/// read back catches it.
Future<void> expectEveryWrittenFieldRead<D extends MoodleDoppel>({
  required D Function() moodle,
  required String Function(D moodle) form,
  required Future<String> Function(SchreibPruefstand app, D moodle) write,
  Future<void> Function(SchreibPruefstand app, D moodle)? prepare,
  Map<String, void Function(D moodle)> stored = const {},
  Map<String, String> exceptions = const {},
}) async {
  var tamperings = <String, _Tampering>{};

  Future<String> run({_Tampering? sent, void Function(D moodle)? after, bool collect = false}) async {
    final double = moodle();
    final app = await SchreibPruefstand.starten(double);
    try {
      await prepare?.call(app, double);
      final offered = collect ? await formularHolen(app.zugang, form(double)) : null;
      final save = double.formulare[_savePath]!;
      var saved = false;
      double.formulare[_savePath] = SeitenFormular((query, fields) {
        final copy = {
          for (final e in fields.entries) e.key: [...e.value],
        };
        if (offered != null) {
          final before = <String, List<String>>{};
          for (final e in offered.felder) {
            (before[e.key] ??= []).add(e.value);
          }
          tamperings = _tamperings(before, copy, skip: offered.bereiche.keys.toSet());
        }
        sent?.call(copy);
        save.speichern(query, copy);
        after?.call(double);
        saved = true;
      }, ziel: save.ziel);
      final answer = await write(app, double);
      // A double that fails on a tampered value would look like a caught one.
      expect(saved, isTrue, reason: 'The double did not save; answer:\n$answer');
      return answer;
    } finally {
      await app.stoppen();
    }
  }

  final untouched = await run(collect: true);
  expect(untouched, contains('verified: true'), reason: 'Without tampering:\n$untouched');

  final all = <String, Future<String> Function()>{
    for (final e in tamperings.entries) e.key: () => run(sent: e.value),
    for (final e in stored.entries) e.key: () => run(after: e.value),
  };
  expect(
    exceptions.keys.where((name) => !all.containsKey(name)),
    isEmpty,
    reason: 'Exceptions that name no written field. Written: ${all.keys.join(', ')}',
  );

  final slipped = <String>[], nowCaught = <String>[];
  for (final MapEntry(key: name, value: tampered) in all.entries) {
    final answer = await tampered();
    if (answer.contains('verified: false')) {
      if (exceptions.containsKey(name)) nowCaught.add(name);
    } else if (!exceptions.containsKey(name)) {
      slipped.add(name);
    }
  }
  expect(slipped, isEmpty, reason: 'Moodle stored these differently, and the tool still reported success.');
  expect(nowCaught, isEmpty, reason: 'The read back catches these now; remove the exceptions.');
}

_Tampering _set(String field, String value) =>
    (fields) => fields[field] = [value];

/// One tampering per written part of [sent] compared with the offered form
/// [before].
Map<String, _Tampering> _tamperings(_Fields before, _Fields sent, {required Set<String> skip}) {
  final result = <String, _Tampering>{};
  for (final MapEntry(key: field, value: values) in sent.entries) {
    final old = before[field];
    if (field == 'sesskey' || istEntwurfsId(field) || skip.contains(field)) continue;
    if (old != null && jsonEncode(old) == jsonEncode(values)) continue;
    // Of a hidden field before a checkbox, the last value counts.
    final value = values.last;
    final json = _jsonObject(value);
    if (json != null) {
      _jsonParts(_jsonObject(old?.last) ?? const {}, json, const [], (path, change) {
        result['$field.$path'] = (fields) {
          final copy = jsonDecode(value) as Map<String, dynamic>;
          change(copy);
          fields[field] = [jsonEncode(copy)];
        };
      });
    } else if (value.trimLeft().startsWith('<svg')) {
      _svgParts(old?.last, value, (part, tampered) => result['$field.$part'] = _set(field, tampered));
    } else {
      result[field] = _set(field, _otherText(value));
    }
  }
  return result;
}

String _otherText(String value) => switch (int.tryParse(value)) {
  0 => '1',
  1 => '0',
  final int n => '${n + 1}',
  null => value.startsWith('#') ? '#123456' : '$value ZZ',
};

Object? _otherValue(Object? value) => switch (value) {
  final bool b => !b,
  final num n => n + 1,
  final String s => _otherText(s),
  final List<Object?> l => l.isEmpty ? ['ZZ'] : l.sublist(1),
  _ => 'ZZ',
};

Map<String, dynamic>? _jsonObject(String? text) {
  if (text == null || !text.startsWith('{')) return null;
  return jsonDecode(text) as Map<String, dynamic>;
}

/// The object or list that [path] leads to; a list entry is named by its id.
Object? _at(Object? root, List<String> path) {
  var node = root;
  for (final step in path) {
    node = node is List ? node.firstWhere((e) => (e as Map)['id'] == step) : (node as Map)[step];
  }
  return node;
}

bool _entries(Object? value) => value is List && value.every((e) => e is Map && e['id'] is String);

/// Calls [add] for every written part below [path], with the change that makes
/// Moodle's copy differ there.
void _jsonParts(
  Object old,
  Object now,
  List<String> path,
  void Function(String name, void Function(Object root) change) add,
) {
  String name(String key) => [...path, key].join('.');
  if (now is Map) {
    final was = old is Map ? old : const {};
    for (final key in {...was.keys, ...now.keys}.cast<String>()) {
      final a = was[key], b = now[key];
      if (was.containsKey(key) && now.containsKey(key) && jsonEncode(a) == jsonEncode(b)) continue;
      if (!now.containsKey(key)) {
        add('${name(key)} (removed)', (root) => (_at(root, path) as Map)[key] = a);
      } else if (b is Map && b.isNotEmpty) {
        _jsonParts((a ?? const {}) as Object, b, [...path, key], add);
      } else if (b is List && b.isNotEmpty && _entries(b) && (a == null || _entries(a))) {
        _jsonParts((a ?? const []) as Object, b, [...path, key], add);
      } else {
        add(name(key), (root) => (_at(root, path) as Map)[key] = _otherValue(b));
      }
    }
  } else if (now is List) {
    final was = {for (final e in old as List) (e as Map)['id'] as String: e};
    final ids = <String>{};
    for (final entry in now.cast<Map>()) {
      final id = entry['id'] as String;
      ids.add(id);
      _jsonParts(was[id] ?? const {}, entry, [...path, id], add);
    }
    for (final id in was.keys.where((id) => !ids.contains(id))) {
      add('${name(id)} (removed)', (root) => (_at(root, path) as List).add(was[id]!));
    }
  }
}

/// The elements of a drawing by their id, without an id by tag and position.
Map<String, XmlElement> _elements(XmlDocument svg) {
  final count = <String, int>{};
  return {
    for (final e in [svg.rootElement, ...svg.rootElement.descendants.whereType<XmlElement>()])
      e.getAttribute('id') ?? '${e.name.local}:${count.update(e.name.local, (n) => n + 1, ifAbsent: () => 0)}': e,
  };
}

/// Calls [add] with the whole drawing for every written attribute and text.
void _svgParts(String? old, String now, void Function(String part, String svg) add) {
  final was = old == null ? const <String, XmlElement>{} : _elements(XmlDocument.parse(old.trim()));
  final elements = _elements(XmlDocument.parse(now.trim()));
  String changed(String id, void Function(XmlElement e) change) {
    final copy = XmlDocument.parse(now.trim());
    change(_elements(copy)[id]!);
    return copy.toXmlString();
  }

  for (final MapEntry(key: id, value: element) in elements.entries) {
    final before = was[id];
    for (final a in element.attributes) {
      final name = a.name.qualified;
      // Identity of the element, and the namespaces.
      if (name == 'id' || name.startsWith('xmlns') || before?.getAttribute(name) == a.value) continue;
      add('$id@$name', changed(id, (e) => e.setAttribute(name, _otherText(a.value))));
    }
    String textOf(XmlElement e) => e.children.whereType<XmlText>().map((t) => t.value).join().trim();
    final text = textOf(element);
    if (element.childElements.isEmpty && text != (before == null ? '' : textOf(before))) {
      add('$id text', changed(id, (e) => e.innerText = _otherText(text)));
    }
  }
  for (final MapEntry(key: id, value: element) in was.entries) {
    if (elements.containsKey(id)) continue;
    final parent = element.parentElement?.getAttribute('id');
    if (parent == null || !elements.containsKey(parent)) continue;
    add('$id (removed)', changed(parent, (e) => e.children.add(element.copy())));
  }
}
