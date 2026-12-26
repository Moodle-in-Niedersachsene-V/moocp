// Passwort- und Startversuchs-Zustand je Profil (E7, E32, E40):
// - höchstens ein automatischer Versuch je Profil beim Start
// - Sperre für im selben Lauf abgelehnte Passwörter
// - Verwerfen nur bei unverändertem (Benutzer, Passwort, Instanzadresse)-Tripel
// - Hintergrund-Passwortversuch und Merken unklarer Ausgänge

import 'dart:async';

import '../anmeldedaten.dart';
import '../moodle/moodle_zugang.dart';
import '../plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import '../profil.dart';
import '../protokoll.dart';
import 'ports.dart';
import 'typen.dart';

/// Hält den Zustand automatischer Startversuche sowie abgelehnter, unklarer und
/// nicht löschbarer gespeicherter Passwörter je [Instanz].
class PasswortZustand {
  PasswortZustand(this.speicher);

  static const otherAddressHint =
      'Das gespeicherte Passwort gehört zu einer anderen Adresse; bitte das Passwort eingeben.';

  static const rejectedPasswordText =
      'Moodle hat das gespeicherte Passwort abgelehnt; bitte das aktuelle Passwort eingeben.';

  static String discardFailedText(Object error) =>
      'Das abgelehnte Passwort ließ sich nicht verwerfen und ginge beim '
      'nächsten Start wieder an Moodle. Bitte den Haken „Anmeldedaten speichern“ entfernen.'
      '${error is SchluesselbundFehler ? ' ${error.meldung}' : ''}';

  final AnmeldedatenSpeicher speicher;

  /// Profile, an die in diesem Lauf schon automatisch ein gespeichertes
  /// Passwort oder eine SSO-Wiederherstellung gesendet wurde oder wird.
  final _beansprucht = <Instanz>{};

  /// Der laufende Versuch der Startrunde je Profil.
  final _startVersuche = <Instanz, Future<void>>{};

  /// Das Passwort, das Moodle in diesem Lauf abgelehnt hat, je Profil (E7).
  final _abgelehnt = <Instanz, String>{};

  /// Profile, deren abgelehntes Passwort sich gar nicht verwerfen ließ (#423).
  final _discardFailed = <Instanz, Object>{};

  /// Das gespeicherte Passwort mit unklarem Ausgang in diesem Lauf je Profil.
  final _unklar = <Instanz, String>{};

  /// Zuletzt begonnenes Speichern von Anmeldedaten; vor dem Beenden abwarten.
  Future<void>? _anmeldedatenSpeichern;

  bool istBeansprucht(Instanz instanz) => _beansprucht.contains(instanz);
  bool beanspruchen(Instanz instanz) => _beansprucht.add(instanz);

  Future<void>? laufenderStartVersuch(Instanz instanz) => _startVersuche[instanz];
  bool hatLaufendenStartVersuch(Instanz instanz) => _startVersuche.containsKey(instanz);

  void startVersuchMerken(Instanz instanz, Future<void> versuch) {
    _startVersuche[instanz] = versuch;
    unawaited(versuch.whenComplete(() => _startVersuche.remove(instanz)));
  }

  bool istAbgelehnt(Instanz instanz, String passwort) => _abgelehnt[instanz] == passwort;
  bool istUnklar(Instanz instanz, String passwort) => _unklar[instanz] == passwort;
  void alsUnklarMerken(Instanz instanz, String passwort) => _unklar[instanz] = passwort;

  Object? verwerfenFehlerFuer(Instanz instanz) => _discardFailed[instanz];
  bool verwerfenFehlerEntfernen(Instanz instanz) => _discardFailed.remove(instanz) != null;

  void nachErfolgZuruecksetzen(Instanz instanz) {
    _abgelehnt.remove(instanz);
    _unklar.remove(instanz);
  }

  Anmeldedaten ohneAbgelehntes(Instanz instanz, Anmeldedaten d) =>
      d.passwort != null && _abgelehnt[instanz] == d.passwort ? Anmeldedaten(d.merken, d.benutzer, null) : d;

