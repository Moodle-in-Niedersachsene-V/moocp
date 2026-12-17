// Eine Uhr zum Vorstellen für Tests der SSO-Sitzung (E41): Timer feuern nur,
// wenn der Test die Zeit vorstellt. Echte Sockets laufen weiter in echter Zeit.
import 'dart:async';

class FakeTimer implements Timer {
  FakeTimer(this._zeit, this.faellig, this._f);

  final FakeZeit _zeit;
  final Duration faellig;
  final void Function() _f;
  bool _aktiv = true;

  @override
  void cancel() {
    _aktiv = false;
    _zeit.timer.remove(this);
  }

  @override
  bool get isActive => _aktiv;

  @override
  int get tick => 0;
}

class FakeZeit {
  Duration jetzt = Duration.zero;
  final List<FakeTimer> timer = [];

  /// Die Dauern aller gestellten Timer, in der Reihenfolge, wie sie gestellt
  /// wurden.
  final List<Duration> gestellt = [];

  Timer fabrik(Duration d, void Function() f) {
    gestellt.add(d);
    final t = FakeTimer(this, jetzt + d, f);
    timer.add(t);
    return t;
  }

  /// Stellt die Zeit um [d] vor und feuert dabei fällige Timer in ihrer
  /// Reihenfolge; nach jedem Timer läuft die Ereignisschleife, damit Antworten
  /// von Loopback-Sockets und neu gestellte Timer drankommen.
  Future<void> vor(Duration d) async {
    final ziel = jetzt + d;
    while (true) {
      await _abwarten();
      final faellig = timer.where((t) => t.faellig <= ziel).toList()
        ..sort((a, b) => a.faellig.compareTo(b.faellig));
      if (faellig.isEmpty) break;
      final t = faellig.first;
      timer.remove(t);
      if (t.faellig > jetzt) jetzt = t.faellig;
      t._aktiv = false;
      t._f();
    }
    jetzt = ziel;
  }

  /// Wartet in echter Zeit, bis [bedingung] gilt. Die 30 Sekunden sind nur
  /// eine Notbremse: Unter Last kommen Antworten über Loopback-Sockets spät
  /// (#474).
  static Future<void> bis(bool Function() bedingung) async {
    final seit = Stopwatch()..start();
    while (!bedingung()) {
      if (seit.elapsed > const Duration(seconds: 30)) {
        throw StateError('Bedingung nach ${seit.elapsedMilliseconds} ms nicht eingetreten');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  static Future<void> _abwarten() => Future<void>.delayed(const Duration(milliseconds: 40));
}
