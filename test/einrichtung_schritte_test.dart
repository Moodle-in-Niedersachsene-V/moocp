// „KI-Werkzeuge einrichten“ in zwei Schritten: alle Instanzprofile in
// einem Durchgang, Teilfehler je Profil, Wechsel der Schulform in allen
// KI-Werkzeugen, Schrittwechsel ohne Scrollen.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/einrichtung.dart';
import 'package:moocp/einrichtung_dialog.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/echte_ein_ausgabe.dart';

const _profile = [
  Einrichtungsprofil('Moodle', 'moodle'),
  Einrichtungsprofil('Moodle Test', 'moodle-test'),
  Einrichtungsprofil('Moodle Nie', 'moodle-nie'),
];

class _Speicher extends Einstellungen {
  @override
  Future<void> speichern() async {}
}

/// Codex, das den Eintrag eines Profils nicht schreiben kann.
class _CodexScheitert extends CodexCli {
  _CodexScheitert(super.umgebung, this.scheitert);
  final String scheitert;

  @override
  Future<String?> eintragen({String name = mcpName}) async =>
      name == scheitert ? 'config.toml nicht geschrieben (Probe)' : super.eintragen(name: name);
}

final _moodle = SkillPaket('moodle', {'SKILL.md': utf8.encode('Kurs')}, herkunft: SkillHerkunft.app);
final _bbs = SkillPaket('bbs-niedersachsen', {'SKILL.md': utf8.encode('Lernsituation')}, herkunft: SkillHerkunft.app);

const _eingerichtetText = 'Eingerichtet. Im KI-Werkzeug eine neue Sitzung starten, damit die Änderungen wirken.';

/// Die echten Schriften, damit Zeilenumbrüche und Höhen denen der App
/// gleichen: Die Testschrift macht jedes Zeichen so breit wie hoch.
Future<void> _schriftLaden() async {
  final artefakte = p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)));
  final lader = FontLoader('Roboto');
  for (final datei in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
    final bytes = File(p.join(artefakte, 'material_fonts', datei)).readAsBytesSync();
    lader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await lader.load();
}

