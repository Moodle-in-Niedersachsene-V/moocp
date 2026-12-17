// Diagnose für Tests mit Plugin-Prozessen (#474). Unter Last scheiterten diese
// Tests an wechselnden Stellen, und die Meldung allein sagte nicht, warum. Die
// Diagnose sammelt, was beim nächsten Fehlschlag die Ursache zeigt -- wann
// welcher Prozess gestartet wurde und endete, seine letzten Ausgabezeilen,
// welche Frist wann ablief, das Protokoll der App -- und gibt es nur aus, wenn
// der Test scheitert (printOnFailure). Grüne Läufe bleiben ruhig.
//
// Die Ausgabe steht nur in der Testausgabe (auch in CI-Logs): Temp-Pfade des
// Testlaufs und erfundene Daten des Beispiel-Plugins, nie ein Schlüssel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plattform/kindprozess.dart' show prozessStarten;
import 'package:moocp/plugin/laufende_plugins.dart' show ProzessStarter;
import 'package:moocp/plugin/zeitgrenze.dart' show Zeitgeber;
import 'package:moocp/protokoll.dart';

import 'beispiel_plugin.dart' show prozessLaeuft;

/// So viele Zeilen je Strom behält die Diagnose von einem Prozess.
const _zeilenJeStrom = 20;

class PluginDiagnose {
  PluginDiagnose(this._protokoll);

  final Protokoll _protokoll;
  final _uhr = Stopwatch()..start();
  final _notizen = <String>[];
  final _prozesse = <BeobachteterProzess>[];

  /// Die Zeit seit Beginn des Tests, für jede Zeile der Diagnose.
  String get _jetzt => '${_uhr.elapsedMilliseconds.toString().padLeft(7)} ms';

  /// Eine Zeile mit der Zeit seit Beginn des Tests.
  void notiz(String text) => _notizen.add('$_jetzt  $text');

  /// Ob der zuletzt gestartete Prozess einer ist, dessen Startfrist sofort
  /// ablaufen soll ([zeitgeber]).
  bool get _letzterSofort => _prozesse.isNotEmpty && _prozesse.last.fristSofort;

  /// Startet wie die App ([prozessStarten] mit Umgebung und Arbeitsordner)
  /// und beobachtet den Prozess.
  ProzessStarter get starter => (programm, argumente, {required umgebung, required arbeitsordner}) async =>
      beobachten(await prozessStarten(programm, argumente, dazu: umgebung, arbeitsordner: arbeitsordner), 'Plugin');

  /// Beobachtet [prozess]: Start, Ende mit Exit-Code und die letzten Zeilen
  /// von stdout und stderr. Gibt einen Prozess zurück, der sich wie
  /// [prozess] verhält; die App liest seine Ströme wie sonst. [art] sagt,
  /// was der Test gestartet hat (etwa „hängt“). Mit [fristSofort] läuft
  /// die Startfrist dieses Versuchs im [zeitgeber] sofort ab.
  BeobachteterProzess beobachten(Process prozess, String art, {bool fristSofort = false}) {
    final b = BeobachteterProzess._(this, prozess, art, _prozesse.length + 1, fristSofort);
    _prozesse.add(b);
    notiz('Prozess ${b.nummer} ($art) gestartet, PID ${prozess.pid}');
    return b;
  }

  /// Ein Zeitgeber für `LaufendePlugins`, der jeden Timer festhält. Die
  /// [startfrist] misst er nicht an der Uhr: Für einen Versuch, den der Test
  /// mit `fristSofort` als hängend beobachtet, läuft sie sofort ab, für jeden
  /// anderen erst nach der [notbremse]. Jeder andere Timer läuft wie gestellt.
  /// Erkannt wird die Startfrist an ihrer Dauer: Ein Timer gleicher Dauer
  /// (etwa eine Zeitgrenze von genau dieser Länge) gälte auch als Startfrist.
  Zeitgeber zeitgeber({required Duration startfrist, Duration notbremse = const Duration(minutes: 2)}) =>
      (dauer, ausloesen) {
        if (dauer != startfrist) {
          notiz('Timer über $dauer gestellt');
          return Timer(dauer, () {
            notiz('Timer über $dauer abgelaufen');
            ausloesen();
          });
        }
        if (_letzterSofort) {
          notiz('Startfrist ($dauer) für Prozess ${_prozesse.length} gestellt: läuft sofort ab (hängt)');
          return Timer(Duration.zero, () {
            notiz('Startfrist für Prozess ${_prozesse.length} abgelaufen (gewollt)');
            ausloesen();
          });
        }
        final fuer = _prozesse.length;
        notiz('Startfrist ($dauer) für Prozess $fuer gestellt: Notbremse nach $notbremse');
        return Timer(notbremse, () {
          notiz('NOTBREMSE: Startfrist für Prozess $fuer nach $notbremse abgelaufen');
          ausloesen();
        });
      };

