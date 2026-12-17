// Der Wächter einer SSO-Sitzung (E41): wann er Moodles Restzeit fragt, wann er
// die Sitzung verlängert und wann er die Lehrkraft warnt. Ohne Netz, mit einer
// Uhr zum Vorstellen; das Zusammenspiel mit Moodle prüft sso_sitzung_test.dart.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/sitzungs_waechter.dart';

import 'hilfen/fake_zeit.dart';

class FakeQuelle implements SitzungsQuelle {
  /// Moodles Sitzungsdauer; null = abgelaufen.
  Duration? rest = const Duration(hours: 8);
  Duration voll = const Duration(hours: 8);
  @override
  bool aufrechterhalten = true;
  int fragen = 0;
  int beruehrt = 0;
  final warnungen = <Duration>[];
  Completer<bool>? warnAntwort;
  Future<void>? warnAbbruch;
  Object? fehler;
  Object? beruehrenFehler;

  /// Die Abbrüche, die der Wächter seinen Anfragen mitgegeben hat.
  final abbrueche = <Future<void>>[];

  /// Solange gesetzt, antwortet [verbleibend] erst mit ihm.
  Completer<Duration?>? verbleibendHalten;

  /// Die Typen der Fehler, die der Wächter gemeldet hat.
  final gemeldet = <String>[];

  @override
  void fehlerMelden(Object e) => gemeldet.add('${e.runtimeType}');

  /// Ob das Verlängern die Restzeit wirklich auf voll setzt.
  bool beruehrenVerlaengert = true;

  /// Die Zeit, die seit dem letzten Stand vergangen ist, zieht der Test ab.
  void vergehen(Duration d) {
    if (rest != null) rest = rest! - d;
  }

  @override
  Future<Duration?> verbleibend(Future<void> abbruch) async {
    fragen++;
    abbrueche.add(abbruch);
    final halten = verbleibendHalten;
    if (halten != null) return halten.future;
    if (fehler != null) throw fehler!;
    final r = rest;
    return r == null || r <= Duration.zero ? null : r;
  }

  @override
  Future<void> beruehren(Future<void> abbruch) async {
    beruehrt++;
    abbrueche.add(abbruch);
    if (beruehrenFehler != null) throw beruehrenFehler!;
    if (beruehrenVerlaengert) rest = voll;
  }

  @override
  Future<bool> warnen(Duration verbleibend, Future<void> abbruch) {
    warnungen.add(verbleibend);
    warnAbbruch = abbruch;
    return (warnAntwort = Completer<bool>()).future;
  }
}

