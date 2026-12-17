// The print preparation (E44): the app reads the script on the login page and
// the theme's stylesheet, compares with the version it ships and reports that
// in one log line. Against the Moodle double.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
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

void main() {
  late MoodleDoppel doppel;
  late Protokoll protokoll;
  late MoodleZugang zugang;

  setUp(() async {
    doppel = MoodleDoppel();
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
  });
}