  /// Wartet in echter Zeit, bis [bedingung] gilt; nach der [notbremse]
  /// scheitert der Test mit dem, worauf er gewartet hat ([was]) und wie lange.
  Future<void> warten(String was, bool Function() bedingung, {Duration notbremse = const Duration(seconds: 30)}) async {
    final seit = Stopwatch()..start();
    while (!bedingung()) {
      if (seit.elapsed > notbremse) {
        notiz('NOTBREMSE: $was nach ${seit.elapsedMilliseconds} ms nicht eingetreten');
        fail('$was ist nach ${seit.elapsedMilliseconds} ms nicht eingetreten');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    notiz('$was nach ${seit.elapsedMilliseconds} ms');
  }

  /// Wartet, bis der Prozess [pid] fort ist, höchstens [notbremse]; true,
  /// wenn er fort ist. Die App wartet nach dem harten Beenden nur kurz; unter
  /// Last steht ein Prozess dann noch einen Augenblick in der Prozessliste.
  Future<bool> prozessEndet(int pid, {Duration notbremse = const Duration(seconds: 30)}) async {
    final seit = Stopwatch()..start();
    while (await prozessLaeuft(pid)) {
      if (seit.elapsed > notbremse) {
        notiz('NOTBREMSE: PID $pid läuft nach ${seit.elapsedMilliseconds} ms noch');
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    notiz('PID $pid fort nach ${seit.elapsedMilliseconds} ms');
    return true;
  }

  /// Gibt alles Gesammelte aus, falls der Test scheitert; für addTearDown.
  /// Für einen Prozess, dessen Ende die Diagnose nicht gesehen hat, fragt sie
  /// die Prozessliste.
  Future<void> ausgeben() async {
    final aus = StringBuffer('--- Diagnose (#474) ---\n');
    for (final n in _notizen) {
      aus.writeln(n);
    }
    for (final b in _prozesse) {
      final ende = b._ende;
      final zustand = ende != null
          ? 'Exit-Code ${ende.code} nach ${ende.ms} ms'
          : 'kein Ende gesehen, läuft laut Prozessliste: ${await prozessLaeuft(b.pid)}';
      aus.writeln('Prozess ${b.nummer} (${b.art}), PID ${b.pid}: $zustand');
      for (final (name, zeilen) in [('stdout', b._stdout), ('stderr', b._stderr)]) {
        if (zeilen.zeilen.isEmpty) continue;
        aus.writeln('  letzte Zeilen $name:');
        for (final z in zeilen.zeilen) {
          aus.writeln('    $z');
        }
      }
    }
    aus.writeln('Protokoll der App:');
    for (final e in _protokoll.eintraege) {
      aus.writeln('  ${e.zeit.toIso8601String()}  ${e.art.name}  ${e.text}');
    }
    printOnFailure(aus.toString());
  }
}

/// Die letzten Zeilen eines Stroms.
class _Zeilen {
  final zeilen = <String>[];
  var _rest = '';

  void hinzu(List<int> bytes) {
    final teile = '$_rest${utf8.decode(bytes, allowMalformed: true)}'.split(RegExp(r'\r?\n'));
    _rest = teile.removeLast();
    zeilen.addAll(teile);
    if (zeilen.length > _zeilenJeStrom) zeilen.removeRange(0, zeilen.length - _zeilenJeStrom);
  }
}

/// Ein Prozess unter Beobachtung ([PluginDiagnose.beobachten]); verhält sich
/// wie der beobachtete.
class BeobachteterProzess implements Process {
  BeobachteterProzess._(this._diagnose, this._innen, this.art, this.nummer, this.fristSofort) {
    stdout = _innen.stdout.map((b) {
      _stdout.hinzu(b);
      return b;
    });
    stderr = _innen.stderr.map((b) {
      _stderr.hinzu(b);
      return b;
    });
    exitCode = _innen.exitCode.then((code) {
      _ende = (code: code, ms: _diagnose._uhr.elapsedMilliseconds);
      _diagnose.notiz('Prozess $nummer ($art) beendet, Exit-Code $code');
      return code;
    });
  }

  final PluginDiagnose _diagnose;
  final Process _innen;
  final String art;
  final int nummer;
  final bool fristSofort;
  final _stdout = _Zeilen();
  final _stderr = _Zeilen();
  ({int code, int ms})? _ende;

  @override
  late final Stream<List<int>> stdout;

  @override
  late final Stream<List<int>> stderr;

  @override
  late final Future<int> exitCode;

  @override
  IOSink get stdin => _innen.stdin;

  @override
  int get pid => _innen.pid;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    _diagnose.notiz('Prozess $nummer ($art): kill($signal)');
    return _innen.kill(signal);
  }
}