void main() {
  late FakeZeit zeit;
  late FakeQuelle quelle;
  late SitzungsWaechter waechter;

  setUp(() {
    zeit = FakeZeit();
    quelle = FakeQuelle();
    waechter = SitzungsWaechter(quelle, timer: zeit.fabrik);
  });

  tearDown(() => waechter.stoppen());

  /// Stellt die Zeit vor und lässt Moodles Uhr mitlaufen.
  Future<void> vor(Duration d) async {
    quelle.vergehen(d);
    await zeit.vor(d);
  }

  test('mit Haken: verlängert zehn Minuten vor Ablauf, nach der Restzeit getaktet', () async {
    waechter.starten();
    await zeit.vor(Duration.zero);
    expect(quelle.fragen, 1);
    expect(quelle.beruehrt, 0);
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 50));

    await vor(const Duration(hours: 7, minutes: 49));
    expect(quelle.beruehrt, 0, reason: 'vor dem Zeitpunkt nichts');
    await vor(const Duration(minutes: 1));
    expect(quelle.beruehrt, 1);
    // Nach dem Verlängern beginnt die Zählung neu, wieder bis zehn Minuten vorher.
    await vor(const Duration(minutes: 1));
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 49));
  });

  test('verlängert Moodle nicht wirklich, fragt er höchstens einmal je Minute, nie im Dauerlauf', () async {
    quelle.beruehrenVerlaengert = false;
    quelle.voll = quelle.rest = const Duration(minutes: 9);
    waechter.starten();
    await zeit.vor(Duration.zero);
    await vor(const Duration(minutes: 5));
    await vor(const Duration(minutes: 5));
    expect(quelle.beruehrt, lessThanOrEqualTo(11));
    expect(quelle.fragen, lessThanOrEqualTo(25));
  });

  test('bei kurzer Sitzungsdauer rechnet er mit der Hälfte statt mit zehn Minuten, und nie dauernd', () async {
    quelle.voll = quelle.rest = const Duration(minutes: 8);
    waechter.starten();
    await zeit.vor(Duration.zero);
    expect(quelle.beruehrt, 0);
    expect(zeit.gestellt.last, const Duration(minutes: 4));
    await vor(const Duration(minutes: 4));
    expect(quelle.beruehrt, 1);
    expect(zeit.gestellt.last, const Duration(minutes: 1), reason: 'erst eine Minute Pause nach dem Verlängern');
  });

  test('ohne Haken: nie verlängern; warnt zehn Minuten vor Ablauf', () async {
    quelle.aufrechterhalten = false;
    waechter.starten();
    await zeit.vor(Duration.zero);
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 50));
    await vor(const Duration(hours: 7, minutes: 50));
    expect(quelle.warnungen, [const Duration(minutes: 10)]);
    expect(quelle.beruehrt, 0);
  });

  test('„Weiterarbeiten“ verlängert die Sitzung und der Wächter zählt neu', () async {
    quelle.aufrechterhalten = false;
    waechter.starten();
    await zeit.vor(Duration.zero);
    await vor(const Duration(hours: 7, minutes: 50));
    quelle.warnAntwort!.complete(true);
    await zeit.vor(Duration.zero);
    expect(quelle.beruehrt, 1);
    await vor(const Duration(minutes: 1));
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 49));
  });

  test('„Später“ verlängert nichts; danach fragt er Moodle, ob die Sitzung noch gilt', () async {
    quelle.aufrechterhalten = false;
    waechter.starten();
    await zeit.vor(Duration.zero);
    await vor(const Duration(hours: 7, minutes: 50));
    quelle.warnAntwort!.complete(false);
    await zeit.vor(Duration.zero);
    expect(quelle.beruehrt, 0);
    expect(zeit.gestellt.last, const Duration(minutes: 10), reason: 'bis zum Ablauf warten');
    final fragenVorher = quelle.fragen;
    await vor(const Duration(minutes: 10));
    expect(quelle.fragen, fragenVorher + 1);
  });

  test('die Warnung wird zurückgenommen, wenn die Sitzung unbeantwortet abläuft', () async {
    quelle.aufrechterhalten = false;
    waechter.starten();
    await zeit.vor(Duration.zero);
    await vor(const Duration(hours: 7, minutes: 50));
    var zu = false;
    unawaited(quelle.warnAbbruch!.then((_) => zu = true));
    await vor(const Duration(minutes: 10));
    expect(zu, isTrue);
  });

  test('hat die Sitzung zwischendurch Aktivität verlängert, warnt er nicht zu früh', () async {
    quelle.aufrechterhalten = false;
    waechter.starten();
    await zeit.vor(Duration.zero);
    // Eine Seite in Moodle hat inzwischen verlängert: Moodles Uhr steht wieder
    // auf voll, obwohl die Zeit vergangen ist.
    await zeit.vor(const Duration(hours: 7, minutes: 50));
    // Moodles Uhr zeigt noch viel Rest: nur wieder warten, keine Warnung.
    expect(quelle.warnungen, isEmpty);
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 50));
  });

  test('abgelaufen: der Wächter hört auf', () async {
    waechter.starten();
    await zeit.vor(Duration.zero);
    quelle.rest = null;
    await vor(const Duration(hours: 7, minutes: 50));
    expect(quelle.beruehrt, 0);
    final gestellt = zeit.gestellt.length;
    await vor(const Duration(hours: 5));
    expect(zeit.gestellt.length, gestellt, reason: 'kein weiterer Timer');
    expect(waechter.laeuft, isFalse);
  });

  test('stoppen hebt alle Timer auf und fragt nichts mehr', () async {
    waechter.starten();
    await zeit.vor(Duration.zero);
    waechter.stoppen();
    expect(zeit.timer, isEmpty);
    await vor(const Duration(hours: 9));
    expect(quelle.beruehrt, 0);
    expect(quelle.fragen, 1);
  });

  test('stoppen bricht die laufende Anfrage ab; jede Anfrage hat ihren eigenen Abbruch', () async {
    Future<bool> erfuellt(Future<void> f) async {
      var ja = false;
      unawaited(f.then((_) => ja = true));
      await Future<void>.delayed(Duration.zero);
      return ja;
    }

    waechter.starten();
    await vor(const Duration(hours: 7, minutes: 50));
    expect(quelle.beruehrt, 1);
    expect(quelle.abbrueche.toSet(), hasLength(quelle.abbrueche.length), reason: 'je Anfrage ein eigener Abbruch');
    for (final a in quelle.abbrueche) {
      expect(await erfuellt(a), isFalse);
    }
    // Eine Minute nach dem Verlängern fragt er wieder; die Antwort bleibt aus.
    quelle.verbleibendHalten = Completer<Duration?>();
    final bisher = quelle.fragen;
    await vor(const Duration(minutes: 1));
    expect(quelle.fragen, bisher + 1);
    final laufend = quelle.abbrueche.last;
    expect(await erfuellt(laufend), isFalse);
    waechter.stoppen();
    expect(await erfuellt(laufend), isTrue);
  });

  test('ein Netzfehler beendet den Wächter nicht: er versucht es nach einer Minute wieder', () async {
    quelle.fehler = StateError('Netz');
    waechter.starten();
    await zeit.vor(Duration.zero);
    expect(zeit.gestellt.last, const Duration(minutes: 1));
    expect(quelle.gemeldet, ['StateError'], reason: 'nur der Typ, nie der Text (E11)');
    quelle.fehler = null;
    await vor(const Duration(minutes: 1));
    expect(zeit.gestellt.last, const Duration(hours: 7, minutes: 49), reason: 'eine Minute der Sitzung ist vergangen');
  });

  test('ein Fehler beim Verlängern wird mit Typ gemeldet, der Wächter läuft weiter', () async {
    quelle.aufrechterhalten = true;
    quelle.beruehrenFehler = StateError('Netz');
    waechter.starten();
    await zeit.vor(Duration.zero);
    await vor(const Duration(hours: 7, minutes: 50));
    await FakeZeit.bis(() => quelle.gemeldet.isNotEmpty);
    expect(quelle.gemeldet, ['StateError']);
  });
}
