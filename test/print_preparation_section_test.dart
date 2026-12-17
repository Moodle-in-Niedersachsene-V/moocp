// The category „Druckaufbereitung“ of the settings (E44): the state, the
// inputs, the prefill from the instance, the two snippets and their copying.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/plattform/zwischenablage.dart';
import 'package:moocp/print_preparation/fonts.dart';
import 'package:moocp/print_preparation/logo.dart';
import 'package:moocp/print_preparation/snippets.dart';
import 'package:moocp/print_preparation/state.dart';
import 'package:moocp/print_preparation_section.dart';

/// A 1x1 PNG: a real image for the preview, but far below 200 px.
final _png1 = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// A PNG header claiming [height] pixels, padded to [size] bytes (the check
/// reads only the header; the preview shows its error text).
List<int> _pngClaiming(int height, int size) {
  final b = List<int>.filled(size, 0);
  b.setRange(0, 8, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  b.setRange(12, 16, 'IHDR'.codeUnits);
  b[19] = 200; // width
  b[20] = (height >> 24) & 0xFF;
  b[21] = (height >> 16) & 0xFF;
  b[22] = (height >> 8) & 0xFF;
  b[23] = height & 0xFF;
  return b;
}

String _asset(String path) => File(path).readAsStringSync();

Future<String> _template(String asset) async => _asset(asset);

PrintPreparationState _state({
  required int version,
  String? school,
  Logo? logo,
  String? bodyFont,
  String? headFont,
  bool courseWithSection = true,
  int expected = 1,
  MoodleLogo? moodleLogo,
}) {
  final script = StringBuffer('<div id="ab-print-root"></div><script>');
  if (version > 0) script.write('var AB_VERSION = $version;');
  if (school != null) script.write('var SCHULE = "${escapeJsString(school)}";');
  script.write('var THEMA_MIT_ABSCHNITT = $courseWithSection;</script>');
  final css = StringBuffer(':root{');
  if (version > 0) css.write('--ab-version:$version;');
  if (logo != null) css.write('--ab-logo:url("${logo.cssValue}");');
  if (bodyFont != null) css.write('--ab-font-body:$bodyFont;');
  if (headFont != null) css.write('--ab-font-head:$headFont;');
  css.write('}');
  return evaluate(
    scriptFindingIn(script.toString()),
    CssRead(cssFindingIn(css.toString())),
    expected,
    moodleLogo: moodleLogo,
  );
}

final _instance = Instanzadresse.ausEingabe('https://moodle.schule.example')!;

/// The logo the login page of the made-up instance shows, in original size.
final _moodleLogo = moodleLogoIn(
  '<img src="https://moodle.schule.example/pluginfile.php/1/core_admin/logo/0x200/1700000000/schullogo.png">',
  _instance,
)!;
const _moodleLogoOriginal =
    'https://moodle.schule.example/pluginfile.php/1/core_admin/logo/0x0/1700000000/schullogo.png';

void main() {
  late List<String> copied;
  late List<String> unexpectedHtml;
  late int rechecked;

  setUp(() {
    copied = [];
    unexpectedHtml = [];
    rechecked = 0;
  });

  Zwischenablage clipboard() => Zwischenablage(
    mitHtml: false,
    text: (t) async => copied.add(t),
    html: (t, h) {
      unexpectedHtml.add(h);
      return true;
    },
  );

  Future<PrintPreparationInput> pump(
    WidgetTester tester, {
    PrintPreparationState? state,
    PrintPreparationInput? input,
    ValueNotifier<PrintPreparationState?>? stateNotifier,
    bool loggedIn = false,
    String? theme,
    Instanzadresse? instance,
    Future<void> Function()? searchUpdates,
    LogoFilePicker? pickLogo,
    Future<List<String>> Function()? fonts,
    Future<MoodleLogoCheck> Function(MoodleLogo logo)? fetchMoodleLogo,
    double width = 1000,
    double height = 1600,
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.reset);
    final e = input ?? PrintPreparationInput();
    final notifier = stateNotifier ?? ValueNotifier<PrintPreparationState?>(state);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrintPreparationSection(
              input: e,
              state: notifier,
              checking: ValueNotifier(false),
              loadTemplate: _template,
              loadFonts: fonts ?? () async => const [],
              clipboard: clipboard(),
              recheck: loggedIn ? () async => rechecked++ : null,
              themeStylesheet: theme,
              instance: instance,
              searchUpdates: searchUpdates,
              pickLogoFile: pickLogo ?? (_) async => null,
              fetchMoodleLogo: fetchMoodleLogo,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return e;
  }

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  LogoFilePicker pngPicker([List<int>? bytes]) =>
      (_) async {
        final content = bytes ?? _png1;
        return PickedLogoFile('logo.png', content.length, () async => content);
      };

  testWidgets('without a login: unknown state, no button, no snippets', (tester) async {
    await pump(tester);
    expect(find.textContaining('Erst nach der Anmeldung bekannt'), findsOneWidget);
    expect(find.byKey(const Key('print-recheck')), findsNothing);
    expect(find.byKey(const Key('print-html-snippet')), findsNothing);
    expect(find.text('Für die Moodle-Administration'), findsOneWidget);
    expect(field(tester, 'print-school-name'), isEmpty);
  });

  testWidgets('„Erneut prüfen“ asks the instance again', (tester) async {
    await pump(tester, state: _state(version: 1, school: 'Muster-Schule'), loggedIn: true);
    await tester.tap(find.byKey(const Key('print-recheck')));
    await tester.pump();
    expect(rechecked, 1);
  });

  testWidgets('the state sentence names found and expected version', (tester) async {
    await pump(tester, state: _state(version: 0, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
    expect(
      tester.widget<Text>(find.byKey(const Key('print-state'))).data,
      allOf(contains('Veraltet'), contains('Version 0'), contains('Version 1')),
    );
  });

  testWidgets('prefilled from version 0: name, switches, logo and the old Futura chain', (tester) async {
    final state = _state(
      version: 0,
      school: 'Muster-Schule',
      logo: LogoFile('image/png', _png1),
      courseWithSection: false,
      bodyFont: futuraBodyChain,
      headFont: futuraHeadChain,
    );
    await pump(tester, state: state);
    expect(field(tester, 'print-school-name'), 'Muster-Schule');
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('print-course-section'))).value, isFalse);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('print-ask-orientation'))).value, isTrue);
    expect(field(tester, 'print-font-body'), futuraFontLabel);
    expect(field(tester, 'print-font-body-chain'), futuraBodyChain);
    expect(find.byKey(const Key('print-logo-preview')), findsOneWidget);
    // The snippet carries what was read back.
    expect(field(tester, 'print-css-snippet'), contains('Futura Bk BT'));
    expect(field(tester, 'print-html-snippet'), contains('var THEMA_MIT_ABSCHNITT = false;'));
  });

  testWidgets('prefilled from version 1: a snippet made by moocp reads back unchanged', (tester) async {
    const values = PrintPreparationValues(
      schoolName: 'Muster-Schule Großstadt – Außenstelle',
      courseWithSection: true,
      askOrientation: false,
    );
    final bodyFont = buildFontChain('Calibri');
    final html = htmlSnippet(_asset(printPreparationJsAsset), values);
    final css = cssSnippet(
      _asset(printPreparationCssAsset),
      LogoUrl(Uri.parse('https://bilder.schule.example/logo.png')),
      bodyFont: bodyFont,
      headFont: themeFontChain,
    );
    final state = evaluate(scriptFindingIn(html), CssRead(cssFindingIn(css)), 1);
    expect(state.status, PrintPreparationStatus.current);
    await pump(tester, state: state);
    expect(field(tester, 'print-school-name'), 'Muster-Schule Großstadt – Außenstelle');
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('print-ask-orientation'))).value, isFalse);
    expect(field(tester, 'print-logo-url'), 'https://bilder.schule.example/logo.png');
    expect(field(tester, 'print-font-body'), 'Calibri');
    expect(field(tester, 'print-font-body-chain'), bodyFont);
    expect(field(tester, 'print-font-head'), isEmpty, reason: 'the theme font shows its hint');
    expect(field(tester, 'print-html-snippet'), html);
    expect(field(tester, 'print-css-snippet'), css);
  });

  testWidgets('the snippets appear only with a school name and a valid logo', (tester) async {
    await pump(tester, pickLogo: pngPicker());
    expect(find.byKey(const Key('print-snippets-missing')), findsOneWidget);
    expect(find.byKey(const Key('print-html-snippet')), findsNothing);

    await tester.enterText(find.byKey(const Key('print-school-name')), 'Muster-Schule');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-html-snippet')), findsNothing, reason: 'the logo is missing');

    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-html-snippet')), findsOneWidget);
    expect(find.byKey(const Key('print-css-snippet')), findsOneWidget);
    expect(field(tester, 'print-html-snippet'), contains('var SCHULE = "Muster-Schule";'));
    expect(field(tester, 'print-css-snippet'), contains('data:image/png;base64,'));
    // Default fonts: the theme font.
    expect(field(tester, 'print-css-snippet'), contains('--ab-font-body: $themeFontChain;'));
    expect(find.textContaining('Zusätzliches HTML'), findsOneWidget);
  });

  testWidgets('copying puts the plain text on the clipboard, without HTML, and says so', (tester) async {
    await pump(tester, state: _state(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
    await tester.ensureVisible(find.byKey(const Key('print-html-copy')));
    await tester.tap(find.byKey(const Key('print-html-copy')));
    await tester.pumpAndSettle();
    expect(copied, hasLength(1));
    expect(copied.single, startsWith('<!-- BEGINN moocp-Druckaufbereitung, Version 1'));
    expect(unexpectedHtml, isEmpty);
    expect(find.byKey(const Key('print-html-copied')), findsOneWidget);
    expect(find.byKey(const Key('print-css-copied')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('print-css-copy')));
    await tester.tap(find.byKey(const Key('print-css-copy')));
    await tester.pumpAndSettle();
    expect(copied.last, startsWith('/* BEGINN moocp-Druckaufbereitung, Version 1'));
    expect(find.byKey(const Key('print-css-copied')), findsOneWidget);
  });

  testWidgets('an http address is refused and gives no snippet', (tester) async {
    final e = await pump(tester);
    await tester.enterText(find.byKey(const Key('print-school-name')), 'Muster-Schule');
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('print-logo-url')), 'http://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    expect(find.textContaining('https://'), findsWidgets);
    expect(find.text('Die Adresse muss mit https:// beginnen.'), findsOneWidget);
    expect(e.logo(null), isNull);
    expect(find.byKey(const Key('print-html-snippet')), findsNothing);
  });

  testWidgets('an address on another server warns about the IP address; one on the instance does not', (tester) async {
    final instanz = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
    await pump(tester, instance: instanz);
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('print-logo-url')), 'https://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    final warnung = find.byKey(const Key('print-logo-privacy'));
    expect(warnung, findsOneWidget);
    expect(find.textContaining('bilder.schule.example'), findsWidgets);
    expect(find.textContaining('IP-Adresse der druckenden Person'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('print-logo-url')), 'https://moodle.schule.example/pluginfile.php/1/logo.png');
    await tester.pumpAndSettle();
    expect(warnung, findsNothing);
  });

  testWidgets('a file from 50 KB on gets a warning, one over 1 MB is refused', (tester) async {
    LogoFilePicker picker = pngPicker(_pngClaiming(300, 60 * 1024));
    final e = await pump(tester, pickLogo: (c) => picker(c));
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-logo-warning')), findsOneWidget);
    expect(find.textContaining('60 KB'), findsWidgets);
    expect(e.logo(null), isNotNull, reason: 'a warning does not refuse');

    picker = pngPicker(_pngClaiming(300, 1024 * 1024 + 1));
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-logo-error')), findsOneWidget);
    expect(e.logo(null), isNull);
  });

  testWidgets('a file far over 1 MB is refused by its size without being read', (tester) async {
    var read = false;
    final e = await pump(
      tester,
      pickLogo: (_) async => PickedLogoFile('riesig.png', 200 * 1024 * 1024, () async {
        read = true;
        return const <int>[];
      }),
    );
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(read, isFalse);
    expect(find.byKey(const Key('print-logo-error')), findsOneWidget);
    expect(find.textContaining('zu groß'), findsOneWidget);
    expect(e.logo(null), isNull);
  });

  testWidgets('a file that cannot be read says so', (tester) async {
    await pump(
      tester,
      pickLogo: (_) async => PickedLogoFile('logo.png', 100, () async => throw const FileSystemException('x')),
    );
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(find.text('Die Datei ließ sich nicht lesen.'), findsOneWidget);
  });

  testWidgets('a large logo is shown shortened in the CSS field, but copied whole', (tester) async {
    final bytes = _pngClaiming(300, 400 * 1024);
    final e = await pump(tester, pickLogo: pngPicker(bytes));
    await tester.enterText(find.byKey(const Key('print-school-name')), 'Muster-Schule');
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    final shown = field(tester, 'print-css-snippet');
    expect(shown.length, lessThan(20000), reason: "template and a shortened logo only");
    expect(shown, contains('data:image/png;base64,'));
    expect(shown, contains('(400 KB)'));
    expect(find.textContaining('Das Logo ist hier gekürzt'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('print-css-copy')));
    await tester.tap(find.byKey(const Key('print-css-copy')));
    await tester.pumpAndSettle();
    final whole = copied.single;
    expect(whole, contains((e.logo(null)! as LogoFile).cssValue));
    expect(whole.length, greaterThan(500 * 1024));
    expect(shown, isNot(whole));

    // Typing in the other field keeps the very same snippet text.
    await tester.enterText(find.byKey(const Key('print-school-name')), 'Andere Schule');
    await tester.pumpAndSettle();
    expect(field(tester, 'print-css-snippet'), shown);
    await tester.tap(find.byKey(const Key('print-css-copy')));
    await tester.pumpAndSettle();
    expect(copied.last, whole);
  });

  testWidgets('a small raster image gets the hint about its height', (tester) async {
    await pump(tester, pickLogo: pngPicker());
    await tester.tap(find.byKey(const Key('print-logo-pick')));
    await tester.pumpAndSettle();
    expect(find.textContaining('nur 1 Pixel hoch'), findsOneWidget);
    expect(find.byKey(const Key('print-logo-preview')), findsOneWidget);
  });

  testWidgets('the placement hint names Boost, or the theme of another stylesheet', (tester) async {
    final state = _state(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    await pump(tester, state: state, theme: '/theme/styles.php/boost/1700000000_1/all');
    expect(find.textContaining('Designs > Boost > Erweiterte Einstellungen > Raw SCSS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, state: state, theme: '/theme/styles.php/moove/1700000000_1/all');
    expect(find.textContaining('Themes „moove“'), findsOneWidget);
    expect(find.textContaining('Raw SCSS'), findsNothing);
  });

  testWidgets('a newer version on the instance hides the snippets and offers the search', (tester) async {
    var gesucht = 0;
    final state = _state(version: 2, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    expect(state.status, PrintPreparationStatus.newer);
    await pump(tester, state: state, searchUpdates: () async => gesucht++);
    expect(find.text('Erst moocp aktualisieren'), findsOneWidget);
    expect(find.byKey(const Key('print-html-snippet')), findsNothing);
    expect(find.byKey(const Key('print-css-snippet')), findsNothing);
    expect(find.byKey(const Key('print-school-name')), findsNothing);
    await tester.tap(find.byKey(const Key('print-search-updates')));
    await tester.pump();
    expect(gesucht, 1);
  });

  testWidgets('newer without a way to search: text only, no button', (tester) async {
    await pump(tester, state: _state(version: 2, school: 'Muster-Schule'));
    expect(find.text('Erst moocp aktualisieren'), findsOneWidget);
    expect(find.byKey(const Key('print-search-updates')), findsNothing);
  });

  group('fonts', () {
    Future<void> choose(WidgetTester tester, String key, String typed, String option) async {
      await tester.enterText(find.byKey(Key(key)), typed);
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    testWidgets('both start with the font of the Moodle theme', (tester) async {
      await pump(tester);
      expect(field(tester, 'print-font-body-chain'), themeFontChain);
      expect(field(tester, 'print-font-head-chain'), themeFontChain);
    });

    testWidgets('choosing a suggestion builds the chain with the metric-compatible fonts', (tester) async {
      await pump(tester);
      await choose(tester, 'print-font-body', 'Aria', 'Arial');
      expect(field(tester, 'print-font-body-chain'), '"Arial", "Liberation Sans", "Arimo", sans-serif');
      expect(field(tester, 'print-font-head-chain'), themeFontChain, reason: 'the other font is untouched');
      expect(find.byKey(const Key('print-font-body-kind')), findsNothing, reason: 'Arial is known');
    });

    testWidgets('the fonts installed on this computer are suggested too', (tester) async {
      await pump(tester, fonts: () async => const ['Zeitgeist Grotesk']);
      await choose(tester, 'print-font-head', 'Zeitg', 'Zeitgeist Grotesk');
      expect(field(tester, 'print-font-head-chain'), '"Zeitgeist Grotesk", sans-serif');
    });

    testWidgets('an unknown font asks for its kind; the chain follows the choice', (tester) async {
      await pump(tester);
      await tester.enterText(find.byKey(const Key('print-font-body')), 'Schulschrift Mustermann');
      await tester.pumpAndSettle();
      expect(field(tester, 'print-font-body-chain'), '"Schulschrift Mustermann", sans-serif');
      expect(find.byKey(const Key('print-font-body-kind')), findsOneWidget);
      await tester.tap(find.text('Mit Serifen'));
      await tester.pumpAndSettle();
      expect(field(tester, 'print-font-body-chain'), '"Schulschrift Mustermann", serif');
    });

    testWidgets('the Futura style puts the old chain in', (tester) async {
      await pump(tester);
      await choose(tester, 'print-font-body', 'Futura', futuraFontLabel);
      expect(field(tester, 'print-font-body-chain'), futuraBodyChain);
    });

    testWidgets('the Futura style of the headings is the light weight chain', (tester) async {
      await pump(tester);
      await choose(tester, 'print-font-head', 'Futura', futuraFontLabel);
      expect(field(tester, 'print-font-head-chain'), futuraHeadChain);
      expect(field(tester, 'print-font-body-chain'), themeFontChain);
    });

    testWidgets('an invalid chain shows its error and gives no snippet', (tester) async {
      await pump(tester, state: _state(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
      expect(find.byKey(const Key('print-html-snippet')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('print-font-body-chain')), '"Arial"; } body { x');
      await tester.pumpAndSettle();
      expect(find.textContaining('nicht enthalten'), findsOneWidget);
      expect(find.byKey(const Key('print-html-snippet')), findsNothing);
      expect(find.byKey(const Key('print-snippets-missing')), findsOneWidget);
    });

    testWidgets('a name with forbidden characters is refused at the field', (tester) async {
      await pump(tester);
      await tester.enterText(find.byKey(const Key('print-font-body')), 'Arial";x');
      await tester.pumpAndSettle();
      expect(find.textContaining('Ein Schriftname darf nur'), findsOneWidget);
    });

    testWidgets('the warning about installed fonts is shown', (tester) async {
      await pump(tester);
      expect(
        find.textContaining('auf allen Rechnern installiert sein, an denen gedruckt wird'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('print-font-body-preview')), findsOneWidget);
    });
  });

  testWidgets('what is typed stays when the section is built again', (tester) async {
    final e = await pump(tester);
    await tester.enterText(find.byKey(const Key('print-school-name')), 'Muster-Schule');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await pump(tester, input: e);
    expect(field(tester, 'print-school-name'), 'Muster-Schule');
  });

  testWidgets('the state that arrives later prefills once, but not over typed text', (tester) async {
    final notifier = ValueNotifier<PrintPreparationState?>(null);
    await pump(tester, stateNotifier: notifier);
    notifier.value = _state(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    await tester.pumpAndSettle();
    expect(field(tester, 'print-school-name'), 'Muster-Schule');

    await tester.enterText(find.byKey(const Key('print-school-name')), 'Andere Schule');
    notifier.value = _state(version: 1, school: 'Dritte Schule', logo: LogoFile('image/png', _png1));
    await tester.pumpAndSettle();
    expect(field(tester, 'print-school-name'), 'Andere Schule');
  });

  testWidgets('at 200 % text size and a narrow window nothing overflows', (tester) async {
    await pump(
      tester,
      state: _state(version: 0, school: 'Muster-Schule', logo: LogoFile('image/png', _png1), bodyFont: futuraBodyChain),
      loggedIn: true,
      width: 500,
      height: 6000,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('print-logo-url')), 'https://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('Moodle logo in original resolution', () {
    testWidgets('a logo on the login page is the default: preview, height, its address in the CSS snippet',
        (tester) async {
      final fetched = <MoodleLogo>[];
      final e = await pump(
        tester,
        state: _state(version: 1, school: 'Muster-Schule', moodleLogo: _moodleLogo),
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: (logo) async {
          fetched.add(logo);
          return checkMoodleLogoImage(_pngClaiming(300, 2048));
        },
      );
      expect(e.logoMode, LogoMode.moodle);
      expect(fetched, [_moodleLogo], reason: 'loaded once for the preview');
      expect(find.byKey(const Key('print-moodle-logo-preview')), findsOneWidget);
      expect(find.textContaining('300 Pixel'), findsOneWidget);
      expect(find.textContaining('Logo der Moodle-Seite'), findsOneWidget);
      expect(find.byKey(const Key('print-logo-privacy')), findsNothing);
      expect(field(tester, 'print-css-snippet'), contains('url("$_moodleLogoOriginal")'));
    });

    testWidgets('a logo moocp cannot load is reported; the snippets come all the same', (tester) async {
      await pump(
        tester,
        state: _state(version: 1, school: 'Muster-Schule', moodleLogo: _moodleLogo),
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: (_) async => const MoodleLogoUnavailable('Moodle liefert das Logo nicht (Status 404).'),
      );
      expect(find.byKey(const Key('print-moodle-logo-error')), findsOneWidget);
      expect(find.textContaining('Status 404'), findsOneWidget);
      expect(find.textContaining('bleibt die Stelle für das Logo leer'), findsOneWidget);
      expect(field(tester, 'print-css-snippet'), contains(_moodleLogoOriginal));
    });

    testWidgets('a failed load is tried again with the next check, not on a change of category', (tester) async {
      var calls = 0;
      final notifier = ValueNotifier<PrintPreparationState?>(
        _state(version: 1, school: 'Muster-Schule', moodleLogo: _moodleLogo),
      );
      Future<MoodleLogoCheck> fetch(MoodleLogo _) async => ++calls == 1
          ? const MoodleLogoUnavailable('Das Logo ließ sich nicht laden (SocketException).')
          : checkMoodleLogoImage(_pngClaiming(300, 2048));
      final e = await pump(
        tester,
        stateNotifier: notifier,
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: fetch,
      );
      expect(find.byKey(const Key('print-moodle-logo-error')), findsOneWidget);
      await pump(tester, stateNotifier: notifier, input: e, loggedIn: true, instance: _instance, fetchMoodleLogo: fetch);
      expect(calls, 1);
      notifier.value = _state(version: 1, school: 'Muster-Schule', moodleLogo: _moodleLogo);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byKey(const Key('print-moodle-logo-preview')), findsOneWidget);
    });

    testWidgets('without a logo on the login page the choice is not offered', (tester) async {
      final e = await pump(
        tester,
        state: _state(version: 1, school: 'Muster-Schule'),
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: (_) async => fail('nothing to load'),
      );
      expect(e.logoMode, LogoMode.file);
      final buttons = tester.widget<SegmentedButton<LogoMode>>(find.byKey(const Key('print-logo-mode')));
      expect(buttons.segments.firstWhere((b) => b.value == LogoMode.moodle).enabled, isFalse);
      expect(find.textContaining('zeigt Moodle kein Logo'), findsOneWidget);
    });

    testWidgets('a Moodle logo already in the stylesheet is read back as such', (tester) async {
      final e = await pump(
        tester,
        state: _state(version: 1, school: 'Muster-Schule', logo: LogoUrl(Uri.parse(_moodleLogoOriginal))),
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: (_) async => checkMoodleLogoImage(_pngClaiming(300, 2048)),
      );
      expect(e.logoMode, LogoMode.moodle);
      expect(e.logo(_instance)?.cssValue, _moodleLogoOriginal);
    });

    testWidgets('a logo file in the stylesheet stays the choice, even with a Moodle logo', (tester) async {
      final e = await pump(
        tester,
        state: _state(
          version: 1,
          school: 'Muster-Schule',
          logo: LogoFile('image/png', _pngClaiming(300, 2048)),
          moodleLogo: _moodleLogo,
        ),
        loggedIn: true,
        instance: _instance,
        fetchMoodleLogo: (_) async => checkMoodleLogoImage(_pngClaiming(300, 2048)),
      );
      expect(e.logoMode, LogoMode.file);
      await tester.tap(find.text('Moodle-Logo'));
      await tester.pumpAndSettle();
      expect(field(tester, 'print-css-snippet'), contains(_moodleLogoOriginal));
    });
  });

  testWidgets('the main controls have a label for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      state: _state(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)),
      loggedIn: true,
    );
    expect(find.bySemanticsLabel('HTML-Snippet kopieren'), findsOneWidget);
    expect(find.bySemanticsLabel('CSS-Snippet kopieren'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Schulname')), findsWidgets);
    expect(find.bySemanticsLabel('Erneut prüfen'), findsOneWidget);
    handle.dispose();
  });
}
