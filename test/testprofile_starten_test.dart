// Der Start im Testbetrieb (testprofileStarten, anmeldung.dart): Ein SSO-Profil
// meldet auch mit gebundenem Testzugang nie mit dem Passwort aus der
// Zugangsdatei an (E41). Alle Angaben sind erfunden.

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart' show Instanz, testanmeldungBeimStart, testprofileStarten;
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testzugang.dart';

const _adresse = 'https://moodle.schule.example';

Profil _profil(String kennung, Anmeldeart art) =>
    Profil(kennung: kennung, name: kennung, adresse: _adresse, port: 47811, mcpName: kennung, anmeldeart: art);

Testzugang _zugang(Profil p) => Testzugang(kennung: p.kennung, datei: 'unused.env', adresse: _adresse);

void main() {
  test('der Testbetrieb meldet ein SSO-Profil nie an und sagt es im Protokoll', () async {
    Instanz instanz(String kennung, Anmeldeart art) {
      final protokoll = Protokoll();
      final freigaben = Freigaben(protokoll);
      final moodle = MoodleZugang(protokoll);
      return Instanz(
        moodle,
        freigaben,
        McpDienst(Einstellungen(), moodle, protokoll, freigaben, 'test-arbeitsordner', profil: _profil(kennung, art)),
      );
    }

    final protokoll = Protokoll();
    final gelesen = <String>[];
    final gesendet = <String>[];
    await testprofileStarten(
      [instanz('p', Anmeldeart.sso), instanz('q', Anmeldeart.passwort)],
      protokoll,
      testzugang: _zugang,
      laden: (p) async {
        gelesen.add(p.kennung);
        return const Anmeldedaten(true, 'e.mustermann', 'erfunden');
      },
      anmelden: (i, adresse, benutzer, passwort) async {
        gesendet.add(i.dienst.profil.kennung);
        // Hält vor dem Start des MCP-Servers an, den dieser Test nicht braucht.
        throw MoodleNichtErreichbar('erfunden');
      },
    );

    expect(gelesen, ['q'], reason: 'die Zugangsdatei eines SSO-Profils wird nicht einmal gelesen');
    expect(gesendet, ['q']);
    expect(
      protokoll.eintraege.map((e) => e.text),
      contains('Testprofil „p“: Anmeldung über die Moodle-Seite, keine Anmeldung aus der Zugangsdatei [p]'),
    );
  });

  test('beim Start übernimmt der Testbetrieb nur gebundene Profile mit Passwort', () {
    final passwort = _profil('q', Anmeldeart.passwort);
    final sso = _profil('p', Anmeldeart.sso);
    expect(testanmeldungBeimStart(passwort, _zugang(passwort)), isTrue);
    // Das sichtbare SSO-Profil geht den normalen Weg: Dort wird nur die
    // Anmeldeseite gelesen.
    expect(testanmeldungBeimStart(sso, _zugang(sso)), isFalse);
    expect(testanmeldungBeimStart(passwort, null), isFalse);
  });
}
