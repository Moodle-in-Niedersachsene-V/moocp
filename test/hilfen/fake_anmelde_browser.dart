// Ein nachgebauter Anmelde-Browser für Tests der SSO-Anmeldung (E41): Er
// startet nichts, die Tests spielen darin ab, was die Lehrkraft tut.
import 'dart:async';

import 'package:moocp/moodle/anmelde_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart' show MoodleFehler;

class FakeAnmeldeBrowser implements AnmeldeBrowser {
  FakeAnmeldeBrowser(this.adresse, this._cookies);

  final Uri adresse;
  final Map<String, String> _cookies;
  final _nav = StreamController<Uri>();
  final _zu = Completer<void>();
  final _anforderungen = StreamController<({String seite, String ziel})>();
  bool geschlossen = false;
  final List<Uri> cookieAbfragen = [];

  /// Die Lehrkraft navigiert (oder ein Anbieter leitet weiter).
  void navigiere(String adresse) => _nav.add(Uri.parse(adresse));

  /// Die Lehrkraft schließt das Fenster.
  void lehrkraftSchliesst() {
    if (!_zu.isCompleted) _zu.complete();
  }

  /// Eine Seite fordert eine Navigation an (Klick auf einen Knopf).
  void fordereAn(String seite, String ziel) => _anforderungen.add((seite: seite, ziel: ziel));

  @override
  Stream<Uri> get navigationen => _nav.stream;

  @override
  Stream<({String seite, String ziel})> get anforderungen => _anforderungen.stream;

  @override
  Future<void> get geschlossenVonLehrkraft => _zu.future;

  @override
  Future<Map<String, String>> cookies(Uri instanz) async {
    cookieAbfragen.add(instanz);
    return Map.of(_cookies);
  }

  /// Antwortet für die Seite auf die Ausfüllhilfe; ohne Vorgabe kein Formular.
  Future<Object?> Function(String js)? seite;

  @override
  Future<Object?> auswerten(String js) async => seite?.call(js) ?? '';

  @override
  Future<void> schliessen() async {
    geschlossen = true;
    if (!_nav.isClosed) await _nav.close();
  }
}

class FakeAnmeldeStarter implements AnmeldeBrowserStarter {
  FakeAnmeldeStarter({this.cookies = const {}, this.fehler, this.skript});

  final Map<String, String> cookies;
  final MoodleFehler? fehler;

  /// Läuft nach dem Öffnen: spielt ab, was die Lehrkraft tut.
  final FutureOr<void> Function(FakeAnmeldeBrowser b)? skript;
  final List<FakeAnmeldeBrowser> geoeffnet = [];

  @override
  Future<AnmeldeBrowser> oeffnen(Uri adresse) async {
    if (fehler != null) throw fehler!;
    final b = FakeAnmeldeBrowser(adresse, cookies);
    geoeffnet.add(b);
    if (skript != null) {
      scheduleMicrotask(() => skript!(b));
    }
    return b;
  }
}
