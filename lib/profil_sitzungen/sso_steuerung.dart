// SSO-Sitzungssteuerung je Profil (E41): Wiederherstellen, Festhalten,
// Browser-Anmeldung mit Abbruch sowie Ablauf-Rückfragen.

import 'dart:async';

import '../anmeldedaten.dart' show AnbieterZugang;
import '../freigabe.dart';
import '../moodle/anmelde_browser_gesteuert.dart';
import '../moodle/ausfuellhilfe.dart';
import '../moodle/moodle_zugang.dart';
import '../moodle/selbstanmeldung.dart';
import '../moodle/sso_anmeldung.dart' show SsoStand;
import '../plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import '../profil.dart';
import '../protokoll.dart';
import 'passwort_zustand.dart';
import 'ports.dart';
import 'typen.dart';

/// Verwaltet den SSO-Zustand aller Profile: gespeicherte Sitzungen, Hinweise,
/// laufende Speicher-Vorgänge und den Lebenszyklus der Browser-Anmeldung (E41).
class SsoSteuerung {
  SsoSteuerung({
    required this.speicher,
    required this.rueckfragen,
    required this.passwortZustand,
  });

  final AnmeldedatenSpeicher speicher;
  final SitzungsRueckfragen rueckfragen;
  final PasswortZustand passwortZustand;

  /// Letzter Hinweis und letztes begonnene Speichern einer SSO-Sitzung (E41).
  final _sitzungHinweis = <Instanz, String>{};
  final _sitzungSpeichern = <Instanz, Future<String?>>{};

  Completer<void>? _ssoAbbruch;
  Completer<void>? _ssoZu;

  /// Laufende Selbstanmeldungen (E41), höchstens eine je Profil.
  final _selbst = <Instanz, ({Completer<void> abbruch, Future<bool?> ergebnis})>{};

  bool get laeuft => _ssoAbbruch != null;

  bool selbstLaeuft(Instanz instanz) => _selbst.containsKey(instanz);
  bool get irgendeineSelbstLaeuft => _selbst.isNotEmpty;

  /// Bricht die Selbstanmeldung von [instanz] ab und wartet, bis ihr Browser zu
  /// ist.
  Future<void> selbstBeenden(Instanz instanz) async {
    final s = _selbst[instanz];
    if (s == null) return;
    if (!s.abbruch.isCompleted) s.abbruch.complete();
    await s.ergebnis;
  }

  String? hinweisFuer(Instanz instanz) => _sitzungHinweis[instanz];
  void hinweisEntfernen(Instanz instanz) => _sitzungHinweis.remove(instanz);

  Future<void> speichernAbwarten(Instanz instanz) async {
    await _sitzungSpeichern[instanz];
  }

  Future<String?> speichernAbwartenMitFrist(Instanz instanz, Duration frist) async =>
      _sitzungSpeichern[instanz]?.timeout(
        frist,
        onTimeout: () => 'Die gespeicherte Anmeldung ist noch nicht gelöscht.',
      );

  void abbrechen() {
    final a = _ssoAbbruch;
    if (a != null && !a.isCompleted) a.complete();
  }

  /// Bricht laufende SSO-Anmeldungen vor dem Leeren des Arbeitsordners ab.
  Future<void> vorBeendenAbbrechen() async {
    final sso = _ssoZu;
    if (sso == null && _selbst.isEmpty) return;
    abbrechen();
    await Future.wait([
      ?sso?.future,
      for (final i in [..._selbst.keys]) selbstBeenden(i),
    ]).timeout(const Duration(seconds: 8), onTimeout: () => const []);
  }

  /// Meldet [instanz] ohne Zutun der Lehrkraft an, wenn ihr Haken gesetzt und
  /// nichts gesperrt ist (E41). Null: kein Versuch; sonst, ob er gelang. Zwei
  /// Auslöser zugleich teilen sich denselben Versuch.
  Future<bool?> selbstAnmelden(Instanz instanz, {required void Function() beginnt}) {
    final laufend = _selbst[instanz];
    if (laufend != null) return laufend.ergebnis;
    final abbruch = Completer<void>();
    // Erst eintragen, dann beginnen: So trifft jeder Abbruch diesen Versuch.
    final ergebnis = Completer<bool?>();
    _selbst[instanz] = (abbruch: abbruch, ergebnis: ergebnis.future);
    unawaited(
      _selbstVersuch(instanz, abbruch.future, beginnt).catchError((Object e) {
        instanz.dienst.protokoll.eintrag(Art.fehler, 'Selbstanmeldung fehlgeschlagen (${e.runtimeType})');
        return false;
      }).then((gelungen) {
        _selbst.remove(instanz);
        ergebnis.complete(gelungen);
      }),
    );
    return ergebnis.future;
  }

