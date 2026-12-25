// Der Browser des Bildschirmfotos erreicht nur noch die App (E28): Er läuft
// mit einem Proxy, der keine Verbindung weiterleitet. Das Abfangen der
// Anfragen (cdp_adapter.dart, Fetch-Domäne) greift vor dem Proxy und
// beantwortet, was erlaubt ist; alles, was der Browser daran vorbei aufbauen
// will (Verbindungsvorbereitung, fremde Rahmen, WebSocket, Hintergrundverkehr),
// landet am Empfänger hier und wird abgewiesen.
//
// Den Port öffnet die App selbst, nur auf 127.0.0.1: So ist er sicher frei, und
// jeder Versuch lässt sich vermerken. Ins Protokoll kommt nur die Art und das
// Ziel (Rechner und Port, bei einer Anfrage ohne Tunnel zusätzlich der Pfad
// ohne Werte), nie ein Inhalt (A4).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../protokoll.dart';
import 'moodle_antwort.dart' show MoodleFehler;

class Netzsperre {
  Netzsperre._(this._server, this._protokoll, this.pruefRechner) {
    _server.listen(_annehmen, onError: (Object _) {});
  }

  /// So viele Versuche stehen einzeln im Protokoll; die übrigen nur gezählt,
  /// damit eine Seite, die ständig anklopft, das Protokoll nicht füllt.
  static const einzelneEintraege = 20;

  final ServerSocket _server;
  final Protokoll _protokoll;

  /// Der erfundene Rechnername der Startprüfung ([pruefen]).
  final String pruefRechner;

  final _gesehen = <String>{};
  final _ziele = StreamController<String>.broadcast();
  var _abgewiesen = 0;
  var _zu = false;

  /// Öffnet den Empfänger auf einem freien Port von 127.0.0.1.
  static Future<Netzsperre> oeffnen(Protokoll protokoll) async {
    final ServerSocket s;
    try {
      s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    } on SocketException {
      throw MoodleFehler(
        'Die App konnte den gesperrten Netzweg für den Browser nicht öffnen -- ohne ihn gibt es keine Bildschirmfotos.',
      );
    }
    final zufall = Random.secure().nextInt(1 << 32).toRadixString(16);
    return Netzsperre._(s, protokoll, 'moocp-pruefung-$zufall.invalid');
  }

  int get port => _server.port;

  /// Die Adresse für `--proxy-server`.
  String get proxyAdresse => 'http://127.0.0.1:$port';

  /// Wie viele Verbindungen der Browser hier versucht hat und abgewiesen wurden
  /// (ohne die Startprüfung).
  int get abgewiesen => _abgewiesen;

  /// Erlaubt dem Browser einen Tunnel zu [ziel] (`rechner:port`, klein
  /// geschrieben): Die App verbindet sich selbst mit dem Rechner und reicht die
  /// Bytes durch, ohne sie zu lesen (die Verschlüsselung geht bis zum Browser).
  /// Das ist der einzige Weg ins Netz (MathJax, browserliste.dart); jeder
  /// Tunnel steht im Protokoll.
  void erlauben(String ziel) => _erlaubt.add(ziel.toLowerCase());

  final _erlaubt = <String>{};
  var _tunnel = 0;

  final _sockets = <Socket>{};

  void _annehmen(Socket c) {
    _sockets.add(c);
    unawaited(c.done.then((_) => _sockets.remove(c), onError: (Object _) => _sockets.remove(c)));
    var kopf = '';
    var fertig = false;
    late final StreamSubscription<List<int>> abo;
    late final Timer frist;

    Future<void> entscheiden() async {
      if (fertig) return;
      fertig = true;
      frist.cancel();
      final zeile = kopf.split('\n').first.trim().split(' ');
      final ziel = zeile.length >= 2 && zeile[0] == 'CONNECT' ? zeile[1].toLowerCase() : null;
      if (ziel != null && _erlaubt.contains(ziel)) {
        await _tunneln(c, abo, ziel);
      } else {
        _melden(kopf);
        try {
          c.add(utf8.encode('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'));
        } catch (_) {
          // Der Browser hat schon aufgelegt.
        }
        c.destroy();
      }
    }

    // Eine Anfrage endet mit der Leerzeile nach den Kopfzeilen; ein Browser,
    // der nichts sendet, wird nach kurzer Zeit abgewiesen.
    frist = Timer(const Duration(milliseconds: 500), entscheiden);
    abo = c.listen(
      (daten) {
        if (fertig) return;
        if (kopf.length < 8192) kopf += latin1.decode(daten, allowInvalid: true);
        if (kopf.contains('\r\n\r\n') || kopf.contains('\n\n') || kopf.length >= 8192) {
          unawaited(entscheiden());
        }
      },
      onError: (Object _) => unawaited(entscheiden()),
      onDone: () => unawaited(entscheiden()),
      cancelOnError: true,
    );
  }

