import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/pruefsumme.dart';
import 'package:moocp/plugin/zustand.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

PluginEintrag _eintrag({
  String ordner = 'beispiel',
  String? pfad,
  String pruefsumme = 'abc123',
  String kurzname = 'beispiel',
  String name = 'Beispiel-Plugin',
  String version = '2.0.0',
  List<String> updateQuellen = const ['beispiel-org/beispiel-plugin', 'zweite-org/alt'],
}) => PluginEintrag(
  ordner: ordner,
  pfad: pfad ?? '/tmp/$ordner',
  beschreibung: PluginBeschreibung(
    name: name,
    kurzname: kurzname,
    version: version,
    schnittstelle: 2,
    programm: 'beispiel',
    herkunft: 'Beispiel-Herkunft',
    updateQuellen: updateQuellen,
  ),
  pruefsumme: pruefsumme,
);

Profil _profil() => Profil(
  kennung: 'standard',
  name: 'Moodle',
  mcpName: 'moodle',
  adresse: 'https://moodle.schule.example',
  port: 19999,
);

Future<(PluginEintrag, Plugins)> _pluginsMit(
  Directory tmp, {
  String ordner = 'beispiel',
  List<String> updateQuellen = const ['beispiel-org/beispiel-plugin', 'zweite-org/alt'],
}) async {
  final pluginOrdner = Directory('${tmp.path}/$ordner')..createSync(recursive: true);
  File('${pluginOrdner.path}/plugin.json').writeAsStringSync('{}');
  final summe = await pluginPruefsumme(pluginOrdner);
  final eintrag = _eintrag(ordner: ordner, pfad: pluginOrdner.path, pruefsumme: summe, updateQuellen: updateQuellen);
  final einstellungen = await Einstellungen.laden(datei: File('${tmp.path}/einstellungen.json'));
  final plugins = Plugins(einstellungen, Protokoll(), [eintrag]);
  await plugins.entscheiden(eintrag, zugestimmt: true, profile: {'standard'});
  return (eintrag, plugins);
}

