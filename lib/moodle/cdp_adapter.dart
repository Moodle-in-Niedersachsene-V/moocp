// Edge, Chrome und Chromium über das DevTools-Protokoll auf der Pipe
// (cdp_pipe.dart, --remote-debugging-pipe), nie über einen Port: Ein Port auf
// 127.0.0.1 erreicht jedes Konto des Rechners (E6, E18, E28). Dies ist der eine
// Adapter der Bildschirmfotos und der SSO-Anmeldung (browser_adapter.dart).
//
// Anfragen werden auf der Ebene des Browsers angehalten (Fetch-Domäne ohne
// Sitzung), nicht der Seite: Einen abgeschotteten Rahmen (<iframe sandbox
// srcdoc>, so baut STACK seine Zeichnungen) führt der Browser als eigenes Ziel
// in eigenem Prozess, und dessen Anfragen gingen an der Fetch-Domäne der Seite
// vorbei direkt ins Netz (gemessen mit Edge 154). Kindziele anzuhängen fing
// davon nur die Module ab, nicht ein gewöhnliches <script src>.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../plattform/browser_start.dart';
import '../testschalter.dart';
import 'browser_adapter.dart';
import 'browser_entscheidung.dart';
import 'cdp_pipe.dart';
import '../zeit_takt.dart';
import 'moodle_antwort.dart' show MoodleFehler;
import 'netzsperre.dart';

/// Der Browser hat in der Anlaufgrenze nicht auf die Pipe geantwortet; bis
/// dahin ist nichts geschehen. Die Tests mit echtem Browser starten nur dann
/// neu (#557), nie nach einem anderen Fehler.
class BrowserAnlaufFrist extends MoodleFehler {
  BrowserAnlaufFrist(super.meldung);
}

class CdpAdapter implements BrowserAdapter {
  CdpAdapter(BrowserProzess prozess) : _pipe = CdpPipe(prozess.eingang, prozess.senden);

  final CdpPipe _pipe;
  late final CdpSitzung _seite;
  late final String _zielId;
  final _geladen = StreamController<void>.broadcast();
  final _navigationen = StreamController<Uri>();
  final _anforderungen = StreamController<({String seite, String ziel})>();
  var _seitenAdresse = '';
  final _zu = Completer<void>();
  final _abos = <StreamSubscription<Object?>>[];

  @override
  BrowserFaehigkeiten get faehigkeiten => const BrowserFaehigkeiten(
    druckEmulation: true,
    anfrageRumpf: true,
    cookieZugriff: true,
    abgeschotteteRahmen: true,
  );

  @override
  Future<void> get verbindungBeendet => _pipe.ende;

  @override
  Future<void> verbinden(String name, Duration grenze) async {
    try {
      await _pipe.senden('Browser.getVersion').timeout(grenze);
    } on TimeoutException {
      throw BrowserAnlaufFrist(
        '$name antwortet nicht auf die Pipe-Steuerung (--remote-debugging-pipe) -- vermutlich ist er zu alt '
        'oder eine Richtlinie verbietet die Fernsteuerung. Es wurde nichts von Moodle geladen; bitte den '
        'Browser aktualisieren.',
      );
    } on MoodleFehler {
      throw MoodleFehler(
        '$name hat die Pipe-Steuerung sofort geschlossen -- er startet nicht oder kennt '
        '--remote-debugging-pipe nicht. Es wurde nichts von Moodle geladen.',
      );
    }
    await _anhaengen(name, grenze);
    _abos.add(
      _seite.ereignisse.listen((e) {
        if (e['method'] == 'Page.loadEventFired') _geladen.add(null);
      }),
    );
    await _seite.senden('Page.enable');
  }

  /// Hängt sich an die Seite des Browsers an (Target.attachToTarget, flatten):
  /// Befehle an die Seite laufen über dieselbe Pipe, mit der Nummer der Sitzung.
  /// Die Seite kommt beim Start mit about:blank, aber nicht im selben Augenblick.
  Future<void> _anhaengen(String name, Duration grenze) async {
    final bis = DateTime.now().add(grenze);
    var schritt = 0;
    while (true) {
      final r = await _pipe.senden('Target.getTargets');
      final seite = ((r['targetInfos'] as List?) ?? const [])
          .cast<Map>()
          .where((t) => t['type'] == 'page')
          .firstOrNull;
      if (seite != null) {
        final a = await _pipe.senden('Target.attachToTarget', {
          'targetId': seite['targetId'],
          'flatten': true,
        });
        _zielId = '${seite['targetId']}';
        _seite = _pipe.sitzung('${a['sessionId']}');
        return;
      }
      if (DateTime.now().isAfter(bis)) {
        throw MoodleFehler('$name zeigt keine Seite.');
      }
      await Future<void>.delayed(
        naechsterTakt(schritt++, const Duration(milliseconds: 100), stufen: lokalSchnellStufen),
      );
    }
  }

