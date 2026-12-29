// Instanzprofile sind ein Sonderfall für wenige: Wer nur eine Moodle-Instanz
// hat -- fast jeder --, sieht von Profilen nichts (E32). Erst ab zwei Profilen
// erscheinen die Auswahl und die Namen in Titelzeile und Dialogen; eine weitere
// Instanz verbindet man über die Einstellungen. Dazu: die Stufe „keine" eines
// Profils im Hintergrund bleibt sichtbar (E20), und ein veraltetes
// gespeichertes Passwort erzeugt genau einen Fehlversuch (E7).
//
// Die Einstellungen schreiben hier nichts: Eine Unterklasse ersetzt `speichern`,
// denn sonst überschriebe der Test die echte Einstellungsdatei der App.
//
// Am Ende stehen die Dialoge zu Plugins (Zustimmung beim Start, Eintrag
// „Plugins“ in den Einstellungen): Auch sie zeigen Profile erst ab dem zweiten
// (E32), und die Zustimmung ist wie eine Freigabe nur mit der Maus und erst
// nach der Wartezeit zu entscheiden (E4). Ebenso der Dialog vor dem Anhängen
// eines Entwicklungs-Plugins (`--plugin-entwicklung`), der bei jedem Start
// fragt und nichts speichert.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/main.dart';
import 'package:moocp/anmeldeart_bereich.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/arbeitsordner.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einrichtung_dialog.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/kommandozeile.dart';
import 'package:moocp/nur_maus.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/mcp/bruecke.dart' show werkzeuglisteFuerStart;
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/anmeldeseite.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/adressmuster.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/entwicklung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/schnittstelle.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'hilfen/anmeldeseiten.dart';
import 'hilfen/echte_ein_ausgabe.dart';
import 'hilfen/nur_maus.dart';

/// Die Werkzeugliste der Brücke wird in den Tests nie aus der echten
/// Einstellungsdatei gebildet (A2) und nie im echten Kanalordner abgelegt: Ohne
/// eigene Angabe liest sie nichts und legt den Kanal dieses Systems nicht an.
File _keineDatei() => File('/nicht/vorhanden/einstellungen.json');
Directory _keinOrdner() => Directory('/nicht/vorhanden/plugins');

/// Die Orte der Werkzeugliste, wenn ein Test nichts Eigenes verlangt: ein
/// Kanal in einem Testordner.
WerkzeuglisteOrt _tempListe() {
  final d = Directory.systemTemp.createTempSync('moocp_liste_');
  addTearDown(() => ordnerLoeschen(d));
  return WerkzeuglisteOrt(kanal: _MerkKanal(p.join(d.path, 'k')), einstellungen: _keineDatei, plugins: _keinOrdner);
}

/// Was der Dialog „KI-Werkzeuge einrichten“ nach erfolgreichem
/// „Aktualisieren“ sagt.
/// Der Dialog „KI-Werkzeuge einrichten“ hat zwei Schritte; Skills und
/// „Installieren“ stehen im zweiten. Fehlt nur etwas an den Skills, beginnt
/// der Dialog schon dort.
Future<void> _zumZweitenSchritt(WidgetTester tester) async {
  final weiter = find.byKey(const Key('einrichtung-weiter'));
  if (weiter.evaluate().isEmpty) return;
  await tester.tap(weiter);
  await tester.pumpAndSettle();
}

const _eingerichtetText = 'Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.';

/// Wartet, bis der Kanal die Liste für [mcpName] abgelegt hat: Die Liste
/// entsteht im Hintergrund, liest Dateien, und ihre Fortsetzungen laufen in der
/// Zone des Widget-Tests, also nur, wenn dieser weitertaktet.
Future<void> _listeWarten(WidgetTester tester, _MerkKanal kanal, String mcpName) => bisErfuellt(
      tester,
      () => kanal.abgelegt.contains(mcpName),
      was: 'Werkzeugliste für $mcpName abgelegt',
      diagnose: () => 'abgelegt=${kanal.abgelegt}',
    );

/// Ein Kanal in einem Testordner, der mitschreibt, was er ablegt.
class _MerkKanal extends UnixKanal {
  _MerkKanal(String ordner) : super(ketten: () => [[ordner]]);
  final abgelegt = <String>[];

  @override
  Future<void> listeAblegen(String name, String json) {
    abgelegt.add(name);
    return super.listeAblegen(name, json);
  }
}

class _EinstellungenOhneDatei extends Einstellungen {
  _EinstellungenOhneDatei({super.profile, super.plugins});
  int gespeichert = 0;

  @override
  Future<void> speichern() async => gespeichert++;
}

/// Ein sicherer Speicher, der lesen lässt, aber jedes Schreiben als Fehler
/// meldet, etwa ein gesperrter Schlüsselbund.
class _SpeicherOhneSchreiben extends TestFlutterSecureStoragePlatform {
  _SpeicherOhneSchreiben(super.data);
  int schreibversuche = 0;

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    schreibversuche++;
    throw PlatformException(code: 'Speicher nicht erreichbar');
  }
}

/// Ein sicherer Speicher, der nichts löschen lässt.
class _SpeicherOhneLoeschen extends TestFlutterSecureStoragePlatform {
  _SpeicherOhneLoeschen(super.data);

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async =>
      throw PlatformException(code: 'Speicher nicht erreichbar');
}

/// Ein Zugang, der sich nicht ins Netz wagt: zählt die Versuche und lehnt auf
/// Wunsch ausdrücklich ab, wie Moodle bei einem falschen Passwort.
class _Zugang extends MoodleZugang {
  _Zugang(super.protokoll, {this.ablehnen = false, this.unerreichbar = false});
  final bool ablehnen;
  final bool unerreichbar;
  int versuche = 0;

  /// Was an Moodle ginge: „Adresse|Passwort“ je Versuch.
  final gesendet = <String>[];

  /// Die erwartete Instanzadresse je Versuch (null: ein getipptes Passwort).
  final erwartet = <String?>[];

  /// Wie nach einer gelungenen Anmeldung: die eingegebene Adresse als
  /// bestätigte Instanzadresse (E40).
  Instanzadresse? _bestaetigt;

  @override
  Instanzadresse? get instanz => _bestaetigt;

  @override
  Future<void> anmelden(String adresse, String benutzer, String passwort, {String? erwarteteInstanzadresse}) async {
    versuche++;
    gesendet.add('$adresse|$passwort');
    erwartet.add(erwarteteInstanzadresse);
    if (unerreichbar) throw MoodleNichtErreichbar('Moodle ist nicht erreichbar.');
    if (ablehnen) {
      throw MoodleAnmeldungAbgelehnt('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.');
    }
    _bestaetigt = Instanzadresse.ausEingabe(adresse);
  }
}

/// Ein Zugang, dessen Versuche offen bleiben, bis der Test sie beendet: So
/// lässt sich beobachten, was die App tut, während eine Anmeldung noch läuft
/// (#284).
class _OffenerZugang extends _Zugang {
  _OffenerZugang(super.protokoll);

  /// Je Versuch: erfüllt der Test ihn mit einem Fehler, endet der Versuch so.
  final offen = <Completer<void>>[];

  /// Der Benutzername je Versuch.
  final benutzernamen = <String>[];

  @override
  Future<void> anmelden(String adresse, String benutzer, String passwort, {String? erwarteteInstanzadresse}) {
    versuche++;
    gesendet.add('$adresse|$passwort');
    erwartet.add(erwarteteInstanzadresse);
    benutzernamen.add(benutzer);
    final c = Completer<void>();
    offen.add(c);
    return c.future;
  }

  void versuchAblehnen() =>
      offen.last.completeError(MoodleAnmeldungAbgelehnt('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.'));

  void versuchUnerreichbar() => offen.last.completeError(MoodleNichtErreichbar('Moodle ist nicht erreichbar.'));

  /// Weder angemeldet noch abgelehnt noch „nicht erreichbar“, etwa wenn die
  /// Antwort nach dem Passwort verloren geht.
  void versuchUnklar() => offen.last.completeError(MoodleFehler('Anmeldung fehlgeschlagen: Antwort nicht lesbar.'));
}

Profil _profil(String kennung, String name, String mcp, int port, {Bestaetigungen stufe = Bestaetigungen.mittel}) =>
    Profil(
      kennung: kennung,
      name: name,
      adresse: 'https://$mcp.schule.example',
      port: port,
      mcpName: mcp,
      bestaetigungen: stufe,
    );

Instanz _instanz(Einstellungen e, Protokoll protokoll, Profil profil,
    {bool ablehnen = false, bool unerreichbar = false, _Zugang Function(Protokoll ansicht)? zugangErstellen}) {
  final ansicht = protokoll.fuer(profil.name);
  final zugang = zugangErstellen?.call(ansicht) ?? _Zugang(ansicht, ablehnen: ablehnen, unerreichbar: unerreichbar);
  final freigaben = Freigaben(ansicht, stufe: profil.bestaetigungen);
  return Instanz(zugang, freigaben, McpDienst(e, zugang, ansicht, freigaben, 'arbeitsordner', profil: profil));
}

/// Die Profile, für die die App zuletzt die Einrichtung geprüft hat.
List<Einrichtungsprofil> _geprueft = const [];

/// Alles eingerichtet: Die echte Prüfung sähe auf dem Rechner nach.
Future<Einrichtungsstand> _eingerichtet() async => Einrichtungsstand(
      werkzeuge: [
        Werkzeugstand(
          werkzeug: ClaudeCode(EinrichtungsUmgebung(variablen: const {})),
          gewaehlt: true,
          verbindungen: [Profilverbindung(const Einrichtungsprofil('Moodle', 'moodle'), Verbindung.aktuell)],
          skills: const [],
          stand: const {},
          entfernen: const {},
        ),
      ],
      skills: const [],
    );

class _Aufbau {
  _Aufbau(this.einstellungen, this.protokoll, this.instanzen);
  final _EinstellungenOhneDatei einstellungen;
  final Protokoll protokoll;
  final List<Instanz> instanzen;
}

/// Ein gefundenes Plugin, ohne dass etwas auf der Platte liegt: Prüfsumme und
/// Beschreibung stehen fest im Speicher.
PluginEintrag _pluginEintrag({
  String ordner = 'beispiel',
  String version = '1.0',
  List<Zusatzadresse> adressen = const [],
  List<String> quellen = const [],
  String? fehler,
  int schnittstelle = 3,
}) {
  if (fehler != null) return PluginEintrag(ordner: ordner, pfad: 'plugins/$ordner', fehler: fehler);
  final urteil = schnittstelleUrteil(schnittstelle);
  return PluginEintrag(
    ordner: ordner,
    pfad: 'plugins/$ordner',
    pruefsumme: 'summe-$version',
    beschreibung: PluginBeschreibung(
      name: 'Beispiel-Plugin',
      kurzname: 'beispiel',
      version: version,
      schnittstelle: schnittstelle,
      programm: 'beispiel.exe',
      herkunft: 'Beispiel-Projekt',
      zusatzadressen: adressen,
      updateQuellen: quellen,
    ),
    fehler: urteil == SchnittstellenUrteil.passt ? null : schnittstelleGrund(urteil, schnittstelle),
    unpassend: urteil == SchnittstellenUrteil.passt ? null : urteil,
  );
}

