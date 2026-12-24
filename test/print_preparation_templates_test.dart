import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/print_preparation/source_strip.dart';
import 'package:moocp/print_preparation/version.dart';


/// Fingerprint of the generated templates per template version.
///
/// A change to the templates changes the hash; the test then demands a new
/// version (`printPreparationVersion`, `AB_VERSION`, `--ab-version`) and a new
/// entry here. An old entry never changes: it documents what that version was.
const fingerprints = {
  1: '555ac4035631c4dd4f0781cddff528afe8fb7f9bf446fc15fba464bbc7cb2c52',
};

const _quelleJs = 'assets/druckaufbereitung/quelle/druckaufbereitung.js';
const _quelleCss = 'assets/druckaufbereitung/quelle/druckaufbereitung.css';
const _genJs = 'assets/druckaufbereitung/druckaufbereitung.js';
const _genCss = 'assets/druckaufbereitung/druckaufbereitung.css';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

String _fingerprint() {
  final bytes = utf8.encode('${_read(_genJs)}\u0000${_read(_genCss)}');
  return sha256.convert(bytes).toString();
}

void main() {
  group('generated templates', () {
    test('equal the stripped sources', () {
      expect(_read(_genJs), stripJs(_read(_quelleJs)));
      expect(_read(_genCss), stripCss(_read(_quelleCss)));
    });

    test('script cannot break out of its HTML element', () {
      final js = _read(_genJs).toLowerCase();
      expect(js, isNot(contains('</script')));
      expect(js, isNot(contains('<!--')));
    });
  });

  group('template version', () {

    test('templates match the fingerprint of their version', () {
      expect(
        _fingerprint(),
        fingerprints[printPreparationVersion],
        reason:
            'Vorlage geaendert: Version erhoehen (version.dart, AB_VERSION, '
            '--ab-version) und Fingerabdruck eintragen',
      );
    });
  });

  group('test pages', () {

    test(
      'carry the test school name, escaped, and no unreplaced placeholder',
      () {
        for (final name in ['hochkant', 'quer', 'umbruch']) {
          final page = _read('test/druckaufbereitung/$name.html');
          expect(
            page,
            contains(
              r'var SCHULE = "Muster-Schule Gro\u00DFstadt \u2013 Au\u00DFenstelle";',
            ),
          );
          expect(page, isNot(contains('__')));
        }
      },
    );
  });

  group('public repository (A11)', () {
    // Generic patterns only: the names of a real school or instance must not
    // appear here, not even as a blocklist.
    final patterns = {
      'a .de host': RegExp(r'[a-z0-9-]\.de\b'),
      'a course or module id': RegExp(r'id=\d{3,}'),
    };

    test('templates, test pages and tools carry nothing instance specific', () {
      final files = <File>[
        for (final dir in [
          'assets/druckaufbereitung',
          'assets/druckaufbereitung/quelle',
          'test/druckaufbereitung',
        ])
          ...Directory(dir).listSync().whereType<File>(),
        File('tool/print_preparation_build.dart'),
        File('tool/print_preparation_testserver.dart'),
      ];
      expect(files.length, greaterThan(8));
      for (final f in files) {
        final text = f.readAsStringSync();
        for (final e in patterns.entries) {
          expect(
            e.value.hasMatch(text),
            isFalse,
            reason: '${f.path} enthaelt ${e.key}',
          );
        }
      }
    });
  });
}