  /// Entfernt WebRTC aus jedem Dokument der Seite und ihrer Rahmen, auch der
  /// abgeschotteten in eigenem Prozess (sie hängen sich als eigenes Ziel an und
  /// laufen erst weiter, wenn das Skript dort steht). Chrome schickt STUN trotz
  /// `--force-webrtc-ip-handling-policy` am Proxy vorbei (gemessen). In Workern
  /// gibt es RTCPeerConnection nicht. Danach prüft [sperre], dass der Proxy
  /// wirkt.
  @override
  Future<void> netzAbriegeln(Netzsperre sperre, {required Duration grenze}) async {
    _abos.add(
      _pipe.alleEreignisse.listen((e) {
        if (e['method'] != 'Target.attachedToTarget') return;
        // Ohne Sitzung kommt das Ziel vom Browser selbst (ein neues Fenster),
        // mit Sitzung von der Seite oder einem Rahmen (Rahmen, Worker).
        final f = e['sessionId'] == null ? _fenster(e['params'] as Map?) : _ziel(e['params'] as Map?);
        _offen.add(f);
        unawaited(f.whenComplete(() => _offen.remove(f)));
      }),
    );
    await _seite.senden('Page.addScriptToEvaluateOnNewDocument', {'source': _webrtcEntfernen});
    await _seite.senden('Target.setAutoAttach', _autoAnhaengen);
    // Ein Popup ist kein Unterziel der Seite: Eine Richtlinie (Popups erlaubt)
    // lässt ein Skript der Seite eines ohne Eingabe öffnen, und es liefe ohne
    // das Skript oben (gemessen unter Windows und Linux). Darum auch auf der
    // Ebene des Browsers anhängen; neue Fenster werden angehalten und
    // geschlossen ([_fenster]).
    await _pipe.senden('Target.setAutoAttach', _fensterAnhaengen);
    await sperre.pruefen(navigieren, grenze: grenze);
  }

  static const _fensterAnhaengen = {
    'autoAttach': true,
    'waitForDebuggerOnStart': true,
    'flatten': true,
    'filter': [
      {'type': 'page'},
      {'exclude': true},
    ],
  };

  static const _autoAnhaengen = {'autoAttach': true, 'waitForDebuggerOnStart': true, 'flatten': true};

  static const _webrtcEntfernen = '''
for (const n of ['RTCPeerConnection', 'webkitRTCPeerConnection']) {
  try {
    delete globalThis[n];
    Object.defineProperty(globalThis, n, {value: undefined, configurable: false, writable: false});
  } catch (e) {}
}
try {
  Object.defineProperty(globalThis, 'open', {value: () => null, configurable: false, writable: false});
} catch (e) {}''';

  /// Neue Fenster, die die App noch nicht kennt (Popups): angehalten, bevor sie
  /// etwas ausführen, und geschlossen, ohne weiterzulaufen. Die eigene Seite
  /// meldet sich beim Anhängen auf Browserebene ein zweites Mal; sie bleibt.
  /// Lässt sich ein Fenster nicht schließen, bricht die Aufnahme ab.
  Future<void> _fenster(Map? p) async {
    final info = p?['targetInfo'] as Map?;
    final id = info?['targetId'];
    if (info?['type'] != 'page' || id is! String || id == _zielId) return;
    try {
      await _pipe.senden('Target.closeTarget', {'targetId': id});
    } catch (_) {
      _netzLuecke = true;
    }
  }

  /// Ziele, die noch gesichert werden; vor jedem Zugriff auf die Seite fertig.
  final _offen = <Future<void>>{};

  /// Ein neues Ziel (Rahmen, Worker), das auf den Steuerkanal wartet: Skript
  /// einsetzen, seine eigenen Unterziele anhängen und es weiterlaufen lassen,
  /// auch wenn etwas davon scheitert.
  Future<void> _ziel(Map? p) async {
    final id = p?['sessionId'];
    if (id is! String) return;
    final s = _pipe.sitzung(id);
    final art = (p?['targetInfo'] as Map?)?['type'];
    var gesichert = true;
    try {
      if (art == 'iframe' || art == 'page') {
        try {
          await s.senden('Page.addScriptToEvaluateOnNewDocument', {'source': _webrtcEntfernen});
        } catch (_) {
          gesichert = false;
        }
      }
      try {
        await s.senden('Target.setAutoAttach', _autoAnhaengen);
      } catch (_) {
        // Ein Ziel ohne Unterziele (Worker) kennt den Befehl nicht.
      }
    } finally {
      if (!gesichert) {
        // Fail closed: Ein Rahmen ohne den Eingriff läuft nie weiter, und die
        // Aufnahme bricht ab.
        _netzLuecke = true;
      } else if (p?['waitingForDebugger'] == true) {
        try {
          await s.senden('Runtime.runIfWaitingForDebugger');
        } catch (_) {
          // Das Ziel ist schon weg.
        }
      }
    }
  }

