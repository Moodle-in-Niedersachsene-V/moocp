// Ticket #433: Zustimmungsdialoge heben Admin-Zusatzadressen hervor und warnen
// (E42).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';

PluginBeschreibung _beschreibung(List<Map<String, Object?>> zusatzadressen) => PluginBeschreibung.ausJson({
  'name': 'Admin-Werkzeug',
  'shortName': 'adminwerk',
  'version': '2.0.0',
  'apiVersion': 3,
  'program': 'adminwerk.exe',
  'publisher': 'Beispiel-Projekt',
  'additionalAddresses': zusatzadressen,
});

void main() {
  final profil = Profil(
    kennung: 'standard',
    name: 'Moodle',
    adresse: 'https://moodle.schule.example',
    port: 47811,
    mcpName: 'moodle',
  );

  PluginEintrag eintragMit(List<Map<String, Object?>> zusatzadressen) => PluginEintrag(
    ordner: 'adminwerk',
    pfad: '/tmp/adminwerk',
    beschreibung: _beschreibung(zusatzadressen),
    pruefsumme: '0' * 64,
  );

  testWidgets('PluginZustimmungDialog zeigt Warnung und Hervorhebung bei Admin-Zusatzadresse', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginZustimmungDialog(
            eintrag: eintragMit([
              {'pattern': '/admin/settings.php', 'access': 'schreiben', 'reason': 'Ändert eine Einstellung.'},
              {'pattern': '/mod/beispiel/view.php', 'access': 'lesen', 'reason': 'Liest eine Aktivität.'},
            ]),
            profile: [profil],
          ),
        ),
      ),
    );

    expect(find.textContaining('ganze Moodle-Instanz'), findsOneWidget);
    expect(find.text('Adminbereich'), findsOneWidget);
    expect(find.text('/admin/settings.php'), findsOneWidget);
  });

  testWidgets('PluginZustimmungDialog zeigt keine Admin-Warnung ohne Admin-Zusatzadresse', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginZustimmungDialog(
            eintrag: eintragMit([
              {'pattern': '/mod/beispiel/view.php', 'access': 'lesen', 'reason': 'Liest eine Aktivität.'},
            ]),
            profile: [profil],
          ),
        ),
      ),
    );

    expect(find.textContaining('ganze Moodle-Instanz'), findsNothing);
    expect(find.text('Adminbereich'), findsNothing);
  });

  testWidgets('EntwicklungsPluginDialog zeigt Warnung und Hervorhebung bei Admin-Zusatzadresse', (tester) async {
    final dev = EntwicklungsPlugin(
      'geheim',
      ordner: '/tmp/adminwerk',
      beschreibung: _beschreibung([
        {'pattern': '/admin/plugins.php', 'access': 'lesen', 'reason': 'Liest Plugins.'},
      ]),
      port: 48123,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: EntwicklungsPluginDialog(plugin: dev)),
      ),
    );

    expect(find.textContaining('ganze Moodle-Instanz'), findsOneWidget);
    expect(find.text('Adminbereich'), findsOneWidget);
  });
}
