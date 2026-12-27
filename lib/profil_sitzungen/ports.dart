// Schmale Ports für den sicheren Anmeldedaten-Speicher und Rückfragen der
// Oberfläche oder Umgebung (E7, E26, E32, E41).

import '../anmeldedaten.dart';
import '../moodle/anmelde_browser.dart';
import '../moodle/sso_anmeldung.dart' show SsoStand;
import '../profil.dart';
import '../testzugang.dart';
import 'typen.dart';

/// Port für den sicheren Anmeldedaten- und SSO-Sitzungsspeicher (E7, E26, E41).
abstract interface class AnmeldedatenSpeicher {
  Future<Anmeldedaten> laden({required String kennung, required String adresse});

  Future<void> merkenSetzen(
    bool an, {
    required String kennung,
    required String adresse,
    void Function()? onFlagWritten,
  });

  Future<void> speichern(
    String benutzer,
    String passwort, {
    required String kennung,
    required String adresse,
    required String instanzadresse,
  });

  Future<void> loeschen({required String kennung, required String adresse});

  Future<bool> passwortVerwerfenWennGleich({
    required String kennung,
    required String adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  });

  Future<bool> sitzungVorhanden({required String kennung, required String adresse});

  Future<SsoStand?> sitzungLaden({required String kennung, required String adresse});

  Future<void> sitzungSpeichern(SsoStand stand, {required String kennung, required String adresse});

  Future<void> sitzungLoeschen({required String kennung, required String adresse});

  Future<AnbieterStand?> anbieterStand({required String kennung, required String adresse});

  Future<AnbieterZugang?> anbieterLaden({required String kennung, required String adresse});

  Future<bool> anbieterSpeichern(AnbieterZugang zugang, {required String kennung, required String adresse});

  Future<void> anbieterLoeschen({required String kennung, required String adresse});

  Future<void> anbieterMerken(AnbieterZugang zugang, {required String kennung, required String adresse});

  Future<void> anbieterAutomatik(bool an, {required String kennung, required String adresse});

  Future<bool> anbieterRuhe(bool ruht, {required String kennung, required String adresse});

  Future<void> vorgaengeAbwarten();

  bool testzugangAktivFuer(Profil profil);
}

/// Produktive Umsetzung von [AnmeldedatenSpeicher] über [Anmeldedaten].
class StandardAnmeldedatenSpeicher implements AnmeldedatenSpeicher {
  const StandardAnmeldedatenSpeicher();

  @override
  Future<Anmeldedaten> laden({required String kennung, required String adresse}) =>
      Anmeldedaten.laden(kennung: kennung, adresse: adresse);

  @override
  Future<void> merkenSetzen(
    bool an, {
    required String kennung,
    required String adresse,
    void Function()? onFlagWritten,
  }) =>
      Anmeldedaten.merkenSetzen(an, kennung: kennung, adresse: adresse, onFlagWritten: onFlagWritten);

  @override
  Future<void> speichern(
    String benutzer,
    String passwort, {
    required String kennung,
    required String adresse,
    required String instanzadresse,
  }) =>
      Anmeldedaten.speichern(
        benutzer,
        passwort,
        kennung: kennung,
        adresse: adresse,
        instanzadresse: instanzadresse,
      );

  @override
  Future<void> loeschen({required String kennung, required String adresse}) =>
      Anmeldedaten.loeschen(kennung: kennung, adresse: adresse);

  @override
  Future<bool> passwortVerwerfenWennGleich({
    required String kennung,
    required String adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  }) =>
      Anmeldedaten.passwortVerwerfenWennGleich(
        kennung: kennung,
        adresse: adresse,
        benutzer: benutzer,
        passwort: passwort,
        instanzadresse: instanzadresse,
      );

  @override
  Future<bool> sitzungVorhanden({required String kennung, required String adresse}) =>
      Anmeldedaten.sitzungVorhanden(kennung: kennung, adresse: adresse);

  @override
  Future<SsoStand?> sitzungLaden({required String kennung, required String adresse}) =>
      Anmeldedaten.sitzungLaden(kennung: kennung, adresse: adresse);

  @override
  Future<void> sitzungSpeichern(SsoStand stand, {required String kennung, required String adresse}) =>
      Anmeldedaten.sitzungSpeichern(stand, kennung: kennung, adresse: adresse);

