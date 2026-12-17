// The print preparation (E44): the app reads the script on the login page and
// the theme's stylesheet, compares with the version it ships and reports that
// in one log line. Against the Moodle double.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/print_preparation/logo.dart';
import 'package:moocp/print_preparation/state.dart';
import 'package:moocp/print_preparation/version.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';

const _css = '/theme/styles.php/boost/1700000000_1/all';

String _script(int? version) => '<script>(function () { var wurzel = document.getElementById("ab-print-root");'
    '${version == null ? '' : ' var AB_VERSION = $version;'} })();</script>';

String _stylesheet(int? version) => version == null
    ? 'body{color:#000}'
    : ':root{--ab-version:$version;--ab-logo:url("https://moodle.schule.example/logo.png")}.ab-print-root{x:y}';

const _logo = '/pluginfile.php/1/core_admin/logo/0x0/1700000000/Schul%20logo.png';

/// A PNG head 300 pixels high, then filler.
final _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
  0, 0, 2, 0, 0, 0, 1, 44,
  ...List.filled(64, 0),
];

/// The Moodle double with binary files (the logo).
class _LogoDouble extends MoodleDoppel {
  final files = <String, List<int>>{};

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    final bytes = files[pfad];
    if (bytes == null) return false;
    r.response
      ..headers.contentType = ContentType('image', 'png')
      ..add(bytes);
    await r.response.close();
    return true;
  }
}

