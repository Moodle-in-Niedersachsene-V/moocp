// Widget-Tests für die Anzeige von „Werkzeuge für die KI“ in den
// Zustimmungsdialogen (Schnittstelle v2, #431, E42).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen_dialog.dart' show EntwicklungsPluginDialog, PluginZustimmungDialog;
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';

Map<String, Object?> _manifest({String kurzname = 'ohneki', required bool werkzeuge, int? entwicklungsPort}) => {
  'name': 'Test-Plugin',
  'kurzname': kurzname,
  'version': '2.0.0',
  'schnittstelle': 2,
  'programm': 'plugin.exe',
  'herkunft': 'Test-Autor',
  'werkzeuge': werkzeuge,
  'entwicklungsPort': ?entwicklungsPort,
};

Profil _profil() => Profil(
  kennung: 'p1',
  name: 'Moodle',
  adresse: 'https://p1.moodle.schule.example',
  port: 1,
  mcpName: 'moodle',
);

Future<void> _dialogOeffnen(WidgetTester tester, Widget dialog) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => dialog,
            ),
            child: const Text('öffnen'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('öffnen'));
  await tester.pumpAndSettle();
}

void main() {
  group('Zustimmungsdialog zeigt Werkzeuge für die KI', () {
    testWidgets('PluginZustimmungDialog zeigt „keine“, wenn werkzeuge: false', (tester) async {
      final eintrag = PluginEintrag(
        ordner: 'ohneki',
        pfad: '/plugins/ohneki',
        beschreibung: PluginBeschreibung.ausJson(_manifest(werkzeuge: false)),
        pruefsumme: 'a' * 64,
      );
      await _dialogOeffnen(tester, PluginZustimmungDialog(eintrag: eintrag, profile: [_profil()]));
      expect(find.text('Werkzeuge für die KI: keine.'), findsOneWidget);
    });

    testWidgets('PluginZustimmungDialog zeigt „ja“, wenn werkzeuge: true', (tester) async {
      final eintrag = PluginEintrag(
        ordner: 'mitki',
        pfad: '/plugins/mitki',
        beschreibung: PluginBeschreibung.ausJson(_manifest(kurzname: 'mitki', werkzeuge: true)),
        pruefsumme: 'b' * 64,
      );
      await _dialogOeffnen(tester, PluginZustimmungDialog(eintrag: eintrag, profile: [_profil()]));
      expect(find.text('Werkzeuge für die KI: ja.'), findsOneWidget);
    });

    testWidgets('EntwicklungsPluginDialog zeigt „keine“, wenn werkzeuge: false', (tester) async {
      final ohne = EntwicklungsPlugin(
        'schluessel-test-0123456789abcdefghijkl',
        ordner: '/dev/ohneki',
        beschreibung: PluginBeschreibung.ausJson(_manifest(werkzeuge: false, entwicklungsPort: 41234)),
        port: 41234,
      );
      await _dialogOeffnen(tester, EntwicklungsPluginDialog(plugin: ohne));
      expect(find.text('Werkzeuge für die KI: keine.'), findsOneWidget);
    });

    testWidgets('EntwicklungsPluginDialog zeigt „ja“, wenn werkzeuge: true', (tester) async {
      final mit = EntwicklungsPlugin(
        'schluessel-test-0123456789abcdefghijkl',
        ordner: '/dev/mitki',
        beschreibung: PluginBeschreibung.ausJson(_manifest(kurzname: 'mitki', werkzeuge: true, entwicklungsPort: 41235)),
        port: 41235,
      );
      await _dialogOeffnen(tester, EntwicklungsPluginDialog(plugin: mit));
      expect(find.text('Werkzeuge für die KI: ja.'), findsOneWidget);
    });
  });
}
