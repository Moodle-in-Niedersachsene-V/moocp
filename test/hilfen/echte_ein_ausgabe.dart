// Für Widget-Tests, deren Ablauf echte Datei-Ein-/Ausgabe enthält (etwa ein
// Plugin aus einem Archiv installieren). In `testWidgets` laufen die Rückrufe
// echter Dateizugriffe über die Warteschlange der vorgestellten Zeit: Sie
// kommen nur voran, solange der Test pumpt und dazwischen echte Zeit vergehen
// lässt. Endet ein Test, während ein Zugriff noch offen ist, geht er nie zu
// Ende, und sein Handle bleibt bis zum Ende des Testprozesses offen; unter
// Windows scheitert dann das Löschen des Temp-Ordners mit errno 32.
//
// Deshalb wartet [bisErfuellt] auf das Ergebnis statt eine feste Zahl von
// Durchgängen: Unter Last braucht jeder Zugriff mehr Durchgänge.
// [ordnerLoeschen] räumt danach auf und nennt, wenn es nicht geht, was den
// Ordner hält.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'notbremse.dart';

/// Wie lange [bisErfuellt] höchstens in echter Zeit wartet. Großzügig, weil sie
/// nur als Notbremse dasteht: Ein gesunder Lauf ist auch unter Last nach
/// Sekunden fertig.
const echteWartefrist = Duration(minutes: 2);

/// Pumpt und lässt dazwischen [schritt] echte Zeit vergehen, bis [erfuellt]
/// gilt. Jedes Pumpen stellt die Testzeit um [vorstellen] vor; das braucht,
/// wer auf etwas wartet, das hinter einer Animation oder einem Timer liegt
/// (etwa nach dem Schließen eines Dialogs), sonst bewegt sich die Testzeit
/// nicht. Läuft vorher [frist] in echter Zeit ab, schreibt sie per
/// [printOnFailure] verstrichene Zeit, Durchgänge, [diagnose] und die
/// laufenden Kindprozesse, und der Test scheitert mit [was] im Grund.
Future<void> bisErfuellt(
  WidgetTester tester,
  bool Function() erfuellt, {
  required String was,
  Duration frist = echteWartefrist,
  Duration schritt = const Duration(milliseconds: 10),
  Duration vorstellen = Duration.zero,
  String Function()? diagnose,
}) async {
  final uhr = Stopwatch()..start();
  var durchgaenge = 0;
  while (true) {
    await tester.pump(vorstellen);
    durchgaenge++;
    if (erfuellt()) return;
    if (uhr.elapsed >= frist) break;
    await tester.runAsync(() => Future<void>.delayed(schritt));
  }
  final kinder = await tester.runAsync(kindprozesse);
  printOnFailure(
    [
      'Gewartet auf: $was',
      'Verstrichen: ${uhr.elapsedMilliseconds} ms bei $durchgaenge × Pumpen (Frist ${frist.inMilliseconds} ms)',
      if (diagnose != null) 'Zustand: ${diagnose()}',
      'Kindprozesse: ${kinder ?? 'nicht ermittelt'}',
    ].join('\n'),
  );
  fail(
    'Nach ${uhr.elapsedMilliseconds} ms nicht erfüllt: $was. Der Test endet mit noch offener '
    'Ein-/Ausgabe; scheitert danach das Aufräumen, ist das eine Folge davon.',
  );
}

/// Like [bisErfuellt], for a plain `test` without a [WidgetTester]: checks
/// [erfuellt] and lets [schritt] of real time pass in between until it holds.
/// If [frist] runs out first, it writes elapsed time, rounds and [diagnose]
/// via [printOnFailure], and the test fails with [was] as the reason. The
/// default [frist] is the [notbremse]: it stays below the timeout of a plain
/// test, so the failure names what was awaited.
Future<void> bisWahr(
  bool Function() erfuellt, {
  required String was,
  Duration frist = notbremse,
  Duration schritt = const Duration(milliseconds: 10),
  String Function()? diagnose,
}) async {
  final uhr = Stopwatch()..start();
  var durchgaenge = 0;
  while (true) {
    durchgaenge++;
    if (erfuellt()) return;
    if (uhr.elapsed >= frist) break;
    await Future<void>.delayed(schritt);
  }
  printOnFailure(
    [
      'Waited for: $was',
      'Elapsed: ${uhr.elapsedMilliseconds} ms in $durchgaenge rounds (limit ${frist.inMilliseconds} ms)',
      if (diagnose != null) 'State: ${diagnose()}',
    ].join('\n'),
  );
  fail('Not met after ${uhr.elapsedMilliseconds} ms: $was.');
}

/// Wie [bisErfuellt], bis [ziel] mindestens ein Widget findet.
Future<void> bisGefunden(
  WidgetTester tester,
  Finder ziel, {
  Duration frist = echteWartefrist,
  Duration schritt = const Duration(milliseconds: 10),
  Duration vorstellen = Duration.zero,
  String Function()? diagnose,
}) => bisErfuellt(
  tester,
  () => ziel.evaluate().isNotEmpty,
  was: '$ziel',
  frist: frist,
  schritt: schritt,
  vorstellen: vorstellen,
  diagnose: diagnose,
);

/// Fehlercodes, bei denen Windows einen Eintrag nicht löscht, weil ihn noch
/// jemand offen hält: Zugriff verweigert (5), Datei in Benutzung (32),
/// Ordner nicht leer (145, ein Eintrag darin ist zum Löschen vorgemerkt).
const _gesperrtCodes = {5, 32, 145};