void main() {
  late _LogoDouble doppel;
  late Protokoll protokoll;
  late MoodleZugang zugang;

  setUp(() async {
    doppel = _LogoDouble();
    protokoll = Protokoll();
    await doppel.starten();
    doppel.loginPageExtra = '<link rel="stylesheet" href="${doppel.basis}$_css">';
  });

  tearDown(() async {
    await doppel.stoppen();
    zugang.abmelden(stillschweigend: true);
  });

  Future<void> login() async {
    zugang = await MoodleZugang.fuerTest(protokoll, doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
  }

  List<String> printLines() =>
      [for (final e in protokoll.eintraege) if (e.text.startsWith('Druckaufbereitung')) e.text];

  group('check', () {
    test('script and stylesheet at the expected version: current, one log line, the request in the log', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await login();
      await zugang.checkPrintPreparation();
      final state = zugang.printPreparationState.value!;
      expect(state.status, PrintPreparationStatus.current);
      expect(state.cssChecked, isTrue);
      expect(printLines(), ['Druckaufbereitung Version $printPreparationVersion eingerichtet (erwartet: $printPreparationVersion)']);
      expect(protokoll.eintraege.map((e) => e.text), contains(contains('GET $_css')));
      expect(zugang.printPreparationChecking.value, isFalse);
    });

    test('a script without version line is version 0: outdated', () async {
      doppel.loginPageExtra += _script(null);
      doppel.seiten[_css] = (_) => _stylesheet(0);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.outdated);
      expect(printLines().single, startsWith('Druckaufbereitung veraltet: Version 0 eingerichtet'));
    });

    test('script there, stylesheet without the marks: incomplete', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(null);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.incomplete);
      expect(printLines().single, contains('Stylesheet fehlt'));
    });

    test('a version newer than moocp: newer', () async {
      doppel.loginPageExtra += _script(printPreparationVersion + 1);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion + 1);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.newer);
    });

    test('nothing set up', () async {
      doppel.seiten[_css] = (_) => _stylesheet(null);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.notSetUp);
      expect(printLines().single, startsWith('Druckaufbereitung nicht eingerichtet'));
    });

    test('stylesheet 404: not checkable, the script decides alone, noted in the log', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      await login();
      await zugang.checkPrintPreparation();
      final state = zugang.printPreparationState.value!;
      expect(state.cssChecked, isFalse);
      expect(state.status, PrintPreparationStatus.current);
      expect(printLines().single, contains('Stylesheet nicht prüfbar: Status 404'));
    });

    test('login page without a stylesheet link: not checkable, no request for a stylesheet', () async {
      doppel.loginPageExtra = _script(printPreparationVersion);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.cssChecked, isFalse);
      expect(protokoll.eintraege.map((e) => e.text), isNot(contains(contains('/theme/'))));
    });

    test('provisional stylesheet (not cacheable, without the marks): not checkable', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(null);
      doppel.pageHeaders[_css] = {'Cache-Control': 'no-store, no-cache, must-revalidate'};
      await login();
      await zugang.checkPrintPreparation();
      expect(printLines().single, contains('vorläufiges Stylesheet'));
      expect(zugang.printPreparationState.value!.cssChecked, isFalse);
    });

    test('a stylesheet that is not cacheable but has the marks counts', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      doppel.pageHeaders[_css] = {'Cache-Control': 'no-cache'};
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.current);
    });

    test('checking again reads the login page again and sees the new version', () async {
      doppel.loginPageExtra += _script(null);
      doppel.seiten[_css] = (_) => _stylesheet(0);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.outdated);
      doppel.loginPageExtra = '<link rel="stylesheet" href="${doppel.basis}$_css">${_script(printPreparationVersion)}';
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await zugang.checkPrintPreparation(rereadLoginPage: true);
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.current);
      expect(printLines(), hasLength(2), reason: 'genau eine Zeile je Prüfung');
    });

    test('checking again after the session expired still reads the anonymous login page', () async {
      doppel.loginPageExtra += _script(null);
      doppel.seiten[_css] = (_) => _stylesheet(0);
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.outdated);
      // The session is gone: the login page shows the login form, and still
      // carries the additional HTML.
      zugang.sitzungVerwerfen();
      doppel.loginPageExtra =
          '<link rel="stylesheet" href="${doppel.basis}$_css">${_script(printPreparationVersion)}';
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await zugang.checkPrintPreparation(rereadLoginPage: true);
      expect(zugang.printPreparationState.value!.status, PrintPreparationStatus.current);
      expect(printLines().last, startsWith('Druckaufbereitung Version $printPreparationVersion eingerichtet'));
      expect(
        protokoll.eintraege.map((e) => e.text),
        isNot(contains(contains('zeigt die login page not'))),
      );
    });

    test('a stylesheet with absurd content never throws, it is "not checkable"', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      // A version too large for an int, then an escape beyond U+10FFFF.
      doppel.seiten[_css] = (_) => ':root{--ab-version:99999999999999999999;--ab-logo:url(x.png)}';
      await login();
      await zugang.checkPrintPreparation();
      var state = zugang.printPreparationState.value!;
      expect(state.cssChecked, isFalse);
      expect(printLines().single, contains('Stylesheet nicht prüfbar: FormatException'));

      doppel.seiten[_css] = (_) =>
          ':root{--ab-version:$printPreparationVersion;--ab-logo:url("a\\110000 b");--ab-font-body:"A\\D800 B", serif}';
      await zugang.checkPrintPreparation();
      state = zugang.printPreparationState.value!;
      expect(state.status, PrintPreparationStatus.current);
      expect(state.css!.logoText, 'a\uFFFDb');
      expect(zugang.printPreparationChecking.value, isFalse);
    });

    test('logging out resets the state; without a login nothing happens', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await login();
      await zugang.checkPrintPreparation();
      zugang.abmelden(stillschweigend: true);
      expect(zugang.printPreparationState.value, isNull);
      final before = printLines().length;
      await zugang.checkPrintPreparation();
      expect(printLines(), hasLength(before));
      expect(zugang.printPreparationState.value, isNull);
    });
  });

  group('Moodle logo in original resolution', () {
    String scaledLogoImg() =>
        '<img src="${doppel.basis}/pluginfile.php/1/core_admin/logo/0x200/1700000000/Schul%20logo.png" alt="Logo">';

    test('the check finds the logo on the login page and gives it in original resolution', () async {
      doppel.loginPageExtra += scaledLogoImg();
      await login();
      await zugang.checkPrintPreparation();
      expect(zugang.printPreparationState.value!.moodleLogo?.path, _logo);
    });

    test('checking again takes a new logo; a page without one (already logged in) keeps the known one', () async {
      doppel.loginPageExtra += scaledLogoImg();
      await login();
      await zugang.checkPrintPreparation();
      doppel.loginPageExtra = '<link rel="stylesheet" href="${doppel.basis}$_css">';
      await zugang.checkPrintPreparation(rereadLoginPage: true);
      expect(zugang.printPreparationState.value!.moodleLogo?.path, _logo);

      doppel.loginPageExtra += '<img src="/pluginfile.php/1/core_admin/logocompact/300x300/1800000000/neu.png">';
      await zugang.checkPrintPreparation(rereadLoginPage: true);
      expect(
        zugang.printPreparationState.value!.moodleLogo?.path,
        '/pluginfile.php/1/core_admin/logocompact/0x0/1800000000/neu.png',
      );
    });

    test('after logging out the logo is not loaded', () async {
      doppel.loginPageExtra += scaledLogoImg();
      doppel.files[_logo] = _png;
      await login();
      await zugang.checkPrintPreparation();
      final logo = zugang.printPreparationState.value!.moodleLogo!;
      zugang.abmelden(stillschweigend: true);
      final check = await zugang.fetchMoodleLogo(logo);
      expect(check, isA<MoodleLogoUnavailable>());
      expect(protokoll.eintraege.map((e) => e.text), isNot(contains(contains('GET $_logo'))));
      expect(zugang.printPreparationState.value, isNull);
    });

    test('loading the original: the image with its height, the request in the log', () async {
      doppel.loginPageExtra += scaledLogoImg();
      doppel.files[_logo] = _png;
      await login();
      await zugang.checkPrintPreparation();
      final check = await zugang.fetchMoodleLogo(zugang.printPreparationState.value!.moodleLogo!);
      expect(check, isA<MoodleLogoImage>());
      expect((check as MoodleLogoImage).heightPx, 300);
      expect(check.warnings, isEmpty);
      expect(protokoll.eintraege.map((e) => e.text), contains(contains('GET $_logo')));
    });

    test('a logo Moodle does not deliver is reported with its status', () async {
      doppel.loginPageExtra += scaledLogoImg();
      await login();
      await zugang.checkPrintPreparation();
      final check = await zugang.fetchMoodleLogo(zugang.printPreparationState.value!.moodleLogo!);
      expect(check, isA<MoodleLogoUnavailable>());
      expect((check as MoodleLogoUnavailable).message, contains('404'));
    });

    test('a logo above the limit is not read to the end', () async {
      doppel.loginPageExtra += scaledLogoImg();
      doppel.files[_logo] = [..._png, ...List.filled(moodleLogoMaxBytes, 0)];
      await login();
      await zugang.checkPrintPreparation();
      final check = await zugang.fetchMoodleLogo(zugang.printPreparationState.value!.moodleLogo!);
      expect((check as MoodleLogoUnavailable).message, contains('zu groß'));
    });
  });

  group('triggers', () {
    test('the login of the test helper (like the silent re-login) does not check by itself', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await login();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(zugang.printPreparationState.value, isNull);
      expect(printLines(), isEmpty);
    });

    test('the silent re-login after an expired session does not check', () async {
      doppel.loginPageExtra += _script(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      doppel.seiten['/course/view.php?id=12'] = (_) => 'ZZ';
      await login();
      zugang.sitzungVerwerfen();
      await zugang.lesen('/course/view.php?id=12');
      expect(protokoll.eintraege.map((e) => e.text), contains(contains('Sitzung abgelaufen')));
      expect(printLines(), isEmpty);
      expect(zugang.printPreparationState.value, isNull);
    });
  });

  group('allowlist', () {
    test('the theme stylesheet is allowed for the app, not for plugins', () {
      final z = MoodleZugang(Protokoll());
      final u = Uri.parse('https://moodle.schule.example$_css');
      expect(z.erlaubt('GET', u), isTrue);
      expect(z.erlaubtZumLesen(u), isFalse);
    });

    test('the Moodle logo in original resolution is allowed for the app and plugins, under its own purpose', () {
      final z = MoodleZugang(Protokoll());
      final logo = Uri.parse('https://moodle.schule.example$_logo');
      expect(z.erlaubt('GET', logo), isTrue);
      expect(z.erlaubtZumLesen(logo), isTrue);
      // The narrow rule comes before the general one for files.
      String purpose(String path) =>
          z.positivliste.firstWhere((e) => e.methode == 'GET' && RegExp(e.pfad).hasMatch(path)).zweck;
      expect(purpose(logo.path), 'Moodle-Logo für die Druckaufbereitung');
      expect(purpose('/pluginfile.php/1/core_admin/logo/0x200/1/a.png'), 'Datei im Kurs');
    });
  });
}