final _lesen = Zusatzadresse(Adressmuster.parsen('/mod/beispiel/*'), ZugriffsArt.lesen, 'Liest die Seiten der Aktivität.');
final _schreiben = Zusatzadresse(Adressmuster.parsen('/mod/beispiel/save.php'), ZugriffsArt.schreiben, 'Speichert die Einstellungen.');

/// Laufende Plugins, die nichts starten und sich nirgends verbinden: Sie
/// halten nur fest, was die App von ihnen verlangt.
class _Laufende extends LaufendePlugins {
  _Laufende(super.protokoll);
  final angehaengt = <EntwicklungsPlugin>[];
  int gestartet = 0;

  @override
  Future<void> anhaengen(EntwicklungsPlugin plugin, {required Set<String> eingebaut}) async => angehaengt.add(plugin);

  @override
  Future<void> starten(Plugins plugins, {required Set<String> eingebaut}) async => gestartet++;
}

/// Ein Entwicklungs-Plugin wie nach entwicklungVorbereiten.
EntwicklungsPlugin _entwicklungsPlugin({List<Zusatzadresse> adressen = const []}) => EntwicklungsPlugin(
      'geheimer-schluessel-des-tests',
      ordner: r'C:\Entwicklung\beispiel',
      port: 47900,
      beschreibung: PluginBeschreibung(
        name: 'Beispiel-Plugin',
        kurzname: 'beispiel',
        version: '1.0',
        schnittstelle: 3,
        programm: 'beispiel.exe',
        herkunft: 'Beispiel-Projekt',
        zusatzadressen: adressen,
        entwicklungsPort: 47900,
      ),
    );

/// Zugestimmt, für den Stand, den [_pluginEintrag] liefert.
PluginEntscheidung _zugestimmt(Set<String> profile, {bool ja = true}) =>
    PluginEntscheidung(version: '1.0', pruefsumme: 'summe-1.0', zugestimmt: ja, profile: profile);

/// Unter „Plugins“ steht der Name auch in der Liste; gemeint sind die
/// Einzelheiten rechts.
Finder _inEinzelheiten(Finder was) => find.descendant(of: find.byKey(const Key('plugin-details')), matching: was);

