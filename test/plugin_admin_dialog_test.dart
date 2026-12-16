// Ticket #433: Zustimmungsdialoge heben Admin-Zusatzadressen hervor und warnen
// (E42).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einstellungen_dialog.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/profil.dart';

PluginBeschreibung _beschreibung(List<Map<String, Object?>> zusatzadressen) => PluginBeschreibung.ausJson({
  'name': 'Admin-Werkzeug',
  'kurzname': 'adminwerk',
  'version': '2.0.0',
  'schnittstelle': 2,
  'programm': 'adminwerk.exe',
  'herkunft': 'Beispiel-Projekt',
  'zusatzadressen': zusatzadressen,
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
              {'muster': '/admin/settings.php', 'art': 'schreiben', 'grund': 'Ändert eine Einstellung.'},
              {'muster': '/mod/beispiel/view.php', 'art': 'lesen', 'grund': 'Liest eine Aktivität.'},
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
              {'muster': '/mod/beispiel/view.php', 'art': 'lesen', 'grund': 'Liest eine Aktivität.'},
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
        {'muster': '/admin/plugins.php', 'art': 'lesen', 'grund': 'Liest Plugins.'},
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
