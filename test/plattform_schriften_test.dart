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
    Arial Black (TrueType)    REG_SZ    ariblk.ttf
    Arial Narrow (TrueType)    REG_SZ    arialn.ttf
    Arial Narrow Bold (TrueType)    REG_SZ    arialnb.ttf
    Bahnschrift Light SemiCondensed (TrueType)    REG_SZ    bahnschrift.ttf
    Cambria & Cambria Math (TrueType)    REG_SZ    cambria.ttc
    Franklin Gothic Medium (TrueType)    REG_SZ    framd.ttf
    Franklin Gothic Medium Italic (TrueType)    REG_SZ    framdit.ttf
    Segoe UI Light (TrueType)    REG_SZ    segoeuil.ttf
    Segoe UI Semibold (TrueType)    REG_SZ    seguisb.ttf
    Segoe UI (TrueType)    REG_SZ    segoeui.ttf
    Times New Roman (TrueType)    REG_SZ    times.ttf
    Times New Roman Bold Italic (TrueType)    REG_SZ    timesbi.ttf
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
      expect(familiesFromRegistry(_registry), [
        'Arial',
        'Arial Black',
        'Arial Narrow',
        'Bahnschrift Light SemiCondensed',
        'Cambria',
        'Cambria Math',
        'Franklin Gothic Medium',
        'Open Sans Medium',
        'Segoe UI',
        'Segoe UI Light',
        'Segoe UI Semibold',
        'Times New Roman',
      ]);
    });

    test('real family names are not cut: Times New Roman, Arial Black, '
        'Arial Narrow, Franklin Gothic Medium, Segoe UI Light', () {
      expect(familyFromValueName('Times New Roman (TrueType)'), 'Times New Roman');
      expect(familyFromValueName('Arial Black (TrueType)'), 'Arial Black');
      expect(familyFromValueName('Arial Narrow (TrueType)'), 'Arial Narrow');
      expect(
        familyFromValueName('Franklin Gothic Medium (TrueType)'),
        'Franklin Gothic Medium',
      );
      expect(familyFromValueName('Segoe UI Light (TrueType)'), 'Segoe UI Light');
      expect(
        familyFromValueName('Times New Roman Bold Italic (TrueType)'),
        'Times New Roman',
      );
      expect(familyFromValueName('Arial Narrow Bold (TrueType)'), 'Arial Narrow');
      expect(familyFromValueName('Georgia Regular (TrueType)'), 'Georgia');
    });

    test('a font collection in one value gives each of its families', () {
      expect(
        familiesFromRegistry(_registry),
        containsAll(['Cambria', 'Cambria Math']),
      );
    });

    test('hyphenated and German style words are dropped too', () {
      expect(
        familyFromValueName('Academico-BoldItalic (TrueType)'),
        'Academico',
      );
      expect(familyFromValueName('Agency FB Fett (TrueType)'), 'Agency FB');
      expect(
        familyFromValueName('Segoe UI Semibold Italic (TrueType)'),
        'Segoe UI Semibold',
      );
    });

    test('empty or foreign output gives an empty list', () {
      expect(familiesFromRegistry(''), isEmpty);
      expect(
        familiesFromRegistry(
          'FEHLER: Das System kann den angegebenen Registrierungsschluessel nicht finden.',
        ),
        isEmpty,
      );
    });
  });

  group('macOS system_profiler output', () {
    test('families from all typefaces, without duplicates', () {
      expect(familiesFromSystemProfiler(_mac), [
        'Arial',
        'Helvetica',
        'Helvetica Neue',
      ]);
    });

    test('no JSON or another structure gives an empty list', () {
      expect(familiesFromSystemProfiler('kein json'), isEmpty);
      expect(familiesFromSystemProfiler('{"x": 1}'), isEmpty);
      expect(familiesFromSystemProfiler('[]'), isEmpty);
    });
  });

  group('Linux fc-list output', () {
    test('one family per name, with the escaped hyphen restored', () {
      expect(familiesFromFcList(_fc), [
        'DejaVu Sans',
        'Fira-Code',
        'Liberation Sans',
        'Liberation Sans Narrow',
        'Noto Sans CJK JP',
        'Noto Sans CJK JP Thin',
      ]);
    });
  });

  group('installedFonts', () {
    test('Windows asks HKCU and HKLM in one PowerShell call with UTF-8 output '
        'and merges case-insensitively', () async {
      final calls = <List<String>>[];
      final fonts = await installedFonts(
        operatingSystem: 'windows',
        read: (program, arguments) async {
          calls.add([program, ...arguments]);
          return '$_registry$_registryUser';
        },
      );
      expect(calls, hasLength(1));
      expect(calls.single.first, 'powershell');
      final command = calls.single.last;
      expect(command, contains('OutputEncoding=[Text.Encoding]::UTF8'));
      expect(command, contains(r'reg query'));
      expect(command, contains(r'HKCU\SOFTWARE'));
      expect(command, contains(r'HKLM\SOFTWARE'));
      expect(fonts, contains('Schul Grotesk Light'));
      expect(fonts.where((f) => f.toLowerCase() == 'arial'), hasLength(1));
    });

    test('a family with an umlaut comes through', () async {
      final fonts = await installedFonts(
        operatingSystem: 'windows',
        read: (p, a) async =>
            '    B\u00fc Sans Bold (TrueType)    REG_SZ    x.ttf\n',
      );
      expect(fonts, ['B\u00fc Sans']);
    });

    test('macOS and Linux ask their own program', () async {
      String? asked;
      final mac = await installedFonts(
        operatingSystem: 'macos',
        read: (p, a) async {
          asked = p;
          return _mac;
        },
      );
      expect(asked, 'system_profiler');
      expect(mac, contains('Helvetica Neue'));
      final linux = await installedFonts(
        operatingSystem: 'linux',
        read: (p, a) async {
          asked = p;
          return _fc;
        },
      );
      expect(asked, 'fc-list');
      expect(linux, contains('DejaVu Sans'));
    });

    test('a failing program gives an empty list, never an error', () async {
      expect(
        await installedFonts(
          operatingSystem: 'linux',
          read: (p, a) async => null,
        ),
        isEmpty,
      );
      expect(
        await installedFonts(
          operatingSystem: 'windows',
          read: (p, a) async => throw StateError('x'),
        ),
        isEmpty,
      );
      expect(
        await installedFonts(
          operatingSystem: 'fuchsia',
          read: (p, a) async => 'x',
        ),
        isEmpty,
      );
    });
  });
}
