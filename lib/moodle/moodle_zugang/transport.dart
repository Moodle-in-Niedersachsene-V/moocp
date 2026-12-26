// HTTP-Transport für MoodleZugang: Anfragen, Umleitungen, Streaming-Download,
// Prüfung vor dem Senden (Sperrliste vor Positivliste, A1/E3), Schutzdienst-
// Erkennung (E34) und Protokollierung (A4).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../protokoll.dart';
import '../antwortgrenze.dart';
import '../browserliste.dart';
import '../instanzadresse.dart';
import '../moodle_antwort.dart';
import '../positivliste/dienste.dart' as moodle_dienste;
import '../sperrliste.dart';
import 'sitzung.dart';

/// Führt alle HTTP-Anfragen für [MoodleZugang] aus.
///
/// Unveränderliche Invarianten an genau einer Stelle:
/// - **Sperrliste vor Positivliste (A1, E3):** [pruefePositivliste] prüft jede
///   Adresse und jedes Umleitungsziel (auch beim Download) zuerst gegen die
///   Instanzadresse (E40), dann gegen die Sperrliste und erst dann gegen die
///   Positivliste des Aufrufers.
/// - **Schutzdienst-Erkennung (E34):** [roh] erkennt Prüfseiten und Sperren
///   (Cloudflare), protokolliert nur Status und Ray-ID und wirft
///   [SchutzPruefung].
class MoodleTransport {
  MoodleTransport(this._stand, this._protokoll, {required this.werkzeuge});

  final SitzungsStand _stand;
  final Protokoll _protokoll;
  final Aufrufer Function() werkzeuge;

  /// Wie vielen Umleitungen ein Download mit `umleitungenFolgen` höchstens
  /// folgt; so viele wie das Lesen (`mitUmleitungen`) und das Schreiben
  /// eines Plugins über eine Zusatzadresse.
  static const umleitungenHoechstens = 8;

  /// Ab dieser Größe von gesendeter oder empfangener Nutzlast nennt das
  /// Protokoll Dauer und Größen (#89); kleine, schnelle Anfragen bleiben eine
  /// kurze Zeile. Nur Zahlen, nie Inhalte (A4).
  static const int nutzlastAb = 100 * 1024;

  /// Das Ziel einer Umleitung als Moodle-Pfad (ohne Rechner und Basispfad),
  /// null ohne Umleitung. Zeigt sie aus der Instanz hinaus, wirft es: Gefolgt
  /// wird dorthin nie. Kein [AnfrageGesperrt], denn die Anfrage davor hat
  /// Moodle gesehen -- nach einem Schreibvorgang ist der Ausgang offen (E37).
  Uri? umleitungsziel(Antwort r) {
    final ziel = umleitung(r);
    return ziel == null ? null : SitzungsStand.alsUri(ziel);
  }

  /// Der Location-Kopf roh, gegen den Moodle-Pfad der Antwort aufgelöst
  /// ([Antwort.moodlePfadVon]); null ohne Umleitung.
  String? umleitung(Antwort r) {
    if (r.status < 300 || r.status >= 400) return null;
    final ort = r.ort;
    if (ort == null) return null;
    return r.moodlePfadVon(ort) ??
        (throw MoodleFehler('Moodle leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nicht gefolgt.'));
  }

