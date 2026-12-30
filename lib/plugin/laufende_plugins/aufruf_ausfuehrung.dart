// Ausführung von Werkzeugaufrufen und Aktionen bei laufenden Plugins samt
// Token-Bindung, Zeitgrenze, Geheimnis-Bereinigung, Datenschutzwarnung und
// Kennzeichnung (laufende_plugins.dart, E35, E36, E42).

import 'dart:async';

import 'package:flutter/foundation.dart' show Listenable;

import '../../mcp/werkzeugquelle.dart';
import '../../moodle/moodle_zugang.dart' show MoodleFehler;
import '../../profil.dart';
import '../../protokoll.dart';
import '../ablage.dart';
import '../app_adresse.dart';
import '../beschreibung.dart';
import '../datenschutz.dart';
import '../entwicklung.dart';
import '../moodle_schreiben.dart' show datenschutzAutomatischKennzeichnung, testantwortenKennzeichnung, zusatzKennzeichnung;
import '../plugins.dart';
import '../verbindung.dart';
import '../zeitgrenze.dart';
import 'plugin_prozesse.dart';
import 'profil_meldungen.dart';
import 'typen.dart';
import 'werkzeugliste.dart';

/// Führt Werkzeugaufrufe und benannte Aktionen bei laufenden Plugins aus und
/// verwaltet den laufenden Aktionszustand für die Oberfläche.
class PluginAufrufAusfuehrung {
  PluginAufrufAusfuehrung({
    required this._protokoll,
    required this._pruefung,
    required this._ablage,
    required this._jetzt,
    required this._timer,
    required this._offenAdresse,
    required this._angehaengtQuelle,
    required this._prozesseQuelle,
    required this._werkzeugeQuelle,
    required this._profileQuelle,
  });

  final Protokoll _protokoll;
  final Datenschutzpruefung _pruefung;
  final PluginAblage? _ablage;
  final DateTime Function() _jetzt;
  final Zeitgeber _timer;
  final AppAdresse? Function() _offenAdresse;
  final AngehaengtesPlugin? Function() _angehaengtQuelle;
  final PluginProzesse Function() _prozesseQuelle;
  final PluginWerkzeugliste Function() _werkzeugeQuelle;
  final PluginProfilMeldungen Function() _profileQuelle;

  final _aktionenAenderung = PluginAenderungsMelder();
  final _laufendeAktionen = <String>{};
  final _aktionsMeldungen = <String, PluginAktionErgebnis>{};

  Listenable get aktionenAenderung => _aktionenAenderung;

  /// Ob die Aktion [kennung] von [e] gerade läuft.
  bool aktionLaeuft(PluginEintrag e, String kennung) => _laufendeAktionen.contains('${e.ordner}:$kennung');

  /// Das letzte Ergebnis einer Aktion von [e] (nur mit Text oder Fehler).
  PluginAktionErgebnis? aktionsMeldung(PluginEintrag e) => _aktionsMeldungen[e.ordner];

  void aktionsMeldungEntfernen(String ordner) {
    if (_aktionsMeldungen.remove(ordner) != null) _aktionenAenderung.melden();
  }

  void aktionsMeldungenLeeren() {
    _aktionsMeldungen.clear();
  }

  /// Löst die Aktion auf Klick aus: höchstens einmal zugleich je Aktion, mit
  /// Ergebnis in [aktionsMeldung]; Änderungen kommen über [aktionenAenderung].
  Future<void> aktionStarten(PluginEintrag e, String kennung, {required Profil profil}) async {
    final schluessel = '${e.ordner}:$kennung';
    if (!_laufendeAktionen.add(schluessel)) return;
    _aktionsMeldungen.remove(e.ordner);
    _aktionenAenderung.melden();
    try {
      final ergebnis = await aktionAusfuehren(e, kennung, profil: profil);
      if (!ergebnis.ok || ergebnis.text.isNotEmpty) _aktionsMeldungen[e.ordner] = ergebnis;
    } finally {
      _laufendeAktionen.remove(schluessel);
      _aktionenAenderung.melden();
    }
  }

