// The Moodle logo in original resolution for the print header (#520, E44):
// found on a page moocp already reads, only the size segment set to 0x0.
// All instance data is made up.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/print_preparation/logo.dart';

final _instance = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
final _subfolder = Instanzadresse.ausEingabe('https://moodle.schule.example/moodle')!;

String _page(List<String> imgSources) =>
    '<html><body>${imgSources.map((s) => '<img src="$s" alt="Logo">').join()}</body></html>';

void main() {
  group('moodleLogoIn', () {
    test('a scaled compact logo becomes its original at 0x0', () {
      final logo = moodleLogoIn(
        _page(['https://moodle.schule.example/pluginfile.php/1/core_admin/logocompact/300x300/1234567890/schullogo.png']),
        _instance,
      );
      expect(logo?.area, MoodleLogoArea.logocompact);
      expect(logo?.path, '/pluginfile.php/1/core_admin/logocompact/0x0/1234567890/schullogo.png');
      expect(
        logo?.url(_instance).toString(),
        'https://moodle.schule.example/pluginfile.php/1/core_admin/logocompact/0x0/1234567890/schullogo.png',
      );
    });

    test('the full logo wins over the compact one, wherever it stands', () {
      final logo = moodleLogoIn(
        _page([
          '/pluginfile.php/1/core_admin/logocompact/300x300/77/klein.png',
          '/pluginfile.php/1/core_admin/logo/0x200/77/gross.svg',
        ]),
        _instance,
      );
      expect(logo?.area, MoodleLogoArea.logo);
      expect(logo?.path, '/pluginfile.php/1/core_admin/logo/0x0/77/gross.svg');
    });

    test('URL encoding, revision and the Moodle subfolder stay as they are', () {
      final logo = moodleLogoIn(
        _page(['https://moodle.schule.example/moodle/pluginfile.php/5/core_admin/logo/0x150/-1/Schul%20Logo%C3%BC.png']),
        _subfolder,
      );
      expect(logo?.path, '/pluginfile.php/5/core_admin/logo/0x0/-1/Schul%20Logo%C3%BC.png');
      expect(
        logo?.url(_subfolder).toString(),
        'https://moodle.schule.example/moodle/pluginfile.php/5/core_admin/logo/0x0/-1/Schul%20Logo%C3%BC.png',
      );
    });

    test('an image that is already in original size is taken as it is', () {
      final logo = moodleLogoIn(_page(['/pluginfile.php/1/core_admin/logo/0x0/9/logo.png']), _instance);
      expect(logo?.path, '/pluginfile.php/1/core_admin/logo/0x0/9/logo.png');
    });

    test('no logo: other file areas, other servers, other paths and queries do not count', () {
      final logo = moodleLogoIn(
        _page([
          '/pluginfile.php/1/core_admin/favicon/64x64/9/favicon.ico',
          'https://andere.schule.example/pluginfile.php/1/core_admin/logo/0x200/9/logo.png',
          'https://moodle.schule.example/moodle2/pluginfile.php/1/core_admin/logo/0x200/9/logo.png',
          '/pluginfile.php/1/core_admin/logo/0x200/9/logo.png?forcedownload=1',
          '/pluginfile.php/1/theme_boost/logo/0x200/9/logo.png',
          '/pluginfile.php/1/core_admin/logo/0x200/9/unter/logo.png',
        ]),
        _instance,
      );
      expect(logo, isNull);
    });

    test('a page without images has no logo', () {
      expect(moodleLogoIn('<html><body><p>Willkommen</p></body></html>', _instance), isNull);
    });
  });

  group('moodleLogoOf', () {
    test('an address in the stylesheet is a Moodle logo only at 0x0 on this instance', () {
      expect(
        moodleLogoOf(
          Uri.parse('https://moodle.schule.example/moodle/pluginfile.php/1/core_admin/logocompact/0x0/3/a.png'),
          _subfolder,
        )?.area,
        MoodleLogoArea.logocompact,
      );
      expect(
        moodleLogoOf(Uri.parse('https://moodle.schule.example/pluginfile.php/1/core_admin/logo/0x200/3/a.png'), _instance),
        isNull,
      );
      expect(
        moodleLogoOf(Uri.parse('https://www.schule.example/logo.png'), _instance),
        isNull,
      );
    });
  });

  group('checkMoodleLogoImage', () {
    test('a small raster image gets the hint on its height, never a size warning', () {
      final png = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
        0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
        0, 0, 1, 0, 0, 0, 0, 100,
        ...List.filled(200 * 1024, 0),
      ];
      final check = checkMoodleLogoImage(png);
      expect(check, isA<MoodleLogoImage>());
      check as MoodleLogoImage;
      expect(check.heightPx, 100);
      expect(check.previewable, isTrue);
      expect(check.warnings, hasLength(1));
      expect(check.warnings.single, contains('100 Pixel'));
    });

    test('something that is no image is reported, not shown', () {
      expect(checkMoodleLogoImage('<html>Fehler</html>'.codeUnits), isA<MoodleLogoUnavailable>());
    });
  });
}
