// docs/plugins/plugin.schema.json and the app's parser must name the same
// fields: authors and the marketplace validate against the schema.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/schnittstelle.dart';

void main() {
  Map<String, Object?> read(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final schema = read('docs/plugins/plugin.schema.json');
  final properties = schema['properties']! as Map<String, Object?>;
  final required = (schema['required']! as List).cast<String>();
  final example = read('example/example-plugin/plugin.json');

  final skillExample = read('example/example-skill-plugin/plugin.json');
  // The example program takes no start arguments and ships no picture.
  const notInExample = {'arguments', 'image'};
  // Only a plugin without `program` may leave it out: tools and actions need one.
  Map<String, Object?> base(String field) => field == 'program' ? skillExample : example;

  test('the example plugin uses the fields of the schema, and no other', () {
    expect(example.keys.toSet(), properties.keys.toSet().difference(notInExample));
    expect(properties.keys.toSet().containsAll(skillExample.keys), isTrue);
  });

  test('both examples are accepted and name every required field', () {
    for (final json in [example, skillExample]) {
      expect(json.keys, containsAll(required));
      expect(() => PluginBeschreibung.ausJson(json), returnsNormally);
    }
  });

  test('the required fields are those the parser insists on', () {
    for (final field in properties.keys) {
      final without = {...base(field)}..remove(field);
      if (required.contains(field)) {
        expect(() => PluginBeschreibung.ausJson(without), throwsA(isA<PluginFehler>()), reason: field);
      } else {
        expect(() => PluginBeschreibung.ausJson(without), returnsNormally, reason: field);
      }
    }
  });

  test('optional fields may be null, for the parser and for the schema', () {
    final action = ((properties['actions']! as Map)['items'] as Map)['properties'] as Map<String, Object?>;
    void expectNull(String field, Object? rule, Map<String, Object?> json) {
      expect(() => PluginBeschreibung.ausJson(json), returnsNormally, reason: field);
      expect((rule! as Map)['type'], contains('null'), reason: field);
    }

    for (final field in properties.keys.where((f) => !required.contains(f))) {
      expectNull(field, properties[field], {...base(field), field: null});
    }
    for (final field in ['forAi', 'timeout']) {
      expectNull(field, action[field], {
        ...example,
        'actions': [
          {'id': 'sync', 'text': 'Sync', field: null},
        ],
      });
    }
  });

  test('without program the schema and the parser demand a skill and refuse process fields', () {
    final then = schema['then']! as Map<String, Object?>;
    final forbidden = (then['properties']! as Map<String, Object?>).keys.toSet();
    expect(forbidden, {'tools', 'actions', 'additionalAddresses', 'arguments', 'developmentPort'});
    expect([for (final rule in then['anyOf']! as List) ((rule as Map)['required'] as List).single], [
      'skills',
      'optionalSkills',
    ]);
    for (final field in forbidden) {
      final json = {...skillExample, field: example[field] ?? ['--x']};
      expect(() => PluginBeschreibung.ausJson(json), throwsA(isA<PluginFehler>()), reason: field);
    }
    final noSkill = {...skillExample}
      ..remove('skills')
      ..remove('optionalSkills');
    expect(() => PluginBeschreibung.ausJson(noSkill), throwsA(isA<PluginFehler>()));
  });

  test('the schema names the interface version of the app', () {
    expect((properties['apiVersion']! as Map)['const'], schnittstellenVersion);
  });
}