  /// Ein Rahmen ließ sich nicht absichern: Navigieren, Auswerten und Aufnehmen
  /// scheitern ab da.
  var _netzLuecke = false;

  Future<void> _luecke() async {
    while (_offen.isNotEmpty) {
      await Future.wait(_offen.toList());
    }
    if (_netzLuecke) {
      throw MoodleFehler(
        'Ein Rahmen der Seite ließ sich nicht vom Netz abschneiden -- kein Bildschirmfoto. Es wurde nichts aufgenommen.',
      );
    }
  }

  @override
  Future<void> anfragenHalten(void Function(GehalteneAnfrage g) abnehmer) async {
    _abos.add(
      _pipe.ereignisse.listen((e) {
        if (e['method'] == 'Fetch.requestPaused') {
          abnehmer(_gehalten((e['params'] as Map?)?.cast<String, dynamic>() ?? const {}));
        }
      }),
    );
    await _pipe.senden('Fetch.enable', {
      'patterns': [
        {'urlPattern': '*', 'requestStage': 'Request'},
      ],
    });
  }

  /// Ein Ereignis `Fetch.requestPaused` als Anfrage, mit dem Weg zurück.
  GehalteneAnfrage _gehalten(Map<String, dynamic> e) {
    final id = e['requestId'];
    final req = (e['request'] as Map?)?.cast<String, dynamic>() ?? const {};
    final daten = req['postData'];
    return GehalteneAnfrage(
      BrowserAnfrage(
        methode: '${req['method']}',
        adresse: '${req['url']}',
        art: RessourcenArt.values.firstWhere(
          (a) => a.listenName == e['resourceType'],
          orElse: () => RessourcenArt.sonstiges,
        ),
        // Große oder binäre Inhalte lässt der Browser weg und sagt nur, dass es
        // welche gibt.
        rumpf: daten is String
            ? RumpfText(daten)
            : req['hasPostData'] == true
            ? const RumpfUnbekannt()
            : const KeinRumpf(),
      ),
      (entscheidung) => switch (entscheidung) {
        Durchlassen() => _pipe.senden('Fetch.continueRequest', {'requestId': id}),
        Sperren(:final gescheitert) => _pipe.senden('Fetch.failRequest', {
          'requestId': id,
          'errorReason': gescheitert ? 'Failed' : 'BlockedByClient',
        }),
        Beantworten(:final status, :final kopfzeilen, :final inhalt) => _pipe.senden('Fetch.fulfillRequest', {
          'requestId': id,
          'responseCode': status,
          'responseHeaders': [
            for (final (name, wert) in kopfzeilen) {'name': name, 'value': wert},
          ],
          'body': base64Encode(inhalt),
        }),
      },
    );
  }

  @override
  Future<void> fensterSetzen(int breite, int hoehe) {
    _fensterBreite = breite;
    _fensterHoehe = hoehe;
    return _seite.senden('Emulation.setDeviceMetricsOverride', {
      'width': breite,
      'height': hoehe,
      'deviceScaleFactor': 1,
      'mobile': false,
    });
  }

  /// Höhe des Fensters; liegt ein Ausschnitt ganz darin, braucht die Aufnahme
  /// keine Fläche über den Sichtbereich hinaus (die ändert bei manchen Themes
  /// das Layout, #34).
  int _fensterHoehe = 0, _fensterBreite = 0;

  @override
  Future<void> vorJederSeite(String skript) =>
      _seite.senden('Page.addScriptToEvaluateOnNewDocument', {'source': skript});

  @override
  Future<void> navigieren(String adresse) async {
    await _luecke();
    await _seite.senden('Page.navigate', {'url': adresse});
  }

  @override
  Stream<void> get seiteGeladen => _geladen.stream;

