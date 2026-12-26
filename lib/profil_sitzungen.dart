// Instanzprofil-Sitzungen: Zustandsmaschine für mehrere Moodle-Instanzprofile
// (E7, E26, E31, E32, E40, E41), frei von Flutter-Widgets.
//
// Besitzt die laufenden Instanzen, verdrahtet ihre Haken (SSO, stille
// Neuanmeldung, Plugins, Druckaufbereitung), führt Start- und
// Hintergrund-Anmeldung aus (höchstens ein Versuch je Profil beim Start),
// behandelt Profilwechsel samt Abbruch veralteter Wechsel, Passwort-Verwerfung
// bei unverändertem Tripel, Passwort-Sperre je Lauf, SSO-Wiederherstellung und
// -Festhalten sowie den Start der MCP-Server.
//
// Zugriff auf den sicheren Speicher ([AnmeldedatenSpeicher]) und notwendige
// Rückfragen der Oberfläche ([SitzungsRueckfragen]) laufen über schmale Ports.

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'anmeldedaten.dart';
import 'einstellungen.dart';
import 'einstellungen_ort.dart';
import 'freigabe.dart';
import 'mcp/kanal.dart';
import 'mcp/mcp_dienst.dart';
import 'moodle/account_privileges.dart';
import 'moodle/anmelde_browser.dart';
import 'moodle/anmelde_browser_gesteuert.dart';
import 'moodle/anmeldeseite.dart';
import 'moodle/instanzadresse.dart';
import 'moodle/moodle_zugang.dart';
import 'moodle/schreibdatensatz.dart' show Schreibdatensatz;
import 'moodle/sso_anmeldung.dart' show SsoAbgebrochen, SsoStand;
import 'plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import 'plugin/entscheidung.dart';
import 'plugin/laufende_plugins.dart';
import 'print_preparation/checker.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'testschalter.dart';
import 'testzugang.dart';

/// What kind of message the login card shows, most serious first: when text
/// is added to a message, the more serious kind of the two wins
/// ([LoginMessage.append]).
enum LoginMessageKind { error, warning, info, success, progress }

/// A message of the login card: its text and its kind, which sets colour and
/// symbol of the banner in the UI.
class LoginMessage {
  const LoginMessage(this.text, this.kind);
  const LoginMessage.error(this.text) : kind = LoginMessageKind.error;
  const LoginMessage.warning(this.text) : kind = LoginMessageKind.warning;
  const LoginMessage.info(this.text) : kind = LoginMessageKind.info;
  const LoginMessage.success(this.text) : kind = LoginMessageKind.success;
  const LoginMessage.progress(this.text) : kind = LoginMessageKind.progress;

  final String text;
  final LoginMessageKind kind;

  /// [message] with [more] added; [message] may be null.
  static LoginMessage append(LoginMessage? message, String more, LoginMessageKind kind) {
    if (message == null) return LoginMessage(more, kind);
    return LoginMessage('${message.text} $more', kind.index < message.kind.index ? kind : message.kind);
  }
}

/// Ein Profil zur Laufzeit: Zugang, Freigaben, MCP-Server (E31),
/// Druckaufbereitungs-Prüfer (E44) und Kontorechte (#328).
class Instanz {
  Instanz(this.moodle, this.freigaben, this.dienst, {PrintPreparationChecker? printPreparation})
      : printPreparation = printPreparation ?? PrintPreparationChecker(moodle),
        privileges = AccountPrivilegeChecker(moodle);
  final MoodleZugang moodle;
  final Freigaben freigaben;
  final McpDienst dienst;
  final PrintPreparationChecker printPreparation;
  final AccountPrivilegeChecker privileges;
}

/// Eingaben einer Anmeldung, festgehalten bevor sie asynchron beginnt.
class AnmeldeAuftrag {
  const AnmeldeAuftrag({
    required this.instanz,
    required this.profil,
    required this.adresse,
    required this.benutzer,
    required this.passwort,
    required this.merken,
  });
  final Instanz instanz;
  final Profil profil;
  final String adresse;
  final String benutzer;
  final String passwort;
  final bool merken;
}

/// Wie der Start bis zur Anmeldung ausgeht.
enum StartAusgang {
  /// Ein Update-Installer läuft: Die App beendet sich.
  beenden,

  /// Es geht nicht weiter: ohne Einrichtung (die App läuft dann nicht) oder
  /// weil die Oberfläche weg ist.
  abgebrochen,

  /// Eingerichtet; der Aufrufer meldet an.
  bereit,
}

/// Die Schritte des Starts bis zur Anmeldung in fester Reihenfolge (E13, E35):
///
/// 1. [update] der App. Liefert true, wenn ein Installer läuft; dann endet der
///    Start.
/// 2. [pluginPruefung]: je Plugin Schnittstelle und Update. Liefert true, wenn
///    der Installer von moocp läuft; dann endet der Start.
/// 3. [pluginZustimmung]: die Lehrkraft entscheidet über Plugins, die neu oder
///    geändert sind.
/// 4. [pluginsStarten]: die angenommenen Plugins starten, einmal je App.
/// 5. [einrichtungUndAnmeldung] ([testprofilVorEinrichtungStarten]): erst die
///    Einrichtung der KI-Werkzeuge, dann die Anmeldung.
Future<StartAusgang> startBisAnmeldung({
  required Future<bool> Function() update,
  required Future<bool> Function() pluginPruefung,
  required Future<void> Function() pluginZustimmung,
  required Future<void> Function() pluginsStarten,
  required Future<bool> Function() einrichtungUndAnmeldung,
  required bool Function() weiter,
}) async {
  if (await update()) return StartAusgang.beenden;
  if (!weiter()) return StartAusgang.abgebrochen;
  if (await pluginPruefung()) return StartAusgang.beenden;
  if (!weiter()) return StartAusgang.abgebrochen;
  await pluginZustimmung();
  if (!weiter()) return StartAusgang.abgebrochen;
  await pluginsStarten();
  if (!weiter()) return StartAusgang.abgebrochen;
  return await einrichtungUndAnmeldung() ? StartAusgang.bereit : StartAusgang.abgebrochen;
}

/// Hält den normalen Start bei der Einrichtung an; nur eine explizite
/// Testprofilbindung darf die Testanmeldung vor dem Einrichtungsdialog starten.
Future<bool> testprofilVorEinrichtungStarten({
  required bool gebunden,
  required Future<void> Function() anmelden,
  required Future<bool> Function() einrichtungPruefen,
}) async {
  if (gebunden) await anmelden();
  if (!await einrichtungPruefen()) return false;
  if (!gebunden) await anmelden();
  return true;
}

/// Ob der Start im Testbetrieb dieses Profil mit seinem Testzugang anmeldet:
/// gebunden und kein SSO-Profil (E41).
bool testanmeldungBeimStart(Profil profil, Testzugang? zugang) =>
    zugang != null && profil.anmeldeart != Anmeldeart.sso;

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

/// Ein Satz je Freigabestufe, fürs Protokoll.
const stufeKurzText = {
  Bestaetigungen.keine: 'Änderungen in Moodle laufen ohne Rückfrage',
  Bestaetigungen.mittel: 'Freigabe vor Ändern, Verschieben, Sichtbarkeit, Löschen',
  Bestaetigungen.alle: 'Freigabe vor jedem Schreibvorgang, auch verborgen Angelegtem',
};

