// In-process state-machine tests for ProfilSitzungen (#715):
// - Startup & background auto-login (at most one attempt per profile, E7, E32)
// - Profile-switch races & cancellation of stale switches
// - Password discard only on unchanged (user, password, address) triple & per-run lock (E7, E40)
// - Silent re-login rejection in foreground and background
// - SSO restoration, persistence, browser-never-auto-opened, switch & logout (E41)
// - MCP server startup only after setup + login, stays active after logout (E31)
// - Profile CRUD (add, edit, delete, last profile reset, E32)
// - Structural boundary: ProfilSitzungen is Flutter-free and anmeldung.dart is removed.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sso_anmeldung.dart' show SsoStand;
import 'package:moocp/profil.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/protokoll.dart';

class _EinstellungenSpeicher extends Einstellungen {
  _EinstellungenSpeicher({super.profile});
  int gespeichert = 0;

  @override
  Future<void> speichern() async => gespeichert++;
}

class _FakeSpeicher implements AnmeldedatenSpeicher {
  final _daten = <String, ({bool merken, String? benutzer, String? passwort, String? instanzadresse})>{};
  final _sitzungen = <String, SsoStand>{};

  Object? fehlerBeimVerwerfen;
  Object? fehlerBeimMerken;
  int schreibversuche = 0;
  int verwerfVersuche = 0;
  Future<void> Function(String kennung)? vorLaden;

  void setzen(
    String kennung, {
    required String benutzer,
    required String passwort,
    required String instanzadresse,
    bool merken = true,
  }) {
    _daten[kennung] = (
      merken: merken,
      benutzer: benutzer,
      passwort: passwort,
      instanzadresse: instanzadresse,
    );
  }

  final anbieter = <String, AnbieterZugang>{};

  @override
  Future<AnbieterStand?> anbieterStand({required String kennung, required String adresse}) async {
    final z = anbieter[kennung];
    return z == null ? null : (benutzer: z.benutzer, herkunft: z.herkunft, automatik: false, ruht: false, bereit: false);
  }

  @override
  Future<AnbieterZugang?> anbieterLaden({required String kennung, required String adresse}) async => anbieter[kennung];

  @override
  Future<bool> anbieterSpeichern(AnbieterZugang zugang, {required String kennung, required String adresse}) async {
    anbieter[kennung] = zugang;
    return true;
  }

  @override
  Future<void> anbieterLoeschen({required String kennung, required String adresse}) async {
    anbieter.remove(kennung);
  }

  @override
  Future<void> anbieterMerken(AnbieterZugang zugang, {required String kennung, required String adresse}) async {
    anbieter[kennung] = zugang;
  }

  @override
  Future<void> anbieterAutomatik(bool an, {required String kennung, required String adresse}) async {}

  @override
  Future<bool> anbieterRuhe(bool ruht, {required String kennung, required String adresse}) async => false;

  String? passwortFuer(String kennung) => _daten[kennung]?.passwort;
  bool merkenFuer(String kennung) => _daten[kennung]?.merken ?? false;
  SsoStand? sitzungFuer(String kennung) => _sitzungen[kennung];

  @override
  Future<Anmeldedaten> laden({required String kennung, required String adresse}) async {
    await vorLaden?.call(kennung);
    final e = _daten[kennung];
    if (e == null || !e.merken) return const Anmeldedaten(false, null, null);
    if (e.instanzadresse == null) {
      return Anmeldedaten(true, e.benutzer, null, missingPasswordHint: Anmeldedaten.missingPasswordText);
    }
    if (!Anmeldedaten.passtZu(e.instanzadresse!, adresse)) {
      return Anmeldedaten(true, e.benutzer, null, instanzHinweis: Anmeldedaten.instanzHinweisText);
    }
    if (e.benutzer == null || e.benutzer!.trim().isEmpty || e.passwort == null || e.passwort!.isEmpty) {
      return Anmeldedaten(true, e.benutzer, null, missingPasswordHint: Anmeldedaten.missingPasswordText);
    }
    return Anmeldedaten(true, e.benutzer, e.passwort, instanzadresse: e.instanzadresse);
  }

