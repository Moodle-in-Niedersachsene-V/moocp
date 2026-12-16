// Zeitgrenzen für Aufrufe und Aktionen von Plugins (Schnittstelle v2, E42, #436).
//
// Jedes Werkzeug (`_meta["moocp/zeitgrenze"]` in `tools/list`) und jede Aktion
// (`zeitgrenze` in `plugin.json`) hat eine Zeitgrenze in Sekunden: ohne Angabe
// 5 Minuten (300 s), höchstens 60 Minuten (3600 s; größere Werte gelten als
// 3600). Die Zeit, in der eine Freigabe, eine Datenschutzwarnung oder ein
// Dialog des Plugins auf die Lehrkraft wartet, zählt nicht mit ([AufrufUhr]).
// Nach Ablauf bricht moocp den Aufruf ab (`notifications/cancelled`), Token und
// erteilte Freigabekennungen verfallen, und die KI bekommt einen festen Fehler.

import 'dart:async';

import 'beschreibung.dart' show PluginFehler, aktionZeitgrenzeHoechstens, aktionZeitgrenzeVorgabe;

/// Schlüssel in `_meta` eines Eintrags aus `tools/list` für die Zeitgrenze
/// eines Werkzeugs in Sekunden (Schnittstelle v2, E42).
const metaZeitgrenze = 'moocp/zeitgrenze';

/// Vorgabe für die Zeitgrenze eines Werkzeugs oder einer Aktion (5 Minuten).
const zeitgrenzeVorgabe = Duration(seconds: aktionZeitgrenzeVorgabe);

/// Obergrenze für die Zeitgrenze eines Werkzeugs oder einer Aktion (60 Minuten).
const zeitgrenzeHoechstens = Duration(seconds: aktionZeitgrenzeHoechstens);

/// Erzeugt einen einmaligen Timer; in Tests durch `FakeZeit.fabrik` ersetzbar.
typedef Zeitgeber = Timer Function(Duration dauer, void Function() ausloesen);

/// Liest die wirksame Zeitgrenze eines Werkzeugs aus seinem `_meta`-Objekt in
/// `tools/list`: ohne Angabe 5 Minuten, Werte über 3600 s gelten als 3600 s.
/// Ungültige Angaben (keine ganze Zahl oder < 1) werfen [PluginFehler] ohne
/// Inhalt aus dem Plugin (E11).
Duration werkzeugZeitgrenzeAusMeta(Map<String, dynamic>? meta) {
  if (meta == null || !meta.containsKey(metaZeitgrenze)) return zeitgrenzeVorgabe;
  final wert = meta[metaZeitgrenze];
  if (wert == null) return zeitgrenzeVorgabe;
  if (wert is! int || wert < 1) {
    throw const PluginFehler(
      'Das Feld „$metaZeitgrenze“ eines Werkzeugs muss eine ganze Zahl ab 1 (in Sekunden) sein.',
    );
  }
  final sekunden = wert > aktionZeitgrenzeHoechstens ? aktionZeitgrenzeHoechstens : wert;
  return Duration(seconds: sekunden);
}

/// Eine Frist als lesbarer Text: „5 Minuten“, „einer Minute“, „45 Sekunden“.
String zeitgrenzeFristText(Duration d) => d.inSeconds % 60 == 0 && d.inMinutes > 0
    ? (d.inMinutes == 1 ? 'einer Minute' : '${d.inMinutes} Minuten')
    : (d.inSeconds == 1 ? 'einer Sekunde' : '${d.inSeconds} Sekunden');

/// Fester Fehlertext an die KI, wenn die Zeitgrenze eines Werkzeugs oder einer
/// KI-Aktion abgelaufen ist (ohne Text des Plugins).
String zeitgrenzeAbgelaufenText(String plugin, String werkzeug, Duration grenze) =>
    'Zeitgrenze überschritten: Das Werkzeug „$werkzeug“ (Plugin „$plugin“) hat nicht binnen '
    '${zeitgrenzeFristText(grenze)} geantwortet und wurde abgebrochen. Das Token und offene '
    'Freigaben des Aufrufs sind verfallen; ob ein Schreibvorgang davor schon gesendet wurde, ist offen.';