/// Tiefe, Flutter-freie Zustandsmaschine für alle Instanzprofile der App.
class ProfilSitzungen {
  ProfilSitzungen({
    required this.einstellungen,
    required this.protokoll,
    required List<Instanz> instanzen,
    this.speicher = const StandardAnmeldedatenSpeicher(),
    this.rueckfragen = const SitzungsRueckfragen(),
    this.laufendePlugins,
  }) : assert(instanzen.isNotEmpty),
       _instanzen = List<Instanz>.of(instanzen) {
    _adresse = profil.adresse;
    for (final i in _instanzen) {
      _hakenAnmelden(i);
    }
    laufendePlugins?.profileSetzen(
      () => [for (final i in _instanzen) (profil: i.dienst.profil, kontext: i.dienst)],
    );
  }

  static const otherAddressHint =
      'Das gespeicherte Passwort gehört zu einer anderen Adresse; bitte das Passwort eingeben.';

  static const _rejectedPasswordText =
      'Moodle hat das gespeicherte Passwort abgelehnt; bitte das aktuelle Passwort eingeben.';

  static String _discardFailedText(Object error) =>
      'Das abgelehnte Passwort ließ sich nicht verwerfen und ginge beim '
      'nächsten Start wieder an Moodle. Bitte den Haken „Anmeldedaten speichern“ entfernen.'
      '${error is SchluesselbundFehler ? ' ${error.meldung}' : ''}';

  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final AnmeldedatenSpeicher speicher;
  final SitzungsRueckfragen rueckfragen;
  final LaufendePlugins? laufendePlugins;

  final List<Instanz> _instanzen;
  int _profilIndex = 0;

  late String _adresse;
  String _benutzer = '';
  String _passwort = '';
  bool _merken = false;
  bool _beschaeftigt = false;
  bool _rememberWriting = false;
  String? _rememberProblem;
  LoginMessage? _meldung;
  String? _passwordHint;
  Anmeldeseite? _erkannt;
  String? _adressHinweis;
  bool _erkennt = false;
  bool _eingerichtet = false;
  bool _mcpVersucht = false;
  bool _disposed = false;

  /// Profile, an die in diesem Lauf schon automatisch ein gespeichertes
  /// Passwort gesendet wurde oder gerade gesendet wird.
  final _beansprucht = <Instanz>{};

  /// Der laufende Versuch der Startrunde je Profil.
  final _startVersuche = <Instanz, Future<void>>{};

  /// Das Passwort, das Moodle in diesem Lauf abgelehnt hat, je Profil (E7).
  final _abgelehnt = <Instanz, String>{};

  /// Profile, deren abgelehntes Passwort sich gar nicht verwerfen ließ (#423).
  final _discardFailed = <Instanz, Object>{};

  /// Das gespeicherte Passwort mit unklarem Ausgang in diesem Lauf je Profil.
  final _unklar = <Instanz, String>{};

  /// Letzter Hinweis und letztes begonnene Speichern einer SSO-Sitzung (E41).
  final _sitzungHinweis = <Instanz, String>{};
  final _sitzungSpeichern = <Instanz, Future<String?>>{};

  /// Profil, dessen Formular gerade geladen wird und nichts annimmt.
  Instanz? _wartet;
  int _wechselNr = 0;
  int _erkennungNr = 0;

  /// Herkunft eines aus dem Speicher geladenen Passworts im Formular.
  String? _passwortGehoertZu;
  String? _passwortInstanzadresse;

  /// Zuletzt begonnenes Speichern von Anmeldedaten; [beendenVorbereiten] wartet.
  Future<void>? _anmeldedatenSpeichern;

  Completer<void>? _ssoAbbruch;
  Completer<void>? _ssoZu;

  final _pluginProfilHoerer = <Instanz, void Function()>{};
  final _printHoerer = <Instanz, void Function()>{};
  final _privilegeListeners = <Instanz, void Function()>{};
  final _hoerer = <void Function()>{};

  // --- Beobachtbarer Zustand ---

  List<Instanz> get instanzen => UnmodifiableListView(_instanzen);
  int get profilIndex => _profilIndex;
  Instanz get aktiv => _instanzen[_profilIndex];
  Profil get profil => profilFuer(aktiv);
  bool get mehrere => _instanzen.length > 1;
  String? get profilnameAnzeige => mehrere ? profil.name : null;
  List<Profil> get alleProfile => [for (final i in _instanzen) profilFuer(i)];

  String get adresse => _adresse;
  String get benutzer => _benutzer;
  String get passwort => _passwort;
  bool get merken => _merken;
  bool get beschaeftigt => _beschaeftigt;
  bool get wartet => _wartet != null && identical(_wartet, aktiv);
  bool get rememberWriting => _rememberWriting;
  LoginMessage? get meldung => _meldung;
  String? get passwordHint => _passwordHint;
  Anmeldeseite? get erkannt => _erkannt;
  String? get adressHinweis => _adressHinweis;
  bool get erkennt => _erkennt;
  bool get eingerichtet => _eingerichtet;
  bool get mcpVersucht => _mcpVersucht;
  bool get ssoLaeuft => _ssoAbbruch != null;
  bool get kannProfilLoeschen => !beschaeftigt && (mehrere || rueckfragen.instanzErstellen != null);
  bool get arbeitLaeuft =>
      _beschaeftigt ||
      wartet ||
      _instanzen.any((i) => i.freigaben.aktuell != null || i.freigaben.laufendeAufrufe > 0);

  Profil profilFuer(Instanz instanz) {
    for (final p in einstellungen.profile) {
      if (p.kennung == instanz.dienst.profil.kennung) return p;
    }
    return instanz.dienst.profil;
  }

  /// Ob mindestens ein Profil einen gebundenen Debug-Testzugang hat.
  bool get hatTestprofilGebunden => _instanzen.any((i) => _testzugangFuer(i.dienst.profil) != null);

  Testzugang? _testzugangFuer(Profil p) => (rueckfragen.testzugang ?? Testzugang.fuer)(p);

  void hoererHinzufuegen(void Function() h) => _hoerer.add(h);
  void hoererEntfernen(void Function() h) => _hoerer.remove(h);

  void _benachrichtigen() {
    if (_disposed) return;
    for (final h in List<void Function()>.of(_hoerer)) {
      h();
    }
  }

  // --- Formular-Eingaben ---

  void meldungSchliessen() {
    if (_meldung == null) return;
    _meldung = null;
    _benachrichtigen();
  }

  void adresseGeaendert(String text) {
    _adresse = text;
    _erkannt = null;
    _adressHinweis = null;
    if (_fremdesPasswortEntfernen()) _passwordHint = otherAddressHint;
    _benachrichtigen();
  }

  void benutzerGeaendert(String text) {
    _benutzer = text;
    if (_passwortGehoertZu != null) {
      _passwort = '';
      _passwortGehoertZu = null;
      _passwortInstanzadresse = null;
    }
    _benachrichtigen();
  }

  void passwortGeaendert(String text) {
    _passwort = text;
    _passwortGehoertZu = null;
    _passwortInstanzadresse = null;
    _passwordHint = null;
    _benachrichtigen();
  }

  bool _fremdesPasswortEntfernen() {
    final gehoertZu = _passwortGehoertZu;
    if (gehoertZu == null || Anmeldedaten.passtZu(gehoertZu, _adresse)) return false;
    _passwort = '';
    _passwortGehoertZu = null;
    _passwortInstanzadresse = null;
    return true;
  }

  void _erkennungVerwerfen() {
    _erkennungNr++;
    _adressHinweis = null;
    _erkennt = false;
  }

  void _adresseLaden(String address) {
    _erkennungVerwerfen();
    _erkannt = null;
    _adresse = address;
    _passwordHint = null;
  }

  // --- Start & MCP-Server ---

  /// Schreibt abweichende Freigabestufen aller Profile beim Start ins Protokoll (E20).
  void freigabestufenProtokollieren() {
    for (final i in _instanzen) {
      final stufe = i.freigaben.stufe;
      if (stufe == Bestaetigungen.mittel) continue;
      i.dienst.protokoll.eintrag(
        stufe == Bestaetigungen.keine ? Art.gesperrt : Art.info,
        'Bestätigungen: ${stufe.text} -- ${stufeKurzText[stufe]!}',
      );
    }
  }

