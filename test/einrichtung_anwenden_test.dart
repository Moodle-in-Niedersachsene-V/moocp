// In-Process-Tests am Temp-Ordner-Seam für den symmetrischen Ablauf
// Prüfen → Anwenden → E13-Nachprüfung → Vorher/Nachher-Diff ohne Widget-Baum.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einrichtung.dart';
import 'package:path/path.dart' as p;

import 'hilfen/echte_ein_ausgabe.dart';

const _profile = [
  Einrichtungsprofil('Moodle', 'moodle'),
  Einrichtungsprofil('Moodle Test', 'moodle-test'),
];

final _moodleSkill = SkillPaket('moodle', {'SKILL.md': utf8.encode('Kurs v2')}, herkunft: SkillHerkunft.app);
final _lsSkill = SkillPaket('lernsituation', {'SKILL.md': utf8.encode('Lernsituation')}, herkunft: SkillHerkunft.app);

/// Codex-Attrappe, bei der das Eintragen eines einzelnen Profils scheitert.
class _CodexTeilfehler extends CodexCli {
  _CodexTeilfehler(super.umgebung, this.scheitert);
  final String scheitert;

  @override
  Future<String?> eintragen({String name = mcpName}) async =>
      name == scheitert ? 'config.toml nicht geschrieben (Probe)' : super.eintragen(name: name);
}

