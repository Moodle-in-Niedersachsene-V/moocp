// The fonts installed on this computer (lib/plattform/schriften.dart): how the
// output of the three system programs is read. Fixed sample outputs; no real
// process runs.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/schriften.dart';

const _registry = r'''

HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts
    Arial (TrueType)    REG_SZ    arial.ttf
    Arial Bold (TrueType)    REG_SZ    arialbd.ttf
    Arial Bold Italic (TrueType)    REG_SZ    arialbi.ttf
    Bahnschrift Light SemiCondensed (TrueType)    REG_SZ    bahnschrift.ttf
    Cambria & Cambria Math (TrueType)    REG_SZ    cambria.ttc
    Segoe UI Semibold (TrueType)    REG_SZ    seguisb.ttf
    Segoe UI (TrueType)    REG_SZ    segoeui.ttf
    Open Sans Medium (OpenType)    REG_SZ    OpenSans-Medium.otf

''';

const _registryUser = r'''

HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts
    Schul Grotesk Light (TrueType)    REG_SZ    C:\Users\x\AppData\Local\Microsoft\Windows\Fonts\sg.ttf
    arial (TrueType)    REG_SZ    arial2.ttf

''';

const _mac = '''
{
  "SPFontsDataType" : [
    { "_name" : "Helvetica.ttc", "typefaces" : [
        { "family" : "Helvetica", "fullname" : "Helvetica" },
        { "family" : "Helvetica", "fullname" : "Helvetica Bold" },
        { "family" : "Helvetica Neue", "fullname" : "Helvetica Neue" } ] },
    { "_name" : "Broken.ttf" },
    { "_name" : "Arial.ttf", "typefaces" : [ { "family" : "Arial" } ] }
  ]
}
''';

const _fc = '''
DejaVu Sans
Liberation Sans,Liberation Sans Narrow
Noto Sans CJK JP,Noto Sans CJK JP Thin
Fira\\-Code

''';

void main() {
  group('Windows registry output', () {
    test('values become families without type note and style words', () {
      expect(familienAusRegistry(_registry), [
        'Arial',
        'Bahnschrift',
        'Cambria',
        'Cambria Math',
        'Open Sans',
        'Segoe UI',
      ]);
    });

    test('a font collection in one value gives each of its families', () {
      expect(
        familienAusRegistry(_registry),
        containsAll(['Cambria', 'Cambria Math']),
      );
    });

    test('hyphenated and German style words are dropped too', () {
      expect(
        familieAusWertname('Academico-BoldItalic (TrueType)'),
        'Academico',
      );
      expect(familieAusWertname('Agency FB Fett (TrueType)'), 'Agency FB');
      expect(
        familieAusWertname('Segoe UI Semibold Italic (TrueType)'),
        'Segoe UI',
      );
    });

    test('empty or foreign output gives an empty list', () {
      expect(familienAusRegistry(''), isEmpty);
      expect(
        familienAusRegistry(
          'FEHLER: Das System kann den angegebenen Registrierungsschluessel nicht finden.',
        ),
        isEmpty,
      );
    });
  });

  group('macOS system_profiler output', () {
    test('families from all typefaces, without duplicates', () {
      expect(familienAusSystemProfiler(_mac), [
        'Arial',
        'Helvetica',
        'Helvetica Neue',
      ]);
    });

    test('no JSON or another structure gives an empty list', () {
      expect(familienAusSystemProfiler('kein json'), isEmpty);
      expect(familienAusSystemProfiler('{"x": 1}'), isEmpty);
      expect(familienAusSystemProfiler('[]'), isEmpty);
    });
  });

  group('Linux fc-list output', () {
    test('one family per name, with the escaped hyphen restored', () {
      expect(familienAusFcList(_fc), [
        'DejaVu Sans',
        'Fira-Code',
        'Liberation Sans',
        'Liberation Sans Narrow',
        'Noto Sans CJK JP',
        'Noto Sans CJK JP Thin',
      ]);
    });
  });

  group('installierteSchriften', () {
    test('Windows asks HKLM and HKCU and merges case-insensitively', () async {
      final calls = <List<String>>[];
      final fonts = await installierteSchriften(
        betriebssystem: 'windows',
        lesen: (programm, argumente) async {
          calls.add([programm, ...argumente]);
          return argumente.last.startsWith('HKLM') ? _registry : _registryUser;
        },
      );
      expect(calls.map((c) => c.first).toSet(), {'reg'});
      expect(calls.map((c) => c.last.substring(0, 4)), ['HKLM', 'HKCU']);
      expect(fonts, [
        'Arial',
        'Bahnschrift',
        'Cambria',
        'Cambria Math',
        'Open Sans',
        'Schul Grotesk',
        'Segoe UI',
      ]);
    });

    test('macOS and Linux ask their own program', () async {
      String? asked;
      final mac = await installierteSchriften(
        betriebssystem: 'macos',
        lesen: (p, a) async {
          asked = p;
          return _mac;
        },
      );
      expect(asked, 'system_profiler');
      expect(mac, contains('Helvetica Neue'));
      final linux = await installierteSchriften(
        betriebssystem: 'linux',
        lesen: (p, a) async {
          asked = p;
          return _fc;
        },
      );
      expect(asked, 'fc-list');
      expect(linux, contains('DejaVu Sans'));
    });

    test('a failing program gives an empty list, never an error', () async {
      expect(
        await installierteSchriften(
          betriebssystem: 'linux',
          lesen: (p, a) async => null,
        ),
        isEmpty,
      );
      expect(
        await installierteSchriften(
          betriebssystem: 'windows',
          lesen: (p, a) async => throw StateError('x'),
        ),
        isEmpty,
      );
      expect(
        await installierteSchriften(
          betriebssystem: 'fuchsia',
          lesen: (p, a) async => 'x',
        ),
        isEmpty,
      );
    });
  });
}