  @override
  Future<void> sitzungLoeschen({required String kennung, required String adresse}) =>
      Anmeldedaten.sitzungLoeschen(kennung: kennung, adresse: adresse);

  @override
  Future<AnbieterStand?> anbieterStand({required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterStand(kennung: kennung, adresse: adresse);

  @override
  Future<AnbieterZugang?> anbieterLaden({required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterLaden(kennung: kennung, adresse: adresse);

  @override
  Future<bool> anbieterSpeichern(AnbieterZugang zugang, {required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterSpeichern(zugang, kennung: kennung, adresse: adresse);

  @override
  Future<void> anbieterLoeschen({required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterLoeschen(kennung: kennung, adresse: adresse);

  @override
  Future<void> anbieterMerken(AnbieterZugang zugang, {required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterMerken(zugang, kennung: kennung, adresse: adresse);

  @override
  Future<void> anbieterAutomatik(bool an, {required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterAutomatik(an, kennung: kennung, adresse: adresse);

  @override
  Future<bool> anbieterRuhe(bool ruht, {required String kennung, required String adresse}) =>
      Anmeldedaten.anbieterRuhe(ruht, kennung: kennung, adresse: adresse);

  @override
  Future<void> vorgaengeAbwarten() => Anmeldedaten.vorgaengeAbwarten();

  @override
  bool testzugangAktivFuer(Profil profil) => Anmeldedaten.testzugangAktivFuer(profil);
}

/// Schmaler Port für Rückfragen und Host-Aktionen, die die Oberfläche oder
/// Umgebung bereitstellt.
class SitzungsRueckfragen {
  const SitzungsRueckfragen({
    this.profilLoeschenBestaetigen,
    this.einrichtungPruefen,
    this.werkzeugEintraegeEntfernen,
    this.ssoStarter,
    this.selbstFrist,
    this.instanzErstellen,
    this.testzugang,
    this.aufListeAblegen,
    this.aufListeEntfernen,
    this.aufPrintHinweis,
    this.onPrivilege,
    this.startDialogOffen,
  });

  /// Bestätigung der Lehrkraft vor dem Löschen eines Profils (E32).
  /// Ohne Angabe wird nie gelöscht (fail-closed).
  final Future<bool> Function(Profil profil, {required bool letztes})? profilLoeschenBestaetigen;

  /// Prüft die Einrichtung der KI-Werkzeuge (bei Profilwechsel oder nach
  /// Hinzufügen eines Profils). Ohne Angabe gilt sie als bestanden.
  final Future<bool> Function({bool immer})? einrichtungPruefen;

  /// Entfernt den Eintrag eines gelöschten Profils aus den KI-Werkzeugen;
  /// liefert Einträge, die stehen geblieben sind.
  final Future<List<String>> Function(Profil profil)? werkzeugEintraegeEntfernen;

  /// Erzeugt den Browser-Starter für eine SSO-Anmeldung (E41).
  final AnmeldeBrowserStarter Function(Instanz instanz)? ssoStarter;

  /// Zeitgrenze der Selbstanmeldung; nur Tests setzen sie.
  final Duration? selbstFrist;

  /// Erzeugt eine neue [Instanz] beim Hinzufügen oder beim Zurücksetzen des
  /// letzten gelöschten Profils.
  final Instanz Function(Profil profil)? instanzErstellen;

  /// Ermittelt einen gebundenen Debug-Testzugang für ein Profil; Vorgabe ist
  /// [Testzugang.fuer].
  final Testzugang? Function(Profil profil)? testzugang;

  /// Legt die Werkzeugliste der Profile für die Brücke neu ab.
  final void Function()? aufListeAblegen;

  /// Entfernt die Werkzeugliste eines gelöschten Profils.
  final void Function(Profil profil)? aufListeEntfernen;

  /// Meldet einen neuen Druckaufbereitungs-Stand einer Instanz an die
  /// Oberfläche.
  final void Function(Instanz instanz)? aufPrintHinweis;

  /// Reports a new result of the account rights check of an instance.
  final void Function(Instanz instanz)? onPrivilege;

  /// Ob beim Start gerade ein modaler Dialog den Ablauf aufhält (für `status`).
  final bool Function()? startDialogOffen;
}