void main() {
  late Directory tmp;
  late String heim;
  late String bruecke;
  late EinrichtungsUmgebung umgebung;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('einrichtung_anwenden_');
    heim = p.join(tmp.path, 'heim');
    bruecke = (File(p.join(tmp.path, 'app', brueckeExe))..createSync(recursive: true)).path;
    umgebung = EinrichtungsUmgebung(
      variablen: {'USERPROFILE': heim, 'HOME': heim, 'LOCALAPPDATA': p.join(tmp.path, 'lokal'), 'PATH': ''},
      programmOrdner: const [],
      appOrdner: const [],
      bruecke: bruecke,
      claudeSigniert: (_) => true,
      claudeSigniertMac: (_) => true,
    );
  });

  tearDown(() => ordnerLoeschen(tmp));

  Directory skillDir(KiWerkzeug w, String name) => Directory(p.join(w.skillOrdner.path, name));

  test('Anwenden → E13-Nachprüfung → Diff: installiert, aktualisiert, entfernt und trägt alle Profile ein', () async {
    final codex = CodexCli(umgebung);
    final ag = Antigravity(umgebung);
    Directory(ag.heim.path).createSync(recursive: true);

    // Vorzustand in Codex: moodle-Skill veraltet, lernsituation installiert (aber abgewählt).
    File(p.join(skillDir(codex, 'moodle').path, 'SKILL.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('Kurs v1');
    skillInstallieren(_lsSkill, skillDir(codex, 'lernsituation'));

    var pruefungen = 0;
    Future<Einrichtungsstand> pruefen() {
      pruefungen++;
      return einrichtungPruefen(
        umgebung: umgebung,
        profile: _profile,
        skills: [_moodleSkill, _lsSkill],
        wahlSkills: appWahlSkills,
        gewaehlt: const {},
        gefunden: [codex, ag],
      );
    }

    final vorher = await pruefen();
    expect(vorher.brauchtEinrichtung, isTrue);

    final ergebnis = await einrichtungAnwenden(vorher: vorher, nachpruefen: pruefen);

    expect(pruefungen, 2, reason: 'E13: nach dem Anwenden wird verpflichtend erneut geprüft');
    expect(ergebnis.nachpruefungErfolgreich, isTrue);
    expect(ergebnis.alleErfolgreich, isTrue);
    expect(ergebnis.nachher!.brauchtEinrichtung, isFalse);

    final codexDiff = ergebnis.werkzeug('codex')!;
    expect(codexDiff.erfolgreich, isTrue);
    expect(codexDiff.verbindungen.map((v) => (v.profil.mcpName, v.vorher, v.nachher, v.erfolgreich)), [
      ('moodle', Verbindung.fehlt, Verbindung.aktuell, true),
      ('moodle-test', Verbindung.fehlt, Verbindung.aktuell, true),
    ]);
    expect(codexDiff.skills!.erfolgreich, isTrue);
    expect(codexDiff.skills!.aktualisiert, ['moodle']);
    expect(codexDiff.skills!.entfernt, ['lernsituation']);
    expect(codexDiff.skills!.installiert, isEmpty);
    expect(codexDiff.skills!.text, 'erledigt – aktualisiert: moodle; entfernt: lernsituation');

    final agDiff = ergebnis.werkzeug('antigravity')!;
    expect(agDiff.erfolgreich, isTrue);
    expect(agDiff.verbindungen.every((v) => v.erfolgreich && v.nachher == Verbindung.aktuell), isTrue);
    expect(agDiff.skills!.installiert, ['moodle']);
    expect(agDiff.skills!.text, 'erledigt – installiert: moodle');
  });

  test('Teilfehler eines Profils hält übrige Profile und Werkzeuge nicht auf und steht im Diff am Profil', () async {
    final codex = _CodexTeilfehler(umgebung, 'moodle-test');
    final ag = Antigravity(umgebung);
    Directory(ag.heim.path).createSync(recursive: true);

    Future<Einrichtungsstand> pruefen() => einrichtungPruefen(
          umgebung: umgebung,
          profile: _profile,
          skills: [_moodleSkill],
          wahlSkills: appWahlSkills,
          gefunden: [codex, ag],
        );

    final vorher = await pruefen();
    final ergebnis = await einrichtungAnwenden(vorher: vorher, nachpruefen: pruefen);

    expect(ergebnis.nachpruefungErfolgreich, isTrue);
    expect(ergebnis.alleErfolgreich, isFalse);
    expect(ergebnis.nachher!.bereit, isTrue, reason: 'übrige Profile und Werkzeuge wurden eingerichtet');

    final okProfil = ergebnis.verbindung('codex', 'moodle')!;
    expect(okProfil.erfolgreich, isTrue);
    expect(okProfil.nachher, Verbindung.aktuell);
    expect(okProfil.text, 'eingetragen');

    final fehlerProfil = ergebnis.verbindung('codex', 'moodle-test')!;
    expect(fehlerProfil.erfolgreich, isFalse);
    expect(fehlerProfil.vorher, Verbindung.fehlt);
    expect(fehlerProfil.nachher, Verbindung.fehlt);
    expect(fehlerProfil.fehler, 'config.toml nicht geschrieben (Probe)');
    expect(fehlerProfil.text, 'nicht angekommen (config.toml nicht geschrieben (Probe))');

    final agDiff = ergebnis.werkzeug('antigravity')!;
    expect(agDiff.erfolgreich, isTrue);
    expect(ergebnis.meldungen.any((m) => m.istFehler && m.text.contains('Moodle Test (moodle-test)')), isTrue);
  });

  test('E13-Nachprüfung: Exit-Code 0 ohne echte Änderung zählt als nicht angekommen', () async {
    final claudeOrt = Platform.isWindows
        ? p.join(tmp.path, 'lokal', 'Packages', 'Claude_pzs8sxrjxfjjc', 'LocalCache', 'Roaming', 'Claude', 'claude-code',
            '2.1.9', 'claude.exe')
        : p.join(heim, '.local', 'bin', 'claude');
    File(claudeOrt)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');

    // Attrappe meldet Exit-Code 0, schreibt aber nichts in .claude.json.
    final aufrufe = <List<String>>[];
    final u = umgebung.mit(
      prozessAusfuehren: (_, args) async {
        aufrufe.add(args);
        return 0;
      },
    );
    final claude = ClaudeCode(u);

    Future<Einrichtungsstand> pruefen() => einrichtungPruefen(
          umgebung: u,
          profile: const [Einrichtungsprofil('Moodle', 'moodle')],
          skills: [_moodleSkill],
          wahlSkills: appWahlSkills,
          gefunden: [claude],
        );

    final vorher = await pruefen();
    final ergebnis = await einrichtungAnwenden(vorher: vorher, nachpruefen: pruefen);

    expect(aufrufe, isNotEmpty);
    expect(ergebnis.nachpruefungErfolgreich, isTrue);
    expect(ergebnis.alleErfolgreich, isFalse);

    final v = ergebnis.verbindung('claude', 'moodle')!;
    expect(v.erfolgreich, isFalse, reason: 'E13: nur die Nachprüfung zählt, nie der Exit-Code 0');
    expect(v.nachher, Verbindung.fehlt);
    expect(v.text, 'nicht angekommen');
    expect(ergebnis.werkzeug('claude')!.skills!.erfolgreich, isTrue);
  });

  test('fehlgeschlagene Nachprüfung liefert nachher == null und dokumentiert den Fehler', () async {
    final codex = CodexCli(umgebung);
    final vorher = await einrichtungPruefen(
      umgebung: umgebung,
      profile: const [Einrichtungsprofil('Moodle', 'moodle')],
      skills: [_moodleSkill],
      wahlSkills: appWahlSkills,
      gefunden: [codex],
    );

    final ergebnis = await einrichtungAnwenden(
      vorher: vorher,
      nachpruefen: () async => throw const FileSystemException('Nachprüfung fehlgeschlagen'),
    );

    expect(ergebnis.nachpruefungErfolgreich, isFalse);
    expect(ergebnis.nachher, isNull);
    expect(ergebnis.alleErfolgreich, isFalse);
    expect(ergebnis.nachpruefungFehler, isA<FileSystemException>());
    expect(ergebnis.werkzeuge, isEmpty);
  });

  test('abgewähltes Werkzeug: Verbindung ausgetragen und Skills entfernt, im Diff nachgewiesen', () async {
    final codex = CodexCli(umgebung);
    expect(await codex.eintragen(name: 'moodle'), isNull);
    skillInstallieren(_moodleSkill, skillDir(codex, 'moodle'));

    Future<Einrichtungsstand> pruefen() => einrichtungPruefen(
          umgebung: umgebung,
          profile: const [Einrichtungsprofil('Moodle', 'moodle')],
          skills: [_moodleSkill],
          wahlSkills: appWahlSkills,
          abgewaehlt: const {'codex'},
          gefunden: [codex],
        );

    final vorher = await pruefen();
    expect(vorher.werkzeuge.single.brauchtEtwas, isTrue);

    final ergebnis = await einrichtungAnwenden(vorher: vorher, nachpruefen: pruefen);

    expect(ergebnis.alleErfolgreich, isTrue);
    final v = ergebnis.verbindung('codex', 'moodle')!;
    expect(v.vorher, Verbindung.aktuell);
    expect(v.soll, Verbindung.fehlt);
    expect(v.nachher, Verbindung.fehlt);
    expect(v.text, 'ausgetragen');
    expect(ergebnis.werkzeug('codex')!.skills!.entfernt, ['moodle']);
    expect(ergebnis.werkzeug('codex')!.skills!.text, 'erledigt – entfernt: moodle');
  });
}
