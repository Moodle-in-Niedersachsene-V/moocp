// Offline prüfbar: Die Version, die der MCP-Server beim initialize nennt
// (serverInfo), ist die der App. Die Brücke reicht diese Antwort an den Client
// durch (bruecke.dart), deshalb prüft schon die Werkzeugliste des Servers alles.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

McpDienst _dienst({String? version}) {
  final protokoll = Protokoll();
  final profil = Profil.migriert('');
  return McpDienst(
    Einstellungen(profile: [profil]),
    MoodleZugang(protokoll),
    protokoll,
    Freigaben(protokoll),
    '',
    profil: profil,
    version: version ?? 'unbekannt',
  );
}

Future<String?> _serverVersion(McpDienst d) async {
  final liste = await d.werkzeugliste();
  final info = (liste['initialize'] as Map)['serverInfo'] as Map;
  return info['version'] as String?;
}

void main() {
  test('serverInfo nennt die Version der App', () async {
    expect(await _serverVersion(_dienst(version: '9.8.7')), '9.8.7');
  });

  test('ohne Version steht „unbekannt“, nie eine erfundene Zahl', () async {
    expect(await _serverVersion(_dienst()), 'unbekannt');
  });
}
