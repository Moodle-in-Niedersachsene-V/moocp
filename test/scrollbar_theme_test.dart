import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/installer/installer_logik.dart';
import 'package:moocp/installer/installer_seiten.dart';
import 'package:moocp/main.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

class _EinstellungenLeer extends Einstellungen {
  _EinstellungenLeer() : super();

  @override
  Future<void> speichern() async {}
}

void main() {
  testWidgets('MoocpApp zeigt Scrollbalken bei Überlauf dauerhaft an', (tester) async {
    final einstellungen = _EinstellungenLeer();
    final profil = Profil(kennung: 'test', name: 'Test', adresse: 'https://moodle.example', port: 0, mcpName: 'test');
    einstellungen.profile.add(profil);
    final protokoll = Protokoll();
    final moodle = MoodleZugang(protokoll);
    final freigaben = Freigaben(protokoll);
    const arbeitsordner = Arbeitsordner('arbeitsordner');
    final dienst = McpDienst(
      einstellungen,
      moodle,
      protokoll,
      freigaben,
      'arbeitsordner',
      profil: profil,
    );

    await tester.pumpWidget(
      MoocpApp(
        einstellungen,
        protokoll,
        moodle,
        dienst,
        freigaben,
        arbeitsordner,
      ),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.scrollbarTheme.thumbVisibility?.resolve(<WidgetState>{}), isTrue);
  });

  testWidgets('MoocpApp rendert auf macOS bei kleinem Fenster sichtbare Scrollbars ohne Fehler', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(800, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });

    final einstellungen = _EinstellungenLeer();
    final profil = Profil(kennung: 'test', name: 'Test', adresse: 'https://moodle.example', port: 0, mcpName: 'test');
    einstellungen.profile.add(profil);
    final protokoll = Protokoll();
    final moodle = MoodleZugang(protokoll);
    final freigaben = Freigaben(protokoll);
    const arbeitsordner = Arbeitsordner('arbeitsordner');
    final dienst = McpDienst(
      einstellungen,
      moodle,
      protokoll,
      freigaben,
      'arbeitsordner',
      profil: profil,
    );

    await tester.pumpWidget(
      MoocpApp(
        einstellungen,
        protokoll,
        moodle,
        dienst,
        freigaben,
        arbeitsordner,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Scrollbar), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('InstallerApp zeigt Scrollbalken bei Überlauf dauerhaft an', (tester) async {
    await tester.pumpWidget(
      InstallerApp(
        modus: InstallerModus.installieren,
        orte: InstallerOrte({'HOME': '/tmp/moocp-test-home'}),
        ziel: '/tmp/moocp-test-ziel',
        quelle: '/tmp/moocp-test-quelle',
        version: '0.0.0',
        wartezeit: Duration.zero,
        beenden: (_) {},
      ),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.scrollbarTheme.thumbVisibility?.resolve(<WidgetState>{}), isTrue);
  });
}