  ({AnmeldeAuftrag auftrag, String? instanzadresse}) gespeicherterAuftrag(
    Instanz instanz,
    Profil zielProfil,
    Anmeldedaten d,
  ) =>
      (
        auftrag: AnmeldeAuftrag(
          instanz: instanz,
          profil: zielProfil,
          adresse: zielProfil.adresse,
          benutzer: d.benutzer!.trim(),
          passwort: d.passwort!,
          merken: d.merken,
        ),
        instanzadresse: d.instanzadresse,
      );

  /// Protokolliert, warum kein gespeichertes Passwort verwendet wird, und
  /// liefert bei [sichtbar] den zugehörigen Hinweis für das Fenster.
  LoginMessage? gespeicherteDatenOhnePasswortMelden(Instanz instanz, Anmeldedaten d, {required bool sichtbar}) {
    final pLog = instanz.dienst.protokoll;
    if (d.instanzHinweis case final hint?) {
      pLog.eintrag(
        Art.anmeldung,
        'Gespeichertes Passwort nicht verwendet: Adresse passt nicht zur gespeicherten Instanzadresse -- bitte in der App anmelden',
      );
      return sichtbar ? LoginMessage.info(hint) : null;
    }
    if (d.speicherProblem case final problem?) {
      pLog.eintrag(Art.anmeldung, 'Gespeichertes Passwort nicht gelesen: $problem');
      return sichtbar ? LoginMessage.warning(problem) : null;
    }
    final hinweis = _missingPasswordMessage(instanz, d);
    if (!sichtbar || hinweis != null) {
      pLog.eintrag(
        Art.anmeldung,
        'Kein gespeichertes Passwort (nicht lesbar oder verworfen) -- bitte in der App anmelden',
      );
    }
    return sichtbar ? hinweis : null;
  }

  LoginMessage? _missingPasswordMessage(Instanz instanz, Anmeldedaten d) {
    final error = _discardFailed[instanz];
    if (error != null) return LoginMessage.warning(discardFailedText(error));
    if (_abgelehnt.containsKey(instanz)) return const LoginMessage.info(rejectedPasswordText);
    final hint = d.missingPasswordHint;
    return hint == null ? null : LoginMessage.info(hint);
  }

  /// Verwirft ein von Moodle abgelehntes gespeichertes Passwort an genau einer
  /// Stelle (Start, Profilwechsel, manuelles Anmelden mit gespeichertem
  /// Passwort, stille Neuanmeldung): sperrt es für diesen Lauf, löscht nur
  /// bei unverändertem Tripel (E7, E40) und meldet Speicherfehler (#423).
  Future<({bool verworfen, Object? fehler})> passwortVerwerfen({
    required Instanz instanz,
    required Profil profil,
    required String adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  }) async {
    _abgelehnt[instanz] = passwort;
    final pLog = instanz.dienst.protokoll;
    try {
      final verworfen = await speicher.passwortVerwerfenWennGleich(
        kennung: profil.kennung,
        adresse: adresse,
        benutzer: benutzer,
        passwort: passwort,
        instanzadresse: instanzadresse,
      );
      if (verworfen) {
        pLog.eintrag(
          Art.anmeldung,
          'Gespeichertes Passwort verworfen: Moodle hat es abgelehnt -- kein weiterer Versuch damit',
        );
      }
      return (verworfen: verworfen, fehler: null);
    } catch (e) {
      pLog.eintrag(
        Art.fehler,
        'Gespeichertes Passwort nicht verworfen: Speicher nicht erreichbar (${e.runtimeType})',
      );
      _discardFailed[instanz] = e;
      return (verworfen: false, fehler: e);
    }
  }