void main() {
  late Directory heim;
  late EinrichtungsUmgebung env;

  setUpAll(_schriftLaden);
  setUp(() {
    heim = Directory.systemTemp.createTempSync('einrichtung_schritte_');
    final bruecke = File(p.join(heim.path, 'app', brueckeExe))..createSync(recursive: true);
    env = EinrichtungsUmgebung(
      variablen: {'USERPROFILE': heim.path, 'HOME': heim.path, 'LOCALAPPDATA': p.join(heim.path, 'lokal')},
      programmOrdner: const [],
      appOrdner: const [],
      bruecke: bruecke.path,
    );
  });
  tearDown(() => ordnerLoeschen(heim));

  Directory skill(KiWerkzeug w, String name) => Directory(p.join(w.skillOrdner.path, name));

  Future<Einrichtungsstand> pruefen(List<KiWerkzeug> werkzeuge,
          {List<Einrichtungsprofil> profile = _profile, SchoolSelection? selection, Set<String> abgewaehlt = const {}}) =>
      einrichtungPruefen(
        umgebung: env,
        profile: profile,
        skills: [_moodle, _bbs],
        selection: selection,
        abgewaehlt: abgewaehlt,
        gefunden: werkzeuge,
      );

  group('Prüfung über alle Profile', () {
    test('jedes Profil zählt; ein Werkzeug mit nur einem verbundenen ist bereit, aber nicht fertig', () async {
      final codex = CodexCli(env);
      expect(await codex.eintragen(name: 'moodle'), isNull);
      skillInstallieren(_moodle, skill(codex, 'moodle'));
      final s = await pruefen([codex]);
      final w = s.werkzeuge.single;
      expect(w.verbindungen.map((v) => (v.profil.mcpName, v.verbindung)), [
        ('moodle', Verbindung.aktuell),
        ('moodle-test', Verbindung.fehlt),
        ('moodle-nie', Verbindung.fehlt),
      ]);
      expect(w.verbunden, isFalse);
      expect(w.fertig, isFalse);
      expect(w.brauchtEtwas, isTrue);
      expect(s.bereit, isTrue, reason: 'mit einem Profil und den Skills kann die App laufen (E13)');
      expect(s.brauchtEtwas, isTrue, reason: 'beim Start erscheint der Dialog für die fehlenden Profile');
      expect(s.profile, _profile);
    });

    test('ein abgewähltes Werkzeug mit Eintrag nur eines Profils wird geräumt', () async {
      final codex = CodexCli(env);
      expect(await codex.eintragen(name: 'moodle-test'), isNull);
      final s = await pruefen([codex], abgewaehlt: {'codex'});
      expect(s.werkzeuge.single.brauchtEtwas, isTrue);
      expect(s.werkzeuge.single.machbar, isTrue);
      expect(s.schonEingerichtet, isTrue);
    });
  });

  /// Das Startfenster ist 1280 × 720 groß; die Titelleiste geht davon ab.
  Future<void> groesse(WidgetTester tester, [Size g = const Size(1280, 670)]) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = g;
    addTearDown(tester.view.reset);
  }

  Future<_Speicher> zeigen(
    WidgetTester tester,
    Future<Einrichtungsstand> Function(_Speicher e) p, {
    _Speicher? speicher,
  }) async {
    final e = speicher ?? _Speicher();
    final stand = await tester.runAsync(() => p(e));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: EinrichtungDialog(stand: stand, pruefen: () => p(e), einstellungen: e, protokoll: Protokoll()),
    ));
    await tester.pumpAndSettle();
    return e;
  }

  Future<void> weiter(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Weiter'));
    await tester.pumpAndSettle();
  }

  testWidgets('ein Durchgang für alle Profile: Skills einmal, ein Eintrag je Profil, auch nie angemeldete', (tester) async {
    await groesse(tester);
    final codex = CodexCli(env);
    final claudeSkills = Antigravity(env);
    Directory(claudeSkills.heim.path).createSync(recursive: true);
    await zeigen(tester, (_) => pruefen([codex, claudeSkills]));

    expect(find.textContaining('Moodle (moodle), Moodle Test (moodle-test), Moodle Nie (moodle-nie)'), findsWidgets,
        reason: 'der Dialog nennt alle Profile beim Namen');
    expect(find.byType(Checkbox), findsNWidgets(2), reason: 'Haken je Werkzeug, keine je Profil');
    expect(codex.konfiguration.existsSync(), isFalse, reason: 'geschrieben wird erst nach dem Klick (E13)');
    await weiter(tester);
    expect(codex.konfiguration.existsSync(), isFalse);

    await tester.tap(find.text('Installieren'));
    await bisGefunden(tester, find.text(_eingerichtetText));
    await tester.pumpAndSettle();
    for (final w in <KiWerkzeug>[codex, claudeSkills]) {
      for (final pr in _profile) {
        expect(w.verbindung(name: pr.mcpName), Verbindung.aktuell, reason: '${w.name} ${pr.mcpName}');
      }
      expect(File(p.join(skill(w, 'moodle').path, 'SKILL.md')).existsSync(), isTrue);
    }
  });

  testWidgets('scheitert ein Profil, laufen die übrigen; der Fehler steht beim Profil', (tester) async {
    await groesse(tester);
    final codex = _CodexScheitert(env, 'moodle-test');
    final ag = Antigravity(env);
    Directory(ag.heim.path).createSync(recursive: true);
    await zeigen(tester, (_) => pruefen([codex, ag]));
    await weiter(tester);
    await tester.tap(find.text('Installieren'));
    await bisGefunden(tester, find.textContaining('nicht angekommen'));
    await tester.pumpAndSettle();

    expect(codex.verbindung(name: 'moodle'), Verbindung.aktuell);
    expect(codex.verbindung(name: 'moodle-nie'), Verbindung.aktuell, reason: 'nach dem Fehler geht es weiter');
    for (final pr in _profile) {
      expect(ag.verbindung(name: pr.mcpName), Verbindung.aktuell, reason: 'das nächste Werkzeug auch');
    }
    final zeile = find.ancestor(
        of: find.text('nicht angekommen (config.toml nicht geschrieben (Probe))'), matching: find.byType(Wrap));
    final beimProfil = find.descendant(of: zeile.first, matching: find.text('Moodle Test (moodle-test):'));
    expect(beimProfil, findsOneWidget, reason: 'auf dem Schritt, auf dem geklickt wurde');
    expect(find.text('Nochmal versuchen'), findsOneWidget);
    await tester.tap(find.text('Zurück'));
    await tester.pumpAndSettle();
    expect(beimProfil, findsOneWidget, reason: 'und beim Werkzeug im ersten Schritt');
  });

  testWidgets('another school type removes the skill that no longer fits, and lernsituation, from all AI tools',
      (tester) async {
    await groesse(tester);
    final codex = CodexCli(env);
    final ag = Antigravity(env);
    final claude = ClaudeCode(env);
    final e = _Speicher()
      ..schoolSelection = const SchoolSelection('niedersachsen', {'bbs'})
      ..werkzeugeAbgewaehlt = {'claude'};
    await tester.runAsync(() async {
      for (final w in <KiWerkzeug>[codex, ag]) {
        for (final pr in _profile) {
          await w.eintragen(name: pr.mcpName);
        }
      }
      for (final w in <KiWerkzeug>[codex, ag, claude]) {
        skillInstallieren(_bbs, skill(w, 'bbs-niedersachsen'));
      }
      File(p.join(skill(codex, 'lernsituation').path, 'SKILL.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('---\nname: lernsituation\ndescription: "Handlungsorientierte Lernsituationen für '
            'berufsbildende Schulen entwerfen und ausarbeiten."\n---\n');
      skillInstallieren(_moodle, skill(codex, 'moodle'));
      skillInstallieren(_moodle, skill(ag, 'moodle'));
    });
    await zeigen(tester, (e) => pruefen([codex, ag, claude], selection: e.schoolSelection,
        abgewaehlt: e.werkzeugeAbgewaehlt), speicher: e);
    expect(find.byKey(const Key('einrichtung-zurueck')), findsOneWidget,
        reason: 'es fehlt nur etwas an den Skills: Beginn im zweiten Schritt');
    await tester.tap(find.byKey(const Key('schulauswahl-aendern')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Berufsbildende Schulen'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Gymnasium'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schulauswahl-weiter')));
    await bisGefunden(tester, find.textContaining('werden entfernt: bbs-niedersachsen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aktualisieren'));
    await bisGefunden(tester, find.text(_eingerichtetText));
    await tester.pumpAndSettle();
    for (final w in <KiWerkzeug>[codex, ag, claude]) {
      expect(skill(w, 'bbs-niedersachsen').existsSync(), isFalse, reason: w.name);
    }
    expect(skill(codex, 'lernsituation').existsSync(), isFalse);
    expect(skill(codex, 'moodle').existsSync(), isTrue);
  });

  testWidgets('„Ohne Installieren weiter“ schreibt nichts', (tester) async {
    await groesse(tester);
    final codex = CodexCli(env);
    await tester.runAsync(() async {
      await codex.eintragen(name: 'moodle');
      skillInstallieren(_moodle, skill(codex, 'moodle'));
    });
    await zeigen(tester, (_) => pruefen([codex]));
    await weiter(tester);
    await tester.tap(find.text('Ohne Installieren weiter'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(codex.verbindung(name: 'moodle-test'), Verbindung.fehlt);
  });

}