  @override
  Future<Object?> auswerten(String js) async {
    await _luecke();
    final r = await _seite.senden('Runtime.evaluate', {
      'expression': js,
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (r['exceptionDetails'] != null) {
      throw MoodleFehler('Browser: Skript in der Seite gescheitert.');
    }
    return (r['result'] as Map?)?['value'];
  }

  @override
  Future<Uint8List> aufnehmen(Ausschnitt a) async {
    await _luecke();
    final r = await _seite.senden('Page.captureScreenshot', {
      'format': 'png',
      'captureBeyondViewport': a.x < 0 || a.y < 0 || a.x + a.breite > _fensterBreite || a.y + a.hoehe > _fensterHoehe,
      'clip': {'x': a.x, 'y': a.y, 'width': a.breite, 'height': a.hoehe, 'scale': 1},
    });
    // Ein Fenster, das während der Aufnahme aufging, muss zu sein, sonst gibt es das Bild nicht.
    await _luecke();
    return base64Decode('${r['data']}');
  }

  @override
  Future<void> druckEmulieren() => _seite.senden('Emulation.setEmulatedMedia', {'media': 'print'});

  @override
  Future<void> navigationenVerfolgen() async {
    unawaited(_pipe.ende.then((_) => _seiteZu()));
    _abos.add(
      _pipe.alleEreignisse.listen((e) {
        if (e['method'] == 'Target.targetDestroyed' && (e['params'] as Map?)?['targetId'] == _zielId) {
          _seiteZu();
        }
      }),
    );
    _abos.add(
      _seite.ereignisse.listen((e) {
        final p = e['params'] as Map?;
        // Die Kennung des obersten Rahmens ist die des Ziels.
        if (e['method'] == 'Page.frameRequestedNavigation' && p?['frameId'] == _zielId) {
          if (!_anforderungen.isClosed) _anforderungen.add((seite: _seitenAdresse, ziel: '${p?['url']}'));
        }
        if (e['method'] != 'Page.frameNavigated') return;
        final rahmen = ((e['params'] as Map?)?['frame'] as Map?);
        // Nur der oberste Rahmen; eingebettete (iframe) zählen nicht.
        if (rahmen == null || rahmen['parentId'] != null) return;
        _seitenAdresse = '${rahmen['url']}';
        final u = Uri.tryParse(_seitenAdresse);
        if (u != null && !_navigationen.isClosed) _navigationen.add(u);
      }),
    );
    // Das Ziel steht seit dem Anhängen fest: Schließt die Lehrkraft die Seite,
    // gilt sie als geschlossen, auch wenn der Browser weiterläuft. Nicht
    // verfolgt werden neue Fenster und Tabs (window.open, target=_blank): Ihre
    // Navigationen und ihr Schließen sieht die App nicht. Eine Anmeldung, die
    // dort endet, beendet die Frist von 15 Minuten (sso_anmeldung.dart).
    await _pipe.senden('Target.setDiscoverTargets', {'discover': true});
  }

  void _seiteZu() {
    if (!_zu.isCompleted) _zu.complete();
  }

  @override
  Stream<Uri> get navigationen => _navigationen.stream;

  @override
  Stream<({String seite, String ziel})> get anforderungen => _anforderungen.stream;

  @override
  Future<void> get seiteGeschlossen => _zu.future;

  @override
  Future<List<BrowserCookie>> cookies(Uri adresse) async {
    final r = await _seite.senden('Network.getCookies', {
      'urls': [adresse.toString()],
    });
    return [
      for (final c in ((r['cookies'] as List?) ?? const []).cast<Map>())
        (name: '${c['name']}', wert: '${c['value']}', domain: '${c['domain']}'),
    ];
  }

  /// Nur im Test: beendet den Browser, ohne den Adapter zu schließen, wie ein
  /// von der Lehrkraft geschlossenes Fenster.
  @visibleForTesting
  Future<void> browserSchliessenFuerTest() async {
    if (!testbetriebAktiv) throw StateError('Nur im Test.');
    await _pipe.senden('Browser.close').catchError((_) => <String, dynamic>{});
  }

  /// Regulär über die Pipe (Browser.close): Das beendet alle Prozesse und gibt
  /// das Profil frei.
  @override
  Future<void> beenden() async {
    for (final a in _abos) {
      unawaited(a.cancel());
    }
    _abos.clear();
    if (!_pipe.geschlossen) {
      try {
        await _pipe.senden('Browser.close').timeout(const Duration(seconds: 5));
      } catch (_) {
        // Dann eben hart, beim gesteuerten Browser.
      }
    }
    try {
      await _pipe.schliessen().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Die Pipe ist ohnehin gleich weg.
    }
    // Nicht warten: Ohne Zuhörer erfüllt sich close() nie.
    unawaited(_navigationen.close());
    unawaited(_anforderungen.close());
    unawaited(_geladen.close());
  }
}
