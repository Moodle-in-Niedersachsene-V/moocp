// Der Wächter einer SSO-Sitzung (E41): Er fragt Moodles eigenen Dienst nach der
// Restzeit der Sitzung und handelt zu festen Zeitpunkten daraus -- nie in
// einer Dauerschleife. Mit dem Haken „Anmeldung aufrechterhalten“ verlängert er
// die Sitzung, bevor sie abläuft; ohne den Haken warnt er die Lehrkraft vor dem
// Ablauf, und nur ihr Klick „Weiterarbeiten“ verlängert. Läuft die Sitzung ab
// (auch weil der Rechner geschlafen hat), hört er auf: Die Meldung an die
// Lehrkraft und das Warten auf die neue Anmeldung gehören dem Zugang.
//
// Die Zeit kommt von einer Timer-Fabrik, die Tests austauschen.

import 'dart:async';

typedef TimerFabrik = Timer Function(Duration dauer, void Function() f);

/// Was der Wächter von der Sitzung braucht.
abstract class SitzungsQuelle {
  /// Moodles Restzeit der Sitzung; null, wenn sie abgelaufen ist (der Zugang
  /// meldet das selbst). Wirft bei einem Fehler, der nichts über den Ablauf
  /// sagt (Moodle nicht erreichbar).
  ///
  /// [abbruch] erfüllt sich, wenn der Wächter endet (Abmelden, neue Anmeldung,
  /// Ablauf): Eine laufende Anfrage bricht dann ab, statt nach dem Ende der
  /// Sitzung weiterzulaufen. Ebenso bei [beruehren].
  Future<Duration?> verbleibend(Future<void> abbruch);

  /// Verlängert die Sitzung.
  Future<void> beruehren(Future<void> abbruch);

  /// Ob der Haken „Anmeldung aufrechterhalten“ gesetzt ist; wird bei jedem
  /// Schritt neu gelesen, damit ein Umschalten beim nächsten Schritt gilt.
  bool get aufrechterhalten;

  /// Meldet einen Fehler, der den Wächter nicht beendet (Moodle nicht erreichbar):
  /// ins Protokoll, nur mit dem Typ, nie mit dem Text (E11).
  void fehlerMelden(Object fehler);

  /// Fragt die Lehrkraft vor dem Ablauf (ohne Haken). Wahr: „Weiterarbeiten“.
  /// [abbruch] erfüllt sich, wenn die Frage gegenstandslos ist (Ablauf, Ende
  /// des Wächters); der Dialog schließt sich dann.
  Future<bool> warnen(Duration verbleibend, Future<void> abbruch);
}

class SitzungsWaechter {
  SitzungsWaechter(this.quelle, {TimerFabrik? timer}) : _timerFabrik = timer ?? Timer.new;

  final SitzungsQuelle quelle;
  final TimerFabrik _timerFabrik;

  /// So früh vor dem Ablauf wird verlängert oder gewarnt. Bei einer Sitzung, die
  /// weniger als das Doppelte dauert, ihre halbe Dauer: sonst warnte der Wächter
  /// gleich nach der Anmeldung und verlängerte im Dauertakt.
  static const vorlauf = Duration(minutes: 10);

  /// So lange wartet der Wächter nach einem Fehler, der nichts über den Ablauf
  /// sagt, bevor er es wieder versucht.
  static const nachFehler = Duration(minutes: 1);

  /// So lange ruht der Wächter nach dem Verlängern, bevor er wieder fragt:
  /// Setzt Moodle die Restzeit nicht herauf (die Sitzung ist kürzer als der
  /// Vorlauf, oder der Dienst tut nichts), liefe er sonst im Dauerlauf.
  static const nachVerlaengern = Duration(minutes: 1);

  int _generation = 0;
  bool _laeuft = false;
  bool get laeuft => _laeuft;
  Timer? _timer;
  Completer<void>? _wartend;
  Completer<void>? _warnEnde;
  /// Der Abbruch der laufenden Anfrage an Moodle; [stoppen] erfüllt ihn. Je
  /// Anfrage ein eigener: Einer für den ganzen Lauf sammelte die Zuhörer aller
  /// Anfragen, bis der Lauf endet (ist Moodle nicht erreichbar, einen je
  /// Minute).
  Completer<void>? _anfrage;

  void starten() {
    stoppen();
    _laeuft = true;
    unawaited(_lauf(_generation));
  }

  void stoppen() {
    _generation++;
    _laeuft = false;
    final anfrage = _anfrage;
    _anfrage = null;
    if (anfrage != null && !anfrage.isCompleted) anfrage.complete();
    _timer?.cancel();
    _timer = null;
    final w = _wartend;
    _wartend = null;
    if (w != null && !w.isCompleted) w.complete();
    final e = _warnEnde;
    _warnEnde = null;
    if (e != null && !e.isCompleted) e.complete();
  }

  Future<void> _warten(Duration d) {
    final c = Completer<void>();
    _wartend = c;
    _timer = _timerFabrik(d, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future;
  }

  /// Eine Anfrage an Moodle mit eigenem Abbruch ([_anfrage]).
  Future<T> _anfragen<T>(Future<T> Function(Future<void> abbruch) f) async {
    final c = _anfrage = Completer<void>();
    try {
      return await f(c.future);
    } finally {
      if (identical(_anfrage, c)) _anfrage = null;
    }
  }

  Future<void> _lauf(int gen) async {
    Duration? voll;
    while (gen == _generation) {
      final Duration? rest;
      try {
        rest = await _anfragen(quelle.verbleibend);
      } catch (e) {
        if (gen != _generation) return;
        quelle.fehlerMelden(e);
        await _warten(nachFehler);
        continue;
      }
      if (gen != _generation) return;
      if (rest == null) {
        _laeuft = false;
        return;
      }
      if (voll == null || rest > voll) voll = rest;
      final halbe = Duration(microseconds: voll.inMicroseconds ~/ 2);
      final schwelle = halbe < vorlauf ? halbe : vorlauf;
      if (rest > schwelle) {
        await _warten(rest - schwelle);
        continue;
      }
      try {
        if (quelle.aufrechterhalten) {
          await _anfragen(quelle.beruehren);
          if (gen != _generation) return;
          await _warten(nachVerlaengern);
        } else {
          final antwort = await _warnen(rest);
          if (gen != _generation) return;
          if (antwort == false) {
            // Nicht verlängert: bis zum Ablauf warten und dann fragen, ob die
            // Sitzung noch gilt (Moodle verlängert sie auch bei jeder Seite).
            await _warten(rest);
          } else if (antwort == true) {
            await _anfragen(quelle.beruehren);
            if (gen != _generation) return;
            await _warten(nachVerlaengern);
          }
        }
      } catch (e) {
        if (gen != _generation) return;
        quelle.fehlerMelden(e);
        await _warten(nachFehler);
      }
    }
  }

  /// Die Antwort der Lehrkraft; null, wenn die Zeit vorbei oder der Wächter
  /// beendet ist, bevor sie geantwortet hat.
  Future<bool?> _warnen(Duration rest) async {
    final ende = Completer<void>();
    _warnEnde = ende;
    final timer = _timerFabrik(rest, () {
      if (!ende.isCompleted) ende.complete();
    });
    try {
      return await Future.any<bool?>([
        quelle.warnen(rest, ende.future),
        ende.future.then<bool?>((_) => null),
      ]);
    } finally {
      timer.cancel();
      if (!ende.isCompleted) ende.complete();
      _warnEnde = null;
    }
  }
}