  /// Meldet gebundene Debug-Testprofile unabhängig von der sichtbaren Auswahl
  /// an, SSO-Profile ausgenommen (E41). Ohne Testbetrieb-Schalter geschieht
  /// nichts.
  Future<void> testprofileStarten() async {
    if (!testbetriebAktiv) return;
    for (final instanz in [..._instanzen]) {
      final p = instanz.dienst.profil;
      final zugang = _testzugangFuer(p);
      if (zugang == null) continue;
      if (!testanmeldungBeimStart(p, zugang)) {
        protokoll.eintrag(
          Art.anmeldung,
          'Testprofil „${p.name}“: Anmeldung über die Moodle-Seite, keine Anmeldung aus der Zugangsdatei [${p.kennung}]',
        );
        continue;
      }
      try {
        final daten = await speicher.laden(kennung: p.kennung, adresse: p.adresse);
        if (daten.benutzer == null || daten.passwort == null) {
          throw StateError('Gebundener Testzugang fehlt');
        }
        await instanz.moodle.anmelden(p.adresse, daten.benutzer!, daten.passwort!);
        await instanz.dienst.starten();
        protokoll.eintrag(
          Art.anmeldung,
          'Testprofil „${p.name}“: Anmeldung und MCP-Server bereit [${p.kennung}]',
        );
      } catch (e) {
        final grund = switch (e) {
          FileSystemException() => 'Zugangsdatei fehlt oder ist nicht lesbar; Pfad und Dateirechte prüfen',
          StateError() => 'Zugangsdatei unvollständig; TEACHER_USERNAME und TEACHER_PASSWORD müssen gesetzt sein',
          MoodleNichtErreichbar() => 'Moodle nicht erreichbar; Instanzadresse und Netzwerkzugang prüfen',
          MoodleFehler() => 'Moodle-Anmeldung abgelehnt; Dateizugang und Anmeldemöglichkeit prüfen',
          KanalFehler() || SocketException() =>
            'MCP-Kanal nicht verfügbar; ${e is KanalFehler ? e.text : 'Ordner des Kanals prüfen'}',
          _ => 'Startvoraussetzung fehlgeschlagen (${e.runtimeType})',
        };
        protokoll.eintrag(Art.fehler, 'Testprofil „${p.name}“ nicht bereit: $grund');
      }
    }
  }

  /// Markiert die Einrichtung als abgeschlossen und führt die automatische
  /// Anmeldung beim Start aus: zuerst das sichtbare Profil, dann alle übrigen
  /// Profile im Hintergrund (je höchstens ein Versuch, E7, E32), danach
  /// [mcpServerStarten].
  Future<void> startAnmeldung() async {
    if (_disposed) return;
    _eingerichtet = true;
    _benachrichtigen();
    if (!_disposed && !testanmeldungBeimStart(profil, _testzugangFuer(profil))) {
      await _sichtbaresProfilBeimStartAnmelden();
    }
    if (_disposed) return;
    if (_instanzen.length < 2) return;
    await _hintergrundProfileAnmelden();
    if (_disposed) return;
    await mcpServerStarten();
    _benachrichtigen();
  }

  /// Startet die MCP-Server aller angemeldeten Profile, sobald [eingerichtet]
  /// gilt (E13, E31). Bereits laufende Server bleiben an, auch nach „Abmelden“.
  Future<void> mcpServerStarten({bool? eingerichtet}) async {
    if (eingerichtet != null) _eingerichtet = eingerichtet;
    for (final i in _instanzen) {
      i.dienst.profilStaende = profilStaende;
    }
    if (!_eingerichtet) return;
    for (final i in [..._instanzen]) {
      if (!i.moodle.angemeldet || i.dienst.laeuft) continue;
      try {
        await i.dienst.starten();
      } catch (e) {
        protokoll.eintrag(
          Art.fehler,
          'MCP-Server (${i.dienst.profil.name}) startet nicht: '
          '${e is KanalFehler ? e.text : e.runtimeType}',
        );
      }
    }
    _mcpVersucht = true;
    _benachrichtigen();
  }

  /// Der Stand je Profil, für `status` der Brücke (#526).
  String profilStaende() {
    if (_disposed) return '';
    final startDialog = !_eingerichtet && (rueckfragen.startDialogOffen?.call() ?? false);
    String stand(Instanz i) {
      final dialog = startDialog || i.freigaben.aktuell != null;
      if (i.moodle.anmeldungBesteht) return dialog ? 'angemeldet, wartet auf Dialog' : 'angemeldet';
      if (dialog) return 'wartet auf Dialog';
      if (_startVersuche.containsKey(i) || (identical(i, aktiv) && _beschaeftigt)) return 'meldet sich gerade an';
      return _eingerichtet ? 'wartet auf Anmeldung' : 'moocp startet noch';
    }

    return [
      'Stand je Profil:',
      for (final i in _instanzen) '- ${profilFuer(i).name} (${i.dienst.profil.mcpName}): ${stand(i)}',
    ].join('\n');
  }

  // --- Vereinheitlichte Auto-Login-Logik (sichtbar, Wechsel, Hintergrund) ---

