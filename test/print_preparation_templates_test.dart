import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/print_preparation/source_strip.dart';
import 'package:moocp/print_preparation/version.dart';

import '../tool/print_preparation_build.dart';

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

    test('are pure ASCII', () {
      for (final path in [_genJs, _genCss]) {
        final bad = _read(path).codeUnits
            .where((u) => u > 0x7E || (u < 0x20 && u != 0x0A && u != 0x09));
        expect(bad, isEmpty, reason: '$path enthaelt Zeichen ausserhalb ASCII');
      }
    });

    test('script cannot break out of its HTML element', () {
      final js = _read(_genJs).toLowerCase();
      expect(js, isNot(contains('</script')));
      expect(js, isNot(contains('<!--')));
    });

    test('carry each snippet placeholder exactly once', () {
      final js = _read(_genJs);
      for (final p in [
        '__SCHULE__',
        '__THEMA_MIT_ABSCHNITT__',
        '__AUSRICHTUNG_FRAGEN__',
      ]) {
        expect(p.allMatches(js), hasLength(1), reason: p);
      }
      for (final p in ['__LOGO__', '__FONT_BODY__', '__FONT_HEAD__']) {
        expect(p.allMatches(_read(_genCss)), hasLength(1), reason: p);
      }
      expect(_read(_genCss), contains('--ab-font-meta: var(--ab-font-body);'));
    });

    test('state the same version as the app ships', () {
      final js = RegExp(r'var AB_VERSION = (\d+);').firstMatch(_read(_genJs));
      final css = RegExp(r'--ab-version: (\d+);').firstMatch(_read(_genCss));
      expect(js, isNotNull);
      expect(css, isNotNull);
      expect(int.parse(js?.group(1) ?? ''), printPreparationVersion);
      expect(int.parse(css?.group(1) ?? ''), printPreparationVersion);
    });
  });

  group('template version', () {
    test('fingerprint list has no gaps and ends at the current version', () {
      final keys = fingerprints.keys.toList()..sort();
      expect(keys, [for (var i = 1; i <= keys.length; i++) i]);
      expect(keys.last, printPreparationVersion);
    });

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
    test('equal a fresh build, so none lags behind the sources', () {
      final built = buildAll(Directory.current);
      expect(built.keys, isNotEmpty);
      for (final e in built.entries) {
        expect(
          File(e.key).readAsStringSync().replaceAll('\r\n', '\n'),
          e.value,
          reason:
              '${e.key} ist veraltet: dart run '
              'tool/print_preparation_build.dart',
        );
      }
    });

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
