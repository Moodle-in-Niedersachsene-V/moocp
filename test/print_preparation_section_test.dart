// The category „Druckaufbereitung“ of the settings (E44): the state, the
// inputs, the prefill from the instance, the two snippets and their copying.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/plattform/zwischenablage.dart';
import 'package:moocp/print_preparation/fonts.dart';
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

Future<String> _vorlage(String asset) async => _asset(asset);

PrintPreparationState _stand({
  required int version,
  String? school,
  Logo? logo,
  String? bodyFont,
  String? headFont,
  bool courseWithSection = true,
  int expected = 1,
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
  );
}

void main() {
  late List<String> kopiert;
  late List<String> unerwarteteHtml;
  late int geprueft;

  setUp(() {
    kopiert = [];
    unerwarteteHtml = [];
    geprueft = 0;
  });

  Zwischenablage zwischenablage() => Zwischenablage(
    mitHtml: false,
    text: (t) async => kopiert.add(t),
    html: (t, h) {
      unerwarteteHtml.add(h);
      return true;
    },
  );

  Future<PrintPreparationInput> pumpen(
    WidgetTester tester, {
    PrintPreparationState? stand,
    PrintPreparationInput? eingabe,
    ValueNotifier<PrintPreparationState?>? standNotifier,
    bool anmeldung = false,
    String? theme,
    Instanzadresse? instanz,
    Future<void> Function()? nachUpdatesSuchen,
    LogoDateiWahl? logoDatei,
    Future<List<String>> Function()? schriften,
    double breite = 1000,
    double hoehe = 1600,
    double textFaktor = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(breite, hoehe);
    addTearDown(tester.view.reset);
    final e = eingabe ?? PrintPreparationInput();
    final notifier = standNotifier ?? ValueNotifier<PrintPreparationState?>(stand);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textFaktor)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrintPreparationSection(
              eingabe: e,
              stand: notifier,
              prueft: ValueNotifier(false),
              vorlagenLaden: _vorlage,
              schriftenLaden: schriften ?? () async => const [],
              zwischenablage: zwischenablage(),
              erneutPruefen: anmeldung ? () async => geprueft++ : null,
              themeStylesheet: theme,
              instanz: instanz,
              nachUpdatesSuchen: nachUpdatesSuchen,
              logoDateiWaehlen: logoDatei ?? (_) async => null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return e;
  }

  String feld(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  LogoDateiWahl pngWahl([List<int>? bytes]) =>
      (_) async => LogoDatei('logo.png', bytes ?? _png1);

  testWidgets('without a login: unknown state, no button, no snippets', (tester) async {
    await pumpen(tester);
    expect(find.textContaining('Erst nach der Anmeldung bekannt'), findsOneWidget);
    expect(find.byKey(const Key('druck-erneut-pruefen')), findsNothing);
    expect(find.byKey(const Key('druck-html-snippet')), findsNothing);
    expect(find.text('Für die Moodle-Administration'), findsOneWidget);
    expect(feld(tester, 'druck-schulname'), isEmpty);
  });

  testWidgets('„Erneut prüfen“ asks the instance again', (tester) async {
    await pumpen(tester, stand: _stand(version: 1, school: 'Muster-Schule'), anmeldung: true);
    await tester.tap(find.byKey(const Key('druck-erneut-pruefen')));
    await tester.pump();
    expect(geprueft, 1);
  });

  testWidgets('the state sentence names found and expected version', (tester) async {
    await pumpen(tester, stand: _stand(version: 0, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
    expect(
      tester.widget<Text>(find.byKey(const Key('druck-zustand'))).data,
      allOf(contains('Veraltet'), contains('Version 0'), contains('Version 1')),
    );
  });

  testWidgets('prefilled from version 0: name, switches, logo and the old Futura chain', (tester) async {
    final stand = _stand(
      version: 0,
      school: 'Muster-Schule',
      logo: LogoFile('image/png', _png1),
      courseWithSection: false,
      bodyFont: futuraChain,
      headFont: futuraChain,
    );
    await pumpen(tester, stand: stand);
    expect(feld(tester, 'druck-schulname'), 'Muster-Schule');
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('druck-kopfzeile'))).value, isFalse);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('druck-ausrichtung'))).value, isTrue);
    expect(feld(tester, 'druck-schrift-text'), futuraFontLabel);
    expect(feld(tester, 'druck-schrift-text-kette'), futuraChain);
    expect(find.byKey(const Key('druck-logo-vorschau')), findsOneWidget);
    // The snippet carries what was read back.
    expect(feld(tester, 'druck-css-snippet'), contains('Futura Bk BT'));
    expect(feld(tester, 'druck-html-snippet'), contains('var THEMA_MIT_ABSCHNITT = false;'));
  });

  testWidgets('prefilled from version 1: a snippet made by moocp reads back unchanged', (tester) async {
    final values = PrintPreparationValues(
      schoolName: 'Muster-Schule Großstadt – Außenstelle',
      courseWithSection: true,
      askOrientation: false,
      logo: LogoUrl(Uri.parse('https://bilder.schule.example/logo.png')),
      bodyFont: buildFontChain('Calibri'),
      headFont: themeFontChain,
    );
    final html = htmlSnippet(_asset(printPreparationJsAsset), values);
    final css = cssSnippet(
      _asset(printPreparationCssAsset),
      values.logo,
      bodyFont: values.bodyFont,
      headFont: values.headFont,
    );
    final stand = evaluate(scriptFindingIn(html), CssRead(cssFindingIn(css)), 1);
    expect(stand.status, PrintPreparationStatus.current);
    await pumpen(tester, stand: stand);
    expect(feld(tester, 'druck-schulname'), 'Muster-Schule Großstadt – Außenstelle');
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('druck-ausrichtung'))).value, isFalse);
    expect(feld(tester, 'druck-logo-url'), 'https://bilder.schule.example/logo.png');
    expect(feld(tester, 'druck-schrift-text'), 'Calibri');
    expect(feld(tester, 'druck-schrift-text-kette'), values.bodyFont);
    expect(feld(tester, 'druck-schrift-ueberschrift'), isEmpty, reason: 'the theme font shows its hint');
    expect(feld(tester, 'druck-html-snippet'), html);
    expect(feld(tester, 'druck-css-snippet'), css);
  });

  testWidgets('the snippets appear only with a school name and a valid logo', (tester) async {
    await pumpen(tester, logoDatei: pngWahl());
    expect(find.byKey(const Key('druck-snippets-fehlen')), findsOneWidget);
    expect(find.byKey(const Key('druck-html-snippet')), findsNothing);

    await tester.enterText(find.byKey(const Key('druck-schulname')), 'Muster-Schule');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('druck-html-snippet')), findsNothing, reason: 'the logo is missing');

    await tester.tap(find.byKey(const Key('druck-logo-waehlen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('druck-html-snippet')), findsOneWidget);
    expect(find.byKey(const Key('druck-css-snippet')), findsOneWidget);
    expect(feld(tester, 'druck-html-snippet'), contains('var SCHULE = "Muster-Schule";'));
    expect(feld(tester, 'druck-css-snippet'), contains('data:image/png;base64,'));
    // Default fonts: the theme font.
    expect(feld(tester, 'druck-css-snippet'), contains('--ab-font-body: $themeFontChain;'));
    expect(find.textContaining('Zusätzliches HTML'), findsOneWidget);
  });

  testWidgets('copying puts the plain text on the clipboard, without HTML, and says so', (tester) async {
    await pumpen(tester, stand: _stand(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
    await tester.ensureVisible(find.byKey(const Key('druck-html-kopieren')));
    await tester.tap(find.byKey(const Key('druck-html-kopieren')));
    await tester.pumpAndSettle();
    expect(kopiert, hasLength(1));
    expect(kopiert.single, startsWith('<!-- BEGINN moocp-Druckaufbereitung, Version 1'));
    expect(unerwarteteHtml, isEmpty);
    expect(find.byKey(const Key('druck-html-kopiert')), findsOneWidget);
    expect(find.byKey(const Key('druck-css-kopiert')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('druck-css-kopieren')));
    await tester.tap(find.byKey(const Key('druck-css-kopieren')));
    await tester.pumpAndSettle();
    expect(kopiert.last, startsWith('/* BEGINN moocp-Druckaufbereitung, Version 1'));
    expect(find.byKey(const Key('druck-css-kopiert')), findsOneWidget);
  });

  testWidgets('an http address is refused and gives no snippet', (tester) async {
    final e = await pumpen(tester);
    await tester.enterText(find.byKey(const Key('druck-schulname')), 'Muster-Schule');
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('druck-logo-url')), 'http://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    expect(find.textContaining('https://'), findsWidgets);
    expect(find.text('Die Adresse muss mit https:// beginnen.'), findsOneWidget);
    expect(e.logo(null), isNull);
    expect(find.byKey(const Key('druck-html-snippet')), findsNothing);
  });

  testWidgets('an address on another server warns about the IP address; one on the instance does not', (tester) async {
    final instanz = Instanzadresse.ausEingabe('https://moodle.schule.example')!;
    await pumpen(tester, instanz: instanz);
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('druck-logo-url')), 'https://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    final warnung = find.byKey(const Key('druck-logo-datenschutz'));
    expect(warnung, findsOneWidget);
    expect(find.textContaining('bilder.schule.example'), findsWidgets);
    expect(find.textContaining('IP-Adresse der druckenden Person'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('druck-logo-url')), 'https://moodle.schule.example/pluginfile.php/1/logo.png');
    await tester.pumpAndSettle();
    expect(warnung, findsNothing);
  });

  testWidgets('a file from 50 KB on gets a warning, one over 1 MB is refused', (tester) async {
    LogoDateiWahl wahl = pngWahl(_pngClaiming(300, 60 * 1024));
    final e = await pumpen(tester, logoDatei: (c) => wahl(c));
    await tester.tap(find.byKey(const Key('druck-logo-waehlen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('druck-logo-warnung')), findsOneWidget);
    expect(find.textContaining('60 KB'), findsWidgets);
    expect(e.logo(null), isNotNull, reason: 'a warning does not refuse');

    wahl = pngWahl(_pngClaiming(300, 1024 * 1024 + 1));
    await tester.tap(find.byKey(const Key('druck-logo-waehlen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('druck-logo-fehler')), findsOneWidget);
    expect(e.logo(null), isNull);
  });

  testWidgets('a small raster image gets the hint about its height', (tester) async {
    await pumpen(tester, logoDatei: pngWahl());
    await tester.tap(find.byKey(const Key('druck-logo-waehlen')));
    await tester.pumpAndSettle();
    expect(find.textContaining('nur 1 Pixel hoch'), findsOneWidget);
    expect(find.byKey(const Key('druck-logo-vorschau')), findsOneWidget);
  });

  testWidgets('the placement hint names Boost, or the theme of another stylesheet', (tester) async {
    final stand = _stand(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    await pumpen(tester, stand: stand, theme: '/theme/styles.php/boost/1700000000_1/all');
    expect(find.textContaining('Designs > Boost > Erweiterte Einstellungen > Raw SCSS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pumpen(tester, stand: stand, theme: '/theme/styles.php/moove/1700000000_1/all');
    expect(find.textContaining('Themes „moove“'), findsOneWidget);
    expect(find.textContaining('Raw SCSS'), findsNothing);
  });

  testWidgets('a newer version on the instance hides the snippets and offers the search', (tester) async {
    var gesucht = 0;
    final stand = _stand(version: 2, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    expect(stand.status, PrintPreparationStatus.newer);
    await pumpen(tester, stand: stand, nachUpdatesSuchen: () async => gesucht++);
    expect(find.text('Erst moocp aktualisieren'), findsOneWidget);
    expect(find.byKey(const Key('druck-html-snippet')), findsNothing);
    expect(find.byKey(const Key('druck-css-snippet')), findsNothing);
    expect(find.byKey(const Key('druck-schulname')), findsNothing);
    await tester.tap(find.byKey(const Key('druck-nach-updates')));
    await tester.pump();
    expect(gesucht, 1);
  });

  testWidgets('newer without a way to search: text only, no button', (tester) async {
    await pumpen(tester, stand: _stand(version: 2, school: 'Muster-Schule'));
    expect(find.text('Erst moocp aktualisieren'), findsOneWidget);
    expect(find.byKey(const Key('druck-nach-updates')), findsNothing);
  });

  group('fonts', () {
    Future<void> waehlen(WidgetTester tester, String key, String tippen, String option) async {
      await tester.enterText(find.byKey(Key(key)), tippen);
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    testWidgets('both start with the font of the Moodle theme', (tester) async {
      await pumpen(tester);
      expect(feld(tester, 'druck-schrift-text-kette'), themeFontChain);
      expect(feld(tester, 'druck-schrift-ueberschrift-kette'), themeFontChain);
    });

    testWidgets('choosing a suggestion builds the chain with the metric-compatible fonts', (tester) async {
      await pumpen(tester);
      await waehlen(tester, 'druck-schrift-text', 'Aria', 'Arial');
      expect(feld(tester, 'druck-schrift-text-kette'), '"Arial", "Liberation Sans", "Arimo", sans-serif');
      expect(feld(tester, 'druck-schrift-ueberschrift-kette'), themeFontChain, reason: 'the other font is untouched');
      expect(find.byKey(const Key('druck-schrift-text-art')), findsNothing, reason: 'Arial is known');
    });

    testWidgets('the fonts installed on this computer are suggested too', (tester) async {
      await pumpen(tester, schriften: () async => const ['Zeitgeist Grotesk']);
      await waehlen(tester, 'druck-schrift-ueberschrift', 'Zeitg', 'Zeitgeist Grotesk');
      expect(feld(tester, 'druck-schrift-ueberschrift-kette'), '"Zeitgeist Grotesk", sans-serif');
    });

    testWidgets('an unknown font asks for its kind; the chain follows the choice', (tester) async {
      await pumpen(tester);
      await tester.enterText(find.byKey(const Key('druck-schrift-text')), 'Schulschrift Mustermann');
      await tester.pumpAndSettle();
      expect(feld(tester, 'druck-schrift-text-kette'), '"Schulschrift Mustermann", sans-serif');
      expect(find.byKey(const Key('druck-schrift-text-art')), findsOneWidget);
      await tester.tap(find.text('Mit Serifen'));
      await tester.pumpAndSettle();
      expect(feld(tester, 'druck-schrift-text-kette'), '"Schulschrift Mustermann", serif');
    });

    testWidgets('the Futura style puts the old chain in', (tester) async {
      await pumpen(tester);
      await waehlen(tester, 'druck-schrift-text', 'Futura', futuraFontLabel);
      expect(feld(tester, 'druck-schrift-text-kette'), futuraChain);
    });

    testWidgets('an invalid chain shows its error and gives no snippet', (tester) async {
      await pumpen(tester, stand: _stand(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)));
      expect(find.byKey(const Key('druck-html-snippet')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('druck-schrift-text-kette')), '"Arial"; } body { x');
      await tester.pumpAndSettle();
      expect(find.textContaining('nicht enthalten'), findsOneWidget);
      expect(find.byKey(const Key('druck-html-snippet')), findsNothing);
      expect(find.byKey(const Key('druck-snippets-fehlen')), findsOneWidget);
    });

    testWidgets('a name with forbidden characters is refused at the field', (tester) async {
      await pumpen(tester);
      await tester.enterText(find.byKey(const Key('druck-schrift-text')), 'Arial";x');
      await tester.pumpAndSettle();
      expect(find.textContaining('Ein Schriftname darf nur'), findsOneWidget);
    });

    testWidgets('the warning about installed fonts is shown', (tester) async {
      await pumpen(tester);
      expect(
        find.textContaining('auf allen Rechnern installiert sein, an denen gedruckt wird'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('druck-schrift-text-vorschau')), findsOneWidget);
    });
  });

  testWidgets('what is typed stays when the section is built again', (tester) async {
    final e = await pumpen(tester);
    await tester.enterText(find.byKey(const Key('druck-schulname')), 'Muster-Schule');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await pumpen(tester, eingabe: e);
    expect(feld(tester, 'druck-schulname'), 'Muster-Schule');
  });

  testWidgets('the state that arrives later prefills once, but not over typed text', (tester) async {
    final notifier = ValueNotifier<PrintPreparationState?>(null);
    await pumpen(tester, standNotifier: notifier);
    notifier.value = _stand(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1));
    await tester.pumpAndSettle();
    expect(feld(tester, 'druck-schulname'), 'Muster-Schule');

    await tester.enterText(find.byKey(const Key('druck-schulname')), 'Andere Schule');
    notifier.value = _stand(version: 1, school: 'Dritte Schule', logo: LogoFile('image/png', _png1));
    await tester.pumpAndSettle();
    expect(feld(tester, 'druck-schulname'), 'Andere Schule');
  });

  testWidgets('at 200 % text size and a narrow window nothing overflows', (tester) async {
    await pumpen(
      tester,
      stand: _stand(version: 0, school: 'Muster-Schule', logo: LogoFile('image/png', _png1), bodyFont: futuraChain),
      anmeldung: true,
      breite: 500,
      hoehe: 6000,
      textFaktor: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Adresse (URL)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('druck-logo-url')), 'https://bilder.schule.example/logo.png');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the main controls have a label for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpen(
      tester,
      stand: _stand(version: 1, school: 'Muster-Schule', logo: LogoFile('image/png', _png1)),
      anmeldung: true,
    );
    expect(find.bySemanticsLabel('HTML-Snippet kopieren'), findsOneWidget);
    expect(find.bySemanticsLabel('CSS-Snippet kopieren'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Schulname')), findsWidgets);
    expect(find.bySemanticsLabel('Erneut prüfen'), findsOneWidget);
    handle.dispose();
  });
}
