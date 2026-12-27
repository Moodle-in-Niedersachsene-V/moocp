// Ein nachgebauter Adapter und der Prozess dazu (browser_adapter.dart): kein
// Browser, kein Protokoll. Die Tests geben vor, was er kann und woran er
// scheitert, und lesen mit, worum er gebeten wurde.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:moocp/moodle/browser_adapter.dart';
import 'package:moocp/moodle/browser_entscheidung.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart' show MoodleFehler;
import 'package:moocp/moodle/netzsperre.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/browser_start.dart';
import 'package:path/path.dart' as p;

final fakeWahl = BrowserWahl(BrowserArt.chrome, '/fake/browser', name: 'Fake');

class FakeBrowserStarter implements BrowserStarter {
  FakeProzessOhneKanal? prozess;
  List<String> schalter = const [];

  @override
  Future<Directory> profilAnlegen(String arbeitsordner) =>
      Directory(p.join(arbeitsordner, '.browser-fake')).create();

  @override
  Future<BrowserProzess> starten(String programm, List<String> argumente, Directory profil) async {
    schalter = argumente;
    return prozess = FakeProzessOhneKanal();
  }
}

class FakeProzessOhneKanal implements BrowserProzess {
  final _ende = Completer<int>();
  var beendet_ = false;

  @override
  int get pid => 4242;
  @override
  Stream<List<int>> get eingang => const Stream.empty();
  @override
  void senden(List<int> bytes) {}
  @override
  Future<int> get beendet => _ende.future;
  @override
  Future<void> beenden() async {
    beendet_ = true;
    vonSelbstBeenden();
  }

  /// Der Browser geht auf Bitte des Adapters zu, wie ein echter.
  void vonSelbstBeenden() {
    if (!_ende.isCompleted) _ende.complete(0);
  }
}

class FakeAdapter implements BrowserAdapter {
  FakeAdapter({
    this.faehigkeiten = const BrowserFaehigkeiten(
      druckEmulation: true,
      anfrageRumpf: true,
      cookieZugriff: true,
      abgeschotteteRahmen: true,
    ),
    this.kanalFehler,
    this.endetBeimLaden = false,
    this.haengtBeimLaden = false,
    this.antwortenScheitern = false,
    this.anfragen = const [],
    this.cookieListe = const [],
    this.navigationBeimOeffnen,
    List<String> messungen = const [],
  }) : _messungen = [...messungen];

  @override
  final BrowserFaehigkeiten faehigkeiten;

  /// So scheitert der Aufbau des Steuerkanals.
  final String? kanalFehler;

  /// Der Browser geht zu, während die Seite lädt.
  final bool endetBeimLaden;

  /// Die Seite wird nie fertig; erst das Ende des Prozesses beendet den Kanal.
  final bool haengtBeimLaden;

  /// Der Browser nimmt keine Antwort außer „sperren“ an.
  final bool antwortenScheitern;

  /// Was die Seite beim Laden anfragt, nach ihrem Dokument.
  final List<BrowserAnfrage> anfragen;
  final List<BrowserCookie> cookieListe;
  final String? navigationBeimOeffnen;

  /// Höhe der ganzen Seite, wie der Browser sie meldet.
  int seitenhoehe = 400;

  /// Die Antworten auf die Messung des Inhaltsbereichs der Reihe nach; ist die
  /// Liste leer, gilt immer dieselbe Lage.
  final List<String> _messungen;

  /// Worum der Adapter gebeten wurde, der Reihe nach.
  final log = <String>[];
  final antworten = <(String, BrowserEntscheidung)>[];
  final cookieAbfragen = <Uri>[];
  final verbindung = Completer<void>();
  BrowserProzess? _prozess;
  final _geladen = StreamController<void>.broadcast();
  final _navigationen = StreamController<Uri>();
  final seiteZu = Completer<void>();
  void Function(GehalteneAnfrage)? _abnehmer;

  /// Der Bau für [GesteuerterBrowser.starten]: Endet der Prozess, endet der
  /// Kanal.
  BrowserAdapterBau get bau => (prozess) {
    _prozess = prozess;
    unawaited(prozess.beendet.then((_) => _kanalZu()));
    return this;
  };

  void _kanalZu() {
    if (!verbindung.isCompleted) verbindung.complete();
  }

  @override
  Future<void> verbinden(String name, Duration grenze) async {
    log.add('verbinden');
    if (kanalFehler != null) throw MoodleFehler(kanalFehler!);
  }

  @override
  Future<void> get verbindungBeendet => verbindung.future;

  @override
  Future<void> netzAbriegeln(Netzsperre sperre, {required Duration grenze}) async {}

  @override
  Future<void> anfragenHalten(void Function(GehalteneAnfrage g) abnehmer) async {
    log.add('anfragenHalten');
    _abnehmer = abnehmer;
  }

  @override
  Future<void> fensterSetzen(int breite, int hoehe) async => log.add('fenster ${breite}x$hoehe');

  @override
  Future<void> vorJederSeite(String skript) async => log.add('vorJederSeite');

  void _anfragen(BrowserAnfrage a) => _abnehmer?.call(
    GehalteneAnfrage(a, (e) async {
      antworten.add((a.adresse, e));
      if (antwortenScheitern && e is! Sperren) throw MoodleFehler('Browser: Invalid InterceptionId.');
    }),
  );

  @override
  Future<void> navigieren(String adresse) async {
    log.add('navigieren $adresse');
    if (navigationBeimOeffnen != null) _navigationen.add(Uri.parse(navigationBeimOeffnen!));
    if (endetBeimLaden) {
      scheduleMicrotask(_kanalZu);
      return;
    }
    if (haengtBeimLaden) return;
    _anfragen(BrowserAnfrage(methode: 'GET', adresse: adresse, art: RessourcenArt.dokument));
    anfragen.forEach(_anfragen);
    Timer(const Duration(milliseconds: 20), () => _geladen.add(null));
  }

  @override
  Stream<void> get seiteGeladen => _geladen.stream;

  @override
  Future<Object?> auswerten(String js) async {
    if (verbindung.isCompleted) throw MoodleFehler('Browser: Verbindung beendet.');
    if (js.contains('__moocpFehler || []')) return '[]';
    if (js.contains('scrollHeight')) return '$seitenhoehe';
    if (js.contains('filter_mathjaxloader_equation')) return '{"huellen":0,"gesetzt":0,"text":0}';
    if (_messungen.length > 1) return _messungen.removeAt(0);
    if (_messungen.length == 1) return _messungen.single;
    return '{"x":0,"y":0,"w":100,"h":50,"sperren":[]}';
  }

  @override
  Future<Uint8List> aufnehmen(Ausschnitt a) async {
    log.add('aufnehmen');
    return Uint8List.fromList([137, 80, 78, 71]);
  }

  @override
  Future<void> druckEmulieren() async => log.add('druckEmulieren');

  @override
  Future<void> navigationenVerfolgen() async => log.add('navigationenVerfolgen');

  @override
  Stream<({String seite, String ziel})> get anforderungen => const Stream.empty();

  @override
  Stream<Uri> get navigationen => _navigationen.stream;

  @override
  Future<void> get seiteGeschlossen => seiteZu.future;

  @override
  Future<List<BrowserCookie>> cookies(Uri adresse) async {
    cookieAbfragen.add(adresse);
    return cookieListe;
  }

  @override
  Future<void> beenden() async {
    log.add('beenden');
    if (_prozess case final FakeProzessOhneKanal prozess) prozess.vonSelbstBeenden();
    _kanalZu();
    unawaited(_navigationen.close());
  }
}
