import 'dart:io';
import 'package:path/path.dart' as p;
import '../einstellungen_ort.dart';
import 'umgebung.dart';
import 'werkzeug.dart';
import 'claude_code.dart';
import 'codex.dart';
import 'lm_studio.dart';
import 'antigravity.dart';

/// Alle Werkzeuge, in der Reihenfolge, in der sie im Dialog stehen.
///
/// Leer in einer zweiten Instanz (MOOCP_INSTANZ): Sie richtet nichts ein und
/// trägt nichts aus, sonst träfe sie die Einträge der normalen App.
List<KiWerkzeug> alleWerkzeuge(EinrichtungsUmgebung umgebung) =>
    instanzName(umgebung.variablen, linux: Platform.isLinux, macos: Platform.isMacOS) != null
        ? const []
        : [ClaudeCode(umgebung), CodexCli(umgebung), LmStudio(umgebung), Antigravity(umgebung)];


/// Nur die, die auf diesem Rechner benutzt werden.
List<KiWerkzeug> gefundeneWerkzeuge(EinrichtungsUmgebung umgebung) =>
    [for (final w in alleWerkzeuge(umgebung)) if (w.gefunden) w];

/// Die gewählten Skills, solange die Lehrkraft noch nichts gewählt hat: die
/// wählbaren, die in einem der Werkzeuge schon installiert sind. So entfernt
/// ein Update nichts, was jemand bisher benutzt hat; wer neu anfängt, hat
/// keinen.
Set<String> gewaehltVorgabe(EinrichtungsUmgebung umgebung, Iterable<String> wahlNamen) => {
      for (final n in wahlNamen)
        if (gefundeneWerkzeuge(umgebung).any((w) => skillInstalliert(w, n))) n,
    };

/// Installiert heißt: SKILL.md ist da. Ein leerer Ordner, den ein laufendes
/// KI-Werkzeug offen hält, zählt nicht -- ohne SKILL.md lädt es nichts.
bool skillInstalliert(KiWerkzeug w, String name) => File(p.join(w.skillOrdner.path, name, 'SKILL.md')).existsSync();
