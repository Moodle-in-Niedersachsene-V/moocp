import 'dart:io';
import 'package:path/path.dart' as p;
import '../einstellungen_ort.dart';
import 'umgebung.dart';
import 'werkzeug.dart';
import 'claude_code.dart';
import 'codex.dart';
import 'lm_studio.dart';
import 'antigravity.dart';
import 'school_selection.dart';
import 'skills.dart';

/// Alle Werkzeuge, in der Reihenfolge, in der sie im Dialog stehen.
///
/// Leer in einer zweiten Instanz (MOOCP_INSTANZ): Sie richtet nichts ein und
/// trägt nichts aus, sonst träfe sie die Einträge der normalen App.
List<KiWerkzeug> alleWerkzeuge(EinrichtungsUmgebung umgebung) =>
    instanzName(umgebung.variablen) != null
        ? const []
        : [ClaudeCode(umgebung), CodexCli(umgebung), LmStudio(umgebung), Antigravity(umgebung)];


/// Nur die, die auf diesem Rechner benutzt werden.
List<KiWerkzeug> gefundeneWerkzeuge(EinrichtungsUmgebung umgebung) =>
    [for (final w in alleWerkzeuge(umgebung)) if (w.gefunden) w];

/// Installiert heißt: SKILL.md ist da. Ein leerer Ordner, den ein laufendes
/// KI-Werkzeug offen hält, zählt nicht -- ohne SKILL.md lädt es nichts.
bool skillInstalliert(KiWerkzeug w, String name) => File(p.join(w.skillOrdner.path, name, 'SKILL.md')).existsSync();

/// What the query page has ticked for someone who already used the skill
/// `lernsituation` (installed in a found tool, or chosen in [chosenSkills], the
/// former `wahlSkills`): it was made for vocational schools in Lower Saxony.
/// Otherwise null.
SchoolSelection? schoolPreselection(EinrichtungsUmgebung umgebung, Set<String>? chosenSkills) {
  final used = (chosenSkills?.contains(legacySkillName) ?? false) ||
      gefundeneWerkzeuge(umgebung).any((w) => isLegacyAppSkill(legacySkillDir(w)));
  return used ? const SchoolSelection('niedersachsen', {'bbs'}) : null;
}