  /// Führt den einmaligen automatischen Startversuch für ein Profil im
  /// Hintergrund aus (E7, E32).
  Future<void> hintergrundPasswortVersuch(Instanz instanz, Profil zielProfil, Anmeldedaten d) async {
    final pLog = instanz.dienst.protokoll;
    final benutzer = d.benutzer!;
    final passwort = d.passwort!;
    try {
      await instanz.moodle.anmelden(
        zielProfil.adresse,
        benutzer,
        passwort,
        erwarteteInstanzadresse: d.instanzadresse,
      );
    } on MoodleNichtErreichbar {
      pLog.eintrag(Art.fehler, 'Anmeldung beim Start: Moodle nicht erreichbar -- im Profil „Anmelden“ versucht es erneut');
    } on MoodleAnmeldungAbgelehnt {
      await passwortVerwerfen(
        instanz: instanz,
        profil: zielProfil,
        adresse: zielProfil.adresse,
        benutzer: benutzer,
        passwort: passwort,
        instanzadresse: d.instanzadresse,
      );
    } catch (e) {
      _unklar[instanz] = passwort;
      pLog.eintrag(Art.fehler, 'Anmeldung beim Start fehlgeschlagen (${e.runtimeType})');
    }
  }

  /// Führt eine Passwort-Anmeldung (manuell oder automatisch aus dem Speicher)
  /// aus, prüft Sperren und unklare Ausgänge (E7), speichert bei Erfolg neue
  /// Anmeldedaten und verwirft abgelehnte gespeicherte Passwörter.
  Future<({LoginMessage? meldung, bool feldLeeren})> anmeldenAusfuehren({
    required AnmeldeAuftrag auftrag,
    required String? erwarteteInstanzadresse,
    required bool ausSpeicher,
    required bool automatisch,
    required Protokoll protokoll,
  }) async {
    final moodle = auftrag.instanz.moodle;
    final zielProfil = auftrag.profil;
    final zielAdresse = auftrag.adresse;
    final zielBenutzer = auftrag.benutzer;
    final zielPasswort = auftrag.passwort;
    final zielMerken = auftrag.merken;

    var feldLeeren = true;
    var gesendet = false;
    LoginMessage? meldung;
    try {
      if (ausSpeicher && istAbgelehnt(auftrag.instanz, zielPasswort)) {
        throw const _NichtGesendet(abgelehnt: true);
      }
      if (automatisch) {
        if (hatLaufendenStartVersuch(auftrag.instanz) ||
            istUnklar(auftrag.instanz, zielPasswort) ||
            moodle.angemeldet) {
          throw const _NichtGesendet(abgelehnt: false);
        }
        beanspruchen(auftrag.instanz);
      }
      gesendet = true;
      await moodle.anmelden(
        zielAdresse,
        zielBenutzer,
        zielPasswort,
        erwarteteInstanzadresse: erwarteteInstanzadresse,
      );
      final bestaetigteInstanz = moodle.instanz!.anzeige;

      meldung = const LoginMessage.success('Angemeldet.');
      nachErfolgZuruecksetzen(auftrag.instanz);

      if (zielMerken && !automatisch) {
        try {
          await speichernStarten(
            benutzer: zielBenutzer,
            passwort: zielPasswort,
            kennung: zielProfil.kennung,
            adresse: zielAdresse,
            instanzadresse: bestaetigteInstanz,
          );
          verwerfenFehlerEntfernen(auftrag.instanz);
          protokoll.eintrag(
            Art.anmeldung,
            speicher.testzugangAktivFuer(zielProfil.copyWith(adresse: zielAdresse))
                ? 'Testzugang aus Datei: Anmeldedaten werden nicht gespeichert'
                : 'Anmeldedaten gespeichert (Passwort ${Anmeldedaten.schutz})',
          );
        } catch (e) {
          meldung = LoginMessage.warning(
            'Angemeldet. Die Anmeldedaten konnten nicht gespeichert werden '
            '(${e.runtimeType}).${e is SchluesselbundFehler ? ' ${e.meldung}' : ''}',
          );
          final discardError = verwerfenFehlerFuer(auftrag.instanz);
          if (discardError != null) {
            meldung = LoginMessage.append(meldung, discardFailedText(discardError), LoginMessageKind.warning);
          }
        }
      }
    } on _NichtGesendet catch (e) {
      if (e.abgelehnt) {
        meldung = const LoginMessage.error('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.');
      } else {
        feldLeeren = false;
      }
    } on MoodleNichtErreichbar catch (e) {
      meldung = LoginMessage.warning('${e.meldung} „Anmelden" versucht es erneut.');
      feldLeeren = false;
    } on MoodleAnmeldungAbgelehnt catch (e) {
      meldung = LoginMessage.error(e.meldung);
      if (ausSpeicher) {
        final r = await passwortVerwerfen(
          instanz: auftrag.instanz,
          profil: zielProfil,
          adresse: zielAdresse,
          benutzer: zielBenutzer,
          passwort: zielPasswort,
          instanzadresse: erwarteteInstanzadresse,
        );
        if (r.verworfen) {
          meldung = LoginMessage.append(
            meldung,
            'Das gespeicherte Passwort ist verworfen; bitte das neue eingeben.',
            LoginMessageKind.error,
          );
        } else if (r.fehler != null) {
          meldung = LoginMessage.append(meldung, discardFailedText(r.fehler!), LoginMessageKind.warning);
        }
      }
    } on MoodleFehler catch (e) {
      meldung = LoginMessage.error(e.meldung);
      if (ausSpeicher && gesendet) alsUnklarMerken(auftrag.instanz, zielPasswort);
    } catch (e) {
      meldung = LoginMessage.error('Anmeldung fehlgeschlagen (${e.runtimeType}).');
      if (ausSpeicher && gesendet) alsUnklarMerken(auftrag.instanz, zielPasswort);
    }
    return (meldung: meldung, feldLeeren: feldLeeren);
  }