  @override
  Future<void> merkenSetzen(
    bool an, {
    required String kennung,
    required String adresse,
    void Function()? onFlagWritten,
  }) async {
    if (fehlerBeimMerken != null) throw fehlerBeimMerken!;
    if (!an) {
      _daten.remove(kennung);
      onFlagWritten?.call();
      return;
    }
    final alt = _daten[kennung];
    _daten[kennung] = (
      merken: true,
      benutzer: alt?.benutzer,
      passwort: alt?.passwort,
      instanzadresse: alt?.instanzadresse,
    );
    onFlagWritten?.call();
  }

  @override
  Future<void> speichern(
    String benutzer,
    String passwort, {
    required String kennung,
    required String adresse,
    required String instanzadresse,
  }) async {
    schreibversuche++;
    _daten[kennung] = (
      merken: true,
      benutzer: benutzer,
      passwort: passwort,
      instanzadresse: instanzadresse,
    );
  }

  @override
  Future<void> loeschen({required String kennung, required String adresse}) async {
    _daten.remove(kennung);
  }

  @override
  Future<bool> passwortVerwerfenWennGleich({
    required String kennung,
    required String adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  }) async {
    verwerfVersuche++;
    if (fehlerBeimVerwerfen != null) throw fehlerBeimVerwerfen!;
    final e = _daten[kennung];
    if (e == null || !e.merken) return false;
    if (e.benutzer != benutzer || e.passwort != passwort) return false;
    final normAbgelehnt = instanzadresse == null ? null : Instanzadresse.ausEingabe(instanzadresse)?.anzeige;
    final normGespeichert = e.instanzadresse == null ? null : Instanzadresse.ausEingabe(e.instanzadresse!)?.anzeige;
    if (normAbgelehnt == null || normGespeichert != normAbgelehnt) return false;
    _daten[kennung] = (
      merken: true,
      benutzer: e.benutzer,
      passwort: null,
      instanzadresse: null,
    );
    return true;
  }

  @override
  Future<bool> sitzungVorhanden({required String kennung, required String adresse}) async =>
      _sitzungen.containsKey(kennung);

  @override
  Future<SsoStand?> sitzungLaden({required String kennung, required String adresse}) async {
    final s = _sitzungen[kennung];
    if (s == null) return null;
    final alt = Instanzadresse.ausEingabe(s.instanzadresse);
    final neu = Instanzadresse.ausAnmeldung(adresse);
    if (alt != null && neu != null && alt == neu) return s;
    _sitzungen.remove(kennung);
    return null;
  }

  @override
  Future<void> sitzungSpeichern(SsoStand stand, {required String kennung, required String adresse}) async {
    _sitzungen[kennung] = stand;
  }

  @override
  Future<void> sitzungLoeschen({required String kennung, required String adresse}) async {
    _sitzungen.remove(kennung);
  }

  @override
  Future<void> vorgaengeAbwarten() async {}

  @override
  bool testzugangAktivFuer(Profil profil) => false;
}

class _FakeZugang extends MoodleZugang {
  _FakeZugang(
    super.protokoll, {
    this.unerreichbar = false,
    this.offenHalten = false,
  });
  bool ablehnen = false;
  bool unerreichbar;
  bool offenHalten;
  bool ssoWiederherstellenErgebnis = true;
  Object? fehlerBeimAbmelden;
  bool _angemeldet = false;
  Instanzadresse? _instanz;

  int versuche = 0;
  int ssoBrowserStarts = 0;
  int ssoWiederherstellenVersuche = 0;
  int abmeldenInMoodleAufrufe = 0;
  final gesendet = <String>[];
  final erwartet = <String?>[];
  final offen = <Completer<void>>[];

  @override
  bool get angemeldet => _angemeldet;

  @override
  Instanzadresse? get instanz => _instanz;