/// Löscht [ordner] samt Inhalt. Unter Windows wiederholt es das Löschen bis zu
/// [frist], solange ein Eintrag gesperrt ist (etwa durch einen Virenscanner,
/// der eine neue Datei gerade liest). Bleibt die Sperre, löscht es, was geht,
/// schreibt per [printOnFailure] die gesperrten Einträge, den letzten
/// Betriebssystemfehler und die laufenden Kindprozesse und lässt den Test
/// scheitern. Andere Fehler gehen sofort an den Aufrufer.
Future<void> ordnerLoeschen(Directory ordner, {Duration frist = const Duration(seconds: 5)}) async {
  final uhr = Stopwatch()..start();
  FileSystemException? letzter;
  var versuche = 0;
  while (true) {
    versuche++;
    try {
      if (ordner.existsSync()) ordner.deleteSync(recursive: true);
      return;
    } on FileSystemException catch (e) {
      if (!Platform.isWindows || !_gesperrtCodes.contains(e.osError?.errorCode)) rethrow;
      letzter = e;
    }
    if (uhr.elapsed >= frist) break;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  // Einzeln löschen, tiefste zuerst: Was dann noch scheitert, ist gesperrt.
  // Ordner, die nur scheitern, weil darin etwas gesperrt bleibt (145), zählen
  // nicht als eigene Sperre.
  final gesperrt = <String>[];
  var nichtLeer = 0;
  String? auflisten;
  try {
    final eintraege = ordner.listSync(recursive: true, followLinks: false)
      ..sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final e in eintraege) {
      try {
        e.deleteSync();
      } on FileSystemException catch (x) {
        if (e is Directory && x.osError?.errorCode == 145) {
          nichtLeer++;
        } else {
          gesperrt.add('${p.relative(e.path, from: ordner.path)} (${_fehler(x)})');
        }
      }
    }
  } on FileSystemException catch (x) {
    auflisten = _fehler(x);
  }
  // Löst sich die Sperre erst jetzt, sagt das die Diagnose; gescheitert ist
  // das Aufräumen innerhalb der Frist trotzdem.
  String zuletzt;
  try {
    if (ordner.existsSync()) ordner.deleteSync(recursive: true);
    zuletzt = 'gelöscht (die Sperre löste sich nach der Frist)';
  } on FileSystemException catch (x) {
    zuletzt = 'nicht gelöscht (${_fehler(x)})';
  }
  final kinder = await kindprozesse();
  printOnFailure(
    [
      'Ordner: ${ordner.path}',
      'Versuche: $versuche in ${uhr.elapsedMilliseconds} ms',
      'Letzter Fehler: ${_fehler(letzter)}',
      'Gesperrte Einträge: ${gesperrt.isEmpty ? 'keine einzeln' : gesperrt.join(', ')}'
          '${nichtLeer > 0 ? '; $nichtLeer Ordner darüber nicht leer' : ''}',
      if (auflisten != null) 'Auflisten scheiterte: $auflisten',
      'Ordner zuletzt: $zuletzt',
      'Kindprozesse: ${kinder ?? 'nicht ermittelt'}',
    ].join('\n'),
  );
  fail(
    'Der Ordner ${ordner.path} ließ sich nach ${uhr.elapsedMilliseconds} ms nicht löschen '
    '(${_fehler(letzter)}). Wahrscheinlich hält der eigene Test noch ein Handle, weil er mit '
    'offener Ein-/Ausgabe endete; zuerst den vorherigen Fehler des Tests ansehen.',
  );
}

String _fehler(FileSystemException x) => '${x.osError ?? x.message}';

/// Name und PID der Kindprozesse dieses Testprozesses, ohne die Abfrage
/// selbst; „keine“, wenn es keine gibt, und null, wenn sich das nicht
/// ermitteln ließ (nach 10 s gibt die Abfrage auf).
Future<String?> kindprozesse() async {
  final Process abfrage;
  try {
    abfrage = Platform.isWindows
        ? await Process.start('powershell.exe', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            '[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
                'Get-CimInstance Win32_Process -Filter "ParentProcessId=$pid" | '
                'ForEach-Object { "\$(\$_.ProcessId) \$(\$_.ParentProcessId) \$(\$_.Name)" }',
          ])
        : await Process.start('ps', ['-A', '-o', 'pid=,ppid=,comm=']);
  } on ProcessException {
    return null;
  }
  // PowerShell schreibt nach der Umstellung oben UTF-8, ps in der Regel auch;
  // ein verstümmelter Name stört die Diagnose nicht.
  final ausgabe = abfrage.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
  unawaited(abfrage.stderr.drain<void>());
  final ende = await abfrage.exitCode.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      abfrage.kill();
      return -1;
    },
  );
  if (ende != 0) return null;
  final kinder = <String>[];
  for (final zeile in const LineSplitter().convert(await ausgabe)) {
    final teile = zeile.trim().split(RegExp(r'\s+'));
    if (teile.length < 3) continue;
    final kind = int.tryParse(teile[0]);
    if (kind == null || kind == abfrage.pid || int.tryParse(teile[1]) != pid) continue;
    kinder.add('${teile.sublist(2).join(' ')} ($kind)');
  }
  return kinder.isEmpty ? 'keine' : kinder.join(', ');
}