/// Fester Fehlertext für die Lehrkraft, wenn die Zeitgrenze einer direkt
/// ausgelösten Aktion abgelaufen ist.
String aktionZeitgrenzeAbgelaufenText(String plugin, String aktion, Duration grenze) =>
    'Zeitgrenze überschritten: Die Aktion „$aktion“ (Plugin „$plugin“) hat nicht binnen '
    '${zeitgrenzeFristText(grenze)} geantwortet und wurde abgebrochen.';

/// Eine pausierbare Uhr für die Zeitgrenze eines Plugin-Aufrufs oder einer
/// Aktion: Während ein Dialog, eine Freigabe oder eine Datenschutzwarnung auf
/// die Lehrkraft wartet ([anhalten] / [fortsetzen] bzw. [waehrendPause]), läuft
/// die Zeit nicht weiter.
class AufrufUhr {
  AufrufUhr({
    required Duration frist,
    required this.beiAblauf,
    DateTime Function()? jetzt,
    Zeitgeber? timer,
  }) : _rest = frist,
       _jetzt = jetzt ?? DateTime.now,
       _zeitgeber = timer ?? Timer.new {
    _starten();
  }

  final void Function() beiAblauf;
  final DateTime Function() _jetzt;
  final Zeitgeber _zeitgeber;

  Duration _rest;
  DateTime? _gestartetUm;
  Timer? _timer;
  int _pausen = 0;
  bool _beendet = false;
  bool _abgelaufen = false;

  /// Ob die Zeitgrenze abgelaufen ist.
  bool get abgelaufen => _abgelaufen;

  /// Ob die Uhr gerade angehalten ist (Wartezeit auf die Lehrkraft).
  bool get pausiert => _pausen > 0 && !_beendet;

  /// Die verbleibende Zeit bis zum Ablauf.
  Duration get restzeit {
    if (_beendet) return _abgelaufen ? Duration.zero : _rest;
    final start = _gestartetUm;
    if (start == null) return _rest;
    final vergangen = _jetzt().difference(start);
    if (vergangen <= Duration.zero) return _rest;
    final uebrig = _rest - vergangen;
    return uebrig <= Duration.zero ? Duration.zero : uebrig;
  }

  /// Hält die Uhr an, solange auf die Lehrkraft gewartet wird. Mehrfaches
  /// Aufrufen ist verschachtelbar.
  void anhalten() {
    if (_beendet) return;
    _pausen++;
    if (_pausen == 1) {
      _timer?.cancel();
      _timer = null;
      final start = _gestartetUm;
      if (start != null) {
        final vergangen = _jetzt().difference(start);
        if (vergangen > Duration.zero) {
          _rest = _rest > vergangen ? _rest - vergangen : Duration.zero;
        }
        _gestartetUm = null;
      }
    }
  }

  /// Setzt die Uhr nach einer Wartezeit fort.
  void fortsetzen() {
    if (_beendet || _pausen == 0) return;
    _pausen--;
    if (_pausen == 0) {
      if (_rest <= Duration.zero) {
        _ausloesen();
      } else {
        _starten();
      }
    }
  }

  /// Führt [f] aus, während die Uhr angehalten ist, und setzt sie danach
  /// zuverlässig fort.
  Future<T> waehrendPause<T>(Future<T> Function() f) async {
    anhalten();
    try {
      return await f();
    } finally {
      fortsetzen();
    }
  }

  /// Stoppt die Uhr dauerhaft (Aufruf beendet oder vom Client abgebrochen).
  void stoppen() {
    if (_beendet) return;
    _beendet = true;
    _timer?.cancel();
    _timer = null;
    _gestartetUm = null;
  }

  void _starten() {
    if (_beendet) return;
    if (_rest <= Duration.zero) {
      _ausloesen();
      return;
    }
    _gestartetUm = _jetzt();
    _timer = _zeitgeber(_rest, _ausloesen);
  }

  void _ausloesen() {
    if (_beendet) return;
    _beendet = true;
    _abgelaufen = true;
    _timer?.cancel();
    _timer = null;
    _gestartetUm = null;
    beiAblauf();
  }
}