  Future<void> _sichtbaresProfilBeimStartAnmelden() async {
    final instanz = aktiv;
    final zielProfil = profil;
    if (zielProfil.anmeldeart == Anmeldeart.sso) {
      await _ssoSitzungStarten(instanz);
      if (!_disposed && identical(aktiv, instanz) && !instanz.moodle.angemeldet) {
        unawaited(anmeldeseiteErkennen());
      }
      return;
    }
    bool zielIstAktiv() => !_disposed && identical(aktiv, instanz) && identical(profil, zielProfil);
    final Anmeldedaten d;
    try {
      final geladen = _ohneAbgelehntes(
        instanz,
        await speicher.laden(kennung: zielProfil.kennung, adresse: zielProfil.adresse),
      );
      if (!zielIstAktiv()) return;
      _gespeicherteDatenInsFormular(zielProfil, geladen, leerenWennFehlt: false);
      d = geladen;
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
      return;
    }
    if (d.passwort == null) unawaited(anmeldeseiteErkennen());
    if (!d.merken || instanz.moodle.angemeldet) return;
    if (d.passwort == null) {
      final hinweis = _gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: true);
      if (hinweis != null && !_disposed && identical(aktiv, instanz)) {
        _meldung = hinweis;
        _benachrichtigen();
      }
      return;
    }
    if (d.benutzer == null || _beansprucht.contains(instanz)) return;
    instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Melde mit gespeicherten Anmeldedaten an');
    await _anmeldenMitAuftrag(gespeichert: _gespeicherterAuftrag(instanz, zielProfil, d));
  }

  Future<void> _hintergrundProfileAnmelden() async {
    final sichtbar = aktiv;
    for (final instanz in [..._instanzen]) {
      if (_disposed) return;
      final zielProfil = instanz.dienst.profil;
      if (identical(instanz, sichtbar) || instanz.moodle.angemeldet) continue;
      if (zielProfil.adresse.isEmpty || _testzugangFuer(zielProfil) != null) continue;
      if (zielProfil.anmeldeart == Anmeldeart.sso) {
        if (!_beansprucht.add(instanz)) continue;
        final versuch = _ssoSitzungWiederherstellen(instanz).then((hinweis) {
          if (hinweis != null) {
            _sitzungHinweis[instanz] = hinweis;
          } else {
            _sitzungHinweis.remove(instanz);
          }
        });
        _startVersuchMerken(instanz, versuch);
        await versuch;
        continue;
      }
      final Anmeldedaten d;
      try {
        d = await speicher.laden(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
      } catch (e) {
        instanz.dienst.protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
        continue;
      }
      if (!d.merken || d.benutzer == null) continue;
      if (d.passwort == null) {
        _gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: false);
        continue;
      }
      if (!_beansprucht.add(instanz)) continue;
      instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Melde mit gespeicherten Anmeldedaten an');
      final versuch = _hintergrundPasswortVersuch(instanz, zielProfil, d);
      _startVersuchMerken(instanz, versuch);
      await versuch;
    }
  }

  void _startVersuchMerken(Instanz instanz, Future<void> versuch) {
    _startVersuche[instanz] = versuch;
    unawaited(versuch.whenComplete(() => _startVersuche.remove(instanz)));
  }

  Future<void> _hintergrundPasswortVersuch(Instanz instanz, Profil zielProfil, Anmeldedaten d) async {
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
      await _passwortVerwerfen(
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

  void _gespeicherteDatenInsFormular(Profil zielProfil, Anmeldedaten daten, {required bool leerenWennFehlt}) {
    _merken = daten.merken;
    if (leerenWennFehlt) {
      _benutzer = daten.benutzer ?? '';
      _passwort = daten.passwort ?? '';
      _passwortGehoertZu = daten.passwort == null ? null : daten.instanzadresse ?? zielProfil.adresse;
      _passwortInstanzadresse = daten.passwort == null ? null : daten.instanzadresse;
    } else {
      if (daten.benutzer != null) _benutzer = daten.benutzer!;
      if (daten.passwort != null) {
        _passwort = daten.passwort!;
        _passwortGehoertZu = daten.instanzadresse ?? zielProfil.adresse;
        _passwortInstanzadresse = daten.instanzadresse;
      }
    }
    _benachrichtigen();
  }

  /// Protokolliert, warum kein gespeichertes Passwort verwendet wird, und
  /// liefert bei [sichtbar] den zugehörigen Hinweis für das Fenster.
  LoginMessage? _gespeicherteDatenOhnePasswortMelden(Instanz instanz, Anmeldedaten d, {required bool sichtbar}) {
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
    if (error != null) return LoginMessage.warning(_discardFailedText(error));
    if (_abgelehnt.containsKey(instanz)) return const LoginMessage.info(_rejectedPasswordText);
    final hint = d.missingPasswordHint;
    return hint == null ? null : LoginMessage.info(hint);
  }

  Anmeldedaten _ohneAbgelehntes(Instanz instanz, Anmeldedaten d) =>
      d.passwort != null && _abgelehnt[instanz] == d.passwort ? Anmeldedaten(d.merken, d.benutzer, null) : d;

  ({AnmeldeAuftrag auftrag, String? instanzadresse}) _gespeicherterAuftrag(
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

  /// Verwirft ein von Moodle abgelehntes gespeichertes Passwort an genau einer
  /// Stelle (Start, Profilwechsel, manuelles Anmelden mit gespeichertem
  /// Passwort, stille Neuanmeldung): sperrt es für diesen Lauf, löscht nur
  /// bei unverändertem Tripel (E7, E40) und meldet Speicherfehler (#423).
  Future<({bool verworfen, Object? fehler})> _passwortVerwerfen({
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

  // --- Profilwechsel ---

  /// Wählt ein Profil. Veraltete Wechsel werden beim Eintreffen ihrer
  /// asynchronen Ergebnisse verworfen; läuft gerade ein Startversuch für das
  /// Zielprofil, wartet der Wechsel auf diesen einen Versuch (E7).
  Future<void> profilWaehlen(int index) async {
    if (_disposed || index < 0 || index >= _instanzen.length) return;
    final nr = ++_wechselNr;
    ({AnmeldeAuftrag auftrag, String? instanzadresse})? automatisch;
    try {
      automatisch = await _profilLaden(index, nr);
    } finally {
      if (!_disposed && nr == _wechselNr && _wartet != null) {
        _wartet = null;
        _benachrichtigen();
      }
    }
    if (automatisch != null) {
      await _anmeldenMitAuftrag(gespeichert: automatisch);
    }
    if (!_disposed) rueckfragen.aufPrintHinweis?.call(aktiv);
  }

  Future<({AnmeldeAuftrag auftrag, String? instanzadresse})?> _profilLaden(int index, int nr) async {
    _profilIndex = index;
    _adresseLaden(profil.adresse);
    _benutzer = '';
    _passwort = '';
    _passwortGehoertZu = null;
    _passwortInstanzadresse = null;
    _meldung = null;
    _merken = false;
    _wartet = aktiv;
    _benachrichtigen();

    final instanz = aktiv;
    final zielProfil = profil;
    bool zielIstAktiv() =>
        !_disposed &&
        nr == _wechselNr &&
        index == _profilIndex &&
        identical(aktiv, instanz) &&
        identical(profil, zielProfil);

    final eingerichtetOk = await (rueckfragen.einrichtungPruefen?.call() ?? Future.value(true));
    if (!eingerichtetOk || !zielIstAktiv()) return null;

    if (zielProfil.anmeldeart == Anmeldeart.sso) {
      await _ssoSitzungStarten(instanz);
      if (zielIstAktiv() && !instanz.moodle.angemeldet) unawaited(anmeldeseiteErkennen());
      return null;
    }

    Anmeldedaten? geladen;
    try {
      do {
        final laufend = _startVersuche[instanz];
        if (laufend != null) {
          await laufend;
          if (!zielIstAktiv()) return null;
        }
        final frisch = _ohneAbgelehntes(
          instanz,
          await speicher.laden(kennung: zielProfil.kennung, adresse: zielProfil.adresse),
        );
        if (!zielIstAktiv()) return null;
        _gespeicherteDatenInsFormular(zielProfil, frisch, leerenWennFehlt: true);
        geladen = frisch;
      } while (_startVersuche.containsKey(instanz));
    } catch (e) {
      if (!_disposed) {
        protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
      }
      return null;
    }

    final d = geladen;
    if (d.merken && d.passwort == null) {
      final hinweis = _gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: true);
      if (hinweis != null && zielIstAktiv()) {
        _meldung = hinweis;
        _benachrichtigen();
      }
    }
    if (d.passwort == null) unawaited(anmeldeseiteErkennen());
    if (d.merken &&
        d.benutzer != null &&
        d.passwort != null &&
        _unklar[instanz] != d.passwort &&
        !instanz.moodle.angemeldet) {
      return _gespeicherterAuftrag(instanz, zielProfil, d);
    }
    return null;
  }

  // --- Anmeldung mit Passwort ---

  /// Manuelle Anmeldung mit den aktuellen Formularfeldern.
  Future<void> anmelden() async {
    if (_beschaeftigt || wartet || _rememberWriting) return;
    if (_fremdesPasswortEntfernen()) {
      _passwordHint = otherAddressHint;
      _benachrichtigen();
      return;
    }
    await _anmeldenMitAuftrag();
  }

  Future<void> _anmeldenMitAuftrag({({AnmeldeAuftrag auftrag, String? instanzadresse})? gespeichert}) async {
    if (_beschaeftigt) return;
    final erwarteteInstanzadresse = gespeichert != null ? gespeichert.instanzadresse : _passwortInstanzadresse;
    final ausSpeicher = gespeichert != null || _passwortGehoertZu != null;
    final auftrag = gespeichert?.auftrag ??
        AnmeldeAuftrag(
          instanz: aktiv,
          profil: profil,
          adresse: _adresse.trim(),
          benutzer: _benutzer.trim(),
          passwort: _passwort,
          merken: _merken,
        );
    final moodle = auftrag.instanz.moodle;
    final dienst = auftrag.instanz.dienst;
    final zielProfil = auftrag.profil;
    final zielAdresse = auftrag.adresse;
    final zielBenutzer = auftrag.benutzer;
    final zielPasswort = auftrag.passwort;
    final zielMerken = auftrag.merken;

    _beschaeftigt = true;
    _meldung = null;
    _erkennungVerwerfen();
    _benachrichtigen();

    var feldLeeren = true;
    var gesendet = false;
    try {
      final profile = einstellungen.profile.isEmpty
          ? <Profil>[zielProfil]
          : List<Profil>.of(einstellungen.profile);
      final index = profile.indexWhere((p) => p.kennung == zielProfil.kennung);
      if (index < 0) {
        profile.add(zielProfil.copyWith(adresse: zielAdresse));
      } else {
        profile[index] = profile[index].copyWith(adresse: zielAdresse);
      }
      einstellungen.profile = profile;
      await einstellungen.speichern();
      dienst.profil = zielProfil.copyWith(adresse: zielAdresse);

      if (ausSpeicher && _abgelehnt[auftrag.instanz] == zielPasswort) {
        throw const _NichtGesendet(abgelehnt: true);
      }
      if (gespeichert != null) {
        if (_startVersuche.containsKey(auftrag.instanz) ||
            _unklar[auftrag.instanz] == zielPasswort ||
            moodle.angemeldet) {
          throw const _NichtGesendet(abgelehnt: false);
        }
        _beansprucht.add(auftrag.instanz);
      }
      gesendet = true;
      await moodle.anmelden(
        zielAdresse,
        zielBenutzer,
        zielPasswort,
        erwarteteInstanzadresse: erwarteteInstanzadresse,
      );
      final bestaetigteInstanz = moodle.instanz!.anzeige;

      _meldung = const LoginMessage.success('Angemeldet.');
      _abgelehnt.remove(auftrag.instanz);
      _unklar.remove(auftrag.instanz);

      if (zielMerken && gespeichert == null) {
        try {
          final speichern = _anmeldedatenSpeichern = speicher.speichern(
            zielBenutzer,
            zielPasswort,
            kennung: zielProfil.kennung,
            adresse: zielAdresse,
            instanzadresse: bestaetigteInstanz,
          );
          await speichern;
          _discardFailed.remove(auftrag.instanz);
          protokoll.eintrag(
            Art.anmeldung,
            speicher.testzugangAktivFuer(zielProfil.copyWith(adresse: zielAdresse))
                ? 'Testzugang aus Datei: Anmeldedaten werden nicht gespeichert'
                : 'Anmeldedaten gespeichert (Passwort ${Anmeldedaten.schutz})',
          );
        } catch (e) {
          _meldung = LoginMessage.warning(
            'Angemeldet. Die Anmeldedaten konnten nicht gespeichert werden '
            '(${e.runtimeType}).${e is SchluesselbundFehler ? ' ${e.meldung}' : ''}',
          );
          final discardError = _discardFailed[auftrag.instanz];
          if (discardError != null) {
            _meldung = LoginMessage.append(_meldung, _discardFailedText(discardError), LoginMessageKind.warning);
          }
        }
      }
    } on _NichtGesendet catch (e) {
      if (e.abgelehnt) {
        _meldung = const LoginMessage.error('Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.');
      } else {
        feldLeeren = false;
      }
    } on MoodleNichtErreichbar catch (e) {
      _meldung = LoginMessage.warning('${e.meldung} „Anmelden" versucht es erneut.');
      feldLeeren = false;
    } on MoodleAnmeldungAbgelehnt catch (e) {
      _meldung = LoginMessage.error(e.meldung);
      if (ausSpeicher) {
        final r = await _passwortVerwerfen(
          instanz: auftrag.instanz,
          profil: zielProfil,
          adresse: zielAdresse,
          benutzer: zielBenutzer,
          passwort: zielPasswort,
          instanzadresse: erwarteteInstanzadresse,
        );
        if (r.verworfen) {
          _meldung = LoginMessage.append(
            _meldung,
            'Das gespeicherte Passwort ist verworfen; bitte das neue eingeben.',
            LoginMessageKind.error,
          );
        } else if (r.fehler != null) {
          _meldung = LoginMessage.append(_meldung, _discardFailedText(r.fehler!), LoginMessageKind.warning);
        }
      }
    } on MoodleFehler catch (e) {
      _meldung = LoginMessage.error(e.meldung);
      if (ausSpeicher && gesendet) _unklar[auftrag.instanz] = zielPasswort;
    } catch (e) {
      _meldung = LoginMessage.error('Anmeldung fehlgeschlagen (${e.runtimeType}).');
      if (ausSpeicher && gesendet) _unklar[auftrag.instanz] = zielPasswort;
    } finally {
      if (feldLeeren) {
        _passwort = '';
        _passwortGehoertZu = null;
        _passwortInstanzadresse = null;
      }
      _beschaeftigt = false;
      _benachrichtigen();
    }
    await mcpServerStarten();
  }

  /// Haken „Anmeldedaten speichern“ umschalten (#422).
  Future<void> merkenAendern(bool an) async {
    if (_rememberWriting || _beschaeftigt || wartet) return;
    final instanz = aktiv;
    final zielProfil = profil;
    final nr = _wechselNr;
    var flagWritten = false;
    String? problem;
    _rememberWriting = true;
    _benachrichtigen();
    try {
      await speicher.merkenSetzen(
        an,
        kennung: zielProfil.kennung,
        adresse: zielProfil.adresse,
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
    final warningCleared = !an && (problem == null || flagWritten) && _discardFailed.remove(instanz) != null;
    if (_disposed) return;
    _rememberWriting = false;
    if (nr == _wechselNr && identical(instanz, aktiv)) {
      if (problem == null || flagWritten) _merken = an;
      if (problem != null) {
        _meldung = LoginMessage.error(problem);
      } else if (warningCleared) {
        _meldung = const LoginMessage.success('Haken entfernt: Das abgelehnte Passwort geht nicht mehr an Moodle.');
      } else if (_meldung != null && _meldung!.text == _rememberProblem) {
        _meldung = null;
      }
      _rememberProblem = problem;
    }
    _benachrichtigen();
  }

  // --- SSO-Anmeldung, Wiederherstellung, Festhalten, Wechsel, Abmelden (E41) ---

  Future<void> _ssoSitzungStarten(Instanz instanz) async {
    final laufend = _startVersuche[instanz];
    if (laufend != null) {
      await laufend;
    } else {
      _beansprucht.add(instanz);
      final versuch = () async {
        final hinweis = await _ssoSitzungWiederherstellen(
          instanz,
          beginnt: () {
            if (_disposed || !identical(instanz, aktiv)) return;
            _wartet = instanz;
            _meldung = const LoginMessage.progress('Melde mit der gespeicherten Sitzung an …');
            _benachrichtigen();
          },
        );
        if (hinweis != null) {
          _sitzungHinweis[instanz] = hinweis;
        } else {
          _sitzungHinweis.remove(instanz);
        }
      }();
      _startVersuchMerken(instanz, versuch);
      await versuch;
    }
    if (!_disposed && identical(instanz, aktiv)) {
      if (identical(_wartet, instanz)) _wartet = null;
      final hinweis = _sitzungHinweis[instanz];
      if (hinweis != null) {
        _meldung = LoginMessage.warning(hinweis);
      } else if (_meldung?.kind == LoginMessageKind.progress) {
        _meldung = null;
      }
      _benachrichtigen();
    }
    if (instanz.moodle.angemeldet) await mcpServerStarten();
  }

  Future<String?> _ssoSitzungWiederherstellen(Instanz instanz, {void Function()? beginnt}) async {
    final p = instanz.dienst.profil;
    final pLog = instanz.dienst.protokoll;
    if (instanz.moodle.anmeldungBesteht) return null;
    if (p.anmeldeart != Anmeldeart.sso || !p.anmeldungAufrechterhalten) {
      return _ssoSitzungFesthaltenRoh(instanz, null);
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
    return await _ssoSitzungFesthaltenRoh(instanz, null) ??
        'Die gespeicherte Anmeldung ist abgelaufen; bitte im Browser neu anmelden.';
  }

  Future<String?> _ssoSitzungFesthaltenRoh(Instanz instanz, SsoStand? stand) async {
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

  void _sitzungFesthalten(Instanz instanz, SsoStand? stand) {
    _sitzungSpeichern[instanz] = _ssoSitzungFesthaltenRoh(instanz, stand).then((hinweis) {
      if (hinweis == null) {
        _sitzungHinweis.remove(instanz);
        return null;
      }
      final neu = _sitzungHinweis[instanz] != hinweis;
      _sitzungHinweis[instanz] = hinweis;
      if (neu && !_disposed && identical(instanz, aktiv)) {
        _meldung = LoginMessage.warning(hinweis);
        _benachrichtigen();
      }
      return hinweis;
    });
  }

  void ssoAbbrechen() {
    final a = _ssoAbbruch;
    if (a != null && !a.isCompleted) a.complete();
  }

  /// Öffnet nach dem Klick der Lehrkraft den Browser der App mit der
  /// Anmeldeseite (E41). Nie beim Start, nie auf einen Auftrag der KI.
  Future<void> ssoAnmelden() async {
    if (_beschaeftigt || aktiv.moodle.angemeldet) return;
    final instanz = aktiv;
    final moodle = instanz.moodle;
    final zielProfil = profil;
    final zielAdresse = _adresse.trim();
    moodle.ssoAufrechterhalten = zielProfil.anmeldungAufrechterhalten;
    final abbruch = _ssoAbbruch = Completer<void>();
    final zu = _ssoZu = Completer<void>();
    _beschaeftigt = true;
    _meldung = const LoginMessage.progress('Der Browser ist offen. Dort den Knopf Ihres Anbieters klicken und anmelden.');
    _erkennungVerwerfen();
    _benachrichtigen();
    try {
      final profile = einstellungen.profile.isEmpty
          ? <Profil>[zielProfil]
          : List<Profil>.of(einstellungen.profile);
      final index = profile.indexWhere((p) => p.kennung == zielProfil.kennung);
      if (index < 0) {
        profile.add(zielProfil.copyWith(adresse: zielAdresse));
      } else {
        profile[index] = profile[index].copyWith(adresse: zielAdresse);
      }
      einstellungen.profile = profile;
      await einstellungen.speichern();
      if (Instanzadresse.ausAnmeldung(zielAdresse) != Instanzadresse.ausAnmeldung(zielProfil.adresse)) {
        _sitzungFesthalten(instanz, null);
      }
      instanz.dienst.profil = zielProfil.copyWith(adresse: zielAdresse);
      _sitzungHinweis.remove(instanz);
      final starter = rueckfragen.ssoStarter?.call(instanz) ??
          GesteuerterAnmeldeStarter(
            arbeitsordner: instanz.dienst.arbeitsordner,
            protokoll: instanz.dienst.protokoll,
          );
      await moodle.ssoAnmelden(zielAdresse, starter: starter, abbruch: abbruch.future);
      _meldung = null;
      await anmeldeartWechseln(Anmeldeart.sso, nachAnmeldung: instanz);
      await _sitzungSpeichern[instanz];
      final hinweis = _sitzungHinweis[instanz];
      if (hinweis != null) _meldung = LoginMessage.warning(hinweis);
      _meldung ??= const LoginMessage.success('Im Browser angemeldet.');
    } on SsoAbgebrochen catch (e) {
      _meldung = LoginMessage.error('Die Anmeldung wurde nicht abgeschlossen (${e.grund.text}).');
    } on MoodleFehler catch (e) {
      _meldung = LoginMessage.error(e.meldung);
    } catch (e) {
      _meldung = LoginMessage.error('Anmeldung fehlgeschlagen (${e.runtimeType}).');
    } finally {
      _ssoAbbruch = null;
      _ssoZu = null;
      if (!zu.isCompleted) zu.complete();
      _beschaeftigt = false;
      _benachrichtigen();
    }
    await mcpServerStarten();
  }

  /// Wechselt die Anmeldeart des aktiven Profils. Vor dem Wechsel auf SSO
  /// werden gespeicherte Zugangsdaten gelöscht; scheitert das Löschen, bleibt
  /// die alte Anmeldeart bestehen und eine schon gelungene Browser-Sitzung
  /// wird beendet (E7, E41).
  Future<void> anmeldeartWechseln(Anmeldeart art, {Instanz? nachAnmeldung}) async {
    if (nachAnmeldung != null) {
      if (!identical(aktiv, nachAnmeldung) || art == profil.anmeldeart) return;
    } else if (aktiv.moodle.angemeldet || _beschaeftigt || art == profil.anmeldeart) {
      return;
    }
    final instanz = aktiv;
    final altesProfil = profil;
    if (instanz.moodle.ssoAbgelaufen) instanz.moodle.abmelden(stillschweigend: true);

    Future<void> umstellen() async {
      if (_disposed) return;
      _profilSetzen(altesProfil.mitAnmeldeart(art), instanz);
      _meldung = null;
      if (art == Anmeldeart.sso) {
        _passwort = '';
        _benutzer = '';
        _passwortGehoertZu = null;
        _passwortInstanzadresse = null;
        _merken = false;
      }
      _benachrichtigen();
      try {
        await einstellungen.speichern();
      } catch (e) {
        protokoll.eintrag(Art.fehler, 'Anmeldeart nicht gespeichert (${e.runtimeType})');
        if (!_disposed) {
          _meldung = const LoginMessage.error('Die Anmeldeart konnte nicht gespeichert werden.');
          _benachrichtigen();
        }
      }
    }

    if (art != Anmeldeart.sso) {
      _sitzungHinweis.remove(instanz);
      _sitzungFesthalten(instanz, null);
      return umstellen();
    }

    try {
      await speicher.merkenSetzen(false, kennung: altesProfil.kennung, adresse: altesProfil.adresse);
      instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Gespeicherte Anmeldedaten gelöscht (Anmeldung im Browser)');
    } catch (e) {
      instanz.dienst.protokoll.eintrag(
        Art.fehler,
        'Gespeicherte Anmeldedaten nicht gelöscht (${e.runtimeType}): Anmeldeart nicht gewechselt',
      );
      await nachAnmeldung?.moodle.abmeldenInMoodle();
      final hinweis = [
        'Die gespeicherten Anmeldedaten ließen sich nicht löschen; die Anmeldeart bleibt '
            '„Benutzername und Passwort“.',
        if (nachAnmeldung != null) 'Sie sind wieder abgemeldet.',
        if (e is SchluesselbundFehler) e.meldung,
      ].join(' ');
      if (!_disposed) {
        _meldung = LoginMessage.warning(hinweis);
        _benachrichtigen();
      }
      return;
    }
    await umstellen();
  }

  /// Schaltet „Anmeldung aufrechterhalten“ für das aktive SSO-Profil um (E41).
  Future<void> aufrechterhaltenAendern(bool an) async {
    aktiv.moodle.ssoAufrechterhaltenAendern(an);
    _profilSetzen(profil.mitAnmeldeart(profil.anmeldeart, anmeldungAufrechterhalten: an));
    _benachrichtigen();
    await einstellungen.speichern();
  }

  /// Meldet das aktive Profil ab (bei SSO auch in Moodle, E41) und wartet bis
  /// zu [frist] auf das Löschen einer gespeicherten SSO-Sitzung.
  Future<void> abmelden({Duration frist = const Duration(seconds: 5)}) async {
    final instanz = aktiv;
    await instanz.moodle.abmeldenInMoodle();
    final hinweis = await _sitzungSpeichern[instanz]?.timeout(
      frist,
      onTimeout: () => 'Die gespeicherte Anmeldung ist noch nicht gelöscht.',
    );
    if (_disposed) return;
    _meldung = hinweis == null
        ? const LoginMessage.success('Abgemeldet.')
        : LoginMessage.warning('Abgemeldet. $hinweis');
    _benachrichtigen();
  }

  // --- Anmeldeseite erkennen ---

  /// Liest die Anmeldeseite der aktuellen Adresse und merkt sich Anbieter und
  /// Adresshinweis; veraltete Antworten werden verworfen.
  Future<void> anmeldeseiteErkennen({bool adressFehlerVorhanden = false}) async {
    if (_disposed) return;
    final zielAdresse = _adresse.trim();
    final uri = Uri.tryParse(zielAdresse);
    if (aktiv.moodle.angemeldet ||
        _beschaeftigt ||
        adressFehlerVorhanden ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      return;
    }
    final instanz = aktiv;
    final nr = ++_erkennungNr;
    _erkennt = true;
    _adressHinweis = null;
    _benachrichtigen();

    Anmeldeseite? gefunden;
    String? hinweis;
    try {
      gefunden = await instanz.moodle.anmeldeseiteErkennen(zielAdresse);
    } on MoodleFehler catch (e) {
      instanz.dienst.protokoll.eintrag(Art.info, 'Anmeldeseite nicht geprüft (${e.runtimeType})');
      if (e is AnmeldeseiteFehler) hinweis = e.problem.hinweis;
    } catch (e) {
      instanz.dienst.protokoll.eintrag(Art.info, 'Anmeldeseite nicht geprüft (${e.runtimeType})');
    }
    if (_disposed || nr != _erkennungNr) return;
    final gilt = identical(aktiv, instanz) && _adresse.trim() == zielAdresse && !aktiv.moodle.angemeldet;
    _erkennt = false;
    _erkannt = gilt ? gefunden : null;
    _adressHinweis = gilt ? hinweis : null;
    _benachrichtigen();
  }

  // --- Profile verwalten (Hinzufügen, Bearbeiten, Löschen, Bestätigungsstufe) ---

  /// Nächster freier Port für ein neues Profil (Kompatibilität E39).
  int naechsterFreierPort() {
    var port = standardPort;
    while (_instanzen.any((i) => i.dienst.profil.port == port) ||
        einstellungen.profile.any((p) => p.port == port)) {
      port++;
    }
    return port;
  }

  /// Übernimmt ein neues oder geändertes Profil aus dem Profil-Dialog.
  Future<void> profilUebernehmen(Profil geaendert) async {
    if (_beschaeftigt) return;
    final profile = einstellungen.profile.isEmpty
        ? <Profil>[profil]
        : List<Profil>.of(einstellungen.profile);
    final index = profile.indexWhere((p) => p.kennung == geaendert.kennung);
    var hinzugefuegt = false;
    if (index < 0) {
      final name = Profil.neuerMcpName(geaendert.mcpName, {for (final p in profile) p.mcpName});
      var naechsterPort = standardPort;
      while (_instanzen.any((i) => i.dienst.profil.port == naechsterPort) ||
          profile.any((p) => p.port == naechsterPort)) {
        naechsterPort++;
      }
      final neuProfil = geaendert.copyWith(mcpName: name, port: naechsterPort);
      profile.add(neuProfil);
      final instanz = rueckfragen.instanzErstellen?.call(neuProfil);
      if (instanz == null) return;
      _instanzen.add(instanz);
      _hakenAnmelden(instanz);
      _profilIndex = _instanzen.length - 1;
      protokoll.profilnamenZeigen = mehrere;
      hinzugefuegt = true;
    } else {
      final laufend = _instanzen.firstWhere((i) => i.dienst.profil.kennung == geaendert.kennung);
      if (laufend.moodle.angemeldet && laufend.dienst.profil.adresse != geaendert.adresse) {
        _meldung = const LoginMessage.error('Die Moodle-Adresse kann während einer Anmeldung nicht geändert werden.');
        _benachrichtigen();
        return;
      }
      profile[index] = geaendert;
      if (Instanzadresse.ausAnmeldung(laufend.dienst.profil.adresse) !=
          Instanzadresse.ausAnmeldung(geaendert.adresse)) {
        _sitzungFesthalten(laufend, null);
      }
      laufend.dienst.profil = geaendert;
    }
    einstellungen.profile = profile;
    if (hinzugefuegt) {
      einstellungen.plugins = pluginEntscheidungenMitProfil(
        einstellungen.plugins,
        _instanzen.last.dienst.profil.kennung,
      );
    }
    try {
      await einstellungen.speichern();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
    }
    if (hinzugefuegt) rueckfragen.aufListeAblegen?.call();
    _adresseLaden(profil.adresse);
    _meldung = null;
    _benachrichtigen();
    if (hinzugefuegt && _eingerichtet) {
      final ok = await (rueckfragen.einrichtungPruefen?.call(immer: true) ?? Future.value(true));
      if (ok && !_disposed) {
        await profilWaehlen(_profilIndex);
      }
    }
  }

  /// Löscht das aktive Profil nach Bestätigung über [SitzungsRueckfragen] (E32).
  Future<void> profilLoeschen() async {
    if (!kannProfilLoeschen) return;
    final zielProfil = profil;
    final letztes = !mehrere;
    final bestaetigt = await (rueckfragen.profilLoeschenBestaetigen?.call(zielProfil, letztes: letztes) ??
        Future.value(false));
    if (!bestaetigt || _disposed) return;

    final index = _instanzen.indexWhere((i) => i.dienst.profil.kennung == zielProfil.kennung);
    if (index < 0) return;
    final instanz = _instanzen[index];
    final alteProfile = einstellungen.profile;
    final neueProfile = alteProfile.where((p) => p.kennung != zielProfil.kennung).toList();
    final altePlugins = einstellungen.plugins;
    einstellungen.profile = neueProfile;
    einstellungen.plugins = pluginEntscheidungenOhneProfil(altePlugins, zielProfil.kennung);
    try {
      await einstellungen.speichern();
    } catch (e) {
      einstellungen.profile = alteProfile;
      einstellungen.plugins = altePlugins;
      protokoll.eintrag(Art.fehler, 'Profil nicht gelöscht: Einstellungen nicht gespeichert (${e.runtimeType})');
      if (!_disposed) {
        _meldung = const LoginMessage.error('Profil nicht gelöscht: Einstellungen konnten nicht gespeichert werden.');
        _benachrichtigen();
      }
      return;
    }

    await instanz.dienst.stoppen();
    await laufendePlugins?.profilEntfernt(zielProfil.kennung, mcpName: zielProfil.mcpName);
    rueckfragen.aufListeEntfernen?.call(zielProfil);
    Schreibdatensatz.abgeschlosseneLoeschen(instanz.moodle, dieserInstanz: true);
    try {
      await instanz.moodle.abmeldenInMoodle();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Abmelden in Moodle fehlgeschlagen (${e.runtimeType})');
    } finally {
      _hakenEntfernen(instanz);
    }
    try {
      await speicher.loeschen(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Gespeicherte Anmeldedaten nicht gelöscht (${e.runtimeType})');
    }
    try {
      await speicher.sitzungLoeschen(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht gelöscht (${e.runtimeType})');
    }

    _instanzen.removeAt(index);
    if (letztes) {
      final leer = rueckfragen.instanzErstellen!(Profil.migriert(''));
      _instanzen.add(leer);
      _hakenAnmelden(leer);
    }
    protokoll.profilnamenZeigen = mehrere;
    _profilIndex = index < _instanzen.length ? index : _instanzen.length - 1;
    final eintraegeRest = await (rueckfragen.werkzeugEintraegeEntfernen?.call(zielProfil) ?? Future.value(const <String>[]));
    if (_disposed) return;
    if (letztes) rueckfragen.aufListeAblegen?.call();

    _adresseLaden(profil.adresse);
    _benutzer = '';
    _passwort = '';
    _passwortGehoertZu = null;
    _passwortInstanzadresse = null;
    _merken = false;
    _meldung = eintraegeRest.isEmpty
        ? LoginMessage.success('Profil „${zielProfil.name}“ gelöscht.')
        : LoginMessage.warning(
            'Profil „${zielProfil.name}“ gelöscht. Nicht entfernt, bitte von Hand austragen: '
            '${eintraegeRest.join(', ')}.',
          );
    _benachrichtigen();
  }

  /// Stellt die Bestätigungsstufe des aktiven Profils um (E20, E31, E39).
  Future<void> stufeAendern(Bestaetigungen s) async {
    if (s == aktiv.freigaben.stufe) return;
    aktiv.freigaben.stufe = s;
    if (profil.istStandard) einstellungen.bestaetigungen = s;
    final index = einstellungen.profile.indexWhere((p) => p.kennung == profil.kennung);
    if (index >= 0) {
      einstellungen.profile[index] = profil.mitBestaetigungen(s);
    } else {
      einstellungen.profile = [profil.mitBestaetigungen(s)];
    }
    _benachrichtigen();
    aktiv.dienst.protokoll.eintrag(
      s == Bestaetigungen.keine ? Art.gesperrt : Art.info,
      'Bestätigungen: ${s.text} -- ${stufeKurzText[s]!}',
    );
    try {
      await einstellungen.speichern();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
    }
  }

  void _profilSetzen(Profil neu, [Instanz? instanz]) {
    einstellungen.profile = einstellungen.profile.isEmpty
        ? <Profil>[neu]
        : [for (final x in einstellungen.profile) x.kennung == neu.kennung ? neu : x];
    (instanz ?? aktiv).dienst.profil = neu;
  }

  // --- Instanz-Haken ---

  void _hakenAnmelden(Instanz instanz) {
    _ssoHaken(instanz);
    _neuanmeldungHaken(instanz);
    _pluginProfilHaken(instanz);
    _printNoticeHook(instanz);
    _privilegeHook(instanz);
    instanz.dienst.profilStaende = profilStaende;
  }

  void _hakenEntfernen(Instanz instanz) {
    _pluginProfilHoerer.remove(instanz)?.call();
    final printHoerer = _printHoerer.remove(instanz);
    if (printHoerer != null) instanz.printPreparation.state.removeListener(printHoerer);
    final privilegeListener = _privilegeListeners.remove(instanz);
    if (privilegeListener != null) instanz.privileges.state.removeListener(privilegeListener);
    instanz.moodle.ssoStandGeaendert = null;
    instanz.moodle.ssoWarnung = null;
    instanz.moodle.ssoAbgelaufenHinweis = null;
    instanz.moodle.neuanmeldungAbgelehnt = null;
  }

  void _ssoHaken(Instanz instanz) {
    instanz.moodle.ssoAufrechterhalten = profilFuer(instanz).anmeldungAufrechterhalten;
    instanz.moodle.ssoStandGeaendert = (stand) => _sitzungFesthalten(instanz, stand);
    instanz.moodle.ssoWarnung = (rest, abbruch) => _ssoWarnen(instanz, rest, abbruch);
    instanz.moodle.ssoAbgelaufenHinweis = (grund, erledigt) => _ssoAbgelaufen(instanz, grund, erledigt);
  }

  void _pluginProfilHaken(Instanz instanz) {
    final laufende = laufendePlugins;
    if (laufende == null || _pluginProfilHoerer.containsKey(instanz)) return;
    _pluginProfilHoerer[instanz] = laufende.profilAnmeldungBinden(() => instanz.dienst.profil, instanz.moodle);
  }

  void _printNoticeHook(Instanz instanz) {
    if (_printHoerer.containsKey(instanz)) return;
    void listener() => rueckfragen.aufPrintHinweis?.call(instanz);
    _printHoerer[instanz] = listener;
    instanz.printPreparation.state.addListener(listener);
  }

  void _privilegeHook(Instanz instanz) {
    if (_privilegeListeners.containsKey(instanz)) return;
    void listener() {
      _benachrichtigen();
      rueckfragen.onPrivilege?.call(instanz);
    }

    _privilegeListeners[instanz] = listener;
    instanz.privileges.state.addListener(listener);
  }

  void _neuanmeldungHaken(Instanz instanz) {
    instanz.moodle.neuanmeldungAbgelehnt = (benutzer, passwort, instanzadresse) async {
      final p = instanz.dienst.profil;
      final r = await _passwortVerwerfen(
        instanz: instanz,
        profil: p,
        adresse: p.adresse,
        benutzer: benutzer,
        passwort: passwort,
        instanzadresse: instanzadresse,
      );
      if (r.fehler != null && !_disposed && identical(instanz, aktiv)) {
        _meldung = LoginMessage.warning(_discardFailedText(r.fehler!));
        _benachrichtigen();
      }
    };
  }

  Future<bool> _ssoWarnen(Instanz instanz, Duration rest, Future<void> abbruch) {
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

  Future<void> _ssoAbgelaufen(Instanz instanz, String grund, Future<void> erledigt) async {
    final anmelden = await Freigaben.mitAbbruch(
      erledigt,
      () => instanz.freigaben.anfragen(
        FreigabeAnfrage(
          titel: 'Sitzung abgelaufen – im Browser anmelden',
          punkte: [
            grund,
            'Wartende Aufträge der KI warten bis zu fünf Minuten auf Ihre Anmeldung. '
                'Der Browser öffnet sich erst, wenn Sie auf „Im Browser anmelden“ klicken.',
          ],
          vergleich: const [],
          knopf: 'Im Browser anmelden',
          ablehnen: 'Später',
          ohneEntscheidung: 'bleibt die Sitzung abgelaufen',
          ab: Bestaetigungen.keine,
        ),
      ),
    );
    if (!anmelden ||
        _disposed ||
        instanz.moodle.angemeldet ||
        profilFuer(instanz).anmeldeart != Anmeldeart.sso) {
      return;
    }
    final index = _instanzen.indexOf(instanz);
    if (index < 0) return;
    if (index != _profilIndex) await profilWaehlen(index);
    if (_disposed) return;
    await ssoAnmelden();
  }

  // --- Beenden & Aufräumen ---

  /// Bricht eine laufende SSO-Anmeldung vor dem Leeren des Arbeitsordners ab.
  Future<void> ssoVorBeendenAbbrechen() async {
    final sso = _ssoZu;
    if (sso == null) return;
    ssoAbbrechen();
    await sso.future.timeout(const Duration(seconds: 8), onTimeout: () {});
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

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ssoAbbrechen();
    for (final i in List<Instanz>.of(_instanzen)) {
      _hakenEntfernen(i);
    }
    _hoerer.clear();
  }
}

/// Ein Passwort, das nicht gesendet wurde: Moodle hat es in diesem Lauf schon
/// abgelehnt ([abgelehnt]), oder eine automatische Anmeldung darf gerade nicht
/// senden.
class _NichtGesendet implements Exception {
  const _NichtGesendet({required this.abgelehnt});
  final bool abgelehnt;
}
