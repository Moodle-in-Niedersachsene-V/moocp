// Instanzprofil-Sitzungen: Zustandsmaschine für mehrere Moodle-Instanzprofile
// (E7, E26, E31, E32, E40, E41), frei von Flutter-Widgets.
//
// Besitzt die laufenden Instanzen, koordiniert Start- und Hintergrund-Anmeldung
// (höchstens ein Versuch je Profil beim Start), Profilwechsel samt Abbruch
// veralteter Wechsel, Passwort- und SSO-Anmeldung sowie den Start der
// MCP-Server.
//
// Teilaufgaben liegen in `lib/profil_sitzungen/`:
// - `typen.dart`: Meldungen, Instanz, AnmeldeAuftrag, Start-Ausgang
// - `ports.dart`: AnmeldedatenSpeicher, SitzungsRueckfragen
// - `passwort_zustand.dart`: E7-Startversuche, Passwort-Anmeldung, -Sperre & -Verwerfung
// - `sso_steuerung.dart`: E41-SSO-Wiederherstellung, -Festhalten & Browser-Lauf
// - `instanz_haken.dart`: Verdrahtung und Abbau der Instanz-Haken
// - `profil_verwaltung.dart`: Profil-CRUD, Bestätigungsstufe, Testprofile & MCP-Start

import 'dart:async';
import 'dart:collection';

import 'anmeldedaten.dart';
import 'einstellungen.dart';
import 'freigabe.dart';
import 'moodle/anmeldeseite.dart';
import 'moodle/instanzadresse.dart';
import 'moodle/moodle_zugang.dart';
import 'moodle/sso_anmeldung.dart' show SsoAbgebrochen, SsoStand;
import 'plugin/laufende_plugins.dart';
import 'profil.dart';
import 'profil_sitzungen/instanz_haken.dart';
import 'profil_sitzungen/passwort_zustand.dart';
import 'profil_sitzungen/ports.dart';
import 'profil_sitzungen/profil_verwaltung.dart';
import 'profil_sitzungen/sso_steuerung.dart';
import 'profil_sitzungen/typen.dart';
import 'protokoll.dart';
import 'testzugang.dart';

