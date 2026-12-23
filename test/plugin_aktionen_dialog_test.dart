// Widget-Tests für Aktionen in PluginsBereich und PluginZustimmungDialog (#430, #102).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart' show Codewarnung;
import 'package:moocp/moodle/codeausnahme.dart' show CodewarnungAusgang;
import 'package:material_ui/material_ui.dart';
import 'package:moocp/datenschutzwarnung.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/plugin_verwaltung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeugquelle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/pruefsumme.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/beispiel_plugin.dart';
import 'hilfen/echte_ein_ausgabe.dart' show bisGefunden;

class _DialogTestKontext implements AufrufKontext {
  _DialogTestKontext(this.protokoll, this.arbeitsordner) : moodle = MoodleZugang(protokoll);

  @override
  final Protokoll protokoll;

  @override
  final String arbeitsordner;

  @override
  final MoodleZugang moodle;

  @override
  Future<EingebautErgebnis> eingebautAufrufen(
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    bool ohneWegZurKi = false,
  }) async => (text: 'ok', fehlgeschlagen: false);

  @override
  Future<PluginFreigabeAusgang> pluginFreigabe({
    required String titel,
    required String zusammenfassung,
    required Bestaetigungen ab,
    required Future<void> abbruch,
    required String aufrufer,
    List<String> punkte = const [],
    List<ApprovalOperation> operations = const [],
    String? protokolltitel,
    int? laufKurs,
  }) async => PluginFreigabeAusgang.freigegeben;

  @override
  Future<CodewarnungAusgang> codewarnung({
    required Codewarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => CodewarnungAusgang.abgelehnt;

  @override
  Future<DatenschutzAusgang> datenschutzwarnung({
    required Datenschutzwarnung warnung,
    required Future<void> abbruch,
    required String aufrufer,
  }) async => DatenschutzAusgang.sperren;

  @override
  String? get testDialogantworten => null;
}


/// Hält [aktionAusfuehren] an, bis der Test den Completer beendet (#506).
class _AngehalteneAktionen extends LaufendePlugins {
  _AngehalteneAktionen() : super(Protokoll());

  final abschluss = Completer<PluginAktionErgebnis>();
  int aufrufe = 0;

  @override
  bool laeuft(PluginEintrag e) => true;

  @override
  Future<PluginAktionErgebnis> aktionAusfuehren(
    PluginEintrag e,
    String kennung, {
    required Profil profil,
    AufrufKontext? kontext,
  }) {
    aufrufe++;
    return abschluss.future;
  }
}

PluginEintrag _eintrag({
  String ordner = 'beispiel',
  List<PluginAktion> aktionen = const [],
}) => PluginEintrag(
  ordner: ordner,
  pfad: '/tmp/$ordner',
  beschreibung: PluginBeschreibung(
    name: 'Beispiel-Plugin',
    kurzname: 'beispiel',
    version: '2.0.0',
    schnittstelle: 2,
    programm: 'beispiel',
    herkunft: 'Beispiel-Herkunft',
    aktionen: aktionen,
  ),
  pruefsumme: 'abc123',
);

Profil _profil(String kennung, String name) => Profil(
  kennung: kennung,
  name: name,
  mcpName: name.toLowerCase(),
  adresse: 'https://$kennung.moodle.schule.example',
  port: 19999,
);

Future<Plugins> _pluginsMit(
  Directory tmp,
  PluginEintrag eintrag, {
  bool zugestimmt = true,
  Set<String> profile = const {'standard'},
}) async {
  final einstellungen = await Einstellungen.laden(datei: File('${tmp.path}/einstellungen.json'));
  // Die Zustimmung prüft die Dateien unmittelbar noch einmal (#437): Der
  // Eintrag braucht deshalb einen echten Ordner und dessen Prüfsumme.
  final ordner = Directory('${tmp.path}/plugins/${eintrag.ordner}')..createSync(recursive: true);
  File('${ordner.path}/${eintrag.beschreibung!.programm}').writeAsStringSync('beispiel');
  final echt = PluginEintrag(
    ordner: eintrag.ordner,
    pfad: ordner.path,
    beschreibung: eintrag.beschreibung,
    pruefsumme: await pluginPruefsumme(ordner),
  );
  final plugins = Plugins(einstellungen, Protokoll(), [echt]);
  if (zugestimmt) {
    await plugins.entscheiden(echt, zugestimmt: true, profile: profile);
  }
  return plugins;
}

void main() {
  group('PluginZustimmungDialog: Aktionen', () {
    testWidgets('zeigt Aktionen und kennzeichnet fuerKi', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen', fuerKi: true),
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginZustimmungDialog(
              eintrag: eintrag,
              profile: [_profil('standard', 'Moodle')],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Aktionen'), findsOneWidget);
      expect(find.text('Übersicht öffnen'), findsOneWidget);
      expect(find.text('Einstellungen …'), findsOneWidget);
      expect(find.textContaining('auch für KI'), findsOneWidget);
      expect(find.textContaining('nur per Klick'), findsOneWidget);
    });
  });

  group('PluginsBereich: Aktionen und Hauptknopf fenster', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('moocp_plugin_aktionen_dialog_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('zeigt fenster als Hauptknopf (FilledButton) und weitere als OutlinedButton', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen', fuerKi: true),
        ],
      );
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag)))!;
      final profil = _profil('standard', 'Moodle');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              aktuellesProfil: profil,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      final hauptknopf = find.byKey(const Key('plugin-aktion-beispiel-fenster'));
      final nebenknopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
      expect(hauptknopf, findsOneWidget);
      expect(nebenknopf, findsOneWidget);
      expect(tester.widget(hauptknopf), isA<FilledButton>());
      expect(tester.widget(nebenknopf), isA<OutlinedButton>());
      // Plugin läuft nicht -> beide Knöpfe sind deaktiviert.
      expect((tester.widget(hauptknopf) as FilledButton).onPressed, isNull);
      expect((tester.widget(nebenknopf) as OutlinedButton).onPressed, isNull);
    });

    testWidgets('ohne fenster gibt es keinen Hauptknopf (kein FilledButton bei Aktionen)', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …'),
        ],
      );
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag)))!;
      final profil = _profil('standard', 'Moodle');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [profil],
              aktuellesProfil: profil,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('plugin-aktion-beispiel-fenster')), findsNothing);
      final knopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
      expect(knopf, findsOneWidget);
      expect(tester.widget(knopf), isA<OutlinedButton>());
    });

    testWidgets('Aktion ist im ausgeschalteten Profil nicht auslösbar und nennt den Grund', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [
          PluginAktion(kennung: 'fenster', text: 'Übersicht öffnen'),
        ],
      );
      final p1 = _profil('p1', 'Moodle');
      final p2 = _profil('p2', 'Schule');
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag, profile: {'p1'})))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginsBereich(
              plugins: plugins,
              profile: [p1, p2],
              aktuellesProfil: p2,
              laufende: LaufendePlugins(Protokoll()),
            ),
          ),
        ),
      );

      final knopf = find.byKey(const Key('plugin-aktion-beispiel-fenster'));
      expect((tester.widget(knopf) as FilledButton).onPressed, isNull);
      expect(find.textContaining('Schule'), findsWidgets);
    });

    test('pluginBeenden verwirft die Aktionsmeldung (#506)', () async {
      final eintrag = _eintrag(
        aktionen: const [PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …')],
      );
      final laufende = LaufendePlugins(Protokoll());
      await laufende.aktionStarten(eintrag, 'einstellungen', profil: _profil('standard', 'Moodle'));
      expect(laufende.aktionsMeldung(eintrag)?.ok, isFalse);

      await laufende.pluginBeenden(eintrag);
      expect(laufende.aktionsMeldung(eintrag), isNull);
    });

    testWidgets('laufende Aktion und Ergebnis überstehen den Wechsel der Kategorie (#506)', (tester) async {
      final eintrag = _eintrag(
        aktionen: const [PluginAktion(kennung: 'einstellungen', text: 'Einstellungen …')],
      );
      final plugins = (await tester.runAsync(() => _pluginsMit(tmp, eintrag)))!;
      final profil = _profil('standard', 'Moodle');
      final laufende = _AngehalteneAktionen();
      final knopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
      final kategorie = ValueNotifier(true);
      addTearDown(kategorie.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: kategorie,
              builder: (_, zeigen, _) => zeigen
                  ? PluginsBereich(
                      plugins: plugins,
                      profile: [profil],
                      aktuellesProfil: profil,
                      laufende: laufende,
                    )
                  : const Text('Updates'),
            ),
          ),
        ),
      );
      await tester.tap(knopf);
      await tester.pump();
      expect(laufende.aufrufe, 1);
      expect((tester.widget(knopf) as OutlinedButton).onPressed, isNull);

      // „Updates“ und zurück zu „Plugins“: neuer State.
      kategorie.value = false;
      await tester.pump();
      kategorie.value = true;
      await tester.pump();
      expect((tester.widget(knopf) as OutlinedButton).onPressed, isNull, reason: 'Aktion läuft noch');
      expect(laufende.aufrufe, 1);

      laufende.abschluss.complete(const PluginAktionErgebnis(ok: true, text: 'Fertig gemeldet.'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Fertig gemeldet.'), findsOneWidget);
      expect((tester.widget(knopf) as OutlinedButton).onPressed, isNotNull);
      expect(laufende.aufrufe, 1);
    });

    testWidgets(
      'laufendes Plugin: Profilsperre nennt konkreten Grund und Klick im zweiten Profil löst dort aus',
      (tester) async {
        final vorherHttp = HttpOverrides.current;
        HttpOverrides.global = null;
        final bau = Directory.systemTemp.createTempSync('moocp_dialog_live_');
        LaufendePlugins? laufende;
        try {
          final exe = p.join(bau.path, Platform.isWindows ? 'beispiel.exe' : 'beispiel');
          final ordner = Directory(p.join(bau.path, 'plugins', 'beispiel'))..createSync(recursive: true);
          final programmName = Platform.isWindows ? 'beispiel.exe' : 'beispiel';
          final protokoll = Protokoll();
          final p1 = _profil('p1', 'Moodle');
          final p2 = _profil('p2', 'Schule');
          final einstellungen = EinstellungenOhneDatei(profile: [p1, p2]);
          late Plugins plugins;
          late PluginEintrag eintrag;

          await tester.runAsync(() async {
            await beispielUebersetzen(exe);
            File(exe).copySync(p.join(ordner.path, programmName));
            final manifest =
                jsonDecode(File(p.join(beispielOrdner, 'plugin.json')).readAsStringSync()) as Map<String, dynamic>;
            manifest['programm'] = programmName;
            File(p.join(ordner.path, 'plugin.json')).writeAsStringSync(jsonEncode(manifest));

            plugins = await Plugins.laden(einstellungen, protokoll, Directory(p.join(bau.path, 'plugins')));
            eintrag = plugins.eintraege.single;
            // Nur in p1 aktiv, in p2 ausgeschaltet.
            await plugins.entscheiden(eintrag, zugestimmt: true, profile: {p1.kennung});

            final arbeit1 = Directory(p.join(bau.path, 'a1'))..createSync();
            final arbeit2 = Directory(p.join(bau.path, 'a2'))..createSync();
            laufende = LaufendePlugins(
              protokoll,
              profile: () => [
                (profil: p1, kontext: _DialogTestKontext(protokoll, arbeit1.path)),
                (profil: p2, kontext: _DialogTestKontext(protokoll, arbeit2.path)),
              ],
            );
            await laufende!.starten(plugins, eingebaut: await eingebauteWerkzeuge());
          });

          expect(laufende!.laeuft(eintrag), isTrue);

          // Mit aktuellem Profil p2 (ausgeschaltet): Knöpfe gesperrt + konkreter Sperrgrund sichtbar.
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PluginsBereich(
                  plugins: plugins,
                  profile: [p1, p2],
                  aktuellesProfil: p2,
                  laufende: laufende,
                ),
              ),
            ),
          );

          final fensterKnopf = find.byKey(const Key('plugin-aktion-beispiel-fenster'));
          final einstellungenKnopf = find.byKey(const Key('plugin-aktion-beispiel-einstellungen'));
          expect((tester.widget(fensterKnopf) as FilledButton).onPressed, isNull);
          expect((tester.widget(einstellungenKnopf) as OutlinedButton).onPressed, isNull);
          expect(find.text('Das Plugin ist im Profil „Schule“ ausgeschaltet.'), findsOneWidget);

          // Jetzt im gewählten zweiten Profil p2 per Checkbox einschalten -> Knöpfe aktiv und Klick löst für p2 aus.
          await tester.ensureVisible(find.text('Schule (schule)'));
          await tester.pump();
          await tester.tap(find.text('Schule (schule)'));
          await tester.pumpAndSettle();
          expect((tester.widget(einstellungenKnopf) as OutlinedButton).onPressed, isNotNull);

          await tester.ensureVisible(einstellungenKnopf);
          await tester.pump();
          await tester.tap(einstellungenKnopf);
          // Auf die Meldung warten, nicht auf die Protokollzeile: Das Plugin
          // schreibt die Zeile, bevor es antwortet, und die Antwort kommt über
          // den MCP-Kanal erst danach.
          final meldung = find.text('Einstellungen für Profil schule geöffnet.');
          await bisGefunden(
            tester,
            meldung,
            diagnose: () => 'Protokoll=${protokoll.eintraege.map((e) => e.text).toList()}',
          );

          final zeilen = protokoll.eintraege.map((e) => e.text).toList();
          expect(
            zeilen.any((z) => z.contains('Aktion einstellungen im Profil schule')),
            isTrue,
            reason: 'Klick im zweiten Profil muss Aktion mit moocp/profil=schule auslösen; Protokoll: $zeilen',
          );
          expect(meldung, findsOneWidget);
        } finally {
          if (laufende != null) await tester.runAsync(() => laufende!.beenden());
          await tester.runAsync(() => ordnerLoeschen(bau));
          HttpOverrides.global = vorherHttp;
        }
      },
    );
  });
}