  Future<bool?> _selbstVersuch(Instanz instanz, Future<void> abbruch, void Function() beginnt) async {
    var abgebrochen = false;
    unawaited(abbruch.then((_) => abgebrochen = true));
    final p = instanz.dienst.profil;
    final log = instanz.dienst.protokoll;
    if (p.anmeldeart != Anmeldeart.sso || p.adresse.isEmpty || instanz.moodle.angemeldet) return null;
    final stand = await speicher.anbieterStand(kennung: p.kennung, adresse: p.adresse);
    if (stand == null || !stand.automatik) return null;
    if (stand.ruht) {
      log.eintrag(Art.anmeldung, 'Selbstanmeldung ruht, bis Sie sich selbst im Browser angemeldet haben');
      return null;
    }
    final z = await speicher.anbieterLaden(kennung: p.kennung, adresse: p.adresse);
    final herkunft = z?.herkunft;
    final knopf = z?.knopf;
    if (z == null || herkunft == null || knopf == null || abgebrochen) return null;
    beginnt();
    log.eintrag(Art.anmeldung, 'Selbstanmeldung gestartet');
    instanz.moodle.ssoAufrechterhalten = p.anmeldungAufrechterhalten;
    final starter = rueckfragen.ssoStarter?.call(instanz) ??
        GesteuerterAnmeldeStarter(
          arbeitsordner: instanz.dienst.arbeitsordner,
          protokoll: log,
          ohneFenster: true,
        );
    try {
      await instanz.moodle.ssoAnmelden(
        p.adresse,
        starter: starter,
        abbruch: abbruch,
        selbst: SelbstAuftrag(
          benutzer: z.benutzer,
          passwort: z.passwort,
          herkunft: herkunft,
          knopf: knopf,
          vorDemPasswort: () => speicher.anbieterRuhe(true, kennung: p.kennung, adresse: p.adresse),
          meldung: (text) => log.eintrag(Art.anmeldung, text),
          frist: rueckfragen.selbstFrist ?? selbstFristStandard,
        ),
      );
    } on MoodleFehler {
      // Grund steht schon im Protokoll.
      return false;
    }
    await _ruheAufheben(instanz, p.adresse);
    return true;
  }

  /// Nach jeder gelungenen Anmeldung im Browser darf die Selbstanmeldung wieder.
  Future<void> _ruheAufheben(Instanz instanz, String adresse) async {
    try {
      await speicher.anbieterRuhe(false, kennung: instanz.dienst.profil.kennung, adresse: adresse);
    } catch (e) {
      instanz.dienst.protokoll.eintrag(Art.fehler, 'Selbstanmeldung: Sperre nicht aufgehoben (${e.runtimeType})');
    }
  }

  /// Stellt eine gespeicherte SSO-Sitzung im Hintergrund wieder her (höchstens
  /// ein Startversuch je Profil).
  Future<void> hintergrundVersuch(Instanz instanz) async {
    if (!passwortZustand.beanspruchen(instanz)) return;
    final versuch = sitzungWiederherstellen(instanz).then((hinweis) {
      if (hinweis != null) {
        _sitzungHinweis[instanz] = hinweis;
      } else {
        _sitzungHinweis.remove(instanz);
      }
    });
    passwortZustand.startVersuchMerken(instanz, versuch);
    await versuch;
  }

  /// Wartet auf einen laufenden Startversuch für [instanz] oder startet eine
  /// einmalige SSO-Wiederherstellung für das sichtbare Profil.
  Future<void> sichtbarenStartAusfuehren(Instanz instanz, {required void Function() beginnt}) async {
    final laufend = passwortZustand.laufenderStartVersuch(instanz);
    if (laufend != null) {
      await laufend;
      return;
    }
    passwortZustand.beanspruchen(instanz);
    final versuch = () async {
      final hinweis = await sitzungWiederherstellen(instanz, beginnt: beginnt);
      if (hinweis != null) {
        _sitzungHinweis[instanz] = hinweis;
      } else {
        _sitzungHinweis.remove(instanz);
      }
    }();
    passwortZustand.startVersuchMerken(instanz, versuch);
    await versuch;
  }

