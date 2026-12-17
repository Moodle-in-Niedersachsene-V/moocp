// Die Named Pipe unter Windows (lib/mcp/kanal_windows.dart) gegen Gegenstellen,
// die sich verbinden und wieder gehen: Eine Pipe mit überlappender Ein- und
// Ausgabe darf davon weder abstürzen noch hängen, und die nächste echte
// Verbindung muss danach gehen. Läuft nur unter Windows; die Auswertung des
// NTSTATUS prüft test/kanal_test.dart auf jeder Plattform.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/mcp/kanal.dart';
import 'package:moocp/mcp/kanal_windows.dart';

import 'hilfen/echte_ein_ausgabe.dart' show bisWahr;
import 'hilfen/notbremse.dart';

/// Ein roher Client ohne die Prüfungen der Brücke: öffnet die Pipe wie
/// PowerShell (`Get-Acl`) oder ein beliebiges Programm desselben Kontos —
/// direkt über `NtCreateFile` (NTSTATUS statt `GetLastError`).
class _Roh {
  _Roh() {
    final k = DynamicLibrary.open('kernel32.dll');
    _close = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  }
  late final int Function(int) _close;
  int letzterStatus = 0;

  /// Öffnet die Pipe; -1 bei einem Fehler (etwa „beschäftigt“, wenn gerade
  /// keine Instanz frei ist: dann kurz warten und noch einmal). Waits for a
  /// free instance, not for a number of attempts: under load the app offers
  /// the next one late (#502). Only the emergency brake ends the wait.
  Future<int> oeffnen(String pipe) async {
    final uhr = Stopwatch()..start();
    while (true) {
      final r = ntPipeOeffnen(pipe, mitIdentifikation: false);
      letzterStatus = r.status;
      if (r.handle != -1) return r.handle;
      if (!ntPipeBelegt(r.status) || uhr.elapsed >= notbremse) return -1;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void schliessen(int h) => _close(h);
}

void main() {
  final String? nurWindows = Platform.isWindows ? null : 'Windows: Named Pipe';
  var zaehler = 0;

  group('Named Pipe: Gegenstellen, die kommen und gehen', skip: nurWindows, () {
    late String name;
    late KanalLauscher lauscher;
    final angenommen = <KanalVerbindung>[];
    // Je angenommener Verbindung: wird vollständig, wenn ihr Eingang endet.
    final enden = <Completer<void>>[];

    setUp(() async {
      name = 'zz-pipe-$pid-${zaehler++}';
      angenommen.clear();
      enden.clear();
      lauscher = await WindowsKanal().lauschen(name);
      // Jede angenommene Verbindung wird wie in der App benutzt: gelesen, und
      // was ankommt, kommt zurück.
      lauscher.verbindungen.listen((v) {
        angenommen.add(v);
        final ende = Completer<void>();
        enden.add(ende);
        v.eingang.listen(
          (d) => v.senden(d),
          onError: (_) {},
          onDone: () => ende.complete(),
          cancelOnError: false,
        );
      });
    });
    tearDown(() async {
      for (final v in angenommen) {
        await v.schliessen();
      }
      await lauscher.schliessen();
    });

    Future<void> echoGeht() async {
      final c = await WindowsKanal().verbinden(name);
      final antwort = Completer<String>();
      final ende = Completer<String>();
      final puffer = StringBuffer();
      c.eingang.transform(utf8.decoder).listen(
        (t) {
          puffer.write(t);
          if (puffer.toString().contains('\n') && !antwort.isCompleted) antwort.complete(puffer.toString());
        },
        onDone: () => ende.isCompleted ? null : ende.complete('the input ended after "$puffer"'),
        onError: (Object e) => ende.isCompleted ? null : ende.complete('the input failed after "$puffer": $e'),
      );
      c.senden(utf8.encode('{"ping":1}\n'));
      expect(
        await bisEreignis(
          antwort.future,
          was: 'The echo of the ping',
          frueherAusgang: ende.future,
          diagnose: () => 'received: "$puffer"; accepted connections: ${angenommen.length}',
        ),
        '{"ping":1}\n',
      );
      await c.schliessen();
    }

    test('viele Clients, die sich sofort wieder trennen, und einer, der nie etwas sendet: die Pipe bleibt benutzbar', () async {
      final pipe = pipeName(eigeneSid(), name);
      final roh = _Roh();
      for (var i = 0; i < 60; i++) {
        final h = await roh.oeffnen(pipe);
        expect(h, isNot(-1), reason: 'Verbindung $i, Windows-Status 0x${roh.letzterStatus.toRadixString(16)}');
        roh.schliessen(h);
      }
      // Einer verbindet sich und schweigt.
      final stumm = await roh.oeffnen(pipe);
      expect(stumm, isNot(-1));
      await Future<void>.delayed(const Duration(milliseconds: 300));

      await echoGeht(); // eine normale Brückenverbindung daneben
      await echoGeht();

      // Die Pipe gibt es noch, und der stumme Client hält niemanden auf.
      final nochEiner = await roh.oeffnen(pipe);
      expect(nochEiner, isNot(-1));
      roh.schliessen(nochEiner);
      roh.schliessen(stumm);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await echoGeht();
    });

    /// Wartet, bis die App [n] Verbindungen angenommen hat.
    Future<void> bisAngenommen(int n) => bisWahr(
      () => angenommen.length >= n,
      was: 'The app accepting $n connection(s)',
      diagnose: () => 'accepted: ${angenommen.length}',
    );

    test('schließt der Client, endet der Eingang der Verbindung (kein Hängen im Lesen)', () async {
      final roh = _Roh();
      final h = await roh.oeffnen(pipeName(eigeneSid(), name));
      expect(h, isNot(-1));
      await bisAngenommen(1);
      roh.schliessen(h);
      await bisEreignis(enden.first.future, was: 'The input of the connection ending after the client closed');
      // Und die Pipe nimmt danach die nächste Verbindung an.
      await echoGeht();
    });

    test('ein Schreiben an einen nicht lesenden Client endet nach dessen Abbruch vollständig', () async {
      final roh = _Roh();
      final h = await roh.oeffnen(pipeName(eigeneSid(), name));
      expect(h, isNot(-1));
      await bisAngenommen(1);
      // Mehr als der Pipe-Puffer: Der Client liest nie, also bleibt der
      // Schreiber beschäftigt. Vor dem Trennen senden, solange der Leser die
      // Verbindung noch nicht geschlossen haben kann.
      angenommen.first.senden(List<int>.filled(8 * 1024 * 1024, 120));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      roh.schliessen(h);
      // Schließen bestätigt das Ende beider Arbeiter und des nativen Handles,
      // nicht bloß das unabhängig davon eintreffende Ende des Eingangs.
      await bisEreignis(angenommen.first.schliessen(), was: 'Closing the connection to the client that never reads');
      await bisEreignis(enden.first.future, was: 'The input of that connection ending');
      expect(enden.first.isCompleted, isTrue);
      await echoGeht();
    });

    test('Schließen des Lauschers mit offener, schweigender Gegenseite hängt nicht', () async {
      final roh = _Roh();
      final h = await roh.oeffnen(pipeName(eigeneSid(), name));
      expect(h, isNot(-1));
      await bisAngenommen(1);
      // Die angenommene Verbindung bleibt offen; der Lauscher schließt trotzdem zügig.
      final uhr = Stopwatch()..start();
      await bisEreignis(lauscher.schliessen(), was: 'Closing the listener');
      // Below the 5 s the app waits after an abort before it gives a native
      // operation up (`_wartenNachAbbruch` in lib/mcp/kanal_windows.dart):
      // closing did not need that emergency path. A shorter bound would only
      // measure the load on the machine (#486).
      expect(uhr.elapsed, lessThan(const Duration(seconds: 5)));
      for (final v in angenommen) {
        await v.schliessen();
      }
      roh.schliessen(h);
      // Danach gibt es die Pipe nicht mehr; the last instance closes
      // asynchronously, so the test waits for that, up to the emergency brake.
      final seit = Stopwatch()..start();
      while (seit.elapsed < notbremse) {
        try {
          await (await WindowsKanal().verbinden(name)).schliessen();
        } on KanalNichtDa {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      fail('die Pipe ist nach dem Schließen noch da (${seit.elapsedMilliseconds} ms)');
    });
  });
}
