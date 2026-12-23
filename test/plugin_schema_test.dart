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

  test('the example plugin uses every field of the schema, and no other', () {
    expect(example.keys.toSet(), properties.keys.toSet());
  });

  test('the required fields are those the parser insists on', () {
    for (final field in properties.keys) {
      final without = {...example}..remove(field);
      if (required.contains(field)) {
        expect(() => PluginBeschreibung.ausJson(without), throwsA(isA<PluginFehler>()), reason: field);
      } else {
        expect(() => PluginBeschreibung.ausJson(without), returnsNormally, reason: field);
      }
    }
  });

  test('the schema names the interface version of the app', () {
    expect((properties['apiVersion']! as Map)['const'], schnittstellenVersion);
  });
}