  @override
  Future<void> anmelden(
    String adresse,
    String benutzer,
    String passwort, {
    String? erwarteteInstanzadresse,
  }) async {
    versuche++;
    gesendet.add('$adresse|$benutzer|$passwort');
    erwartet.add(erwarteteInstanzadresse);
    if (offenHalten) {
      final c = Completer<void>();
      offen.add(c);
      await c.future;
      _instanz = Instanzadresse.ausEingabe(adresse);
      _angemeldet = true;
      return;
    }
    if (unerreichbar) throw MoodleNichtErreichbar('Moodle ist nicht erreichbar.');
    if (ablehnen) {
      throw MoodleAnmeldungAbgelehnt('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.');
    }
    _instanz = Instanzadresse.ausEingabe(adresse);
    _angemeldet = true;
  }

  @override
  Future<bool> ssoWiederherstellen(String adresse, Map<String, String> cookies) async {
    ssoWiederherstellenVersuche++;
    if (!ssoWiederherstellenErgebnis) return false;
    _instanz = Instanzadresse.ausEingabe(adresse);
    _angemeldet = true;
    return true;
  }

  @override
  Future<void> abmeldenInMoodle() async {
    abmeldenInMoodleAufrufe++;
    if (fehlerBeimAbmelden != null) throw fehlerBeimAbmelden!;
    _angemeldet = false;
  }
}

class _FakeDienst extends McpDienst {
  _FakeDienst(super.einstellungen, super.moodle, super.protokoll, super.freigaben, super.arbeitsordner,
      {required super.profil});
  bool _laeuft = false;
  int startAufrufe = 0;
  int stopAufrufe = 0;

  @override
  bool get laeuft => _laeuft;

  @override
  Future<void> starten() async {
    startAufrufe++;
    _laeuft = true;
  }

  @override
  Future<void> stoppen() async {
    stopAufrufe++;
    _laeuft = false;
  }
}

Profil _profil(
  String kennung,
  String name,
  String mcp,
  int port, {
  Anmeldeart art = Anmeldeart.passwort,
  bool aufrechterhalten = false,
}) =>
    Profil(
      kennung: kennung,
      name: name,
      adresse: 'https://$mcp.schule.example',
      port: port,
      mcpName: mcp,
      anmeldeart: art,
      anmeldungAufrechterhalten: aufrechterhalten,
    );

Instanz _instanz(
  Einstellungen e,
  Protokoll protokoll,
  Profil profil,
  _FakeZugang zugang,
) {
  final ansicht = protokoll.fuer(profil.name);
  final freigaben = Freigaben(ansicht, stufe: profil.bestaetigungen);
  return Instanz(
    zugang,
    freigaben,
    _FakeDienst(e, zugang, ansicht, freigaben, 'arbeitsordner', profil: profil),
  );
}

