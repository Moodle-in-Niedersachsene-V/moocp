// Widget-Tests für Aktionen in PluginsDialog und PluginZustimmungDialog (#430, #102).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

PluginEintrag _eintrag({
  String ordner = 'beispiel',
  List<PluginAktion> aktionen = const [],
}) => PluginEintrag(
  ordner: ordner,
  pfad: '/tmp/$ordner',
  beschreibung: PluginBeschreibung(
    name: 'Beispiel-Plugin',
    kurzname: 'beispiel',
    version: '2.0.0',
    schnittstelle: 2,
    programm: 'beispiel',
    herkunft: 'Beispiel-Herkunft',
    aktionen: aktionen,
  ),
  pruefsumme: 'abc123',
);

Profil _profil(String kennung, String name) => Profil(
  kennung: kennung,
  name: name,
  mcpName: name.toLowerCase(),
  adresse: 'https://$kennung.moodle.schule.example',
  port: 19999,
);

Future<Plugins> _pluginsMit(
  Directory tmp,
  PluginEintrag eintrag, {
  bool zugestimmt = true,
  Set<String> profile = const {'standard'},
}) async {
  final einstellungen = await Einstellungen.laden(datei: File('${tmp.path}/einstellungen.json'));
  final plugins = Plugins(einstellungen, Protokoll(), [eintrag]);
  if (zugestimmt) {
    await plugins.entscheiden(eintrag, zugestimmt: true, profile: profile);
  }
  return plugins;
}

void main() {
  group('PluginZustimmungDialog: Aktionen', () {
    testWidgets('zeigt Aktionen und kennzeichnet fuerKi', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen', fuerKi: true),
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginZustimmungDialog(
              eintrag: eintrag,
              profile: [_profil('standard', 'Moodle')],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Aktionen'), findsOneWidget);
      expect(find.text('Übersicht öffnen'), findsOneWidget);
      expect(find.text('Einstellungen …'), findsOneWidget);
      expect(find.textContaining('auch für KI'), findsOneWidget);
      expect(find.textContaining('nur per Klick'), findsOneWidget);
    });
  });

  group('PluginsDialog: Aktionen und Hauptknopf fenster', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('moocp_plugin_aktionen_dialog_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('zeigt fenster als Hauptknopf (FilledButton) und weitere als OutlinedButton', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen', fuerKi: true),
        ],
      );
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag)))!;
      final profil = _profil('standard', 'Moodle');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsDialog(
              plugins: plugins,
              profile: [profil],
              aktuellesProfil: profil,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      final hauptknopf = find.byKey(const Key('plugin-aktion-beispiel-fenster'));
      final nebenknopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
      expect(hauptknopf, findsOneWidget);
      expect(nebenknopf, findsOneWidget);
      expect(tester.widget(hauptknopf), isA<FilledButton>());
      expect(tester.widget(nebenknopf), isA<OutlinedButton>());
      // Plugin läuft nicht -> beide Knöpfe sind deaktiviert.
      expect((tester.widget(hauptknopf) as FilledButton).onPressed, isNull);
      expect((tester.widget(nebenknopf) as OutlinedButton).onPressed, isNull);
    });

    testWidgets('ohne fenster gibt es keinen Hauptknopf (kein FilledButton bei Aktionen)', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
        ],
      );
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag)))!;
      final profil = _profil('standard', 'Moodle');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsDialog(
              plugins: plugins,
              profile: [profil],
              aktuellesProfil: profil,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('plugin-aktion-beispiel-fenster')), findsNothing);
      final knopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
      expect(knopf, findsOneWidget);
      expect(tester.widget(knopf), isA<OutlinedButton>());
    });

    testWidgets('Aktion ist im ausgeschalteten Profil nicht auslösbar und nennt den Grund', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen'),
        ],
      );
      final p1 = _profil('p1', 'Moodle');
      final p2 = _profil('p2', 'Schule');
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag, profile: {'p1'})))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsDialog(
              plugins: plugins,
              profile: [p1, p2],
              aktuellesProfil: p2,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      final knopf = find.byKey(const Key('plugin-aktion-beispiel-fenster'));
      expect((tester.widget(knopf) as FilledButton).onPressed, isNull);
      expect(find.textContaining('Schule'), findsWidgets);
    });
  });
}