  Future<String?> sitzungWiederherstellen(Instanz instanz, {void Function()? beginnt}) async {
    final p = instanz.dienst.profil;
    final pLog = instanz.dienst.protokoll;
    if (instanz.moodle.anmeldungBesteht) return null;
    if (p.anmeldeart != Anmeldeart.sso || !p.anmeldungAufrechterhalten) {
      return sitzungFesthaltenRoh(instanz, null);
    }
    final anmeldeStand = instanz.moodle.anmeldeStand;
    final SsoStand? stand;
    try {
      if (!await speicher.sitzungVorhanden(kennung: p.kennung, adresse: p.adresse)) return null;
      beginnt?.call();
      stand = await speicher.sitzungLaden(kennung: p.kennung, adresse: p.adresse);
    } catch (e) {
      pLog.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht gelesen (${e.runtimeType})');
      final grund = e is SchluesselbundFehler ? ' ${e.meldung}' : '';
      return 'Die gespeicherte Anmeldung ließ sich nicht lesen; bitte im Browser anmelden.$grund';
    }
    final jetzt = instanz.dienst.profil;
    if (stand == null ||
        jetzt.anmeldeart != Anmeldeart.sso ||
        !jetzt.anmeldungAufrechterhalten ||
        jetzt.adresse != p.adresse ||
        instanz.moodle.anmeldeStand != anmeldeStand) {
      return null;
    }
    instanz.moodle.ssoAufrechterhalten = true;
    pLog.eintrag(Art.anmeldung, 'Melde mit der gespeicherten SSO-Sitzung an');
    try {
      if (await instanz.moodle.ssoWiederherstellen(p.adresse, stand.cookies)) return null;
    } on NichtAngemeldet {
      return null;
    } catch (e) {
      pLog.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht geprüft (${e.runtimeType}), sie bleibt gespeichert');
      return 'Moodle war nicht erreichbar. Die Anmeldung bleibt gespeichert; '
          'ein Profilwechsel oder der nächste Start versucht es erneut.';
    }
    pLog.eintrag(Art.anmeldung, 'Gespeicherte SSO-Sitzung abgelaufen, gelöscht');
    return await sitzungFesthaltenRoh(instanz, null) ??
        'Die gespeicherte Anmeldung ist abgelaufen; bitte im Browser neu anmelden.';
  }

  Future<String?> sitzungFesthaltenRoh(Instanz instanz, SsoStand? stand) async {
    final p = instanz.dienst.profil;
    try {
      await (stand == null
          ? speicher.sitzungLoeschen(kennung: p.kennung, adresse: p.adresse)
          : speicher.sitzungSpeichern(stand, kennung: p.kennung, adresse: p.adresse));
      return null;
    } catch (e) {
      final was = stand == null ? 'gelöscht' : 'gespeichert';
      instanz.dienst.protokoll.eintrag(Art.fehler, 'SSO-Sitzung nicht $was: Speicher nicht erreichbar (${e.runtimeType})');
      final grund = e is SchluesselbundFehler ? ' ${e.meldung}' : '';
      return stand == null
          ? 'Die gespeicherte Anmeldung ließ sich nicht löschen; sie wird nicht mehr verwendet.$grund'
          : 'Die Anmeldung wird nicht gespeichert: Nach einem Neustart melden Sie sich neu an.$grund';
    }
  }

  void sitzungFesthalten(
    Instanz instanz,
    SsoStand? stand, {
    required void Function(Instanz instanz, String hinweis) aufNeuerHinweis,
  }) {
    _sitzungSpeichern[instanz] = sitzungFesthaltenRoh(instanz, stand).then((hinweis) {
      if (hinweis == null) {
        _sitzungHinweis.remove(instanz);
        return null;
      }
      final neu = _sitzungHinweis[instanz] != hinweis;
      _sitzungHinweis[instanz] = hinweis;
      if (neu) aufNeuerHinweis(instanz, hinweis);
      return hinweis;
    });
  }

  /// Richtet den Abbruch-/Abschluss-Zustand für einen Browser-Lauf ein und
  /// gibt den Abbruch-Future sowie das Aufräum-Callback zurück.
  ({Future<void> abbruch, void Function() abschliessen}) browserLaufBeginnen() {
    final abbruch = _ssoAbbruch = Completer<void>();
    final zu = _ssoZu = Completer<void>();
    return (
      abbruch: abbruch.future,
      abschliessen: () {
        _ssoAbbruch = null;
        _ssoZu = null;
        if (!zu.isCompleted) zu.complete();
      },
    );
  }