void main() {
  late Directory brueckenOrdner;
  late String brueckenPfad;
  setUp(() {
    // Die Brücke, die die Einrichtung einträgt: eine Datei im Testordner.
    brueckenOrdner = Directory.systemTemp.createTempSync('moocp_bruecke_');
    brueckenPfad = (File(p.join(brueckenOrdner.path, brueckeExe))..writeAsStringSync('x')).path;
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    PackageInfo.setMockInitialValues(
        appName: 'moocp', packageName: 'moocp', version: '0.9.4', buildNumber: '1', buildSignature: '');
  });
  tearDown(() async {
    await ordnerLoeschen(brueckenOrdner);
  });

  /// Startet die App wie `main`: das erste Profil ist das Hauptprofil, die
  /// übrigen kommen als `weitere`, und `instanzErstellen` gibt es immer.
  Future<_Aufbau> starten(
    WidgetTester tester,
    List<Profil> profile, {
    List<bool> ablehnen = const [],
    bool unerreichbar = false,
    List<PluginEintrag> plugins = const [],
    Map<String, PluginEntscheidung> entscheidungen = const {},
    List<String>? ablauf,
    EntwicklungsPlugin Function()? entwicklung,
    LaufendePlugins? laufende,
    double breite = 2000,
    double hoehe = 1200,
    double textScale = 1.0,
    WerkzeuglisteOrt? liste,
    Map<int, _Zugang Function(Protokoll ansicht)> zugaenge = const {},
  }) async {
    tester.view.physicalSize = Size(breite, hoehe);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.reset();
    });
    final einstellungen = _EinstellungenOhneDatei(profile: profile, plugins: entscheidungen);
    final protokoll = Protokoll();
    final instanzen = [
      for (var i = 0; i < einstellungen.profile.length; i++)
        _instanz(einstellungen, protokoll, einstellungen.profile[i],
            ablehnen: i < ablehnen.length && ablehnen[i], unerreichbar: unerreichbar, zugangErstellen: zugaenge[i]),
    ];
    await tester.pumpWidget(MoocpApp(
      einstellungen,
      protokoll,
      instanzen.first.moodle,
      instanzen.first.dienst,
      instanzen.first.freigaben,
      const Arbeitsordner('arbeitsordner'),
      weitere: instanzen.sublist(1),
      profilWerkzeuge: const [],
      instanzErstellen: (neu) => _instanz(einstellungen, protokoll, neu),
      einrichtungsstand: (profile) {
        _geprueft = profile;
        ablauf?.add('einrichtung');
        return _eingerichtet();
      },
      pluginsLaden: plugins.isEmpty
          ? null
          : () async {
              ablauf?.add('plugins');
              // Die Einträge haben keinen echten Ordner: Die Prüfung vor der
              // Zustimmung (#437) liefert deshalb die Prüfsumme des Eintrags.
              return Plugins(
                einstellungen,
                protokoll,
                plugins,
                pruefsummeBilden: (ordner) async => (
                  summe: plugins.firstWhere((e) => e.pfad == ordner.path).pruefsumme!,
                  verknuepfungen: const <String, String>{},
                ),
              );
            },
      laufendePlugins: laufende,
      werkzeuglisteOrt: liste ?? _tempListe(),
      entwicklungVorbereiten: entwicklung == null
          ? null
          : () {
              ablauf?.add('entwicklung');
              return entwicklung();
            },
    ));
    await tester.pumpAndSettle();
    return _Aufbau(einstellungen, protokoll, instanzen);
  }

  final standard = _profil(Profil.standardKennung, 'Moodle', 'moodle', 47811);
  final test = _profil('k2', 'Moodle Test', 'moodle-test', 47812);

  testWidgets('die Einrichtung prüft alle Instanzprofile, auch nie angemeldete', (tester) async {
    await starten(tester, [standard, test]);

    expect(_geprueft.map((pr) => (pr.name, pr.mcpName)), [('Moodle', 'moodle'), ('Moodle Test', 'moodle-test')]);
  });

  group('Ein Profil: die App sieht aus wie vor den Profilen', () {

    testWidgets('die Einstellungen bieten unten eine weitere Instanz an; sie führt zum Profil-Dialog', (tester) async {
      final a = await starten(tester, [standard]);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-instances')));
      await tester.pumpAndSettle();
      expect(find.text('Weitere Moodle-Instanz verbinden …'), findsOneWidget);

      await tester.tap(find.byKey(const Key('add-profile')));
      await tester.pumpAndSettle();
      expect(find.text('Moodle-Profil hinzufügen'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
      await tester.pump();
      await tester.tap(find.text('Hinzufügen'));
      await tester.pumpAndSettle();

      // Das neue Profil richtet die KI-Werkzeuge mit seinem Namen ein; erst jetzt steht er im Titel.
      expect(find.textContaining('Moodle Test (moodle-test)'), findsWidgets);
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();

      expect(find.text('Moodle-Profil'), findsOneWidget, reason: 'ab zwei Profilen die Auswahl');
      expect(find.text('moocp — Moodle Test (moodle-test)'), findsOneWidget);
      expect(a.einstellungen.profile, hasLength(2));
      final neu = a.einstellungen.profile.last;
      expect(jsonEncode(neu.toJson()), isNot(contains('schluessel')), reason: 'es gibt keinen Zugangsschlüssel mehr');
      expect(a.einstellungen.gespeichert, greaterThan(0));
    });
  });

  group('Werkzeugliste der Brücke (Linux, Mac)', () {
    late Directory wurzel;
    late _MerkKanal kanal;
    setUp(() {
      wurzel = Directory.systemTemp.createTempSync('moocp_liste_');
      kanal = _MerkKanal(p.join(wurzel.path, 'k'));
    });
    tearDown(() => ordnerLoeschen(wurzel));

    testWidgets('ein Profil, das zur Laufzeit dazukommt, hat seine Liste, wenn die Einrichtung seinen Eintrag setzt', (tester) async {
      final a = await starten(tester, [standard], liste: WerkzeuglisteOrt(kanal: kanal, einstellungen: _keineDatei, plugins: _keinOrdner));
      expect(await werkzeuglisteFuerStart(File('moocp'), 'moodle-test', ort: kanal), isNull);

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-instances')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-profile')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('profile-name')), 'Moodle Test');
      await tester.enterText(find.byKey(const Key('profile-address')), 'https://test.schule.example');
      await tester.pump();
      await tester.tap(find.text('Hinzufügen'));
      await tester.pumpAndSettle();

      expect(a.einstellungen.profile.last.mcpName, 'moodle-test');
      await _listeWarten(tester, kanal, 'moodle-test');
      final l = await werkzeuglisteFuerStart(File('moocp'), 'moodle-test', ort: kanal);
      expect(l, isNotNull, reason: 'die Brücke beantwortet initialize für das neue Profil, solange die App läuft');
      expect(l!.initialize, isNotEmpty);
      expect(l.tools['tools'], isNotEmpty);
      expect(kanal.abgelegt, contains('moodle-test'));
    }, skip: Platform.isWindows);
  });

  group('Profil löschen im Dialog „Moodle-Profil bearbeiten“ (#524)', () {
    Future<void> loeschenWaehlen(WidgetTester tester) async {
      await tester.tap(find.text('Profil bearbeiten'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile-delete')));
      await tester.pumpAndSettle();
      expect(find.text('MCP-Profil löschen?'), findsOneWidget, reason: 'zweite Sicherung');
    }

    testWidgets('ein weiteres Profil: Abbrechen löscht nichts, Bestätigen löscht', (tester) async {
      final a = await starten(tester, [standard, test]);
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Moodle Test (moodle-test)').last);
      await tester.pumpAndSettle();

      await loeschenWaehlen(tester);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(a.einstellungen.profile, hasLength(2));

      await loeschenWaehlen(tester);
      await tester.tap(find.text('Profil löschen').last);
      await tester.pumpAndSettle();
      expect(a.einstellungen.profile.map((x) => x.kennung), [Profil.standardKennung]);
    });

    testWidgets('das Standardprofil lässt sich löschen, das andere bleibt', (tester) async {
      final a = await starten(tester, [standard, test]);

      await loeschenWaehlen(tester);
      await tester.tap(find.text('Profil löschen').last);
      await tester.pumpAndSettle();
      expect(a.einstellungen.profile.map((x) => x.kennung), ['k2']);
      expect(find.text('Profil bearbeiten'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<int>), findsNothing, reason: 'ein Profil: keine Auswahl');
    });

    testWidgets('das einzige Profil lässt sich löschen: danach wie frisch eingerichtet', (tester) async {
      final a = await starten(tester, [standard]);

      await loeschenWaehlen(tester);
      await tester.tap(find.text('Profil löschen').last);
      await tester.pumpAndSettle();
      expect(a.einstellungen.profile, isEmpty);
      expect(find.text('Moodle-Anmeldung'), findsOneWidget, reason: 'die App läuft weiter, mit leerem Profil');
      expect(find.text('Profil bearbeiten'), findsOneWidget);
    });
  });

  group('Stufe „keine" bleibt sichtbar (E20)', () {
    final testOhneRueckfrage = _profil('k2', 'Moodle Test', 'moodle-test', 47812, stufe: Bestaetigungen.keine);

    testWidgets('beim Start steht jedes Profil mit „keine" im Protokoll, auch das nicht angezeigte', (tester) async {
      final a = await starten(tester, [standard, testOhneRueckfrage]);
      final texte = a.protokoll.eintraege.map((e) => e.text).toList();
      expect(texte.where((t) => t.contains('[Moodle Test] Bestätigungen: keine')), hasLength(1));
      expect(texte.where((t) => t.contains('[Moodle] Bestätigungen')), isEmpty, reason: 'mittel: kein Eintrag');
    });
  });

  group('Ein abgelehntes gespeichertes Passwort erzeugt genau einen Fehlversuch (E7)', () {
    const sicher = FlutterSecureStorage();

    void gespeichert(String kennung, {String passwort = 'altes-passwort'}) {
      final suffix = kennung == Profil.standardKennung ? '' : '.$kennung';
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken$suffix': true,
        'anmeldung.instanzbenutzer$suffix': 'e.mustermann',
        // Die Instanzadresse, zu der die Anmeldedaten gespeichert wurden (E7).
        'anmeldung.instanzadresse$suffix':
            'https://${kennung == Profil.standardKennung ? 'moodle' : 'moodle-test'}.schule.example',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort$suffix': passwort});
    }

    testWidgets('der Start versucht es einmal, verwirft das Passwort, und Profilwechsel melden nicht wieder an', (tester) async {
      gespeichert(Profil.standardKennung);
      final a = await starten(tester, [standard, test], ablehnen: [true, false]);

      expect((a.instanzen[0].moodle as _Zugang).versuche, 1, reason: 'der Start meldet mit dem gespeicherten Passwort an');
      expect(await sicher.read(key: 'anmeldung.passwort'), isNull, reason: 'abgelehnt: verworfen');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue, reason: 'Haken und Benutzername bleiben');
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      final texte = a.protokoll.eintraege.map((e) => e.text).join('\n');
      expect(texte, contains('Gespeichertes Passwort verworfen'));
      expect(texte, isNot(contains('altes-passwort')));

      // Wechsel zum anderen Profil und zurück: kein zweiter Fehlversuch.
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Moodle Test (moodle-test)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Moodle (moodle)').last);
      await tester.pumpAndSettle();
      expect((a.instanzen[0].moodle as _Zugang).versuche, 1, reason: 'ohne neues Passwort meldet der Wechsel nicht an');
    });

    testWidgets('der Start meldet auch das nicht sichtbare Profil an und verwirft dessen Passwort, wenn Moodle es ablehnt', (tester) async {
      gespeichert('k2', passwort: 'veraltet');
      final a = await starten(tester, [standard, test], ablehnen: [false, true]);
      expect((a.instanzen[1].moodle as _Zugang).versuche, 1, reason: 'der Start meldet jedes Profil mit gespeicherten Anmeldedaten an');
      expect(await sicher.read(key: 'anmeldung.passwort.k2'), isNull, reason: 'abgelehnt: verworfen');

      Future<void> wechseln(String eintrag) async {
        await tester.tap(find.byType(DropdownButtonFormField<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(eintrag).last);
        await tester.pumpAndSettle();
      }

      await wechseln('Moodle Test (moodle-test)');
      await wechseln('Moodle (moodle)');
      await wechseln('Moodle Test (moodle-test)');
      expect((a.instanzen[1].moodle as _Zugang).versuche, 1, reason: 'jeder Wechsel wäre ein weiterer Fehlversuch');
    });
  });

  group('A rejected password that cannot be deleted does not go out again after a restart (#423)', () {
    const stored = {
      'anmeldung.merken': true,
      'anmeldung.instanzbenutzer': 'e.mustermann',
      'anmeldung.instanzadresse': 'https://moodle.schule.example',
    };

    void storeLoginData() {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues(stored);
      FlutterSecureStoragePlatform.instance = _SpeicherOhneLoeschen({'anmeldung.passwort': 'altes-passwort'});
    }

    testWidgets('rejected at start, the keyring does not delete: the next start sends nothing and asks for the password',
        (tester) async {
      storeLoginData();
      final a = await starten(tester, [standard], ablehnen: [true]);
      expect((a.instanzen[0].moodle as _Zugang).versuche, 1);
      expect(find.textContaining('Das gespeicherte Passwort ist verworfen'), findsOneWidget);

      // Restart with the same storage.
      await tester.pumpWidget(const SizedBox());
      final b = await starten(tester, [standard], ablehnen: [true]);

      expect((b.instanzen[0].moodle as _Zugang).versuche, 0, reason: 'no second failed attempt');
      expect(find.text(Anmeldedaten.missingPasswordText), findsOneWidget);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Benutzername')).controller!.text, 'e.mustermann');
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).controller!.text, isEmpty);
    });
  });

  group('Gespeicherte Passwörter: Profilwechsel während der Start-Anmeldung, „nicht erreichbar“, Neuanmeldung (#284)', () {
    const sicher = FlutterSecureStorage();

    /// Gespeicherte Anmeldedaten des Profils [kennung] zu seiner eigenen
    /// Instanzadresse ([_profil]).
    void speicher(String kennung, {String passwort = 'geheim'}) {
      final suffix = kennung == Profil.standardKennung ? '' : '.$kennung';
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken$suffix': true,
        'anmeldung.instanzbenutzer$suffix': 'e.mustermann',
        'anmeldung.instanzadresse$suffix':
            'https://${kennung == Profil.standardKennung ? 'moodle' : 'moodle-test'}.schule.example',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort$suffix': passwort});
    }

    Future<void> wechseln(WidgetTester tester, String eintrag) async {
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(eintrag).last);
      await tester.pumpAndSettle();
    }

    TextField feld(WidgetTester tester, String beschriftung) =>
        tester.widget<TextField>(find.widgetWithText(TextField, beschriftung));

    _OffenerZugang offen(Protokoll ansicht) => _OffenerZugang(ansicht);

    testWidgets('Wechsel, während der Start das Profil anmeldet: lehnt Moodle ab, kein zweiter Versuch (4)', (tester) async {
      speicher('k2', passwort: 'veraltet');
      final a = await starten(tester, [standard, test], zugaenge: {1: offen});
      final z = a.instanzen[1].moodle as _OffenerZugang;
      expect(z.versuche, 1, reason: 'der Start meldet das Profil im Hintergrund an, der Versuch läuft noch');

      await wechseln(tester, 'Moodle Test (moodle-test)');
      z.versuchAblehnen();
      await tester.pumpAndSettle();

      expect(z.versuche, 1, reason: 'dasselbe abgelehnte Passwort wäre ein zweiter Fehlversuch (E7)');
      expect(await sicher.read(key: 'anmeldung.passwort.k2'), isNull, reason: 'abgelehnt: verworfen');
      expect(feld(tester, 'Passwort').controller!.text, isEmpty);
    });

    testWidgets('Wechsel, während der Start das Profil anmeldet: der Versuch danach sendet nur das Gespeicherte, nie die Felder (7)',
        (tester) async {
      speicher('k2');
      final a = await starten(tester, [standard, test], zugaenge: {1: offen});
      final z = a.instanzen[1].moodle as _OffenerZugang;

      await wechseln(tester, 'Moodle Test (moodle-test)');
      // Was in die Felder kommt, etwa die Zugangsdaten einer anderen Schule,
      // gehört nicht zu diesem Profil: während des Wartens und noch beim
      // Übernehmen der geladenen Daten.
      final benutzer = feld(tester, 'Benutzername').controller!;
      final passwort = feld(tester, 'Passwort').controller!;
      benutzer.text = 'andere.schule';
      passwort.text = 'anderes-passwort';
      passwort.addListener(() {
        if (passwort.text == 'geheim') benutzer.text = 'andere.schule';
      });
      z.versuchUnerreichbar();
      await tester.pumpAndSettle();

      expect(z.versuche, 2, reason: 'nach „nicht erreichbar“ versucht es der Wechsel noch einmal');
      expect(benutzer.text, 'andere.schule', reason: 'das Feld ist beim Senden wirklich ein anderes');
      expect(z.gesendet.last, 'https://moodle-test.schule.example|geheim');
      expect(z.benutzernamen.last, 'e.mustermann');
      expect(z.erwartet.last, 'https://moodle-test.schule.example', reason: 'nur an die gespeicherte Instanzadresse (E40)');
    });

    testWidgets('nach „nicht erreichbar“ „Anmelden“ mit dem unveränderten gespeicherten Passwort: abgelehnt, verworfen (5)',
        (tester) async {
      speicher(Profil.standardKennung);
      final a = await starten(tester, [standard], zugaenge: {0: offen});
      final z = a.instanzen[0].moodle as _OffenerZugang;
      expect(z.versuche, 1, reason: 'der Start meldet mit dem gespeicherten Passwort an');
      z.versuchUnerreichbar();
      await tester.pumpAndSettle();
      expect(feld(tester, 'Passwort').controller!.text, 'geheim', reason: 'nicht erreichbar: das Passwort bleibt im Feld');

      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      z.versuchAblehnen();
      await tester.pumpAndSettle();

      expect(z.versuche, 2);
      expect(await sicher.read(key: 'anmeldung.passwort'), isNull, reason: 'sonst versuchte der nächste Start es wieder');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken'), isTrue, reason: 'Haken und Benutzername bleiben');
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      expect(a.protokoll.eintraege.map((e) => e.text).join('\n'), contains('Gespeichertes Passwort verworfen'));
    });

    testWidgets('nach „nicht erreichbar“ ein selbst getipptes Passwort: abgelehnt, das gespeicherte bleibt (5, Gegenprobe)',
        (tester) async {
      speicher(Profil.standardKennung);
      final a = await starten(tester, [standard], zugaenge: {0: offen});
      final z = a.instanzen[0].moodle as _OffenerZugang;
      z.versuchUnerreichbar();
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), 'vertippt');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      z.versuchAblehnen();
      await tester.pumpAndSettle();

      expect(z.gesendet.last, 'https://moodle.schule.example|vertippt');
      expect(await sicher.read(key: 'anmeldung.passwort'), 'geheim');
    });

    testWidgets('endet der Startversuch ohne klaren Ausgang, meldet ein Wechsel nicht von selbst noch einmal an (4)', (tester) async {
      speicher('k2');
      final a = await starten(tester, [standard, test], zugaenge: {1: offen});
      final z = a.instanzen[1].moodle as _OffenerZugang;
      z.versuchUnklar();
      await tester.pumpAndSettle();

      await wechseln(tester, 'Moodle Test (moodle-test)');
      expect(z.versuche, 1, reason: 'nur nach „nicht erreichbar“ versucht es ein Wechsel noch einmal');
      expect(feld(tester, 'Passwort').controller!.text, 'geheim', reason: '„Anmelden“ bleibt möglich');
    });

    testWidgets('nach einer abgelehnten Neuanmeldung sendet „Anmelden“ das abgelehnte gespeicherte Passwort nicht noch einmal (6)',
        (tester) async {
      speicher(Profil.standardKennung);
      final a = await starten(tester, [standard], zugaenge: {0: offen});
      final z = a.instanzen[0].moodle as _OffenerZugang;
      z.versuchUnerreichbar();
      await tester.pumpAndSettle();
      expect(feld(tester, 'Passwort').controller!.text, 'geheim');

      // Inzwischen lehnt Moodle die stille Neuanmeldung mit diesem Passwort ab.
      await a.instanzen[0].moodle.neuanmeldungAbgelehnt!('e.mustermann', 'geheim', 'https://moodle.schule.example');
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();

      expect(z.versuche, 1, reason: 'ein zweiter Fehlversuch mit demselben Passwort (E7)');
      expect(feld(tester, 'Passwort').controller!.text, isEmpty);
      expect(find.text('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.'), findsOneWidget);
    });

    testWidgets('lehnt Moodle die stille Neuanmeldung eines Profils im Hintergrund ab, verwirft die App sein gespeichertes Passwort (6)',
        (tester) async {
      speicher('k2');
      final a = await starten(tester, [standard, test]);
      final abgelehnt = a.instanzen[1].moodle.neuanmeldungAbgelehnt;
      expect(abgelehnt, isNotNull, reason: 'auch für das Profil, das gerade nicht sichtbar ist');

      await abgelehnt!('e.mustermann', 'anderes-passwort', 'https://moodle-test.schule.example');
      expect(await sicher.read(key: 'anmeldung.passwort.k2'), 'geheim', reason: 'inzwischen gespeichert ist ein anderes: es bleibt');

      await abgelehnt('e.mustermann', 'geheim', 'https://moodle-test.schule.example');
      expect(await sicher.read(key: 'anmeldung.passwort.k2'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('anmeldung.merken.k2'), isTrue);
      expect(prefs.getString('anmeldung.instanzbenutzer.k2'), 'e.mustermann');
    });
  });

  group('Gespeicherte Anmeldedaten gehören zu einer Instanzadresse (E7)', () {
    const sicher = FlutterSecureStorage();
    const alt = 'https://alt.schule.example';

    /// Gespeicherte Anmeldedaten des Profils zur Instanzadresse
    /// [instanzadresse].
    void speicher(String kennung, String instanzadresse, {String passwort = 'geheim'}) {
      final suffix = kennung == Profil.standardKennung ? '' : '.$kennung';
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken$suffix': true,
        'anmeldung.instanzbenutzer$suffix': 'e.mustermann',
        'anmeldung.instanzadresse$suffix': instanzadresse,
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort$suffix': passwort});
    }

    _Zugang zugang(_Aufbau a, int i) => a.instanzen[i].moodle as _Zugang;

    testWidgets('Start: Adresse des sichtbaren Profils geändert – kein Versuch, Passwort bleibt gesperrt, Hinweis im Fenster',
        (tester) async {
      speicher(Profil.standardKennung, alt);
      final a = await starten(tester, [standard]);

      expect(zugang(a, 0).versuche, 0, reason: 'das alte Passwort geht an keine andere Instanz');
      expect(zugang(a, 0).gesendet, isEmpty);
      expect(find.text(Anmeldedaten.instanzHinweisText), findsOneWidget);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).controller!.text, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.instanzadresse'), alt, reason: 'nur eine erfolgreiche Anmeldung ändert die Instanzadresse');
      expect(await sicher.read(key: 'anmeldung.passwort'), 'geheim');
    });

    testWidgets('nach dem Update (nur alte Schlüssel): Hinweis, Anmeldung von Hand speichert die Instanzadresse, der nächste Start meldet selbst an',
        (tester) async {
      // So steht es nach dem Update von 0.13: alte Schlüssel, die nie gelesen werden.
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.benutzer': 'e.mustermann',
        'anmeldung.herkunft': 'https://moodle.schule.example:443',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'moodle.passwort': 'altes-passwort'});
      var a = await starten(tester, [standard]);
      expect(zugang(a, 0).versuche, 0);
      // Nothing assigned yet: a missing password, not a changed address (#424).
      expect(find.text(Anmeldedaten.missingPasswordText), findsOneWidget);
      expect(find.text(Anmeldedaten.instanzHinweisText), findsNothing);

      await tester.enterText(find.widgetWithText(TextField, 'Benutzername'), 'e.mustermann');
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), 'neues-passwort');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      expect(zugang(a, 0).gesendet, ['https://moodle.schule.example|neues-passwort']);
      expect(zugang(a, 0).erwartet, [null], reason: 'getippt: keine Instanzadresse, die Moodle bestätigen muss');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.instanzadresse'), 'https://moodle.schule.example');
      expect(prefs.getString('anmeldung.instanzbenutzer'), 'e.mustermann');
      expect(await sicher.read(key: 'anmeldung.passwort'), 'neues-passwort');
      // Die alten Schlüssel sind aufgeräumt.
      expect(prefs.getString('anmeldung.benutzer'), isNull);
      expect(prefs.getString('anmeldung.herkunft'), isNull);
      expect(await sicher.read(key: 'moodle.passwort'), isNull);

      // Neustart mit demselben Speicher: Das Fenster verschwindet, ein neues entsteht.
      await tester.pumpWidget(const SizedBox());
      a = await starten(tester, [standard]);
      expect(zugang(a, 0).gesendet, ['https://moodle.schule.example|neues-passwort']);
      // Gespeichert: nur an die gespeicherte Instanzadresse (E40).
      expect(zugang(a, 0).erwartet, ['https://moodle.schule.example']);
      expect(find.text(Anmeldedaten.instanzHinweisText), findsNothing);
      expect(find.text(Anmeldedaten.missingPasswordText), findsNothing);
    });

    for (final fehlt in ['instanzadresse', 'instanzbenutzer', 'passwort']) {
      testWidgets('beim Start fehlt $fehlt: Hinweis und keine automatische Anmeldung', (tester) async {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          'anmeldung.merken': true,
          if (fehlt != 'instanzadresse') 'anmeldung.instanzadresse': standard.adresse,
          if (fehlt != 'instanzbenutzer') 'anmeldung.instanzbenutzer': 'e.mustermann',
        });
        // ignore: invalid_use_of_visible_for_testing_member
        FlutterSecureStorage.setMockInitialValues({
          if (fehlt != 'passwort') 'anmeldung.passwort': 'geheim',
        });

        final a = await starten(tester, [standard]);
        expect(zugang(a, 0).versuche, 0);
        // The address fits: the hint names the missing password (#424).
        expect(find.text(Anmeldedaten.missingPasswordText), findsOneWidget);
        expect(find.text(Anmeldedaten.instanzHinweisText), findsNothing);
        final feld = find.widgetWithText(TextField, 'Passwort');
        expect(tester.widget<TextField>(feld).controller!.text, isEmpty);
      });
    }

    testWidgets('ein neuer Benutzername leert das geladene Passwortfeld', (tester) async {
      speicher(Profil.standardKennung, 'https://moodle.schule.example');
      await starten(tester, [standard], unerreichbar: true);
      final passwort = find.widgetWithText(TextField, 'Passwort');
      expect(tester.widget<TextField>(passwort).controller!.text, 'geheim');

      await tester.enterText(find.widgetWithText(TextField, 'Benutzername'), 'anderes.konto');
      expect(tester.widget<TextField>(passwort).controller!.text, isEmpty);
      expect(await sicher.read(key: 'anmeldung.passwort'), 'geheim');
    });

    testWidgets('ein vorbelegtes Passwort geht nicht an eine von Hand geänderte Adresse', (tester) async {
      speicher(Profil.standardKennung, 'https://moodle.schule.example');
      final a = await starten(tester, [standard], unerreichbar: true);
      // Moodle war nicht erreichbar: Das Passwort bleibt im Feld.
      expect(zugang(a, 0).versuche, 1);
      Future<String> feld() async =>
          tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).controller!.text;
      expect(await feld(), 'geheim');

      // Gleiche Instanzadresse in anderer Schreibweise: das Passwort bleibt.
      await tester.enterText(find.widgetWithText(TextField, 'Moodle-Adresse'), 'HTTPS://moodle.schule.example:443/');
      await tester.pump();
      expect(await feld(), 'geheim');

      await tester.enterText(find.widgetWithText(TextField, 'Moodle-Adresse'), 'https://moodle2.schule.example');
      await tester.pump();
      expect(await feld(), isEmpty, reason: 'anderer Host: das Passwort ist weg');
      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).decoration!.helperText,
        'Das gespeicherte Passwort gehört zu einer anderen Adresse; bitte das Passwort eingeben.',
        reason: 'the field says why it is empty (#483)',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), 'n');
      await tester.pump();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).decoration!.helperText, isNull,
          reason: 'typing in the field removes the hint');
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), '');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      expect(zugang(a, 0).gesendet.where((x) => x.endsWith('|geheim')), ['https://moodle.schule.example|geheim'],
          reason: 'das gespeicherte Passwort ging nur einmal hinaus, an seine eigene Instanz');
      expect(zugang(a, 0).gesendet, hasLength(1), reason: 'nothing goes to the other address: the password field is empty');
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Anmelden')).onPressed, isNull,
          reason: 'without a password „Anmelden“ is disabled');
    });

    testWidgets('eine automatische Anmeldung schreibt nichts neu: ein Speicherfehler kostet das Gespeicherte nicht',
        (tester) async {
      speicher(Profil.standardKennung, 'https://moodle.schule.example');
      final ohneSchreiben = _SpeicherOhneSchreiben({'anmeldung.passwort': 'geheim'});
      FlutterSecureStoragePlatform.instance = ohneSchreiben;

      final a = await starten(tester, [standard]);

      expect(zugang(a, 0).versuche, 1);
      expect(ohneSchreiben.schreibversuche, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('anmeldung.instanzadresse'), 'https://moodle.schule.example');
    });
  });

  group('Checkbox „Anmeldedaten speichern" shows the stored state (#422)', () {
    Finder checkboxFinder() =>
        find.descendant(of: find.widgetWithText(InkWell, 'Anmeldedaten speichern'), matching: find.byType(Checkbox));

    Checkbox checkbox(WidgetTester tester) => tester.widget<Checkbox>(checkboxFinder());

    /// Stored login data of the default profile for its own address.
    void storeLoginData({String passwort = 'geheim'}) {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({
        'anmeldung.merken': true,
        'anmeldung.instanzbenutzer': 'e.mustermann',
        'anmeldung.instanzadresse': 'https://moodle.schule.example',
      });
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({'anmeldung.passwort': passwort});
    }

    testWidgets('locked while a login runs: the running login has already taken the value', (tester) async {
      final a = await starten(tester, [standard], zugaenge: {0: (ansicht) => _OffenerZugang(ansicht)});
      final z = a.instanzen[0].moodle as _OffenerZugang;
      expect(checkbox(tester).onChanged, isNotNull);

      await tester.enterText(find.widgetWithText(TextField, 'Benutzername'), 'e.mustermann');
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), 'getippt');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      expect(z.versuche, 1, reason: 'the login is still running');
      expect(checkbox(tester).onChanged, isNull);
      await tester.tap(checkboxFinder(), warnIfMissed: false);
      await tester.pump();
      expect(checkbox(tester).value, isFalse);

      z.versuchUnerreichbar();
      await tester.pumpAndSettle();
      expect(checkbox(tester).onChanged, isNotNull);
      expect((await SharedPreferences.getInstance()).getBool('anmeldung.merken'), isNull, reason: 'the tap changed nothing');
    });

    testWidgets('unticking fails: the checkbox stays ticked, the login area says why, the stored flag stays on',
        (tester) async {
      storeLoginData();
      final store = _RememberFlagNotWritten({
        'flutter.anmeldung.merken': true,
        'flutter.anmeldung.instanzbenutzer': 'e.mustermann',
        'flutter.anmeldung.instanzadresse': 'https://moodle.schule.example',
      });
      SharedPreferencesStorePlatform.instance = store;
      // Moodle not reachable: the start login stores nothing.
      final a = await starten(tester, [standard], unerreichbar: true);
      expect(checkbox(tester).value, isTrue);

      await tester.tap(checkboxFinder());
      await tester.pumpAndSettle();

      expect(checkbox(tester).value, isTrue, reason: 'the stored flag is still on');
      expect(find.textContaining('Der Haken ließ sich nicht entfernen'), findsOneWidget);
      // After a restart the stored flag counts, not the cache.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getBool('anmeldung.merken'), isTrue);
      expect(a.protokoll.eintraege.map((e) => e.text).join('\n'), contains('Speicher nicht erreichbar'));
      expect(checkbox(tester).onChanged, isNotNull, reason: 'trying again is possible');
    });
  });

  group('Der Dialog „KI-Werkzeuge einrichten" stellt den Eintrag des Profils um', () {
    late Directory heim;
    setUp(() => heim = Directory.systemTemp.createTempSync('moocp_einrichtung_'));
    tearDown(() => ordnerLoeschen(heim));

    testWidgets('ein Eintrag mit Adresse und Schlüssel ist veraltet, „Installieren" ersetzt ihn durch die Brücke', (tester) async {
      // USERPROFILE gilt unter Windows, HOME auf dem Mac.
      final env = EinrichtungsUmgebung(
        variablen: {'USERPROFILE': heim.path, 'HOME': heim.path},
        bruecke: brueckenPfad,
      );
      final codex = CodexCli(env);
      // Ein Eintrag aus früheren Versionen, daneben ein fremder Server.
      final konfig = File(p.join(heim.path, '.codex', 'config.toml'))..createSync(recursive: true);
      const fremd = '[mcp_servers.github]\nurl = "https://example.com/mcp"\n';
      konfig.writeAsStringSync(
        '$fremd\n[mcp_servers.moodle-test]\nurl = "http://127.0.0.1:47812/mcp"\n'
        'http_headers = { Authorization = "Bearer alt" }\ntool_timeout_sec = 2100\n',
      );

      Future<Einrichtungsstand> pruefen() => einrichtungPruefen(
            umgebung: env,
            profile: const [Einrichtungsprofil('Moodle Test', 'moodle-test')],
            skills: const [],
            wahlSkills: const {},
            gefunden: [codex],
          );
      final stand = await pruefen();
      expect(stand.werkzeuge.single.verbindungen.single.verbindung, Verbindung.veraltet);

      await tester.pumpWidget(MaterialApp(
        home: EinrichtungDialog(
          stand: stand,
          pruefen: pruefen,
          einstellungen: Einstellungen(),
          protokoll: Protokoll(),
        ),
      ));
      expect(find.text('KI-Werkzeuge einrichten'), findsOneWidget);
      await _zumZweitenSchritt(tester);
      await tester.tap(find.text('Aktualisieren'));
      await bisGefunden(tester, find.text(_eingerichtetText));
      await tester.pumpAndSettle();

      final toml = konfig.readAsStringSync();
      expect(toml, startsWith(fremd), reason: 'der fremde Server bleibt Zeichen für Zeichen');
      expect(toml, contains('[mcp_servers.moodle-test]'));
      expect(toml, contains("args = ['--profil', 'moodle-test']"));
      expect(toml, isNot(contains('Bearer')));
      expect(toml, isNot(contains('127.0.0.1')));
      expect((await pruefen()).werkzeuge.single.verbindungen.single.verbindung, Verbindung.aktuell);
    });
  });

  // Die wählbaren Skills im Dialog: Haken nur für sie, mit ihrer Beschreibung;
  // „Installieren" richtet nur das Gewählte ein und entfernt das Abgewählte.
  group('Der Dialog „KI-Werkzeuge einrichten": wählbare Skills', () {
    late Directory heim;
    late EinrichtungsUmgebung env;
    late CodexCli codex;
    late _EinstellungenOhneDatei einstellungen;
    final moodle = SkillPaket('moodle', {'SKILL.md': utf8.encode('Kurs')}, herkunft: SkillHerkunft.app);
    final lernsituation =
        SkillPaket('lernsituation', {'SKILL.md': utf8.encode('Lernsituation')}, herkunft: SkillHerkunft.app);
    Directory skillOrdner(String name) => Directory(p.join(codex.skillOrdner.path, name));
    final haken = find.widgetWithText(CheckboxListTile, 'Skill lernsituation');

    // Codex mit Verbindung und dem festen Skill moodle: Es fehlt nichts außer dem, was gewählt wird.
    Future<void> aufbauen(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 1600);
      addTearDown(tester.view.reset);
      heim = Directory.systemTemp.createTempSync('moocp_wahlskills_');
      addTearDown(() => ordnerLoeschen(heim));
      env = EinrichtungsUmgebung(
        variablen: {'USERPROFILE': heim.path, 'HOME': heim.path},
        bruecke: brueckenPfad,
      );
      codex = CodexCli(env);
      expect(await codex.eintragen(), isNull);
      expect(skillInstallieren(moodle, skillOrdner('moodle')), isEmpty);
      einstellungen = _EinstellungenOhneDatei();
    }

    // Wie die App prüft: die gespeicherte Wahl, solange es eine gibt.
    Future<Einrichtungsstand> pruefen() => einrichtungPruefen(
          umgebung: env,
          skills: [moodle, lernsituation],
          wahlSkills: appWahlSkills,
          gewaehlt: einstellungen.wahlSkills ?? const {},
          gefunden: [codex],
        );

    Future<void> zeigen(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: EinrichtungDialog(
          stand: await pruefen(),
          pruefen: pruefen,
          einstellungen: einstellungen,
          protokoll: Protokoll(),
        ),
      ));
    }

    /// Wartet, bis der Dialog [ziel] zeigt: Haken und „Aktualisieren“ lesen und
    /// schreiben echte Dateien, und erst danach steht die neue Zeile da.
    Future<void> abwarten(WidgetTester tester, Finder ziel) async {
      await bisGefunden(tester, ziel);
      await tester.pumpAndSettle();
    }

    testWidgets('Wählen speichert die Wahl, „Installieren" richtet ihn ein; Abwählen und „Installieren" entfernt ihn',
        (tester) async {
      await aufbauen(tester);
      await zeigen(tester);
      await _zumZweitenSchritt(tester);

      await tester.tap(haken);
      await abwarten(tester, find.text('nicht installiert: lernsituation'));
      expect(einstellungen.wahlSkills, {'lernsituation'});
      expect(einstellungen.gespeichert, 1);
      expect(find.text('Skills (moodle, lernsituation)'), findsOneWidget);
      expect(find.text('nicht installiert: lernsituation'), findsOneWidget);

      await tester.tap(find.text('Aktualisieren'));
      await abwarten(tester, find.text('erledigt – installiert: lernsituation'));
      expect(File(p.join(skillOrdner('lernsituation').path, 'SKILL.md')).existsSync(), isTrue);
      expect(find.text('erledigt – installiert: lernsituation'), findsOneWidget, reason: 'die Zeile sagt, was geschehen ist');
      expect(find.text('Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.'),
          findsOneWidget);

      await tester.tap(haken);
      await abwarten(tester, find.text('werden entfernt: lernsituation'));
      expect(einstellungen.wahlSkills, isEmpty);
      expect(einstellungen.gespeichert, 2);
      expect(find.text('werden entfernt: lernsituation'), findsOneWidget);

      await tester.tap(find.text('Aktualisieren'));
      await abwarten(tester, find.text('erledigt – entfernt: lernsituation'));
      expect(skillOrdner('lernsituation').existsSync(), isFalse);
      expect(find.text('erledigt – entfernt: lernsituation'), findsOneWidget);
      expect(File(p.join(skillOrdner('moodle').path, 'SKILL.md')).existsSync(), isTrue, reason: 'der feste bleibt');
    });

    testWidgets('Skills eines Plugins: wählbar mit Plugin und Beschreibung, Verwaistes wird entfernt, '
        'ein unbrauchbares Paket nur genannt', (tester) async {
      await aufbauen(tester);
      final pflicht = SkillPaket('beispiel', {'SKILL.md': utf8.encode('Beispiel')},
          herkunft: SkillHerkunft.plugin, plugin: 'Beispiel');
      final wahl = SkillPaket('beispiel-vorlage', {'SKILL.md': utf8.encode('Vorlage')},
          herkunft: SkillHerkunft.plugin, plugin: 'Beispiel');
      expect(skillInstallieren(SkillPaket('alt-skill', {'SKILL.md': utf8.encode('Alt')}, herkunft: SkillHerkunft.plugin),
          skillOrdner('alt-skill')), isEmpty);
      const fehler = 'Plugin „Beispiel“: Der Skill beispiel-fehlt wird nicht installiert: '
          'Der Ordner skills/beispiel-fehlt fehlt im Plugin-Ordner.';
      Future<Einrichtungsstand> mitPlugin() => einrichtungPruefen(
            umgebung: env,
            skills: [moodle, lernsituation, pflicht, wahl],
            wahlSkills: {...appWahlSkills, 'beispiel-vorlage': 'Eine Vorlage zum Ausprobieren.'},
            gewaehlt: einstellungen.wahlSkills ?? const {},
            verwaist: const {'alt-skill'},
            // In Codex hat moocp ihn installiert; nur dort wird er entfernt.
            pluginSkills: const {'codex/alt-skill'},
            skillFehler: const [fehler],
            gefunden: [codex],
          );
      await tester.pumpWidget(MaterialApp(
        home: EinrichtungDialog(
          stand: await mitPlugin(),
          pruefen: mitPlugin,
          einstellungen: einstellungen,
          protokoll: Protokoll(),
        ),
      ));

      await _zumZweitenSchritt(tester);
      final pluginHaken = find.widgetWithText(CheckboxListTile, 'Skill beispiel-vorlage (Plugin „Beispiel“)');
      expect(pluginHaken, findsOneWidget);
      expect(find.text('Eine Vorlage zum Ausprobieren.'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(pluginHaken).value, isFalse);
      expect(find.text(fehler), findsOneWidget);
      expect(find.text('nicht installiert: beispiel; werden entfernt: alt-skill'), findsOneWidget);

      await tester.tap(find.text('Aktualisieren'));
      await abwarten(tester, find.text(_eingerichtetText));
      expect(File(p.join(skillOrdner('beispiel').path, 'SKILL.md')).existsSync(), isTrue);
      expect(skillOrdner('beispiel-vorlage').existsSync(), isFalse);
      expect(skillOrdner('alt-skill').existsSync(), isFalse);
      expect(find.text('Verbindung und Skills sind aktuell.'), findsNothing);
      expect(find.text('Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.'),
          findsOneWidget, reason: 'das unbrauchbare Paket hält nichts auf');
    });
  });

  group('Plugins: Dialog „Plugin zulassen“', () {
    final zweiProfile = [standard, test];

    /// Zeigt den Dialog wie die App: als Dialog über einer Seite.
    Future<_Antwort> zeigen(
      WidgetTester tester,
      PluginEintrag eintrag,
      List<Profil> profile, {
      Set<String>? vorgewaehlt,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final antwort = _Antwort();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showDialog<PluginAntwort>(
                context: context,
                barrierDismissible: false,
                builder: (_) => PluginZustimmungDialog(eintrag: eintrag, profile: profile, vorgewaehlt: vorgewaehlt),
              ).then((w) {
                antwort.wert = w;
                antwort.fertig = true;
              }),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('öffnen'));
      await tester.pumpAndSettle();
      return antwort;
    }

    testWidgets('nennt Name, Version, Herkunft, jede Zusatzadresse mit Art und Grund und den Satz zur Verantwortung',
        (tester) async {
      await zeigen(tester, _pluginEintrag(adressen: [_lesen, _schreiben]), [standard]);

      expect(find.text('Plugin zulassen'), findsOneWidget);
      expect(find.text('Beispiel-Plugin'), findsOneWidget);
      expect(find.text('Version 1.0'), findsOneWidget);
      expect(find.text('Herkunft laut Plugin: Beispiel-Projekt'), findsOneWidget);
      expect(find.text('Zusatzadressen'), findsOneWidget);
      for (final text in [
        'lesen',
        '/mod/beispiel/*',
        'Liest die Seiten der Aktivität.',
        'schreiben',
        '/mod/beispiel/save.php',
        'Speichert die Einstellungen.',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('Die Zusagen von moocp gelten für moocp und für alles, was durch moocp zu Moodle geht.'),
          findsOneWidget);
      expect(find.textContaining('Für die Fehler des Plugins, für Schäden und für seine eigenen Datenwege steht sein Autor ein'),
          findsOneWidget);
      expect(find.textContaining('moocp gibt dafür keine Gewähr'), findsOneWidget);
      expect(find.textContaining('genau diese Version'), findsOneWidget);
    });

    testWidgets('in der Wartezeit nimmt kein Knopf etwas an; danach entscheidet die Maus', (tester) async {
      final antwort = await zeigen(tester, _pluginEintrag(), [standard]);

      await tester.tap(find.text('Zustimmen'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(antwort.fertig, isFalse, reason: 'Klick in der Wartezeit');
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Zustimmen')).onPressed, isNull);

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await tester.pumpAndSettle();
      expect(antwort.fertig, isTrue);
      expect(antwort.wert!.zugestimmt, isTrue);
    });

    testWidgets('Return, Enter, Leertaste und Escape entscheiden nichts, auch nicht auf dem Knopf mit dem Fokus',
        (tester) async {
      final antwort = await zeigen(tester, _pluginEintrag(), [standard]);
      await tester.pump(Sperrzeit.dauerVorgabe);
      final knopf = find.widgetWithText(FilledButton, 'Zustimmen');
      Focus.of(tester.element(find.descendant(of: knopf, matching: find.text('Zustimmen')))).requestFocus();
      await tester.pump();
      for (final taste in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.escape,
      ]) {
        await tester.sendKeyEvent(taste);
        await tester.pumpAndSettle();
      }
      await tabUndTasten(tester, ['Zustimmen', 'Ablehnen']);
      expect(antwort.fertig, isFalse);
      expect(find.text('Plugin zulassen'), findsOneWidget, reason: 'der Dialog ist noch offen');

      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();
      expect(antwort.wert!.zugestimmt, isFalse, reason: 'mit der Maus geht es');
    });

    testWidgets('mit nur einem Profil gibt es keine Auswahl; die Zustimmung gilt für dieses Profil', (tester) async {
      final antwort = await zeigen(tester, _pluginEintrag(), [standard]);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.textContaining('Moodle-Instanz'), findsNothing);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await tester.pumpAndSettle();
      expect(antwort.wert!.profile, {Profil.standardKennung});
    });

    testWidgets('mit zwei Profilen sind alle vorgewählt, und die Lehrkraft wählt ab', (tester) async {
      final antwort = await zeigen(tester, _pluginEintrag(), zweiProfile);
      final eins = find.widgetWithText(CheckboxListTile, 'Moodle (moodle)');
      final zwei = find.widgetWithText(CheckboxListTile, 'Moodle Test (moodle-test)');
      expect(tester.widget<CheckboxListTile>(eins).value, isTrue);
      expect(tester.widget<CheckboxListTile>(zwei).value, isTrue);

      await tester.tap(zwei);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(zwei).value, isFalse);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await tester.pumpAndSettle();
      expect(antwort.wert!.zugestimmt, isTrue);
      expect(antwort.wert!.profile, {Profil.standardKennung});
    });
  });

  group('Plugins: Start und Einstellungen', () {
    final zweiProfile = [standard, test];

    testWidgets('ein Plugin ohne Entscheidung: Der Dialog kommt vor der Einrichtung, die Zustimmung wird gespeichert',
        (tester) async {
      final ablauf = <String>[];
      final a = await starten(tester, [standard], plugins: [_pluginEintrag()], ablauf: ablauf);
      expect(find.text('Plugin zulassen'), findsOneWidget);
      expect(ablauf, ['plugins'], reason: 'die Einrichtung wartet auf die Entscheidung');
      expect(a.einstellungen.plugins, isEmpty, reason: 'auch im Testbetrieb stimmt nichts von selbst zu');

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Zustimmen'));
      await tester.pumpAndSettle();
      expect(find.text('Plugin zulassen'), findsNothing);
      expect(ablauf, ['plugins', 'einrichtung']);
      expect(a.einstellungen.plugins['beispiel']!.zugestimmt, isTrue);
      expect(a.einstellungen.plugins['beispiel']!.profile, {Profil.standardKennung});
      expect(a.einstellungen.gespeichert, greaterThan(0));
    });

    testWidgets('Ablehnen wird gespeichert, die App läuft ohne das Plugin weiter', (tester) async {
      final ablauf = <String>[];
      final a = await starten(tester, [standard], plugins: [_pluginEintrag()], ablauf: ablauf);
      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();
      expect(a.einstellungen.plugins['beispiel']!.zugestimmt, isFalse);
      expect(ablauf, ['plugins', 'einrichtung']);
      expect(find.text('Moodle-Anmeldung'), findsOneWidget);
    });

    for (final ja in [true, false]) {
      testWidgets('eine gespeicherte ${ja ? 'Zustimmung' : 'Ablehnung'} für diesen Stand fragt nicht noch einmal', (tester) async {
        final ablauf = <String>[];
        await starten(tester, [standard],
            plugins: [_pluginEintrag()], entscheidungen: {'beispiel': _zugestimmt({Profil.standardKennung}, ja: ja)}, ablauf: ablauf);
        expect(find.text('Plugin zulassen'), findsNothing);
        expect(ablauf, ['plugins', 'einrichtung']);
      });
    }

    testWidgets('eine neue Version fragt neu', (tester) async {
      await starten(tester, [standard],
          plugins: [_pluginEintrag(version: '1.1')], entscheidungen: {'beispiel': _zugestimmt({Profil.standardKennung})});
      expect(find.text('Plugin zulassen'), findsOneWidget);
      expect(find.text('Version 1.1'), findsOneWidget);
    });

    testWidgets('die Zustimmung ändern öffnet denselben Dialog: nur mit der Maus, nach der Wartezeit', (tester) async {
      final a = await starten(tester, [standard],
          plugins: [_pluginEintrag()], entscheidungen: {'beispiel': _zugestimmt({Profil.standardKennung})});
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Zustimmung ändern …'));
      await tester.pumpAndSettle();
      expect(find.text('Plugin zulassen'), findsOneWidget);
      await tester.tap(find.text('Ablehnen'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Plugin zulassen'), findsOneWidget, reason: 'Klick in der Wartezeit');
      expect(a.einstellungen.plugins['beispiel']!.zugestimmt, isTrue);

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();
      expect(find.text('Plugin zulassen'), findsNothing);
      expect(find.text('Abgelehnt'), findsOneWidget);
      expect(a.einstellungen.plugins['beispiel']!.zugestimmt, isFalse);
      expect(a.einstellungen.plugins['beispiel']!.profile, isEmpty);
    });

    testWidgets('mit zwei Profilen lässt sich das Plugin je Profil ein- und ausschalten, ohne neue Zustimmung', (tester) async {
      final a = await starten(tester, zweiProfile,
          plugins: [_pluginEintrag()], entscheidungen: {'beispiel': _zugestimmt({Profil.standardKennung, 'k2'})});
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();

      final zwei = find.widgetWithText(CheckboxListTile, 'Moodle Test (moodle-test)');
      expect(tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Moodle (moodle)')).value, isTrue);
      expect(tester.widget<CheckboxListTile>(zwei).value, isTrue);
      final vorher = a.einstellungen.gespeichert;

      await tester.tap(zwei);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(zwei).value, isFalse);
      expect(a.einstellungen.plugins['beispiel']!.profile, {Profil.standardKennung});
      expect(a.einstellungen.plugins['beispiel']!.zugestimmt, isTrue);
      expect(a.einstellungen.gespeichert, vorher + 1);
      expect(find.text('Plugin zulassen'), findsNothing, reason: 'Ein- und Ausschalten fragt nicht neu');

      await tester.tap(zwei);
      await tester.pumpAndSettle();
      expect(a.einstellungen.plugins['beispiel']!.profile, {Profil.standardKennung, 'k2'});
    });

    testWidgets('ein abgelehntes Plugin ist in keinem Profil einzuschalten; „Zustimmung ändern“ bleibt der Weg', (tester) async {
      await starten(tester, zweiProfile,
          plugins: [_pluginEintrag()], entscheidungen: {'beispiel': _zugestimmt(const {}, ja: false)});
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();
      expect(find.text('Abgelehnt'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text('Zustimmung ändern …'), findsOneWidget);
    });

    testWidgets('ein Plugin, das nicht lädt, steht mit dem Grund da und lässt sich nicht annehmen', (tester) async {
      await starten(tester, [standard], plugins: [_pluginEintrag(fehler: 'Die Beschreibungsdatei plugin.json fehlt.')]);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();
      expect(_inEinzelheiten(find.text('Wird nicht geladen')), findsOneWidget);
      expect(find.text('Die Beschreibungsdatei plugin.json fehlt.'), findsOneWidget);
      expect(find.text('Zustimmung ändern …'), findsNothing);
      expect(find.text('Entscheiden …'), findsNothing);
    });

    testWidgets('je Plugin lässt sich die Update-Stufe wählen, gespeichert in den Einstellungen', (tester) async {
      final a = await starten(tester, [standard],
          plugins: [_pluginEintrag(quellen: ['beispiel-org/beispiel-plugin'])],
          entscheidungen: {'beispiel': _zugestimmt({Profil.standardKennung})});
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kategorie-plugins')));
      await tester.pumpAndSettle();

      final schalter = find.byKey(const Key('plugin-update-stufe-beispiel'));
      PluginUpdateStufe? stufe() => tester.widget<DropdownButton<PluginUpdateStufe>>(schalter).value;
      expect(stufe(), PluginUpdateStufe.benachrichtigen, reason: 'Vorgabe');
      expect(find.textContaining('beispiel-org/beispiel-plugin'), findsOneWidget);
      final vorher = a.einstellungen.gespeichert;
      await tester.ensureVisible(schalter);
      await tester.tap(schalter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('nicht suchen').last);
      await tester.pumpAndSettle();
      expect(stufe(), PluginUpdateStufe.nichtSuchen);
      expect(a.einstellungen.pluginUpdates['beispiel']?.stufe, PluginUpdateStufe.nichtSuchen);
      expect(a.einstellungen.gespeichert, vorher + 1);
      expect(find.text('Plugin zulassen'), findsNothing, reason: 'die Stufe fragt nicht nach der Zustimmung');
    });

    testWidgets('Schnittstelle 1: „Plugin bleibt aus“ nennt den Grund und fragt nicht nach Zustimmung', (tester) async {
      final ablauf = <String>[];
      final a = await starten(tester, [standard], plugins: [_pluginEintrag(schnittstelle: 1)], ablauf: ablauf);
      expect(find.text('Plugin „Beispiel-Plugin“ bleibt aus'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(
            'Das Plugin ist zu alt für diese Version von moocp: Es braucht die Plugin-Schnittstelle in Version 1, '
            'moocp bietet 3. Der Autor muss das Plugin auf Schnittstellenversion 3 umbauen. '
            'Eine neue Version installieren Sie mit „Plugin aus Datei installieren …“.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Plugin zulassen'), findsNothing);
      await tester.tap(find.text('Ohne das Plugin weiter'));
      await tester.pumpAndSettle();
      expect(ablauf, ['plugins', 'einrichtung']);
      expect(a.einstellungen.plugins, isEmpty);
    });
  });

  group('Plugins: Entwicklungs-Plugin anhängen', () {
    /// Zeigt den Dialog wie die App: als Dialog über einer Seite.
    Future<_EntwicklungsAntwort> zeigen(WidgetTester tester, EntwicklungsPlugin plugin) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final antwort = _EntwicklungsAntwort();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (_) => EntwicklungsPluginDialog(plugin: plugin),
              ).then((w) {
                antwort.wert = w;
                antwort.fertig = true;
              }),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('öffnen'));
      await tester.pumpAndSettle();
      return antwort;
    }

    testWidgets('nennt Ordner, Port, Name und Zusatzadressen, warnt vor dem fremden Programm, nie den Schlüssel',
        (tester) async {
      await zeigen(tester, _entwicklungsPlugin(adressen: [_lesen, _schreiben]));

      expect(find.text('Entwicklungs-Plugin anhängen'), findsOneWidget);
      expect(find.text('Beispiel-Plugin'), findsOneWidget);
      expect(find.text(r'Ordner: C:\Entwicklung\beispiel'), findsOneWidget);
      expect(find.text('Port: 127.0.0.1:47900'), findsOneWidget);
      for (final text in [
        'lesen',
        '/mod/beispiel/*',
        'Liest die Seiten der Aktivität.',
        'schreiben',
        '/mod/beispiel/save.php',
        'Speichert die Einstellungen.',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('außerhalb der Installation von moocp'), findsOneWidget);
      expect(find.textContaining('nur an, wenn Sie es selbst so gestartet haben'), findsOneWidget);
      expect(find.textContaining('Ein fremdes Programm'), findsOneWidget);
      expect(find.textContaining('wird nicht gespeichert'), findsOneWidget);
      expect(find.textContaining('moocp gibt dafür keine Gewähr'), findsOneWidget);
      expect(find.textContaining('geheimer-schluessel'), findsNothing);
    });

    testWidgets('beim Start: der Dialog vor der Einrichtung; angenommen hängt die App an, gespeichert wird nichts',
        (tester) async {
      final ablauf = <String>[];
      final laufende = _Laufende(Protokoll());
      final a = await starten(tester, [standard], entwicklung: _entwicklungsPlugin, laufende: laufende, ablauf: ablauf);
      expect(find.text('Entwicklungs-Plugin anhängen'), findsOneWidget);
      expect(ablauf, ['entwicklung'], reason: 'die Einrichtung wartet auf die Entscheidung');
      expect(laufende.angehaengt, isEmpty, reason: 'ohne Antwort keine Verbindung, auch nicht im Testbetrieb');

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Anhängen'));
      await tester.pumpAndSettle();
      // Die Namen der eingebauten Werkzeuge ermittelt die App echt asynchron.
      await bisErfuellt(
        tester,
        () => laufende.angehaengt.isNotEmpty && ablauf.contains('einrichtung'),
        was: 'Plugin angehängt und Einrichtung erreicht',
        diagnose: () => 'ablauf=$ablauf, angehaengt=${laufende.angehaengt.length}',
      );
      await tester.pumpAndSettle();

      expect(find.text('Entwicklungs-Plugin anhängen'), findsNothing);
      expect(ablauf, ['entwicklung', 'einrichtung']);
      expect(laufende.angehaengt.single.name, 'Beispiel-Plugin');
      expect(a.einstellungen.gespeichert, 0);
      expect(a.einstellungen.plugins, isEmpty);
      final zeilen = [for (final e in a.protokoll.eintraege) e.text];
      expect(zeilen, contains(r'Entwicklungs-Plugin angefragt: „Beispiel-Plugin“ aus C:\Entwicklung\beispiel, Port 47900'));
      expect(zeilen, contains('Entwicklungs-Plugin „Beispiel-Plugin“: angenommen, für diesen Lauf'));
      expect(zeilen.join('\n'), isNot(contains('geheimer-schluessel')));
    });

    testWidgets('abgelehnt: keine Verbindung, nichts gespeichert, die App läuft ohne das Plugin weiter', (tester) async {
      final ablauf = <String>[];
      final laufende = _Laufende(Protokoll());
      final a = await starten(tester, [standard], entwicklung: _entwicklungsPlugin, laufende: laufende, ablauf: ablauf);

      await tester.pump(Sperrzeit.dauerVorgabe);
      await tester.tap(find.text('Ablehnen'));
      await tester.pumpAndSettle();

      expect(laufende.angehaengt, isEmpty);
      expect(ablauf, ['entwicklung', 'einrichtung']);
      expect(find.text('Moodle-Anmeldung'), findsOneWidget);
      expect(a.einstellungen.gespeichert, 0);
      expect(
        [for (final e in a.protokoll.eintraege) e.text],
        contains('Entwicklungs-Plugin „Beispiel-Plugin“: abgelehnt; moocp läuft ohne es'),
      );
    });

    testWidgets('ein Fehler davor, etwa ohne Schlüssel: ein Hinweis mit dem Grund, kein Dialog, keine Verbindung',
        (tester) async {
      final ablauf = <String>[];
      final laufende = _Laufende(Protokoll());
      final a = await starten(
        tester,
        [standard],
        entwicklung: () => throw const PluginFehler('Die Umgebungsvariable fehlt.'),
        laufende: laufende,
        ablauf: ablauf,
      );

      expect(find.text('Entwicklungs-Plugin nicht angehängt'), findsOneWidget);
      expect(find.textContaining('Die Umgebungsvariable fehlt. moocp läuft ohne dieses Plugin.'), findsOneWidget);
      expect(find.text('Entwicklungs-Plugin anhängen'), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(laufende.angehaengt, isEmpty);
      expect(ablauf, ['entwicklung', 'einrichtung']);
      expect(
        [for (final e in a.protokoll.eintraege) e.text],
        contains('Entwicklungs-Plugin nicht angehängt: Die Umgebungsvariable fehlt.'),
      );
    });
  });

  group('Login buttons are enabled only when a login makes sense', () {
    final noAddress = standard.copyWith(adresse: '');
    const noHttps = 'Die Moodle-Adresse muss mit https:// beginnen.';

    InputDecoration decoration(WidgetTester tester, String label) =>
        tester.widget<TextField>(find.widgetWithText(TextField, label)).decoration!;

    bool loginEnabled(WidgetTester tester) =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Anmelden')).onPressed != null;

    Future<void> fillIn(WidgetTester tester, {String user = 'e.mustermann', String password = 'geheim'}) async {
      await tester.enterText(find.widgetWithText(TextField, 'Benutzername'), user);
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), password);
      await tester.pump();
    }

    Future<void> typeAddress(WidgetTester tester, String address) async {
      await tester.enterText(find.widgetWithText(TextField, 'Moodle-Adresse'), address);
      await tester.pump();
    }

    void nothingHappened(_Aufbau a, int saved) {
      expect((a.instanzen[0].moodle as _Zugang).versuche, 0, reason: 'nothing goes to Moodle');
      expect(a.einstellungen.gespeichert, saved, reason: 'the profile is not saved');
      expect(a.einstellungen.profile.first.adresse, '');
      expect(a.protokoll.eintraege.where((e) => e.art == Art.anmeldung), isEmpty);
    }

    testWidgets('empty address: „Anmelden“ is disabled, the field shows a hint, not an error', (tester) async {
      final a = await starten(tester, [noAddress]);
      final before = a.einstellungen.gespeichert;
      await fillIn(tester);

      expect(loginEnabled(tester), isFalse);
      expect(decoration(tester, 'Moodle-Adresse').helperText, 'Die Adresse, wie sie im Browser steht');
      expect(decoration(tester, 'Moodle-Adresse').errorText, isNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Passwort')).controller!.text, 'geheim');
      nothingHappened(a, before);
    });

    testWidgets('an invalid address is marked red once the field loses the focus, then checked while typing',
        (tester) async {
      final a = await starten(tester, [noAddress]);
      final before = a.einstellungen.gespeichert;
      await typeAddress(tester, 'moodle.schule.example');
      expect(decoration(tester, 'Moodle-Adresse').errorText, isNull, reason: 'no check before the field is left');

      await fillIn(tester);
      expect(decoration(tester, 'Moodle-Adresse').errorText, noHttps);
      expect(loginEnabled(tester), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      nothingHappened(a, before);

      await typeAddress(tester, 'https://moodle.schule.example');
      expect(decoration(tester, 'Moodle-Adresse').errorText, isNull, reason: 'valid again: the mark goes');
      expect(loginEnabled(tester), isTrue);
      await typeAddress(tester, 'https//moodle.schule.example');
      expect(decoration(tester, 'Moodle-Adresse').errorText, noHttps, reason: 'invalid again: the mark is back at once');
      expect(loginEnabled(tester), isFalse);
      await typeAddress(tester, '');
      expect(decoration(tester, 'Moodle-Adresse').errorText, isNull, reason: 'an empty field is not red');
    });

    testWidgets('empty user name or password: „Anmelden“ is disabled; filled in, it is enabled and logs in',
        (tester) async {
      final a = await starten(tester, [noAddress]);
      await typeAddress(tester, 'https://moodle.schule.example');
      await fillIn(tester, user: '  ');
      expect(loginEnabled(tester), isFalse, reason: 'empty user name');
      await fillIn(tester, password: '');
      expect(loginEnabled(tester), isFalse, reason: 'empty password');
      expect(decoration(tester, 'Benutzername').errorText, isNull);
      expect(decoration(tester, 'Passwort').errorText, isNull);

      await fillIn(tester);
      expect(loginEnabled(tester), isTrue);
      await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
      await tester.pumpAndSettle();
      expect((a.instanzen[0].moodle as _Zugang).gesendet, ['https://moodle.schule.example|geheim']);
      expect(a.einstellungen.profile.single.adresse, 'https://moodle.schule.example');
      expect(find.text('Angemeldet.'), findsOneWidget);
    });

    testWidgets('login in the browser: disabled without a valid address, enabled with one', (tester) async {
      final a = await starten(tester, [noAddress]);
      bool browserEnabled() =>
          tester.widget<TextButton>(find.widgetWithText(TextButton, 'Anders anmelden (im Browser)')).onPressed != null;
      expect(browserEnabled(), isFalse);
      await tester.tap(find.text('Anders anmelden (im Browser)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Der Browser ist offen'), findsNothing);
      expect(a.protokoll.eintraege.where((e) => e.text.contains('SSO-Anmeldung')), isEmpty);

      await typeAddress(tester, 'moodle.schule.example');
      expect(browserEnabled(), isFalse);
      await typeAddress(tester, 'https://moodle.schule.example');
      expect(browserEnabled(), isTrue, reason: 'the browser login needs no user name or password');
    });
  });

  group('Text scaling', () {
    testWidgets('at 200 % text scale the login row renders with zero RenderFlex overflow', (tester) async {
      await starten(tester, [standard], breite: 1260, hoehe: 900, textScale: 2.0);
      expect(find.text('Anmeldedaten speichern'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Anmelden'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  _adresseHinweisTests(starten, standard, test);
}

class _Antwort {
  PluginAntwort? wert;
  bool fertig = false;
}

class _EntwicklungsAntwort {
  bool? wert;
  bool fertig = false;
}

/// Settings that never store the checkbox „Anmeldedaten speichern" (#422).
class _RememberFlagNotWritten extends InMemorySharedPreferencesStore {
  _RememberFlagNotWritten(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      key == 'flutter.anmeldung.merken' ? false : super.setValue(valueType, key, value);
}

/// Ein Zugang, dessen Erkennung der Anmeldeseite der Test steuert: Er fragt
/// nie ein Netz, sondern gibt zurück oder wirft, was [erkennung] festlegt.
class _ErkennungsZugang extends _Zugang {
  _ErkennungsZugang(super.protokoll, this.erkennung, {super.ablehnen});
  Future<Anmeldeseite> Function(String adresse) erkennung;
  final gefragt = <String>[];

  /// Das Doppel meldet nicht wirklich an: Es merkt sich nur den Erfolg.
  bool _an = false;

  @override
  bool get angemeldet => _an;

  @override
  Future<void> anmelden(String adresse, String benutzer, String passwort, {String? erwarteteInstanzadresse}) async {
    await super.anmelden(adresse, benutzer, passwort, erwarteteInstanzadresse: erwarteteInstanzadresse);
    _an = true;
  }

  @override
  Future<Anmeldeseite> anmeldeseiteErkennen(String adresse) {
    gefragt.add(adresse);
    return erkennung(adresse);
  }
}

void _adresseHinweisTests(
  Future<_Aufbau> Function(
    WidgetTester,
    List<Profil>, {
    Map<int, _Zugang Function(Protokoll ansicht)> zugaenge,
  })
  starten,
  Profil standard,
  Profil test,
) {
  group('Hinweis unter dem Adressfeld, wenn dort kein Moodle antwortet', () {
    const keine =
        'Unter dieser Adresse antwortet kein Moodle. Die Adresse der Moodle-Startseite eingeben, so wie der '
        'Browser sie zeigt (ohne Seite dahinter wie /my).';
    final hinweis = find.byKey(const Key('adresse-hinweis'));
    final adresse = find.widgetWithText(TextField, 'Moodle-Adresse');
    final anmelden = find.widgetWithText(FilledButton, 'Anmelden');

    // Die Fehler, die anmeldeseiteLesen wirft.
    AnmeldeseiteFehler fehler(AnmeldeseiteProblem art, [int status = 404]) =>
        switch (art) {
          AnmeldeseiteProblem.nichtGefunden => AnmeldeseiteFehler(
            art,
            'Die Anmeldeseite antwortet mit Status 404.',
          ),
          AnmeldeseiteProblem.weiterleitung => AnmeldeseiteFehler(
            art,
            'Die Anmeldeseite leitet innerhalb von Moodle weiter (Status 302).',
          ),
          AnmeldeseiteProblem.andere => AnmeldeseiteFehler(
            art,
            'Die Anmeldeseite antwortet mit Status $status.',
          ),
        };

    Future<_ErkennungsZugang> start(
      WidgetTester tester,
      Future<Anmeldeseite> Function(String) erkennung,
    ) async {
      late _ErkennungsZugang z;
      await starten(
        tester,
        [standard],
        zugaenge: {0: (ansicht) => z = _ErkennungsZugang(ansicht, erkennung)},
      );
      // Schon der Start fragt einmal, mit der gespeicherten Adresse.
      z.gefragt.clear();
      return z;
    }

    /// Wie die Lehrkraft: Adresse tippen, das Feld verlassen (Fokus weg).
    Future<void> eingeben(WidgetTester tester, String text) async {
      await tester.enterText(adresse, text);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    Anmeldeseite seite() => Anmeldeseite.ausText(
      Uri.parse('$wurzel/login/index.php'),
      seiteOhneSso(),
    );

    testWidgets('404: Hinweis mit eigenem Text, „Anmelden“ bleibt bedienbar', (
      tester,
    ) async {
      await start(
        tester,
        (_) async => throw fehler(AnmeldeseiteProblem.nichtGefunden),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Benutzername'),
        'e.mustermann',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Passwort'),
        'geheim',
      );
      await eingeben(tester, 'https://moodle.schule.example/my/');

      expect(hinweis, findsOneWidget);
      expect(
        find.descendant(of: hinweis, matching: find.text(keine)),
        findsOneWidget,
      );
      expect(
        find.textContaining('Status 404'),
        findsNothing,
        reason: 'der Text des Fehlers geht nur ins Protokoll',
      );
      expect(
        tester
            .widget<LoginMessageBanner>(
              find.descendant(
                of: hinweis,
                matching: find.byType(LoginMessageBanner),
              ),
            )
            .message
            .kind,
        LoginMessageKind.warning,
      );
      expect(
        tester.getTopLeft(hinweis).dy,
        greaterThan(tester.getBottomLeft(adresse).dy - 1),
        reason: 'direkt unter dem Adressfeld',
      );
      expect(
        tester.widget<FilledButton>(anmelden).onPressed,
        isNotNull,
        reason: 'der Hinweis sperrt die Anmeldung nicht',
      );
    });

    testWidgets(
      'eine neue Erkennung nimmt den Hinweis weg, gelingt sie, bleibt er weg',
      (tester) async {
        final z = await start(
          tester,
          (a) async => a.endsWith('/my/')
              ? throw fehler(AnmeldeseiteProblem.nichtGefunden)
              : seite(),
        );
        await eingeben(tester, 'https://moodle.schule.example/my/');
        expect(hinweis, findsOneWidget);

        await eingeben(tester, 'https://moodle.schule.example');
        expect(z.gefragt, hasLength(2));
        expect(hinweis, findsNothing);
      },
    );

    testWidgets(
      'Serverfehler, Netz, Schutzdienst, nicht angemeldet: kein Hinweis',
      (tester) async {
        final fehlerListe = <Object>[
          fehler(AnmeldeseiteProblem.andere, 503),
          fehler(AnmeldeseiteProblem.andere, 429),
          fehler(AnmeldeseiteProblem.andere, 500),
          MoodleNichtErreichbar('Moodle ist nicht erreichbar.'),
          SchutzPruefung(),
          NichtAngemeldet(),
          const SocketException('weg'),
          StateError('anders'),
        ];
        var i = 0;
        final z = await start(tester, (_) async => throw fehlerListe[i]);
        for (; i < fehlerListe.length; i++) {
          await eingeben(tester, 'https://moodle$i.schule.example');
          expect(
            hinweis,
            findsNothing,
            reason: '${fehlerListe[i].runtimeType} #$i',
          );
        }
        expect(z.gefragt, hasLength(fehlerListe.length));
      },
    );

    testWidgets(
      'ein Adressfehler am Feld: keine Erkennung, kein zweiter Hinweis',
      (tester) async {
        final z = await start(
          tester,
          (_) async => throw fehler(AnmeldeseiteProblem.nichtGefunden),
        );
        await eingeben(tester, 'http://moodle.schule.example');
        expect(
          find.text('Die Moodle-Adresse muss mit https:// beginnen.'),
          findsOneWidget,
        );
        expect(z.gefragt, isEmpty);
        expect(hinweis, findsNothing);

        // Auch eine Adresse, die zuerst gültig war und dann ungültig wird.
        await eingeben(tester, 'https://moodle.schule.example/my/');
        expect(hinweis, findsOneWidget);
        await eingeben(tester, 'https://e.mustermann@moodle.schule.example');
        expect(hinweis, findsNothing);
      },
    );

    testWidgets('mit dem Klick auf „Anmelden“ ist der Hinweis weg, eine späte Erkennung bringt ihn nicht zurück', (tester) async {
      final offen = Completer<Anmeldeseite>();
      late _ErkennungsZugang z;
      await starten(tester, [standard], zugaenge: {
        0: (ansicht) => z = _ErkennungsZugang(ansicht, (a) {
              if (a.endsWith('/my/')) return Future<Anmeldeseite>.error(fehler(AnmeldeseiteProblem.nichtGefunden));
              return a.endsWith('/my/x') ? offen.future : Future.value(seite());
            }, ablehnen: true),
      });
      await eingeben(tester, 'https://moodle.schule.example/my/');
      expect(hinweis, findsOneWidget);
      // Eine zweite Erkennung läuft noch, wenn die Lehrkraft anmeldet.
      await eingeben(tester, 'https://moodle.schule.example/my/x');
      expect(z.gefragt, hasLength(3), reason: 'Start, erste Adresse, zweite Adresse (läuft noch)');

      await tester.enterText(find.widgetWithText(TextField, 'Benutzername'), 'e.mustermann');
      await tester.enterText(find.widgetWithText(TextField, 'Passwort'), 'geheim');
      await tester.pump();
      await tester.ensureVisible(anmelden);
      await tester.pumpAndSettle();
      await tester.tap(anmelden);
      await tester.pumpAndSettle();
      expect(find.textContaining('Anmeldung fehlgeschlagen'), findsOneWidget);
      expect(hinweis, findsNothing);

      offen.completeError(fehler(AnmeldeseiteProblem.nichtGefunden));
      await tester.pumpAndSettle();
      expect(hinweis, findsNothing);
    });

    testWidgets('Schließen während Fokus im Adressfeld wirft keinen Fehler nach dispose', (
      tester,
    ) async {
      final z = await start(tester, (_) async => seite());
      await tester.tap(adresse);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(z.gefragt, isEmpty);
    });
  });
}