void main() {
  group('PluginsBereich und Problem-Bericht (Widget-Tests)', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('moocp_plugin_zustand_dialog_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('zeigt in_ordnung, hinweis, problem und markiert nach bis als abgelaufen', (tester) async {
      final (_, plugins) = (await tester.runAsync(() => _pluginsMit(tmp)))!;
      final laufende = LaufendePlugins(Protokoll());
      final bis = DateTime(2026, 12, 15, 15, 30);

      laufende.zustaende.melden(
        'beispiel',
        PluginZustandsmeldung(art: PluginZustandsart.inOrdnung, text: 'Angemeldet', bis: bis),
      );

      var jetzt = DateTime(2026, 12, 15, 15, 0);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [_profil()],
              laufende: laufende,
              jetzt: () => jetzt,
            ),
          ),
        ),
      );

      expect(find.textContaining('In Ordnung'), findsOneWidget);
      expect(find.text('Angemeldet'), findsOneWidget);
      expect(find.textContaining('15:30'), findsOneWidget);
      expect(find.textContaining('abgelaufen'), findsNothing);

      // Nur die Zeit verstreicht (keine zweite Meldung): der Dialog schaltet von selbst um.
      jetzt = DateTime(2026, 12, 15, 15, 31);
      await tester.pump(const Duration(minutes: 31));

      expect(find.textContaining('In Ordnung'), findsOneWidget);
      expect(find.textContaining('abgelaufen'), findsOneWidget);
      expect(find.text('Angemeldet'), findsOneWidget);
    });

    testWidgets('Klick auf Problem öffnet Bericht mit Kopieren und Issue-Tracker-Link', (tester) async {
      final (_, plugins) = (await tester.runAsync(() => _pluginsMit(tmp)))!;
      final laufende = LaufendePlugins(Protokoll());
      laufende.zustaende.melden(
        'beispiel',
        const PluginZustandsmeldung(art: PluginZustandsart.problem, text: 'Fremder Dienst antwortet mit 503.'),
      );

      Uri? geoeffnet;
      String? kopiert;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [_profil()],
              laufende: laufende,
              imBrowserOeffnen: (uri) async => geoeffnet = uri,
              kopieren: (text) async => kopiert = text,
            ),
          ),
        ),
      );

      // „Problem“ steht auch in der Liste links; gemeint sind die Einzelheiten.
      expect(
        find.descendant(of: find.byKey(const Key('plugin-details')), matching: find.textContaining('Problem')),
        findsOneWidget,
      );
      expect(find.text('Fremder Dienst antwortet mit 503.'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('plugin-zustand-beispiel')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('plugin-zustand-beispiel')));
      await tester.pumpAndSettle();

      expect(find.text('Problem: Beispiel-Plugin'), findsOneWidget);
      expect(find.text('https://github.com/beispiel-org/beispiel-plugin/issues'), findsOneWidget);
      expect(find.text('Kopieren'), findsOneWidget);
      expect(find.text('Issue-Tracker öffnen'), findsOneWidget);

      await tester.tap(find.text('Kopieren'));
      await tester.pump();
      expect(kopiert, isNotNull);
      expect(kopiert, contains('Beispiel-Plugin'));
      expect(kopiert, contains('Fremder Dienst antwortet mit 503.'));
      expect(find.text('Kopiert'), findsOneWidget);

      await tester.tap(find.text('Issue-Tracker öffnen'));
      await tester.pump();
      expect(geoeffnet, Uri.parse('https://github.com/beispiel-org/beispiel-plugin/issues'));
    });

    testWidgets('Problem-Bericht ohne Update-Quellen zeigt keinen Issue-Tracker-Link (auch bei App-seitigem Problem)', (
      tester,
    ) async {
      final (eintrag, plugins) = (await tester.runAsync(() => _pluginsMit(tmp, updateQuellen: const [])))!;
      final laufende = LaufendePlugins(Protokoll());
      laufende.zustandSetzen(
        eintrag,
        const PluginZustandsmeldung(
          art: PluginZustandsart.problem,
          text: 'Ungültige Verknüpfung im Plugin-Ordner.',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [_profil()],
              laufende: laufende,
            ),
          ),
        ),
      );

      await tester.ensureVisible(find.byKey(const Key('plugin-zustand-beispiel')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('plugin-zustand-beispiel')));
      await tester.pumpAndSettle();

      expect(find.text('Problem: Beispiel-Plugin'), findsOneWidget);
      expect(find.text('Kopieren'), findsOneWidget);
      expect(find.text('Issue-Tracker öffnen'), findsNothing);
    });

    testWidgets('zeigt nach Ausfall den Zustand und den Knopf „Neu starten“', (tester) async {
      final (eintrag, plugins) = (await tester.runAsync(() => _pluginsMit(tmp)))!;
      var starts = 0;
      final laufende = LaufendePlugins(
        Protokoll(),
        startfrist: const Duration(seconds: 2),
        starter: (_, _, {required umgebung, required arbeitsordner}) {
          starts++;
          return Process.start(Platform.resolvedExecutable, ['--version']);
        },
      );
      addTearDown(() => tester.runAsync(laufende.beenden));
      await tester.runAsync(() => laufende.starten(plugins, eingebaut: const {}));
      expect(laufende.ausgefallen(eintrag), isTrue);
      expect(starts, 2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [_profil()],
              laufende: laufende,
            ),
          ),
        ),
      );

      expect(find.textContaining('Ausgefallen:'), findsOneWidget);
      expect(find.byKey(const Key('plugin-neustarten-beispiel')), findsOneWidget);
      expect(find.text('Neu starten'), findsOneWidget);

      await tester.tap(find.byKey(const Key('plugin-neustarten-beispiel')));
      await tester.pump();
      expect(laufende.startetNeu(eintrag), isTrue);
      expect(find.textContaining('wird gerade neu gestartet'), findsOneWidget);
      expect(find.byKey(const Key('plugin-neustarten-beispiel')), findsNothing);

      await tester.runAsync(laufende.beenden);
      await tester.pump(Duration.zero);
    });
  });
}