export 'profil_sitzungen/ports.dart';
export 'profil_sitzungen/typen.dart';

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
       _instanzen = List<Instanz>.of(instanzen),
       _passwortZustand = PasswortZustand(speicher) {
    _sso = SsoSteuerung(
      speicher: speicher,
      rueckfragen: rueckfragen,
      passwortZustand: _passwortZustand,
    );
    _haken = InstanzHaken(
      rueckfragen: rueckfragen,
      passwortZustand: _passwortZustand,
      ssoSteuerung: _sso,
      laufendePlugins: laufendePlugins,
      profilFuer: profilFuer,
      profilStaende: profilStaende,
      aufBenachrichtigen: _benachrichtigen,
      aufSitzungGeaendert: _sitzungFesthalten,
      aufSsoAbgelaufen: _ssoAbgelaufen,
      aufNeuanmeldungWarnung: (instanz, fehler) {
        if (!_disposed && identical(instanz, aktiv)) {
          _meldung = LoginMessage.warning(PasswortZustand.discardFailedText(fehler));
          _benachrichtigen();
        }
      },
    );
    _verwaltung = ProfilVerwaltung(
      einstellungen: einstellungen,
      protokoll: protokoll,
      speicher: speicher,
      rueckfragen: rueckfragen,
      haken: _haken,
      laufendePlugins: laufendePlugins,
      aufSitzungVerwerfen: (instanz) => _sitzungFesthalten(instanz, null),
      istDisposed: () => _disposed,
    );
    _adresse = profil.adresse;
    for (final i in _instanzen) {
      _haken.anmelden(i);
    }
    laufendePlugins?.profileSetzen(
      () => [for (final i in _instanzen) (profil: i.dienst.profil, kontext: i.dienst)],
    );
  }

  static const otherAddressHint = PasswortZustand.otherAddressHint;

  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final AnmeldedatenSpeicher speicher;
  final SitzungsRueckfragen rueckfragen;
  final LaufendePlugins? laufendePlugins;

  final List<Instanz> _instanzen;
  final PasswortZustand _passwortZustand;
  late final SsoSteuerung _sso;
  late final InstanzHaken _haken;
  late final ProfilVerwaltung _verwaltung;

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

  /// Der zuletzt selbst versuchte Ablauf und die offene Bitte beim Start je
  /// Profil (E41).
  final _versuchterAblauf = <Instanz, Object>{};
  final _startBitte = <Instanz, Completer<void>>{};

  /// Profil, dessen Formular gerade geladen wird und nichts annimmt.
  Instanz? _wartet;
  int _wechselNr = 0;
  int _erkennungNr = 0;

  /// Herkunft eines aus dem Speicher geladenen Passworts im Formular.
  String? _passwortGehoertZu;
  String? _passwortInstanzadresse;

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
  bool get ssoLaeuft => _sso.laeuft;
  bool get selbstLaeuft => _sso.selbstLaeuft(aktiv);
  bool get kannProfilLoeschen => !beschaeftigt && (mehrere || rueckfragen.instanzErstellen != null);
  bool get arbeitLaeuft =>
      _beschaeftigt ||
      wartet ||
      _sso.irgendeineSelbstLaeuft ||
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
  void freigabestufenProtokollieren() => _verwaltung.freigabestufenProtokollieren(_instanzen);

  /// Meldet gebundene Debug-Testprofile unabhängig von der sichtbaren Auswahl
  /// an, SSO-Profile ausgenommen (E41). Ohne Testbetrieb-Schalter geschieht
  /// nichts.
  Future<void> testprofileStarten() =>
      _verwaltung.testprofileStarten(_instanzen, testzugangFuer: _testzugangFuer);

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
    final warEingerichtet = _eingerichtet;
    await _verwaltung.mcpServerStarten(
      _instanzen,
      profilStaende: profilStaende,
      eingerichtet: warEingerichtet,
    );
    if (!warEingerichtet) return;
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
      if (_passwortZustand.hatLaufendenStartVersuch(i) || _sso.selbstLaeuft(i) || (identical(i, aktiv) && _beschaeftigt)) {
        return 'meldet sich gerade an';
      }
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
      await _beimStartSelbstAnmelden(instanz);
      if (!_disposed && identical(aktiv, instanz) && !instanz.moodle.angemeldet) {
        unawaited(anmeldeseiteErkennen());
      }
      return;
    }
    bool zielIstAktiv() => !_disposed && identical(aktiv, instanz) && identical(profil, zielProfil);
    final Anmeldedaten d;
    try {
      final geladen = _passwortZustand.ohneAbgelehntes(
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
      final hinweis = _passwortZustand.gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: true);
      if (hinweis != null && !_disposed && identical(aktiv, instanz)) {
        _meldung = hinweis;
        _benachrichtigen();
      }
      return;
    }
    if (d.benutzer == null || _passwortZustand.istBeansprucht(instanz)) return;
    instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Melde mit gespeicherten Anmeldedaten an');
    await _anmeldenMitAuftrag(gespeichert: _passwortZustand.gespeicherterAuftrag(instanz, zielProfil, d));
  }

  Future<void> _hintergrundProfileAnmelden() async {
    final sichtbar = aktiv;
    for (final instanz in [..._instanzen]) {
      if (_disposed) return;
      final zielProfil = instanz.dienst.profil;
      if (identical(instanz, sichtbar) || instanz.moodle.angemeldet) continue;
      if (zielProfil.adresse.isEmpty || _testzugangFuer(zielProfil) != null) continue;
      if (zielProfil.anmeldeart == Anmeldeart.sso) {
        await _sso.hintergrundVersuch(instanz);
        await _beimStartSelbstAnmelden(instanz);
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
        _passwortZustand.gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: false);
        continue;
      }
      if (!_passwortZustand.beanspruchen(instanz)) continue;
      instanz.dienst.protokoll.eintrag(Art.anmeldung, 'Melde mit gespeicherten Anmeldedaten an');
      final versuch = _passwortZustand.hintergrundPasswortVersuch(instanz, zielProfil, d);
      _passwortZustand.startVersuchMerken(instanz, versuch);
      await versuch;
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
        final laufend = _passwortZustand.laufenderStartVersuch(instanz);
        if (laufend != null) {
          await laufend;
          if (!zielIstAktiv()) return null;
        }
        final frisch = _passwortZustand.ohneAbgelehntes(
          instanz,
          await speicher.laden(kennung: zielProfil.kennung, adresse: zielProfil.adresse),
        );
        if (!zielIstAktiv()) return null;
        _gespeicherteDatenInsFormular(zielProfil, frisch, leerenWennFehlt: true);
        geladen = frisch;
      } while (_passwortZustand.hatLaufendenStartVersuch(instanz));
    } catch (e) {
      if (!_disposed) {
        protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
      }
      return null;
    }

    final d = geladen;
    if (d.merken && d.passwort == null) {
      final hinweis = _passwortZustand.gespeicherteDatenOhnePasswortMelden(instanz, d, sichtbar: true);
      if (hinweis != null && zielIstAktiv()) {
        _meldung = hinweis;
        _benachrichtigen();
      }
    }
    if (d.passwort == null) unawaited(anmeldeseiteErkennen());
    if (d.merken &&
        d.benutzer != null &&
        d.passwort != null &&
        !_passwortZustand.istUnklar(instanz, d.passwort!) &&
        !instanz.moodle.angemeldet) {
      return _passwortZustand.gespeicherterAuftrag(instanz, zielProfil, d);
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

    _beschaeftigt = true;
    _meldung = null;
    _erkennungVerwerfen();
    _benachrichtigen();

    var feldLeeren = true;
    try {
      await _verwaltung.adresseSpeichern(auftrag.profil, auftrag.adresse, auftrag.instanz);
      final ergebnis = await _passwortZustand.anmeldenAusfuehren(
        auftrag: auftrag,
        erwarteteInstanzadresse: erwarteteInstanzadresse,
        ausSpeicher: ausSpeicher,
        automatisch: gespeichert != null,
        protokoll: protokoll,
      );
      _meldung = ergebnis.meldung;
      feldLeeren = ergebnis.feldLeeren;
    } catch (e) {
      _meldung = LoginMessage.error('Anmeldung fehlgeschlagen (${e.runtimeType}).');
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
    _rememberWriting = true;
    _benachrichtigen();
    final ergebnis = await _passwortZustand.merkenUmstellen(
      instanz: instanz,
      profil: zielProfil,
      an: an,
      protokoll: protokoll,
    );
    if (_disposed) return;
    _rememberWriting = false;
    if (nr == _wechselNr && identical(instanz, aktiv)) {
      if (ergebnis.problem == null || ergebnis.flagWritten) _merken = an;
      if (ergebnis.problem != null) {
        _meldung = LoginMessage.error(ergebnis.problem!);
      } else if (ergebnis.warningCleared) {
        _meldung = const LoginMessage.success('Haken entfernt: Das abgelehnte Passwort geht nicht mehr an Moodle.');
      } else if (_meldung != null && _meldung!.text == _rememberProblem) {
        _meldung = null;
      }
      _rememberProblem = ergebnis.problem;
    }
    _benachrichtigen();
  }

  // --- SSO-Anmeldung, Wiederherstellung, Wechsel, Abmelden (E41) ---

  Future<void> _ssoSitzungStarten(Instanz instanz) async {
    await _sso.sichtbarenStartAusfuehren(
      instanz,
      beginnt: () {
        if (_disposed || !identical(instanz, aktiv)) return;
        _wartet = instanz;
        _meldung = const LoginMessage.progress('Melde mit der gespeicherten Sitzung an …');
        _benachrichtigen();
      },
    );
    if (!_disposed && identical(instanz, aktiv)) {
      if (identical(_wartet, instanz)) _wartet = null;
      final hinweis = _sso.hinweisFuer(instanz);
      if (hinweis != null) {
        _meldung = LoginMessage.warning(hinweis);
      } else if (_meldung?.kind == LoginMessageKind.progress) {
        _meldung = null;
      }
      _benachrichtigen();
    }
    if (instanz.moodle.angemeldet) await mcpServerStarten();
  }

  void _sitzungFesthalten(Instanz instanz, SsoStand? stand) {
    _sso.sitzungFesthalten(
      instanz,
      stand,
      aufNeuerHinweis: (ziel, hinweis) {
        if (!_disposed && identical(ziel, aktiv)) {
          _meldung = LoginMessage.warning(hinweis);
          _benachrichtigen();
        }
      },
    );
  }

  void ssoAbbrechen() => _sso.abbrechen();

  /// Die Selbstanmeldung (E41): null ohne Versuch, sonst ob er gelang. Die
  /// Oberfläche bleibt beim gewählten Profil und seinem Formular.
  Future<bool?> _selbstAnmelden(Instanz instanz) async {
    final gelungen = await _sso.selbstAnmelden(
      instanz,
      beginnt: () {
        if (!_disposed && identical(instanz, aktiv)) {
          _meldung = const LoginMessage.progress('moocp meldet sich selbst an …');
        }
        _benachrichtigen();
      },
    );
    if (_disposed || gelungen == null) return gelungen;
    if (gelungen) _sso.hinweisEntfernen(instanz);
    if (identical(instanz, aktiv) && !_beschaeftigt) {
      _meldung = gelungen ? const LoginMessage.success('Selbst im Browser angemeldet.') : null;
    }
    _benachrichtigen();
    return gelungen;
  }

  /// Nach dem Start: selbst anmelden, und wenn das nicht durchkommt, wie nach
  /// einem Ablauf um die Anmeldung im sichtbaren Fenster bitten.
  Future<void> _beimStartSelbstAnmelden(Instanz instanz) async {
    if (_disposed || await _selbstAnmelden(instanz) != false || _disposed || _beschaeftigt) return;
    final erledigt = _startBitte[instanz] = Completer<void>();
    unawaited(
      _umAnmeldungBitten(
        instanz,
        'moocp konnte sich nicht selbst anmelden.',
        erledigt.future,
        titel: 'Anmeldung nötig – im Browser anmelden',
      ),
    );
  }

  /// Öffnet nach dem Klick der Lehrkraft den Browser der App sichtbar mit der
  /// Anmeldeseite (E41). Nie beim Start, nie auf einen Auftrag der KI.
  Future<void> ssoAnmelden() async {
    if (_beschaeftigt || aktiv.moodle.angemeldet) return;
    final instanz = aktiv;
    final bitte = _startBitte.remove(instanz);
    if (bitte != null) bitte.complete();
    // Der Klick der Lehrkraft geht vor.
    if (_sso.selbstLaeuft(instanz)) {
      _beschaeftigt = true;
      await _sso.selbstBeenden(instanz);
      _beschaeftigt = false;
      if (_disposed || !identical(instanz, aktiv) || instanz.moodle.angemeldet) return;
    }
    final zielProfil = profil;
    final zielAdresse = _adresse.trim();
    instanz.moodle.ssoAufrechterhalten = zielProfil.anmeldungAufrechterhalten;
    final lauf = _sso.browserLaufBeginnen();
    _beschaeftigt = true;
    _meldung = const LoginMessage.progress('Der Browser ist offen. Dort den Knopf Ihres Anbieters klicken und anmelden.');
    _erkennungVerwerfen();
    _benachrichtigen();
    try {
      await _verwaltung.adresseSpeichern(
        zielProfil,
        zielAdresse,
        instanz,
        vorDienstProfilAktualisieren: () {
          if (Instanzadresse.ausAnmeldung(zielAdresse) != Instanzadresse.ausAnmeldung(zielProfil.adresse)) {
            _sitzungFesthalten(instanz, null);
          }
        },
      );
      _sso.hinweisEntfernen(instanz);
      await _sso.browserAnmelden(instanz, zielAdresse, abbruch: lauf.abbruch);
      _meldung = null;
      await anmeldeartWechseln(Anmeldeart.sso, nachAnmeldung: instanz);
      await _sso.speichernAbwarten(instanz);
      final hinweis = _sso.hinweisFuer(instanz);
      if (hinweis != null) _meldung = LoginMessage.warning(hinweis);
      _meldung ??= const LoginMessage.success('Im Browser angemeldet.');
    } on SsoAbgebrochen catch (e) {
      _meldung = LoginMessage.error('Die Anmeldung wurde nicht abgeschlossen (${e.grund.text}).');
    } on MoodleFehler catch (e) {
      _meldung = LoginMessage.error(e.meldung);
    } catch (e) {
      _meldung = LoginMessage.error('Anmeldung fehlgeschlagen (${e.runtimeType}).');
    } finally {
      lauf.abschliessen();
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
    await _sso.selbstBeenden(instanz);
    if (instanz.moodle.ssoAbgelaufen) instanz.moodle.abmelden(stillschweigend: true);

    Future<void> umstellen() async {
      if (_disposed) return;
      _verwaltung.profilSetzen(altesProfil.mitAnmeldeart(art), instanz);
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
      final fehler = await _sso.anbieterEntfernen(instanz, altesProfil);
      if (fehler != null) {
        // Sonst verschwände mit dem Abschnitt auch der Weg zum Löschen.
        if (!_disposed) {
          _meldung = LoginMessage.warning('$fehler Die Anmeldeart bleibt „Im Browser anmelden“.');
          _benachrichtigen();
        }
        return;
      }
      _sso.hinweisEntfernen(instanz);
      _sitzungFesthalten(instanz, null);
      return umstellen();
    }

    final fehlerHinweis = await _sso.passwortFuerSsoLoeschen(
      instanz: instanz,
      altesProfil: altesProfil,
      nachAnmeldung: nachAnmeldung,
    );
    if (fehlerHinweis != null) {
      if (!_disposed) {
        _meldung = LoginMessage.warning(fehlerHinweis);
        _benachrichtigen();
      }
      return;
    }
    await umstellen();
  }

  // --- Ausfüllhilfe (E41) ---

  /// Was für das aktive Profil und die Adresse im Formular hinterlegt ist.
  Future<AnbieterStand?> ausfuellhilfeStand() =>
      speicher.anbieterStand(kennung: profil.kennung, adresse: _adresse.trim());

  /// Hinterlegt Benutzername und Passwort des Anbieters; der Rechner wird beim
  /// nächsten Ausfüllen neu bestätigt. Liefert einen Fehlertext oder null.
  Future<String?> ausfuellhilfeSpeichern(String benutzer, String passwort) =>
      _sso.anbieterHinterlegen(aktiv, profil, _adresse.trim(), benutzer, passwort);

  /// Entfernt die hinterlegten Zugangsdaten. Liefert einen Fehlertext oder null.
  Future<String?> ausfuellhilfeEntfernen() => _sso.anbieterEntfernen(aktiv, profil);

  /// Der Haken „moocp meldet sich selbst an“ (E41). Liefert einen Fehlertext
  /// oder null.
  Future<String?> ausfuellhilfeAutomatik(bool an) => _sso.selbstHaken(aktiv, profil, _adresse.trim(), an);

  /// Schaltet „Anmeldung aufrechterhalten“ für das aktive SSO-Profil um (E41).
  Future<void> aufrechterhaltenAendern(bool an) async {
    aktiv.moodle.ssoAufrechterhaltenAendern(an);
    _verwaltung.profilSetzen(profil.mitAnmeldeart(profil.anmeldeart, anmeldungAufrechterhalten: an), aktiv);
    _benachrichtigen();
    await einstellungen.speichern();
  }

  /// Meldet das aktive Profil ab (bei SSO auch in Moodle, E41) und wartet bis
  /// zu [frist] auf das Löschen einer gespeicherten SSO-Sitzung.
  Future<void> abmelden({Duration frist = const Duration(seconds: 5)}) async {
    final instanz = aktiv;
    // Sonst meldete ihr Browser das Profil danach wieder an.
    await _sso.selbstBeenden(instanz);
    await instanz.moodle.abmeldenInMoodle();
    final hinweis = await _sso.speichernAbwartenMitFrist(instanz, frist);
    if (_disposed) return;
    _meldung = hinweis == null
        ? const LoginMessage.success('Abgemeldet.')
        : LoginMessage.warning('Abgemeldet. $hinweis');
    _benachrichtigen();
  }

  Future<void> _ssoAbgelaufen(Instanz instanz, String grund, Future<void> erledigt) async {
    // Ein Versuch je Ablauf: Weitere Aufrufe der KI führen nur zum Dialog.
    final ablauf = instanz.moodle.ssoAblauf;
    if (ablauf != null && !identical(_versuchterAblauf[instanz], ablauf)) {
      _versuchterAblauf[instanz] = ablauf;
      final gelungen = await _selbstAnmelden(instanz);
      // Meldet die Lehrkraft sich gerade selbst an, kommt kein Dialog dazwischen.
      if (gelungen == true || _disposed || instanz.moodle.angemeldet || _beschaeftigt) return;
    }
    await _umAnmeldungBitten(instanz, grund, erledigt);
  }

  Future<void> _umAnmeldungBitten(Instanz instanz, String grund, Future<void> erledigt, {String? titel}) async {
    final anmelden = titel == null
        ? await _sso.abgelaufenAnfragen(instanz, grund, erledigt)
        : await _sso.abgelaufenAnfragen(instanz, grund, erledigt, titel: titel);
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

  // --- Profile verwalten ---

  /// Nächster freier Port für ein neues Profil (Kompatibilität E39).
  int naechsterFreierPort() => _verwaltung.naechsterFreierPort(_instanzen);

  /// Übernimmt ein neues oder geändertes Profil aus dem Profil-Dialog.
  Future<void> profilUebernehmen(Profil geaendert) async {
    if (_beschaeftigt) return;
    await _sso.selbstBeenden(aktiv);
    final ergebnis = await _verwaltung.profilUebernehmen(
      instanzen: _instanzen,
      aktuellesProfil: profil,
      geaendert: geaendert,
      aufIndexGeaendert: (neuerIndex) => _profilIndex = neuerIndex,
    );
    switch (ergebnis) {
      case ProfilUebernahmeAbgebrochen():
        return;
      case ProfilUebernahmeFehler(:final meldung):
        _meldung = meldung;
        _benachrichtigen();
        return;
      case ProfilUebernahmeErfolg(:final hinzugefuegt):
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
  }

  /// Löscht das aktive Profil nach Bestätigung über [SitzungsRueckfragen] (E32).
  Future<void> profilLoeschen() async {
    if (!kannProfilLoeschen) return;
    await _sso.selbstBeenden(aktiv);
    final ergebnis = await _verwaltung.profilLoeschen(
      instanzen: _instanzen,
      zielProfil: profil,
      aufIndexGeaendert: (neuerIndex) => _profilIndex = neuerIndex,
    );
    switch (ergebnis) {
      case ProfilLoeschenAbgebrochen():
        return;
      case ProfilLoeschenFehler(:final meldung):
        if (!_disposed) {
          _meldung = meldung;
          _benachrichtigen();
        }
        return;
      case ProfilLoeschenErfolg(:final meldung):
        _adresseLaden(profil.adresse);
        _benutzer = '';
        _passwort = '';
        _passwortGehoertZu = null;
        _passwortInstanzadresse = null;
        _merken = false;
        _meldung = meldung;
        _benachrichtigen();
    }
  }

  /// Stellt die Bestätigungsstufe des aktiven Profils um (E20, E31, E39).
  Future<void> stufeAendern(Bestaetigungen s) => _verwaltung.stufeAendern(
        aktiv: aktiv,
        profil: profil,
        stufe: s,
        aufGeaendert: _benachrichtigen,
      );

  // --- Beenden & Aufräumen ---

  /// Bricht eine laufende SSO-Anmeldung vor dem Leeren des Arbeitsordners ab.
  Future<void> ssoVorBeendenAbbrechen() => _sso.vorBeendenAbbrechen();

  /// Wartet kurz auf laufende Speicher-Vorgänge vor dem Schließen des Fensters.
  Future<void> speichernVorBeendenAbwarten() => _passwortZustand.speichernVorBeendenAbwarten();

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sso.abbrechen();
    for (final i in _instanzen) {
      unawaited(_sso.selbstBeenden(i));
    }
    _haken.alleEntfernen(_instanzen);
    _hoerer.clear();
  }
}