  /// Öffnet den Browser für die Anmeldung von [instanz] an [zielAdresse].
  Future<void> browserAnmelden(Instanz instanz, String zielAdresse, {required Future<void> abbruch}) async {
    final hilfe = await _ausfuellAuftrag(instanz, zielAdresse);
    final ausfuellen = hilfe?.auftrag;
    final starter = rueckfragen.ssoStarter?.call(instanz) ??
        GesteuerterAnmeldeStarter(
          arbeitsordner: instanz.dienst.arbeitsordner,
          protokoll: instanz.dienst.protokoll,
        );
    await instanz.moodle.ssoAnmelden(zielAdresse, starter: starter, abbruch: abbruch, ausfuellen: ausfuellen);
    await hilfe?.knopfMerken();
    await _ruheAufheben(instanz, zielAdresse);
  }

  /// Hinterlegt die Zugangsdaten beim Anbieter. Liefert einen Fehlertext oder
  /// null.
  Future<String?> anbieterHinterlegen(
    Instanz instanz,
    Profil p,
    String adresse,
    String benutzer,
    String passwort,
  ) async {
    final log = instanz.dienst.protokoll;
    try {
      final gespeichert = await speicher.anbieterSpeichern(
        (benutzer: benutzer, passwort: passwort, herkunft: null, knopf: null),
        kennung: p.kennung,
        adresse: adresse,
      );
      if (!gespeichert) return 'Hier wird nichts gespeichert (Testbetrieb oder zweite Instanz).';
      log.eintrag(Art.anmeldung, 'Ausfüllhilfe: Zugangsdaten gespeichert');
      return null;
    } catch (e) {
      log.eintrag(Art.fehler, 'Ausfüllhilfe: nicht gespeichert (${e.runtimeType})');
      return e is SchluesselbundFehler ? 'Nicht gespeichert. ${e.meldung}' : 'Die Zugangsdaten ließen sich nicht speichern.';
    }
  }

  Future<String?> anbieterEntfernen(Instanz instanz, Profil p) async {
    await selbstBeenden(instanz);
    try {
      await speicher.anbieterLoeschen(kennung: p.kennung, adresse: p.adresse);
      return null;
    } catch (e) {
      instanz.dienst.protokoll.eintrag(Art.fehler, 'Ausfüllhilfe: nicht gelöscht (${e.runtimeType})');
      return 'Die gespeicherten Zugangsdaten ließen sich nicht löschen.';
    }
  }

  Future<String?> selbstHaken(Instanz instanz, Profil p, String adresse, bool an) async {
    try {
      if (!an) await selbstBeenden(instanz);
      await speicher.anbieterAutomatik(an, kennung: p.kennung, adresse: adresse);
      return null;
    } catch (e) {
      instanz.dienst.protokoll.eintrag(Art.fehler, 'Selbstanmeldung: Haken nicht gespeichert (${e.runtimeType})');
      return 'Die Einstellung ließ sich nicht speichern.';
    }
  }

  /// Die Ausfüllhilfe dieser Anmeldung, wenn Zugangsdaten hinterlegt sind
  /// (E41). Ohne lesbaren Speicher meldet die Lehrkraft sich ohne sie an.
  Future<({AusfuellAuftrag auftrag, Future<void> Function() knopfMerken})?> _ausfuellAuftrag(
    Instanz instanz,
    String zielAdresse,
  ) async {
    final kennung = instanz.dienst.profil.kennung;
    final log = instanz.dienst.protokoll;
    final AnbieterZugang? z;
    try {
      z = await speicher.anbieterLaden(kennung: kennung, adresse: zielAdresse);
    } catch (e) {
      log.eintrag(Art.fehler, 'Ausfüllhilfe: Speicher nicht erreichbar (${e.runtimeType})');
      return null;
    }
    if (z == null) return null;
    var herkunft = z.herkunft;
    Future<void> merken(String? knopf) async {
      try {
        await speicher.anbieterMerken(
          (benutzer: z!.benutzer, passwort: z.passwort, herkunft: herkunft, knopf: knopf),
          kennung: kennung,
          adresse: zielAdresse,
        );
      } catch (e) {
        log.eintrag(Art.fehler, 'Ausfüllhilfe: Anmeldeweg nicht gespeichert (${e.runtimeType})');
      }
    }

    final auftrag = AusfuellAuftrag(
      benutzer: z.benutzer,
      passwort: z.passwort,
      herkunft: z.herkunft,
      bestaetigen: (h, ende) => _herkunftBestaetigen(instanz, h, ende),
      // Die Herkunft des Anbieters steht nie im Protokoll (A4, E41).
      merken: (h) {
        herkunft = h;
        return merken(z!.knopf);
      },
      ausgefuellt: () => log.eintrag(Art.anmeldung, 'Ausfüllhilfe: Anmeldeformular ausgefüllt'),
    );
    return (
      auftrag: auftrag,
      // Nur nach einer Anmeldung, in der das Passwort auf dieser Herkunft
      // stand: So gehören Knopf und Rechner zusammen.
      knopfMerken: () async {
        final knopf = auftrag.knopf;
        if (auftrag.passwortAusgefuellt && knopf != null) await merken(knopf);
      },
    );
  }

