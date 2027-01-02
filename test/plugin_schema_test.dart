// docs/plugins/plugin.schema.json and the app's parser must name the same
// fields: authors and the marketplace validate against the schema.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/beschreibung.dart';

void main() {
  Map<String, Object?> read(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final schema = read('docs/plugins/plugin.schema.json');
  final properties = schema['properties']! as Map<String, Object?>;
  final required = (schema['required']! as List).cast<String>();
  final example = read('example/example-plugin/plugin.json');

  final skillExample = read('example/example-skill-plugin/plugin.json');
  // Only a plugin without `program` may leave it out: tools and actions need one.
  Map<String, Object?> base(String field) => field == 'program' ? skillExample : example;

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

  test('a regional skill names a federal state or school types, in the schema and in the parser', () {
    final entry = (properties['regionalSkills']! as Map)['items'] as Map;
    expect(entry['required'], ['name']);
    final fields = [for (final rule in entry['anyOf'] as List) ((rule as Map)['required'] as List).single];
    expect(fields, ['federalState', 'schoolTypes']);
    const values = {'federalState': 'niedersachsen', 'schoolTypes': ['bbs']};
    Map<String, Object?> plugin(Map<String, Object?> region) => {
          ...skillExample,
          'regionalSkills': [
            {'name': 'merkblatt-a', ...region},
          ],
        };
    for (final field in fields) {
      expect(() => PluginBeschreibung.ausJson(plugin({'$field': values[field]})), returnsNormally, reason: '$field');
    }
    expect(() => PluginBeschreibung.ausJson(plugin({})), throwsA(isA<PluginFehler>()));
  });

  test('without program the schema and the parser demand a skill and refuse process fields', () {
    final then = schema['then']! as Map<String, Object?>;
    final forbidden = (then['properties']! as Map<String, Object?>).keys.toSet();
    expect(forbidden, {'tools', 'actions', 'additionalAddresses', 'arguments', 'developmentPort'});
    expect([for (final rule in then['anyOf']! as List) ((rule as Map)['required'] as List).single], [
      'skills',
      'regionalSkills',
      'optionalSkills',
    ]);
    for (final field in forbidden) {
      final json = {...skillExample, field: example[field] ?? ['--x']};
      expect(() => PluginBeschreibung.ausJson(json), throwsA(isA<PluginFehler>()), reason: field);
    }
    final noSkill = {...skillExample}
      ..remove('skills')
      ..remove('regionalSkills')
      ..remove('optionalSkills');
    expect(() => PluginBeschreibung.ausJson(noSkill), throwsA(isA<PluginFehler>()));
  });

}