  /// Verbindet den Browser [c] mit [ziel] und reicht die Bytes durch.
  Future<void> _tunneln(Socket c, StreamSubscription<List<int>> abo, String ziel) async {
    abo.pause();
    final i = ziel.lastIndexOf(':');
    final port = int.tryParse(ziel.substring(i + 1));
    final Socket gegenseite;
    try {
      gegenseite = await Socket.connect(ziel.substring(0, i), port!, timeout: const Duration(seconds: 15));
    } catch (_) {
      if (!_zu) c.add(utf8.encode('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'));
      c.destroy();
      return;
    }
    if (_zu) {
      // Der Browser ist inzwischen weg.
      gegenseite.destroy();
      c.destroy();
      return;
    }
    _sockets.add(gegenseite);
    unawaited(gegenseite.done.then((_) => _sockets.remove(gegenseite), onError: (Object _) => _sockets.remove(gegenseite)));
    if (_tunnel++ < einzelneEintraege) {
      _protokoll.eintrag(Art.moodle, 'Browser direkt: Tunnel zu $ziel durch die App (MathJax)');
    }
    c.add(utf8.encode('HTTP/1.1 200 Connection established\r\n\r\n'));
    abo
      ..onData(gegenseite.add)
      ..onError((Object _) => gegenseite.destroy())
      ..onDone(() => unawaited(gegenseite.close()))
      ..resume();
    gegenseite.listen(
      c.add,
      onError: (Object _) => c.destroy(),
      onDone: () => unawaited(c.close()),
      cancelOnError: true,
    );
  }

  /// Vermerkt einen Versuch nach der ersten Zeile [kopf] der Anfrage.
  void _melden(String kopf) {
    final zeile = kopf.split('\n').first.trim().split(' ');
    var art = 'unbekannt';
    var ziel = '';
    var rechner = '';
    if (zeile.length >= 2) {
      art = zeile[0].length > 12 ? 'unbekannt' : zeile[0];
      if (art == 'CONNECT') {
        ziel = zeile[1];
        rechner = ziel.split(':').first;
      } else {
        final u = Uri.tryParse(zeile[1]);
        if (u != null && u.host.isNotEmpty) {
          rechner = u.host;
          ziel = '${u.host}${u.hasPort ? ':${u.port}' : ''}${u.path}';
        }
      }
    }
    rechner = rechner.toLowerCase();
    _gesehen.add(rechner);
    if (!_ziele.isClosed) _ziele.add(rechner);
    if (rechner == pruefRechner) return;
    _abgewiesen++;
    if (_abgewiesen <= einzelneEintraege) {
      _protokoll.eintrag(Art.gesperrt, 'Browser: Verbindung am Abfangen vorbei abgewiesen: $art $ziel');
    }
  }

  /// Ob der Browser seine Anfragen wirklich über diesen Empfänger schickt: Er
  /// soll [pruefRechner] anfragen (ein erfundener Name, den es nirgends gibt);
  /// kommt die Anfrage hier an, ist der Proxy wirksam. Eine Richtlinie der
  /// Verwaltung (etwa `ProxySettings`) kann die Schalter überstimmen; dann
  /// kommt nichts an, und die Aufnahme bricht ab (fail closed).
  Future<void> pruefen(Future<void> Function(String adresse) anfragen, {required Duration grenze}) async {
    final da = _gesehen.contains(pruefRechner)
        ? Future<String>.value(pruefRechner)
        : _ziele.stream.firstWhere((r) => r == pruefRechner);
    await anfragen('http://$pruefRechner/');
    try {
      await da.timeout(grenze);
    } on TimeoutException {
      throw MoodleFehler(
        'Der Browser schickt seine Netzanfragen nicht über den gesperrten Weg der App (vermutlich überstimmt eine '
        'Richtlinie der Verwaltung des Rechners die Proxy-Einstellung). Ohne ihn gibt es kein Bildschirmfoto; '
        'es wurde nichts von Moodle geladen.',
      );
    } on StateError {
      throw MoodleFehler('Die Prüfung des gesperrten Netzwegs wurde abgebrochen.');
    }
  }

  /// Schließt den Empfänger; mit einem Eintrag, wie viele Versuche es gab.
  Future<void> schliessen() async {
    if (_zu) return;
    _zu = true;
    if (_abgewiesen > einzelneEintraege) {
      _protokoll.eintrag(
        Art.gesperrt,
        'Browser: insgesamt $_abgewiesen Verbindungen am Abfangen vorbei abgewiesen.',
      );
    }
    for (final x in [..._sockets]) {
      x.destroy();
    }
    await _ziele.close();
    await _server.close();
  }
}