  /// Folgt höchstens [umleitungenHoechstens] GET-Umleitungen. Eine Umleitung
  /// auf die Anmeldeseite wird nicht verfolgt, sondern zurückgegeben, damit der
  /// Aufrufer über Neuanmeldung oder Abbruch entscheidet.
  Future<Antwort> mitUmleitungen(
    String start,
    Aufrufer aufrufer,
    int? hoechstens, [
    Future<void>? abbruch,
  ]) async {
    var adresse = start;
    String? startPfad;
    // Die erste Anfrage und danach höchstens [umleitungenHoechstens] Ziele.
    for (var i = 0; i <= umleitungenHoechstens; i++) {
      final r = await roh('GET', adresse, aufrufer: aufrufer, hoechstens: hoechstens, abbruch: abbruch);
      startPfad ??= r.pfad;
      // Gelesen wird nur: Ein Ziel außerhalb der Instanz wird nie gefragt,
      // wie jede andere Adresse außerhalb ([_ausserhalb]).
      final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
      if (ort != null && r.moodlePfadVon(ort) == null) throw _ausserhalb(ort);
      final ziel = umleitung(r);
      if (ziel == null) return r;
      // Umleitung auf die Anmeldeseite: nicht folgen, Aufrufer entscheidet.
      if (_stand.istAnmeldeseite(ziel)) {
        return Antwort(r.status, Uri.parse(_stand.adresse(ziel)), Uint8List(0), null, pfad: ziel, instanz: _stand.instanz);
      }
      adresse = _stand.adresse(ziel);
    }
    throw MoodleFehler('Zu viele Umleitungen ab ${startPfad?.split('?').first}');
  }

