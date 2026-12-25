import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/protokoll.dart';

class _EinstellungenImSpeicher extends Einstellungen {
  _EinstellungenImSpeicher();
  @override
  Future<void> speichern() async {}
}

class _VerzoegerterSpeicher extends StandardAnmeldedatenSpeicher {
  _VerzoegerterSpeicher(this.begonnen, this.fortsetzen);
  final Completer<void> begonnen;
  final Completer<void> fortsetzen;

  @override
  Future<Anmeldedaten> laden({required String kennung, required String adresse}) async {
    if (kennung == 'profil-a') {
      if (!begonnen.isCompleted) begonnen.complete();
      await fortsetzen.future;
      return Anmeldedaten(true, 'lehrkraft-a', 'passwort-a', instanzadresse: adresse);
    }
    return const Anmeldedaten(false, null, null);
  }
}

class _TestSpeicher extends StandardAnmeldedatenSpeicher {
  _TestSpeicher(this.passwort, this.verworfen);
  final String? passwort;
  final List<String> verworfen;

  @override
  Future<Anmeldedaten> laden({required String kennung, required String adresse}) async =>
      Anmeldedaten(true, 'lehrkraft', passwort, instanzadresse: passwort == null ? null : adresse);

  @override
  Future<bool> passwortVerwerfenWennGleich({
    required String kennung,
    required String adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  }) async {
    verworfen.add(kennung);
    return true;
  }
}

class _TestZugang extends MoodleZugang {
  _TestZugang(super.protokoll, this.kennung, this.versucht, {this.fehler});
  final String kennung;
  final List<String> versucht;
  final Object? fehler;
  Instanzadresse? _instanz;

  @override
  Instanzadresse? get instanz => _instanz;

  @override
  Future<void> anmelden(String adresse, String benutzer, String passwort, {String? erwarteteInstanzadresse}) async {
    versucht.add(kennung);
    if (fehler != null) throw fehler!;
    _instanz = Instanzadresse.ausEingabe(adresse);
  }
}

void main() {
  Instanz instanz(Einstellungen e, Protokoll protokoll, String kennung, MoodleZugang moodle) {
    final freigaben = Freigaben(protokoll);
    final profil = Profil(
      kennung: kennung,
      name: kennung,
      adresse: 'https://$kennung.schule.example',
      port: 47811,
      mcpName: kennung,
    );
    return Instanz(
      moodle,
      freigaben,
      McpDienst(e, moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil),
    );
  }

  test(
    'verwendet gespeicherte Zugangsdaten nach Profilwechsel nicht weiter',
    () async {
      final begonnen = Completer<void>();
      final fortsetzen = Completer<void>();
      final protokoll = Protokoll();
      final einstellungen = _EinstellungenImSpeicher();
      final versucht = <String>[];
      final a = instanz(einstellungen, protokoll, 'profil-a', _TestZugang(protokoll, 'profil-a', versucht));
      final b = instanz(einstellungen, protokoll, 'profil-b', _TestZugang(protokoll, 'profil-b', versucht));
      final s = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [a, b],
        speicher: _VerzoegerterSpeicher(begonnen, fortsetzen),
      );
      addTearDown(s.dispose);

      final ladenA = s.profilWaehlen(0);
      await begonnen.future;
      await s.profilWaehlen(1);
      fortsetzen.complete();
      await ladenA;

      expect(s.profil.kennung, 'profil-b');
      expect(s.benutzer, isEmpty);
      expect(s.passwort, isEmpty);
      expect(versucht, isEmpty);
    },
  );

  group('weitere Profile beim Start', () {
    test('abgelehntes Passwort wird verworfen, ein Fehler hält die übrigen nicht auf', () async {
      final protokoll = Protokoll();
      final einstellungen = _EinstellungenImSpeicher();
      final verworfen = <String>[];
      final versucht = <String>[];
      final a = instanz(einstellungen, protokoll, 'a', _TestZugang(protokoll, 'a', versucht));
      final b = instanz(
        einstellungen,
        protokoll,
        'b',
        _TestZugang(protokoll, 'b', versucht, fehler: MoodleAnmeldungAbgelehnt('abgelehnt')),
      );
      final c = instanz(
        einstellungen,
        protokoll,
        'c',
        _TestZugang(protokoll, 'c', versucht, fehler: MoodleNichtErreichbar('nicht erreichbar')),
      );
      final d = instanz(einstellungen, protokoll, 'd', _TestZugang(protokoll, 'd', versucht));
      final s = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [a, b, c, d],
        speicher: _TestSpeicher('passwort', verworfen),
      );
      addTearDown(s.dispose);

      await s.startAnmeldung();
      expect(versucht, ['a', 'b', 'c', 'd']);
      // Nur das ausdrücklich abgelehnte; war Moodle nicht erreichbar, bleibt es (E7).
      expect(verworfen, ['b']);
    });

    test('ohne lesbares Passwort geht nichts an Moodle', () async {
      final protokoll = Protokoll();
      final einstellungen = _EinstellungenImSpeicher();
      final verworfen = <String>[];
      final versucht = <String>[];
      final a = instanz(einstellungen, protokoll, 'a', _TestZugang(protokoll, 'a', versucht));
      final b = instanz(einstellungen, protokoll, 'b', _TestZugang(protokoll, 'b', versucht));
      final s = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [a, b],
        speicher: _TestSpeicher(null, verworfen),
      );
      addTearDown(s.dispose);

      await s.startAnmeldung();
      expect(versucht, isEmpty);
      expect(verworfen, isEmpty);
    });
  });
}