  /// Schaltet „Anmeldedaten speichern“ im Speicher um und räumt eine offene
  /// Verwerfen-Warnung auf, wenn der Haken entfernt wurde (#422, #423).
  Future<({bool flagWritten, String? problem, bool warningCleared})> merkenUmstellen({
    required Instanz instanz,
    required Profil profil,
    required bool an,
    required Protokoll protokoll,
  }) async {
    var flagWritten = false;
    String? problem;
    try {
      await speicher.merkenSetzen(
        an,
        kennung: profil.kennung,
        adresse: profil.adresse,
        onFlagWritten: () => flagWritten = true,
      );
      protokoll.eintrag(
        Art.anmeldung,
        an
            ? 'Anmeldedaten werden bei der nächsten erfolgreichen Anmeldung gespeichert'
            : 'Gespeicherte Anmeldedaten gelöscht',
      );
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
      final grund = e is SchluesselbundFehler ? ' ${e.meldung}' : '';
      if (flagWritten) {
        problem = 'Haken entfernt: Die gespeicherten Anmeldedaten werden nicht mehr verwendet. '
            'Das Passwort ließ sich aber nicht löschen.$grund';
      } else {
        problem = an
            ? 'Der Haken ließ sich nicht speichern; die Anmeldedaten werden nicht gespeichert. Bitte noch einmal versuchen.$grund'
            : 'Der Haken ließ sich nicht entfernen; die gespeicherten Anmeldedaten bleiben bestehen. Bitte noch einmal versuchen.$grund';
      }
    }
    final warningCleared = !an && (problem == null || flagWritten) && verwerfenFehlerEntfernen(instanz);
    return (flagWritten: flagWritten, problem: problem, warningCleared: warningCleared);
  }

  /// Startet das Speichern der Anmeldedaten und merkt das Future zum Abwarten
  /// beim Beenden.
  Future<void> speichernStarten({
    required String benutzer,
    required String passwort,
    required String kennung,
    required String adresse,
    required String instanzadresse,
  }) {
    final speichern = _anmeldedatenSpeichern = speicher.speichern(
      benutzer,
      passwort,
      kennung: kennung,
      adresse: adresse,
      instanzadresse: instanzadresse,
    );
    return speichern;
  }

  /// Wartet kurz auf laufende Speicher-Vorgänge vor dem Schließen des Fensters.
  Future<void> speichernVorBeendenAbwarten() async {
    try {
      await _anmeldedatenSpeichern?.timeout(const Duration(seconds: 5));
      await speicher.vorgaengeAbwarten().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Fehler stehen schon bei der Anmeldung; hier zählt nur das Warten.
    }
  }
}

/// Ein Passwort, das nicht gesendet wurde: Moodle hat es in diesem Lauf schon
/// abgelehnt ([abgelehnt]), oder eine automatische Anmeldung darf gerade nicht
/// senden.
class _NichtGesendet implements Exception {
  const _NichtGesendet({required this.abgelehnt});
  final bool abgelehnt;
}