  /// Führt den Aufruf beim Plugin aus. Solange er läuft, gilt sein Token an
  /// der Adresse der App für genau dieses Plugin (app_adresse.dart); danach
  /// und nach einem Abbruch nicht mehr.
  Future<String> aufrufen(WerkzeugAufruf aufruf) async {
    final angehaengt = _angehaengtQuelle();
    if (angehaengt != null && angehaengt.werkzeuge.any((w) => w.name == aufruf.name)) {
      final pl = angehaengt.plugin;
      final grenze = angehaengt.zeitgrenzeFuer(aufruf.name);
      if (angehaengt.istFensterAktion(aufruf.name)) {
        return _mitTokenOhnePluginAntwort(
          pl.kurzname,
          pl.name,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => angehaengt.aufrufen(aufruf, abbruch: abbruch),
        );
      }
      return _mitToken(
        pl.kurzname,
        pl.name,
        aufruf,
        zeitgrenze: grenze,
        f: (abbruch) => angehaengt.aufrufen(aufruf, abbruch: abbruch),
      );
    }
    final prozesse = _prozesseQuelle();
    final werkzeuge = _werkzeugeQuelle();
    final profile = _profileQuelle();
    while (true) {
      final e = werkzeuge.besitzer(aufruf.name);
      if (e == null) throw MoodleFehler('Das Werkzeug „${aufruf.name}“ gehört zu keinem laufenden Plugin.');
      // Gefragt wird bei jedem Aufruf: Ausschalten im Dialog „Plugins“ wirkt
      // sofort, auch in einer Sitzung, die das Werkzeug noch in ihrer Liste hat.
      if (!profile.aktiv(e, aufruf.profil)) {
        throw MoodleFehler(
          'Das Plugin „${e.anzeigename}“ ist im Profil „${aufruf.profil.name}“ nicht eingeschaltet; '
          'sein Werkzeug steht hier nicht zur Verfügung.',
        );
      }
      // Startet das Plugin gerade neu, wartet der Aufruf darauf und schaut
      // dann noch einmal: Danach läuft es, ist ausgefallen oder hat das
      // Werkzeug nicht mehr.
      final neustart = prozesse.neustartFuer(e.ordner);
      if (neustart != null) {
        await neustart.fertig;
        continue;
      }
      final l = prozesse.laufendFuer(e.ordner);
      if (l == null) throw MoodleFehler(ausfallText(e));
      final grenze = l.verbindung.zeitgrenzeFuer(aufruf.name);
      final aktion = l.verbindung.kiAktionen[aufruf.name];
      if (aktion != null && aktion.istFenster) {
        return _mitTokenOhnePluginAntwort(
          e.beschreibung!.kurzname,
          e.anzeigename,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => _fensterFuerKi(l, aufruf, abbruch),
        );
      }
      if (aktion != null) {
        return _mitToken(
          e.beschreibung!.kurzname,
          e.anzeigename,
          aufruf,
          zeitgrenze: grenze,
          f: (abbruch) => _aktionFuerKi(l, aktion, aufruf, abbruch),
        );
      }
      return _mitToken(
        e.beschreibung!.kurzname,
        e.anzeigename,
        aufruf,
        zeitgrenze: grenze,
        f: (abbruch) => _aufrufenBei(l, aufruf, abbruch),
      );
    }
  }