  Future<bool> _herkunftBestaetigen(Instanz instanz, String herkunft, Future<void> ende) => Freigaben.mitAbbruch(
        ende,
        () => instanz.freigaben.anfragen(
          FreigabeAnfrage(
            titel: 'Zugangsdaten auf dieser Seite ausfüllen?',
            punkte: [
              herkunft,
              'Ist das die Anmeldeseite Ihres Anbieters? Vergleichen Sie die Adresse mit der im Browser.',
              'Ab jetzt füllt moocp Benutzername und Passwort nur auf genau diesem Rechner aus. '
                  'Diesmal senden Sie selbst ab; moocp tut es nur, wenn Sie „moocp meldet sich selbst an“ wählen.',
            ],
            vergleich: const [],
            knopf: 'Hier ausfüllen',
            ablehnen: 'Nicht ausfüllen',
            ohneEntscheidung: 'wird nichts ausgefüllt',
            ab: Bestaetigungen.keine,
          ),
        ),
      );

  /// Löscht gespeicherte Passwort-Zugangsdaten vor dem Wechsel auf SSO (E7,
  /// E41). Scheitert das Löschen, meldet eine schon gelungene Browser-Sitzung
  /// wieder ab und liefert die Warnmeldung.
  Future<String?> passwortFuerSsoLoeschen({
    required Instanz instanz,
    required Profil altesProfil,
    Instanz? nachAnmeldung,
  }) async {
    try {
      await speicher.merkenSetzen(false, kennung: altesProfil.kennung, adresse: altesProfil.adresse);
      instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Gespeicherte Anmeldedaten gelöscht (Anmeldung im Browser)');
      return null;
    } catch (e) {
      instanz.dienst.protokoll.eintrag(
        Art.fehler,
        'Gespeicherte Anmeldedaten nicht gelöscht (${e.runtimeType}): Anmeldeart nicht gewechselt',
      );
      await nachAnmeldung?.moodle.abmeldenInMoodle();
      return [
        'Die gespeicherten Anmeldedaten ließen sich nicht löschen; die Anmeldeart bleibt '
            '„Benutzername und Passwort“.',
        if (nachAnmeldung != null) 'Sie sind wieder abgemeldet.',
        if (e is SchluesselbundFehler) e.meldung,
      ].join(' ');
    }
  }

  Future<bool> warnen(Instanz instanz, Duration rest, Future<void> abbruch) {
    final minuten = rest.inMinutes < 1 ? 1 : rest.inMinutes;
    return Freigaben.mitAbbruch(
      abbruch,
      () => instanz.freigaben.anfragen(
        FreigabeAnfrage(
          titel: 'Moodle-Sitzung läuft bald ab',
          punkte: [
            'Ihre Anmeldung bei Moodle läuft in etwa $minuten ${minuten == 1 ? 'Minute' : 'Minuten'} ab.',
            'Mit „Weiterarbeiten“ verlängert moocp die Sitzung. Sonst müssen Sie sich danach im Browser neu anmelden.',
          ],
          vergleich: const [],
          knopf: 'Weiterarbeiten',
          ablehnen: 'Später',
          ohneEntscheidung: 'wird die Sitzung nicht verlängert',
          ab: Bestaetigungen.keine,
        ),
      ),
    );
  }

  Future<bool> abgelaufenAnfragen(
    Instanz instanz,
    String grund,
    Future<void> erledigt, {
    String titel = 'Sitzung abgelaufen – im Browser anmelden',
  }) =>
      Freigaben.mitAbbruch(
        erledigt,
        () => instanz.freigaben.anfragen(
          FreigabeAnfrage(
            titel: titel,
            punkte: [
              grund,
              'Wartende Aufträge der KI warten bis zu fünf Minuten auf Ihre Anmeldung. '
                  'Der Browser öffnet sich erst, wenn Sie auf „Im Browser anmelden“ klicken.',
            ],
            vergleich: const [],
            knopf: 'Im Browser anmelden',
            ablehnen: 'Später',
            ohneEntscheidung: 'bleiben Sie abgemeldet',
            ab: Bestaetigungen.keine,
          ),
        ),
      );
}