void main() {
  test('ProfilSitzungen ist Flutter-frei', () {
    final dateien = [
      File('lib/profil_sitzungen.dart'),
      for (final f in Directory('lib/profil_sitzungen').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) f,
    ];
    expect(dateien.length, greaterThan(1));
    final importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
    for (final datei in dateien) {
      final importe = [for (final m in importRe.allMatches(datei.readAsStringSync())) m.group(1)!];
      expect(importe, isNot(anyElement(startsWith('package:flutter/'))), reason: datei.path);
      expect(importe, isNot(anyElement(startsWith('package:material_ui/'))), reason: datei.path);
    }
  });

  group('Start- und Hintergrund-Anmeldung (E7, E32)', () {
    test('meldet sichtbares und Hintergrund-Profil beim Start je höchstens einmal an', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p1.kennung, benutzer: 'e.mustermann', passwort: 'pw1', instanzadresse: p1.adresse)
        ..setzen(p2.kennung, benutzer: 'e.test', passwort: 'pw2', instanzadresse: p2.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final z2 = _FakeZugang(protokoll.fuer(p2.name));
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1), _instanz(einstellungen, protokoll, p2, z2)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.startAnmeldung();

      expect(z1.versuche, 1);
      expect(z2.versuche, 1);
      expect(z1.gesendet, ['https://moodle.schule.example|e.mustermann|pw1']);
      expect(z2.gesendet, ['https://moodle-test.schule.example|e.test|pw2']);
      expect(z1.erwartet, ['https://moodle.schule.example']);
      expect(z2.erwartet, ['https://moodle-test.schule.example']);
      expect(speicher.schreibversuche, 0, reason: 'automatische Anmeldung schreibt nichts neu');
    });

    test('Profilwechsel während laufender Start-Anmeldung: abgelehnt erzeugt keinen zweiten Versuch, unerreichbar wiederholt einmal',
        () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p2.kennung, benutzer: 'e.test', passwort: 'veraltet', instanzadresse: p2.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final z2 = _FakeZugang(protokoll.fuer(p2.name), offenHalten: true);
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1), _instanz(einstellungen, protokoll, p2, z2)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      final start = sitzungen.startAnmeldung();
      await Future<void>.delayed(Duration.zero);
      expect(z2.versuche, 1);

      final wechsel = sitzungen.profilWaehlen(1);
      await Future<void>.delayed(Duration.zero);
      expect(sitzungen.wartet, isTrue);

      // Startversuch wird abgelehnt -> verworfen, Wechsel meldet nicht erneut an.
      z2.offen.last.completeError(MoodleAnmeldungAbgelehnt('abgelehnt'));
      await Future.wait([start, wechsel]);
      expect(z2.versuche, 1);
      expect(speicher.passwortFuer('k2'), isNull);
      expect(sitzungen.passwort, isEmpty);
    });

    test('nach „nicht erreichbar“ wiederholt ein Profilwechsel, nach unklarem Ausgang nicht', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final p3 = _profil('k3', 'Moodle Drei', 'moodle-drei', 47813);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2, p3]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p2.kennung, benutzer: 'e.test', passwort: 'pw2', instanzadresse: p2.adresse)
        ..setzen(p3.kennung, benutzer: 'e.drei', passwort: 'pw3', instanzadresse: p3.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final z2 = _FakeZugang(protokoll.fuer(p2.name), unerreichbar: true);
      final z3 = _FakeZugang(protokoll.fuer(p3.name), offenHalten: true);
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [
          _instanz(einstellungen, protokoll, p1, z1),
          _instanz(einstellungen, protokoll, p2, z2),
          _instanz(einstellungen, protokoll, p3, z3),
        ],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      final start = sitzungen.startAnmeldung();
      await Future<void>.delayed(Duration.zero);
      z3.offen.last.completeError(MoodleFehler('Antwort unklar'));
      await start;
      expect(z2.versuche, 1);
      expect(z3.versuche, 1);

      z2.unerreichbar = false;
      await sitzungen.profilWaehlen(1);
      expect(z2.versuche, 2, reason: 'nach nicht erreichbar wiederholt der Wechsel');

      await sitzungen.profilWaehlen(2);
      expect(z3.versuche, 1, reason: 'nach unklarem Ausgang kein automatischer Versuch');
      expect(sitzungen.passwort, 'pw3', reason: 'manuelles Anmelden bleibt möglich');
    });
  });

  group('Profilwechsel-Race und Abbruch veralteter Wechsel', () {
    test('schneller Wechsel A -> B -> A verwirft verspätetes Laden von B', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2]);
      final protokoll = Protokoll();
      final ladenBStart = Completer<void>();
      final ladenBWeiter = Completer<void>();
      final speicher = _FakeSpeicher()
        ..setzen(p2.kennung, benutzer: 'e.test', passwort: 'pw2', instanzadresse: p2.adresse)
        ..vorLaden = (kennung) async {
          if (kennung == 'k2') {
            if (!ladenBStart.isCompleted) ladenBStart.complete();
            await ladenBWeiter.future;
          }
        };
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final z2 = _FakeZugang(protokoll.fuer(p2.name));
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1), _instanz(einstellungen, protokoll, p2, z2)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      final wechselB = sitzungen.profilWaehlen(1);
      await ladenBStart.future;
      await sitzungen.profilWaehlen(0);
      ladenBWeiter.complete();
      await wechselB;

      expect(sitzungen.profilIndex, 0);
      expect(sitzungen.benutzer, isEmpty);
      expect(sitzungen.passwort, isEmpty);
      expect(z2.versuche, 0);
    });
  });

  group('Passwort-Verwerfung, Tripel-Prüfung und Sperre pro Lauf (E7, E40)', () {
    test('Verwerfen scheitert im Speicher: Passwort bleibt im selben Lauf gesperrt und Haken-weg räumt Warnung auf', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p1.kennung, benutzer: 'e.mustermann', passwort: 'alt', instanzadresse: p1.adresse)
        ..fehlerBeimVerwerfen = StateError('gesperrt');
      final z1 = _FakeZugang(protokoll.fuer(p1.name), unerreichbar: true);
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.startAnmeldung();
      expect(z1.versuche, 1);
      expect(sitzungen.passwort, 'alt', reason: 'nicht erreichbar lässt Passwort im Feld');

      // Jetzt lehnt Moodle ab und das Verwerfen im Speicher scheitert.
      z1.unerreichbar = false;
      z1.ablehnen = true;
      await sitzungen.anmelden();
      expect(z1.versuche, 2);
      expect(sitzungen.meldung?.kind, LoginMessageKind.error);
      expect(sitzungen.meldung?.text, contains('ließ sich nicht verwerfen'));

      // Profilwechsel lädt das abgelehnte Passwort nicht mehr und sendet nicht noch einmal.
      await sitzungen.profilWaehlen(0);
      expect(z1.versuche, 2);
      expect(sitzungen.passwort, isEmpty);

      // Haken weg hebt die Warnung auf.
      await sitzungen.merkenAendern(false);
      expect(sitzungen.merken, isFalse);
      expect(sitzungen.meldung?.text, contains('Haken entfernt'));
    });

    test('stille Neuanmeldung im Hintergrund verwirft nur bei unverändertem Tripel', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p2.kennung, benutzer: 'e.test', passwort: 'neu', instanzadresse: p2.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final z2 = _FakeZugang(protokoll.fuer(p2.name));
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1), _instanz(einstellungen, protokoll, p2, z2)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      // Altes Passwort abgelehnt -> neues gespeichertes bleibt.
      await z2.neuanmeldungAbgelehnt!('e.test', 'alt', p2.adresse);
      expect(speicher.passwortFuer('k2'), 'neu');

      // Exakt gespeichertes Tripel abgelehnt -> wird verworfen.
      await z2.neuanmeldungAbgelehnt!('e.test', 'neu', p2.adresse);
      expect(speicher.passwortFuer('k2'), isNull);
      expect(speicher.merkenFuer('k2'), isTrue);
    });

    test('selbst getipptes Passwort abgelehnt lässt das gespeicherte unberührt', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p1.kennung, benutzer: 'e.mustermann', passwort: 'gespeichert', instanzadresse: p1.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name), unerreichbar: true);
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.startAnmeldung();
      z1.unerreichbar = false;
      z1.ablehnen = true;
      sitzungen.passwortGeaendert('vertippt');
      await sitzungen.anmelden();

      expect(speicher.passwortFuer(p1.kennung), 'gespeichert');
      expect(speicher.verwerfVersuche, 0);
    });
  });

  group('SSO-Wiederherstellung, Wechsel und Abmelden (E41)', () {
    test('SSO-Profil öffnet beim Start nie den Browser und stellt nur gespeicherte Sitzung wieder her', () async {
      final p1 = _profil(
        Profil.standardKennung,
        'Moodle',
        'moodle',
        47811,
        art: Anmeldeart.sso,
        aufrechterhalten: true,
      );
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher();
      await speicher.sitzungSpeichern(
        (instanzadresse: p1.adresse, cookies: const {'MoodleSession': 'gut'}),
        kennung: p1.kennung,
        adresse: p1.adresse,
      );
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      var starterAufgerufen = false;
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
        speicher: speicher,
        rueckfragen: SitzungsRueckfragen(
          ssoStarter: (_) {
            starterAufgerufen = true;
            throw StateError('Browser darf beim Start nie aufgehen');
          },
        ),
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.startAnmeldung();
      expect(starterAufgerufen, isFalse);
      expect(z1.ssoWiederherstellenVersuche, 1);
      expect(z1.angemeldet, isTrue);

      await sitzungen.abmelden();
      expect(z1.abmeldenInMoodleAufrufe, 1);
      expect(z1.angemeldet, isFalse);
    });

    test('Wechsel auf SSO löscht gespeicherte Zugangsdaten; Fehler hält Wechsel an', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p1.kennung, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: p1.adresse)
        ..fehlerBeimMerken = StateError('gesperrt');
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
        speicher: speicher,
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.anmeldeartWechseln(Anmeldeart.sso, nachAnmeldung: sitzungen.aktiv);
      expect(sitzungen.profil.anmeldeart, Anmeldeart.passwort);
      expect(z1.abmeldenInMoodleAufrufe, 1);
      expect(sitzungen.meldung?.kind, LoginMessageKind.warning);

      speicher.fehlerBeimMerken = null;
      await sitzungen.anmeldeartWechseln(Anmeldeart.sso);
      expect(sitzungen.profil.anmeldeart, Anmeldeart.sso);
      expect(speicher.passwortFuer(p1.kennung), isNull);
    });
  });

  group('MCP-Server-Lebenszyklus (E31) und Profil-Verwaltung (E32)', () {
    test('MCP-Server startet erst nach Einrichtung + Anmeldung und bleibt nach Abmelden aktiv', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      final instanz = _instanz(einstellungen, protokoll, p1, z1);
      final dienst = instanz.dienst as _FakeDienst;
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [instanz],
        speicher: _FakeSpeicher(),
      );
      addTearDown(sitzungen.dispose);

      // Noch nicht eingerichtet, nicht angemeldet.
      await sitzungen.mcpServerStarten(eingerichtet: false);
      expect(dienst.laeuft, isFalse);

      // Eingerichtet, aber noch nicht angemeldet.
      await sitzungen.mcpServerStarten(eingerichtet: true);
      expect(dienst.laeuft, isFalse);

      // Anmelden startet MCP-Server.
      sitzungen.benutzerGeaendert('e.mustermann');
      sitzungen.passwortGeaendert('geheim');
      await sitzungen.anmelden();
      expect(dienst.laeuft, isTrue);
      expect(dienst.startAufrufe, 1);

      // Nach Abmelden bleibt MCP-Server aktiv.
      await sitzungen.abmelden();
      expect(z1.angemeldet, isFalse);
      expect(dienst.laeuft, isTrue);
      expect(dienst.stopAufrufe, 0);
    });

    test('Löschen fragt über Port nach Bestätigung und setzt das letzte Profil auf ein leeres zurück (E32)', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final einstellungen = _EinstellungenSpeicher(profile: [p1]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher()
        ..setzen(p1.kennung, benutzer: 'e.mustermann', passwort: 'geheim', instanzadresse: p1.adresse);
      final z1 = _FakeZugang(protokoll.fuer(p1.name));
      var bestaetigen = false;
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
        speicher: speicher,
        rueckfragen: SitzungsRueckfragen(
          profilLoeschenBestaetigen: (_, {required letztes}) async => bestaetigen,
          instanzErstellen: (neu) => _instanz(einstellungen, protokoll, neu, _FakeZugang(protokoll.fuer(neu.name))),
        ),
      );
      addTearDown(sitzungen.dispose);

      // Abgelehnte Bestätigung löscht nichts.
      await sitzungen.profilLoeschen();
      expect(einstellungen.profile, hasLength(1));

      // Bestätigt: löscht Daten, stoppt Server, meldet in Moodle ab, legt leeres Profil an.
      bestaetigen = true;
      await sitzungen.profilLoeschen();
      expect(einstellungen.profile, isEmpty);
      expect(speicher.passwortFuer(p1.kennung), isNull);
      expect(z1.abmeldenInMoodleAufrufe, 1);
      expect(sitzungen.instanzen, hasLength(1));
      expect(sitzungen.profil.mcpName, 'moodle');
      expect(sitzungen.profil.adresse, isEmpty);
    });

    test('Löschen eines SSO-Profils entfernt gespeicherte Sitzung bei Erfolg und bei Abmeldefehler', () async {
      for (final abmeldeFehler in [null, StateError('Abmelden fehlgeschlagen')]) {
        final p1 = _profil(
          Profil.standardKennung,
          'Moodle',
          'moodle',
          47811,
          art: Anmeldeart.sso,
          aufrechterhalten: true,
        );
        final einstellungen = _EinstellungenSpeicher(profile: [p1]);
        final protokoll = Protokoll();
        final speicher = _FakeSpeicher();
        await speicher.sitzungSpeichern(
          (instanzadresse: p1.adresse, cookies: const {'MoodleSession': 'geheim'}),
          kennung: p1.kennung,
          adresse: p1.adresse,
        );
        final z1 = _FakeZugang(protokoll.fuer(p1.name))..fehlerBeimAbmelden = abmeldeFehler;
        final sitzungen = ProfilSitzungen(
          einstellungen: einstellungen,
          protokoll: protokoll,
          instanzen: [_instanz(einstellungen, protokoll, p1, z1)],
          speicher: speicher,
          rueckfragen: SitzungsRueckfragen(
            profilLoeschenBestaetigen: (_, {required letztes}) async => true,
            instanzErstellen: (neu) => _instanz(einstellungen, protokoll, neu, _FakeZugang(protokoll.fuer(neu.name))),
          ),
        );

        await sitzungen.profilLoeschen();
        expect(z1.abmeldenInMoodleAufrufe, 1);
        expect(speicher.sitzungFuer(p1.kennung), isNull);
        expect(z1.ssoStandGeaendert, isNull);
        sitzungen.dispose();
      }
    });

    test('Löschen des letzten aktiven Profils hält aktiv/profil während Werkzeugbereinigung gültig', () async {
      final p1 = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
      final p2 = _profil('k2', 'Moodle Test', 'moodle-test', 47812);
      final einstellungen = _EinstellungenSpeicher(profile: [p1, p2]);
      final protokoll = Protokoll();
      final speicher = _FakeSpeicher();
      final bereinigungGestartet = Completer<void>();
      final bereinigungBeenden = Completer<List<String>>();
      final sitzungen = ProfilSitzungen(
        einstellungen: einstellungen,
        protokoll: protokoll,
        instanzen: [
          _instanz(einstellungen, protokoll, p1, _FakeZugang(protokoll.fuer(p1.name))),
          _instanz(einstellungen, protokoll, p2, _FakeZugang(protokoll.fuer(p2.name))),
        ],
        speicher: speicher,
        rueckfragen: SitzungsRueckfragen(
          profilLoeschenBestaetigen: (_, {required letztes}) async => true,
          werkzeugEintraegeEntfernen: (_) {
            bereinigungGestartet.complete();
            return bereinigungBeenden.future;
          },
        ),
      );
      addTearDown(sitzungen.dispose);

      await sitzungen.profilWaehlen(1);
      expect(sitzungen.profil.kennung, p2.kennung);

      final loeschen = sitzungen.profilLoeschen();
      await bereinigungGestartet.future;

      // Während die asynchrone Bereinigung läuft, muss der aktive Index bereits
      // auf das verbleibende Profil zeigen (kein RangeError bei Neuaufbau/status).
      expect(sitzungen.instanzen, hasLength(1));
      expect(sitzungen.profil.kennung, p1.kennung);
      expect(sitzungen.aktiv.dienst.profil.kennung, p1.kennung);
      expect(sitzungen.profilStaende(), contains('Moodle'));

      bereinigungBeenden.complete(const []);
      await loeschen;
      expect(sitzungen.profil.kennung, p1.kennung);
    });
  });
}