  /// Lädt eine Datei als Stream nach `<ziel>.teil` und benennt sie erst bei
  /// vollständigem, geprüftem Ende um.
  Future<int> herunterladen(
    String adresse,
    File ziel,
    int maxBytes,
    Aufrufer aufrufer,
    Future<void>? abbruch, {
    bool groesseNoetig = true,
    int umleitungen = 0,
  }) async {
    var abgebrochen = false;
    unawaited(abbruch?.then((_) => abgebrochen = true));
    final startPfad = pruefePositivliste(aufrufer, 'GET', adresse, null, null);
    if (await ziel.exists()) {
      throw MoodleFehler('Zieldatei existiert schon; nichts überschrieben.');
    }
    final teil = File('${ziel.path}.teil');
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = SitzungsStand.verbindungsgrenze;
    RandomAccessFile? senke;
    var fertig = false;
    // Die Adresse der Anfrage, die gerade läuft, und ihr Moodle-Pfad; nach
    // einer Umleitung das Ziel.
    var aktuell = adresse;
    var aktuellPfad = startPfad;
    try {
      HttpClientResponse res;
      for (var gefolgt = 0;; gefolgt++) {
        final req = await client.getUrl(Uri.parse(aktuell));
        req.followRedirects = false;
        _stand.cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
        res = await mitAntwortgrenze(req.close(), _stand.antwortgrenze, timer: _stand.antwortTimer);
        _protokolliere(aufrufer, Art.moodle, 'GET', aktuellPfad, res.statusCode);
        final ort = res.statusCode >= 300 && res.statusCode < 400 ? res.headers.value(HttpHeaders.locationHeader) : null;
        if (umleitungen == 0 || ort == null) break;
        await mitAntwortgrenze(res.drain<void>(), _stand.antwortgrenze, timer: _stand.antwortTimer);
        if (gefolgt >= umleitungen) {
          throw MoodleFehler('Zu viele Umleitungen ab ${aufrufer.pfadImProtokoll(startPfad)}; nichts übernommen.');
        }
        // Der Location-Kopf roh, gegen den Moodle-Pfad aufgelöst: Was nicht
        // zur Instanz gehört, wird nicht gefragt.
        final naechste = moodlePfadAufgeloest(_stand.instanz!, _stand.instanz!.relativ(aktuell)!, ort);
        if (naechste == null) {
          throw AnfrageGesperrt('Der Download leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nichts übernommen.');
        }
        if (_stand.istAnmeldeseite(naechste)) {
          throw MoodleFehler('Der Download leitet auf die Anmeldeseite um (Sitzung abgelaufen?); nichts übernommen.');
        }
        // Jedes Ziel wie die Adresse selbst, bevor es gefragt wird.
        aktuell = _stand.adresse(naechste);
        aktuellPfad = pruefePositivliste(aufrufer, 'GET', aktuell, null, null);
      }
      if (res.statusCode != 200) {
        throw MoodleFehler('Download abgelehnt (HTTP ${res.statusCode}).');
      }
      if (res.headers.contentType?.mimeType == 'text/html') {
        throw MoodleFehler(
          'Download liefert eine Seite statt einer Datei (Anmeldung abgelaufen?).',
        );
      }
      final erwartet = res.contentLength;
      // A chunked body carries its own end mark, and dart:io reports a
      // connection that closes before it: a connection that was cut off is
      // noticed without an announced size (#595). Without a size and without
      // an end mark nothing shows where the file ends; then nothing is taken.
      if (erwartet < 0 && groesseNoetig && !res.headers.chunkedTransferEncoding) {
        throw MoodleFehler(
          'Moodle nennt die Größe der Datei nicht; nicht übernommen.',
        );
      }
      if (erwartet > maxBytes) throw DownloadZuGross(maxBytes);
      // Opened and written with await, not through an IOSink: an IOSink
      // opens the file in the background, and a failure there (folder gone,
      // no rights) surfaced as an uncaught error beside the one close()
      // reports. Here every failure reaches the FileSystemException branch.
      senke = await teil.open(mode: FileMode.writeOnly);
      var gelesen = 0;
      await for (final d in stromMitAntwortgrenze(res, _stand.antwortgrenze, timer: _stand.antwortTimer)) {
        if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
        gelesen += d.length;
        if (gelesen > maxBytes) throw DownloadZuGross(maxBytes);
        await senke.writeFrom(d);
      }
      final s = senke;
      senke = null;
      await s.close();
      if (erwartet >= 0 && gelesen != erwartet) {
        throw MoodleFehler(
          'Die Datei ist unvollständig ($gelesen von $erwartet Bytes).',
        );
      }
      if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
      await teil.rename(ziel.path);
      fertig = true;
      return gelesen;
    } on SocketException catch (e) {
      _protokoll.eintrag(Art.fehler, 'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: nicht erreichbar');
      throw MoodleNichtErreichbar('Moodle nicht erreichbar: ${e.message}');
    } on TimeoutException {
      _protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: keine Antwort innerhalb der Zeitgrenze',
      );
      throw MoodleNichtErreichbar(
        'Moodle antwortet nicht (${aufrufer.pfadImProtokoll(startPfad)}). Später noch einmal versuchen.',
      );
    } on FileSystemException catch (e) {
      // Writing the part file or renaming it failed on this computer. Before
      // the IOException branch: that one would blame Moodle and suggest a
      // retry. Only the type goes into the log, no path (downloads folder).
      _protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Datei nicht gespeichert (${e.runtimeType})',
      );
      throw DownloadNotSaved(e);
    } on IOException catch (e) {
      _protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Verbindung abgebrochen (${e.runtimeType})',
      );
      throw MoodleNichtErreichbar(
        'Verbindung zu Moodle abgebrochen (${e.runtimeType}). Später noch einmal versuchen.',
      );
    } finally {
      client.close(force: true);
      try {
        await senke?.close();
      } catch (_) {}
      // A failure here (a locked part file on Windows) must not replace the
      // error that ended the download; it is logged, and that error stays.
      try {
        if (!fertig && await teil.exists()) await teil.delete();
      } on FileSystemException catch (e) {
        _protokoll.eintrag(
          Art.fehler,
          'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: unvollständige Datei nicht gelöscht (${e.runtimeType})',
        );
      }
    }
  }

  /// Eine Anfrage des Browsers für ein Bildschirmfoto (bildschirmfoto.dart):
  /// geprüft gegen die Liste für Bildschirmfotos (browserliste.dart) statt
  /// gegen die Positivliste, gestellt mit der Sitzung der App -- das Cookie
  /// verlässt die App nicht.
  Future<Antwort> fuerBrowser(
    String methode,
    String adresse, {
    required Set<String> seiten,
    String? rumpf,
    bool dokument = false,
  }) {
    _stand.pruefeAngemeldet();
    final (weg, grund) = browserPruefen(
      methode,
      adresse,
      instanz: _stand.instanz!,
      seiten: seiten,
      dokument: dokument,
      rumpf: rumpf,
    );
    if (weg != BrowserWeg.ueberApp) {
      // Eine Adresse außerhalb der Instanz ohne Pfad: Er kann Daten tragen.
      final eigen = _stand.instanz!.relativ(adresse);
      final wo = eigen == null ? '(außerhalb der Instanz)' : adresseOhneWerte(SitzungsStand.alsUri(eigen));
      _protokoll.eintrag(Art.gesperrt, 'Browser gesperrt: $methode $wo ($grund)');
      throw MoodleFehler('Gesperrt: $methode ${wo.split('?').first} ($grund).');
    }
    return roh(methode, adresse, rumpf: rumpf, browser: true);
  }

  // ---------------------------------------------------------------------
  // Eine einzelne Anfrage -- hier sitzt die Positivliste
  // ---------------------------------------------------------------------
  /// Die Sperre für eine Adresse, die nicht zur Instanz gehört, ohne ihren
  /// Pfad im Text: Er kann Daten tragen. Der Rechner nur zur Unterscheidung
  /// in der Meldung, nicht zur Entscheidung.
  AnfrageGesperrt _ausserhalb(String adresse) {
    final rechner = Uri.tryParse(adresse)?.host ?? '';
    final instanz = _stand.instanz;
    return AnfrageGesperrt(
      instanz != null && (rechner.isEmpty || rechner.toLowerCase() == instanz.host)
          ? 'Gesperrt: Adresse außerhalb dieser Moodle-Instanz (anderer Port, anderes Schema, '
              'anderer Ordner, Benutzerkennung oder Pfad nicht in Normalform).'
          : 'Gesperrt: fremder Rechner oder kein https ($rechner).',
    );
  }

  /// Die Prüfung vor dem Senden, für jede Anfrage dieselbe -- auch für den
  /// Download. Zuerst die Instanz (E40): [adresse] geht roh an
  /// [Instanzadresse.relativ], das Schema, Rechner, Port und Basispfad
  /// vergleicht und nicht normalisierte Pfade ablehnt (https ist Pflicht,
  /// http nur für die Testinstanz aus `fuerTest`). Dann sehen die Listen des
  /// [aufrufer] den Moodle-Pfad ohne Basispfad: Sperrliste vor Positivliste
  /// (A1, E3). Liefert diesen Pfad.
  Uri pruefePositivliste(
    Aufrufer aufrufer,
    String methode,
    String adresse,
    Felder? formular,
    String? rumpf, [
    Anhang? anhang,
  ]) {
    final eigen = _stand.instanz?.relativ(adresse);
    if (eigen == null) throw _ausserhalb(adresse);
    final uri = SitzungsStand.alsUri(eigen);
    final regel = aufrufer.gesperrtDurch(uri);
    if (regel != null) {
      _protokoll.eintrag(Art.gesperrt, aufrufer.sperrzeile(methode, uri, regel));
      throw AnfrageGesperrt(aufrufer.sperrmeldung(uri, regel));
    }
    if (aufrufer.erlaubt(methode, uri, formular, rumpf, anhang)) return uri;
    _protokoll.eintrag(
      Art.gesperrt,
      aufrufer.ablehnzeile(methode, uri, formular),
    );
    throw AnfrageGesperrt(aufrufer.ablehnmeldung(methode, uri));
  }

  /// Der Zusatz zur Protokollzeile mit Dauer sowie gesendeten und empfangenen
  /// Byte, wenn die Anfrage langsam war oder eine Nutzlast ab [nutzlastAb]
  /// hatte; sonst leer.
  String _nutzlastHinweis(Duration dauer, int gesendet, int empfangen) {
    final langsam = dauer >= _stand.langsamAb;
    if (!langsam && gesendet < nutzlastAb && empfangen < nutzlastAb) return '';
    return ' (${langsam ? 'langsam: ' : ''}${dauer.inMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
  }

  /// Trägt eine gestellte Anfrage ins Protokoll ein, für jede Anfrage
  /// dieselbe -- auch für den Download: die Zeile des [aufrufer], der Status
  /// und, was ein Schutzdienst dazu sagt ([hinweis]).
  void _protokolliere(
    Aufrufer aufrufer,
    Art art,
    String methode,
    Uri uri,
    int status, {
    Anhang? anhang,
    bool browser = false,
    String hinweis = '',
  }) {
    _protokoll.eintrag(
      art,
      '${browser ? 'Browser: ' : ''}${aufrufer.anfragezeile(methode, uri, anhang)}'
      ' → $status$hinweis',
    );
  }

  /// Ob sich [f] schon erfüllt hat, ohne zu warten.
  static Future<bool> _erfuellt(Future<void> f) async {
    var fertig = false;
    unawaited(f.then((_) => fertig = true, onError: (_) => fertig = true));
    await Future<void>.delayed(Duration.zero);
    return fertig;
  }

  /// Sendet eine einzelne HTTP-Anfrage nach Prüfung gegen Sperr- und
  /// Positivliste (bzw. Browserliste), aktualisiert Cookies/sesskey/userId,
  /// erkennt Schutzdienst-Antworten (E34) und protokolliert die Anfrage (A4).
  Future<Antwort> roh(
    String methode,
    String adresse, {
    Felder? formular,
    Anhang? anhang,
    String? rumpf,
    bool browser = false,
    Aufrufer? aufrufer,
    int? hoechstens,
    Future<void>? abbruch,
  }) async {
    // Ohne Angabe die App selbst -- auch die Anmeldung, wenn ein Plugin sie
    // ausgelöst hat.
    aufrufer ??= werkzeuge();
    // Anfragen des Browsers sind in fuerBrowser geprüft, gegen ihre eigene
    // Liste; die Sperrliste gilt dort zuerst wie hier. Die Zuordnung zur
    // Instanz gilt für beide. [pfad] ist der Moodle-Pfad ohne Basispfad: für
    // die Listen, das Protokoll und die Antwort.
    final Uri pfad;
    if (browser) {
      final eigen = _stand.instanz?.relativ(adresse);
      if (eigen == null) throw AnfrageGesperrt('Gesperrt: Adresse außerhalb dieser Moodle-Instanz.');
      pfad = SitzungsStand.alsUri(eigen);
    } else {
      pfad = pruefePositivliste(aufrufer, methode, adresse, formular, rumpf, anhang);
    }
    final uri = Uri.parse(adresse);
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = SitzungsStand.verbindungsgrenze;
    final dauer = Stopwatch()..start();
    final abmeldungen = _stand.abmeldungen;
    var phase = 'Verbindung';
    var empfangen = 0;
    var gesendet = 0;
    final dienst = pfad.queryParameters['info'];
    final schreibt = rumpf != null
        ? moodle_dienste.schreibendeDienste.contains(dienst)
        : methode != 'GET' || pfad.queryParameters.containsKey('sesskey');
    // Nur eine lesende Anfrage lässt sich abbrechen: Eine schreibende, mitten
    // im Senden geschlossen, hätte einen unklaren Ausgang (E37).
    var abgebrochen = false;
    if (abbruch != null && !schreibt) {
      unawaited(
        abbruch.then((_) {
          abgebrochen = true;
          client.close(force: true);
        }),
      );
    }
    MoodleAbgebrochen abbruchFehler() {
      _protokoll.eintrag(
        Art.info,
        '$methode ${aufrufer!.pfadImProtokoll(pfad)}: abgebrochen, niemand wartet mehr auf die Antwort (Phase $phase, ${dauer.elapsedMilliseconds} ms)',
      );
      return MoodleAbgebrochen();
    }
    // [schicht] nennt, wer abgebrochen hat, soweit der Fehler es belegt. Drei
    // Schichten können einen langen Vorgang beenden: die Zeitgrenze dieser App
    // je Anfrage ([SitzungsStand.antwortgrenze], 2 min), Moodle oder das Netz
    // dazwischen und das Zeitlimit des KI-Werkzeugs für den ganzen Aufruf
    // ([clientZeitlimit] in einrichtung.dart, 65 min). Das Letzte sieht die App
    // nicht; kommt ein Fehler von hier, war es nicht dieses Limit. Ohne Beleg
    // steht „Schicht nicht ermittelbar“ da (#89).
    MoodleNichtErreichbar transportFehler(String grund, {String schicht = 'Schicht nicht ermittelbar'}) {
      final diagnose = '$grund ($schicht; Phase $phase, ${dauer.elapsedMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
      _protokoll.eintrag(Art.fehler, '$methode ${aufrufer!.pfadImProtokoll(pfad)}: $diagnose');
      return MoodleNichtErreichbar('$diagnose. ${schreibt
          ? 'Ausgang unklar: Moodle kann bereits gespeichert haben. Nicht blind wiederholen; den Vorgang beziehungsweise Speicherstand lesend prüfen.'
          : 'Moodle nicht erreichbar. Später erneut lesen.'}');
    }
    try {
      if (abgebrochen || (abbruch != null && !schreibt && await _erfuellt(abbruch))) throw abbruchFehler();
      final req = await client.openUrl(methode, uri);
      req.followRedirects = false;
      _stand.cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
      if (anhang != null) {
        final grenze =
            'moocp${Random.secure().nextInt(1 << 32).toRadixString(16)}';
        req.headers.contentType = ContentType(
          'multipart',
          'form-data',
          parameters: {'boundary': grenze},
        );
        final b = BytesBuilder();
        void zeile(String s) => b.add(utf8.encode('$s\r\n'));
        for (final e in formular ?? const <MapEntry<String, String>>[]) {
          zeile('--$grenze');
          zeile('Content-Disposition: form-data; name="${e.key}"');
          zeile('');
          zeile(e.value);
        }
        zeile('--$grenze');
        zeile(
          'Content-Disposition: form-data; name="${anhang.feld}"; '
          'filename="${anhang.dateiname.replaceAll('"', '')}"',
        );
        zeile('Content-Type: ${anhang.mime}');
        zeile('');
        b.add(anhang.bytes);
        zeile('');
        zeile('--$grenze--');
        final body = b.takeBytes();
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (rumpf != null) {
        final body = utf8.encode(rumpf);
        req.headers.contentType = ContentType(
          'application',
          'json',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (formular != null) {
        final body = utf8.encode(
          formular
              .map(
                (e) =>
                    '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
              )
              .join('&'),
        );
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      }
      phase = 'Senden/Antwortkopf';
      final res = await mitAntwortgrenze(req.close(), _stand.antwortgrenze, timer: _stand.antwortTimer);
      phase = 'Antwortinhalt';
      // Abgebrochen, etwa durch Abmelden: keine Cookies der beendeten Sitzung
      // übernehmen.
      if (abgebrochen) throw abbruchFehler();
      var neuerStand = false;
      if (abmeldungen == _stand.abmeldungen) {
        for (final c in res.cookies) {
          if (c.value.isEmpty || c.value == 'deleted') {
            neuerStand |= _stand.cookies.remove(c.name) != null;
          } else {
            neuerStand |= _stand.cookies[c.name] != c.value;
            _stand.cookies[c.name] = c.value;
          }
        }
      }
      if (neuerStand) _stand.ssoStandMelden();
      final bytes = BytesBuilder(copy: false);
      var zuGross = false;
      await for (final d in stromMitAntwortgrenze(res, _stand.antwortgrenze, timer: _stand.antwortTimer)) {
        if (hoechstens != null && bytes.length + d.length > hoechstens) {
          // Nicht weiterlesen: Das Verlassen der Schleife beendet die Antwort,
          // und die Verbindung schließt finally.
          zuGross = true;
          break;
        }
        bytes.add(d);
        empfangen += d.length;
      }
      if (zuGross) {
        _protokolliere(aufrufer, Art.moodle, methode, pfad, res.statusCode, hinweis: ' (zu groß, abgebrochen)');
        throw AntwortZuGross(hoechstens!, res.statusCode);
      }
      if (abgebrochen) throw abbruchFehler();
      final roh = bytes.takeBytes();
      final schutz = schutzErkennen(
        res.statusCode,
        server: res.headers.value(HttpHeaders.serverHeader),
        mitigated: res.headers.value('cf-mitigated'),
        text: utf8.decode(roh, allowMalformed: true),
      );
      // Ray-ID nur aus dem Kopf, keine Werte aus Anfrage oder Antwort.
      final ray = res.headers.value('cf-ray');
      final a = Antwort(
        res.statusCode,
        uri,
        roh,
        res.headers.contentType?.mimeType,
        ort: res.headers.value(HttpHeaders.locationHeader),
        schutz: schutz,
        pfad: _stand.instanz!.relativ(adresse),
        instanz: _stand.instanz,
        notCacheable: res.headers[HttpHeaders.cacheControlHeader]?.any(
              (v) => RegExp(r'\bno-(cache|store)\b', caseSensitive: false).hasMatch(v),
            ) ??
            false,
      );
      if (a.inhaltstyp == 'text/html' && _stand.istAngemeldet) {
        final s = RegExp(r'"sesskey":"(\w+)"').firstMatch(a.text)?.group(1);
        if (s != null) _stand.sesskey = s;
        final id = int.tryParse(
          RegExp(r'"userId":(\d+)').firstMatch(a.text)?.group(1) ?? '',
        );
        if (id != null && id > 1) _stand.eigeneId = id;
        if (_stand.lehrkraft.isEmpty) _stand.lehrkraft.addAll(lehrkraftNamenIn(a.text));
      }
      // Ins Protokoll: Methode, Pfad, Status. Keine Formularwerte, keine
      // Cookies, keine Parameterwerte der Anmeldung.
      // Lesende Dienstaufrufe (JSON-Rumpf) sind zwar POST, schreiben aber
      // nichts; ein GET mit sesskey dagegen ist eine Aktion.
      _protokolliere(
        aufrufer,
        schreibt ? Art.schreiben : Art.moodle,
        methode,
        pfad,
        res.statusCode,
        anhang: anhang,
        browser: browser,
        hinweis:
            '${_nutzlastHinweis(dauer.elapsed, gesendet, empfangen)}${switch (schutz) {
              Schutz.pruefung => ' (Schutzdienst: Prüfung verlangt',
              Schutz.sperre => ' (Schutzdienst: abgewiesen',
              null => '',
            }}${schutz == null ? '' : '${ray == null ? '' : ', Ray-ID $ray'})'}',
      );
      // Die Seite des Schutzdienstes ist keine Antwort von Moodle; als solche
      // gelesen, sähe sie wie ein fehlendes Recht oder eine leere Seite aus.
      // Der Browser für Bildschirmfotos bekommt sie wie jede Antwort.
      if (schutz != null && !browser) {
        throw SchutzPruefung(sperre: schutz == Schutz.sperre);
      }
      return a;
    } on MoodleAbgebrochen {
      rethrow;
    } on SocketException {
      if (abgebrochen) throw abbruchFehler();
      // In der Phase „Verbindung“ wurde nichts getrennt: Sie kam nie zustande
      // (verweigert, Name nicht aufgelöst, Netz weg).
      throw transportFehler(
        'Verbindung abgebrochen (SocketException)',
        schicht: phase == 'Verbindung'
            ? 'Schicht: Verbindung nicht aufgebaut (Netz oder Moodle-Server)'
            : 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt',
      );
    } on TimeoutException {
      if (abgebrochen) throw abbruchFehler();
      throw transportFehler(
        'Keine Antwort innerhalb der Zeitgrenze (${_stand.antwortgrenze.inSeconds} s)',
        schicht: 'Schicht: Zeitgrenze der App je Anfrage, Moodle oder das Netz antwortete nicht rechtzeitig',
      );
    } on IOException catch (e) {
      if (abgebrochen) throw abbruchFehler();
      // Nur der Typ: Betriebssystemmeldungen können Instanzadressen enthalten.
      // Eine Gegenseite, die mitten in der Antwort schließt (HttpException),
      // ist Netz oder Moodle-Server; bei anderen Fehlern bleibt es offen.
      throw transportFehler(
        'Verbindung abgebrochen (${e.runtimeType})',
        schicht: e is HttpException ? 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt' : 'Schicht nicht ermittelbar',
      );
    } finally {
      client.close(force: true);
    }
  }
}
