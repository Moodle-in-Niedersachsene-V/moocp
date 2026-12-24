// The consent to a plugin shows its script templates (E51).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/profil.dart';

const _template = '<script data-link="{{link}}"></script>';

const _json = {
  'shortName': 'zz',
  'name': 'ZZ Plugin',
  'version': '1.0.0',
  'apiVersion': 3,
  'program': 'zz.exe',
  'publisher': 'Erika Mustermann',
  'scriptTemplates': [
    {
      'id': 'chat',
      'name': 'ZZ Chat',
      'description': 'Blendet einen Chat ein.',
      'servers': ['chat.example.org'],
      'placeholders': [
        {'name': 'link', 'type': 'url'},
      ],
      'template': _template,
    },
  ],
};

void main() {
  testWidgets('consent dialog shows servers and the whole program code', (tester) async {
    final entry = PluginEintrag(ordner: 'zz', pfad: '/zz', beschreibung: PluginBeschreibung.ausJson(_json), pruefsumme: 'ab');
    await tester.pumpWidget(MaterialApp(home: PluginZustimmungDialog(eintrag: entry, profile: [Profil.migriert('')])));
    final section = find.byKey(const Key('plugin-skript-vorlagen'));
    expect(find.descendant(of: section, matching: find.textContaining('chat.example.org')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.text(_template)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