  /// Löst eine benannte Aktion eines laufenden Plugins im Auftrag der Lehrkraft
  /// aus (Klick in „Plugins“, Kontext „Aktion“, E42).
  Future<PluginAktionErgebnis> aktionAusfuehren(
    PluginEintrag e,
    String kennung, {
    required Profil profil,
    AufrufKontext? kontext,
  }) async {
    final b = e.beschreibung;
    if (b == null) {
      return const PluginAktionErgebnis(ok: false, text: 'Das Plugin ist nicht geladen.');
    }
    final aktion = b.aktionen.where((a) => a.kennung == kennung).firstOrNull;
    if (aktion == null) {
      return const PluginAktionErgebnis(ok: false, text: 'Das Plugin kennt diese Aktion nicht.');
    }
    final l = _prozesseQuelle().laufendFuer(e.ordner);
    if (l == null) {
      return PluginAktionErgebnis(ok: false, text: 'Das Plugin „${e.anzeigename}“ läuft nicht.');
    }
    final profile = _profileQuelle();
    if (!profile.aktiv(e, profil)) {
      return PluginAktionErgebnis(
        ok: false,
        text: 'Das Plugin „${e.anzeigename}“ ist im Profil „${profil.name}“ ausgeschaltet.',
      );
    }
    final aufrufKontext = kontext ?? profile.kontextFuerProfil(profil.kennung);
    final token = aufrufToken();
    final grenze = Duration(seconds: aktion.wirksameZeitgrenze);
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: grenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = aufrufKontext == null
        ? null
        : _offenAdresse()?.aktionAnmelden(
            b.kurzname,
            token: token,
            profil: profil,
            kontext: aufrufKontext,
            abbruch: l.abgestuerzt.future,
            uhr: uhr,
          );
    final wirksamerAbbruch = Future.any<void>([
      angemeldet?.endeFuture ?? Completer<void>().future,
      zeitAbbruch.future,
    ]);
    try {
      final antwort = await _aktionBei(
        l,
        aktion.kennung,
        profil: profil,
        token: token,
        abbruch: wirksamerAbbruch,
      );
      uhr.stoppen();
      if (antwort.isError) {
        _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen');
        return PluginAktionErgebnis(
          ok: false,
          text: antwort.text.isEmpty ? 'Die Aktion konnte nicht ausgeführt werden.' : antwort.text,
        );
      }
      _protokoll.eintrag(Art.info, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ ausgeführt');
      return PluginAktionErgebnis(ok: true, text: antwort.text);
    } on MoodleFehler catch (x) {
      if (uhr.abgelaufen) return _aktionZeitgrenzeErgebnis(l, aktion, grenze);
      _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen');
      return PluginAktionErgebnis(ok: false, text: x.meldung);
    } catch (x) {
      if (uhr.abgelaufen) return _aktionZeitgrenzeErgebnis(l, aktion, grenze);
      _protokoll.eintrag(Art.fehler, 'Plugin ${l.name}: Aktion „${aktion.kennung}“ fehlgeschlagen (${x.runtimeType})');
      return const PluginAktionErgebnis(ok: false, text: 'Die Aktion konnte nicht ausgeführt werden.');
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  PluginAktionErgebnis _aktionZeitgrenzeErgebnis(LaufendesPlugin l, PluginAktion aktion, Duration grenze) {
    _protokoll.eintrag(
      Art.fehler,
      'Plugin ${l.name}: Aktion „${aktion.kennung}“ nach Zeitgrenze (${zeitgrenzeFristText(grenze)}) abgebrochen',
    );
    return PluginAktionErgebnis(
      ok: false,
      text: aktionZeitgrenzeAbgelaufenText(l.eintrag.anzeigename, aktion.text, grenze),
    );
  }

  MoodleFehler _zeitgrenzeFehler(
    WerkzeugAufruf aufruf,
    String plugin,
    Duration zeitgrenze,
    AngemeldeterAufruf? angemeldet, {
    bool? warnungGesendet,
  }) {
    (aufruf.kontext?.protokoll ?? _protokoll).eintrag(
      Art.fehler,
      'Plugin „$plugin“, Werkzeug ${aufruf.name}: Zeitgrenze (${zeitgrenzeFristText(zeitgrenze)}) überschritten, Aufruf abgebrochen',
    );
    final text = zeitgrenzeAbgelaufenText(plugin, aufruf.name, zeitgrenze);
    return MoodleFehler(
      _hatKennzeichnung(angemeldet, warnungGesendet: warnungGesendet)
          ? _gekennzeichnet(plugin, angemeldet, text, warnungGesendet: warnungGesendet)
          : text,
    );
  }

  bool _hatKennzeichnung(AngemeldeterAufruf? angemeldet, {bool? warnungGesendet}) =>
      (angemeldet?.zusatzSchreibvorgaenge ?? 0) > 0 ||
      (angemeldet?.testDialogantworten ?? 0) > 0 ||
      warnungGesendet != null;

  String _gekennzeichnet(
    String plugin,
    AngemeldeterAufruf? angemeldet,
    String text, {
    bool? warnungGesendet,
  }) {
    final n = angemeldet?.zusatzSchreibvorgaenge ?? 0;
    final d = angemeldet?.testDialogantworten ?? 0;
    return [
      if (n > 0)
        zusatzKennzeichnung(
          plugin,
          n,
          automatisch: angemeldet!.zusatzTestSchreibvorgaenge,
          ohneFrage: angemeldet.zusatzOhneFrageSchreibvorgaenge,
        ),
      if (d > 0) testantwortenKennzeichnung(plugin, d),
      if (warnungGesendet != null) datenschutzAutomatischKennzeichnung(plugin, gesendet: warnungGesendet),
      text,
    ].join('\n\n');
  }

  /// Wie [_mitToken], aber für `fenster`: Kein Text des Plugins erreicht die
  /// KI, daher entfällt die Datenschutzprüfung auf die Antwort, und
  /// `/v1/arbeitsordner` ist gesperrt.
  Future<String> _mitTokenOhnePluginAntwort(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf, {
    required Duration zeitgrenze,
    required Future<String> Function(Future<void> abbruch) f,
  }) async {
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: zeitgrenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = _offenAdresse()?.aufrufAnmelden(kurzname, aufruf, arbeitsordnerErlaubt: false, uhr: uhr);
    final wirksamerAbbruch = Future.any<void>([aufruf.abbruch, zeitAbbruch.future]);
    try {
      final text = await f(wirksamerAbbruch);
      uhr.stoppen();
      return _hatKennzeichnung(angemeldet) ? _gekennzeichnet(plugin, angemeldet, text) : text;
    } on MoodleFehler catch (x) {
      if (uhr.abgelaufen) throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet);
      if (!_hatKennzeichnung(angemeldet)) rethrow;
      throw MoodleFehler(_gekennzeichnet(plugin, angemeldet, x.meldung));
    } catch (_) {
      if (uhr.abgelaufen) throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet);
      rethrow;
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  Future<String> _fensterFuerKi(LaufendesPlugin l, WerkzeugAufruf aufruf, Future<void> abbruch) async {
    final plugin = l.eintrag.anzeigename;
    try {
      final antwort = await _aktionBei(
        l,
        'fenster',
        profil: aufruf.profil,
        token: aufruf.token,
        abbruch: abbruch,
      );
      if (antwort.isError) throw MoodleFehler(fensterNichtGeoeffnetText(plugin));
      return fensterGeoeffnetText(plugin);
    } on MoodleFehler {
      rethrow;
    } catch (_) {
      throw MoodleFehler(fensterNichtGeoeffnetText(plugin));
    }
  }

  Future<String> _aktionFuerKi(
    LaufendesPlugin l,
    PluginAktion aktion,
    WerkzeugAufruf aufruf,
    Future<void> abbruch,
  ) async {
    final antwort = await _aktionBei(
      l,
      aktion.kennung,
      profil: aufruf.profil,
      token: aufruf.token,
      abbruch: abbruch,
    );
    if (antwort.isError) {
      throw PluginErgebnisFehler(antwort.text.isEmpty ? 'Das Plugin meldet einen Fehler.' : antwort.text);
    }
    return antwort.text.isEmpty ? 'Die Aktion „${aktion.text}“ wurde ausgeführt.' : antwort.text;
  }

  /// Der Aufruf mit seinem Token an der Adresse der App, und was zurückkommt,
  /// durch die Datenschutzprüfung: die Antwort und der Text eines
  /// Werkzeugfehlers des Plugins.
  Future<String> _mitToken(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf, {
    required Duration zeitgrenze,
    required Future<String> Function(Future<void> abbruch) f,
  }) async {
    final zeitAbbruch = Completer<void>();
    AngemeldeterAufruf? angemeldet;
    final uhr = AufrufUhr(
      frist: zeitgrenze,
      beiAblauf: () {
        if (!zeitAbbruch.isCompleted) zeitAbbruch.complete();
        angemeldet?.ende();
      },
      jetzt: _jetzt,
      timer: _timer,
    );
    angemeldet = _offenAdresse()?.aufrufAnmelden(kurzname, aufruf, uhr: uhr);
    final wirksamerAbbruch = Future.any<void>([aufruf.abbruch, zeitAbbruch.future]);
    bool? warnungGesendet;
    bool kennzeichnen() => _hatKennzeichnung(angemeldet, warnungGesendet: warnungGesendet);
    String gekennzeichnet(String text) =>
        _gekennzeichnet(plugin, angemeldet, text, warnungGesendet: warnungGesendet);

    try {
      final String text;
      try {
        text = await f(wirksamerAbbruch);
        uhr.stoppen();
      } on PluginErgebnisFehler catch (x) {
        uhr.stoppen();
        final bereinigt = _ablage?.geheimnisseEntfernen(kurzname, x.meldung) ?? x.meldung;
        await _pruefen(kurzname, plugin, aufruf, bereinigt, gekennzeichnet, (g) => warnungGesendet = g);
        if (bereinigt == x.meldung && !kennzeichnen()) rethrow;
        throw PluginErgebnisFehler(gekennzeichnet(bereinigt));
      } on MoodleFehler catch (x) {
        if (uhr.abgelaufen) {
          throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet, warnungGesendet: warnungGesendet);
        }
        if (!kennzeichnen()) rethrow;
        throw MoodleFehler(gekennzeichnet(x.meldung));
      } catch (_) {
        if (uhr.abgelaufen) {
          throw _zeitgrenzeFehler(aufruf, plugin, zeitgrenze, angemeldet, warnungGesendet: warnungGesendet);
        }
        rethrow;
      }
      final bereinigt = _ablage?.geheimnisseEntfernen(kurzname, text) ?? text;
      await _pruefen(kurzname, plugin, aufruf, bereinigt, gekennzeichnet, (g) => warnungGesendet = g);
      return gekennzeichnet(bereinigt);
    } finally {
      uhr.stoppen();
      angemeldet?.ende();
    }
  }

  /// Prüft [text] auf Namen und Pfade des Plugins. Bei einem Treffer wartet
  /// der Aufruf auf die Entscheidung der Lehrkraft (Datenschutzwarnung, E36).
  Future<void> _pruefen(
    String kurzname,
    String plugin,
    WerkzeugAufruf aufruf,
    String text,
    String Function(String) kennzeichnen,
    void Function(bool gesendet) automatisch,
  ) async {
    final lehrkraft = aufruf.kontext?.moodle.lehrkraftNamen ?? const <String>[];
    if (lehrkraft.isNotEmpty) _pruefung.namenHinzufuegen(kurzname, lehrkraft, herkunft: Herkunft.lehrkraft);
    final funde = await _pruefung.pruefenAsync(kurzname, [text]);
    if (funde.isEmpty) return;
    final kontext = aufruf.kontext;
    final protokoll = kontext?.protokoll ?? _protokoll;
    final ausgang = kontext == null
        ? DatenschutzAusgang.sperren
        : await kontext.datenschutzwarnung(
            warnung: Datenschutzwarnung(plugin: plugin, werkzeug: aufruf.name, funde: funde, kurzname: kurzname),
            abbruch: aufruf.abbruch,
            aufrufer: 'Plugin „$plugin“',
          );
    final gesendet = ausgang.gesendet;
    if (ausgang.automatisch) automatisch(gesendet);
    protokoll.eintrag(
      gesendet ? Art.info : Art.gesperrt,
      'Plugin „$plugin“, Werkzeug ${aufruf.name}: Datenschutzwarnung, ${funde.length} Treffer, '
      '${gesendet ? 'trotzdem gesendet' : 'gesperrt'}${ausgang.automatisch ? ' (automatisch, ohne Lehrkraft)' : ''}',
    );
    if (gesendet) return;
    throw MoodleFehler(kennzeichnen(gesperrtText(plugin, aufruf.name)));
  }

  Future<String> _aufrufenBei(LaufendesPlugin l, WerkzeugAufruf aufruf, Future<void> abbruch) async {
    String text() => absturzText(l.eintrag, forUpdate: l.endedForUpdate);
    try {
      return await Future.any([
        l.verbindung.aufrufen(aufruf, abbruch: abbruch),
        l.abgestuerzt.future.then<String>((_) => throw MoodleFehler(text())),
      ]);
    } on MoodleFehler {
      rethrow;
    } catch (x) {
      final weg = await l.abgestuerzt.future
          .then((_) => true)
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (weg) throw MoodleFehler(text());
      if (l.verbindung.sessionChanged(x)) throw MoodleFehler(sessionChangedText(l.eintrag.anzeigename));
      rethrow;
    }
  }

  Future<AktionAntwort> _aktionBei(
    LaufendesPlugin l,
    String kennung, {
    required Profil profil,
    required String token,
    required Future<void> abbruch,
  }) async {
    String text() => absturzText(l.eintrag, forUpdate: l.endedForUpdate);
    try {
      return await Future.any([
        l.verbindung.aktionAusloesen(kennung: kennung, profil: profil, token: token, abbruch: abbruch),
        l.abgestuerzt.future.then<AktionAntwort>((_) => throw MoodleFehler(text())),
      ]);
    } on MoodleFehler {
      rethrow;
    } catch (x) {
      final weg = await l.abgestuerzt.future
          .then((_) => true)
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (weg) throw MoodleFehler(text());
      if (l.verbindung.sessionChanged(x)) throw MoodleFehler(sessionChangedText(l.eintrag.anzeigename));
      rethrow;
    }
  }
}
